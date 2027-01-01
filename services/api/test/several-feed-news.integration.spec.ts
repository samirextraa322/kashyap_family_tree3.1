import { SeveralBackfillService } from '../src/database/several-backfill.service';
import { completeSeveralBackfills } from './helpers/family-fixture';
import * as request from 'supertest';
import { createHash, randomUUID } from 'crypto';
import { privacyApp } from './support/privacy-app';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { photoVersionOf } from '../src/modules/genealogy';

const sha = (label: string) => createHash('sha256').update(label).digest('hex');

async function insertPerson(
  db: Awaited<ReturnType<typeof privacyApp>>['db'],
  familyId: string,
  opts: {
    name: string;
    accountId?: string;
    livingStatus?: 'LIVING' | 'DECEASED';
    birthYearBs?: number | null;
    birthDateAd?: string | null;
    isMinor?: boolean;
    profileVisibility?: string;
    avatarAssetId?: string | null;
    membershipStatus?: 'ACTIVE' | 'ENDED';
    role?: 'OWNER' | 'ADMIN' | 'MEMBER';
  },
): Promise<string> {
  const personId = randomUUID();
  await db.transaction(async tx => {
    await tx.query("SET LOCAL kft.several_family_fixture='on'");
    await tx.query(
      `INSERT INTO persons(id, family_id, gender, living_status, birth_year_bs, birth_date_ad, is_minor_protected,
         profile_visibility, is_claimed, claimed_user_id, avatar_asset_id)
       VALUES($1, $2, 'UNKNOWN', $3, $4, $5, $6, $7, $8, $9, $10)`,
      [
        personId,
        familyId,
        opts.livingStatus ?? 'LIVING',
        opts.birthYearBs ?? 2040,
        opts.birthDateAd ?? '1984-01-01',
        opts.isMinor ?? false,
        opts.profileVisibility ?? 'PUBLIC',
        Boolean(opts.accountId),
        opts.accountId ?? null,
        opts.avatarAssetId ?? null,
      ],
    );
    await tx.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES($1, 'en', $2, 'Fictional', $3, true)`,
      [personId, opts.name, `${opts.name} Fictional`],
    );
    if (opts.accountId) {
      await tx.query('UPDATE user_accounts SET person_id = COALESCE(person_id, $2) WHERE id = $1', [opts.accountId, personId]);
      if (opts.membershipStatus === 'ENDED') {
        await tx.query(
          "INSERT INTO family_memberships(account_id, family_id, person_id, status, role, ended_at) VALUES($1, $2, NULL, 'ENDED', 'MEMBER', NOW())",
          [opts.accountId, familyId],
        );
      } else {
        await tx.query(
          'INSERT INTO family_memberships(account_id, family_id, person_id, status, role) VALUES($1, $2, $3, $4, $5)',
          [opts.accountId, familyId, personId, opts.membershipStatus ?? 'ACTIVE', opts.role ?? 'MEMBER'],
        );
      }
    }
  });
  return personId;
}

async function insertReadyAvatar(
  db: Awaited<ReturnType<typeof privacyApp>>['db'],
  ownerAccountId: string,
  label: string,
): Promise<{ assetId: string; thumbnailId: string; checksum: string; version: string }> {
  const assetId = randomUUID();
  const thumbnailId = randomUUID();
  const checksum = sha(`src:${label}`);
  const thumbChecksum = sha(`thumb:${label}`);
  await db.query(
    `INSERT INTO media_assets(id, uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size,
       sha256_checksum, is_private, quarantine_status, retention_status)
     VALUES($1, $2, $3, 'private-profiles', $4, 'image/png', 100, $5, true, 'CLEAN', 'ACTIVE')`,
    [assetId, ownerAccountId, `key_${assetId}`, `avatar_${assetId}.png`, checksum],
  );
  await db.query(
    `INSERT INTO media_assets(id, uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size,
       sha256_checksum, is_private, quarantine_status, retention_status)
     VALUES($1, $2, $3, 'private-derivatives', $4, 'image/webp', 50, $5, true, 'CLEAN', 'ACTIVE')`,
    [thumbnailId, ownerAccountId, `key_${thumbnailId}`, `thumb_${thumbnailId}.webp`, thumbChecksum],
  );
  await db.query(
    `INSERT INTO media_image_jobs(source_asset_id, status) VALUES($1, 'READY')`,
    [assetId],
  );
  await db.query(
    `INSERT INTO media_derivatives(source_asset_id, kind, asset_id, width, height, source_checksum, transform)
     VALUES($1, 'thumbnail', $2, 128, 128, $3, '{}'::jsonb)`,
    [assetId, thumbnailId, checksum],
  );
  return {
    assetId,
    thumbnailId,
    checksum: thumbChecksum,
    version: photoVersionOf({ asset_id: assetId, thumbnail_checksum: thumbChecksum }),
  };
}

async function insertPostMedia(
  db: Awaited<ReturnType<typeof privacyApp>>['db'],
  postId: string,
  ownerAccountId: string,
  opts: { fileName?: string; bucket?: string; quarantine?: string; retention?: string; removed?: boolean } = {},
): Promise<string> {
  const assetId = randomUUID();
  const fileName = opts.fileName ?? `community_${assetId}.png`;
  await db.query(
    `INSERT INTO media_assets(id, uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size,
       sha256_checksum, is_private, quarantine_status, retention_status)
     VALUES($1, $2, $3, $4, $5, 'image/png', 100, $6, true, $7, $8)`,
    [
      assetId,
      ownerAccountId,
      fileName,
      opts.bucket ?? 'private-community',
      fileName,
      sha(`post:${assetId}`),
      opts.quarantine ?? 'CLEAN',
      opts.retention ?? 'ACTIVE',
    ],
  );
  await db.query(
    `INSERT INTO community_post_media(asset_id, post_id, client_upload_id, submitted_version, change_reason, removed_at)
     VALUES($1, $2, $3, 1, 'Fictional upload reason', $4)`,
    [assetId, postId, randomUUID(), opts.removed ? new Date() : null],
  );
  return assetId;
}

describe('Several-family /me/home news parity and privacy', () => {
  let f: Awaited<ReturnType<typeof privacyApp>>;
  let famA: string, famB: string;
  let viewer: string, viewerToken: string;
  let authorBoth: string, authorAId: string, authorBId: string, avatarB: Awaited<ReturnType<typeof insertReadyAvatar>>;
  let authorPublicA: string, authorPublicAPerson: string, avatarPublicA: Awaited<ReturnType<typeof insertReadyAvatar>>;
  let authorLeftA: string, authorLeftAPerson: string;
  let authorMinorA: string;
  let authorPrivateA: string;
  let blockedCommenter: string;
  let hiddenAuthorB: string, hiddenPersonB: string;
  let postAId: string, postAMediaId: string;
  let postBId: string, postBMediaId: string;
  let postBothInAId: string;
  let postLeftInAId: string;
  let postMinorInAId: string;
  let postPrivateInAId: string;
  let postQuarantinedInAId: string;
  let pureHalfApprovedToken: string;
  let partialHalfApproved: string, partialHalfApprovedToken: string;

  beforeAll(async () => {
    f = await privacyApp('several_feed_news');
    await completeSeveralBackfills(f.db, f.app.get<AppConfig>(APP_CONFIG), f.app.get(SeveralBackfillService));
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = true;
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady = true;

    famA = (await f.db.query<{ id: string }>("INSERT INTO families(name_english) VALUES('Fictional Alpha') RETURNING id")).rows[0].id;
    famB = (await f.db.query<{ id: string }>("INSERT INTO families(name_english) VALUES('Fictional Beta') RETURNING id")).rows[0].id;

    viewer = await f.account();
    viewerToken = await f.token(viewer);
    await insertPerson(f.db, famA, { name: 'ViewerA', accountId: viewer });
    await insertPerson(f.db, famB, { name: 'ViewerB', accountId: viewer });

    // Author present in BOTH families, with avatar ONLY in family B.
    authorBoth = await f.account();
    avatarB = await insertReadyAvatar(f.db, authorBoth, 'both-beta-only');
    authorAId = await insertPerson(f.db, famA, { name: 'BothAlpha', accountId: authorBoth, avatarAssetId: null });
    authorBId = await insertPerson(f.db, famB, { name: 'BothBeta', accountId: authorBoth, avatarAssetId: avatarB.assetId });

    // Public adult author with ready avatar in family A.
    authorPublicA = await f.account();
    avatarPublicA = await insertReadyAvatar(f.db, authorPublicA, 'public-alpha');
    authorPublicAPerson = await insertPerson(f.db, famA, { name: 'PublicAlpha', accountId: authorPublicA, avatarAssetId: avatarPublicA.assetId });

    // Author who LEFT family A (active photo row still exists on person, membership is ENDED).
    authorLeftA = await f.account();
    const avatarLeft = await insertReadyAvatar(f.db, authorLeftA, 'left-alpha');
    authorLeftAPerson = await insertPerson(f.db, famA, {
      name: 'LeftAlpha',
      accountId: authorLeftA,
      avatarAssetId: avatarLeft.assetId,
      membershipStatus: 'ENDED',
    });

    // Minor author in family A (avatar must be hidden).
    authorMinorA = await f.account();
    const avatarMinor = await insertReadyAvatar(f.db, authorMinorA, 'minor-alpha');
    await insertPerson(f.db, famA, {
      name: 'MinorAlpha',
      accountId: authorMinorA,
      avatarAssetId: avatarMinor.assetId,
      isMinor: true,
      birthYearBs: 2075,
      birthDateAd: '2018-01-01',
    });

    // Author with RELATIVES-only profile in family A (viewer is not linked as a relative).
    authorPrivateA = await f.account();
    const avatarPrivate = await insertReadyAvatar(f.db, authorPrivateA, 'relatives-alpha');
    await insertPerson(f.db, famA, {
      name: 'RelativesAlpha',
      accountId: authorPrivateA,
      avatarAssetId: avatarPrivate.assetId,
      profileVisibility: 'RELATIVES',
    });

    // Blocked commenter in family A.
    blockedCommenter = await f.account();
    await insertPerson(f.db, famA, { name: 'BlockedAlpha', accountId: blockedCommenter });
    await f.db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1, $2)', [viewer, blockedCommenter]);

    // Hidden private-branch member in family B (not in family A!).
    hiddenAuthorB = await f.account();
    hiddenPersonB = await insertPerson(f.db, famB, { name: 'HiddenBeta', accountId: hiddenAuthorB });
    await insertPerson(f.db, famA, { name: 'OpenInAlpha', accountId: hiddenAuthorB });
    const privateBranchB = (await f.db.query<{ id: string }>(
      "INSERT INTO family_branches(family_id, name_english, is_private) VALUES($1, 'Private Beta', true) RETURNING id",
      [famB],
    )).rows[0].id;
    const rootB = await insertPerson(f.db, famB, { name: 'RootBeta' });
    await f.db.query(
      'INSERT INTO family_branch_roots(person_id, branch_id, family_id, is_first) VALUES($1, $2, $3, true)',
      [rootB, privateBranchB, famB],
    );
    await f.db.query(
      "INSERT INTO parent_links(family_id, parent_id, child_id, parent_type, confidence) VALUES($1, $2, $3, 'BIOLOGICAL', 'VERIFIED')",
      [famB, rootB, hiddenPersonB],
    );

    // Posts
    postAId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience, comments_enabled, full_members_only)
       VALUES($1, $2, 'Alpha post', 'Alpha body', 'DISCUSSION', 'PUBLISHED', 'EVERYONE', true, true) RETURNING id`,
      [authorPublicA, famA],
    )).rows[0].id;
    postAMediaId = await insertPostMedia(f.db, postAId, authorPublicA);
    // Reactions on post A: viewer (1), public author (1), blocked commenter (1, still counted for reactions),
    // and hiddenAuthorB (1, who is hidden ONLY in family B — NOT hidden in family A!).
    await f.db.query(
      'INSERT INTO community_reactions(post_id, user_id) VALUES($1, $2), ($1, $3), ($1, $4), ($1, $5)',
      [postAId, viewer, authorPublicA, blockedCommenter, hiddenAuthorB],
    );
    // Comments on post A: public author (1, counted), blocked commenter (1, excluded), hiddenAuthorB (1, NOT hidden in A -> counted!).
    await f.db.query(
      `INSERT INTO community_comments(post_id, author_user_id, content)
       VALUES($1, $2, 'Visible comment'), ($1, $3, 'Blocked comment'), ($1, $4, 'Alpha open comment')`,
      [postAId, authorPublicA, blockedCommenter, hiddenAuthorB],
    );

    // Post in family B by authorBoth (who HAS avatar in B).
    postBId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience, comments_enabled)
       VALUES($1, $2, 'Beta post', 'Beta body', 'MEMORY', 'PUBLISHED', 'EVERYONE', false) RETURNING id`,
      [authorBoth, famB],
    )).rows[0].id;
    postBMediaId = await insertPostMedia(f.db, postBId, authorBoth);
    // Reactions on post B: authorBoth (1) + hiddenAuthorB (1, MUST be excluded because hidden in family B!).
    await f.db.query(
      'INSERT INTO community_reactions(post_id, user_id) VALUES($1, $2), ($1, $3)',
      [postBId, authorBoth, hiddenAuthorB],
    );
    // Comments on post B: authorBoth (1) + hiddenAuthorB (1, MUST be excluded in family B!).
    await f.db.query(
      `INSERT INTO community_comments(post_id, author_user_id, content)
       VALUES($1, $2, 'Beta visible'), ($1, $3, 'Beta hidden')`,
      [postBId, authorBoth, hiddenAuthorB],
    );

    // Post in family A by authorBoth (who has NO avatar in A, ONLY in B -> must NOT leak avatarB!).
    postBothInAId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience)
       VALUES($1, $2, 'Both in Alpha', 'Should not carry Beta avatar', 'DISCUSSION', 'PUBLISHED', 'EVERYONE') RETURNING id`,
      [authorBoth, famA],
    )).rows[0].id;

    postLeftInAId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience)
       VALUES($1, $2, 'Left in Alpha', 'Departed author photo hidden', 'DISCUSSION', 'PUBLISHED', 'EVERYONE') RETURNING id`,
      [authorLeftA, famA],
    )).rows[0].id;

    postMinorInAId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience)
       VALUES($1, $2, 'Minor in Alpha', 'Minor photo hidden', 'DISCUSSION', 'PUBLISHED', 'EVERYONE') RETURNING id`,
      [authorMinorA, famA],
    )).rows[0].id;

    postPrivateInAId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience)
       VALUES($1, $2, 'Relatives in Alpha', 'Outside circle photo hidden', 'DISCUSSION', 'PUBLISHED', 'EVERYONE') RETURNING id`,
      [authorPrivateA, famA],
    )).rows[0].id;

    postQuarantinedInAId = (await f.db.query<{ id: string }>(
      `INSERT INTO community_posts(author_user_id, family_id, title, content, category, status, audience)
       VALUES($1, $2, 'Quarantined media', 'Media must not leak', 'DISCUSSION', 'PUBLISHED', 'EVERYONE') RETURNING id`,
      [authorPublicA, famA],
    )).rows[0].id;
    await insertPostMedia(f.db, postQuarantinedInAId, authorPublicA, { quarantine: 'QUARANTINED' });

    // Pure half-approved account (no membership anywhere, WAITING request in family A).
    const codeA = (await f.db.query<{ id: string }>(
      `INSERT INTO family_codes(code_hash, issuer_account_id, issuer_person_id)
       VALUES($1, $2, $3) RETURNING id`,
      [sha('code-alpha'), authorPublicA, authorPublicAPerson],
    )).rows[0].id;
    const pureHalf = await f.account();
    pureHalfApprovedToken = await f.token(pureHalf);
    await f.db.query(
      `INSERT INTO family_code_join_requests(family_id, code_id, account_id, issuer_account_id, issuer_person_id, kind, status, relative_person_id, relation_to_relative, proposed_name, proposed_name_language)
       VALUES($1, $2, $3, $4, $5, 'ADD_SELF', 'WAITING', $5, 'CHILD', 'Fictional Waiting', 'en')`,
      [famA, codeA, pureHalf, authorPublicA, authorPublicAPerson],
    );

    // Account that is full member of A, and half-approved (WAITING) in B.
    const codeB = (await f.db.query<{ id: string }>(
      `INSERT INTO family_codes(code_hash, issuer_account_id, issuer_person_id)
       VALUES($1, $2, $3) RETURNING id`,
      [sha('code-beta'), authorBoth, authorBId],
    )).rows[0].id;
    partialHalfApproved = await f.account();
    partialHalfApprovedToken = await f.token(partialHalfApproved);
    await insertPerson(f.db, famA, { name: 'PartialMemberA', accountId: partialHalfApproved });
    await f.db.query(
      `INSERT INTO family_code_join_requests(family_id, code_id, account_id, issuer_account_id, issuer_person_id, kind, status, relative_person_id, relation_to_relative, proposed_name, proposed_name_language)
       VALUES($1, $2, $3, $4, $5, 'ADD_SELF', 'WAITING', $5, 'CHILD', 'Fictional Partial', 'en')`,
      [famB, codeB, partialHalfApproved, authorBoth, authorBId],
    );
  }, 120000);

  afterAll(async () => {
    await f?.close();
  });

  it('returns first picture, authorPhoto, counts, and mine with exact per-family access rules', async () => {
    const res = await request(f.app.getHttpServer())
      .get('/me/home?limit=20')
      .set('Authorization', `Bearer ${viewerToken}`)
      .expect(200);

    expect(res.body.unavailable).toEqual([]);
    const byId = new Map<string, Record<string, unknown>>(
      (res.body.news.items as Array<Record<string, unknown>>).map(item => [item.id as string, item]),
    );

    const a = byId.get(postAId)!;
    expect(a.familyId).toBe(famA);
    expect(a.media).toMatchObject({ assetId: postAMediaId, mimeType: 'image/png' });
    expect(a.authorPhoto).toEqual({ personId: authorPublicAPerson, version: avatarPublicA.version });
    expect(a.likesCount).toBe(4); // viewer + public + blocked + hiddenAuthorB (open in A)
    expect(a.isLiked).toBe(true);
    expect(a.commentsCount).toBe(2); // public + hiddenAuthorB (open in A); blocked commenter excluded
    expect(a.commentsEnabled).toBe(true);
    expect(a.category).toBe('DISCUSSION');
    expect(a.moderationStatus).toBe('PUBLISHED');
    expect(a.fullMembersOnly).toBe(true);

    const b = byId.get(postBId)!;
    expect(b.familyId).toBe(famB);
    expect(b.media).toMatchObject({ assetId: postBMediaId, mimeType: 'image/png' });
    expect(b.authorPhoto).toEqual({ personId: authorBId, version: avatarB.version });
    expect(b.likesCount).toBe(1); // hiddenAuthorB excluded in family B
    expect(b.isLiked).toBe(false);
    expect(b.commentsCount).toBe(1); // hiddenAuthorB excluded in family B
    expect(b.commentsEnabled).toBe(false);
    expect(b.category).toBe('MEMORY');
    expect(b.moderationStatus).toBe('PUBLISHED');

    // Never leak family B's author photo onto family A's post.
    const bothInA = byId.get(postBothInAId)!;
    expect(bothInA.familyId).toBe(famA);
    expect(bothInA.authorPhoto).toBeUndefined();
    expect(authorAId).not.toBe(authorBId);

    // Departed, minor, and outside-circle authors have no authorPhoto.
    expect(byId.get(postLeftInAId)!.authorPhoto).toBeUndefined();
    expect(authorLeftAPerson).toBeTruthy();
    expect(byId.get(postMinorInAId)!.authorPhoto).toBeUndefined();
    expect(byId.get(postPrivateInAId)!.authorPhoto).toBeUndefined();

    // Quarantined media is never exposed.
    expect(byId.get(postQuarantinedInAId)!.media ?? null).toBeNull();
  });

  it('refuses pure half-approved accounts and never leaks half-approved family B to a member of A', async () => {
    await request(f.app.getHttpServer())
      .get('/me/home?limit=20')
      .set('Authorization', `Bearer ${pureHalfApprovedToken}`)
      .expect(403);

    const res = await request(f.app.getHttpServer())
      .get('/me/home?limit=20')
      .set('Authorization', `Bearer ${partialHalfApprovedToken}`)
      .expect(200);

    expect(res.body.families.map((fam: { id: string }) => fam.id)).toEqual([famA]);
    const news = res.body.news.items as Array<{ id: string; familyId: string }>;
    expect(news.every(item => item.familyId === famA)).toBe(true);
    expect(news.some(item => item.id === postBId)).toBe(false);
  });

  it('never leaks family B media or counts when scoped to x-family-id: famA', async () => {
    const res = await request(f.app.getHttpServer())
      .get('/me/home?limit=20')
      .set('Authorization', `Bearer ${viewerToken}`)
      .set('x-family-id', famA)
      .expect(200);

    const news = res.body.news.items as Array<{ id: string; familyId: string; media?: { assetId: string } | null }>;
    expect(news.every(item => item.familyId === famA)).toBe(true);
    expect(news.some(item => item.id === postBId)).toBe(false);
    expect(news.some(item => item.media?.assetId === postBMediaId)).toBe(false);
  });

  it('keeps total data query count at 4', async () => {
    const spy = jest.spyOn(f.db, 'query');
    try {
      await request(f.app.getHttpServer())
        .get('/me/home?limit=20')
        .set('Authorization', `Bearer ${viewerToken}`)
        .expect(200);
      const dataCalls = spy.mock.calls.filter(([sql]) =>
        sql.includes('R13 places') || sql.includes('R13 requests') || sql.includes('candidates AS'),
      );
      expect(dataCalls.length).toBe(4);
    } finally {
      spy.mockRestore();
    }
  });
});
