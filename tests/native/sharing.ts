// Four different people use identical note titles. Only the owner, through
// an explicit invitation, gives each participant a view of the shared note.
import { strict as assert } from 'node:assert';
import { resolve } from 'node:path';
import { chromium,expect } from '@playwright/test';
import { begin,dialogue,feedback,openAddress,panel,preview } from '../sharing-journey.ts';
import { state } from '../evidence-journey.ts';
import { type Role } from '../../lib/carry/sharing.ts';
import { Devices,sampleUser } from './devices.ts';
import { RecoveryRelay,origin } from './relay.ts';

const devices=new Devices();
await devices.check();
assert((await devices.checkApple(['iPhone','iPad']))>=16);
const relay=new RecoveryRelay(devices.directory);
const browser=await chromium.launch();
const build=process.argv[2]?resolve(process.argv[2]):undefined;
try {
  await relay.start(build);
  const owner=await browser.newPage({baseURL:origin});
  await begin(owner,devices.user);
  const personal=async(role:Role)=>{
    const page=await browser.newPage({baseURL:origin});
    const user=sampleUser();
    await begin(page,user);
    const address=await openAddress(page);
    await page.close();
    await feedback(owner);
    await preview(owner,address,role);
    await dialogue(owner,'Send invitation').click();
    await expect(panel(owner)).toContainText('Invitation sent inside Carry.');
    await dialogue(owner,'Close').click();
    return {user,address};
  };
  const commenter=await personal('commenter'),editor=await personal('editor'),viewer=await personal('viewer');
  devices.user=commenter.user;
  await devices.apple('iPhone','testCommentOnSharedNote');
  devices.user=editor.user;
  await devices.apple('iPhone','testProposeSharedParagraph');
  assert.equal((await state(owner)).notes[0].revision,1);
  await relay.restart(build);
  await devices.apple('iPhone','testSendSharedParagraph');
  const saved=await state(owner);
  assert.equal(saved.notes[0].revision,2);
  assert.equal(saved.notes[0].blocks[0].text,'The first reading was clear at noon.');
  devices.user=viewer.user;
  await devices.apple('iPad','testReadSharedNote');
  await owner.reload();
  await expect(owner.getByLabel('Note text',{exact:true})).toHaveValue('The first reading was clear at noon.');
  await dialogueAfterEdit();
  async function dialogueAfterEdit(){
    await owner.getByRole('button',{name:'Note options'}).click();
    await dialogue(owner,'Feedback & sharing').click();
    await expect(panel(owner)).toContainText('When exactly?');
    await expect(panel(owner)).toContainText('Just after noon.');
    await dialogue(owner,'Resolve question').click();
    await expect(dialogue(owner,'Reopen question')).toBeVisible();
    await dialogue(owner,'All feedback').click();
    await dialogue(owner,'Sent').click();
    const row=owner.locator('.share-entry').filter({hasText:viewer.address});
    await row.getByRole('button',{name:'Remove access'}).click();
    await row.getByRole('button',{name:'Confirm remove access'}).click();
    await expect(panel(owner)).toContainText('Access removed.');
  }
  await relay.restart(build);
  await devices.apple('iPad','testLostAccessToNote');
  assert.deepEqual(relay.errors,[]);
  console.log('Four accounts, two restarts, one attributed discussion and an explicitly revoked viewer.');
} finally {
  await browser.close();
  await relay.close();
}
