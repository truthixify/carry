import assert from 'node:assert/strict';
import {isolatedUI} from './isolated-ui.ts';

// Destructive checks use only the local, simulator-only development service.
const device=process.env.CARRY_REMOVAL_DEVICE;
assert(device==='iPhone'||device==='iPad');
await isolatedUI([[device,'testDeleteFromSettingsAndReadReceiptAfterLaunch']],{removed:true});
