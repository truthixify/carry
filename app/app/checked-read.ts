import { useEffect, useState } from 'react';
import type { Request, Reply } from '../../lib/carry/contract';
import { call } from '../carry-client';
import type { Desk } from './use-desk';

type Check=Extract<Request,{action:'portable'|'searchWorkspace'|'sharedContent'|'passage'|'resume'|'readClip'}>;
type Checked={key:string;value?:Reply;error?:string};
// A response belongs to one query at one account version. Don't keep the
// previous excerpt visible while the next request checks access.
export function useChecked(d:Desk,request:Check|undefined,delay=0) {
  const [checked,setChecked]=useState<Checked>();
  const [nonce,retry]=useState(0);
  const query=JSON.stringify(request);
  const key=d.data.cursor+'/'+nonce+'/'+query;
  useEffect(()=>{
    if(!query) return;
    let epoch=0;
    const run=async()=>{
      const id=++epoch;
      setChecked(undefined);
      if(document.hidden) return;
      if(!navigator.onLine) {setChecked({key,error:'Reconnect to check access.'});return;}
      try {
        const value=await call(JSON.parse(query));
        if(epoch===id) setChecked({key,value});
      } catch(e) {
        if(epoch===id) setChecked({key,error:e instanceof Error?e.message:'Could not check this reference.'});
      }
    };
    const timer=window.setTimeout(run,delay);
    document.addEventListener('visibilitychange',run);
    for(const event of ['online','offline','focus','pageshow']) window.addEventListener(event,run);
    return ()=>{
      epoch++;clearTimeout(timer);
      document.removeEventListener('visibilitychange',run);
      for(const event of ['online','offline','focus','pageshow']) window.removeEventListener(event,run);
    };
  },[key,query,delay]);
  const result=checked?.key===key&&d.online?checked:undefined;
  return {value:result?.value,error:d.online?result?.error:'Reconnect to check access.',retry:()=>{void d.refresh();retry(n=>n+1);}};
}
