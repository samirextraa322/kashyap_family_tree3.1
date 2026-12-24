import * as fs from 'fs';
import * as path from 'path';
import { Pool } from 'pg';
import { ConflictException, NotFoundException } from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { AuthenticatedUser } from '../src/modules/auth';
import { ContentReportsService } from '../src/modules/calendar/content-reports.service';
import { HowItIsGoingService } from '../src/modules/analytics/how-it-is-going.service';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('PLAY-READY: Migration 130, content reports, and six numbers (real PostgreSQL)', () => {
  let iso: DisposableDatabase;
  let pool: Pool;
  let db: DatabaseService;
  let reports: ContentReportsService;
  let howItIsGoing: HowItIsGoingService;
  let branchId: string;
  let admin: AuthenticatedUser;
  let member: AuthenticatedUser;
  let outsider: AuthenticatedUser;
  let eventId: string;
  let privateEventId: string;
  let photoId: string;

  const runSql = (file: string) =>
    iso.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));

  beforeAll(async () => {
    iso = await createDisposableDatabase('play_ready');
    pool = new Pool({ connectionString: iso.databaseUrl });
    db = new DatabaseService();
    (db as unknown as { pool: Pool }).pool = pool;
    (db as unknown as { isMemoryDb: boolean }).isMemoryDb = false;

    const audit = new AuditOutboxRepository(db);
    reports = new ContentReportsService(db, audit);
    howItIsGoing = new HowItIsGoingService(db);

    branchId = (
      await iso.client.query<{ id: string }>(
        `INSERT INTO branches (code, name_nepali, name_english) VALUES ('PR130', 'काल्पनिक', 'Fictional') RETURNING id`,
      )
    ).rows[0].id;

    const makeUser = async (phone: string, role: Role, birthDateAd: string | null = null) => {
      const personId = (
        await iso.client.query<{ id: string }>(
          `INSERT INTO persons (branch_id, birth_date_ad) VALUES ($1, $2::date) RETURNING id`,
          [branchId, birthDateAd],
        )
      ).rows[0].id;
      const userId = (
        await iso.client.query<{ id: string }>(
          `INSERT INTO user_accounts (phone_number, is_phone_verified, person_id) VALUES ($1, TRUE, $2) RETURNING id`,
          [phone, personId],
        )
      ).rows[0].id;
      await iso.client.query(`INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)`, [
        userId,
        role,
        branchId,
      ]);
      await iso.client.query(
        `INSERT INTO user_sessions (user_id, refresh_token_hash, device_platform, expires_at)
         VALUES ($1, repeat('a', 64), 'android', NOW() + INTERVAL '7 days')`,
        [userId],
      );
      return {
        id: userId,
        phoneNumber: phone,
        personId,
        roles: [role],
        roleAssignments: [{ role, branchId }],
      } as AuthenticatedUser;
    };

    admin = await makeUser('+9779800001301', Role.SUPER_ADMIN, '1960-01-15');
    member = await makeUser('+9779800001302', Role.VERIFIED_MEMBER, '1990-05-10');
    outsider = await makeUser('+9779800001303', Role.VERIFIED_MEMBER, null);

    eventId = (
      await iso.client.query<{ id: string }>(
        `INSERT INTO calendar_events (title, event_type, date_bs, date_ad, starts_at, host_user_id, branch_id, audience_scope)
         VALUES ('Fictional Puja', 'FESTIVAL', '2083-09-01', CURRENT_DATE - 10, NOW() - INTERVAL '10 days', $1, $2, 'COMMUNITY')
         RETURNING id`,
        [admin.id, branchId],
      )
    ).rows[0].id;

    privateEventId = (
      await iso.client.query<{ id: string }>(
        `INSERT INTO calendar_events (title, event_type, date_bs, date_ad, host_user_id, branch_id, audience_scope)
         VALUES ('Private Note', 'OTHER', '2083-09-02', CURRENT_DATE - 5, $1, $2, 'PRIVATE')
         RETURNING id`,
        [admin.id, branchId],
      )
    ).rows[0].id;

    await iso.client.query(
      `INSERT INTO event_invitations (event_id, invited_user_id, invited_person_id, rsvp_status, responded_at)
       VALUES ($1, $2, $3, 'GOING', NOW() - INTERVAL '15 days')`,
      [eventId, member.id, member.personId],
    );

    const assetId = (
      await iso.client.query<{ id: string }>(
        `INSERT INTO media_assets (uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size, sha256_checksum, is_private, quarantine_status, retention_status)
         VALUES ($1, 'fictional-key', 'private-events', 'fictional.png', 'image/png', 100, repeat('b', 64), TRUE, 'CLEAN', 'ACTIVE')
         RETURNING id`,
        [admin.id],
      )
    ).rows[0].id;

    photoId = (
      await iso.client.query<{ id: string }>(
        `INSERT INTO calendar_event_photos (event_id, asset_id, uploader_user_id, client_upload_id)
         VALUES ($1, $2, $3, gen_random_uuid())
         RETURNING id`,
        [eventId, assetId, admin.id],
      )
    ).rows[0].id;
  });

  afterAll(async () => {
    if (pool) await pool.end();
    if (iso) await iso.drop();
  });

  it('migration 130 rolls down when empty and reapplies cleanly', async () => {
    await runSql('130_content_reports.down.sql');
    const gone = await iso.client.query(`SELECT to_regclass('content_reports') AS t`);
    expect(gone.rows[0].t).toBeNull();
    await runSql('130_content_reports.sql');
    const back = await iso.client.query(`SELECT to_regclass('content_reports') AS t`);
    expect(back.rows[0].t).toBe('content_reports');
  });

  it('hides private events with 404, prevents duplicates, refuses down over evidence, and removes photo on ACTIONED', async () => {
    await expect(
      reports.reportEvent(privateEventId, outsider, { reason: 'Trying to probe hidden event' }),
    ).rejects.toBeInstanceOf(NotFoundException);

    const created = await reports.reportEventPhoto(eventId, photoId, member, {
      reason: 'Unwanted photo on gathering',
    });
    expect(created.status).toBe('OPEN');

    await expect(
      reports.reportEventPhoto(eventId, photoId, member, { reason: 'Duplicate report attempt' }),
    ).rejects.toBeInstanceOf(ConflictException);

    await expect(runSql('130_content_reports.down.sql')).rejects.toThrow('report evidence');

    const listed = await reports.listReports(admin, 'OPEN');
    expect(listed.items).toHaveLength(1);
    expect(listed.items[0].targetType).toBe('EVENT_PHOTO');

    // Six numbers run cleanly against real Postgres with < 5 privacy floor.
    const metrics = await howItIsGoing.summary();
    expect(metrics.householdsConnected.known).toBe(false);
    expect(metrics.weeklyActiveMembers.activeLast7Days).toEqual({
      count: null,
      display: 'fewer than 5',
      suppressed: true,
    });
    expect(metrics.weeklyActiveOver55.activeLast7Days).toEqual({
      count: null,
      display: 'fewer than 5',
      suppressed: true,
    });
    expect(metrics.eventReplies3dBefore.repliedBy3DaysBefore.display).toBe('fewer than 5');
    expect(metrics.requestWaitHours.totalOpen.display).toBe('fewer than 5');
    expect(metrics.requestWaitHours.queues.find((q) => q.key === 'event_reports')?.open.display).toBe('fewer than 5');

    const resolved = await reports.resolveReport(created.id, admin, {
      decision: 'ACTIONED',
      notes: 'Removed after review',
    });
    expect(resolved.status).toBe('ACTIONED');

    const removed = await iso.client.query<{ removed_at: Date | null }>(
      `SELECT removed_at FROM calendar_event_photos WHERE id = $1`,
      [photoId],
    );
    expect(removed.rows[0].removed_at).not.toBeNull();
  });
});
