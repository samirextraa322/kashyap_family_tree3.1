import * as ts from 'typescript';
import { readFileSync } from 'fs';
import { relative } from 'path';
import { SRC, sourceFiles } from './scan';

interface Site { name: string; calls: Set<string>; file: string; line: number }
/** Follow wrappers too: caching eventVisibility() also freezes the branch/family wall. */
function inventory() {
  const functions: Site[] = [], initializers: Site[] = [];
  const calls = (node: ts.Node): Set<string> => {
    const result = new Set<string>();
    const visit = (n: ts.Node) => {
      if (n !== node && ts.isFunctionLike(n)) return;
      if (ts.isCallExpression(n) && ts.isIdentifier(n.expression)) result.add(n.expression.text);
      ts.forEachChild(n, visit);
    };
    visit(node); return result;
  };
  for (const file of sourceFiles()) {
    const source = ts.createSourceFile(file, readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
    const site = (name: string, node: ts.Node, body: ts.Node): Site => ({
      name, calls: calls(body), file: relative(SRC,file), line: source.getLineAndCharacterOfPosition(node.getStart()).line + 1,
    });
    const visit = (node: ts.Node) => {
      if (ts.isFunctionDeclaration(node) && node.name && node.body) functions.push(site(node.name.text,node,node.body));
      if (ts.isVariableDeclaration(node) && ts.isIdentifier(node.name) && node.initializer) {
        if (ts.isArrowFunction(node.initializer) || ts.isFunctionExpression(node.initializer)) {
          functions.push(site(node.name.text,node,node.initializer.body));
        } else {
          let parent: ts.Node | undefined = node.parent;
          while (parent && !ts.isFunctionLike(parent) && !ts.isClassLike(parent)) parent = parent.parent;
          if (!parent) initializers.push(site(node.name.text,node,node.initializer));
        }
      }
      ts.forEachChild(node,visit);
    };
    visit(source);
  }
  const scoped = new Set(['selectedFamilySql','accountPersonSql']);
  let changed = true;
  while (changed) {
    changed = false;
    for (const fn of functions) if (!scoped.has(fn.name) && [...fn.calls].some(name => scoped.has(name))) {
      scoped.add(fn.name); changed = true;
    }
  }
  return { scoped, initializers };
}

it('T14: family SQL and all its wrappers are built during execution, never at module load', () => {
  const { scoped, initializers } = inventory();
  for (const name of ['accountFamiliesSql','hiddenReadersSql','hiddenPersonsSql','hiddenEventHostsSql','memberNames','eventVisibility']) {
    expect(scoped.has(name)).toBe(true);
  }
  expect(initializers.filter(site => [...site.calls].some(name => scoped.has(name)))
    .map(site => `${site.file}:${site.line} ${site.name}`)).toEqual([]);
});
