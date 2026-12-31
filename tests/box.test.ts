import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { boxSource, gatewayFrom } from '../lib/server/box.ts';
import { Store } from '../lib/server/store.ts';

const gateway = 'https://gateway.example.test/box';
const text = 'Brief\nExplain the exclusion of incomplete responses.';
const csv = 'Status,Count\nUsable responses,40';
function fake(file: string, name: string, redirect?: string) {
  const calls: string[] = [];
  const request: typeof fetch = async (input, options) => {
    const url = String(input);
    calls.push(url);
    assert.equal(options?.redirect, 'manual');
    assert.equal(options?.headers, undefined);
    if (url.includes('?fields=')) {
      return Response.json({ id: '42', name, size: Buffer.byteLength(file), file_version: { id: '123' } });
    }
    if (redirect && url.includes('/content?')) return Response.redirect(redirect);
    return new Response(file);
  };
  return { calls, request };
}

test('simulated connector discovery requires connected status and a usable gateway', () => {
  assert.throws(() => gatewayFrom({ match: 'restricted' }), /connected/);
  assert.equal(gatewayFrom({ match: 'connected', connector: { gateway_base_url: gateway + '/' } }), gateway);
});

test('simulated Box download pins the revision and rejects unrelated redirect hosts and unexpected formats', async () => {
  const redirect = 'https://dl.boxcloud.com/sample';
  const { request, calls } = fake(text, 'brief.txt', redirect);
  const brief = await boxSource(gateway, 'brief', '42', request);
  assert.deepEqual(calls, [
    gateway + '/2.0/files/42?fields=id,name,size,file_version',
    gateway + '/2.0/files/42/content?version=123',
    redirect,
  ]);
  assert.equal(brief.revision, '123');
  assert.equal(brief.rows[brief.anchor][0], text.split('\n')[1]);
  await assert.rejects(
    boxSource(gateway, 'brief', '42', fake(text, 'brief.txt', 'https://example.test').request),
    /host/,
  );
  await assert.rejects(boxSource(gateway, 'table', '42', request), /does not match/);
  await assert.rejects(boxSource(gateway, 'brief', '42', fake('wrong brief', 'x.txt').request), /format/);
  await assert.rejects(
    boxSource(gateway, 'brief', '42', async () => new Response('', { status: 403 })),
    /unavailable/,
  );
});

test('simulated Box import needs a distinct single-use code and replaces both sources atomically', async () => {
  const store = new Store(':memory:');
  const { token, reply } = store.execute({ action: 'start', label: 'Computer' });
  const space = reply!.data.space.id;
  const code = store.execute({ action: 'code', kind: 'box', space }, token).reply!.invite!.code;
  assert.throws(() => store.execute({ action: 'join', label: 'Phone', code }), /expired/);
  const brief = await boxSource(gateway, 'brief', '42', fake(text, 'brief.txt').request);
  const table = await boxSource(gateway, 'table', '42', fake(csv, 'table.csv').request);
  const read = () => store.execute({ action: 'read', space }, token).reply!.data;
  assert.throws(() => store.importSources(code, brief, { ...table, problem: 'Incomplete' }));
  assert.equal(read().space.sources.brief.origin, 'sample');
  store.importSources(code, brief, table);
  assert.equal(read().space.sources.table.origin, 'box');
  assert.equal(read().space.sources.brief.filename, 'brief.txt');
  assert.equal(read().suggestion!.evidence, text.split('\n')[1]);
  assert.throws(() => store.importSources(code, brief, table), /expired/);
  store.db.close();
});
