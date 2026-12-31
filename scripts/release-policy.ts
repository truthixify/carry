import {z} from 'zod';
import {version} from '../lib/carry/contract.ts';

const digest=z.string().regex(/^[0-9a-f]{64}$/);
const artifact=z.strictObject({
  id:z.string(), version:z.string(), build:z.number().int().positive(), schema:z.number().int(),
  origin:z.string(), scheme:z.string(), debug:z.boolean(), sha256:digest,
});
const tests=z.strictObject({passed:z.number().int().positive(), failed:z.literal(0), skipped:z.literal(0)});
const configuration=z.strictObject({
  environment:z.enum(['integration','release']), identity:z.literal('workos'),
  origin:z.string(), callback:z.string(),
  service:z.strictObject({version:z.string(),schema:z.number().int(),sha256:digest}),
  apple:artifact,
});
const plan=configuration.extend({
  checks:z.strictObject({iPhone:tests,iPad:tests,web:tests,service:tests}),
});

export function checkConfiguration(raw:unknown) {
  const parsed=configuration.safeParse(raw);
  if(!parsed.success) throw new Error('Incomplete build metadata or unexpected settings.');
  const p=parsed.data;
  const url=URL.parse(p.origin);
  if(!url || url.protocol!=='https:' || url.origin!==p.origin || p.callback!==p.origin+'/auth/callback')
    throw new Error('Expected an exact HTTPS origin and registered WorkOS return URL.');
  const debug=p.environment==='integration';
  if(p.service.schema!==version) throw new Error('Service schema mismatch.');
  const client=p.apple;
  if(client.schema!==p.service.schema) throw new Error('Client schema mismatch.');
  if(client.version!==p.service.version.split('.').slice(0,2).join('.')) throw new Error('Version mismatch.');
  if(client.debug!==debug || client.id!=='app.carrynotes.workspace'+(debug?'.dev':'') ||
      client.origin!==p.origin) throw new Error('Client and service environments differ.');
  if(client.scheme!==(debug?'carrynotes-dev':'carrynotes')) throw new Error('Wrong sign-in return scheme.');
  return p;
}

export function checkRelease(raw:unknown) {
  const parsed=plan.safeParse(raw);
  if(!parsed.success) throw new Error('Incomplete build metadata, failed tests or unexpected settings.');
  const {checks,...config}=parsed.data;
  return {...checkConfiguration(config),checks};
}

// Count isolated XCTest methods too, whether @MainActor shares the line or stands alone.
export function nativeMethods(source:string) {
  const method=/^\s*(?:@MainActor\s+)?func\s+(test\w+)\s*\(\s*\)/gm;
  return Array.from(source.matchAll(method),match=>match[1]);
}

export function requireSuite(expected:string[], reported:string[]) {
  const names=new Set(reported);
  if(!expected.length || expected.length!==reported.length || names.size!==reported.length ||
      new Set(expected).size!==expected.length || expected.some(name=>!names.has(name))) {
    throw new Error('Run the entire native test suite for this build. Missing, extra or duplicate tests.');
  }
}
