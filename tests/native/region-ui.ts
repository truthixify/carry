import {strict as assert} from 'node:assert';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPhone','testFrenchAcrossPhoneDraftRelaunch'],
  ['iPad','testTabletReadsOnlySavedTextAndChoosesArabic'],
  ['iPhone','testPhoneReceivesLanguageWithLocalSelection'],
],account=>{
  assert.equal(account.library?.profile?.values.language,'ar');
  assert.equal(account.library?.profile?.values.systemLanguage,false);
  assert.equal(account.library?.profile?.values.responseLanguage,'fr');
  assert.equal(account.library?.profile?.values.transcription,'system');
  assert.equal(account.notes.length,1);
  assert.equal(account.notes[0].revision,1);
  assert.equal(account.notes[0].blocks[0].text,'The first reading was clear.');
  return 'Both interface and response languages changed independently in the app. The additional text stayed in the phone draft.';
});
