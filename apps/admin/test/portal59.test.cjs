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
