import { readFileSync } from 'fs';
import { relative } from 'path';
import { SRC, sourceFiles } from './scan';

/** Families, step 1: nobody forgets the family of a new record, or the membership of an account that was joined. */
describe('Families', () => {
  const files = sourceFiles().map((file) => ({ name: relative(SRC, file), text: readFileSync(file, 'utf8') }));

  it('every new branch, person, parent link and spouse link names its family', () => {
    const inserts = files.flatMap(({ name, text }) =>
      [...text.matchAll(/INSERT INTO (?:branches|persons|parent_links|spouse_links)\b[^(]*\(([^)]*)\)/g)].map((m) => ({ name, columns: m[1] })));
    expect(inserts.length).toBeGreaterThan(15);
    expect(inserts.filter((insert) => !/\bfamily_id\b/.test(insert.columns)).map((insert) => insert.name)).toEqual([]);
  });

  it('every place that joins an account to a person, or takes it off one, moves the membership too', () => {
    const joins = files.filter(({ text }) => /UPDATE user_accounts\s+SET(?:(?!WHERE)[^`'"])*\bperson_id\s*=/.test(text));
    expect(joins.length).toBeGreaterThan(6);
    expect(joins.filter(({ text }) => {
      const code = text.replace(/^import .*$/gm, '');
      return !/startMembership\(|endMembership\(|DELETE FROM family_memberships/.test(code);
    }).map(({ name }) => name)).toEqual([]);
  });
});
