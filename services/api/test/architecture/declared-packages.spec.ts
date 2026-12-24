import * as fs from 'node:fs';
import * as path from 'node:path';
import { builtinModules } from 'node:module';

/**
 * The server installs production dependencies only. A package that is merely hoisted by another one, or listed
 * under devDependencies, loads on a developer's machine and stops the server at start-up.
 */
const ROOT = path.resolve(__dirname, '../..');
const TYPE_ONLY = new Set(['Request', 'Response', 'NextFunction']); // express types, erased by the compiler

/** Loaded only when no real PostgreSQL is configured (tests and local development). */
const DEV_ONLY = new Set(['src/database/database.service.ts: pg-mem']);

function files(dir: string): string[] {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name);
    return entry.isDirectory() ? files(full) : full.endsWith('.ts') && !full.endsWith('.d.ts') ? [full] : [];
  });
}

describe('packages loaded by the server', () => {
  it('are listed under dependencies', () => {
    const declared = new Set(Object.keys(JSON.parse(fs.readFileSync(path.join(ROOT, 'package.json'), 'utf8')).dependencies));
    const wrong: string[] = [];
    for (const file of files(path.join(ROOT, 'src'))) {
      const source = fs.readFileSync(file, 'utf8');
      const loads = [
        ...[...source.matchAll(/^(?:import|export)\s+(?!type\b)([\w*{}\s,$]+?)\s+from\s+'([^'.][^']*)'/gm)].map((m) => [m[1], m[2]]),
        ...[...source.matchAll(/\b(?:require|import)\(\s*'([^'.][^']*)'\s*\)(?!\.[A-Z])/g)].map((m) => ['*', m[1]]),
      ];
      for (const [names, from] of loads) {
        const name = from.split('/').slice(0, from.startsWith('@') ? 2 : 1).join('/');
        if (from.startsWith('node:') || builtinModules.includes(name) || declared.has(name)) continue;
        const named = /^\{([^}]*)\}$/.exec(names.trim());
        const all = named?.[1].split(',').map((n) => n.trim()).filter(Boolean) ?? ['*'];
        if (all.every((n) => n.startsWith('type ') || (name === 'express' && TYPE_ONLY.has(n)))) continue;
        const found = `${path.relative(ROOT, file)}: ${from}`;
        if (!DEV_ONLY.has(found)) wrong.push(found);
      }
    }
    expect(wrong).toEqual([]);
  });
});
