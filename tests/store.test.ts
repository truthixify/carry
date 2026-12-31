import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Store, Problem } from '../lib/server/store.ts';
import { createSpace, sampleSource, suggest } from '../lib/server/sources.ts';

function setup(db = new Store(':memory:')) {
  const { token, reply } = db.execute({ action: 'start', label: 'Computer' });
  const space = reply!.data.space.id;
  function pair() {
    const code = db.execute({ action: 'code', space, kind: 'pair' }, token).reply!.invite!.code;
    const phone = db.execute({ action: 'join', label: 'Phone', code });
    return { phone: phone.token!, code, result: phone.reply!.data };
  }
  function read(using = token) {
    return db.execute({ action: 'read', space }, using).reply!.data.space;
  }
  const edit = {
    action: 'edit' as const,
    space,
    source: 'brief' as const,
    operation: randomUUID(),
    section: '3.2',
    text: 'A new explanation.',
    base: 1,
  };
  return { db, token: token!, space, read, pair, edit };
}

test('the task links to a real passage and is withdrawn if the brief cannot be opened', () => {
  const data = createSpace('methods');
  const brief = data.sources.brief;
  const suggestion = suggest(data)!;
  assert.equal(suggestion.section, '3.2');
  assert.equal(brief.rows[brief.anchor][0], suggestion.evidence);
  assert.match(suggestion.evidence, /incomplete responses/);
  assert.deepEqual(data.sources.table.rows[data.sources.table.anchor], ['Usable responses', '40']);
  data.sources.brief = sampleSource('methods', 'brief', () => {
    throw new Error('Missing file');
  });
  assert.match(data.sources.brief.problem!, /restore.*retry/i);
  assert.equal(suggest(data), null);
});

test('a paired phone resumes at the selected source and section and changes only its destination', () => {
  const { db, token, space, read, pair, edit } = setup();
  db.execute({ action: 'focus', space, section: '3.3', source: 'table' }, token);
  const { phone, result } = pair();
  assert.deepEqual(result.space.focus, { section: '3.3', source: 'table' });
  assert.deepEqual(result.space.question, read().question);
  const before = read().sections;
  db.execute({ ...edit, section: '3.3', source: 'table' }, phone);
  assert.deepEqual(read().sections.slice(0, 2), before.slice(0, 2));
  assert.equal(read().sections[2].text, edit.text);
  assert.equal(read().activity[0].device, 'Phone');
  assert.deepEqual(read().activity[0].citation, {
    title: 'Survey responses',
    origin: 'sample',
    revision: 'A',
    line: 4,
  });
});

test('a different account cannot read, edit, create a code for, or select the owner’s space', () => {
  const { db, space, edit, read } = setup();
  const other = db.execute({ action: 'start', label: 'Phone' }).token;
  const hidden = (e: unknown) => e instanceof Problem && e.status === 404;
  assert.throws(() => db.execute({ action: 'read', space }, other), hidden);
  assert.throws(() => db.execute({ action: 'open', space }, other), hidden);
  assert.throws(() => db.execute({ action: 'code', space, kind: 'pair' }, other), hidden);
  assert.throws(() => db.execute(edit, other), hidden);
  assert.equal(read().version, 1);
});

test('a repeated delivery is idempotent after another device saved, a stale edit is never applied', () => {
  const { db, read, token, pair, edit } = setup();
  const { phone } = pair();
  db.execute(edit, phone);
  db.execute({ ...edit, base: 2, text: 'Computer edit', operation: randomUUID() }, token);
  assert.equal(db.execute(edit, phone).reply!.conflict, false);
  assert.throws(() => db.execute({ ...edit, text: 'Unexpected change' }, phone), /already used/);
  assert.equal(db.execute({ ...edit, operation: randomUUID() }, phone).reply!.conflict, true);
  assert.equal(read().sections[1].text, 'Computer edit');
  assert.equal(read().activity.length, 2);
  assert.equal(read().activity[0].before, edit.text);
});

test('a code expires, is single use, is purpose-limited and cannot survive disconnection', () => {
  const { db, space, token, pair } = setup();
  const { phone, result, code } = pair();
  const join = (code: string) => db.execute({ action: 'join', label: 'Phone', code });
  assert.throws(() => join(code), /expired/);
  const another = db.execute({ action: 'code', space, kind: 'pair' }, phone).reply!.invite!.code;
  assert.throws(() => db.checkImport(another), /expired/);
  db.execute({ action: 'disconnect', space, device: result.device }, token);
  assert.throws(() => join(another), /expired/);
  assert.throws(() => db.execute({ action: 'read', space }, phone), /no longer connected/);
  const old = db.execute({ action: 'code', space, kind: 'pair' }, token).reply!.invite!.code;
  db.db.exec('UPDATE invites SET expires=0');
  assert.throws(() => join(old), /expired/);
});

test('switching space returns only the new space contents and preserves both drafts', () => {
  const { db, token, space, edit } = setup();
  db.execute(edit, token);
  const field = db.execute({ action: 'read', space }, token).reply!.data.spaces[1];
  const other = db.execute({ action: 'open', space: field.id }, token).reply!.data;
  assert.equal(other.space.project, 'field');
  assert.doesNotMatch(JSON.stringify(other), /new explanation|incomplete responses|Maya Chen/);
  assert.equal(db.execute({ action: 'open', space }, token).reply!.data.space.sections[1].text, edit.text);
});

test('a restart keeps the draft, device and receipt for a retried save', () => {
  const directory = mkdtempSync(join(tmpdir(), 'carry-test-'));
  const file = join(directory, 'test.sqlite');
  try {
    const { db, token, edit } = setup(new Store(file));
    db.execute(edit, token);
    db.db.close();
    const reopened = new Store(file);
    const result = reopened.execute(edit, token).reply!.data;
    assert.equal(result.space.sections[1].text, edit.text);
    assert.equal(result.space.activity.length, 1);
    reopened.db.close();
  } finally {
    rmSync(directory, { recursive: true });
  }
});
