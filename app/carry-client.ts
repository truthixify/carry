import type { Reply, Request } from '../lib/carry/contract';
import { CarryError } from '../lib/carry/problem';

export async function call(command: Request): Promise<Reply> {
  let response: Response;
  let reply: Reply;
  try {
    response = await fetch('/api/carry',{
      method:'POST', headers:{'Content-Type':'application/json','X-Carry':'v1'},
      body:JSON.stringify(command), cache:'no-store', signal:AbortSignal.timeout(command.action==='portable'?120000:command.action==='importSource'||command.action==='clip'?40000:16000),
    });
    reply = await response.json();
  } catch {
    if(command.action==='readSource') {
      const row=await (await import('./app/offline-archive')).useSource(command);
      if(row) return {sourceFile:row};
    }
    throw new CarryError(0,'offline','Carry couldn’t connect. Check your connection and try again.');
  }
  if (!response.ok) throw new CarryError(response.status,reply.code ?? 'failed',reply.message ?? 'Try again later.');
  return reply;
}
