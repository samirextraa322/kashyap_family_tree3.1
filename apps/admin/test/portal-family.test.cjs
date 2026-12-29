const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('../node_modules/typescript');
const fs = require('node:fs');
require.extensions['.ts'] = (module, filename) => module._compile(ts.transpileModule(fs.readFileSync(filename, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText, filename);
const session = require('../src/lib/session.ts');
const { administrableFamilies, choosePortalFamily } = require('../src/lib/portal-family.ts');
const A = '11111111-1111-4111-8111-111111111111';
const B = '22222222-2222-4222-8222-222222222222';
const families = [{ familyId: A, role: 'OWNER', nameEnglish: 'Fictional Cedar' }, { familyId: B, role: 'ADMIN', nameEnglish: 'Fictional Pine' }];
beforeEach(() => { session.configureFamilyScope(false, null); session.rememberToken('old', 'fictional-account'); });
test('R15 T02 no first-family fallback and no unavailable-family fallback', () => {
  assert.equal(choosePortalFamily(families, null), null);
  assert.equal(choosePortalFamily([families[0]], B), null);
  assert.equal(choosePortalFamily([families[0]], null).familyId, A);
  assert.equal(administrableFamilies({ families: [...families, { familyId: B, role: 'MEMBER' }] }).length, 2);
});
test('R15 T10 refresh retries retain the original family header', async () => {
  session.configureFamilyScope(true, A);
  const calls = [];
  global.fetch = async (_, init) => { calls.push(new Headers(init.headers)); return new Response('{}', { status: calls.length === 1 ? 401 : 200 }); };
  session.setRenewer(async () => { session.rememberToken('new', 'fictional-account'); return 'new'; });
  await session.apiFetch('http://api.invalid/genealogy/people', { headers: { Authorization: 'Bearer old' }, method: 'POST' });
  assert.equal(calls.length, 2);
  assert.deepEqual(calls.map(headers => headers.get('x-family-id')), [A, A]);
});
test('R15 T10 late response from the old family is refused', async () => {
  session.configureFamilyScope(true, A);
  let finish;
  global.fetch = () => new Promise(resolve => { finish = resolve; });
  const pending = session.apiFetch('http://api.invalid/genealogy/people');
  session.configureFamilyScope(true, B);
  finish(new Response('{}'));
  await assert.rejects(pending, /Family changed/);
});
test('R15 T15 switch off preserves the old request', async () => {
  global.fetch = async (_, init) => { assert.equal(new Headers(init?.headers).get('x-family-id'), null); return new Response('{}'); };
  await session.apiFetch('http://api.invalid/genealogy/people');
});
test('R15 T02 no choice and conflicting selectors refuse before the network', async () => {
  global.fetch = async () => assert.fail('must not send');
  session.configureFamilyScope(true, null);
  await assert.rejects(session.apiFetch('http://api.invalid/genealogy/people'), /Choose a family/);
  session.configureFamilyScope(true, A);
  await assert.rejects(session.apiFetch('http://api.invalid/genealogy/people', { headers: { 'x-family-id': B } }), /not available/);
});
test('R15 system and account requests have no family header', async () => {
  global.fetch = async (_, init) => { assert.equal(new Headers(init?.headers).get('x-family-id'), null); return new Response('{}'); };
  session.configureFamilyScope(true, A);
  await session.apiFetch('http://api.invalid/auth/refresh');
  session.configureFamilyScope(true, null, true);
  await session.apiFetch('http://api.invalid/media-operations/inventories');
});
test('R15 T10 changed place version invalidates old reads even in the same family', async () => {
  session.configureFamilyScope(true, A, false, 'version-one');
  let finish;
  global.fetch = () => new Promise(resolve => { finish = resolve; });
  const pending = session.apiFetch('http://api.invalid/genealogy/people');
  session.configureFamilyScope(true, A, false, 'version-two');
  finish(new Response('{}'));
  await assert.rejects(pending, /Family changed/);
});
test('R15 T10 ending a place cancels a pending write retry', async () => {
  session.configureFamilyScope(true, A);
  let sends = 0;
  global.fetch = async () => { sends += 1; return new Response('{}', { status: 401 }); };
  session.setRenewer(async () => { session.configureFamilyScope(true, null); session.rememberToken('new', 'fictional-account'); return 'new'; });
  await assert.rejects(session.apiFetch('http://api.invalid/genealogy/people', { method: 'POST', headers: { Authorization: 'Bearer old' } }), /Family changed/);
  assert.equal(sends, 1);
});
test('R15 T10 persisted chat queue never displays or pumps another family', async () => {
  let stored;
  const storage = new Map();
  global.localStorage = { getItem: key => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, value) };
  global.window = { isSecureContext: true, dispatchEvent() {} };
  global.document = { visibilityState: 'visible' };
  Object.defineProperty(global, 'navigator', { configurable: true, value: { onLine: true, locks: { request: async (_name, options, callback) => (callback ?? options)({}) } } });
  global.indexedDB = { open() {
    const request = {};
    request.result = { close() {}, transaction() {
      const transaction = { objectStore() { return {
        get() { const read = { result: stored }; queueMicrotask(() => { read.onsuccess?.(); queueMicrotask(() => transaction.oncomplete?.()); }); return read; },
        put(value) { queueMicrotask(() => { stored = value; transaction.oncomplete?.(); }); },
        delete() { queueMicrotask(() => { stored = undefined; transaction.oncomplete?.(); }); },
      }; } };
      return transaction;
    } };
    queueMicrotask(() => request.onsuccess?.());
    return request;
  } };
  const { BrowserChatOutbox, readQueuedChatMessages } = require(process.env.R15_OUTBOX_FILE || '../src/lib/chat-outbox.ts');
  const token = `header.${Buffer.from(JSON.stringify({ sub: 'fictional-account' })).toString('base64url')}.signature`;
  const options = { owner: 'fictional-account', api: 'http://api.invalid', getToken: () => token, refresh: async () => token };
  session.configureFamilyScope(true, A);
  const first = new BrowserChatOutbox(options);
  await first.enqueue('44444444-4444-4444-8444-444444444444', 'Fictional draft for Cedar');
  assert.equal((await first.list())[0].familyId, A);
  session.configureFamilyScope(true, B);
  const second = new BrowserChatOutbox(options);
  assert.deepEqual(await second.list(), []);
  assert.deepEqual(await readQueuedChatMessages(options.owner, options.api), []);
  global.fetch = async () => assert.fail('another family must never pump this row');
  await second.pump();
  session.configureFamilyScope(true, A);
  assert.equal((await first.list()).length, 1);
  session.configureFamilyScope(false, null);
  const legacy = new BrowserChatOutbox(options);
  await legacy.enqueue('55555555-5555-4555-8555-555555555555', 'Fictional legacy draft');
  assert.deepEqual((await legacy.list()).map(row => row.content), ['Fictional legacy draft']);
  session.configureFamilyScope(true, A);
  session.rememberToken(token, options.owner);
  const sends = [];
  global.fetch = async (_, init) => {
    sends.push({ family: new Headers(init.headers).get('x-family-id'), content: JSON.parse(init.body).content });
    return new Response(JSON.stringify({ id: 'fictional-reply' }));
  };
  await first.pump();
  assert.deepEqual(sends, [{ family: A, content: 'Fictional draft for Cedar' }]);
  session.configureFamilyScope(false, null);
  assert.equal((await legacy.list()).length, 1);
  first.stop(); second.stop(); legacy.stop();
  delete global.window;
});
test('R15 T10 persisted form keys keep family drafts separate and off-mode keys unchanged', () => {
  assert.equal(session.familyStorageKey('fictional-draft'), 'fictional-draft');
  session.configureFamilyScope(true, A);
  const first = session.familyStorageKey('fictional-draft');
  session.configureFamilyScope(true, B);
  assert.notEqual(session.familyStorageKey('fictional-draft'), first);
  assert.notEqual(first, 'fictional-draft');
});
