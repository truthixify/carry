import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { promisify } from 'node:util';
import { z } from 'zod';

function normalized(value:unknown) {
  const url=z.url().safeParse(value);
  if(!url.success) throw new Error('Check the connector configuration.');
  const base=new URL(url.data);
  if(!['http:','https:'].includes(base.protocol)||base.username||base.password||base.search||base.hash)
    throw new Error('Check the connector configuration.');
  return base.href.replace(/\/$/,'');
}

export function gatewayFrom(result:unknown) {
  const found=z.object({
    match:z.literal('connected'),
    connector:z.object({gateway_base_url:z.url(),provider:z.literal('box').optional()}),
  }).safeParse(result);
  if(!found.success) throw new Error('A connected Box gateway is required.');
  return normalized(found.data.connector.gateway_base_url);
}

export class MissingBoxGateway extends Error {}

// A private selector pins one Sprite connection without storing a gateway URL in a client or project.
export function connectedBox(result:unknown) {
  const found=z.object({connections:z.array(z.unknown())}).safeParse(result);
  if(!found.success) throw new Error('Could not read the Sprite connection list.');
  const gateways=new Map<string,string>();
  const duplicate=new Set<string>();
  for(const entry of found.data.connections) {
    const parsed=z.object({provider:z.literal('box'),gateway_base_url:z.string()}).safeParse(entry);
    if(!parsed.success) continue;
    let route:string;
    try {route=normalized(parsed.data.gateway_base_url).replace(/\/2\.0$/,'')} catch {continue}
    const key=createHash('sha256').update(route).digest('hex');
    if(gateways.has(key)) duplicate.add(key);
    gateways.set(key,route);
  }
  for(const key of duplicate) gateways.delete(key);
  return gateways;
}
export function selectedBox(result:unknown,selector:string) {
  const route=connectedBox(result).get(selector);
  if(!route) throw new MissingBoxGateway('The selected Box connector is no longer available.');
  return route;
}

async function query(args:string[]) {
  const {stdout}=await promisify(execFile)('sprite-env',['connectors',...args],{timeout:10000,maxBuffer:4_000_000});
  return JSON.parse(stdout) as unknown;
}
export async function boxSelectors() {
  return [...connectedBox(await query(['list'])).keys()];
}
export async function discoverBox(selector?:string) {
  return selector===undefined
    ? gatewayFrom(await query(['find','box']))
    : selectedBox(await query(['list']),selector);
}
