import { test } from '@playwright/test';
import { randomBytes } from 'node:crypto';
import { citedVersions } from '../tests/cited-versions';

test('a reordered citation survives splitting, formatted paste, table undo and full restore',async({page})=>{
  await citedVersions(page,{handle:'study-'+randomBytes(6).toString('hex'),password:randomBytes(18).toString('hex')});
});
