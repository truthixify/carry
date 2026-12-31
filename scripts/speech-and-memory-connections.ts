// Sprite operator command. Print only opaque selectors, never gateway addresses.
import {listedGateways} from '../lib/carry/partner-gateway.ts';
const provider=process.argv[2];
if((provider!=='deepgram'&&provider!=='pinecone')||process.argv.length!==3) {
  console.error('Usage: node scripts/speech-and-memory-connections.ts deepgram|pinecone');
  process.exitCode=1;
} else {
  try {
    const choices=await listedGateways(provider);
    if(!choices.size)console.log('No unambiguous connected gateway is visible to this Sprite.');
    for(const selector of choices.keys())console.log(selector);
  } catch {
    console.error('Check access to the Sprite connector list.');
    process.exitCode=1;
  }
}
