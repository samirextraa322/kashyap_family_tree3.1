import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import * as request from 'supertest';
import { BS_CALENDAR_DATASET_VERSION } from '@kashyap/localization';
import { APP_CONFIG } from '../src/platform/config/app-config';
import { CapabilitiesController } from '../src/modules/capabilities/capabilities.controller';
import {
  capabilities,
  capabilitiesEtag,
  ifNoneMatchSatisfied,
} from '../src/modules/capabilities/capabilities';
import { JwtAuthGuard } from '../src/modules/auth/guards/jwt-auth.guard';

describe('Server-driven capabilities (ADR-0010, E1-4)', () => {
  const env = process.env;
  afterEach(() => { process.env = env; });

  it('reports features off unless the server flag is exactly "true", with version metadata', () => {
    expect(capabilities({}, '1.2.3')).toEqual({
      communityReels: false,
      chatCalls: false,
      chatAttachmentUploads: true,
      chatVoiceMessages: true,
      familyCodes: false,
      familyCodeJoin: false,
      eventDays: false,
      relativeInvites: false,
      qrJoin: false,
      familiesStart: false,
      familiesConnect: false,
      familyBranches: false,
      familyDistantJoin: false,
      accessInvitesEnforced: false,
      shraddhaReminders: false,
      chatInlineAttachments: true,
      bsConversionApproved: false,
      communityReactionType: 'like',
      communityReactionCountsPublic: false,
      minAppVersion: '1.2.3',
      calendarDatasetVersion: BS_CALENDAR_DATASET_VERSION,
      publicHelpEmail: null,
    });
    expect(capabilities({ COMMUNITY_REELS_ENABLED: 'TRUE', CHAT_CALLS_ENABLED: '1' }))
      .toMatchObject({ communityReels: false, chatCalls: false, bsConversionApproved: false });
    expect(capabilities({ COMMUNITY_REELS_ENABLED: 'true', CHAT_CALLS_ENABLED: 'true' }, '1.2.3', true))
      .toMatchObject({ communityReels: true, chatCalls: true, bsConversionApproved: true, publicHelpEmail: null });
    expect(capabilities({ PUBLIC_HELP_EMAIL: 'help@example.test' }, '1.2.3').publicHelpEmail).toBe('help@example.test');
    expect(capabilities({ PUBLIC_HELP_EMAIL: 'bad' }, '1.2.3').publicHelpEmail).toBeNull();
  });

  it('builds a stable strong ETag and matches If-None-Match variants', () => {
    const payload = capabilities({}, '1.2.3');
    const etag = capabilitiesEtag(payload);
    expect(etag).toMatch(/^"[a-f0-9]{64}"$/);
    expect(capabilitiesEtag({ ...payload })).toBe(etag);
    expect(ifNoneMatchSatisfied(etag, etag)).toBe(true);
    expect(ifNoneMatchSatisfied(`W/${etag}`, etag)).toBe(true);
    expect(ifNoneMatchSatisfied('*', etag)).toBe(true);
    expect(ifNoneMatchSatisfied(`"other", ${etag}`, etag)).toBe(true);
    expect(ifNoneMatchSatisfied('"other"', etag)).toBe(false);
    expect(ifNoneMatchSatisfied(undefined, etag)).toBe(false);
  });

  it('serves metadata to signed-in members and answers a matching If-None-Match with 304', async () => {
    process.env = { ...env, COMMUNITY_REELS_ENABLED: 'true', CHAT_CALLS_ENABLED: 'false' };
    const moduleRef = await Test.createTestingModule({
      controllers: [CapabilitiesController],
      providers: [{ provide: APP_CONFIG, useValue: { minAppVersion: '2.0.0' } }],
    })
      .overrideGuard(JwtAuthGuard)
      .useValue({ canActivate: () => true })
      .compile();
    const app: INestApplication = moduleRef.createNestApplication();
    await app.init();
    const server = app.getHttpServer();

    const first = await request(server).get('/capabilities').expect(200);
    expect(first.body).toEqual({
      communityReels: true,
      chatCalls: false,
      chatAttachmentUploads: true,
      chatVoiceMessages: true,
      familyCodes: false,
      familyCodeJoin: false,
      eventDays: false,
      relativeInvites: false,
      qrJoin: false,
      familiesStart: false,
      familiesConnect: false,
      familyBranches: false,
      familyDistantJoin: false,
      accessInvitesEnforced: false,
      shraddhaReminders: false,
      chatInlineAttachments: true,
      bsConversionApproved: false,
      communityReactionType: 'like',
      communityReactionCountsPublic: false,
      minAppVersion: '2.0.0',
      calendarDatasetVersion: BS_CALENDAR_DATASET_VERSION,
      publicHelpEmail: null,
    });
    expect(first.headers['cache-control']).toBe('private, no-cache');
    const etag = first.headers.etag;
    expect(etag).toMatch(/^"[a-f0-9]{64}"$/);

    const second = await request(server).get('/capabilities').set('If-None-Match', etag).expect(304);
    expect(second.text).toBe('');

    await app.close();
  });
});

describe('family codes capability', () => {
  it('is on only when the invite hash key that protects the codes is configured', () => {
    expect(capabilities({}).familyCodes).toBe(false);
    expect(capabilities({ ACCESS_INVITE_HASH_KEY: 'short' }).familyCodes).toBe(false);
    expect(capabilities({ ACCESS_INVITE_HASH_KEY: 'x'.repeat(32) }).familyCodes).toBe(true);
  });
});
