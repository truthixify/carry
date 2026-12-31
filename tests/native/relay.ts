// Test process only. There is no fault switch or proxy in the shipped server.
import { createServer } from 'node:http';
import { spawn, type ChildProcess } from 'node:child_process';
import { once } from 'node:events';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { strict as assert } from 'node:assert';
import { request, type DeviceLabel, type Reply, type Request, type Write } from '../../lib/carry/contract.ts';

export const origin = 'http://127.0.0.1:42772';
const endpoint = origin+'/api/carry';

type Fault = 'offline' | 'before' | 'drop' | 'reject';
type Attempt = { label:DeviceLabel; write:Write; receipt?:Reply['receipt']; fault?:Fault };

export class RecoveryRelay {
  private backend?:ChildProcess;
  private serviceOnly=false;
  interruptParts=false;
  observing?:()=>void;
  // A repeatable link model for the two local simulator processes. Charge
  // 150 ms each way plus transmission time for the raw JSON body. No OS
  // settings change, no artificial delay on login or any real service.
  constrained=false;
  readonly transfers:{label:DeviceLabel;action:'save'|'watchChanges'|'read';up:number;down:number}[]=[];
  interruptUpload=false;
  dropRemovalReceipt=false;
  failStatus=false;
  workspaceQueries=0;
  afterHelpReceipt?:(body:string)=>Promise<void>;
  readonly help:{action:'serviceStatus'|'support';authenticated:boolean;sent:boolean;lost:boolean;ok:boolean}[]=[];
  readonly removals:{label?:DeviceLabel;kind:string;status:number;lost:boolean;confirmed:boolean;authenticated:boolean}[]=[];
  dropUploadReceipt=false;
  dropStudyReceipt=false;
  dropFocusAcceptance=false;
  dropAnswerReceipt=false;
  readonly preparedAnswers:{operation:string;lost:boolean;receipt:NonNullable<Reply['receipt']>}[]=[];
  readonly focusChanges:{kind:string;operation:string;lost:boolean;receipt:NonNullable<Reply['receipt']>}[]=[];
  testPublication?:string;
  readonly school:{action:string;kind:string;operation:string;lost:boolean;receipt:Reply['receipt']}[]=[];
  readonly uploads:{id:string;step:string;offset?:number;length?:number;lost?:boolean;receipt?:Reply['receipt'];status?:number}[]=[];
  voiceRequests=0;
  readonly parts:{label:DeviceLabel;offset:number;length:number;file:string;dropped:boolean}[]=[];
  private devices = new Map<string,DeviceLabel>();
  afterDroppedSave?: (label:DeviceLabel)=>Promise<void>;
  beforeReadReply?: (label:DeviceLabel,reply:Reply)=>Promise<void>;
  readonly counts:{device:DeviceLabel;action:'countText'|'cancelCount';status:number}[] = [];
  readonly saves:Attempt[] = [];
  readonly resolutions:{input:Extract<Request,{action:'resolve'}>; receipt:NonNullable<Reply['receipt']>}[]=[];
  readonly histories = new Map<DeviceLabel,NonNullable<Reply['history']>>();
  readonly options:{status:number;identity?:string}[]=[];
  readonly faults = new Map<DeviceLabel,Fault>();
  readonly denied:{device:DeviceLabel;action:string;status:number}[]=[];
  readonly errors:string[] = [];
  private readonly watches=new Set<AbortController>();
  get watching(){return this.watches.size}
  private directory:string;
  constructor(directory:string) { this.directory=directory; }

  private relay = createServer(async(req,res) => {
    let phase='read request';
    let watch:AbortController|undefined;
    try {
      if(req.method!=='POST' || req.url!=='/api/carry' || req.headers['x-carry-client']!=='native') {
        res.writeHead(404).end();
        return;
      }
      const chunks:Buffer[]=[];
      for await (const chunk of req) chunks.push(chunk);
      phase='decode request';
      const raw = Buffer.concat(chunks).toString();
      const input = request.parse(JSON.parse(raw));
      const authorization = req.headers.authorization ?? '';
      if(input.action==='voice')this.voiceRequests++;
      if(input.action==='searchWorkspace'&&input.query.length>0)this.workspaceQueries++;
      if(input.action==='serviceStatus'&&this.failStatus){
        this.help.push({action:input.action,authenticated:!!authorization,sent:false,lost:true,ok:false});
        this.failStatus=false;
        res.destroy();return;
      }
      const label = this.devices.get(authorization);
      const fault = label && this.faults.get(label);
      if(input.action==='watchChanges'){
        // The simulator can leave the foreground mid-wait. Release that
        // long poll as soon as its client disconnects, including at shutdown.
        watch=new AbortController();
        this.watches.add(watch);
        res.once('close',()=>{if(!res.writableEnded)watch?.abort()});
        if(res.destroyed)watch.abort();
        if(label==='iPad')this.observing?.();
      }
      if(input.action==='filePart'&&label){
        const dropped=this.interruptParts&&input.offset===2*192*1024;
        this.parts.push({label,offset:input.offset,length:input.length,file:input.file,dropped});
        if(dropped){res.destroy();return;}
      }
      // An isolated UI run may resume with a device session issued before the
      // relay restarted. Keep the requested interruption active in that case.
      const upload:RecoveryRelay['uploads'][number]|undefined=input.action==='uploadClip'&&(label||this.interruptUpload) ? {
        id:input.transfer,step:input.command.kind,
        ...(input.command.kind==='part'&&{offset:input.command.offset,length:Buffer.byteLength(input.command.data,'base64')})
      }:undefined;
      if(upload) {
        this.uploads.push(upload);
        if(this.interruptUpload&&upload.offset===192*1024){upload.lost=true;res.destroy();return;}
      }
      const attempt:Attempt|undefined = input.action==='save' && label ? {label,write:input,fault} : undefined;
      if (attempt) this.saves.push(attempt);
      if (fault==='offline' || (attempt && fault==='before')) {
        res.destroy();
        return;
      }
      if (attempt && fault==='reject') {
        res.writeHead(413,{'content-type':'application/json'}).end(JSON.stringify({code:'size',message:'Save too large. Your draft stays here.'}));
        return;
      }
      const timed=label && (input.action==='save'||input.action==='watchChanges'||input.action==='read');
      if (timed && this.constrained) await delay(150+Math.ceil(Buffer.byteLength(raw)*8000/256000));
      phase='forward '+input.action;
      const sync=req.headers['x-carry-sync'];
      const response = await fetch(endpoint,{method:'POST',redirect:'error',body:raw,signal:watch?.signal,
        headers:{'x-carry-client':'native','x-carry':'v1','content-type':'application/json',authorization,
          ...(typeof sync==='string'&&{'x-carry-sync':sync})}});
      phase='decode '+input.action+' response '+response.status;
      const payload = await response.text();
      const reply:Reply = JSON.parse(payload);
      if(input.action==='serviceStatus'||input.action==='support'){
        const message=input.action==='support'?input.message:undefined;
        const accepted=!!message&&!!reply.support&&!!this.afterHelpReceipt;
        this.help.push({action:input.action,authenticated:!!authorization,sent:!!message,lost:accepted,ok:response.ok});
        if(accepted&&message&&this.afterHelpReceipt){
          const run=this.afterHelpReceipt;
          this.afterHelpReceipt=undefined;
          await run(message.body);
          res.destroy();
          return;
        }
      }
      if(input.action==='account'){
        const kind=input.change.kind;
        const lost=this.dropRemovalReceipt&&kind==='remove'&&!!reply.removal;
        this.removals.push({label,kind,status:response.status,lost,authenticated:!!authorization,confirmed:!!reply.removal||reply.deviceRemoved===true});
        if(lost){this.dropRemovalReceipt=false;res.destroy();return;}
      }
      if(input.action==='office'&&input.command.kind==='publish'&&reply.office?.studio?.code)
        this.testPublication=reply.office.studio.code;
      if(input.action==='decision' && input.command.kind==='prepare' && input.command.proposal.answer && reply.receipt) {
        const lost=this.dropAnswerReceipt;
        this.preparedAnswers.push({operation:input.operation,lost,receipt:reply.receipt});
        if(lost){res.destroy();return;}
      }
      if(input.action==='focus' && reply.receipt) {
        const kind=input.command.kind, lost=this.dropFocusAcceptance && kind==='accept';
        this.focusChanges.push({kind,operation:input.operation,lost,receipt:reply.receipt});
        if(lost){res.destroy();return;}
      }
      if((input.action==='lecture'||input.action==='practice'||input.action==='paper'||input.action==='tool')&&reply.receipt){
        const study=input;
        const lost=this.dropStudyReceipt;
        this.school.push({action:study.action,kind:study.action==='tool'?study.kind:study.command.kind,operation:study.operation,lost,receipt:reply.receipt});
        if(lost){res.destroy();return}
      }
      if(upload){
        upload.status=response.status;
        upload.receipt=reply.receipt;
        if(upload.step==='finish'&&reply.receipt&&this.dropUploadReceipt){
          upload.lost=true;res.destroy();return;
        }
      }
      if (label && response.status===401) this.denied.push({device:label,action:input.action,status:response.status});
      if (input.action==='resolve' && label && reply.receipt) this.resolutions.push({input,receipt:reply.receipt});
      if (label && (input.action==='countText' || input.action==='cancelCount')) {
        this.counts.push({device:label,action:input.action,status:response.status});
      }
      if (input.action==='history' && label && reply.history) this.histories.set(label,reply.history);
      if (input.action==='options') this.options.push({status:response.status,identity:reply.identity});
      if ('label' in input && reply.token) this.devices.set('Bearer '+reply.token,input.label);
      if (attempt) {
        attempt.receipt = reply.receipt;
        // Break the connection only once the real service acknowledges its transaction.
        if (fault==='drop' && reply.receipt?.operation===attempt.write.operation) {
          this.faults.set(attempt.label,'offline');
          res.destroy();
          if (this.afterDroppedSave) await this.afterDroppedSave(attempt.label);
          return;
        }
      }
      phase='return '+input.action;
      if (timed) {
        const up=Buffer.byteLength(raw),down=Buffer.byteLength(payload);
        this.transfers.push({label,action:input.action,up,down});
        if (this.constrained) await delay(150+Math.ceil(down*8000/1000000));
      }
      if (label && input.action==='read') await this.beforeReadReply?.(label,reply);
      res.writeHead(response.status,{'content-type':'application/json','cache-control':'no-store'}).end(payload);
    } catch (error) {
      if(watch?.signal.aborted && error instanceof Error && error.name==='AbortError')return;
      const code = (error as NodeJS.ErrnoException).code || (error as Error).name;
      this.errors.push(phase+' · '+code+' · '+(req.complete?'complete':'incomplete')+' request');
      res.writeHead(500).end();
    } finally {
      if(watch)this.watches.delete(watch);
    }
  });

  async startServiceOnly() {
    this.serviceOnly=true;
    await this.start();
  }

  async start(build?:string) {
    this.relay.listen(42773,'127.0.0.1');
    await once(this.relay,'listening');
    await this.restart(build);
  }

  private async stopBackend() {
    if (this.backend && this.backend.exitCode===null && this.backend.signalCode===null) {
      const ended=once(this.backend,'exit');
      this.backend.kill('SIGTERM');
      await ended;
    }
  }

  async restart(build?:string) {
    await this.stopBackend();
    const args=this.serviceOnly ? ['tests/native/loopback-service.ts'] :
      ['node_modules/next/dist/bin/next','start','--hostname','127.0.0.1','--port','42772'];
    this.backend=spawn(process.execPath,args,{
      cwd:build,
      env:{NODE_ENV:'production',PATH:process.env.PATH,HOME:process.env.HOME,NEXT_TELEMETRY_DISABLED:'1',CARRY_IDENTITY:'development',
        CARRY_APP_ENV:'test',CARRY_ORIGIN:'',CARRY_PREVIEW:'0',WORKOS_API_KEY:'',WORKOS_CLIENT_ID:'',
        CARRY_DB:':memory:',CARRY_ACCOUNTS_DB:join(this.directory,'accounts.sqlite')},stdio:['ignore','pipe','ignore']
    });
    let started = '';
    this.backend.stdout!.on('data',v=>{ if (started.length<2000) started+=v.toString(); });
    for(let i=0;i<200;i++) {
      if (this.backend.exitCode!==null) throw new Error('Test server failed to start on 42772.');
      if (started.includes('Ready')) {
        const response = await fetch(endpoint,{method:'POST',headers:{'content-type':'application/json','x-carry':'v1'},
          body:JSON.stringify({action:'options'})});
        assert.equal((await response.json() as Reply).identity,'development');
        return;
      }
      await delay(100);
    }
    throw new Error('Test service did not report ready.');
  }

  async close() {
    this.relay.close();
    for(const watch of this.watches)watch.abort();
    this.relay.closeAllConnections();
    await this.stopBackend();
  }
}
