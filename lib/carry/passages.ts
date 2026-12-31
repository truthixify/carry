import type { Database } from './database.ts';
import { sourceHead } from './source-store.ts';
import { excerpt,type SourceSpot,type Passage } from './navigation.ts';
import type { SourceMeta,SourceDetails } from './sources.ts';
import { CarryError } from './problem.ts';

export function readable(db:Database,owner:string,space:string) {
  return db.one<{state:string}>(`SELECT coalesce(p.state,'active') state FROM spaces s
    LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id WHERE s.owner=? AND s.id=?`,owner,space)?.state;
}
export function passage(db:Database,owner:string,space:string,source:SourceSpot):Passage {
  const unavailable=(state:Passage['state'],reason:string):Passage=>({source,state,access:'none',reason});
  const opened=readable(db,owner,space);
  if(opened!=='active'&&opened!=='archived')
    return unavailable('removed','The project is no longer available. Check Archive & Trash or choose another project.');
  const head=sourceHead(db,owner,source.file);
  if(!head) return unavailable('removed','The source is missing. Import a permitted copy and choose a new reference.');
  if(head.space!==space)
    return unavailable('moved','This reference belongs to another project. Choose a source in this project.');
  if(head.access==='removed') return unavailable('removed','The provider removed this file. Restore it there or choose another reference.');
  if(head.access!=='active')
    return unavailable('unavailable','Access ended. Reconnect the original account or replace this reference with an available file.');
  const row=db.one<{meta:string;details:string}>('SELECT meta,details FROM source_versions WHERE owner=? AND file=? AND revision=?',
    owner,source.file,source.revision);
  if(!row) return unavailable('removed','This revision is unavailable. Compare the current file before choosing a replacement.');
  const data=JSON.parse(row.details) as SourceDetails,meta=JSON.parse(row.meta) as SourceMeta;
  const section=data.locations[source.part];
  const {start,end}=source;
  if(!section||start>=end||end>section.text.length||end-start>16000||!section.text.slice(start,end).isWellFormed())
    return unavailable('unindexed','The saved passage is unavailable. Select text from a readable version.');
  const latest=source.revision===head.revision;
  const moved=head.connection&&db.one<{status:string}>(`SELECT json_extract(detail,'$.status') status FROM box_connections
    WHERE owner=? AND id=? AND space=?`,owner,head.connection,space)?.status==='moved';
  return {source,state:latest?'current':'older',access:opened==='archived'?'archive':'project',
    title:meta.name,where:[section.heading,section.label,'Characters '+(start+1)+'–'+end].filter(Boolean).join(' · '),
    reason:moved?'This file moved. You still have access to the saved revision. Open the current file to check its new location.':
      latest?'This is the current version.':'A later version is available. This is the saved passage.',
    current:head.revision,excerpt:excerpt(section.text,start,end,240)};
}
export function requirePassage(db:Database,owner:string,space:string,ref:SourceSpot) {
  const result=passage(db,owner,space,ref);
  if(result.access!=='project'||!result.excerpt?.match.trim())
    throw new CarryError(409,'passage_unavailable',result.access==='none'?result.reason:'Select a readable passage in an active project.');
}
