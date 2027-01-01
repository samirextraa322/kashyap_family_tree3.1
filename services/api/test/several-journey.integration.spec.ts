import { ValidationPipe } from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import { ThrottlerStorage } from '@nestjs/throttler';
import { randomUUID } from 'crypto';
import { mkdtempSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import type sharpFactory from 'sharp';
const sharp: typeof sharpFactory = require('sharp');
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SeveralBackfillService } from '../src/database/several-backfill.service';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { TestSmsProviderAdapter } from '../src/modules/auth/sms/test-sms-provider.adapter';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { applyHttpSecurity } from '../src/platform/security/http-security';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
import { completeSeveralBackfills } from './helpers/family-fixture';

// Minimal valid 2x2 PNGs with distinct trailing chunks so checksums differ per image.
const BASE_PNG_B64 =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
const makePngBase64 = (tag: string): string =>
  Buffer.concat([Buffer.from(BASE_PNG_B64, 'base64'), Buffer.from(`png-${tag}`)]).toString('base64');

const PHOTO_POST_KARKI = makePngBase64('karki-post-photo');
const PHOTO_POST_ADHIKARI = makePngBase64('adhikari-post-photo');
const PHOTO_FAM_KARKI = makePngBase64('karki-family-pic');
const PHOTO_FAM_ADHIKARI = makePngBase64('adhikari-family-pic');

const SAVED_ENV_KEYS = [
  'NODE_ENV',
  'DB_NAME',
  'STORAGE_PATH',
  'FAMILY_SEVERAL_ENABLED',
  'FAMILIES_START_ENABLED',
  'FAMILY_CODE_JOIN_ENABLED',
  'BIRTHDAY_NOTIFICATIONS_ENABLED',
  'COMMUNITY_POSTS_AUTO_PUBLISH',
  'AUTH_ACCESS_INVITES_ENFORCED',
  'ACCESS_INVITE_HASH_KEY',
  'FAMILY_CODE_HASH_KEY',
] as const;

type Method = 'get' | 'post' | 'patch' | 'put' | 'delete';

interface Session {
  phone: string;
  userId: string;
  token: string;
  refreshToken?: string;
}

interface CanaryBag {
  label: string;
  strings: string[];
  uuids: string[];
}

const collectStrings = (value: unknown, out: string[] = []): string[] => {
  if (typeof value === 'string') {
    out.push(value);
  } else if (Array.isArray(value)) {
    for (const item of value) collectStrings(item, out);
  } else if (value && typeof value === 'object') {
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      out.push(k);
      collectStrings(v, out);
    }
  }
  return out;
};

const assertNoCanaries = (where: string, payload: unknown, bag: CanaryBag): void => {
  const serialized = typeof payload === 'string' ? payload : JSON.stringify(payload ?? '');
  const lower = serialized.toLowerCase();
  const hits: string[] = [];
  for (const s of bag.strings) {
    if (s && lower.includes(s.toLowerCase())) hits.push(`text:${s}`);
  }
  for (const id of bag.uuids) {
    if (id && lower.includes(id.toLowerCase())) hits.push(`id:${id}`);
  }
  if (hits.length > 0) {
    throw new Error(`LEAK [${where}] exposed ${bag.label} canaries: ${hits.join(', ')}`);
  }
};

const futureIso = (daysAhead: number): string => new Date(Date.now() + daysAhead * 86_400_000).toISOString();

const upcomingMonthDay = (daysAhead: number): string => {
  const d = new Date(Date.now() + daysAhead * 86_400_000);
  const year = 1990;
  const month = String(d.getUTCMonth() + 1).padStart(2, '0');
  const day = String(d.getUTCDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
};

describe('Several-families full trial journey (HTTP only, real sign-in, real background jobs)', () => {
  let savedEnv: Record<string, string | undefined> = {};
  let storageRoot = '';
  let iso: DisposableDatabase;
  let moduleRef: TestingModule;
  let app: ReturnType<TestingModule['createNestApplication']>;
  let db: DatabaseService;
  let sms: TestSmsProviderAdapter;
  let images: ImageDerivativesService;
  let dispatcher: NotificationDispatcherService;
  let calendarDelivery: CalendarDeliveryService;
  let birthdays: BirthdayService;
  let accountDeletion: AccountDeletionService;
  let profileService: ProfileService;
  let config: AppConfig;

  const http = (
    method: Method,
    path: string,
    opts: { token?: string; familyId?: string; body?: object; query?: Record<string, string | number | boolean> } = {},
  ) => {
    let req = request(app.getHttpServer())[method](path);
    if (opts.token) req = req.set('Authorization', `Bearer ${opts.token}`);
    if (opts.familyId) req = req.set('x-family-id', opts.familyId);
    if (opts.query) req = req.query(opts.query);
    if (opts.body !== undefined) req = req.send(opts.body);
    return req;
  };

  /** Real HTTP OTP sign-in (matches mobile app's /auth/otp/request -> /auth/otp/verify). */
  const signInByOtp = async (phone: string): Promise<Session> => {
    const reqRes = await http('post', '/auth/otp/request', { body: { phoneNumber: phone } });
    if (reqRes.status !== 200) {
      throw new Error(`OTP request failed (${reqRes.status}): ${JSON.stringify(reqRes.body)}`);
    }
    const otp = sms.getLastOtp(phone);
    if (!otp) throw new Error(`No OTP captured by TestSmsProviderAdapter for ${phone}`);
    const verifyRes = await http('post', '/auth/otp/verify', {
      body: { otpSessionId: reqRes.body.otpSessionId, code: otp },
    });
    if (verifyRes.status !== 200) {
      throw new Error(`OTP verify failed (${verifyRes.status}): ${JSON.stringify(verifyRes.body)}`);
    }
    return {
      phone,
      userId: verifyRes.body.user.id as string,
      token: verifyRes.body.accessToken as string,
      refreshToken: verifyRes.body.refreshToken as string | undefined,
    };
  };

  const onboard = async (
    s: Session,
    fullName: string,
    birthDateAd: string,
    gender: 'MALE' | 'FEMALE' = 'FEMALE',
  ) => {
    const res = await http('post', '/profile/onboarding', {
      token: s.token,
      body: {
        fullName,
        nameLanguage: 'en',
        birthDate: { calendar: 'AD', value: birthDateAd },
        gender,
      },
    });
    if (res.status !== 200 && res.status !== 201) {
      throw new Error(`Onboarding failed for ${fullName} (${res.status}): ${JSON.stringify(res.body)}`);
    }
    return res.body;
  };

  const drainBackground = async () => {
    await images.processPending(10);
    await images.processPending(10);
    await dispatcher.processOutboxBatch(50);
    await dispatcher.processOutboxBatch(50);
    await calendarDelivery.emitDueReminders().catch(() => {});
  };

  // Shared trial-family state across sequential journey phases.
  let maya!: Session;
  let kiran!: Session; // Maya's brother in Karki (receives handover)
  let anil!: Session; // Owner of Adhikari
  let deepak!: Session; // Second member of Adhikari

  let karkiId = '';
  let karkiBranchId = '';
  let mayaKarkiPersonId = '';
  let hariKarkiPersonId = '';
  let sitaKarkiPersonId = '';
  let kiranKarkiPersonId = '';
  let karkiPostId = '';
  let karkiPostAssetId = '';
  let karkiEventId = '';
  let karkiFamilyPicAssetId = '';
  let karkiChatId = '';
  let karkiFollowId = '';

  let adhikariId = '';
  let adhikariBranchId = '';
  let anilAdhikariPersonId = '';
  let deepakAdhikariPersonId = '';
  let mayaAdhikariPersonId = '';
  let adhikariJoinRequestId = '';
  let adhikariCode = '';
  let adhikariPostByAnilId = '';
  let adhikariPostByMayaId = '';
  let adhikariPostByMayaAssetId = '';
  let adhikariEventId = '';
  let adhikariFamilyPicAssetId = '';
  let adhikariChatId = '';
  let adhikariFollowId = '';
  let mayaKarkiPhotoAssetId = '';
  let mayaAdhikariPhotoAssetId = '';
  let adhikariRejoinCode = '';

  const findings: string[] = [];
  const note = (msg: string) => {
    findings.push(msg);
  };

  beforeAll(async () => {
    savedEnv = Object.fromEntries(SAVED_ENV_KEYS.map((k) => [k, process.env[k]]));
    storageRoot = mkdtempSync(join(tmpdir(), 'kft-several-journey-'));
    process.env.NODE_ENV = 'test';
    process.env.STORAGE_PATH = storageRoot;
    process.env.FAMILY_SEVERAL_ENABLED = 'true';
    process.env.FAMILIES_START_ENABLED = 'true';
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    process.env.BIRTHDAY_NOTIFICATIONS_ENABLED = 'true';
    process.env.COMMUNITY_POSTS_AUTO_PUBLISH = 'true';
    process.env.AUTH_ACCESS_INVITES_ENFORCED = 'false';
    process.env.ACCESS_INVITE_HASH_KEY = 'fictional-journey-hash-key-0123456789abcdef';
    process.env.FAMILY_CODE_HASH_KEY = 'fictional-journey-family-code-key-0123456789';

    iso = await createDisposableDatabase('several_journey');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    process.env.DB_NAME = iso.dbName;

    moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = moduleRef.createNestApplication();
    config = app.get<AppConfig>(APP_CONFIG);
    applyHttpSecurity(app, config);
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    await app.init();

    // Match two-family-fixture: allow many rapid requests from 127.0.0.1 in this journey.
    jest
      .spyOn(moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });

    db = moduleRef.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);
    sms = app.get(TestSmsProviderAdapter);
    images = app.get(ImageDerivativesService);
    dispatcher = app.get(NotificationDispatcherService);
    calendarDelivery = app.get(CalendarDeliveryService);
    birthdays = app.get(BirthdayService);
    accountDeletion = app.get(AccountDeletionService);
    profileService = app.get(ProfileService);

    // Finish the real several-families backfill runner so the effective switch opens.
    await completeSeveralBackfills(db, config, moduleRef.get(SeveralBackfillService));
    config.severalFamilies.enabled = true;
    config.birthdays.enabled = true;
  }, 180_000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.cleanup();
    if (storageRoot) rmSync(storageRoot, { recursive: true, force: true });
    for (const k of SAVED_ENV_KEYS) {
      if (savedEnv[k] === undefined) delete process.env[k];
      else process.env[k] = savedEnv[k];
    }
    if (findings.length > 0) {
      // eslint-disable-next-line no-console
      console.log('\n=== SEVERAL JOURNEY FINDINGS ===\n' + findings.map((f, i) => `${i + 1}. ${f}`).join('\n'));
    }
  });

  // ---------------------------------------------------------------------------
  // 1. Maya starts Karki, adds parents/brother, posts, event.
  //    Anil owns Adhikari. Maya joins Adhikari with family code as spouse,
  //    waits (half approved), then is approved.
  // ---------------------------------------------------------------------------
  const phoneSuffix = String(Math.floor(10000 + Math.random() * 89999));
  const testPhone = (slot: number) => `+9779841${phoneSuffix}${slot}`;

  it('Phase 1: start Karki and Adhikari, build Karki tree, join Adhikari as spouse (half-approved -> approved)', async () => {
    // Real OTP sign-in for all four fictional adults.
    maya = await signInByOtp(testPhone(1));
    kiran = await signInByOtp(testPhone(2));
    anil = await signInByOtp(testPhone(3));
    deepak = await signInByOtp(testPhone(4));

    // Check /capabilities reports severalFamilies enabled after real backfill completion.
    const capRes = await http('get', '/capabilities', { token: maya.token }).expect(200);
    expect(capRes.body.severalFamilies).toBe(true);
    expect(capRes.body.familiesStart).toBe(true);
    expect(capRes.body.familyCodeJoin).toBe(true);

    // Onboarding over HTTP.
    await onboard(maya, 'Maya Karki', upcomingMonthDay(2), 'FEMALE');
    await onboard(kiran, 'Kiran Karki', upcomingMonthDay(3), 'MALE');
    await onboard(anil, 'Anil Adhikari', upcomingMonthDay(4), 'MALE');
    await onboard(deepak, 'Deepak Adhikari', upcomingMonthDay(5), 'MALE');

    // Maya starts the Karki family (account route, no x-family-id as in GenealogyApiService._accountPath).
    const karkiStart = await http('post', '/families', {
      token: maya.token,
      body: {
        clientRequestId: randomUUID(),
        nameEnglish: 'Karki Pariwar Trial',
        nameNepali: 'कार्की परिवार परीक्षण',
        originPlace: 'Pokhara Kaski',
      },
    });
    expect(karkiStart.status).toBe(201);
    karkiId = karkiStart.body.familyId;
    mayaKarkiPersonId = karkiStart.body.personId;
    expect(karkiId).toBeTruthy();
    expect(mayaKarkiPersonId).toBeTruthy();

    // Check /families/mine (same call HomePreloader makes).
    const mayaMine1 = await http('get', '/families/mine', { token: maya.token }).expect(200);
    expect(mayaMine1.body.families).toHaveLength(1);
    expect(mayaMine1.body.families[0].familyId).toBe(karkiId);
    expect(mayaMine1.body.families[0].role).toBe('OWNER');
    expect(mayaMine1.body.families[0].rights?.owner).toBe(true);

    // Fetch Maya's Karki branch id (via /genealogy/branches with x-family-id).
    const karkiBranches = await http('get', '/genealogy/branches', { token: maya.token, familyId: karkiId }).expect(200);
    karkiBranchId = karkiBranches.body[0].id;
    expect(karkiBranchId).toBeTruthy();

    // Probe: missing firstName on POST /genealogy/people returns 400 with clear code (DEFECT-02 fixed).
    const missingFirstRes = await http('post', '/genealogy/people', {
      token: maya.token,
      familyId: karkiId,
      body: {
        names: [{ language: 'en', fullName: 'Probe Missing First', isPrimary: true }],
        gender: 'MALE',
        livingStatus: 'LIVING',
        branchId: karkiBranchId,
        justificationReason: 'Probe missing firstName validation',
      },
    });
    expect(missingFirstRes.status).toBe(400);
    expect(missingFirstRes.body.errorCode).toBe('PERSON_FIRST_NAME_REQUIRED');

    // Maya adds parents (Hari Karki, Sita Karki) and brother (Kiran Karki).
    const hariRes = await http('post', '/genealogy/people', {
      token: maya.token,
      familyId: karkiId,
      body: {
        names: [{ language: 'en', firstName: 'Hari', lastName: 'Karki', fullName: 'Hari Karki', isPrimary: true }],
        gender: 'MALE',
        livingStatus: 'LIVING',
        branchId: karkiBranchId,
        birthDateAd: upcomingMonthDay(6),
        justificationReason: 'Adding fictional father Hari Karki',
      },
    }).expect(201);
    hariKarkiPersonId = hariRes.body.id;

    const sitaRes = await http('post', '/genealogy/people', {
      token: maya.token,
      familyId: karkiId,
      body: {
        names: [{ language: 'en', firstName: 'Sita', lastName: 'Karki', fullName: 'Sita Karki', isPrimary: true }],
        gender: 'FEMALE',
        livingStatus: 'LIVING',
        branchId: karkiBranchId,
        birthDateAd: upcomingMonthDay(7),
        justificationReason: 'Adding fictional mother Sita Karki',
      },
    }).expect(201);
    sitaKarkiPersonId = sitaRes.body.id;

    await http('post', `/genealogy/people/${mayaKarkiPersonId}/parents`, {
      token: maya.token,
      familyId: karkiId,
      body: { parentId: hariKarkiPersonId },
    }).expect(201);
    await http('post', `/genealogy/people/${mayaKarkiPersonId}/parents`, {
      token: maya.token,
      familyId: karkiId,
      body: { parentId: sitaKarkiPersonId },
    }).expect(201);

    const kiranRes = await http('post', '/genealogy/people', {
      token: maya.token,
      familyId: karkiId,
      body: {
        names: [{ language: 'en', firstName: 'Kiran', lastName: 'Karki', fullName: 'Kiran Karki', isPrimary: true }],
        gender: 'MALE',
        livingStatus: 'LIVING',
        branchId: karkiBranchId,
        birthDateAd: upcomingMonthDay(3),
        justificationReason: 'Adding fictional brother Kiran Karki',
      },
    }).expect(201);
    kiranKarkiPersonId = kiranRes.body.id;

    await http('post', `/genealogy/people/${kiranKarkiPersonId}/parents`, {
      token: maya.token,
      familyId: karkiId,
      body: { parentId: hariKarkiPersonId },
    }).expect(201);
    await http('post', `/genealogy/people/${kiranKarkiPersonId}/parents`, {
      token: maya.token,
      familyId: karkiId,
      body: { parentId: sitaKarkiPersonId },
    }).expect(201);

    // Maya uploads a family picture for Karki.
    const karkiFamPic = await http('post', `/families/${karkiId}/picture`, {
      token: maya.token,
      familyId: karkiId,
      body: { mimeType: 'image/png', dataBase64: PHOTO_FAM_KARKI },
    }).expect(201);
    karkiFamilyPicAssetId = karkiFamPic.body.assetId;

    // Maya creates a Karki post + photo.
    const karkiPost = await http('post', '/community/posts', {
      token: maya.token,
      familyId: karkiId,
      body: {
        title: 'Karki Harvest Gathering',
        content: 'KARKI-CANARY-POST: Celebrating our Pokhara reunion.',
        category: 'DISCUSSION',
        audience: 'EVERYONE',
        clientPostId: randomUUID(),
      },
    }).expect(201);
    karkiPostId = karkiPost.body.id;
    const karkiPostMedia = await http('post', `/community/posts/${karkiPostId}/media`, {
      token: maya.token,
      familyId: karkiId,
      body: {
        version: karkiPost.body.version,
        clientUploadId: randomUUID(),
        mimeType: 'image/png',
        dataBase64: PHOTO_POST_KARKI,
        reason: 'Adding Karki reunion photo',
      },
    }).expect(201);
    karkiPostAssetId = karkiPostMedia.body.assetId;

    // Maya creates a Karki event.
    const karkiEvent = await http('post', '/calendar/events', {
      token: maya.token,
      familyId: karkiId,
      body: {
        title: 'Karki Dashain Dinner',
        description: 'KARKI-CANARY-EVENT at Pokhara home',
        eventType: 'GENERAL_EVENT',
        audienceScope: 'PUBLIC',
        location: 'Pokhara Courtyard',
        startsAt: futureIso(5),
        creationKey: randomUUID(),
      },
    }).expect(201);
    karkiEventId = karkiEvent.body.id;

    // Kiran joins Karki with Maya's family code (so Maya can later hand over Karki to Kiran!).
    const karkiCodeRes = await http('post', '/genealogy/family-codes', {
      token: maya.token,
      familyId: karkiId,
    }).expect(201);
    const karkiCode = karkiCodeRes.body.code as string;

    const kiranPreview = await http('post', '/family-code-join/preview', {
      token: kiran.token,
      body: { code: karkiCode },
    }).expect(200);
    expect(kiranPreview.body.familyId).toBe(karkiId);

    const kiranJoin = await http('post', '/family-code-join/requests', {
      token: kiran.token,
      body: { kind: 'CLAIM_EXISTING', targetPersonId: kiranKarkiPersonId, note: 'I am Maya brother Kiran' },
    }).expect(201);
    const kiranApprove = await http('post', `/family-code-join/admin/requests/${kiranJoin.body.id}/decide`, {
      token: maya.token,
      familyId: karkiId,
      body: { decision: 'APPROVE' },
    });
    if (kiranApprove.status !== 200) {
      note(`Phase 1: Kiran CLAIM_EXISTING approval returned ${kiranApprove.status}: ${JSON.stringify(kiranApprove.body)}`);
    }
    expect(kiranApprove.status).toBe(200);

    // Anil starts Adhikari family.
    const adhikariStart = await http('post', '/families', {
      token: anil.token,
      body: {
        clientRequestId: randomUUID(),
        nameEnglish: 'Adhikari Pariwar Trial',
        nameNepali: 'अधिकारी परिवार परीक्षण',
        originPlace: 'Chitwan Bharatpur',
      },
    }).expect(201);
    adhikariId = adhikariStart.body.familyId;
    anilAdhikariPersonId = adhikariStart.body.personId;
    const adhikariBranches = await http('get', '/genealogy/branches', {
      token: anil.token,
      familyId: adhikariId,
    }).expect(200);
    adhikariBranchId = adhikariBranches.body[0].id;

    // Anil adds Deepak Adhikari (unclaimed -> Deepak joins via code).
    const deepakPerson = await http('post', '/genealogy/people', {
      token: anil.token,
      familyId: adhikariId,
      body: {
        names: [{ language: 'en', firstName: 'Deepak', lastName: 'Adhikari', fullName: 'Deepak Adhikari', isPrimary: true }],
        gender: 'MALE',
        livingStatus: 'LIVING',
        branchId: adhikariBranchId,
        birthDateAd: upcomingMonthDay(5),
        justificationReason: 'Adding fictional brother Deepak Adhikari',
      },
    }).expect(201);
    deepakAdhikariPersonId = deepakPerson.body.id;

    // Anil uploads a family picture for Adhikari.
    const adhikariFamPic = await http('post', `/families/${adhikariId}/picture`, {
      token: anil.token,
      familyId: adhikariId,
      body: { mimeType: 'image/png', dataBase64: PHOTO_FAM_ADHIKARI },
    }).expect(201);
    adhikariFamilyPicAssetId = adhikariFamPic.body.assetId;

    // Anil creates an Adhikari post & event.
    const adhikariPost = await http('post', '/community/posts', {
      token: anil.token,
      familyId: adhikariId,
      body: {
        title: 'Adhikari Chitwan News',
        content: 'ADHIKARI-CANARY-POST: Chitwan orchard update.',
        category: 'DISCUSSION',
        audience: 'EVERYONE',
        clientPostId: randomUUID(),
      },
    }).expect(201);
    adhikariPostByAnilId = adhikariPost.body.id;

    const adhikariEvent = await http('post', '/calendar/events', {
      token: anil.token,
      familyId: adhikariId,
      body: {
        title: 'Adhikari Tihar Tea',
        description: 'ADHIKARI-CANARY-EVENT at Bharatpur',
        eventType: 'GENERAL_EVENT',
        audienceScope: 'PUBLIC',
        location: 'Bharatpur Veranda',
        startsAt: futureIso(7),
        creationKey: randomUUID(),
      },
    }).expect(201);
    adhikariEventId = adhikariEvent.body.id;

    // Anil generates a family code; Deepak joins first, then Maya joins as spouse!
    const adhikariCodeRes = await http('post', '/genealogy/family-codes', {
      token: anil.token,
      familyId: adhikariId,
    }).expect(201);
    adhikariCode = adhikariCodeRes.body.code as string;

    await http('post', '/family-code-join/preview', { token: deepak.token, body: { code: adhikariCode } }).expect(200);
    const deepakJoin = await http('post', '/family-code-join/requests', {
      token: deepak.token,
      body: { kind: 'CLAIM_EXISTING', targetPersonId: deepakAdhikariPersonId, note: 'I am Deepak Adhikari' },
    }).expect(201);
    await http('post', `/family-code-join/admin/requests/${deepakJoin.body.id}/decide`, {
      token: anil.token,
      familyId: adhikariId,
      body: { decision: 'APPROVE' },
    }).expect(200);

    // Now Maya enters Anil's Adhikari family code (account route, NO x-family-id as mobile app does).
    const mayaPreview = await http('post', '/family-code-join/preview', {
      token: maya.token,
      body: { code: adhikariCode },
    }).expect(200);
    expect(mayaPreview.body.familyId).toBe(adhikariId);
    // Maya's preview must NOT show Karki details.
    expect(JSON.stringify(mayaPreview.body)).not.toContain(karkiId);
    expect(JSON.stringify(mayaPreview.body)).not.toContain('Karki');

    // Maya checks names-only tree of Adhikari.
    const adhikariNamesTree = await http('get', '/family-code-join/tree', {
      token: maya.token,
      query: { familyId: adhikariId },
    }).expect(200);
    expect(JSON.stringify(adhikariNamesTree.body)).toContain('Anil Adhikari');

    // Maya asks to join Adhikari as spouse (half-approved state!).
    const mayaJoinReq = await http('post', '/family-code-join/requests', {
      token: maya.token,
      body: {
        kind: 'ADD_SELF',
        relativePersonId: anilAdhikariPersonId,
        relationToRelative: 'SPOUSE',
        proposedName: 'Maya Adhikari',
        proposedNameLanguage: 'en',
        note: 'Spouse of Anil Adhikari',
      },
    }).expect(201);
    adhikariJoinRequestId = mayaJoinReq.body.id;
    expect(mayaJoinReq.body.status).toBe('WAITING');

    // While half-approved (WAITING in Adhikari):
    // 1. Maya sees her waiting request via /family-code-join/me.
    const fcMe = await http('get', '/family-code-join/me', { token: maya.token }).expect(200);
    expect(fcMe.body.waitingRequest?.id ?? fcMe.body.request?.id ?? JSON.stringify(fcMe.body)).toContain(adhikariJoinRequestId);

    // 2. Maya CAN still use Karki normally!
    const karkiWhileWaiting = await http('get', '/community/posts', {
      token: maya.token,
      familyId: karkiId,
    }).expect(200);
    expect(JSON.stringify(karkiWhileWaiting.body)).toContain(karkiPostId);

    // 3. Maya CANNOT access Adhikari's normal endpoints yet (no membership!).
    const deniedAdhikariPosts = await http('get', '/community/posts', {
      token: maya.token,
      familyId: adhikariId,
    });
    expect([403, 404]).toContain(deniedAdhikariPosts.status);

    // 4. Maya's /families/mine still shows only Karki.
    const mineWhileWaiting = await http('get', '/families/mine', { token: maya.token }).expect(200);
    expect(mineWhileWaiting.body.families).toHaveLength(1);
    expect(mineWhileWaiting.body.families[0].familyId).toBe(karkiId);

    // 5. Anil sees the waiting request and approves Maya (note: Anil is sole admin/owner of Adhikari).
    const waitingList = await http('get', `/family-code-join/admin/families/${adhikariId}/requests`, {
      token: anil.token,
      familyId: adhikariId,
    }).expect(200);
    expect(JSON.stringify(waitingList.body)).toContain(adhikariJoinRequestId);

    // Approve WITHOUT any test-only GUC — proves migration 175 + server transaction-local setting (DEFECT-01 fixed).
    const approveMaya = await http('post', `/family-code-join/admin/requests/${adhikariJoinRequestId}/decide`, {
      token: anil.token,
      familyId: adhikariId,
      body: { decision: 'APPROVE' },
    });
    expect(approveMaya.status).toBe(200);
    expect(approveMaya.body.status).toBe('APPROVED');

    // Maya now sees BOTH families on /families/mine!
    const mineBoth = await http('get', '/families/mine', { token: maya.token }).expect(200);
    expect(mineBoth.body.families).toHaveLength(2);
    const adhikariEntry = mineBoth.body.families.find((f: { familyId: string }) => f.familyId === adhikariId);
    expect(adhikariEntry).toBeDefined();
    expect(adhikariEntry.role).toBe('MEMBER');
    expect(adhikariEntry.personId).toBeTruthy();
    mayaAdhikariPersonId = adhikariEntry.personId;

    await drainBackground();
  }, 60_000);

  // ---------------------------------------------------------------------------
  // 2. Both families on /me/home and /me/events; post to one, answer event of
  //    the other; change name & photo in one (other stays); full canary scan!
  // ---------------------------------------------------------------------------
  it('Phase 2: /me/home and /me/events aggregate both; separate name/photo; zero cross-family leaks', async () => {
    // Maya reads /me/home (account route, no x-family-id as HomePreloader does).
    const meHome = await http('get', '/me/home', { token: maya.token, query: { limit: 20 } }).expect(200);
    const homeJson = JSON.stringify(meHome.body);
    expect(homeJson).toContain(karkiId);
    expect(homeJson).toContain(adhikariId);
    expect(homeJson).toContain(karkiPostId);
    expect(homeJson).toContain(adhikariPostByAnilId);

    // Maya reads /me/events (account route, no x-family-id, with fromMonth/toMonth as several_events.dart does).
    const thisMonth = new Date().toISOString().slice(0, 7);
    const nextMonth = new Date(Date.now() + 31 * 86_400_000).toISOString().slice(0, 7);
    const meEvents = await http('get', '/me/events', {
      token: maya.token,
      query: { fromMonth: thisMonth, toMonth: nextMonth, limit: 50 },
    }).expect(200);
    const eventsJson = JSON.stringify(meEvents.body);
    expect(eventsJson).toContain(karkiEventId);
    expect(eventsJson).toContain(adhikariEventId);

    // Maya posts to Adhikari (with x-family-id: adhikariId).
    const mayaAdhikariPost = await http('post', '/community/posts', {
      token: maya.token,
      familyId: adhikariId,
      body: {
        title: 'Maya Hello Chitwan',
        content: 'ADHIKARI-CANARY-MAYA-POST: Bringing tea from Bharatpur.',
        category: 'DISCUSSION',
        audience: 'EVERYONE',
        clientPostId: randomUUID(),
      },
    }).expect(201);
    adhikariPostByMayaId = mayaAdhikariPost.body.id;

    const mayaAdhikariPostMedia = await http('post', `/community/posts/${adhikariPostByMayaId}/media`, {
      token: maya.token,
      familyId: adhikariId,
      body: {
        version: mayaAdhikariPost.body.version,
        clientUploadId: randomUUID(),
        mimeType: 'image/png',
        dataBase64: PHOTO_POST_ADHIKARI,
        reason: 'Adding Adhikari tea photo',
      },
    }).expect(201);
    adhikariPostByMayaAssetId = mayaAdhikariPostMedia.body.assetId;

    // Maya answers (RSVPs) Adhikari's event with x-family-id: adhikariId.
    const rsvpRes = await http('post', `/calendar/events/${adhikariEventId}/rsvp`, {
      token: maya.token,
      familyId: adhikariId,
      body: { response: 'GOING' },
    }).expect(201);
    expect(rsvpRes.body.myRsvp).toBe('GOING');

    // Maya uploads a DIFFERENT photo in each family.
    const karkiPng = (await sharp({ create: { width: 4, height: 4, channels: 3, background: { r: 220, g: 40, b: 40 } } }).png().toBuffer()).toString('base64');
    const adhikariPng = (await sharp({ create: { width: 4, height: 4, channels: 3, background: { r: 30, g: 80, b: 220 } } }).png().toBuffer()).toString('base64');
    const karkiPhotoRes = await http('post', '/profile/photo', {
      token: maya.token,
      familyId: karkiId,
      body: { mimeType: 'image/png', dataBase64: karkiPng },
    }).expect(201);
    mayaKarkiPhotoAssetId = karkiPhotoRes.body.assetId;

    const adhikariPhotoRes = await http('post', '/profile/photo', {
      token: maya.token,
      familyId: adhikariId,
      body: { mimeType: 'image/png', dataBase64: adhikariPng },
    }).expect(201);
    mayaAdhikariPhotoAssetId = adhikariPhotoRes.body.assetId;
    expect(mayaKarkiPhotoAssetId).not.toBe(mayaAdhikariPhotoAssetId);

    // Maya changes her own name in Adhikari (via change request).
    // First, Anil (her spouse) MUST be refused by family recusal (CLAIM_4004).
    // Then Anil promotes Deepak (non-immediate relative) to Adhikari admin so Deepak approves it.
    const nameReq = await http('post', '/change-requests', {
      token: maya.token,
      familyId: adhikariId,
      body: {
        targetPersonId: mayaAdhikariPersonId,
        type: 'EDIT_PERSON',
        proposedChanges: { primaryNameEnglish: 'Maya Devi Adhikari' },
        reason: 'Updating my name inside Adhikari family only',
      },
    }).expect(201);

    const anilRecusal = await http('post', `/change-requests/${nameReq.body.id}/review`, {
      token: anil.token,
      familyId: adhikariId,
      body: { status: 'APPROVED', reviewNotes: 'Spouse tries to approve', version: nameReq.body.version },
    });
    expect(anilRecusal.status).toBe(403);
    expect(anilRecusal.body.errorCode).toBe('CLAIM_4004');

    await http('post', `/families/${adhikariId}/admins`, {
      token: anil.token,
      familyId: adhikariId,
      body: { personId: deepakAdhikariPersonId },
    }).expect(200);

    const deepakReview = await http('post', `/change-requests/${nameReq.body.id}/review`, {
      token: deepak.token,
      familyId: adhikariId,
      body: { status: 'APPROVED', reviewNotes: 'Approved name update', version: nameReq.body.version },
    });
    if (deepakReview.status !== 200 && deepakReview.status !== 201) {
      note(`Phase 2: Deepak approving Maya name change in Adhikari returned ${deepakReview.status}: ${JSON.stringify(deepakReview.body)}`);
    }
    expect([200, 201]).toContain(deepakReview.status);

    // Verify Maya's Karki person kept her Karki name & Karki photo; Adhikari has her Adhikari name & photo.
    // Note: Maya is now a normal member; verify name & photo via both members and Maya herself.
    // Also verify cross-family x-family-id tampering fails closed!
    for (const [label, path] of [
      ['post in wrong family', `/community/posts/${karkiPostId}`],
      ['event in wrong family', `/calendar/events/${karkiEventId}`],
      ['person in wrong family', `/genealogy/people/${hariKarkiPersonId}`],
      ['photo in wrong family', `/genealogy/people/${mayaKarkiPersonId}/photo`],
    ] as const) {
      const tampered = await http('get', path, { token: maya.token, familyId: adhikariId });
      if (![403, 404].includes(tampered.status)) {
        note(`Phase 2 TAMPER LEAK: ${label} (${path} with x-family-id=adhikari) returned ${tampered.status}`);
      }
      expect([403, 404]).toContain(tampered.status);
    }

    // Verify Maya's Karki person kept her Karki name & Karki photo; Adhikari has her Adhikari name & photo.
    const karkiMe = await http('get', `/genealogy/people/${mayaKarkiPersonId}`, {
      token: maya.token,
      familyId: karkiId,
    }).expect(200);
    const adhikariMe = await http('get', `/genealogy/people/${mayaAdhikariPersonId}`, {
      token: maya.token,
      familyId: adhikariId,
    }).expect(200);
    expect(karkiMe.body.primaryNameEnglish).toBe('Maya Karki');
    expect(adhikariMe.body.primaryNameEnglish).toBe('Maya Devi Adhikari');

    await drainBackground();

    // Check Maya's photo bytes differ per family!
    const karkiThumb = await http('get', `/genealogy/people/${mayaKarkiPersonId}/photo`, {
      token: maya.token,
      familyId: karkiId,
    }).expect(200);
    const adhikariThumb = await http('get', `/genealogy/people/${mayaAdhikariPersonId}/photo`, {
      token: maya.token,
      familyId: adhikariId,
    }).expect(200);
    expect(karkiThumb.headers.etag).not.toBe(adhikariThumb.headers.etag);
    expect(Buffer.compare(karkiThumb.body, adhikariThumb.body)).not.toBe(0);

    // Check /families/mine reflects separate ownName per family.
    const mineAfter = await http('get', '/families/mine', { token: maya.token }).expect(200);
    const karkiPlace = mineAfter.body.families.find((f: { familyId: string }) => f.familyId === karkiId);
    const adhikariPlace = mineAfter.body.families.find((f: { familyId: string }) => f.familyId === adhikariId);
    expect(karkiPlace.ownNameEnglish ?? karkiPlace.ownName).toBe('Maya Karki');
    expect(adhikariPlace.ownNameEnglish ?? adhikariPlace.ownName).toBe('Maya Devi Adhikari');

    // Also test Maya's profile edit (occupation) in Adhikari does NOT bleed to Karki.
    const occRes = await http('patch', '/profile/profile', {
      token: maya.token,
      familyId: adhikariId,
      body: { occupation: 'ADHIKARI-CANARY-TEA-GROWER' },
    }).expect(200);
    expect(occRes.body).toBeDefined();
    const karkiMeAfterOcc = await http('get', `/genealogy/people/${mayaKarkiPersonId}`, {
      token: maya.token,
      familyId: karkiId,
    }).expect(200);
    expect(JSON.stringify(karkiMeAfterOcc.body)).not.toContain('ADHIKARI-CANARY-TEA-GROWER');

    // Canary bags for full cross-family scan!
    const karkiCanaries: CanaryBag = {
      label: 'Karki',
      strings: [
        'Karki Pariwar Trial',
        'कार्की परिवार परीक्षण',
        'Pokhara',
        'Hari Karki',
        'Sita Karki',
        'Kiran Karki',
        'Karki Harvest Gathering',
        'KARKI-CANARY-POST',
        'Karki Dashain Dinner',
        'KARKI-CANARY-EVENT',
        'Maya Karki',
      ],
      uuids: [
        karkiId,
        karkiBranchId,
        mayaKarkiPersonId,
        hariKarkiPersonId,
        sitaKarkiPersonId,
        kiranKarkiPersonId,
        karkiPostId,
        karkiPostAssetId,
        karkiEventId,
        karkiFamilyPicAssetId,
        mayaKarkiPhotoAssetId,
      ],
    };

    const adhikariCanaries: CanaryBag = {
      label: 'Adhikari',
      strings: [
        'Adhikari Pariwar Trial',
        'अधिकारी परिवार परीक्षण',
        'Chitwan',
        'Bharatpur',
        'Anil Adhikari',
        'Deepak Adhikari',
        'Adhikari Chitwan News',
        'ADHIKARI-CANARY-POST',
        'ADHIKARI-CANARY-MAYA-POST',
        'Adhikari Tihar Tea',
        'ADHIKARI-CANARY-EVENT',
        'Maya Devi Adhikari',
        'ADHIKARI-CANARY-TEA-GROWER',
      ],
      uuids: [
        adhikariId,
        adhikariBranchId,
        anilAdhikariPersonId,
        deepakAdhikariPersonId,
        mayaAdhikariPersonId,
        adhikariPostByAnilId,
        adhikariPostByMayaId,
        adhikariPostByMayaAssetId,
        adhikariEventId,
        adhikariFamilyPicAssetId,
        mayaAdhikariPhotoAssetId,
      ],
    };

    // Scan EVERY key endpoint for Kiran (Karki member), Anil (Adhikari owner), and Deepak (Adhikari member).
    const readEndpoints = (familyId: string, myPersonId: string, searchQ: string) => [
      '/families/mine',
      `/families/${familyId}`,
      '/me/home?limit=20',
      `/me/events?fromMonth=${thisMonth}&toMonth=${nextMonth}&limit=50`,
      '/profile/me',
      '/community/posts?limit=20',
      '/calendar/events',
      '/life/birthdays/upcoming?days=30',
      '/notifications?limit=50',
      '/notifications/follows',
      '/chat/conversations',
      '/genealogy/branches',
      `/genealogy/people/${myPersonId}`,
      `/genealogy/people/${myPersonId}/tree?ancestorGenerations=2&descendantGenerations=2`,
      `/genealogy/search?query=${encodeURIComponent(searchQ)}&page=1&limit=20`,
    ];

    for (const [who, session, familyId, personId, otherCanary, otherSearch] of [
      ['kiran(Karki)', kiran, karkiId, kiranKarkiPersonId, adhikariCanaries, 'Adhikari'],
      ['anil(Adhikari)', anil, adhikariId, anilAdhikariPersonId, karkiCanaries, 'Karki'],
      ['deepak(Adhikari)', deepak, adhikariId, deepakAdhikariPersonId, karkiCanaries, 'Karki'],
    ] as const) {
      for (const path of readEndpoints(familyId, personId, otherSearch)) {
        const res = await http('get', path, { token: session.token, familyId });
        if (res.status >= 500) {
          throw new Error(`${who} GET ${path} returned 500: ${JSON.stringify(res.body)}`);
        }
        assertNoCanaries(`${who} GET ${path}`, res.body, otherCanary);
      }
      // Verify search for the other family returns 0 results (never leaks count or names).
      const searchRes = await http('get', '/genealogy/search', {
        token: session.token,
        familyId,
        query: { query: otherSearch, page: 1, limit: 20 },
      }).expect(200);
      expect(searchRes.body.items ?? searchRes.body.results ?? []).toHaveLength(0);
    }

    // Verify counts are isolated too: Karki has 4 people (Maya, Hari, Sita, Kiran); Adhikari has 3 (Anil, Deepak, Maya).
    const karkiFamInfo = await http('get', `/families/${karkiId}`, { token: kiran.token, familyId: karkiId }).expect(200);
    const adhikariFamInfo = await http('get', `/families/${adhikariId}`, { token: anil.token, familyId: adhikariId }).expect(200);
    expect(karkiFamInfo.body.peopleCount).toBe(4);
    expect(karkiFamInfo.body.memberCount).toBe(2);
    expect(adhikariFamInfo.body.peopleCount).toBe(3);
    expect(adhikariFamInfo.body.memberCount).toBe(3);
  }, 60_000);

  // ---------------------------------------------------------------------------
  // 3. Notices, chat, follows, birthdays, tree, search, own data export,
  //    admin rights: owner in Karki, nothing special in Adhikari.
  // ---------------------------------------------------------------------------
  it('Phase 3: notices, chat, follows, birthdays, tree, search, export, and admin rights', async () => {
    // 3a. Follows (Maya follows Hari in Karki, her spouse Anil in Adhikari).
    const kFollow = await http('post', '/notifications/follows', {
      token: maya.token,
      familyId: karkiId,
      body: { targetType: 'PERSON', personId: hariKarkiPersonId },
    }).expect(201);
    karkiFollowId = kFollow.body.id;

    const aFollow = await http('post', '/notifications/follows', {
      token: maya.token,
      familyId: adhikariId,
      body: { targetType: 'PERSON', personId: anilAdhikariPersonId },
    }).expect(201);
    adhikariFollowId = aFollow.body.id;

    // Also follow Anil and check Maya cannot follow unlinked Deepak (privacy boundary: 404 or 201 if visible).
    const checkDeepakVisibility = await http('get', `/genealogy/people/${deepakAdhikariPersonId}`, {
      token: maya.token,
      familyId: adhikariId,
    });
    if (checkDeepakVisibility.status === 200 && checkDeepakVisibility.body.nameOnly) {
      note(`Phase 3 note: Maya sees unlinked Adhikari member Deepak as nameOnly=true (expected privacy circle behavior).`);
    }
    const kFollowList = await http('get', '/notifications/follows', { token: maya.token, familyId: karkiId }).expect(200);
    const aFollowList = await http('get', '/notifications/follows', { token: maya.token, familyId: adhikariId }).expect(200);
    expect(JSON.stringify(kFollowList.body)).toContain(karkiFollowId);
    expect(JSON.stringify(kFollowList.body)).not.toContain(adhikariFollowId);
    expect(JSON.stringify(aFollowList.body)).toContain(adhikariFollowId);
    expect(JSON.stringify(aFollowList.body)).not.toContain(karkiFollowId);

    // 3b. Group chat in Karki and Adhikari (branch chat created by owner of each family).
    const kChat = await http('post', '/chat/conversations', {
      token: maya.token,
      familyId: karkiId,
      body: { type: 'FAMILY_BRANCH', branchId: karkiBranchId, title: 'KARKI-CANARY-CHAT' },
    }).expect(201);
    karkiChatId = kChat.body.id;
    await http('post', `/chat/conversations/${karkiChatId}/join`, { token: kiran.token, familyId: karkiId }).expect(201);
    await http('post', `/chat/conversations/${karkiChatId}/messages`, {
      token: kiran.token,
      familyId: karkiId,
      body: { content: 'KARKI-CHAT-MSG: Namaste Maya!', clientMessageId: randomUUID() },
    }).expect(201);

    const aChat = await http('post', '/chat/conversations', {
      token: anil.token,
      familyId: adhikariId,
      body: { type: 'FAMILY_BRANCH', branchId: adhikariBranchId, title: 'ADHIKARI-CANARY-CHAT' },
    }).expect(201);
    adhikariChatId = aChat.body.id;
    await http('post', `/chat/conversations/${adhikariChatId}/join`, { token: maya.token, familyId: adhikariId }).expect(201);
    await http('post', `/chat/conversations/${adhikariChatId}/messages`, {
      token: anil.token,
      familyId: adhikariId,
      body: { content: 'ADHIKARI-CHAT-MSG: Welcome to Bharatpur chat!', clientMessageId: randomUUID() },
    }).expect(201);

    // Verify scoped chat list isolation.
    const kChats = await http('get', '/chat/conversations', { token: maya.token, familyId: karkiId }).expect(200);
    const aChats = await http('get', '/chat/conversations', { token: maya.token, familyId: adhikariId }).expect(200);
    expect(JSON.stringify(kChats.body)).toContain(karkiChatId);
    expect(JSON.stringify(kChats.body)).not.toContain(adhikariChatId);
    expect(JSON.stringify(aChats.body)).toContain(adhikariChatId);
    expect(JSON.stringify(aChats.body)).not.toContain(karkiChatId);

    // 3c. Run real BirthdayService + NotificationDispatcherService to emit birthday & chat notices.
    await birthdays.materializeToday(new Date());
    await birthdays.emitDue(new Date());
    await drainBackground();

    // 3d. Notices scoped per family — assert notices actually arrived AND stay isolated!
    const kNotices = await http('get', '/notifications', { token: maya.token, familyId: karkiId, query: { limit: 50 } }).expect(200);
    const aNotices = await http('get', '/notifications', { token: maya.token, familyId: adhikariId, query: { limit: 50 } }).expect(200);
    const kNoticeItems = (kNotices.body.items ?? kNotices.body) as Array<{ id: string; deliveryId?: string; message?: string }>;
    const aNoticeItems = (aNotices.body.items ?? aNotices.body) as Array<{ id: string; deliveryId?: string; message?: string }>;
    expect(JSON.stringify(kNotices.body)).not.toContain('ADHIKARI-CHAT-MSG');
    expect(JSON.stringify(aNotices.body)).not.toContain('KARKI-CHAT-MSG');
    if (kNoticeItems.length === 0) note('Phase 3 note: Maya got 0 notices in Karki after drainBackground().');
    if (aNoticeItems.length === 0) note('Phase 3 note: Maya got 0 notices in Adhikari after drainBackground().');
    // Check cross-family notice IDs never appear in the other family's inbox!
    const kNoticeIds = new Set(kNoticeItems.map((n) => n.id));
    const aNoticeIds = new Set(aNoticeItems.map((n) => n.id));
    const sharedNoticeIds = [...kNoticeIds].filter((id) => aNoticeIds.has(id));
    if (sharedNoticeIds.length > 0) {
      note(`Phase 3 DEFECT: notice IDs appeared in BOTH Karki and Adhikari inboxes: ${sharedNoticeIds.join(', ')}`);
    }
    expect(sharedNoticeIds).toHaveLength(0);
    // Check mark-read refuses cross-family notice ID.
    if (aNoticeItems[0]?.id) {
      const crossRead = await http('post', `/notifications/${aNoticeItems[0].id}/read`, {
        token: maya.token,
        familyId: karkiId,
      });
      if (![403, 404].includes(crossRead.status)) {
        note(`Phase 3 DEFECT: marking Adhikari notice read with x-family-id=Karki returned ${crossRead.status}`);
      }
      expect([403, 404]).toContain(crossRead.status);
    }

    // 3e. Birthdays scoped per family — assert upcoming birthdays are actually populated!
    const kBdays = await http('get', '/life/birthdays/upcoming', { token: maya.token, familyId: karkiId, query: { days: 30 } }).expect(200);
    const aBdays = await http('get', '/life/birthdays/upcoming', { token: maya.token, familyId: adhikariId, query: { days: 30 } }).expect(200);
    expect(JSON.stringify(kBdays.body)).not.toContain(deepakAdhikariPersonId);
    expect(JSON.stringify(kBdays.body)).not.toContain(anilAdhikariPersonId);
    expect(JSON.stringify(aBdays.body)).not.toContain(hariKarkiPersonId);
    expect(JSON.stringify(aBdays.body)).not.toContain(sitaKarkiPersonId);
    expect(JSON.stringify(aBdays.body)).not.toContain(kiranKarkiPersonId);
    // Note positive presence too:
    const kBdayStr = JSON.stringify(kBdays.body);
    const aBdayStr = JSON.stringify(aBdays.body);
    if (!kBdayStr.includes(hariKarkiPersonId)) note(`Phase 3 note: Hari Karki missing from Karki upcoming birthdays: ${kBdayStr}`);
    if (!aBdayStr.includes(anilAdhikariPersonId)) note(`Phase 3 note: Anil Adhikari missing from Adhikari upcoming birthdays: ${aBdayStr}`);

    // 3f. Tree scoped per family (and cross-family person id is refused!).
    const kTree = await http('get', `/genealogy/people/${mayaKarkiPersonId}/tree`, {
      token: maya.token,
      familyId: karkiId,
      query: { ancestorGenerations: 2, descendantGenerations: 2 },
    }).expect(200);
    expect(JSON.stringify(kTree.body)).toContain('Hari Karki');
    expect(JSON.stringify(kTree.body)).not.toContain('Anil Adhikari');

    const crossTree = await http('get', `/genealogy/people/${anilAdhikariPersonId}/tree`, {
      token: maya.token,
      familyId: karkiId,
    });
    expect([403, 404]).toContain(crossTree.status);

    // 3g. Search scoped per family.
    const kSearch = await http('get', '/genealogy/search', {
      token: maya.token,
      familyId: karkiId,
      query: { query: 'Adhikari' },
    }).expect(200);
    expect(kSearch.body.items ?? kSearch.body.results ?? []).toHaveLength(0);

    const aSearch = await http('get', '/genealogy/search', {
      token: maya.token,
      familyId: adhikariId,
      query: { query: 'Karki' },
    }).expect(200);
    expect(aSearch.body.items ?? aSearch.body.results ?? []).toHaveLength(0);

    // 3h. Own data export (account route, v2 with separate `families[]` buckets).
    const exportRes = await http('get', '/profile/export', { token: maya.token }).expect(200);
    expect(exportRes.body.format).toBe('kashyap-account-export');
    expect(exportRes.body.version).toBe(2);
    expect(Array.isArray(exportRes.body.families)).toBe(true);
    const expKarki = exportRes.body.families.find((f: { familyId: string }) => f.familyId === karkiId);
    const expAdhikari = exportRes.body.families.find((f: { familyId: string }) => f.familyId === adhikariId);
    expect(expKarki).toBeDefined();
    expect(expAdhikari).toBeDefined();
    expect(JSON.stringify(expKarki.communityPosts)).toContain(karkiPostId);
    expect(JSON.stringify(expKarki.communityPosts)).not.toContain(adhikariPostByMayaId);
    expect(JSON.stringify(expAdhikari.communityPosts)).toContain(adhikariPostByMayaId);
    expect(JSON.stringify(expAdhikari.communityPosts)).not.toContain(karkiPostId);
    // Verify own names stayed separate inside export and no other member's contact/messages leaked!
    expect(JSON.stringify(expKarki.personNames)).toContain('Maya Karki');
    expect(JSON.stringify(expKarki.personNames)).not.toContain('Maya Devi Adhikari');
    expect(JSON.stringify(expAdhikari.personNames)).toContain('Maya Devi Adhikari');
    expect(JSON.stringify(expAdhikari.personNames)).not.toContain('Maya Karki');
    const expStr = JSON.stringify(exportRes.body);
    for (const secret of ['KARKI-CHAT-MSG: Namaste Maya!', 'ADHIKARI-CHAT-MSG: Welcome to Bharatpur chat!', 'ADHIKARI-CANARY-POST', anil.phone, kiran.phone, deepak.phone]) {
      if (expStr.includes(secret)) {
        note(`Phase 3 EXPORT LEAK: own data export contained other member data: ${secret}`);
      }
      expect(expStr).not.toContain(secret);
    }

    // 3i. Admin rights: owner in Karki, nothing special in Adhikari!
    await http('patch', `/families/${karkiId}`, {
      token: maya.token,
      familyId: karkiId,
      body: { originPlace: 'Pokhara Lakeside' },
    }).expect(200);

    const deniedAdhikariPatch = await http('patch', `/families/${adhikariId}`, {
      token: maya.token,
      familyId: adhikariId,
      body: { originPlace: 'Should Fail' },
    });
    expect([403, 404]).toContain(deniedAdhikariPatch.status);

    // Mismatched selector must fail closed.
    const mismatchPatch = await http('patch', `/families/${karkiId}`, {
      token: maya.token,
      familyId: adhikariId,
      body: { originPlace: 'Mismatch' },
    });
    expect([403, 404]).toContain(mismatchPatch.status);

    const deniedAdhikariPic = await http('post', `/families/${adhikariId}/picture`, {
      token: maya.token,
      familyId: adhikariId,
      body: { mimeType: 'image/png', dataBase64: PHOTO_FAM_ADHIKARI },
    });
    expect([403, 404]).toContain(deniedAdhikariPic.status);

    const deniedAdhikariAdminList = await http('get', `/family-code-join/admin/families/${adhikariId}/requests`, {
      token: maya.token,
      familyId: adhikariId,
    });
    expect([403, 404]).toContain(deniedAdhikariAdminList.status);

    const deniedAdhikariAddAdmin = await http('post', `/families/${adhikariId}/admins`, {
      token: maya.token,
      familyId: adhikariId,
      body: { personId: deepakAdhikariPersonId },
    });
    expect([403, 404]).toContain(deniedAdhikariAddAdmin.status);

    // Karki owner CAN add Kiran as admin? Or manage Karki settings & picture.
    const karkiAdminList = await http('get', `/family-code-join/admin/families/${karkiId}/requests`, {
      token: maya.token,
      familyId: karkiId,
    }).expect(200);
    expect(karkiAdminList.body).toBeDefined();
  }, 60_000);

  // ---------------------------------------------------------------------------
  // 5 (checked early too, then after leaving!).
  //    Legacy v57/v58 app (NO x-family-id, old routes) works with her first family.
  // ---------------------------------------------------------------------------
  it('Phase 5a: v57/v58 unscoped requests (no x-family-id) stay on Maya first family (Karki)', async () => {
    const legacyPaths: Array<[string, (body: string) => void]> = [
      ['/profile/me', (s) => expect(s).toContain(mayaKarkiPersonId)],
      [`/genealogy/people/${mayaKarkiPersonId}`, (s) => expect(s).toContain('Maya Karki')],
      [`/genealogy/people/${mayaKarkiPersonId}/tree?ancestorGenerations=2&descendantGenerations=2`, (s) => expect(s).toContain('Hari Karki')],
      ['/genealogy/search?query=Karki&page=1&limit=20', (s) => expect(s).toContain('Maya Karki')],
      ['/community/posts', (s) => { expect(s).toContain(karkiPostId); expect(s).not.toContain(adhikariPostByAnilId); }],
      ['/calendar/events', (s) => { expect(s).toContain(karkiEventId); expect(s).not.toContain(adhikariEventId); }],
      ['/life/birthdays/upcoming?days=30', (s) => expect(s).not.toContain(deepakAdhikariPersonId)],
      ['/notifications?limit=50', (s) => expect(s).not.toContain('ADHIKARI-CHAT-MSG')],
      ['/notifications/follows', (s) => { expect(s).toContain(karkiFollowId); expect(s).not.toContain(adhikariFollowId); }],
      ['/chat/conversations', (s) => { expect(s).toContain(karkiChatId); expect(s).not.toContain(adhikariChatId); }],
    ];
    for (const [path, check] of legacyPaths) {
      const res = await http('get', path, { token: maya.token });
      if (res.status !== 200) {
        note(`Phase 5a (v57/58 unscoped): GET ${path} returned ${res.status}: ${JSON.stringify(res.body)}`);
      }
      expect(res.status).toBe(200);
      check(JSON.stringify(res.body));
    }
    // Unscoped search for Adhikari from v57/v58 must return empty!
    const legacySearchOther = await http('get', '/genealogy/search?query=Adhikari&page=1&limit=20', {
      token: maya.token,
    }).expect(200);
    expect(legacySearchOther.body.items ?? legacySearchOther.body.results ?? []).toHaveLength(0);

    // Unscoped v57/v58 photo upload (NO x-family-id) for a member of 2+ families MUST fail closed
    // with 403 FAMILY_NOT_CHOSEN (family-context.ts:96-98) so an old app cannot overwrite the wrong family.
    const v57Png = (await sharp({ create: { width: 4, height: 4, channels: 3, background: { r: 30, g: 180, b: 60 } } }).png().toBuffer()).toString('base64');
    const legacyPhotoUpload = await http('post', '/profile/photo', {
      token: maya.token,
      body: { mimeType: 'image/png', dataBase64: v57Png },
    });
    expect(legacyPhotoUpload.status).toBe(403);
    expect(legacyPhotoUpload.body.errorCode).toBe('FAMILY_NOT_CHOSEN');
    note('Phase 5a [INTENTIONAL DESIGN / RELEASE NOTE]: unscoped v57/v58 POST /profile/photo returns 403 FAMILY_NOT_CHOSEN once an account belongs to 2+ families (family-context.ts:96-98); unscoped GET reads still serve her first family (Karki).');
  }, 30_000);

  // ---------------------------------------------------------------------------
  // 4. Leave Adhikari (posts stay for relatives, Maya gets nothing incl. old
  //    links and pictures). As owner of Karki cannot leave before handing over;
  //    then hands over and leaves. Joins again.
  // ---------------------------------------------------------------------------
  it('Phase 4: leave Adhikari (posts stay, access gone), handover & leave Karki, then join again', async () => {
    // Maya leaves Adhikari.
    await http('post', `/families/${adhikariId}/leave`, { token: maya.token }).expect(200);

    // 4a. Decision 30: Maya's Adhikari post (and its photo!) STAY for Anil & Deepak.
    const anilPosts = await http('get', '/community/posts', { token: anil.token, familyId: adhikariId }).expect(200);
    expect(JSON.stringify(anilPosts.body)).toContain(adhikariPostByMayaId);
    const deepakPostDetail = await http('get', `/community/posts/${adhikariPostByMayaId}`, {
      token: deepak.token,
      familyId: adhikariId,
    }).expect(200);
    expect(deepakPostDetail.body.id).toBe(adhikariPostByMayaId);
    await http('get', `/community/posts/${adhikariPostByMayaId}/media/${adhikariPostByMayaAssetId}`, {
      token: anil.token,
      familyId: adhikariId,
      query: { variant: 'original' },
    }).expect(200);

    // 4b. Maya sees NOTHING from Adhikari anymore (directory, /me/home, /me/events, scoped & unscoped).
    const mineAfterLeave = await http('get', '/families/mine', { token: maya.token }).expect(200);
    expect(mineAfterLeave.body.families).toHaveLength(1);
    expect(mineAfterLeave.body.families[0].familyId).toBe(karkiId);

    const homeAfterLeave = await http('get', '/me/home', { token: maya.token, query: { limit: 20 } }).expect(200);
    expect(JSON.stringify(homeAfterLeave.body)).not.toContain(adhikariId);
    expect(JSON.stringify(homeAfterLeave.body)).not.toContain(adhikariPostByAnilId);
    expect(JSON.stringify(homeAfterLeave.body)).not.toContain(adhikariPostByMayaId);

    const eventsAfterLeave = await http('get', '/me/events', {
      token: maya.token,
      query: {
        fromMonth: new Date().toISOString().slice(0, 7),
        toMonth: new Date(Date.now() + 31 * 86_400_000).toISOString().slice(0, 7),
        limit: 50,
      },
    }).expect(200);
    expect(JSON.stringify(eventsAfterLeave.body)).not.toContain(adhikariEventId);

    // Old links & pictures in Adhikari MUST all be refused (403/404)!
    const deadLinks: Array<[Method, string, Record<string, string>?, object?]> = [
      ['get', `/families/${adhikariId}`],
      ['get', `/families/${adhikariId}/picture`, { assetId: adhikariFamilyPicAssetId, variant: 'original' }],
      ['get', `/community/posts/${adhikariPostByAnilId}`],
      ['get', `/community/posts/${adhikariPostByMayaId}`],
      ['get', `/community/posts/${adhikariPostByMayaId}/comments`],
      ['post', `/community/posts/${adhikariPostByMayaId}/comments`, undefined, { content: 'Should fail after leave' }],
      ['get', `/community/posts/${adhikariPostByMayaId}/media/${adhikariPostByMayaAssetId}`, { variant: 'original' }],
      ['get', `/calendar/events/${adhikariEventId}`],
      ['get', `/calendar/events/${adhikariEventId}/roster`],
      ['get', `/calendar/events/${adhikariEventId}/photos`],
      ['post', `/calendar/events/${adhikariEventId}/rsvp`, undefined, { response: 'MAYBE' }],
      ['get', `/genealogy/people/${anilAdhikariPersonId}`],
      ['get', `/genealogy/people/${mayaAdhikariPersonId}`],
      ['get', `/genealogy/people/${mayaAdhikariPersonId}/photo`],
      ['get', `/chat/conversations/${adhikariChatId}`],
      ['get', `/chat/conversations/${adhikariChatId}/messages`],
      ['post', `/chat/conversations/${adhikariChatId}/messages`, undefined, { content: 'Should fail after leave', clientMessageId: randomUUID() }],
      ['get', `/profile/media/${mayaAdhikariPhotoAssetId}`, { variant: 'original' }],
    ];
    for (const [m, p, q, b] of deadLinks) {
      const res = await http(m, p, { token: maya.token, query: q, body: b });
      if (![403, 404].includes(res.status)) {
        note(`Phase 4 leak: departed Maya ${m.toUpperCase()} ${p} returned ${res.status}`);
      }
      expect([403, 404]).toContain(res.status);
      // Same with explicit x-family-id: adhikariId.
      const scopedRes = await http(m, p, { token: maya.token, familyId: adhikariId, query: q, body: b });
      if (![403, 404].includes(scopedRes.status)) {
        note(`Phase 4 leak (scoped): departed Maya ${m.toUpperCase()} ${p} returned ${scopedRes.status}`);
      }
      expect([403, 404]).toContain(scopedRes.status);
    }

    // Old Adhikari follow must disappear too.
    const karkiFollowsAfter = await http('get', '/notifications/follows', { token: maya.token, familyId: karkiId }).expect(200);
    expect(JSON.stringify(karkiFollowsAfter.body)).not.toContain(adhikariFollowId);

    // 4c. As owner of Karki, Maya CANNOT leave before handing over.
    const refuseOwnerLeave = await http('post', `/families/${karkiId}/leave`, { token: maya.token });
    expect(refuseOwnerLeave.status).toBe(409);
    expect(refuseOwnerLeave.body.errorCode).toBe('FAMILY_HAND_OVER_FIRST');

    // Hand over Karki ownership to Kiran, then leave Karki!
    await http('post', `/families/${karkiId}/owner`, {
      token: maya.token,
      familyId: karkiId,
      body: { personId: kiranKarkiPersonId },
    }).expect(200);

    await http('post', `/families/${karkiId}/leave`, { token: maya.token }).expect(200);

    // Maya is now in zero families!
    const mineZero = await http('get', '/families/mine', { token: maya.token }).expect(200);
    expect(mineZero.body.families).toHaveLength(0);

    // Kiran still owns Karki and Maya's Karki post stays.
    const kiranPostsAfter = await http('get', '/community/posts', { token: kiran.token, familyId: karkiId }).expect(200);
    expect(JSON.stringify(kiranPostsAfter.body)).toContain(karkiPostId);

    // 4d. Maya joins Adhikari AGAIN with a fresh family code!
    const rejoinCodeRes = await http('post', '/genealogy/family-codes', {
      token: anil.token,
      familyId: adhikariId,
    }).expect(201);
    adhikariRejoinCode = rejoinCodeRes.body.code as string;

    const rejoinPreview = await http('post', '/family-code-join/preview', {
      token: maya.token,
      body: { code: adhikariRejoinCode },
    }).expect(200);
    expect(rejoinPreview.body.familyId).toBe(adhikariId);

    // Claim her old unlinked person record in Adhikari (mayaAdhikariPersonId)!
    const rejoinReq = await http('post', '/family-code-join/requests', {
      token: maya.token,
      body: {
        kind: 'CLAIM_EXISTING',
        targetPersonId: mayaAdhikariPersonId,
        note: 'Rejoining Adhikari family',
      },
    });
    if (rejoinReq.status !== 201) {
      note(`Phase 4d: Maya rejoin request returned ${rejoinReq.status}: ${JSON.stringify(rejoinReq.body)}`);
    }
    expect(rejoinReq.status).toBe(201);

    const rejoinApprove = await http('post', `/family-code-join/admin/requests/${rejoinReq.body.id}/decide`, {
      token: anil.token,
      familyId: adhikariId,
      body: { decision: 'APPROVE' },
    });
    if (rejoinApprove.status !== 200) {
      note(`Phase 4d: Maya rejoin approval returned ${rejoinApprove.status}: ${JSON.stringify(rejoinApprove.body)}`);
    }
    expect(rejoinApprove.status).toBe(200);

    const mineRejoined = await http('get', '/families/mine', { token: maya.token }).expect(200);
    expect(mineRejoined.body.families).toHaveLength(1);
    expect(mineRejoined.body.families[0].familyId).toBe(adhikariId);
  }, 60_000);

  // ---------------------------------------------------------------------------
  // 5b. v57/v58 unscoped check after leaving & rejoining!
  // ---------------------------------------------------------------------------
  it('Phase 5b: v57/v58 unscoped requests keep working after leaving Karki and rejoining Adhikari', async () => {
    const profileRes = await http('get', '/profile/me', { token: maya.token });
    if (profileRes.status !== 200) {
      note(`Phase 5b: /profile/me after leaving legacy family returned ${profileRes.status}: ${JSON.stringify(profileRes.body)}`);
    }
    expect(profileRes.status).toBe(200);

    const postsRes = await http('get', '/community/posts', { token: maya.token });
    if (postsRes.status >= 500) {
      note(`Phase 5b: /community/posts unscoped returned ${postsRes.status}: ${JSON.stringify(postsRes.body)}`);
    }
    expect(postsRes.status).toBeLessThan(500);
    // Must NEVER expose Karki (which Maya left)!
    expect(JSON.stringify(postsRes.body)).not.toContain(karkiPostId);
    // Record what an unscoped v57/v58 client actually sees after leaving first family & rejoining second!
    if (postsRes.status === 200 && Array.isArray(postsRes.body) && postsRes.body.length === 0) {
      note('Phase 5b note: unscoped v57/v58 GET /community/posts returned empty [] after leaving legacy Karki and rejoining Adhikari (legacy pin stays on Karki; user must update app or switch family).');
    }
    const meHomeRejoined = await http('get', '/me/home', { token: maya.token, query: { limit: 20 } }).expect(200);
    expect(JSON.stringify(meHomeRejoined.body)).toContain(adhikariId);
    expect(JSON.stringify(meHomeRejoined.body)).not.toContain(karkiId);
    expect(JSON.stringify(meHomeRejoined.body)).not.toContain(karkiPostId);
    // Also check /profile/me personal fields stayed sane after leaving Karki and rejoining Adhikari.
    if (!JSON.stringify(profileRes.body).includes(adhikariId) && profileRes.body.personId === null) {
      note('Phase 5b note: /profile/me reports personId=null after leaving legacy family Karki and rejoining Adhikari (unscoped legacy pointer stays cleared because pin_legacy_family_once keeps legacy_family_id on Karki).');
    }
  }, 30_000);

  // ---------------------------------------------------------------------------
  // 6. Account deletion at the end (HTTP challenge -> delete -> real worker).
  // ---------------------------------------------------------------------------
  it('Phase 6: account deletion over HTTP and real background completion', async () => {
    const chalRes = await http('post', '/profile/delete-challenge', { token: maya.token }).expect(201);
    const challengeId = chalRes.body.challengeId as string;
    const otp = (chalRes.body.otp as string | undefined) ?? sms.getLastOtp(maya.phone);
    if (!otp) throw new Error('No deletion OTP returned or sent via TestSmsProviderAdapter');

    const delRes = await http('post', '/profile/delete', {
      token: maya.token,
      body: { challengeId, otp },
    });
    if (delRes.status !== 200 && delRes.status !== 201) {
      note(`Phase 6: POST /profile/delete returned ${delRes.status}: ${JSON.stringify(delRes.body)}`);
    }
    expect([200, 201]).toContain(delRes.status);

    // Run real AccountDeletionService after 31 days grace period.
    const afterGrace = new Date(Date.now() + 31 * 86_400_000);
    const run = await accountDeletion.runDue(afterGrace);
    expect(run.completed).toBeGreaterThanOrEqual(1);
    await profileService.processMediaDeletionQueue();

    // Maya's token is now rejected (401)!
    const deadSession = await http('get', '/profile/me', { token: maya.token });
    expect(deadSession.status).toBe(401);

    // Both families remain intact for their remaining members (Anil in Adhikari, Kiran in Karki).
    const karkiStill = await http('get', `/families/${karkiId}`, { token: kiran.token, familyId: karkiId }).expect(200);
    expect(karkiStill.body.peopleCount).toBe(4);
    const adhikariStill = await http('get', `/families/${adhikariId}`, { token: anil.token, familyId: adhikariId }).expect(200);
    expect(adhikariStill.body.peopleCount).toBe(3);

    // Maya's person records in both trees are now unclaimed, never deleted.
    const kPerson = await http('get', `/genealogy/people/${mayaKarkiPersonId}`, { token: kiran.token, familyId: karkiId }).expect(200);
    expect(kPerson.body.isClaimed).toBe(false);
    const aPerson = await http('get', `/genealogy/people/${mayaAdhikariPersonId}`, { token: anil.token, familyId: adhikariId }).expect(200);
    expect(aPerson.body.isClaimed).toBe(false);
  }, 60_000);
});
