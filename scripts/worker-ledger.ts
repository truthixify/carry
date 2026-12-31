import { lstatSync } from 'node:fs';
import { isAbsolute } from 'node:path';
import { z } from 'zod';
import { Database } from '../lib/carry/database.ts';
import { confirmRemoval, reportWorker, reserveWorker, retireWorker } from '../lib/carry/personal-worker.ts';
import { allowPreparations } from '../lib/carry/preparation-store.ts';
import { takeJob,renewJob,loadWork,recordWork,publishWork,failJob,leaseSchema,responseSchema,meterSchema,usageTarget,applyUsage } from '../lib/carry/preparation-run.ts';
import { claimText, finishText, grantChecks, withdrawChecks } from '../lib/carry/text-dispatch.ts';

// This is a database command over a private operator channel, never an HTTP
// route. Its only standard output is a reply to the dispatcher on that channel.
const owner=z.uuid(),mode=z.enum(['private','simulation']);
const binding={name:z.string().regex(/^carry-[a-f0-9]{22}$/),binding:z.uuid()};
const scope={owner,mode,...binding,until:z.int().positive()};
const limits=z.strictObject({slots:z.int().positive(),totalCents:z.int().positive(),perWorkerCents:z.int().positive(),until:z.int().positive()});
const command=z.discriminatedUnion('action',[
  z.strictObject({action:z.literal('usageTarget'),owner}),
  z.strictObject({action:z.literal('sessionUsage'),owner,binding:z.uuid(),end:z.number().nonnegative()}),
  z.strictObject({action:z.literal('sessionGrant'),owner,mode,until:z.int().positive(),ceilingCents:z.int().positive()}),
  z.strictObject({action:z.literal('sessionWithdraw'),owner}),
  z.strictObject({action:z.literal('takeSession'),owner,mode,limits}),
  z.strictObject({action:z.literal('renewSession'),run:leaseSchema}),
  z.strictObject({action:z.literal('loadSession'),run:leaseSchema}),
  z.strictObject({action:z.literal('recordSession'),run:leaseSchema,result:responseSchema,meter:meterSchema.optional()}),
  z.strictObject({action:z.literal('publishSession'),run:leaseSchema}),
  z.strictObject({action:z.literal('failSession'),run:leaseSchema,reason:z.enum(['invalid','unavailable','capacity'])}),
  z.strictObject({action:z.literal('grant'),owner,mode,expires:z.int().positive()}),
  z.strictObject({action:z.literal('withdraw'),owner}),
  z.strictObject({action:z.literal('reserve'),owner,mode,limits}),
  z.strictObject({action:z.literal('report'),owner,limits,binding:binding.binding,lease:z.uuid(),
    status:z.enum(['ready','sleeping','waking','capacity','unavailable'])}),
  z.strictObject({action:z.literal('claim'),...scope}),
  z.strictObject({action:z.literal('finish'),...scope,run:z.strictObject({ticket:z.uuid(),lease:z.uuid(),until:z.int().positive()}),
    result:z.strictObject({words:z.int().nonnegative(),characters:z.int().positive()}).optional()}),
  z.strictObject({action:z.literal('retire'),owner,replace:z.boolean()}),
  z.strictObject({action:z.literal('removed'),owner,...binding}),
]);
export type LedgerCommand=z.input<typeof command>;
export type Ledger=(command:LedgerCommand)=>Promise<unknown>;

export function runLedger(db:Database,input:unknown) {
  const c=command.parse(input);
  switch(c.action) {
    case 'usageTarget':return usageTarget(db,c.owner)??null;
    case 'sessionUsage':return applyUsage(db,c.owner,c.binding,c.end);
    case 'sessionGrant':allowPreparations(db,c.owner,c);return true;
    case 'sessionWithdraw':allowPreparations(db,c.owner);return true;
    case 'takeSession':return takeJob(db,c.owner,c.mode,c.limits);
    case 'renewSession':return renewJob(db,c.run);
    case 'loadSession':return loadWork(db,c.run).then(work=>work??null);
    case 'recordSession':return recordWork(db,c.run,c.result,c.meter);
    case 'publishSession':return publishWork(db,c.run);
    case 'failSession':return failJob(db,c.run,c.reason);
    case 'grant':grantChecks(db,c.owner,c.mode,c.expires);return true;
    case 'withdraw':withdrawChecks(db,c.owner);return true;
    case 'reserve':return reserveWorker(db,c.owner,c.limits,c.mode);
    case 'report':return reportWorker(db,c.owner,c.limits,c,c.status);
    case 'claim':return claimText(db,c)??null;
    case 'finish':return finishText(db,c,c.run,c.result);
    case 'retire':return retireWorker(db,c.owner,c.replace);
    case 'removed':confirmRemoval(db,c.owner,c);return true;
  }
}

if(import.meta.main) {
  try {
    const file=process.env.CARRY_ACCOUNTS_DB;
    if(process.argv.length!==3 || process.argv[2]!=='--stdin' || process.stdout.isTTY || process.stdin.isTTY ||
      !file || !isAbsolute(file) || !file.endsWith('.sqlite') || !lstatSync(file).isFile())
      throw new Error();
    // A remote process can start before its input arrives. Await the pipe's
    // end and bound the command while it is being received.
    let raw='';
    for await(const chunk of process.stdin.setEncoding('utf8')) {
      raw+=chunk;
      if(raw.length>8192) throw new Error();
    }
    const db=new Database();
    try {process.stdout.write(JSON.stringify(await runLedger(db,JSON.parse(raw)))+'\n');}
    finally {db.close();}
  } catch {
    console.error('Worker ledger command was not confirmed.');
    process.exitCode=1;
  }
}
