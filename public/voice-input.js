// Only the active page receives PCM. No external requests or audible monitoring.
class CarryVoiceInput extends AudioWorkletProcessor {
  process(inputs) {
    const channel=inputs[0]?.[0];
    if(channel?.length) {
      const bytes=new ArrayBuffer(channel.length*2),view=new DataView(bytes);
      for(let i=0;i<channel.length;i++) {
        const value=Math.max(-1,Math.min(1,channel[i]));
        view.setInt16(i*2,Math.round(value*(value<0?32768:32767)),true);
      }
      this.port.postMessage(bytes,[bytes]);
    }
    return true;
  }
}
registerProcessor('carry-voice',CarryVoiceInput);
