import { useEffect,useRef,useState } from 'react';
import {Camera,Mic,Pause,Play,Square} from 'lucide-react';
import {type MediaKind,type Recording,recordings,recoverRecording,removeRecording} from './local-media';
import {camera,endStream,explainPermission,record,type CaptureSession,type Take} from './media-device';
import {base64} from './source-panel';
import {saveClip} from './clip-queue';
import {projectTitle} from '../../lib/carry/projects';
import type {Desk} from './use-desk';

const clock=(seconds:number)=>Math.floor(seconds/60)+':'+String(Math.floor(seconds)%60).padStart(2,'0');
const duration=(r:Recording)=>r.sampleRate?clock(r.bytes/(2*r.sampleRate)):'Photo';
type Props={desk:Desk;kind:MediaKind;title:string;text:string;space:string;task?:string;clear:()=>void};

export function MediaCapture({desk:d,kind,title,text,space,task,clear}:Props) {
  const {owner}=d.data;
  const voice=kind==='microphone';
  const [inputs,devices]=useState<MediaDeviceInfo[]>([]);
  const [selected,select]=useState('');
  const [status,update]=useState<'ready'|'request'|'live'|'paused'|'stopping'>('ready');
  const [seconds,time]=useState(0);
  const [message,notice]=useState('');
  const [warn,problem]=useState('');
  const [take,show]=useState<Take>();
  const [saved,list]=useState<Recording[]>([]);
  const [version,refresh]=useState(0);
  const [pending,wait]=useState(false);
  const [url,preview]=useState('');
  const [label,name]=useState('');
  const video=useRef<HTMLVideoElement>(null);
  const live=useRef<CaptureSession|undefined>(undefined);
  const request=useRef<AbortController|undefined>(undefined);
  const mounted=useRef(false);
  const project=d.data.spaces.find(s=>s.id===space);
  const idle=status==='ready';
  const allowed=!!(typeof navigator!=='undefined'&&typeof navigator.mediaDevices?.getUserMedia==='function'&&window.isSecureContext&&
    (!voice||('AudioContext' in window&&'AudioWorkletNode' in window)));
  const capture=voice?'Start recording':'Open camera';
  const type=voice?'audioinput':'videoinput';

  useEffect(()=>{
    let active=true;
    void recordings(owner).then(items=>{if(active) list(items.filter(r=>r.kind===kind));})
      .catch(()=>{if(active) problem('Browser storage is unavailable. Download a copy before leaving.');});
    return ()=>{active=false;};
  },[owner,kind,version]);
  useEffect(()=>{
    if(!take) {preview('');return;}
    const object=URL.createObjectURL(take.file);
    preview(object);
    return ()=>URL.revokeObjectURL(object);
  },[take]);
  useEffect(()=>{
    mounted.current=true;
    async function enumerate() {
      try {
        const options=(await navigator.mediaDevices?.enumerateDevices())??[];
        if(mounted.current) devices(options.filter(i=>i.kind===type&&i.deviceId));
      } catch { /* The default input is still available on explicit request. */ }
    }
    function interrupt() {
      request.current?.abort();request.current=undefined;
      if(live.current) live.current.stop('Capture interrupted. Review any local copy before continuing.');
      else if(mounted.current) update('ready');
    }
    function hide() {if(document.hidden) interrupt();}
    function access(e:StorageEvent) {if(!e.key||e.key==='carry:auth-event') interrupt();}
    void enumerate();
    navigator.mediaDevices?.addEventListener('devicechange',enumerate);
    window.addEventListener('pagehide',interrupt);
    window.addEventListener('storage',access);
    document.addEventListener('visibilitychange',hide);
    return ()=>{
      mounted.current=false;interrupt();
      navigator.mediaDevices?.removeEventListener('devicechange',enumerate);
      window.removeEventListener('pagehide',interrupt);
      window.removeEventListener('storage',access);
      document.removeEventListener('visibilitychange',hide);
    };
  },[type]);
  async function start() {
    if(!idle||live.current||request.current||pending||!allowed) return;
    const controller=new AbortController();request.current=controller;
    const {signal}=controller;
    problem('');notice('');update('request');time(0);
    let stream:MediaStream|undefined;
    try {
      const input=selected?{deviceId:{exact:selected}}:{};
      stream=await navigator.mediaDevices.getUserMedia(voice?
        {audio:{...input,channelCount:1},video:false}:{video:{...input,facingMode:selected?undefined:{ideal:'environment'}},audio:false});
      signal.throwIfAborted();
      signal.addEventListener('abort',()=>{if(stream) endStream(stream);},{once:true});
      const finish=(value:Take|undefined,hint:string)=>{
        if(!mounted.current) return;
        live.current=undefined;request.current=undefined;update('ready');
        show(value);refresh(n=>n+1);
        if(value&&!value.durable) problem(hint);
        else notice(hint||(value?'Saved in this browser. Only you can review it here.':'Capture stopped.'));
      };
      name(stream.getTracks()[0].label||(voice?'Microphone':'Camera'));
      const session=voice?await record(owner,stream,time,finish,signal):await camera(owner,stream,video.current!,finish,signal);
      if(signal.aborted) {session.stop();return;}
      live.current=session;
      update('live');
      const available=await navigator.mediaDevices.enumerateDevices().catch(()=>[]);
      if(mounted.current) devices(available.filter(i=>i.kind===type&&i.deviceId));
    } catch(e) {
      if(stream) endStream(stream);
      if(mounted.current&&request.current===controller) {
        problem(explainPermission(e));request.current=undefined;update('ready');
      }
    }
  }
  async function reopen(item:Recording) {
    wait(true);problem('');notice('');
    try {show({recording:item,file:await recoverRecording(item),durable:true});}
    catch {problem('Couldn’t recover this copy. Refresh the list to check for changes.');refresh(n=>n+1);}
    finally {wait(false);}
  }
  async function discard(replace=false) {
    if(!take||pending) return;
    try {
      await removeRecording(take.recording);
      show(undefined);problem('');notice('Local copy discarded.');refresh(n=>n+1);
      if(replace&&mounted.current) void start();
    } catch {problem('Unable to remove the browser copy. Check access to storage.');}
  }
  async function send() {
    if(!take||pending||!d.online||d.busy||space&&!project) return;
    wait(true);problem('');notice('');
    try {
      const {file,recording:r}=take;
      if(take.durable) await recoverRecording(r);
      const original={name:file.name,bytes:file.size,...await base64(file)};
      if(!mounted.current||d.expired) return;
      const item=await saveClip(d.data,{kind:'capture',space:space||undefined,task:task||undefined,origin:kind,capturedAt:r.start,title,
        body:{kind:'file',text,original}},r);
      let cleared=true;
      try {await removeRecording(r);} catch {cleared=false;}
      if(!mounted.current) return;
      show(undefined);refresh(n=>n+1);clear();
      if(!cleared) problem('Also saved as a browser copy. You can discard it after sync.');
      notice('Queued in this browser. Waiting for Carry.');
      const res=await d.deliver(item,true);
      if(res?.receipt) notice(res.receipt.note?'Saved in the project.':'Saved in your private inbox.');
    } catch {problem('Couldn’t queue this copy. Check the local capture and Sync status before retrying.');}
    finally {if(mounted.current) wait(false);}
  }
  return <section className="web-capture" aria-label={voice?'Voice capture':'Camera capture'}>
    <p>{voice?'Record up to two minutes with permission from everyone present.':'Check the scene before taking a photo.'} A local copy stays in this browser until you send or discard it. Switching away stops capture.</p>
    {!voice&&<video ref={video} autoPlay muted playsInline hidden={idle}/>}
    {!allowed&&<p role="alert">This browser can’t start capture here. Use a secure connection in a supported browser, type a note or import a file.</p>}
    {idle&&!take&&<>
      {!!inputs.length&&<label>{voice?'Microphone':'Camera'}<select value={selected} onChange={e=>select(e.target.value)}>
        <option value="">Default input</option>
        {inputs.map((i,index)=><option key={i.deviceId} value={i.deviceId}>{i.label||'Input '+(index+1)}</option>)}
      </select></label>}
      <button type="button" className="btn primary" disabled={pending||!allowed} onClick={start}>{voice?<Mic/>:<Camera/>}{capture}</button>
    </>}
    {status==='request'&&<div className="desk-actions"><span role="status">Waiting for {voice?'microphone':'camera'}…</span>
      <button type="button" className="btn" onClick={()=>{request.current?.abort();request.current=undefined;update('ready');}}>Cancel</button></div>}
    {status==='stopping'&&<p role="status">Saving on this device…</p>}
    {(status==='live'||status==='paused')&&<>
      <strong role="status" className={status==='live'?'recording':''}>{status==='paused'?'Paused':voice?'Recording':'Camera on'} · {label}</strong>
      <div className="desk-actions">
        {voice?<><time>{clock(seconds)} / 2:00</time>
          <button type="button" className="btn" onClick={()=>{
            live.current?.pause?.(status==='live');update(status==='live'?'paused':'live');
          }}>{status==='live'?<><Pause/>Pause</>:<><Play/>Resume</>}</button></>:
          <button type="button" className="btn primary" onClick={()=>{update('stopping');live.current?.snap?.();}}><Camera/>Take photo</button>}
        <button type="button" className="btn" onClick={()=>{update('stopping');live.current?.stop();}}><Square/>{voice?'Stop recording':'Turn camera off'}</button>
      </div>
    </>}
    {warn&&<p role="alert">{warn}</p>}
    {message&&<p role="status">{message}</p>}
    {take&&url&&<>
      {voice?<audio aria-label="Play local recording" src={url} controls preload="metadata"/>:<img alt="Local photo" src={url}/>}
      <a href={url} download={take.file.name}>Download {voice?'recording':'photo'} · {duration(take.recording)}</a>
      <div className="desk-actions">
        <button className="text-btn" type="button" disabled={pending} onClick={()=>discard(true)}>Discard and retake</button>
        <button className="text-btn" type="button" disabled={pending} onClick={()=>discard()}>Discard local copy</button>
        {take.durable&&<button className="btn" type="button" disabled={pending} onClick={()=>{show(undefined);notice('Saved in this browser.');}}>Keep on this device</button>}
      </div>
      <small>Sending uploads the original and your typed note to {space?project?projectTitle(d.data.spaces,project):'an unavailable project':'your private Carry inbox'}.
        {voice&&' Transcription is unavailable. No audio will go to a speech provider.'}</small>
      <button type="button" className="btn primary" disabled={pending||d.busy||!d.online||!!space&&!project} onClick={send}>
        {pending?'Saving…':space?'Send to project':'Send to Carry inbox'}</button>
    </>}
    {!take&&idle&&!!saved.length&&<div>
      <h4>Only in this browser</h4>
      {saved.map(r=><button type="button" className="find-result" key={r.id} disabled={pending} onClick={()=>reopen(r)}>
        <strong>Review {voice?'recording':'photo'} · {new Date(r.start).toLocaleString()}</strong><small>{duration(r)} · Local copy</small>
      </button>)}
    </div>}
  </section>;
}
