import { appendChunk,createRecording,mediaFile,type Recording } from './local-media';
import { maxFileBytes } from '../../lib/carry/sources';

export type Take={recording:Recording;file:File;durable:boolean};
export type Result=(value:Take|undefined,message:string)=>void;
export function explainPermission(e:unknown) {
  if(e instanceof DOMException) {
    if(e.name==='NotAllowedError'||e.name==='SecurityError') return 'Access was denied. Allow it for this site in browser settings or choose Text or File.';
    if(e.name==='NotFoundError'||e.name==='OverconstrainedError') return 'This input is unavailable. Choose another device, Text or File.';
    if(e.name==='NotReadableError'||e.name==='AbortError') return 'This device is busy or disconnected. Check the input and try again.';
  }
  return 'Capture couldn’t start. Try a different device or import a file.';
}
export const endStream=(stream:MediaStream)=>stream.getTracks().forEach(track=>track.stop());
export type CaptureSession={stop:(notice?:string)=>void;pause?:(value:boolean)=>void;snap?:()=>void};
const warning='The full recording couldn’t be stored in this browser. Download it now before leaving.';

export async function record(owner:string,stream:MediaStream,elapsed:(seconds:number)=>void,finish:Result,signal:AbortSignal):Promise<CaptureSession> {
  const audio=new AudioContext({sampleRate:24000});
  try {
    await audio.audioWorklet.addModule('/voice-input.js');
    await audio.resume();
    signal.throwIfAborted();
    const r=createRecording(owner,'microphone',audio.sampleRate);
    const track=stream.getAudioTracks()[0];
    if(track.readyState!=='live') throw Error('No microphone.');
    const source=audio.createMediaStreamSource(stream);
    const processor=new AudioWorkletNode(audio,'carry-voice',{channelCount:1,channelCountMode:'explicit'});
    const frames:ArrayBuffer[]=[];
    let pending:ArrayBuffer[]=[],queued=0,stopped=false,paused=false,durable=true;
    let writes=Promise.resolve();
    const cap=Math.min(audio.sampleRate*120*2,maxFileBytes-44);
    function flush() {
      if(!queued) return;
      const chunk=new Uint8Array(queued);
      let offset=0;
      for(const frame of pending) {chunk.set(new Uint8Array(frame),offset);offset+=frame.byteLength;}
      pending=[];queued=0;
      const part=frames.length;
      frames.push(chunk.buffer);r.parts++;
      writes=writes.then(async()=>{
        if(!durable) return;
        try {await appendChunk(r,part,chunk.buffer);}
        catch {durable=false;stop(warning);}
      });
    }
    function stop(notice='') {
      if(stopped) return;
      stopped=true;
      audio.onstatechange=null;
      track.onended=track.onmute=null;
      processor.port.onmessage=null;processor.port.close();
      source.disconnect();processor.disconnect();endStream(stream);
      void audio.close().catch(()=>{});
      flush();
      void writes.then(()=>{
        if(!frames.length) finish(undefined,notice||'No sound captured. Record again or type a note.');
        else finish({recording:r,file:mediaFile(r,frames),durable},durable?notice:warning);
      });
    }
    track.onended=()=>stop('Microphone disconnected. Review what was captured.');
    track.onmute=()=>{if(!paused) stop('Microphone interrupted. Review what was captured.');};
    processor.onprocessorerror=()=>stop('The input was interrupted. Review the saved portion.');
    audio.onstatechange=()=>{if(audio.state!=='running'&&!stopped&&!paused) stop('Recording stopped when audio was interrupted.');};
    processor.port.onmessage=(event:MessageEvent<ArrayBuffer>)=>{
      if(paused||stopped) return;
      const body=event.data.slice(0,cap-r.bytes);
      if(body.byteLength) {pending.push(body);queued+=body.byteLength;r.bytes+=body.byteLength;}
      if(queued>=audio.sampleRate) {elapsed(r.bytes/(audio.sampleRate*2));flush();}
      if(r.bytes>=cap) stop('Two-minute limit reached. Review or save this recording.');
    };
    source.connect(processor).connect(audio.destination);
    return {stop,pause(value) {
      if(stopped) return;
      paused=value;track.enabled=!value;
      if(value) {flush();elapsed(r.bytes/(audio.sampleRate*2));}
    }};
  } catch(e) {
    void audio.close().catch(()=>{});
    throw e;
  }
}

export async function camera(owner:string,stream:MediaStream,video:HTMLVideoElement,finish:Result,signal:AbortSignal):Promise<CaptureSession> {
  video.srcObject=stream;
  await video.play();
  signal.throwIfAborted();
  const track=stream.getVideoTracks()[0];
  if(track.readyState!=='live') throw Error();
  let stopped=false;
  function release() {
    stopped=true;track.onended=track.onmute=null;
    endStream(stream);video.srcObject=null;
  }
  function stop(message='') {
    if(stopped) return;
    release();finish(undefined,message||'Camera off.');
  }
  track.onended=track.onmute=()=>stop('Camera disconnected. Choose another input or import an image.');
  return {stop,snap(){
    if(stopped) return;
    if(!video.videoWidth||!video.videoHeight) {stop('There was no image from this camera. Try again.');return;}
    const canvas=document.createElement('canvas');
    const scale=Math.min(1,2200/Math.max(video.videoWidth,video.videoHeight));
    canvas.width=Math.round(video.videoWidth*scale);canvas.height=Math.round(video.videoHeight*scale);
    try {canvas.getContext('2d')!.drawImage(video,0,0,canvas.width,canvas.height);}
    catch {stop('Unable to capture the frame. Try an image file.');return;}
    release();
    canvas.toBlob(async blob=>{
      if(!blob||blob.size>maxFileBytes) {finish(undefined,'Couldn’t prepare this photo. Try again.');return;}
      const r=createRecording(owner,'camera');
      const data=await blob.arrayBuffer();
      r.bytes=data.byteLength;r.parts=1;
      let durable=true;
      try {await appendChunk(r,0,data);} catch {durable=false;}
      finish({recording:r,file:mediaFile(r,[data]),durable},durable?'':'Storage unavailable. Download this photo before leaving.');
    },'image/jpeg',.9);
  }};
}
