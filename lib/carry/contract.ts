import {uploadRequest,type UploadStatus} from './capture.ts';
import {getFilePart,reportPack,type FilePart,type PackStatus} from './offline.ts';
import { z } from 'zod';
import { preparationRequest } from './preparation.ts';
import { importRequest,transferRequest,type TransferReply } from './transfer.ts';
import { searchRequest, passageRequest, checkpointRequest, resumeRequest, type SearchPage, type Passage, type ReturnPoint } from './navigation.ts';
import { sheet,type InkPage } from './paper.ts';
import { alertRequest,applePushRequest,type ApplePushReceipt } from './alerts.ts';
import { focusRequest } from './focus.ts';
import { calendarRequest } from './calendar.ts';
import { clipRequest, readClip, type ClipView } from './capture.ts';
import { importSource, attachSource, readSource, findSources, type SourceView, type SourceMatch } from './sources.ts';
import { evidenceRequest } from './evidence.ts';
import { boxRequest, boxTransfer, inspectBox, verifyBoxCopy, type BoxCheck, type BoxSelection } from './box.ts';
import { decisionRequest } from './decisions.ts';
import { documentCommand } from './document.ts';
import { collaborate, previewShare, sharedContent, sharingList, type Room, type SharePlan, type Sharing } from './sharing.ts';
import { overview, projectChange, exportRequest, type Organization, type Library, type Inventory, type ProjectExport } from './projects.ts';

export const version = 1;
export const maxBody = 100_000;
const id = z.uuid();
const label = z.enum(['Web', 'iPhone', 'iPad']);
const name = z.string().trim().min(1).max(100);
const title = z.string().trim().max(200);
const text = z.string().max(maxBody);
const base = z.int().nonnegative();
const source = z.strictObject({
  id, revision: z.string().min(1).max(128), locator: z.string().min(1).max(256),
});
export const block = z.looseObject({ id, kind: z.string().min(1).max(64) }).superRefine((v, ctx) => {
  if (v.kind === 'text' && !text.safeParse(v.text).success)
    ctx.addIssue({ code: 'custom', message: 'Invalid text block.' });
});
export type Block = z.infer<typeof block>;
export type { InkPage } from './paper.ts';
const pages = z.array(sheet).max(100).refine(p=>new Set(p.map(s=>s.id)).size===p.length).optional();
const commands=z.array(documentCommand).min(1).max(100);
const sections=z.array(block).min(1).max(500);
export const note = z.strictObject({
  id, space: id, title, pages, blocks: z.array(block).max(500), revision: base.positive(),
  updatedAt: z.int(), updatedBy: label, device: id,
  commands:commands.optional(),fromRevision:base.positive().optional(),
});
export type Note = z.infer<typeof note>;
export type Space = { id: string; title: string; organization?: Organization };
export type DeviceLabel = z.infer<typeof label>;
export type Device = { id: string; label: DeviceLabel; seen: number };
export type WorkerStatus = 'disabled' | 'waiting' | 'provisioning' | 'ready' | 'sleeping' | 'waking' |
  'unavailable' | 'capacity' | 'retired';
export type CheckMode = 'private'|'simulation';
export type TextCount = {words:number; characters:number};
export type WorkerJob = {
  operation:string; note:string; revision:number; state:'waiting'|'done'|'cancelled'; saved:boolean;
  check?:CheckMode; running?:boolean; result?:TextCount;
};
export type Worker = { status: WorkerStatus; checkedAt?: number; jobs?: WorkerJob[]; checks?:CheckMode };

const mutation = { owner: id, operation: id };
const body = { title, text };
const write = z.strictObject({
  action: z.literal('save'), ...mutation, note: id, space: id, block: id,
  ...body, base, pages, spaceTitle: name.optional(), source: source.optional(),
  blocks:sections.optional(),commands:commands.optional(),
});
export type Write = z.infer<typeof write>;
const credentials = {
  handle: z.string().trim().regex(/^[a-zA-Z0-9_.-]{3,40}$/).transform(v => v.toLowerCase()),
  password: z.string().min(10).max(256), label,
};
import {toolRequest} from './switchbook.ts';
import {paperRequest} from './paper-twin.ts';
import {officeRequest,type OfficeReply} from './office.ts';
import {practiceRequest} from './practice.ts';
import {lectureRequest} from './lecture.ts';
import {memoryRequest,type MemoryPage} from './memory.ts';
import {voiceRequest,type VoiceReply} from './voice.ts';
import { settingsRequest,type AccountInfo,type RemovalReceipt } from './settings.ts';
import { contact,type ContactStatus } from './contact.ts';
export const request = z.discriminatedUnion('action', [
  toolRequest,paperRequest,officeRequest,practiceRequest,lectureRequest,memoryRequest,voiceRequest,contact,settingsRequest,
  z.strictObject({ action: z.literal('options') }),
  z.strictObject({ action: z.literal('serviceStatus') }),
  z.strictObject({ action: z.literal('register'), ...credentials, invitation: z.string().trim().max(128).optional() }),
  z.strictObject({ action: z.literal('signIn'), ...credentials }),
  z.strictObject({ action: z.literal('recover'), ...credentials, recovery: z.string().trim().min(1).max(128) }),
  z.strictObject({ action: z.literal('exchange'), ticket: z.string().min(20).max(128), verifier: z.string().min(43).max(128), label }),
  z.strictObject({ action: z.literal('signOut'), everywhere: z.boolean().optional() }),
  z.strictObject({ action: z.literal('revoke'), owner: id, device: id }),
  z.strictObject({ action: z.literal('read'), cursor: z.string().max(100).optional() }),
  z.strictObject({ action:z.literal('watchChanges'),device:id,cursor:z.string().min(1).max(100) }),
  z.strictObject({ action: z.literal('changes'), cursor: z.string().max(100) }),
  z.strictObject({ action: z.literal('history'), note: id, before: base.optional() }),
  z.strictObject({ action:z.literal('comparison'),owner:id,review:id,base:base.positive() }),
  z.strictObject({ action: z.literal('revision'), owner:id, note:id, revision:base.positive(), originals:z.literal(true).optional() }),
  z.strictObject({ action: z.literal('revise'), ...mutation, note:id, base:base.positive(),
    revision:base.positive(), command:z.enum(['undo','restore']) }),
  z.strictObject({ action: z.literal('receipt'), operation: id }),
  z.strictObject({ action: z.literal('space'), ...mutation, space: id, title: name }),
  z.strictObject({ action: z.literal('renameSpace'), ...mutation, space: id, title: name, previous: name }),
  transferRequest, importRequest, preparationRequest, searchRequest, passageRequest, checkpointRequest, resumeRequest,
  uploadRequest,getFilePart,reportPack,applePushRequest,alertRequest,focusRequest, calendarRequest, clipRequest, readClip,
  collaborate, previewShare, sharedContent, sharingList,
  write, projectChange, overview, exportRequest, decisionRequest, inspectBox, verifyBoxCopy, boxRequest, boxTransfer, evidenceRequest, importSource, readSource, findSources, attachSource,
  z.strictObject({ action: z.literal('countText'), ...mutation, note:id, base:base.positive(),
    mode:z.enum(['private','simulation']) }),
  z.strictObject({ action: z.literal('cancelCount'), ...mutation, job:id }),
  z.strictObject({ action: z.literal('remove'), ...mutation, note: id, base: base.positive() }),
  z.strictObject({
    action: z.literal('blocks'), ...mutation, note: id, base: base.positive(), blocks: z.array(block).min(1).max(500),
  }),
  z.strictObject({
    action: z.literal('resolve'), ...mutation, review: id, base, choice: z.enum(['mine','theirs','combine','copy']),
    title: title.optional(), text: text.optional(), copy: id.optional(), document:z.boolean().optional(),
    blocks:sections.optional(), keepOriginals:z.literal(true).optional(),
  }),
]);
export type Request = z.infer<typeof request>;
export type Mutation = Extract<Request, { operation: string; owner: string }>;
export type Review = {
  id: string; write: Write; device: string; author: DeviceLabel;
  member?:string; invitation?:string; accessVersion?:number;
  createdAt: number; reason: 'overlap' | 'removed';
};
export type Receipt = {
  operation: string; action: Mutation['action']; at: number; device: string;
  calendar?:string;calendarVersion?:number;calendarIndex?:number;
  alertVersion?:number;
  tool?:string;toolVersion?:number;
  pageBatch?:string;paperScan?:string;paperVersion?:number;
  practice?:string;practiceVersion?:number;
  lecture?:string;lectureVersion?:number;
  focus?:string;focusVersion?:number;ignored?:boolean;
  invitation?:string; thread?:string; clip?:string; preparation?:string;
  note?: string; space?:string; revision?: number; review?: string; decision?:string; file?:string; fileRevision?:string; connection?:string; source?: Write['source'];
};
export type Account = {
  syncTag?:string;
  offlineUntil?:number;
  version: 1; owner: string; name: string; identity: 'development' | 'invite' | 'workos'; device: string;
  devices: Device[]; spaces: Space[]; notes: Note[]; reviews: Review[];
  cursor: string; worker: Worker; library?:Library;
};
export type Delta = {
  cursor: string; notes: Note[]; removed: string[]; spaces: Space[]; reviews: Review[];
  devices: Device[]; worker: Worker; library?:Library; hiddenSpaces?:string[];
};
// Only included when replay returns a newer snapshot than the original acknowledgement.
export type SaveBase = { note:string; block:string; revision:number; title:string; text:string; blocks?:Block[] };
export type Reply = {
  office?:OfficeReply;
  memory?:MemoryPage;
  voice?:VoiceReply;
  changed?:boolean;
  sync?:import('./apple-sync.ts').SyncPatch;syncOffer?:import('./apple-sync.ts').SyncOffer;
  upload?:UploadStatus;
  filePart?:FilePart; packStatus?:PackStatus;
  applePush?:ApplePushReceipt;
  serviceStatus?:import('./health.ts').ServiceStatus;
  support?:ContactStatus; accountInfo?:AccountInfo; removal?:RemovalReceipt; deviceRemoved?:boolean;
  personalCopy?:import('./settings.ts').PersonalCopy;
  personalPart?:import('./settings.ts').PersonalPart;
  portable?:TransferReply;
  results?:SearchPage; passage?:Passage; resume?:ReturnPoint;
  clip?:ClipView;
  sharing?:Sharing; sharePlan?:SharePlan; room?:Room;
  sourceFile?:SourceView; matches?:SourceMatch[]; boxSelection?:BoxSelection; boxCheck?:BoxCheck;
  originals?:{note:string;space:string;revision:number;block:string;
    accepted:{title:string;text:string;author:DeviceLabel};proposed:{title:string;text:string;author:DeviceLabel}};
  comparison?:{revision:number;title:string;blocks:Block[]};
  saveBase?:SaveBase; inventory?:Inventory; project?:ProjectExport; versionNote?:Note;
  data?: Account; changes?: Delta; unchanged?: boolean; receipt?: Receipt; history?: (Note & {hasOriginals?:true})[];
  accountHint?:string;sessionExpiresAt?:number;
  testAccounts?: boolean; recovery?: string; token?: string; identity?: Account['identity'] | 'unavailable';
  message?: string; code?: string;
};

export function editable(n: Note) {
  return n.blocks.find(b => b.kind === 'text' && typeof b.text === 'string');
}
export function firstText(n: Note) {
  return String(editable(n)?.text ?? '');
}
export function displayTitle(n: Pick<Note,'title'>) {
  return n.title.trim() || 'Untitled note';
}
export function safeDestination(value?: string | null): string {
  if(value==='/account/removal'||value==='/account/settings') return value;
  if(typeof value!=='string'||value.length>153||/[\s#\\]/.test(value)) return '/app';
  const project=/^\/app\?space=([0-9a-f-]{36})$/.exec(value);
  if(project&&id.safeParse(project[1]).success) return value;
  const target=/^\/app\/([0-9a-f-]{36})(?:\?(?:revision=[1-9]\d{0,9}|question=([0-9a-f-]{36})&space=([0-9a-f-]{36})))?$/.exec(value);
  return target&&target.slice(1).every(v=>v===undefined||id.safeParse(v).success)?value:'/app';
}
