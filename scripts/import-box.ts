import { createInterface } from 'node:readline/promises';
import { Writable } from 'node:stream';
import { Store } from '../lib/server/store.ts';
import { boxSource, discoverBox } from '../lib/server/box.ts';

// Do not echo the code or selected file IDs in a terminal recording.
const quiet = new Writable({
  write(_chunk, _encoding, done) {
    done();
  },
});
const input = createInterface({ input: process.stdin, output: quiet, terminal: !!process.stdin.isTTY });
async function ask(prompt: string) {
  process.stdout.write(prompt);
  const answer = await input.question('');
  process.stdout.write('\n');
  return answer.trim();
}
const store = new Store();
try {
  const code = await ask('One-time import code from the target workspace (hidden) > ');
  store.checkImport(code);
  const briefID = await ask('Approved Box brief file ID (.txt, hidden) > ');
  const tableID = await ask('Approved Box table file ID (.csv, hidden) > ');
  const gateway = await discoverBox();
  const brief = await boxSource(gateway, 'brief', briefID);
  const table = await boxSource(gateway, 'table', tableID);
  store.importSources(code, brief, table);
  console.log('Linked both Box revisions. Check the highlighted passages in Carry.');
} catch {
  console.error(
    'Import stopped. Check the code, Sprite connector, file access and expected format. Existing sources are unchanged.',
  );
  process.exitCode = 1;
} finally {
  input.close();
  store.db.close();
}
