// Server operator only. This reads the private Sprite inventory without contacting Box.
import {configuredBoxes} from '../lib/carry/box-bindings.ts';
import {boxSelectors} from '../lib/carry/box-gateway.ts';

try {
  const selectors=await boxSelectors();
  if(process.argv.length===2) {
    if(!selectors.length) console.log('No unambiguous connected Box gateways are visible to this Sprite.');
    for(const selector of selectors) console.log(selector);
  } else if(process.argv.length===3&&process.argv[2]==='--check') {
    const config=configuredBoxes(process.env.CARRY_BOX_BINDINGS??'[]');
    const found=config.rows.filter(row=>selectors.includes(row.connector)).length;
    if(config.invalid) console.error('Check the binding format, duplicate accounts and duplicate selectors.');
    console.log(`Matched ${found} of ${config.rows.length} valid Box bindings. Account identities and routes still need verification.`);
    if(config.invalid||!found||found!==config.rows.length) process.exitCode=1;
  } else {
    console.error('Usage: node scripts/box-connections.ts [--check]');
    process.exitCode=1;
  }
} catch {
  console.error('Check Sprite access to the connector list.');
  process.exitCode=1;
}
