const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const React = require('react');
const { renderToStaticMarkup } = require('react-dom/server');
const ts = require('../node_modules/typescript');

const ROOT = path.resolve(__dirname, '..');

const loadTsx = (relPath) => {
  const fullPath = path.join(ROOT, relPath);
  const src = fs.readFileSync(fullPath, 'utf8');
  const transpiled = ts.transpileModule(src, {
    fileName: fullPath,
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      jsx: ts.JsxEmit.React,
      esModuleInterop: true,
    },
  }).outputText;

  const mod = { exports: {} };
  const localRequire = (spec) => {
    if (spec.startsWith('.')) {
      const base = path.resolve(path.dirname(fullPath), spec);
      for (const candidate of [base, `${base}.ts`, `${base}.tsx`, path.join(base, 'index.ts')]) {
        if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) {
          return loadTsx(path.relative(ROOT, candidate));
        }
      }
    }
    return require(spec);
  };
  const fn = new Function('require', 'module', 'exports', transpiled);
  fn(localRequire, mod, mod.exports);
  return mod.exports;
};

const read = (relPath) => fs.readFileSync(path.join(ROOT, relPath), 'utf8');

test('PORTAL-59 #1: Skeleton does not blink with animate-pulse or any animate-* utility', () => {
  const { Skeleton } = loadTsx('src/components/ui/Skeleton.tsx');
  const html = renderToStaticMarkup(React.createElement(Skeleton, { className: 'h-4 w-10' }));
  assert.doesNotMatch(html, /\banimate-[a-z-]+/);
  assert.match(html, /bg-\[#EDE8DF\]/);
});

test('PORTAL-59 #2: Button danger variant is visually distinct from solid primary', () => {
  const { Button } = loadTsx('src/components/ui/Button.tsx');
  const primary = renderToStaticMarkup(React.createElement(Button, { variant: 'primary' }, 'Approve'));
  const danger = renderToStaticMarkup(React.createElement(Button, { variant: 'danger' }, 'Reject'));
  assert.match(primary, /bg-\[#A8182D\]/);
  assert.doesNotMatch(danger, /bg-\[#A8182D\]/);
  assert.match(danger, /bg-\[#F9ECED\]/);
  assert.match(danger, /text-\[#8A1224\]/);
});

test('PORTAL-59 #3: Tree retry button triggers a real reload instead of a state no-op', () => {
  const source = read('src/app/tree/page.tsx');
  assert.doesNotMatch(source, /onRetry=\{\(\)\s*=>\s*setRootPersonId\(\(prev\)\s*=>\s*prev\)\}/);
  assert.match(source, /reloadTick/);
  assert.match(source, /onRetry=\{\(\)\s*=>\s*setReloadTick\(/);
});

test('PORTAL-59 #4: Household map loads households, mine, and review-queue in parallel', () => {
  const source = read('src/app/map/page.tsx');
  assert.match(source, /Promise\.all\(\[\s*request\(`\/households\?/s);
  assert.match(source, /request\('\/mine'\)/);
  assert.match(source, /request\('\/review-queue'\)/);
  assert.doesNotMatch(source, /setPoints\(\(await request\(`\/households\?/);
});

test('PORTAL-59 #5: Withdraw map consent asks for confirmation before deleting location', () => {
  const source = read('src/app/map/page.tsx');
  assert.match(source, /useAsk/);
  const withdrawIdx = source.indexOf('Withdraw map consent');
  assert.ok(withdrawIdx > 0, 'Withdraw map consent button must exist');
  const snippet = source.slice(Math.max(0, withdrawIdx - 800), withdrawIdx + 50);
  assert.match(snippet, /await ask\(/);
  assert.match(snippet, /danger:\s*true/);
  assert.match(snippet, /request\('\/mine',\s*'DELETE'\)/);
});

test('PORTAL-59 #6: Notifications show plain English destinations and navigate without reloading the inbox first', () => {
  const source = read('src/app/notifications/page.tsx');
  assert.doesNotMatch(source, /Open\s*\{item\.destination\}/);
  assert.match(source, /destinationLabel\(item\.destination\)/);
  assert.match(source, /change requests/i);
  const openFnMatch = source.match(/async function open\(item: Notice\)\s*\{[\s\S]*?\n  \}/);
  assert.ok(openFnMatch, 'open() function must exist');
  assert.doesNotMatch(openFnMatch[0], /await load\(\);\s*if \(/);
});

test('PORTAL-59 #7: Audit details use plain wording and span the full table width when expanded', () => {
  const source = read('src/app/audit/page.tsx');
  assert.doesNotMatch(source, /Raw detail/);
  assert.match(source, /Show details/);
  assert.match(source, /Hide details/);
  assert.match(source, /colSpan=\{5\}/);
});

test('PORTAL-59 #8: Family invitations retry re-fetches in place instead of reloading the whole window', () => {
  const source = read('src/app/invitations/page.tsx');
  assert.doesNotMatch(source, /window\.location\.reload\(\)/);
  assert.match(source, /retryTick/);
  assert.match(source, /onRetry=\{\(\)\s*=>\s*setRetryTick\(/);
});

test('PORTAL-59 #9: Family settings uses shared UI components and asks before removing the picture', () => {
  const source = read('src/app/family-settings/page.tsx');
  for (const comp of ['PageContainer', 'PageHeader', 'Card', 'Field', 'FilePicker', 'Input', 'Button', 'Alert', 'useAsk']) {
    assert.match(source, new RegExp(`\\b${comp}\\b`), `family-settings must use ${comp}`);
  }
  const removeIdx = source.indexOf("if (kind === 'remove')");
  assert.ok(removeIdx > 0, 'remove confirmation branch must exist');
  const snippet = source.slice(removeIdx, removeIdx + 400);
  assert.match(snippet, /await ask\(/);
  assert.match(snippet, /danger:\s*true/);
  assert.match(snippet, /if \(answer === null\) return;/);

  const header = read('src/components/AdminHeader.tsx');
  for (const route of ['/family-settings', '/how-it-is-going', '/cultural/new', '/cultural/', '/claims/family-code/']) {
    assert.ok(header.includes(route), `AdminHeader must define breadcrumb for ${route}`);
  }
});

test('PORTAL-59 #10: Media operations uses friendly labels, confirms cancel, and waits for rights before fetching', () => {
  const source = read('src/app/media-operations/page.tsx');
  assert.doesNotMatch(source, /\{report\.run\.status\} · \{report\.run\.phase\}/);
  assert.match(source, /\{formatEnumLabel\(report\.run\.status\)\} · \{formatEnumLabel\(report\.run\.phase\)\}/);
  assert.doesNotMatch(source, /SHA256 \{item\.expected_checksum\}/);
  assert.match(source, /canOpen = Boolean\(!isLoading && accessToken && user && mayOpen\('\/media-operations', user\.roles\)\)/);
  assert.match(source, /if \(!canOpen\) \{\s*setRuns\(\[\]\);\s*return;\s*\}/s);
  const cancelIdx = source.indexOf('Cancel inventory');
  assert.ok(cancelIdx > 0, 'Cancel inventory button must exist');
  const snippet = source.slice(Math.max(0, cancelIdx - 500), cancelIdx + 40);
  assert.match(snippet, /await ask\(/);
  assert.match(snippet, /danger:\s*true/);
  assert.match(snippet, /\/cancel/);
});

test('PORTAL-59 #13: Claims and disputes use plain-English button labels', () => {
  const claims = read('src/app/claims/page.tsx');
  assert.doesNotMatch(claims, /Vouch \(first review\)/);
  assert.doesNotMatch(claims, /Approve: link and make verified member/);
  assert.match(claims, /Approve first review/);
  assert.match(claims, /Approve and link/);
  assert.match(claims, /Reject claim/);
  assert.doesNotMatch(claims, />\s*Reject\s*</);

  const disputes = read('src/app/claims/claim-disputes-panel.tsx');
  assert.doesNotMatch(disputes, /Dismiss dispute/);
  assert.doesNotMatch(disputes, /Uphold dispute/);
  assert.match(disputes, /Keep claim linked/);
  assert.match(disputes, /Remove link/);
});

test('PORTAL-59 #14: Named pages avoid slate card outlines, include table captions, and revoke export URLs', () => {
  const filesWithoutCardOutlines = [
    'src/app/imports/FamilyPreview.tsx',
    'src/app/imports/page.tsx',
    'src/app/people/page.tsx',
    'src/app/people/[id]/page.tsx',
    'src/app/follows/page.tsx',
    'src/app/notifications/page.tsx',
    'src/app/settings/page.tsx',
    'src/app/tree/page.tsx',
    'src/app/broadcasts/page.tsx',
    'src/app/chat/page.tsx',
    'src/app/chat/group-controls.tsx',
    'src/app/chat/report-controls.tsx',
    'src/app/map/page.tsx',
  ];
  for (const file of filesWithoutCardOutlines) {
    const src = read(file);
    assert.doesNotMatch(src, /border border-slate-200/, `${file} must not have border border-slate-200`);
    assert.doesNotMatch(src, /border border-slate-300/, `${file} must not have border border-slate-300`);
    assert.doesNotMatch(src, /border-2 border-slate-300/, `${file} must not have border-2 border-slate-300`);
  }
  const people = read('src/app/people/page.tsx');
  assert.match(people, /URL\.revokeObjectURL\(url\)/);
  assert.match(people, /<caption[\s\S]*?>\s*People directory\s*<\/caption>/);
  const calendar = read('src/app/calendar/page.tsx');
  assert.match(calendar, /<caption[\s\S]*?>\s*Calendar events\s*<\/caption>/);
  const audit = read('src/app/audit/page.tsx');
  assert.match(audit, /<caption[\s\S]*?>/);
  const mediaOps = read('src/app/media-operations/page.tsx');
  assert.match(mediaOps, /<caption[\s\S]*?>/);
});

test('PORTAL-59 #15 (second half): Community and chat update single items from server answers instead of always reloading lists', () => {
  const community = read('src/app/community/page.tsx');
  assert.match(community, /function applyPostUpdate\(/);
  assert.match(community, /function removePostFromList\(/);
  const communityAction = community.match(/async function action\([\s\S]*?\n  \}/);
  assert.ok(communityAction, 'community action() must exist');
  assert.match(communityAction[0], /if \(needsReload === true\)/);
  assert.match(communityAction[0], /if \(options\?\.reloadOnError !== false\)/);

  const chat = read('src/app/chat/page.tsx');
  assert.match(chat, /function upsertConversation\(/);
  const chatAction = chat.match(/async function action\([\s\S]*?\n  \}/);
  assert.ok(chatAction, 'chat action() must exist');
  assert.match(chatAction[0], /if \(needsReload === true && isCurrent\(\)\)/);
  assert.match(chatAction[0], /if \(options\?\.reloadOnError !== false\)/);
  assert.doesNotMatch(chat, /const refreshed = await call\(`\/conversations\/\$\{conversationId\}\/messages`\)/);
});
