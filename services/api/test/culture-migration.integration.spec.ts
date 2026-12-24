import * as fs from 'fs';
import * as path from 'path';
import { randomUUID } from 'crypto';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { CulturalContentService } from '../src/modules/cultural-rules/cultural-content.service';

/** Migration 119 over data made by the old three-person flow. Made-up text only. */
describe('Migration 119 culture stories and questions', () => {
  let iso: DisposableDatabase;
  const sql = (name: string) => fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', name), 'utf8');
  const up = () => iso.client.query(sql('119_culture_stories_and_questions.sql'));
  const down = () => iso.client.query(sql('119_culture_stories_and_questions.down.sql'));

  beforeAll(async () => { iso = await createDisposableDatabase('culture_migration', '118'); }, 90000);
  afterAll(async () => { if (iso) await iso.drop(); });

  async function person() {
    return (await iso.client.query<{ id: string }>('INSERT INTO user_accounts(phone_number) VALUES($1) RETURNING id', [`+9779${Math.floor(Math.random() * 1e9)}`])).rows[0].id;
  }

  async function published(author: string, reviewer: string | null, approver: string) {
    const d = (await iso.client.query<{ id: string }>('INSERT INTO cultural_documents(slug) VALUES($1) RETURNING id', [randomUUID()])).rows[0].id;
    await iso.client.query(
      `INSERT INTO cultural_revisions(document_id,revision,state,author_id,reviewer_id,approved_by,approved_at,published_at,title_nepali,content_nepali,category,provenance)
       VALUES($1,1,'PUBLISHED',$2,$3,$4,now(),now(),'बनावटी','बनावटी पाठ','HISTORY','Made-up source')`,
      [d, author, reviewer, approver],
    );
    await iso.client.query('UPDATE cultural_documents SET published_revision=1 WHERE id=$1', [d]);
    return d;
  }

  it('goes up, down and up again, keeping the old published story served', async () => {
    const [a, b, c] = [await person(), await person(), await person()];
    const old = await published(a, b, c);
    await expect(published(a, null, b)).rejects.toThrow(/check/);
    const serve = () => new CulturalContentService(iso.client as unknown as DatabaseService, {} as AuditOutboxRepository).published();

    await up();
    expect((await serve()).map((s: { id: string }) => s.id)).toContain(old);
    expect((await iso.client.query('SELECT count(*)::int AS n FROM cultural_weekly_questions WHERE is_active')).rows[0].n).toBe(12);
    // One checker is now enough; the writer still cannot be that checker.
    await expect(published(a, null, a)).rejects.toThrow(/check/);
    const single = await published(a, null, b);

    await down();
    await expect(published(a, null, b)).rejects.toThrow(/check/);
    expect((await iso.client.query('SELECT count(*)::int AS n FROM cultural_revisions WHERE document_id=ANY($1::uuid[])', [[old, single]])).rows[0].n).toBe(2);

    await up();
    expect((await serve()).map((s: { id: string }) => s.id)).toEqual(expect.arrayContaining([old, single]));
  });

  it('refuses to roll back over words people wrote', async () => {
    await iso.client.query("UPDATE cultural_revisions SET told_by='Test Storyteller'");
    await expect(down()).rejects.toThrow(/export them before rollback/);
    await iso.client.query('UPDATE cultural_revisions SET told_by=NULL');
  });
});
