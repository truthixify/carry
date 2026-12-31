import {removePrepared,requireOnline} from '../app/offline-archive';
import { recordings,removeRecording } from '../app/local-media';
import { forgetClip,listClips } from '../app/clip-queue';

function keys(owner:string) {
  const prefixes=['carry:private:v1:','carry:proposal:','carry:withdraw:v1:','carry:pdf:v1:'].map(p=>p+owner+':');
  return Object.keys(localStorage).filter(key=>prefixes.some(p=>key.startsWith(p)));
}
export async function pendingLocal(owner:string) {
  return keys(owner).length+(await recordings(owner)).length+(await listClips({owner})).length;
}
export async function clearLocal(owner:string) {
  await removePrepared(owner);
  for(const item of await recordings(owner)) await removeRecording(item);
  for(const item of await listClips({owner})) await forgetClip(item);
  for(const key of keys(owner)) localStorage.removeItem(key);
}
export function signalSignOut() {
  requireOnline();
  try {localStorage.setItem('carry:auth-event',crypto.randomUUID())} catch {}
}
export const pendingKey='carry:removal-check';
export function removalAttempt():{owner:string;reference:string}|undefined {
  try {
    const raw=sessionStorage.getItem(pendingKey);
    const value=raw&&JSON.parse(raw);
    if(typeof value?.owner==='string'&&typeof value.reference==='string') return value;
  } catch {}
}
