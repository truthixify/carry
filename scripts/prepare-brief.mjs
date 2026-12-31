// Appended to the fixed brief reader by the operator. A marker persists only
// the random ticket. The authorized checkpoint lives in the service database.
import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

try {
  let raw='';
  for await(const chunk of process.stdin.setEncoding('utf8')) {
    raw+=chunk;
    if(raw.length>600000) throw new Error();
  }
  const start=performance.now();
  const before=process.cpuUsage();
  const {ticket,attempt,until,brief}=JSON.parse(raw);
  const uuid=/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
  if(!uuid.test(ticket)||!uuid.test(attempt)||!Number.isSafeInteger(until)||Date.now()>=until) throw new Error();
  const reading=brief?readBrief(brief):undefined;
  const dir=join(homedir(),'.carry-preparations');
  mkdirSync(dir,{recursive:true,mode:0o700});
  const file=join(dir,ticket);
  const markerFound=existsSync(file);
  if(!markerFound) writeFileSync(file,ticket,{flag:'wx',mode:0o600});
  if(readFileSync(file,'utf8')!==ticket||Date.now()>=until) throw new Error();
  const time=process.cpuUsage(before);
  process.stdout.write(JSON.stringify({ticket,attempt,reading,markerFound,markerBytes:Buffer.byteLength(ticket),
    cpuMs:Math.ceil((time.user+time.system)/1000),elapsedMs:Math.ceil(performance.now()-start)})+'\n');
} catch {process.exitCode=1;}
