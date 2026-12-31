import { createHash, randomBytes, randomInt, randomUUID } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import type { Activity, Client, Invite, Reply, Source, Space } from '../model.ts';
import type { Command } from '../requests.ts';
import { createSpace, sampleSource, suggest } from './sources.ts';

export class Problem extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

type Session = { id: string; account: string; label: string; selected: string };
type Ticket = { account: string; space: string; issuer: string };
type Result = { token?: string; reply?: Reply };
const hash = (value: string) => createHash('sha256').update(value).digest('hex');
const codeHash = (value: string) => hash(value.toUpperCase().replace(/[\s-]/g, ''));
const lifetime = 30 * 24 * 60 * 60 * 1000;
const expired = () =>
  new Problem(401, 'This device is no longer connected. Start a new sample or pair again.');
const wrongCode = () => new Problem(400, 'Code unavailable or expired. Ask the other device for a new code.');
const missing = () => new Problem(404, 'This space or passage is unavailable.');

export function databasePath() {
  return process.env.CARRY_DB || join(process.cwd(), '.carry', 'workspace.sqlite');
}

export class Store {
  db: DatabaseSync;
  constructor(file = databasePath()) {
    if (file !== ':memory:') mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
    this.db = new DatabaseSync(file);
    this.db.exec(`
      PRAGMA busy_timeout = 3500;
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS spaces (
        id TEXT PRIMARY KEY, account TEXT NOT NULL, body TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS by_account ON spaces(account);
      CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY, account TEXT NOT NULL, label TEXT NOT NULL,
        token TEXT UNIQUE NOT NULL, selected TEXT NOT NULL, lastSeen INTEGER NOT NULL,
        expires INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS invites (
        digest TEXT PRIMARY KEY, kind TEXT NOT NULL, account TEXT NOT NULL,
        issuer TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
        space TEXT NOT NULL, expires INTEGER NOT NULL, UNIQUE(issuer,kind)
      );
      CREATE TABLE IF NOT EXISTS operations (
        space TEXT NOT NULL, id TEXT NOT NULL, digest TEXT NOT NULL, PRIMARY KEY (space,id)
      );
    `);
  }

  transaction<T>(run: () => T): T {
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const value = run();
      this.db.exec('COMMIT');
      return value;
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
  }

  private load(account: string, id: string): Space {
    const found = this.db.prepare('SELECT body FROM spaces WHERE account=? AND id=?').get(account, id);
    if (!found) throw missing();
    return JSON.parse(String(found.body));
  }

  private persist(account: string, space: Space, event?: Omit<Activity, 'at' | 'id'>) {
    space.version++;
    if (event) {
      space.activity.unshift({ ...event, id: randomUUID(), at: Date.now() });
      space.activity.length = Math.min(30, space.activity.length);
    }
    this.db
      .prepare('UPDATE spaces SET body=? WHERE account=? AND id=?')
      .run(JSON.stringify(space), account, space.id);
  }

  private createAccount() {
    const account = randomUUID();
    const methods = createSpace('methods');
    const add = this.db.prepare('INSERT INTO spaces VALUES(?,?,?)');
    for (const space of [methods, createSpace('field')]) add.run(space.id, account, JSON.stringify(space));
    return { account, space: methods.id };
  }

  private connect(target: Pick<Ticket, 'account' | 'space'>, label: string) {
    const token = randomBytes(32).toString('base64url');
    this.db
      .prepare('INSERT INTO devices VALUES(?,?,?,?,?,?,?)')
      .run(randomUUID(), target.account, label, hash(token), target.space, Date.now(), Date.now() + lifetime);
    return token;
  }

  private session(token: string) {
    const session = this.db
      .prepare('SELECT id,account,label,selected FROM devices WHERE token=? AND expires>?')
      .get(hash(token), Date.now()) as Session | undefined;
    if (!session) throw expired();
    return session;
  }

  private invite(session: Session, kind: Invite['kind'], space: string): Invite {
    const alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
    const code = Array.from({ length: 12 }, () => alphabet[randomInt(alphabet.length)]).join('');
    const expires = Date.now() + 5 * 60_000;
    this.db
      .prepare('DELETE FROM invites WHERE expires<=? OR (issuer=? AND kind=?)')
      .run(Date.now(), session.id, kind);
    this.db
      .prepare('INSERT INTO invites VALUES(?,?,?,?,?,?)')
      .run(codeHash(code), kind, session.account, session.id, space, expires);
    return { kind, code: code.match(/.{4}/g)!.join('-'), expires };
  }

  private ticket(value: string, kind: Invite['kind']): Ticket {
    const ticket = this.db
      .prepare(
        `SELECT i.account,i.space,i.issuer FROM invites i
      JOIN devices d ON d.id=i.issuer WHERE i.digest=? AND i.kind=? AND i.expires>? AND d.expires>?`,
      )
      .get(codeHash(value), kind, Date.now(), Date.now()) as Ticket | undefined;
    if (!ticket) throw wrongCode();
    return ticket;
  }

  // A Box import has its own consent code. A device link cannot authorize a file import.
  checkImport(value: string) {
    const ticket = this.ticket(value, 'box');
    if (this.load(ticket.account, ticket.space).project !== 'methods') throw missing();
  }

  importSources(value: string, brief: Source, table: Source) {
    this.transaction(() => {
      this.checkImport(value);
      const { account, space: id } = this.ticket(value, 'box');
      const space = this.load(account, id);
      if (
        brief.origin !== 'box' ||
        table.origin !== 'box' ||
        brief.kind !== 'brief' ||
        table.kind !== 'table' ||
        brief.problem ||
        table.problem
      )
        throw new Problem(400, 'Check both Box files. No sources were replaced.');
      space.sources = { brief, table };
      this.persist(account, space, {
        device: 'Box import',
        label: 'Linked approved Box revisions',
        section: space.question.section,
      });
      this.db.prepare('DELETE FROM invites WHERE digest=?').run(codeHash(value));
    });
  }

  execute(input: Command, previous?: string): Result {
    return this.transaction(() => {
      let token = previous;
      if (input.action === 'leave') {
        if (token) this.db.prepare('DELETE FROM devices WHERE token=?').run(hash(token));
        return { token: '' };
      }
      if (input.action === 'start' && !token) {
        token = this.connect(this.createAccount(), input.label);
      }
      if (input.action === 'join') {
        const ticket = this.ticket(input.code, 'pair');
        if (token) {
          const current = this.session(token);
          if (current.account === ticket.account)
            throw new Problem(400, 'This workspace is already connected.');
          const used = this.db
            .prepare(
              `SELECT id FROM spaces WHERE account=? AND
            (json_array_length(body,'$.activity')>0 OR json_extract(body,'$.sources.brief.origin')='box')`,
            )
            .get(current.account);
          if (used) throw new Problem(409, 'This browser has work. Use a new browser profile to join.');
          this.db.prepare('DELETE FROM devices WHERE id=?').run(current.id);
        }
        token = this.connect(ticket, input.label);
        this.db.prepare('DELETE FROM invites WHERE digest=?').run(codeHash(input.code));
      }
      if (!token) throw expired();
      const session = this.session(token);
      const { account, id: device, label } = session;
      const space = this.load(account, 'space' in input ? input.space : session.selected);
      const now = Date.now();
      let invite: Invite | undefined;
      let conflict = false;
      const event = (section: string, action: string) => ({ device: label, section, label: action });

      switch (input.action) {
        case 'focus': {
          if (!space.sections.some((section) => section.id === input.section)) throw missing();
          if (space.focus.section !== input.section || space.focus.source !== input.source) {
            space.focus = { section: input.section, source: input.source };
            this.persist(account, space);
          }
          break;
        }
        case 'edit': {
          const section = space.sections.find((s) => s.id === input.section);
          if (!section) throw missing();
          const digest = hash(JSON.stringify([input.section, input.base, input.text, input.source]));
          const done = this.db
            .prepare('SELECT digest FROM operations WHERE space=? AND id=?')
            .get(space.id, input.operation);
          if (done) {
            if (done.digest !== digest)
              throw new Problem(409, 'This save was already used for different text.');
            break;
          }
          if (section.revision !== input.base) {
            conflict = true;
            break;
          }
          const before = section.text;
          section.text = input.text;
          section.revision++;
          space.focus = { section: section.id, source: input.source };
          const { title, origin, revision, anchor } = space.sources[input.source];
          this.persist(account, space, {
            ...event(section.id, 'Edited ' + section.title),
            before,
            after: section.text,
            citation: anchor < 0 ? undefined : { title, origin, revision, line: anchor + 1 },
          });
          this.db.prepare('INSERT INTO operations VALUES(?,?,?)').run(space.id, input.operation, digest);
          break;
        }
        case 'resolve': {
          const q = space.question;
          if (space.sections.find((s) => s.id === q.section)?.revision !== input.revision)
            throw new Problem(409, 'The paragraph changed. Check the latest wording first.');
          if (q.resolved !== input.resolved) {
            q.resolved = input.resolved;
            this.persist(
              account,
              space,
              event(q.section, q.resolved ? 'Resolved question' : 'Reopened question'),
            );
          }
          break;
        }
        case 'retry': {
          const ref = space.sources[input.source];
          if (ref.origin !== 'sample')
            throw new Problem(400, 'Request a new Box import from the source panel.');
          space.sources[input.source] = sampleSource(space.project, input.source);
          this.persist(account, space);
          break;
        }
        case 'code':
          if (input.kind === 'box' && space.project !== 'methods') throw missing();
          invite = this.invite(session, input.kind, space.id);
          break;
        case 'cancel':
          this.db.prepare('DELETE FROM invites WHERE issuer=? AND kind=?').run(device, input.kind);
          break;
        case 'disconnect':
          if (input.device === device) throw new Problem(400, 'Select a different device.');
          this.db.prepare('DELETE FROM devices WHERE account=? AND id=?').run(account, input.device);
          break;
      }

      if (input.action === 'read') {
        // A passive tab should never undo a deliberate space switch.
        this.db
          .prepare('UPDATE devices SET lastSeen=? WHERE id=? AND lastSeen<?')
          .run(now, device, now - 10000);
      } else {
        this.db.prepare('UPDATE devices SET selected=?, lastSeen=? WHERE id=?').run(space.id, now, device);
      }
      const devices = this.db
        .prepare('SELECT id,label,lastSeen FROM devices WHERE account=? AND expires>? ORDER BY rowid')
        .all(account, now) as Client[];
      const spaces = this.db
        .prepare(
          `SELECT id, json_extract(body,'$.project') project,
        json_extract(body,'$.title') title FROM spaces WHERE account=? ORDER BY rowid`,
        )
        .all(account) as Reply['data']['spaces'];
      const reply = {
        data: {
          account,
          device,
          devices,
          spaces,
          selected: space.id,
          space,
          checkedAt: now,
          suggestion: suggest(space),
        },
        invite,
        conflict,
      };
      return { token: token !== previous ? token : undefined, reply };
    });
  }
}
