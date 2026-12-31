import {z} from 'zod';
import {type FindGateway,findGateway,limitedResponse} from './partner-gateway.ts';
import type {Transcript,VoiceClip} from './voice.ts';

const nonnegative=z.number().finite().nonnegative();
const word=z.object({
  word:z.string().max(1024),punctuated_word:z.string().max(1024).optional(),start:nonnegative,end:nonnegative,
  confidence:nonnegative.max(1),
});
const transcript=z.object({metadata:z.object({duration:nonnegative}),results:z.object({
  channels:z.array(z.object({alternatives:z.array(z.object({
    transcript:z.string().max(24_000),words:z.array(word).max(5000).optional(),
  })).min(1)})).min(1),
})});
export type VoiceProcessor={
  listen:(audio:Buffer,mime:string,language:VoiceClip['language'],signal:AbortSignal)=>Promise<Transcript>;
  speak:(text:string,signal:AbortSignal)=>Promise<Buffer>;
};
export type SpeechConnector=(key:string)=>Promise<VoiceProcessor>;

export function gatewaySpeech(discover:FindGateway=findGateway,request:typeof fetch=fetch):SpeechConnector {
  return async key=>{
    const root=await discover('deepgram',key);
    return {
      async listen(audio,mime,language,signal) {
        const params=new URLSearchParams({model:'nova-3',language,smart_format:'true',mip_opt_out:'true'});
        const response=await request(root+'/v1/listen?'+params,{method:'POST',redirect:'error',signal,
          headers:{'Content-Type':mime,'Accept':'application/json'},body:Uint8Array.from(audio)});
        const data=transcript.parse(JSON.parse((await limitedResponse(response,3_000_000)).toString('utf8')));
        const result=data.results.channels[0].alternatives[0];
        const parts=result.words?.map(w=>{
          if(w.end<w.start||w.end>data.metadata.duration+2)throw Error('Unusable timing information.');
          return {words:w.punctuated_word??w.word,at:w.start,length:w.end-w.start,confidence:w.confidence};
        });
        return {text:result.transcript.trim(),parts,at:Date.now(),by:'Deepgram'};
      },
      async speak(text,signal) {
        const params=new URLSearchParams({model:'aura-2-thalia-en',encoding:'mp3',mip_opt_out:'true'});
        const response=await request(root+'/v1/speak?'+params,{method:'POST',redirect:'error',signal,
          headers:{'Content-Type':'application/json','Accept':'audio/mpeg'},body:JSON.stringify({text})});
        const bytes=await limitedResponse(response,4_194_304);
        if(bytes.length<4||!(bytes.subarray(0,3).equals(Buffer.from('ID3'))||bytes[0]===255&&(bytes[1]&224)===224))
          throw Error('Playback could not be verified.');
        return bytes;
      },
    };
  };
}
