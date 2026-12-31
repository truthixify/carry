import { RecoveryLog,type Protection } from './recovery-log.ts';
import { DatabaseSync, type SQLInputValue } from 'node:sqlite';
import { dirname, resolve } from 'node:path';
import { mkdirSync } from 'node:fs';

export const removalSchema=`
  CREATE TABLE IF NOT EXISTS removal_steps(
    proof TEXT NOT NULL REFERENCES removal_followup(proof) ON DELETE CASCADE, part TEXT NOT NULL,
    state TEXT NOT NULL, updated INTEGER NOT NULL, review_by INTEGER NOT NULL,
    location TEXT, claim TEXT, evidence TEXT, PRIMARY KEY(proof,part)
  );
  CREATE TABLE IF NOT EXISTS removal_devices(
    proof TEXT PRIMARY KEY, expires INTEGER NOT NULL
  );
`;

// Private paragraph proposals are separate from accepted note revisions.
export const mergeSchema=`
  CREATE TABLE IF NOT EXISTS merge_proposals(
    owner TEXT NOT NULL, note TEXT NOT NULL, revision INTEGER NOT NULL, space TEXT NOT NULL,
    block TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, author TEXT NOT NULL,
    PRIMARY KEY(owner,note,revision),
    FOREIGN KEY(owner,note,revision) REFERENCES versions(owner,note,revision) ON DELETE CASCADE
  );
`;

const schema = `
  CREATE TABLE IF NOT EXISTS owners(
    id TEXT PRIMARY KEY, identity TEXT NOT NULL, subject TEXT NOT NULL, name TEXT NOT NULL,
    passphrase TEXT, recovery TEXT, generation TEXT NOT NULL, sequence INTEGER NOT NULL DEFAULT 0,
    UNIQUE(identity, subject)
  );
  CREATE TABLE IF NOT EXISTS devices(
    id TEXT PRIMARY KEY, owner TEXT NOT NULL REFERENCES owners, label TEXT NOT NULL,
    token TEXT UNIQUE NOT NULL, expires INTEGER NOT NULL, seen INTEGER NOT NULL,
    provider_session TEXT
  );
  CREATE INDEX IF NOT EXISTS by_owner ON devices(owner);
  CREATE TABLE IF NOT EXISTS spaces(
    owner TEXT NOT NULL REFERENCES owners, id TEXT NOT NULL, title TEXT NOT NULL,
    sequence INTEGER NOT NULL, PRIMARY KEY(owner,id)
  );
  CREATE TABLE IF NOT EXISTS notes(
    owner TEXT NOT NULL, id TEXT NOT NULL, space TEXT NOT NULL, revision INTEGER NOT NULL,
    sequence INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(owner,id), FOREIGN KEY(owner,space) REFERENCES spaces(owner,id)
  );
  CREATE INDEX IF NOT EXISTS project_notes ON notes(owner,space,deleted,sequence);
  CREATE TABLE IF NOT EXISTS project_settings(
    owner TEXT NOT NULL, space TEXT NOT NULL, position INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'active', at INTEGER NOT NULL, detail TEXT NOT NULL,
    PRIMARY KEY(owner,space), FOREIGN KEY(owner,space) REFERENCES spaces(owner,id)
  );
  CREATE TABLE IF NOT EXISTS item_trash(
    owner TEXT NOT NULL, note TEXT NOT NULL, at INTEGER NOT NULL, removing INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(owner,note), FOREIGN KEY(owner,note) REFERENCES notes(owner,id)
  );
  CREATE TABLE IF NOT EXISTS retired(
    owner TEXT NOT NULL REFERENCES owners, kind TEXT NOT NULL, id TEXT NOT NULL, sequence INTEGER NOT NULL,
    PRIMARY KEY(owner,kind,id)
  );
  CREATE TABLE IF NOT EXISTS activity(
    owner TEXT NOT NULL REFERENCES owners, space TEXT NOT NULL, id TEXT NOT NULL,
    at INTEGER NOT NULL, label TEXT NOT NULL, author TEXT NOT NULL, note TEXT, revision INTEGER,
    PRIMARY KEY(owner,space,id)
  );
  CREATE INDEX IF NOT EXISTS activity_by_space ON activity(owner,space,at DESC);
  CREATE TABLE IF NOT EXISTS versions(
    owner TEXT NOT NULL, note TEXT NOT NULL, revision INTEGER NOT NULL, content TEXT NOT NULL,
    PRIMARY KEY(owner,note,revision), FOREIGN KEY(owner,note) REFERENCES notes(owner,id)
  );
  CREATE TABLE IF NOT EXISTS operations(
    owner TEXT NOT NULL REFERENCES owners, id TEXT NOT NULL, fingerprint TEXT NOT NULL,
    receipt TEXT NOT NULL, PRIMARY KEY(owner,id)
  );
  CREATE TABLE IF NOT EXISTS reviews(
    owner TEXT NOT NULL REFERENCES owners, id TEXT NOT NULL, detail TEXT NOT NULL,
    PRIMARY KEY(owner,id)
  );
  CREATE TABLE IF NOT EXISTS checkpoints(
    owner TEXT NOT NULL, space TEXT NOT NULL, id TEXT NOT NULL, note TEXT NOT NULL, sequence INTEGER NOT NULL, detail TEXT NOT NULL,
    PRIMARY KEY(owner,space), FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS alert_settings(
    owner TEXT PRIMARY KEY REFERENCES owners ON DELETE CASCADE,version INTEGER NOT NULL,detail TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS alert_windows(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,device TEXT PRIMARY KEY REFERENCES devices(id) ON DELETE CASCADE,
    checked INTEGER NOT NULL,detail TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS alert_schedules(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,id TEXT NOT NULL,detail TEXT NOT NULL,PRIMARY KEY(owner,id)
  );
  CREATE TABLE IF NOT EXISTS alert_marks(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,id TEXT NOT NULL,changed INTEGER NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id)
  );
  CREATE TABLE IF NOT EXISTS alert_inbox(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,id TEXT NOT NULL,handle TEXT NOT NULL,
    created INTEGER NOT NULL,expires INTEGER NOT NULL,active INTEGER NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),UNIQUE(owner,handle)
  );
  CREATE INDEX IF NOT EXISTS active_inbox ON alert_inbox(owner,active,expires);
  CREATE TABLE IF NOT EXISTS user_tools(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,version INTEGER NOT NULL,
    state TEXT NOT NULL,updated INTEGER NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS tools_project ON user_tools(owner,space,state);
  CREATE TRIGGER IF NOT EXISTS erase_linked_tool AFTER DELETE ON notes BEGIN
    DELETE FROM user_tools WHERE owner=OLD.owner AND EXISTS (
      SELECT 1 FROM json_each(user_tools.detail,'$.sources') s WHERE json_extract(s.value,'$.note')=OLD.id
    );
  END;
  CREATE TABLE IF NOT EXISTS paper_task_revisions(
    owner TEXT NOT NULL,space TEXT NOT NULL,task TEXT NOT NULL,version INTEGER NOT NULL,
    PRIMARY KEY(owner,space,task),FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  -- Compare only tasks. Unrelated changes to folders, tags or another row
  -- must not invalidate the page. A rename followed by a revert still counts.
  CREATE TRIGGER IF NOT EXISTS paper_versions AFTER UPDATE OF detail ON project_settings
  WHEN json_extract(OLD.detail,'$.tasks') IS NOT json_extract(NEW.detail,'$.tasks') BEGIN
    INSERT INTO paper_task_revisions(owner,space,task,version)
      SELECT NEW.owner,NEW.space,task,2 FROM (
        SELECT json_extract(value,'$.id') task, value snapshot FROM json_each(OLD.detail,'$.tasks')
        UNION ALL
        SELECT json_extract(value,'$.id') task, value snapshot FROM json_each(NEW.detail,'$.tasks')
      ) WHERE task IS NOT NULL GROUP BY task HAVING count(*)=1 OR count(DISTINCT snapshot)>1
      ON CONFLICT(owner,space,task) DO UPDATE SET version=version+1;
  END;
  -- A deleted or reassigned task ID must never transfer its old marks to
  -- a replacement, even if the same title is used again.
  CREATE TABLE IF NOT EXISTS paper_departures(
    owner TEXT NOT NULL,space TEXT NOT NULL,task TEXT NOT NULL,generation INTEGER NOT NULL,
    PRIMARY KEY(owner,space,task),FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE TRIGGER IF NOT EXISTS paper_departure AFTER UPDATE OF detail ON project_settings
  WHEN json_extract(OLD.detail,'$.tasks') IS NOT json_extract(NEW.detail,'$.tasks') BEGIN
    INSERT INTO paper_departures(owner,space,task,generation)
      SELECT NEW.owner,NEW.space,task,1 FROM (
        SELECT json_extract(value,'$.id') task,json_extract(value,'$.note') note,-1 shift FROM json_each(OLD.detail,'$.tasks')
        UNION ALL
        SELECT json_extract(value,'$.id') task,json_extract(value,'$.note') note,1 shift FROM json_each(NEW.detail,'$.tasks')
      ) WHERE task IS NOT NULL GROUP BY task,note HAVING sum(shift)<0
      ON CONFLICT(owner,space,task) DO UPDATE SET generation=generation+1;
  END;
  CREATE TABLE IF NOT EXISTS paper_pages(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,batch TEXT NOT NULL,
    day TEXT NOT NULL,edition INTEGER NOT NULL,number INTEGER NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),UNIQUE(owner,batch,number),UNIQUE(owner,space,day,edition,number),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS paper_scans(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,page TEXT,file TEXT NOT NULL,
    digest TEXT NOT NULL,version INTEGER NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),UNIQUE(owner,space,digest),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE,
    FOREIGN KEY(owner,page) REFERENCES paper_pages(owner,id) ON DELETE CASCADE,
    FOREIGN KEY(owner,file) REFERENCES source_files(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS practice_cards(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,note TEXT NOT NULL,
    version INTEGER NOT NULL,state TEXT NOT NULL,due INTEGER NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE,
    FOREIGN KEY(owner,note) REFERENCES notes(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS practice_due ON practice_cards(owner,state,due);
  CREATE TABLE IF NOT EXISTS lecture_markers(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,note TEXT NOT NULL,
    version INTEGER NOT NULL,state TEXT NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE,
    FOREIGN KEY(owner,note) REFERENCES notes(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS lectures_by_course ON lecture_markers(owner,space,state);
  CREATE TABLE IF NOT EXISTS memory_policy(
    owner TEXT PRIMARY KEY REFERENCES owners ON DELETE CASCADE,detail TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS memory_commands(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,id TEXT NOT NULL,proof TEXT NOT NULL,at INTEGER NOT NULL,
    characters INTEGER NOT NULL,requests INTEGER NOT NULL,PRIMARY KEY(owner,id)
  );
  CREATE INDEX IF NOT EXISTS memory_budget ON memory_commands(owner,at);
  -- Opaque removal receipts survive account erasure. There are no original texts or account IDs here.
  CREATE TABLE IF NOT EXISTS memory_vectors(
    namespace TEXT NOT NULL,id TEXT NOT NULL,passage TEXT NOT NULL,binding TEXT NOT NULL,
    state TEXT NOT NULL,at INTEGER NOT NULL,updated INTEGER NOT NULL,safe INTEGER NOT NULL,PRIMARY KEY(namespace,id)
  );
  CREATE INDEX IF NOT EXISTS memory_receipts ON memory_vectors(namespace,state);
  CREATE TABLE IF NOT EXISTS voice_turns(
    owner TEXT NOT NULL,space TEXT NOT NULL,note TEXT NOT NULL,id TEXT NOT NULL,device TEXT NOT NULL,
    grant TEXT NOT NULL,expires INTEGER NOT NULL,detail TEXT NOT NULL,recording BLOB,playback BLOB,
    PRIMARY KEY(owner,id),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE,
    FOREIGN KEY(owner,note) REFERENCES notes(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS voice_expiry ON voice_turns(owner,expires);
  CREATE TABLE IF NOT EXISTS voice_commands(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,id TEXT NOT NULL,turn TEXT NOT NULL,
    fingerprint TEXT NOT NULL,kind TEXT NOT NULL,at INTEGER NOT NULL,
    seconds INTEGER DEFAULT 0,characters INTEGER DEFAULT 0,PRIMARY KEY(owner,id)
  );
  CREATE INDEX IF NOT EXISTS voice_attempts ON voice_commands(owner,turn,kind);
  CREATE INDEX IF NOT EXISTS voice_spend ON voice_commands(owner,at);
  CREATE TABLE IF NOT EXISTS capture_uploads(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,device TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    transfer TEXT NOT NULL,clip TEXT NOT NULL,scope TEXT,fingerprint TEXT NOT NULL,size INTEGER NOT NULL,
    expires INTEGER NOT NULL,stamp TEXT NOT NULL,PRIMARY KEY(device,transfer)
  );
  CREATE INDEX IF NOT EXISTS upload_expiry ON capture_uploads(expires);
  CREATE TRIGGER IF NOT EXISTS remove_project_uploads AFTER DELETE ON spaces
    BEGIN DELETE FROM capture_uploads WHERE owner=OLD.owner AND scope=OLD.id; END;
  CREATE TABLE IF NOT EXISTS capture_parts(
    device TEXT NOT NULL,transfer TEXT NOT NULL,offset INTEGER NOT NULL,digest TEXT NOT NULL,bytes BLOB NOT NULL,
    PRIMARY KEY(device,transfer,offset),FOREIGN KEY(device,transfer) REFERENCES capture_uploads(device,transfer) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS capture_receipts(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,transfer TEXT NOT NULL,fingerprint TEXT NOT NULL,PRIMARY KEY(owner,transfer)
  );
  CREATE TABLE IF NOT EXISTS offline_packs(
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE, device TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    pack TEXT NOT NULL, detail TEXT NOT NULL, PRIMARY KEY(device,pack)
  );
  CREATE TABLE IF NOT EXISTS apple_endpoints(
    device TEXT PRIMARY KEY REFERENCES devices(id) ON DELETE CASCADE,
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE, environment TEXT NOT NULL,
    fingerprint TEXT UNIQUE NOT NULL, sealed TEXT NOT NULL, generation TEXT NOT NULL,
    created INTEGER NOT NULL, refreshed INTEGER NOT NULL, expires INTEGER NOT NULL, settings TEXT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS push_owner ON apple_endpoints(owner,expires);
  CREATE TABLE IF NOT EXISTS apple_submissions(
    device TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,event TEXT NOT NULL,
    generation TEXT NOT NULL, request TEXT NOT NULL, status TEXT NOT NULL, attempts INTEGER NOT NULL,
    changed INTEGER NOT NULL, retry INTEGER NOT NULL, expires INTEGER NOT NULL,
    PRIMARY KEY(device,event)
  );
  CREATE INDEX IF NOT EXISTS push_expiry ON apple_submissions(expires);
  CREATE TABLE IF NOT EXISTS focus_sessions(
    owner TEXT NOT NULL, id TEXT NOT NULL, space TEXT NOT NULL, ended INTEGER NOT NULL,
    changed INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY(owner,id),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE UNIQUE INDEX IF NOT EXISTS one_active_timer ON focus_sessions(owner) WHERE ended=0;
  CREATE TABLE IF NOT EXISTS calendar_entries(
    owner TEXT NOT NULL, id TEXT NOT NULL, space TEXT NOT NULL, version INTEGER NOT NULL,
    changed INTEGER NOT NULL, data TEXT NOT NULL, previous TEXT,
    PRIMARY KEY(owner,id), FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS calendar_by_project ON calendar_entries(owner,space,changed);
  CREATE TABLE IF NOT EXISTS captures(
    owner TEXT NOT NULL REFERENCES owners, id TEXT NOT NULL, state TEXT NOT NULL,
    space TEXT, note TEXT, meta TEXT, body TEXT, original BLOB, details TEXT, preview BLOB,
    PRIMARY KEY(owner,id)
  );
  CREATE INDEX IF NOT EXISTS private_clips ON captures(owner,state);
  CREATE TABLE IF NOT EXISTS office_rooms(
    id TEXT PRIMARY KEY,owner TEXT NOT NULL,space TEXT NOT NULL,version INTEGER NOT NULL,
    edition INTEGER NOT NULL,state TEXT NOT NULL,expires INTEGER NOT NULL,code TEXT UNIQUE,board TEXT,
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS office_by_owner ON office_rooms(owner,state,expires);
  CREATE TABLE IF NOT EXISTS office_members(
    room TEXT NOT NULL REFERENCES office_rooms ON DELETE CASCADE,actor TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,
    id TEXT PRIMARY KEY,version INTEGER NOT NULL,label TEXT NOT NULL,blocked INTEGER NOT NULL,muted INTEGER NOT NULL,reported INTEGER NOT NULL,
    UNIQUE(room,actor)
  );
  CREATE TABLE IF NOT EXISTS office_groups(
    id TEXT PRIMARY KEY,room TEXT NOT NULL REFERENCES office_rooms ON DELETE CASCADE,
    fingerprint TEXT NOT NULL,revision INTEGER NOT NULL,state TEXT NOT NULL,answer TEXT,source TEXT,approved INTEGER,approval TEXT
  );
  CREATE INDEX IF NOT EXISTS office_group_list ON office_groups(room,fingerprint,state);
  CREATE TABLE IF NOT EXISTS office_questions(
    id TEXT PRIMARY KEY,room TEXT NOT NULL REFERENCES office_rooms ON DELETE CASCADE,member TEXT NOT NULL REFERENCES office_members ON DELETE CASCADE,
    received INTEGER NOT NULL,expires INTEGER NOT NULL,body TEXT NOT NULL,team TEXT REFERENCES office_groups ON DELETE CASCADE,
    state TEXT NOT NULL,reply TEXT,source TEXT,fact TEXT,sent INTEGER,flag INTEGER NOT NULL DEFAULT 0
  );
  CREATE INDEX IF NOT EXISTS office_queue ON office_questions(room,team,state);
  CREATE INDEX IF NOT EXISTS office_private ON office_questions(member,expires);
  CREATE TABLE IF NOT EXISTS office_receipts(
    actor TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,operation TEXT NOT NULL,room TEXT NOT NULL REFERENCES office_rooms ON DELETE CASCADE,
    fingerprint TEXT NOT NULL,at INTEGER NOT NULL,PRIMARY KEY(actor,operation)
  );
  CREATE INDEX IF NOT EXISTS office_rate ON office_receipts(actor,room,at);
  CREATE TABLE IF NOT EXISTS visitor_inboxes(
    id TEXT PRIMARY KEY, owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE, expires INTEGER NOT NULL, active INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS visitor_questions(
    inbox TEXT NOT NULL REFERENCES visitor_inboxes ON DELETE CASCADE, id TEXT NOT NULL,
    received INTEGER NOT NULL, question TEXT NOT NULL, PRIMARY KEY(inbox,id)
  );
  CREATE TABLE IF NOT EXISTS share_addresses(
    owner TEXT PRIMARY KEY REFERENCES owners ON DELETE CASCADE, address TEXT NOT NULL UNIQUE
  );
  CREATE TABLE IF NOT EXISTS project_shares(
    id TEXT PRIMARY KEY, owner TEXT NOT NULL REFERENCES owners, recipient TEXT NOT NULL REFERENCES owners,
    space TEXT NOT NULL, state TEXT NOT NULL, expires INTEGER NOT NULL, version INTEGER NOT NULL,
    detail TEXT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS grants_by_recipient ON project_shares(recipient,state,expires);
  CREATE INDEX IF NOT EXISTS grants_by_owner ON project_shares(owner,space,state);
  CREATE TABLE IF NOT EXISTS feedback_threads(
    owner TEXT NOT NULL, note TEXT NOT NULL, id TEXT NOT NULL, detail TEXT NOT NULL,
    PRIMARY KEY(owner,note,id), FOREIGN KEY(owner,note) REFERENCES notes(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS contributions(
    owner TEXT NOT NULL, note TEXT NOT NULL, revision INTEGER NOT NULL, author TEXT NOT NULL,
    PRIMARY KEY(owner,note,revision), FOREIGN KEY(owner,note) REFERENCES notes(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS evidence_claims(
    owner TEXT NOT NULL,space TEXT NOT NULL,note TEXT NOT NULL,claim TEXT NOT NULL,file TEXT NOT NULL,
    detail TEXT NOT NULL,PRIMARY KEY(owner,note,claim),
    FOREIGN KEY(owner,note) REFERENCES notes(owner,id) ON DELETE CASCADE,
    FOREIGN KEY(owner,file) REFERENCES source_files(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS evidence_by_source ON evidence_claims(owner,space,file);
  CREATE TABLE IF NOT EXISTS box_connections(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,detail TEXT NOT NULL,
    PRIMARY KEY(owner,id),FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS box_space ON box_connections(owner,space);
  CREATE TABLE IF NOT EXISTS box_sample_items(
    owner TEXT NOT NULL,connection TEXT NOT NULL,id TEXT NOT NULL,name TEXT NOT NULL,original BLOB NOT NULL,
    PRIMARY KEY(owner,connection,name),FOREIGN KEY(owner,connection) REFERENCES box_connections(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS source_files(
    owner TEXT NOT NULL,id TEXT NOT NULL,space TEXT NOT NULL,revision TEXT NOT NULL,sequence INTEGER NOT NULL,
    provider TEXT NOT NULL,connection TEXT,provider_item TEXT,access TEXT NOT NULL DEFAULT 'active',
    PRIMARY KEY(owner,id),FOREIGN KEY(owner,space) REFERENCES spaces(owner,id)
  );
  CREATE INDEX IF NOT EXISTS source_scope ON source_files(owner,space,access);
  CREATE TABLE IF NOT EXISTS source_versions(
    owner TEXT NOT NULL,file TEXT NOT NULL,revision TEXT NOT NULL,meta TEXT NOT NULL,
    details TEXT NOT NULL,original BLOB NOT NULL,preview BLOB,
    PRIMARY KEY(owner,file,revision),FOREIGN KEY(owner,file) REFERENCES source_files(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS decisions(
    owner TEXT NOT NULL REFERENCES owners, id TEXT NOT NULL, space TEXT NOT NULL,
    source TEXT NOT NULL, target TEXT, state TEXT NOT NULL, expires INTEGER NOT NULL,
    detail TEXT NOT NULL, PRIMARY KEY(owner,id)
  );
  CREATE INDEX IF NOT EXISTS decisions_by_space ON decisions(owner,space,state);
  CREATE TABLE IF NOT EXISTS delivery_grants(
    owner TEXT NOT NULL, id TEXT NOT NULL, space TEXT NOT NULL, expires INTEGER NOT NULL,
    scope TEXT NOT NULL, PRIMARY KEY(owner,id)
  );
  CREATE TABLE IF NOT EXISTS workers(
    owner TEXT PRIMARY KEY REFERENCES owners, name TEXT UNIQUE NOT NULL, binding TEXT UNIQUE NOT NULL,
    status TEXT NOT NULL, checked INTEGER, lease TEXT, until_ms INTEGER
  );
  CREATE TABLE IF NOT EXISTS worker_jobs(
    owner TEXT NOT NULL REFERENCES owners, operation TEXT NOT NULL,
    note TEXT NOT NULL, revision INTEGER NOT NULL, state TEXT NOT NULL, checkpoint TEXT,
    PRIMARY KEY(owner,operation),
    FOREIGN KEY(owner,note,revision) REFERENCES versions(owner,note,revision)
  );
  CREATE TABLE IF NOT EXISTS personal_copies(
    device TEXT PRIMARY KEY REFERENCES devices(id) ON DELETE CASCADE,
    owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE, id TEXT UNIQUE NOT NULL,
    revision INTEGER NOT NULL, expires INTEGER NOT NULL, payload BLOB NOT NULL
  );
  CREATE INDEX IF NOT EXISTS copy_expiration ON personal_copies(expires);
  CREATE TRIGGER IF NOT EXISTS invalidate_personal_copy AFTER UPDATE OF sequence,generation ON owners
    WHEN NEW.sequence<>OLD.sequence OR NEW.generation<>OLD.generation
    BEGIN DELETE FROM personal_copies WHERE owner=OLD.id; END;
  CREATE TABLE IF NOT EXISTS project_transfers(
    owner TEXT NOT NULL REFERENCES owners, id TEXT NOT NULL, space TEXT,
    expires INTEGER NOT NULL, detail TEXT NOT NULL, stamp TEXT NOT NULL, payload BLOB,
    PRIMARY KEY(owner,id), FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS transfer_chunks(
    owner TEXT NOT NULL, transfer TEXT NOT NULL, part INTEGER NOT NULL, offset INTEGER NOT NULL, bytes BLOB NOT NULL,
    PRIMARY KEY(owner,transfer,part,offset),
    FOREIGN KEY(owner,transfer) REFERENCES project_transfers(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS transfer_expiry ON project_transfers(expires);
  CREATE TABLE IF NOT EXISTS preparation_policy(
    owner TEXT PRIMARY KEY REFERENCES owners, enabled INTEGER NOT NULL, version INTEGER NOT NULL,
    mode TEXT CHECK(mode IN ('private','simulation')), until_ms INTEGER, ceiling INTEGER
  );
  CREATE TABLE IF NOT EXISTS preparations(
    owner TEXT NOT NULL, space TEXT NOT NULL, id TEXT NOT NULL, state TEXT NOT NULL, due INTEGER NOT NULL,
    detail TEXT NOT NULL, PRIMARY KEY(owner,id),
    FOREIGN KEY(owner,space) REFERENCES spaces(owner,id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS preparations_due ON preparations(owner,state,due);
  CREATE TABLE IF NOT EXISTS text_grants(
    owner TEXT PRIMARY KEY REFERENCES owners, mode TEXT NOT NULL CHECK(mode IN ('private','simulation')),
    expires INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS text_checks(
    owner TEXT NOT NULL, operation TEXT NOT NULL, device TEXT NOT NULL, mode TEXT NOT NULL,
    ticket TEXT UNIQUE NOT NULL, lease TEXT, until_ms INTEGER, words INTEGER, characters INTEGER,
    PRIMARY KEY(owner,operation),
    FOREIGN KEY(owner,operation) REFERENCES worker_jobs(owner,operation)
  );
  CREATE TABLE IF NOT EXISTS handoffs(
    key TEXT PRIMARY KEY, expires INTEGER NOT NULL, payload TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS profiles(
    owner TEXT PRIMARY KEY REFERENCES owners ON DELETE CASCADE, version INTEGER NOT NULL, detail TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS device_auth(
    device TEXT PRIMARY KEY REFERENCES devices ON DELETE CASCADE, verified_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS removal_checks(
    proof TEXT PRIMARY KEY,owner TEXT NOT NULL REFERENCES owners ON DELETE CASCADE,device TEXT NOT NULL,
    created INTEGER NOT NULL,expires INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS removal_receipts(
    proof TEXT PRIMARY KEY,expires INTEGER NOT NULL,detail TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS removal_followup(
    proof TEXT PRIMARY KEY,owner_marker TEXT NOT NULL UNIQUE,requested INTEGER NOT NULL,worker TEXT,provider TEXT
  );
  ${removalSchema}
  ${mergeSchema}
  CREATE TABLE IF NOT EXISTS support_requests(
    id TEXT PRIMARY KEY, access_key TEXT NOT NULL UNIQUE, at_ms INTEGER NOT NULL,
    until_ms INTEGER NOT NULL, topic TEXT NOT NULL, body TEXT NOT NULL, response TEXT
  );
  CREATE TABLE IF NOT EXISTS login_attempts(
    key TEXT PRIMARY KEY, attempts INTEGER NOT NULL, until_ms INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS invitations(
    digest TEXT PRIMARY KEY, created INTEGER NOT NULL, expires INTEGER NOT NULL, claimed INTEGER
  );
  PRAGMA user_version=1;
`;
export function configuredPath() {
  const file = process.env.CARRY_ACCOUNTS_DB || '.carry/accounts.sqlite';
  // Both database paths are runtime storage, never build inputs.
  if (file !== ':memory:' && resolve(/* turbopackIgnore: true */ file) === resolve(/* turbopackIgnore: true */ process.env.CARRY_DB || '.carry/workspace.sqlite'))
    throw new Error('The account and preview stores need separate files.');
  return file;
}
export class Database {
  db: DatabaseSync;
  private recovery?:RecoveryLog;
  readonly mergeHistory:boolean;
  constructor(path = configuredPath(),protection?:Protection) {
    if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
    this.db = new DatabaseSync(path);
    try{
      this.db.exec('PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;');
      const version=this.one<{user_version:number}>('PRAGMA user_version')!.user_version;
      if(version===2&&this.one("SELECT 1 FROM sqlite_master WHERE type='table' AND name='carry_recovery'")){
        this.recovery=new RecoveryLog(this.db,protection);
        if(this.all("SELECT name FROM sqlite_master WHERE type='table' AND name IN ('removal_steps','removal_devices')").length!==2)
          throw new Error('Rotate the protected snapshot offline to include the removal record tables.');
      } else {
        if(version>1)throw new Error('This account database needs a newer version of Carry.');
        if(protection||process.env.CARRY_RECOVERY_LOG||process.env.CARRY_RECOVERY_KEY_FILE)
          throw new Error('Initialize recovery on this offline account store before opening it with protection.');
        this.db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;');
        this.db.exec(schema);
      }
      // A protected database can only add a tracked table during offline rotation.
      this.mergeHistory=!!this.db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='merge_proposals'").get();
    } catch(error){this.db.close();throw error}
  }
  one<T>(query: string, ...params: SQLInputValue[]) {
    const read=()=>this.db.prepare(query).get(...params) as T | undefined;
    return this.recovery&&!this.db.isTransaction&&!/^\s*SELECT\b/i.test(query)?this.atomic(read):read();
  }
  all<T>(query: string, ...params: SQLInputValue[]) {
    const read=()=>this.db.prepare(query).all(...params) as T[];
    return this.recovery&&!this.db.isTransaction&&!/^\s*SELECT\b/i.test(query)?this.atomic(read):read();
  }
  run(query: string, ...params: SQLInputValue[]) {
    const write=()=>this.db.prepare(query).run(...params);
    return this.recovery&&!this.db.isTransaction?this.atomic(write):write();
  }
  atomic<T>(fn: () => T): T {
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const capture=this.recovery?.capture();
      let result:T;
      try{
        result=fn();
        capture?.save();
      }finally{capture?.close()}
      this.db.exec('COMMIT');
      return result;
    } catch (error) {
      // SQLite may already have rolled back (for example when the disk fills).
      if(this.db.isTransaction) this.db.exec('ROLLBACK');
      throw error;
    }
  }
  bump(owner: string) {
    return this.one<{sequence:number}>('UPDATE owners SET sequence=sequence+1 WHERE id=? RETURNING sequence', owner)!.sequence;
  }
  close() { this.db.close(); }
}

let db: Database | undefined;
export function accounts() {
  return db ??= new Database();
}
