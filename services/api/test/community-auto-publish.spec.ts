import { Role } from '@kashyap/contracts';
import { CommunityService } from '../src/modules/community/community.service';
import { loadAppConfig, AppConfig } from '../src/platform/config/app-config';
import { AuthenticatedUser } from '../src/modules/auth/decorators/current-user.decorator';

const member: AuthenticatedUser = { id: 'member', personId: undefined, phoneNumber: '', sessionId: 'session', roles: [Role.VERIFIED_MEMBER], branchIds: [], roleAssignments: [] };
const on = { communityPosts: { autoPublish: true } } as AppConfig;
const off = { communityPosts: { autoPublish: false } } as AppConfig;

function harness(config: AppConfig) {
  const row = { id: 'post', status: 'PENDING', version: 1, author_user_id: 'member', category: 'DISCUSSION' };
  const audit = { recordAuditIntent: jest.fn() };
  const client = { query: jest.fn(async (sql: string, params: unknown[]) => {
    if (sql.includes('of_branch')) return { rows: [{ families: ['00000000-0000-4000-8000-000000000001'], own: null, of_branch: null }] };
    if (sql.startsWith('INSERT INTO community_posts')) return { rows: [{ ...row, category: params[4] }] };
    if (sql.startsWith('UPDATE community_posts')) return { rows: [{ ...row, status: params[1], version: 2 }] };
    return { rows: [] };
  }) };
  const db = { query: jest.fn().mockResolvedValue({ rows: [] }), transaction: <T>(fn: (c: typeof client) => Promise<T>) => fn(client) };
  const service = new CommunityService(db as never, audit as never, undefined, config);
  return { service, audit, client };
}
const create = (service: CommunityService, category: string) => service.createPost(member, { title: 'Title', content: 'Content', category });

describe('COM-04 community auto-publish', () => {
  it('flag is off by default, accepts only true/false, and is typed', () => {
    expect(loadAppConfig({}).communityPosts.autoPublish).toBe(false);
    expect(loadAppConfig({ COMMUNITY_POSTS_AUTO_PUBLISH: 'true' }).communityPosts.autoPublish).toBe(true);
    expect(() => loadAppConfig({ COMMUNITY_POSTS_AUTO_PUBLISH: 'yes' })).toThrow('COMMUNITY_POSTS_AUTO_PUBLISH must be true or false');
  });

  it('flag off: a new post waits for review and only the submission is audited', async () => {
    const h = harness(off);
    expect((await create(h.service, 'DISCUSSION')).moderationStatus).toBe('PENDING');
    expect(h.audit.recordAuditIntent.mock.calls.map(c => c[0].action)).toEqual(['COMMUNITY_POST_SUBMITTED']);
  });

  it.each(['DISCUSSION', 'RITUAL', 'ACHIEVEMENT', 'COMMUNITY_PROGRAM'])('flag on: %s publishes with an automatic audit and no actor', async category => {
    const h = harness(on);
    expect((await create(h.service, category)).moderationStatus).toBe('PUBLISHED');
    expect(h.audit.recordAuditIntent.mock.calls[1][0]).toMatchObject({ action: 'COMMUNITY_POST_MODERATED', actorId: null, actorRole: 'SYSTEM', newValue: { status: 'PUBLISHED', automatic: true, version: 2 } });
    expect(h.client.query.mock.calls.some(c => String(c[0]).includes('community_moderation_decisions'))).toBe(false);
  });

  it.each(['MISSING_PERSON', 'PROPERTY_ROOM', 'ASSISTANCE'])('flag on: %s still waits for review', async category => {
    const h = harness(on);
    expect((await create(h.service, category)).moderationStatus).toBe('PENDING');
    expect(h.audit.recordAuditIntent).toHaveBeenCalledTimes(1);
  });

  it('flag on: announcements still need moderator authority', async () => {
    await expect(create(harness(on).service, 'ANNOUNCEMENT')).rejects.toThrow('moderator authority');
  });

  it('an author change keeps only a clean, currently published post visible', async () => {
    const h = harness(on);
    const status = (s: string, category = 'DISCUSSION') => h.service.statusAfterAuthorChange({ id: 'post', status: s }, category, h.client as never);
    await expect(status('PUBLISHED')).resolves.toBe('PUBLISHED');
    for (const hidden of ['PENDING', 'REJECTED', 'DELETED']) await expect(status(hidden)).resolves.toBe('PENDING');
    await expect(status('PUBLISHED', 'ASSISTANCE')).resolves.toBe('PENDING');
    h.client.query.mockResolvedValueOnce({ rows: [{}] } as never);
    await expect(status('PUBLISHED')).resolves.toBe('PENDING');
    await expect(harness(off).service.statusAfterAuthorChange({ id: 'post', status: 'PUBLISHED' }, 'DISCUSSION', h.client as never)).resolves.toBe('PENDING');
  });
});
