import { mkdtempSync, rmSync } from 'fs';
import * as os from 'os';
import * as path from 'path';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { startedFamilies, StartedFamilies } from './helpers/started-families';

/** A reported attachment is opened by the same people who may read and decide the report. Every name is made up. */
describe('Reported chat attachments across families', () => {
  const before = process.env.STORAGE_PATH;
  let storage: string;
  let t: StartedFamilies;

  beforeAll(async () => {
    storage = mkdtempSync(path.join(os.tmpdir(), 'kashyap-report-walls-'));
    process.env.STORAGE_PATH = storage;
    t = await startedFamilies('reported_attachment_walls');
  }, 180000);
  afterAll(async () => {
    await t?.close();
    rmSync(storage, { recursive: true, force: true });
    if (before === undefined) delete process.env.STORAGE_PATH; else process.env.STORAGE_PATH = before;
  });

  it('keeps the main admin out of another family’s reported file, and lets that family’s admin open it', async () => {
    const made = await t.start('Owner Madeup');
    const sender = await t.member(made.branch, 'Sender Madeup');
    const main = await t.f.account({}, Role.CENTRAL_ADMIN);
    const admin = { token: await t.f.token(main) };
    const chat = (await t.must(made.who, 'post', '/chat/conversations', { type: 'GROUP', title: 'Fictional group', memberPersonIds: [sender.personId] })).id;
    const sent = await t.must(sender, 'post', `/chat/conversations/${chat}/attachments`, {
      content: 'Fictional attachment', clientMessageId: randomUUID(), mimeType: 'image/png',
      dataBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6SAAAAABJRU5ErkJggg==',
    });
    const report = (await t.must(made.who, 'post', `/chat/conversations/${chat}/messages/${sent.id}/report`, { reason: 'Fictional' })).id;
    expect((await t.call(made.who, 'get', `/chat/reports/${report}/attachment`)).status).toBe(200);
    expect((await t.must(admin, 'get', '/chat/reports')).map((r: { id: string }) => r.id)).not.toContain(report);
    expect((await t.call(admin, 'get', `/chat/reports/${report}/attachment`)).status).toBe(404);
  });
});
