import { Injectable, BadRequestException, ForbiddenException, NotFoundException, ConflictException } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { isAdmin, isMemberRole, isWriter, requireWriter, Standing, standings } from './cultural-people';

export const CATEGORIES = ['FESTIVAL', 'CEREMONY', 'VILLAGE_HISTORY', 'PROVERB', 'CHILDREN_WORDS', 'RECIPE', 'STORY'];
/** The checker must write down what they relied on for these. */
const NEEDS_RELIED_ON = ['FESTIVAL', 'CEREMONY'];
/** Waiting for a checker. APPROVED is left over from the three-person flow and still needs one. */
const WAITING = ['REVIEW', 'APPROVED'];
const TABS: Record<string, string> = {
  all: 'TRUE',
  drafts: "(r.state = 'DRAFT' OR (d.published_revision IS NULL AND r.state NOT IN ('DRAFT','REVIEW','APPROVED')))",
  waiting: "r.state IN ('REVIEW','APPROVED')",
  published: 'd.published_revision IS NOT NULL',
};
const PAGE = 20;
const UUID_PATTERN = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const CURSOR = new RegExp(`^(\\d{4}-\\d{2}-\\d{2} [0-9:.]+\\+\\d{2}(?::\\d{2})?)\\|(${UUID_PATTERN})$`);

type Body = Record<string, unknown>;

export interface DocumentRow {
  id: string;
  slug: string;
  designated_approver_id: string | null;
  published_revision: number | null;
  version: number;
}
export interface RevisionRow {
  revision: number;
  state: string;
  author_id: string;
  category: string;
  picture_asset_id: string | null;
  [column: string]: unknown;
}

/** Published stories as members see them: no account ids, no media ids. */
const PUBLISHED_SELECT = `SELECT d.id, d.slug, r.revision AS version, r.title_nepali, r.title_english, r.content_nepali,
    r.content_english, r.category, r.keywords, r.provenance, r.told_by, r.published_at,
    (a.id IS NOT NULL) AS has_picture,
    CASE WHEN a.id IS NOT NULL THEN r.picture_description END AS picture_description,
    CASE WHEN a.id IS NOT NULL THEN r.picture_credit END AS picture_credit
  FROM cultural_documents d
  JOIN cultural_revisions r ON r.document_id = d.id AND r.revision = d.published_revision AND r.state = 'PUBLISHED'
  LEFT JOIN media_assets a ON a.id = r.picture_asset_id AND a.quarantine_status = 'CLEAN'
    AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')`;

@Injectable()
export class CulturalContentService {
  constructor(private readonly db: DatabaseService, private readonly audit: AuditOutboxRepository) {}

  private content(b: Body) {
    allowedFields(b, ['slug', 'titleNepali', 'titleEnglish', 'contentNepali', 'contentEnglish', 'category', 'keywords',
      'provenance', 'toldBy', 'pictureAssetId', 'pictureDescription', 'pictureCredit', 'version', 'reason']);
    const optional = (value: unknown, label: string, max: number) =>
      value === undefined || value === null || value === '' ? null : textField(value, label, max);
    const keywords = b.keywords === undefined ? [] : b.keywords;
    if (!Array.isArray(keywords) || keywords.length > 20) throw new BadRequestException('At most 20 keywords are allowed');
    const category = textField(b.category, 'Category', 50);
    if (!CATEGORIES.includes(category)) throw new BadRequestException('Choose one of the story categories');
    const picture = b.pictureAssetId === undefined || b.pictureAssetId === null ? null : uuid(b.pictureAssetId, 'picture');
    return {
      picture,
      values: [
        textField(b.titleNepali, 'Nepali title', 255),
        optional(b.titleEnglish, 'English title', 255),
        textField(b.contentNepali, 'Nepali text', 50000),
        optional(b.contentEnglish, 'English text', 50000),
        category,
        keywords.map((k) => textField(k, 'Keyword', 80)),
        textField(b.provenance, 'Source', 4000),
        optional(b.toldBy, 'Told by', 200),
        picture,
        picture ? textField(b.pictureDescription, 'Picture description', 300) : null,
        picture ? textField(b.pictureCredit, 'Who took the picture, or permission', 300) : null,
      ],
    };
  }

  private expectedVersion(b: Body): number {
    if (!Number.isSafeInteger(b.version) || (b.version as number) < 1) throw new BadRequestException('Current document version required');
    return b.version as number;
  }

  private async event(c: PoolClient, d: DocumentRow, revision: number, actor: string, action: string, reason: string) {
    await c.query(
      `INSERT INTO cultural_revision_events(document_id,revision,action,actor_id,reason,document_version,designated_approver_id)
       VALUES($1,$2,$3,$4,$5,$6,$7)`,
      [d.id, revision, action, actor, reason, d.version, d.designated_approver_id || null],
    );
    await this.audit.recordAuditIntent({
      action: 'CULTURAL_CONTENT_' + action, entityType: 'CULTURAL_DOCUMENT', entityId: d.id, actorId: actor,
      newValue: { revision, documentVersion: d.version, reason, designatedApproverId: d.designated_approver_id || null },
    }, c);
  }

  /** The row, locked. Anyone who is neither a writer nor its chosen checker is told it does not exist. */
  async document(c: PoolClient, id: string, u: AuthenticatedUser, version?: number): Promise<DocumentRow> {
    const d = (await c.query<DocumentRow>('SELECT * FROM cultural_documents WHERE id=$1 FOR UPDATE', [uuid(id)])).rows[0];
    if (!d || (!isWriter(u.roles) && d.designated_approver_id !== u.id)) throw new NotFoundException('Story not found');
    if (version !== undefined && d.version !== version) throw new ConflictException('Someone else changed this story. Open it again.');
    return d;
  }

  /** The picture must be a story picture for this story, or one this person just uploaded. */
  private async attachPicture(c: PoolClient, documentId: string, assetId: string, userId: string) {
    const picture = await c.query(
      `UPDATE cultural_pictures p SET document_id=$2 WHERE p.asset_id=$1
        AND (p.document_id=$2 OR (p.document_id IS NULL AND p.uploaded_by=$3))
        AND EXISTS(SELECT 1 FROM media_assets a WHERE a.id=p.asset_id AND a.quarantine_status='CLEAN'
          AND a.retention_status IN ('ACTIVE','LEGAL_HOLD'))`,
      [assetId, documentId, userId],
    );
    if (!picture.rowCount) throw new BadRequestException('That picture is not available. Choose it again.');
  }

  private async insert(c: PoolClient, id: string, revision: number, author: string, values: unknown[]) {
    await c.query(
      `INSERT INTO cultural_revisions(document_id,revision,state,author_id,title_nepali,title_english,content_nepali,
        content_english,category,keywords,provenance,told_by,picture_asset_id,picture_description,picture_credit)
       VALUES($1,$2,'DRAFT',$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
      [id, revision, author, ...values],
    );
  }

  async create(u: AuthenticatedUser, b: Body) {
    if (!isWriter(u.roles)) throw new ForbiddenException('Only an admin or a culture historian can write stories');
    const { values, picture } = this.content(b);
    const slug = b.slug === undefined ? `story-${randomUUID()}` : textField(b.slug, 'Slug', 120);
    if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(slug)) throw new BadRequestException('Use a lowercase URL slug');
    if (b.version !== undefined || b.reason !== undefined) throw new BadRequestException('New stories do not accept revision controls');
    return this.db.transaction(async (c) => {
      await requireWriter(c, u.id);
      // ON CONFLICT avoids exposing database error details for occupied slugs.
      const d = (await c.query<DocumentRow>('INSERT INTO cultural_documents(slug) VALUES($1) ON CONFLICT(slug) DO NOTHING RETURNING *', [slug])).rows[0];
      if (!d) throw new ConflictException('Slug already exists');
      if (picture) await this.attachPicture(c, d.id, picture, u.id);
      await this.insert(c, d.id, 1, u.id, values);
      await this.event(c, d, 1, u.id, 'CREATED', 'First draft');
      return d;
    });
  }

  /** A change is a new revision. The older draft is kept and marked replaced. */
  async revise(id: string, u: AuthenticatedUser, b: Body) {
    if (!isWriter(u.roles)) throw new ForbiddenException('Only an admin or a culture historian can write stories');
    const { values, picture } = this.content(b);
    const version = this.expectedVersion(b);
    const reason = b.reason === undefined ? 'Edited' : textField(b.reason, 'Reason', 2000);
    if (b.slug !== undefined) throw new BadRequestException('A story slug cannot change');
    return this.db.transaction(async (c) => {
      const d = await this.document(c, id, u, version);
      await requireWriter(c, u.id);
      const pending = await this.pending(c, id);
      if (pending && pending.state !== 'DRAFT') throw new ConflictException('This story is waiting for a check. Send it back before changing it.');
      if (pending) await c.query("UPDATE cultural_revisions SET state='ARCHIVED' WHERE document_id=$1 AND revision=$2", [id, pending.revision]);
      const next = Number((await c.query<{ next: number }>('SELECT coalesce(max(revision),0)+1 AS next FROM cultural_revisions WHERE document_id=$1', [id])).rows[0].next);
      if (picture) await this.attachPicture(c, id, picture, u.id);
      await this.insert(c, d.id, next, u.id, values);
      d.version++;
      await c.query('UPDATE cultural_documents SET version=$2 WHERE id=$1', [id, d.version]);
      if (pending) await this.event(c, d, pending.revision, u.id, 'DRAFT_REPLACED', reason);
      await this.event(c, d, next, u.id, 'REVISED', reason);
      return d;
    });
  }

  private async pending(c: PoolClient, id: string): Promise<RevisionRow | undefined> {
    return (await c.query<RevisionRow>("SELECT * FROM cultural_revisions WHERE document_id=$1 AND state IN ('DRAFT','REVIEW','APPROVED')", [id])).rows[0];
  }

  /** Everyone who wrote a revision since the text last published: none of them may check it. */
  private async writers(c: PoolClient, id: string): Promise<string[]> {
    return (await c.query<{ author_id: string }>(
      `SELECT DISTINCT author_id FROM cultural_revisions WHERE document_id=$1 AND revision >
        coalesce((SELECT max(revision) FROM cultural_revisions WHERE document_id=$1 AND published_at IS NOT NULL),0)`,
      [id],
    )).rows.map((row) => row.author_id);
  }

  /** Why this person cannot publish this revision now, in plain words; null when they can. */
  private async checkRefusal(c: PoolClient, d: DocumentRow, r: RevisionRow, u: AuthenticatedUser): Promise<string | null> {
    const writers = await this.writers(c, d.id);
    const people = await standings(c, [u.id, r.author_id]);
    const nobody: Standing = { ready: false, roles: [] };
    const me = people.get(u.id) ?? nobody;
    const writer = people.get(r.author_id) ?? nobody;
    if (writers.includes(u.id)) return 'You wrote this, so someone else must check it';
    if (!isWriter(me.roles) && !(d.designated_approver_id === u.id && isMemberRole(me.roles))) {
      return 'Only an admin, a culture historian or the person chosen for this story can check it';
    }
    if (!me.ready) return 'Your account must be active, with a verified phone or email';
    if (!writer.ready || !isWriter(writer.roles)) {
      return 'The writer can no longer publish stories. Send it back and save it again as the new writer';
    }
    return null;
  }

  async designate(id: string, u: AuthenticatedUser, b: Body) {
    if (!isAdmin(u.roles)) throw new ForbiddenException('Only an admin can choose who checks');
    allowedFields(b, ['version', 'approverId', 'approverPersonId', 'reason']);
    const version = this.expectedVersion(b);
    const byPerson = b.approverPersonId !== undefined;
    const chosen = uuid(byPerson ? b.approverPersonId : b.approverId);
    const reason = b.reason === undefined ? 'Chosen to check' : textField(b.reason, 'Reason', 2000);
    const unsuitable = 'That person cannot be chosen. They need a verified, active account in the family.';
    return this.db.transaction(async (c) => {
      const d = await this.document(c, id, u, version);
      const account = (await c.query<{ id: string }>(`SELECT id FROM user_accounts WHERE ${byPerson ? 'person_id' : 'id'}=$1`, [chosen])).rows[0];
      const standing = account && (await standings(c, [account.id])).get(account.id);
      if (!account || !standing?.ready || !isMemberRole(standing.roles)) throw new BadRequestException(unsuitable);
      const pending = await this.pending(c, id);
      if (!pending) throw new ConflictException('There is nothing waiting to be checked');
      if ((await this.writers(c, id)).includes(account.id)) throw new ForbiddenException('The writer cannot check their own story');
      d.designated_approver_id = account.id;
      d.version++;
      await c.query('UPDATE cultural_documents SET designated_approver_id=$2,version=$3 WHERE id=$1', [id, account.id, d.version]);
      await this.event(c, d, pending.revision, u.id, 'APPROVER_ASSIGNED', reason);
      return d;
    });
  }

  /** SUBMIT (send for check), APPROVE (check and publish in one step), RETURN (send back), ARCHIVE (take down). */
  async transition(id: string, u: AuthenticatedUser, b: Body) {
    allowedFields(b, ['version', 'revision', 'action', 'reason', 'reliedOn']);
    const version = this.expectedVersion(b);
    const action = String(b.action);
    if (!Number.isSafeInteger(b.revision) || (b.revision as number) < 1) throw new BadRequestException('Revision required');
    if (!['SUBMIT', 'APPROVE', 'RETURN', 'ARCHIVE'].includes(action)) throw new BadRequestException('Unknown story action');
    if (action === 'RETURN' && b.reason === undefined) throw new BadRequestException('Write a note saying why it is sent back');
    const reason = b.reason === undefined
      ? ({ SUBMIT: 'Sent for check', APPROVE: 'Checked and published', ARCHIVE: 'Taken down' } as Record<string, string>)[action]
      : textField(b.reason, 'Note', 2000);
    const reliedOn = b.reliedOn === undefined || b.reliedOn === '' ? null : textField(b.reliedOn, 'What you relied on', 2000);
    return this.db.transaction(async (c) => {
      const d = await this.document(c, id, u, version);
      const r = (await c.query<RevisionRow>('SELECT * FROM cultural_revisions WHERE document_id=$1 AND revision=$2', [id, b.revision])).rows[0];
      if (!r) throw new NotFoundException('Revision not found');
      const requireState = (...states: string[]) => {
        if (!states.includes(r.state)) throw new ConflictException('This story has moved on. Open it again.');
      };
      const at = [id, r.revision];
      const previous = d.published_revision;
      if (action === 'SUBMIT') {
        requireState('DRAFT');
        await requireWriter(c, u.id);
        if (!CATEGORIES.includes(r.category)) throw new BadRequestException('Choose a category and save before sending');
        await c.query("UPDATE cultural_revisions SET state='REVIEW',reviewer_id=NULL,reviewed_at=NULL,approved_by=NULL,approved_at=NULL WHERE document_id=$1 AND revision=$2", at);
      } else if (action === 'RETURN') {
        requireState(...WAITING);
        const me = (await standings(c, [u.id])).get(u.id);
        if (!me?.ready || !(isWriter(me.roles) || (d.designated_approver_id === u.id && isMemberRole(me.roles)))) {
          throw new ForbiddenException('You cannot send this story back');
        }
        await c.query("UPDATE cultural_revisions SET state='DRAFT',reviewer_id=NULL,reviewed_at=NULL,approved_by=NULL,approved_at=NULL WHERE document_id=$1 AND revision=$2", at);
      } else if (action === 'APPROVE') {
        requireState(...WAITING);
        const refusal = await this.checkRefusal(c, d, r, u);
        if (refusal) throw new ForbiddenException(refusal);
        if (NEEDS_RELIED_ON.includes(r.category.toUpperCase()) && !reliedOn) {
          throw new BadRequestException('For a festival or ceremony, write what you relied on to check it');
        }
        if (previous) await c.query("UPDATE cultural_revisions SET state='SUPERSEDED' WHERE document_id=$1 AND revision=$2 AND state='PUBLISHED'", [id, previous]);
        // An old revision may carry a reviewer from the three-person flow; its event record keeps who that was.
        await c.query(
          `UPDATE cultural_revisions SET state='PUBLISHED',reviewer_id=NULL,reviewed_at=NULL,approved_by=$3,approved_at=NOW(),
            published_by=$3,published_at=NOW(),relied_on=$4 WHERE document_id=$1 AND revision=$2`,
          [...at, u.id, reliedOn],
        );
        await c.query('UPDATE cultural_documents SET published_revision=$2 WHERE id=$1', at);
      } else {
        requireState('PUBLISHED');
        await requireWriter(c, u.id);
        await c.query("UPDATE cultural_revisions SET state='ARCHIVED' WHERE document_id=$1 AND revision=$2", at);
        await c.query('UPDATE cultural_documents SET published_revision=NULL WHERE id=$1', [id]);
      }
      d.version++;
      await c.query('UPDATE cultural_documents SET version=$2 WHERE id=$1', [id, d.version]);
      if (action === 'APPROVE') {
        if (previous) await this.event(c, d, previous, u.id, 'SUPERSEDED', reason);
        await this.event(c, d, r.revision, u.id, 'APPROVE', reason);
        await this.event(c, d, r.revision, u.id, 'PUBLISH', reason);
      } else {
        await this.event(c, d, r.revision, u.id, action, reason);
      }
      return { id, version: d.version };
    });
  }

  async list(u: AuthenticatedUser, tab = 'all', page = '0') {
    if (!Object.prototype.hasOwnProperty.call(TABS, tab) || !/^\d{1,4}$/.test(page)) throw new BadRequestException('Unknown list');
    const rows = (await this.db.query(
      `SELECT d.id, d.version, d.published_revision, r.revision, r.state, r.title_nepali, r.title_english, r.category,
          r.created_at, p.title_nepali AS published_title_nepali, p.published_at
       FROM cultural_documents d
       JOIN cultural_revisions r ON r.document_id=d.id
         AND r.revision=(SELECT max(x.revision) FROM cultural_revisions x WHERE x.document_id=d.id)
       LEFT JOIN cultural_revisions p ON p.document_id=d.id AND p.revision=d.published_revision
       WHERE ($1 OR d.designated_approver_id=$2) AND ${TABS[tab]}
       ORDER BY r.created_at DESC, d.id LIMIT $3 OFFSET $4`,
      [isWriter(u.roles), u.id, PAGE + 1, Number(page) * PAGE],
    )).rows;
    return { items: rows.slice(0, PAGE), nextPage: rows.length > PAGE ? Number(page) + 1 : null };
  }

  /** One story for the editor page, with what this person may do and why not. */
  async detail(id: string, u: AuthenticatedUser) {
    return this.db.transaction(async (c) => {
      const d = await this.document(c, id, u);
      const latest = (await c.query<RevisionRow>('SELECT * FROM cultural_revisions WHERE document_id=$1 ORDER BY revision DESC LIMIT 1', [id])).rows[0];
      const me = (await standings(c, [u.id])).get(u.id);
      const writer = !!me?.ready && isWriter(me.roles);
      const waiting = WAITING.includes(latest.state);
      const refusal = waiting ? await this.checkRefusal(c, d, latest, u) : null;
      const note = (await c.query<{ reason: string }>(
        `SELECT reason FROM cultural_revision_events WHERE document_id=$1 AND action IN ('RETURN','SUBMIT')
         ORDER BY sequence DESC LIMIT 1`, [id])).rows[0];
      const returned = latest.state === 'DRAFT' && (await c.query<{ action: string }>(
        `SELECT action FROM cultural_revision_events WHERE document_id=$1 AND action IN ('RETURN','SUBMIT')
         ORDER BY sequence DESC LIMIT 1`, [id])).rows[0]?.action === 'RETURN';
      const chosen = d.designated_approver_id ? (await c.query<{ name: string | null }>(
        `SELECT p.primary_name_nepali AS name FROM user_accounts u LEFT JOIN persons p ON p.id=u.person_id WHERE u.id=$1`,
        [d.designated_approver_id])).rows[0] : undefined;
      return {
        id: d.id,
        version: d.version,
        publishedRevision: d.published_revision,
        revision: latest,
        sentBackNote: returned ? note?.reason ?? null : null,
        chosenChecker: d.designated_approver_id ? chosen?.name ?? 'A chosen member' : null,
        can: {
          edit: writer && !waiting,
          send: writer && latest.state === 'DRAFT' && CATEGORIES.includes(latest.category),
          approve: waiting && !refusal,
          sendBack: waiting && !!me?.ready && (isWriter(me.roles) || (d.designated_approver_id === u.id && isMemberRole(me.roles))),
          takeDown: writer && !!d.published_revision,
          chooseChecker: !!me && isAdmin(me.roles) && ['DRAFT', 'REVIEW'].includes(latest.state),
        },
        cannotApproveReason: refusal,
      };
    });
  }

  async history(id: string, u: AuthenticatedUser, before?: string) {
    let v = 2147483647;
    if (before !== undefined) {
      v = Number(before);
      if (!Number.isSafeInteger(v) || v < 1 || v > 2147483647) throw new BadRequestException('Invalid revision cursor');
    }
    return this.db.transaction(async (c) => {
      await this.document(c, id, u);
      const rows = (await c.query<RevisionRow>('SELECT * FROM cultural_revisions WHERE document_id=$1 AND revision<$2 ORDER BY revision DESC LIMIT 51', [id, v])).rows;
      const items = rows.slice(0, 50);
      return { items, nextBefore: rows.length > 50 ? String(items[49].revision) : null };
    });
  }

  async events(id: string, u: AuthenticatedUser, before?: string) {
    if (before !== undefined && (!/^[1-9][0-9]{0,18}$/.test(before) || BigInt(before) > 9223372036854775807n)) {
      throw new BadRequestException('Invalid event cursor');
    }
    return this.db.transaction(async (c) => {
      await this.document(c, id, u);
      const rows = (await c.query<{ sequence: string }>('SELECT * FROM cultural_revision_events WHERE document_id=$1 AND ($2::bigint IS NULL OR sequence<$2) ORDER BY sequence DESC LIMIT 51', [id, before || null])).rows;
      const items = rows.slice(0, 50);
      return { items, nextBefore: rows.length > 50 ? String(items[49].sequence) : null };
    });
  }

  /** The list the current app reads. */
  async published(query?: string) {
    const q = query === undefined ? '' : textField(query, 'Search', 120);
    return (await this.db.query(
      `${PUBLISHED_SELECT}
       WHERE $1='' OR to_tsvector('simple',r.title_nepali||' '||coalesce(r.title_english,'')||' '||r.content_nepali||' '||coalesce(r.content_english,'')||' '||array_to_string(r.keywords,' ')) @@ plainto_tsquery('simple',$1)
       ORDER BY r.published_at DESC, d.id LIMIT 50`,
      [q],
    )).rows;
  }

  /** Published stories a page at a time, newest first. */
  async stories(before?: string) {
    const cursor = before === undefined ? null : CURSOR.exec(before);
    if (before !== undefined && !cursor) throw new BadRequestException('Invalid story cursor');
    const rows = (await this.db.query<{ id: string; cursor_at: string }>(
      `SELECT s.*, s.published_at::text AS cursor_at FROM (${PUBLISHED_SELECT}) s
       WHERE $1::timestamptz IS NULL OR (s.published_at, s.id) < ($1::timestamptz, $2::uuid)
       ORDER BY s.published_at DESC, s.id DESC LIMIT ${PAGE + 1}`,
      [cursor?.[1] ?? null, cursor?.[2] ?? null],
    )).rows;
    const page = rows.slice(0, PAGE);
    const last = page[page.length - 1];
    return {
      items: page.map(({ cursor_at: _cursor, ...story }) => story),
      nextBefore: rows.length > PAGE ? `${last.cursor_at}|${last.id}` : null,
    };
  }
}
