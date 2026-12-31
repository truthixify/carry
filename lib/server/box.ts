export { discoverBox, gatewayFrom } from '../carry/box-gateway.ts';
import { z } from 'zod';
import { readSource } from './sources.ts';
import type { SourceKind } from '../model.ts';

const limit = 65536;
const metadata = z.object({
  id: z.string(),
  name: z.string().max(255),
  size: z.number().int().positive().max(limit),
  file_version: z.object({ id: z.string().regex(/^\d+$/) }),
});

async function bounded(response: Response) {
  if (!response.ok || !response.body || Number(response.headers.get('content-length')) > limit)
    throw new Error('File unavailable or too large.');
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > limit) {
      await reader.cancel();
      throw new Error('File too large.');
    }
    chunks.push(value);
  }
  return new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks));
}

// Only the Sprite-side importer supplies a gateway. The browser never chooses a URL.
export async function boxSource(gateway: string, kind: SourceKind, id: string, request = fetch) {
  if (!/^\d+$/.test(id)) throw new Error('Expected a Box file ID.');
  const path = gateway.replace(/\/2\.0$/, '') + '/2.0/files/' + id;
  const options = { signal: AbortSignal.timeout(15000), redirect: 'manual' as const };
  const meta = await request(path + '?fields=id,name,size,file_version', options);
  const file = metadata.parse(JSON.parse(await bounded(meta)));
  if (file.id !== id || !file.name.toLowerCase().endsWith(kind === 'brief' ? '.txt' : '.csv'))
    throw new Error('The selected Box file does not match this source.');
  const version = file.file_version.id;
  let content = await request(path + '/content?version=' + version, options);
  if (content.status === 302) {
    const location = new URL(content.headers.get('location') || '');
    if (
      location.protocol !== 'https:' ||
      !location.hostname.endsWith('.boxcloud.com') ||
      location.username ||
      location.password ||
      location.port
    )
      throw new Error('Unexpected download host.');
    content = await request(location.href, options);
  }
  const text = await bounded(content);
  if (Buffer.byteLength(text) !== file.size) throw new Error('The file was incomplete.');
  const source = readSource('methods', kind, text, file.name, 'box', version);
  if (source.problem) throw new Error('Check the text or table format.');
  return source;
}
