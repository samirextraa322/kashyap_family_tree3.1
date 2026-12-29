// Run against a supplied historical session.ts; expected to fail before R15.
const assert = require('node:assert/strict');
const ts = require('../node_modules/typescript');
const fs = require('node:fs');
require.extensions['.ts'] = (module, filename) => module._compile(ts.transpileModule(fs.readFileSync(filename, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText, filename);
const session = require(process.env.R15_SESSION_FILE || '../src/lib/session.ts');
session.configureFamilyScope?.(true, '11111111-1111-4111-8111-111111111111');
global.fetch = async (_, init) => {
  assert.equal(new Headers(init?.headers).get('x-family-id'), '11111111-1111-4111-8111-111111111111', 'R15 family requests must carry their chosen family');
  return new Response('{}');
};
session.apiFetch('http://api.invalid/genealogy/people').catch(error => { console.error(error.message); process.exitCode = 1; });
