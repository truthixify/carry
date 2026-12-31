import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import {memoryBinding} from './memory-store.ts';
import {speechBinding} from './voice-store.ts';
import {connectedRequests,midnight,remoteWindow,storageLimits} from './resource-limits.ts';

type Kind='files'|'inbox'|'clips'|'recordings'|'turns'|'uploads'|'transfers'|'listen'|'speak'|'memory'|'search'|'combined';
type Meter={kind:Kind;used:number;limit:number;unit:'bytes'|'seconds'|'characters'|'requests'|'items';state:'available'|'near'|'full'|'unavailable'};
type Reservation={transfer:string;clip:string;stamp:string;size:number;received:number;expires:number};
type Project={id:string;files:number;audio:number;queued:number;cpuMs:number;transfer:number};
type Worker={status:string;reserved:number;active:number;through:number|null};
type Attempt={mode:string;cpuMs:number;elapsedMs:number;transfer:number;stored:number;checks:number;estimate?:number;observed?:number;pending:number};

export function meter(kind:Kind,used:number,limit:number,unit:Meter['unit'],available=true):Meter{
  const state=!available?'unavailable':used>=limit?'full':used*5>=limit*4?'near':'available';
  return {kind,used,limit,unit,state};
}

// Report the same units and retention windows used at dispatch. Read only
// this owner's ledger. No worker name, connector, document or device key.
export function usageReport(db:Database,client:Session,now=Date.now()){
  const {owner}=client,window=remoteWindow(now),start=midnight(now),reset=start+86_400_000;
  const speech=speechBinding(client),memory=memoryBinding(client);
  const connected=window.state==='available';
  const canSpeak=connected&&!!speech&&!window.paused.includes('speech');
  const canSearch=connected&&!!memory&&!window.paused.includes('memory');
  const speechDay=db.one<{seconds:number;characters:number}>(`SELECT coalesce(sum(seconds),0) seconds,coalesce(sum(characters),0) characters
    FROM voice_commands WHERE owner=? AND at>=? AND at<?`,owner,start,reset)!;
  const indexDay=db.one<{requests:number;characters:number}>(`SELECT coalesce(sum(requests),0) requests,coalesce(sum(characters),0) characters
    FROM memory_commands WHERE owner=? AND at>=? AND at<?`,owner,start,reset)!;
  const daily=[
    meter('listen',speechDay.seconds,speech?.dailySeconds??0,'seconds',canSpeak),
    meter('speak',speechDay.characters,speech?.dailyCharacters??0,'characters',canSpeak),
    meter('memory',indexDay.characters,memory?.dailyCharacters??0,'characters',canSearch),
    meter('search',indexDay.requests,memory?.dailyRequests??0,'requests',canSearch),
  ];
  if(window.daily!==undefined)daily.push(meter('combined',connectedRequests(db,owner,now),window.daily,'requests',canSpeak||canSearch));
  const inbox=db.one<{used:number;n:number}>(`SELECT count(*) n,coalesce(sum(length(CAST(body AS BLOB))+coalesce(length(original),0)),0) used
    FROM captures WHERE owner=? AND state='unfiled'`,owner)!;
  const voice=db.one<{used:number;n:number;queued:number}>(`SELECT count(*) n,coalesce(sum(length(recording)),0) used,
    count(*) FILTER(WHERE json_extract(detail,'$.state') IN ('queued','processing') OR json_extract(detail,'$.spoken')='processing') queued
    FROM voice_turns WHERE owner=?`,owner)!;
  const uploads=db.one<{used:number;n:number}>(`SELECT count(*) n,coalesce(sum(size),0) used FROM capture_uploads
    WHERE owner=? AND expires>?`,owner,now)!;
  // Other devices may see the total and next expiry, never the identifiers
  // or individual progress of a transfer they cannot control.
  const reservations=db.all<Reservation>(`SELECT u.transfer,u.clip,u.stamp,u.size,u.expires,
    coalesce((SELECT sum(length(bytes)) FROM capture_parts WHERE device=u.device AND transfer=u.transfer),0) received
    FROM capture_uploads u WHERE u.owner=? AND u.device=? AND u.expires>? ORDER BY u.expires,u.transfer`,
    owner,client.device,now).map(item=>({...item}));
  const elsewhere=db.one<{expires:number|null}>(`SELECT min(expires) expires FROM capture_uploads
    WHERE owner=? AND device<>? AND expires>?`,owner,client.device,now)!.expires;
  const sources=db.one<{used:number}>('SELECT coalesce(sum(length(original)),0) used FROM source_versions WHERE owner=?',owner)!;
  const storage=[
    meter('files',sources.used,storageLimits.files,'bytes'),meter('inbox',inbox.used,storageLimits.inbox,'bytes'),
    meter('clips',inbox.n,storageLimits.clips,'items'),meter('recordings',voice.used,storageLimits.recordings,'bytes'),
    meter('turns',voice.n,storageLimits.turns,'items'),meter('uploads',uploads.used,storageLimits.uploads,'bytes'),
    meter('transfers',uploads.n,storageLimits.transfers,'items'),
  ];
  const worker:Worker={status:db.one<{status:string}>('SELECT status FROM workers WHERE owner=?',owner)?.status??'disabled',
    reserved:0,active:0,through:null};
  if(db.one("SELECT 1 FROM sqlite_master WHERE type='table' AND name='worker_allocations'")){
    Object.assign(worker,db.one(`SELECT coalesce(sum(amount),0) reserved, count(*) FILTER(WHERE released IS NULL) active,
      max(through_ms) through FROM worker_allocations WHERE owner=? AND (released IS NULL OR through_ms>?)`,owner,now));
  }
  // Group by the actual job mode. Provider estimates are cumulative per
  // Sprite, so expose the latest sample separately and never add samples.
  const attempts=db.all<Attempt>(`SELECT json_extract(p.detail,'$.mode') mode,
    coalesce(sum(json_extract(a.value,'$.cpuMs')),0) cpuMs,coalesce(sum(json_extract(a.value,'$.elapsedMs')),0) elapsedMs,
    coalesce(sum(json_extract(a.value,'$.inputBytes')+json_extract(a.value,'$.outputBytes')),0) transfer,
    coalesce(sum(json_extract(a.value,'$.storageBytes')),0) stored,coalesce(sum(json_extract(a.value,'$.reads')),0) checks,
    count(*) FILTER(WHERE json_extract(p.detail,'$.mode')='private' AND json_extract(a.value,'$.meter') IS NULL
      AND (json_extract(a.value,'$.contact') IS NOT NULL OR json_extract(a.value,'$.inputBytes')>0)) pending
    FROM preparations p,json_each(p.detail,'$.attempts') a
    WHERE p.owner=? AND json_extract(a.value,'$.started')>=? AND json_extract(a.value,'$.started')<? GROUP BY mode ORDER BY mode`,
    owner,start,reset).map(a=>({...a}));
  const recent=attempts.find(a=>a.mode==='private');
  if(recent)Object.assign(recent,db.one(`SELECT json_extract(a.value,'$.meter.end') estimate,json_extract(a.value,'$.meter.observedAt') observed
    FROM preparations p,json_each(p.detail,'$.attempts') a WHERE p.owner=? AND json_extract(p.detail,'$.mode')='private'
    AND json_extract(a.value,'$.started')>=? AND json_extract(a.value,'$.started')<? AND json_extract(a.value,'$.meter.end') IS NOT NULL
    ORDER BY observed DESC LIMIT 1`,owner,start,reset));
  const projects=db.all<Project>(`WITH originals AS (
      SELECT space,sum(length(original)) bytes FROM source_files JOIN source_versions ON source_files.id=source_versions.file
      AND source_versions.owner=source_files.owner WHERE source_files.owner=? GROUP BY space),
    speech AS (SELECT space,sum(length(recording)) bytes FROM voice_turns WHERE owner=? GROUP BY space),
    jobs AS (SELECT space,count(*) n FROM preparations WHERE owner=? AND state IN ('waiting','running') GROUP BY space),
    measured AS (SELECT p.space,sum(json_extract(a.value,'$.cpuMs')) cpu,
      sum(json_extract(a.value,'$.inputBytes')+json_extract(a.value,'$.outputBytes')) bytes
      FROM preparations p,json_each(p.detail,'$.attempts') a WHERE p.owner=?
      AND json_extract(a.value,'$.started')>=? AND json_extract(a.value,'$.started')<? GROUP BY p.space)
    SELECT s.id,coalesce(originals.bytes,0) files,coalesce(speech.bytes,0) audio,coalesce(jobs.n,0) queued,
      coalesce(measured.cpu,0) cpuMs,coalesce(measured.bytes,0) transfer
    FROM spaces s LEFT JOIN project_settings state ON state.owner=s.owner AND state.space=s.id
    LEFT JOIN originals ON originals.space=s.id LEFT JOIN speech ON speech.space=s.id
    LEFT JOIN jobs ON jobs.space=s.id LEFT JOIN measured ON measured.space=s.id
    WHERE s.owner=? AND coalesce(state.state,'active')='active' ORDER BY files+audio DESC,s.id`,
    owner,owner,owner,owner,start,reset,owner).map(r=>({...r}));
  const queued=db.one<{n:number}>(`SELECT (SELECT count(*) FROM worker_jobs WHERE owner=? AND state IN ('waiting','running'))+
    (SELECT count(*) FROM preparations WHERE owner=? AND state IN ('waiting','running')) n`,owner,owner)!.n;
  return {at:now,reset,remote:window.state,paused:window.paused,until:window.until,daily,storage,projects,worker,attempts,
    queued,voiceQueued:voice.queued,uploads:uploads.n,reservations,nextOtherExpiry:elsewhere,
    speechEstimateMicros:speech?speechDay.seconds*speech.listenMicros+speechDay.characters*speech.speakMicros:undefined};
}
export type UsageReport=ReturnType<typeof usageReport>;
