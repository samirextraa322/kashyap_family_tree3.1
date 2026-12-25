import * as fs from 'fs';
import * as path from 'path';
import { PREPARED_ARTICLES } from '../../src/modules/cultural-rules/prepared-articles';

/** The portal sends these through the normal upload; a missing one would only show up as a failed photo there. */
describe('pictures of the prepared articles', () => {
  const folder = path.resolve(__dirname, '../../../../apps/admin/public/prepared-articles');
  const credits = JSON.parse(fs.readFileSync(path.join(folder, 'credits.json'), 'utf8')) as Record<string, Record<string, string>>;

  it.each(PREPARED_ARTICLES.map((a) => a.slug))('%s has a picture the upload accepts, with its author, licence and source', (slug) => {
    const picture = fs.readFileSync(path.join(folder, `${slug}.jpg`));
    expect(picture.subarray(0, 3).toString('hex')).toBe('ffd8ff');
    expect(picture.length).toBeLessThan(5 * 1024 * 1024);
    const credit = credits[slug];
    expect(credit.source).toMatch(/^https:\/\//);
    expect(credit.credit).toContain(credit.license);
    expect(credit.descriptionNepali).toMatch(/\p{Script=Devanagari}/u);
    expect(`${credit.descriptionNepali} / ${credit.description}`.length).toBeLessThanOrEqual(300);
    expect(credit.credit.length).toBeLessThanOrEqual(300);
    if (credit.license.startsWith('CC')) expect(credit.licenseUrl).toMatch(/^https:\/\/creativecommons\.org\//);
  });

  it('has no picture or credit without an article', () => {
    const files = fs.readdirSync(folder).filter((f) => f !== 'credits.json').map((f) => f.replace(/\.jpg$/, ''));
    const slugs = PREPARED_ARTICLES.map((a) => a.slug).sort();
    expect(files.sort()).toEqual(slugs);
    expect(Object.keys(credits).sort()).toEqual(slugs);
  });
});
