import { readFileSync, readdirSync } from 'fs';
import { join } from 'path';
describe('SAFE-61 workflow least privilege', () => {
 const root = join(__dirname, '../../../.github/workflows');
 it.each(readdirSync(root).filter(name => name.endsWith('.yml')))('%s defaults to no permissions and scopes every job', name => {
  const text = readFileSync(join(root, name), 'utf8');
  expect(text).toMatch(/^permissions: \{\}$/m);
  const jobs = text.split('\njobs:\n')[1].split(/\n(?= {2}[\w-]+:\n)/);
  for (const job of jobs) expect(job).toMatch(/\n {4}permissions:/);
  expect(text).not.toMatch(/(?:contents|actions|id-token|pull-requests): write/);
 });
 it.each(readdirSync(root).filter(name => name.endsWith('.yml')))('%s pins every third-party action to a full commit', name => {
  const uses = [...readFileSync(join(root, name), 'utf8').matchAll(/uses: (\S+)(.*)/g)].filter(([, action]) => !action.startsWith('./'));
  for (const [, action, rest] of uses) { expect(action).toMatch(/@[0-9a-f]{40}$/); expect(rest).toMatch(/^ # v\d/); }
 });
 it('result-only job has no repository permission', () => {
  expect(readFileSync(join(root, 'fast-validation.yml'), 'utf8')).toContain('  fast-result:\n    permissions: {}');
 });
});
