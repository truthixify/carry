import { collaborate,type Collaboration,type Command } from '../../lib/carry/sharing';

// Save only the words someone typed themselves. A read-only paragraph, original
// file or earlier reply never becomes a persistent guest copy on this device.
export type Contribution=Collaboration&{command:Extract<Command,{kind:'edit'}>};
const prefix=(owner:string)=>'carry:proposal:'+owner+':';
const key=(input:Contribution)=>prefix(input.owner)+input.operation;
export function unsent(owner:string) {
  const local:Contribution[]=[];
  try {
    for(let i=0;i<localStorage.length;i++) {
      const name=localStorage.key(i);
      if(!name?.startsWith(prefix(owner))) continue;
      try {
        const entry=collaborate.safeParse(JSON.parse(localStorage.getItem(name)!));
        if(entry.success&&entry.data.owner===owner&&entry.data.command.kind==='edit'&&
          name===key({...entry.data,command:entry.data.command}))
          local.push({...entry.data,command:entry.data.command});
      } catch { /* Leave unrelated and unreadable records untouched. */ }
    }
  } catch {return local;}
  return local;
}
export function keepContribution(input:Contribution,remove=false) {
  try {
    if(remove) localStorage.removeItem(key(input));
    else localStorage.setItem(key(input),JSON.stringify(input));
    return localStorage.getItem(key(input))===(remove?null:JSON.stringify(input));
  } catch {return false;}
}
