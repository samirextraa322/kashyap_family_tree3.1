const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('../node_modules/typescript');
const read = file => fs.readFileSync(path.join(__dirname, '../src', file), 'utf8');

// Like portal59.test.cjs, these inspect the portal's rendered JSX contracts.
function before(source, first, second) {
  assert.ok(source.indexOf(first) >= 0 && source.indexOf(second) >= 0);
  assert.ok(source.indexOf(first) < source.indexOf(second), `${first} must precede ${second}`);
}
function classesFor(source, tag, text) {
  const ast = ts.createSourceFile('page.tsx', source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
  const found = [];
  function visit(node) {
    if (ts.isJsxElement(node) && node.openingElement.tagName.getText(ast) === tag && node.getText(ast).includes(text)) {
      const attr = node.openingElement.attributes.properties.find(p => p.name?.getText(ast) === 'className');
      if (attr && ts.isStringLiteral(attr.initializer)) found.push(attr.initializer.text);
    }
    ts.forEachChild(node, visit);
  }
  visit(ast);
  assert.ok(found.length, `${tag} containing ${text} exists`);
  return found;
}
function touch(classes) {
  for (const value of classes) {
    assert.match(value, /\bmin-h-\[44px\]/);
    assert.match(value, /\b(?:inline-)?flex\b/);
  }
}
test('PORTAL-63 F01 waiting decisions precede family-code settings on home', () => {
  before(read('components/family-branches/FamilyHome.tsx'), 'aria-labelledby="family-home-decisions"', '<CodeSharingSetting key=');
});
test('PORTAL-63 F02 inbox and its empty/loading states precede preferences', () => {
  const source = read('app/notifications/page.tsx');
  before(source, 'aria-label="Notification inbox"', '{options && (');
  before(source, 'title="No notifications yet"', '{options && (');
  before(source, 'Load older notifications', '{options && (');
});
test('PORTAL-63 F03 waiting claims precede past single-admin decisions', () => {
  const source = read('app/claims/page.tsx');
  before(source, 'title="Select a claim to review"', '<AloneDecisions key=');
  before(source, '<FamilyCodeWaiting key=', '<AloneDecisions key=');
});
test('PORTAL-63 F04 family-code sharing waits for confirmation, cancel sends nothing', async () => {
  const source = read('components/family-branches/CodeSharingSetting.tsx');
  const calls = [];
  let answer = null;
  let question;
  let busy = false;
  const family = { codeSharing: 'ADMINS', canEditCodeSharing: true };
  const react = { useEffect() {}, useState(initial) {
    if (initial === null) return [family, () => {}];
    if (initial === false) return [busy, value => { busy = value; }];
    return [initial, () => {}];
  } };
  const compiled = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX } }).outputText;
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', compiled)(name => {
    if (name === 'react') return react;
    if (name.endsWith('/api-client')) return { ApiClient: { json: async (...args) => { calls.push(args); return family; } } };
    if (name.endsWith('/confirm')) return { useAsk: () => async options => { question = options; return answer; } };
    return require(name);
  }, mod, mod.exports);
  const tree = mod.exports.CodeSharingSetting({ familyId: 'fictional-family', accessToken: 'fictional-session' });
  const labels = tree.props.children[1];
  const change = labels[0].props.children[0].props.onChange;
  // The event wrapper intentionally uses void, so flush its microtasks.
  change(); await new Promise(resolve => setImmediate(resolve));
  assert.equal(calls.length, 0, 'Cancel must not PATCH the family');
  assert.equal(busy, false, 'Cancel restores the controls');
  assert.match(question.title, /share the family code/i);
  assert.match(question.message, /ask to join/i);
  answer = '';
  change(); await new Promise(resolve => setImmediate(resolve));
  assert.equal(calls.length, 1);
  assert.equal(calls[0][2], 'PATCH');
  assert.deepEqual(calls[0][3], { codeSharing: 'EVERYBODY' });
  assert.equal(busy, false);
});
test('PORTAL-63 F05 calendar titles offer 44px targets in cards and lists', () => {
  touch(classesFor(read('app/calendar/page.tsx'), 'button', '{ev.title}'));
});
test('PORTAL-63 F06 branch Manage and Split links offer 44px targets', () => {
  const source = read('app/family-branches/[id]/page.tsx');
  touch(classesFor(source, 'Link', 'Split from here'));
  touch(classesFor(source, 'Link', '\n                  Manage\n'));
});
test('PORTAL-63 F07 not-joined profile names offer 44px targets', () => {
  touch(classesFor(read('app/not-joined/page.tsx'), 'Link', '{person.name ||'));
});
test('PORTAL-63 F08 breadcrumb links offer 44px height and width', () => {
  const classes = classesFor(read('components/AdminHeader.tsx'), 'Link', '{crumb.label}');
  touch(classes);
  for (const value of classes) assert.match(value, /min-w-\[44px\]/);
});
test('PORTAL-63 F09 sign-in actions say code rather than OTP', () => {
  const source = read('app/login/page.tsx');
  assert.match(source, /'Send code'/);
  assert.match(source, /'Resend code'/);
  assert.doesNotMatch(source, /'Send OTP'|'Resend OTP'/);
});
test('PORTAL-63 F10 tree heading and search use plain words', () => {
  const source = read('app/tree/page.tsx');
  assert.match(source, /title="Family tree"/);
  assert.match(source, /aria-label="Search for a person"/);
  assert.match(source, /placeholder="Search by name"/);
  assert.doesNotMatch(source, /Interactive tree canvas|Search focus person/);
});

test('a fault in the page or a lost connection never shows a programming message', () => {
  const js = ts.transpileModule(read('lib/plain-error.ts'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
  const box = { exports: {} };
  new Function('exports', js)(box.exports);
  const { plainError } = box.exports;
  assert.equal(plainError(new TypeError("Cannot read properties of undefined (reading 'find')"), 'Could not load it'), 'Could not load it');
  assert.match(plainError(new TypeError('Failed to fetch'), 'x'), /no connection/);
  assert.equal(plainError(new Error('This name is already used.'), 'x'), 'This name is already used.');
  assert.equal(plainError(undefined, 'x'), 'x');
});
test('pages do not print whatever went wrong word for word', () => {
  const pages = fs.readdirSync(path.join(__dirname, '../src/app'), { recursive: true }).filter(f => f.endsWith('.tsx'));
  const raw = pages.filter(f => /\b(\w+) instanceof Error\s*\?\s*\1\.message|: Error\) => .*set\w*Error\(\w+\.message\)/.test(read(path.join('app', f))));
  assert.deepEqual(raw, []);
});
