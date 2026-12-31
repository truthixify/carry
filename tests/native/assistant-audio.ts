// Prepare controlled speech, silence and repeatable noise for the two local
// Apple simulators. The directory must be new so no existing clip is changed.
import {mkdirSync,statSync,unlinkSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {join,resolve} from 'node:path';
import assert from 'node:assert/strict';

const folder=resolve('tmp/assistant-audio-'+Date.now());
mkdirSync(folder,{mode:0o700});
const request='What should I do before my meeting?';
const wav=(name:string)=>join(folder,name+'.wav');
function convert(name:string,args:string[]) {
  execFileSync('ffmpeg',['-nostdin','-v','error','-n',...args,'-ar','16000','-ac','1','-c:a','pcm_s16le',wav(name)]);
  assert(statSync(wav(name)).size>16000);
}
for(const [name,voice] of [['en-US','Samantha'],['en-GB','Daniel'],['en-AU','Karen']]){
  const aiff=join(folder,name+'.aiff');
  execFileSync('/usr/bin/say',['-v',voice,'-o',aiff,request]);
  convert(name,['-i',aiff]);
  unlinkSync(aiff);
}
convert('noise',['-i',wav('en-US'),'-f','lavfi','-i','anoisesrc=c=white:a=0.2:r=16000:s=418',
  '-filter_complex','amix=inputs=2:duration=shortest']);
convert('silence',['-f','lavfi','-i','anullsrc=r=16000:cl=mono:d=2']);
console.log(folder);
