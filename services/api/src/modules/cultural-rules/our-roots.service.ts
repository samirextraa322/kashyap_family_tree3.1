import { accountPersonSql, selectedContentFamilySql } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import { familyForWrite, familyOfPersonSql, inFamilySql } from '../../database/repositories/families';
import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { randomUUID } from 'crypto';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import type { AuthenticatedUser } from '../auth';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { FamilyCirclesService, type FamilyCircles, gotraConfirmedSql } from '../genealogy';
import { CulturalContentService, type DocumentRow } from './cultural-content.service';
import { isAdmin, isWriter, standings } from './cultural-people';
import {
  FAMILY_TEXT_MAX, FAMILY_TOPICS, FamilyPlace, FamilyTopic, TOPIC_TITLES,
  familyCategory, familyPlace, isFamilyTopic, sharedGotra,
} from './family-texts';
import { type FamilyLink, forefatherOf, generationsIn } from './vansha';

type Body = Record<string, unknown>;
const TEXTS_PER_TOPIC = 50;

interface TextRow {
  id: string;
  topic: FamilyTopic;
  byGotra: boolean;
  text: string;
  toldBy: string | null;
  authorId: string;
  authorPersonId: string | null;
  authorNepali: string | null;
  authorEnglish: string | null;
  writtenAt: Date;
}
interface OwnRow {
  id: string;
  topic: FamilyTopic;
  byGotra: boolean;
  state: string;
  text: string;
  toldBy: string | null;
  note: string | null;
}

const NAME = (language: string) => `(SELECT n.full_name FROM person_names n WHERE n.person_id = ap.id AND n.language = '${language}'
  ORDER BY n.is_primary DESC, n.id LIMIT 1)`;

/**
 * "Our roots": what the tree says about the viewer's own line, and what their own family wrote. The texts are
 * culture documents (cultural-content.service.ts) and go through the same two-person check.
 */
@Injectable()
export class OurRootsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly content: CulturalContentService,
    private readonly circles: FamilyCirclesService,
  ) {}

  async page(u: AuthenticatedUser) {
    return this.db.transaction(async (c) => {
      const me = (await standings(c, [u.id])).get(u.id);
      const canWriteArticles = !!me?.ready && isWriter(me.roles);
      const place = await familyPlace(c, u.id);
      if (!place) return { linked: false, canWrite: false, canWriteArticles, vansha: null, topics: [] };
      const circles = await this.circles.forPerson(place.personId, place.member, c);
      return {
        linked: true,
        canWrite: this.mayWrite(place),
        canWriteArticles,
        vansha: await this.vansha(c, u.id, place, circles),
        topics: await this.topics(c, u.id, place, circles),
      };
    });
  }

  private mayWrite(place: FamilyPlace) {
    return place.member && (!!place.branchId || !!sharedGotra(place));
  }

  /** Counted over the people this viewer may see, so a hidden person is neither named nor counted. */
  private async vansha(c: PoolClient, userId: string, place: FamilyPlace, circles: FamilyCircles) {
    const behind = new Set((await branchHidden(c, userId)).persons);
    const seen = [...circles.seen.keys()].filter((id) => !behind.has(id));
    const links = (await c.query<FamilyLink>(
      `SELECT l.parent_id AS "parentId", l.child_id AS "childId", p.gender = 'MALE' AS father, p.branch_id AS "branchId"
         FROM parent_links l JOIN persons p ON p.id = l.parent_id
        WHERE l.confidence = 'VERIFIED' AND l.parent_type IN ('BIOLOGICAL','ADOPTIVE')
          AND l.parent_id = ANY($1::uuid[]) AND l.child_id = ANY($1::uuid[])`, [seen])).rows;
    const first = forefatherOf(place.personId, place.branchId, links);
    const names = first ? (await c.query<{ ne: string | null; en: string | null }>(
      `SELECT ${NAME('ne')} AS ne, ${NAME('en')} AS en FROM persons ap WHERE ap.id = $1`, [first.id])).rows[0] : undefined;
    const asked = (await c.query(
      `SELECT 1 FROM genealogy_change_requests WHERE requester_user_id = $1 AND target_person_id = $2
          AND request_type = 'EDIT_PERSON' AND proposed_changes ? 'gotra'
          AND status IN ('SUBMITTED','PENDING','CORRECTION_REQUESTED','RESUBMITTED','ESCALATED','CONFLICT_DETECTED') LIMIT 1`,
      [userId, place.personId])).rowCount;
    return {
      personId: place.personId,
      gotra: place.gotra,
      gotraConfirmed: place.gotraConfirmed,
      gotraAsked: !!asked,
      branchNepali: place.branchNepali,
      branchEnglish: place.branchEnglish,
      forefather: first && (names?.ne || names?.en)
        ? { personId: first.id, nameNepali: names.ne, nameEnglish: names.en, generationsBack: first.back } : null,
      recordedGeneration: place.generation,
      people: seen.length,
      generations: generationsIn(seen, links),
    };
  }

  private async topics(c: PoolClient, userId: string, place: FamilyPlace, circles: FamilyCircles) {
    const texts = place.member ? (await c.query<TextRow>(
      `SELECT * FROM (
         SELECT d.id, d.family_topic AS topic, d.family_gotra IS NOT NULL AS "byGotra", r.content_nepali AS text,
                r.told_by AS "toldBy", r.author_id AS "authorId", r.created_at AS "writtenAt", ap.id AS "authorPersonId",
                ${NAME('ne')} AS "authorNepali", ${NAME('en')} AS "authorEnglish",
                row_number() OVER (PARTITION BY d.family_topic ORDER BY r.created_at DESC, d.id) AS place
           FROM cultural_documents d
           JOIN cultural_revisions r ON r.document_id = d.id AND r.revision = d.published_revision AND r.state = 'FAMILY_PUBLISHED'
           JOIN user_accounts a ON a.id = r.author_id
           LEFT JOIN persons ap ON ap.id = ${accountPersonSql('a')} AND ap.is_archived = FALSE
          WHERE d.family_topic IS NOT NULL
            AND (d.family_branch_id = $1::uuid OR lower(d.family_gotra) = lower($2))
            AND d.family_id = ${familyOfPersonSql('$3')}) t
        WHERE t.place <= ${TEXTS_PER_TOPIC} ORDER BY t."writtenAt" DESC, t.id`,
      [place.branchId, sharedGotra(place), place.personId])).rows : [];
    const own = (await c.query<OwnRow>(
      `SELECT d.id, d.family_topic AS topic, d.family_gotra IS NOT NULL AS "byGotra", r.state, r.content_nepali AS text, r.told_by AS "toldBy",
              CASE WHEN r.state = 'DRAFT' THEN (SELECT e.reason FROM cultural_revision_events e
                WHERE e.document_id = d.id AND e.action = 'RETURN' ORDER BY e.sequence DESC LIMIT 1) END AS note
         FROM cultural_documents d JOIN cultural_revisions r ON r.document_id = d.id AND r.state IN ('DRAFT','REVIEW')
        WHERE d.family_topic IS NOT NULL AND r.author_id = $1 ORDER BY r.created_at DESC, d.id`, [userId])).rows;
    return FAMILY_TOPICS.map((topic) => ({
      topic,
      texts: texts.filter((t) => t.topic === topic).map((t) => {
        const mine = t.authorId === userId;
        // The writer's name follows the tree's own rule: somebody outside the viewer's circles is not named.
        const named = mine || (!!t.authorPersonId && circles.seen.has(t.authorPersonId));
        return {
          id: t.id, scope: t.byGotra ? 'GOTRA' : 'BRANCH', text: t.text, toldBy: t.toldBy,
          writerNepali: named ? t.authorNepali : null, writerEnglish: named ? t.authorEnglish : null,
          writtenAt: t.writtenAt, mine,
        };
      }),
      waiting: own.filter((o) => o.topic === topic).map((o) => ({
        id: o.id, scope: o.byGotra ? 'GOTRA' : 'BRANCH', text: o.text, toldBy: o.toldBy,
        state: o.state === 'DRAFT' ? 'SENT_BACK' : 'WAITING', note: o.note,
      })),
    }));
  }

  private words(topic: FamilyTopic, b: Body): unknown[] {
    const text = textField(b.text, 'Your text', FAMILY_TEXT_MAX);
    const toldBy = b.toldBy === undefined || b.toldBy === null || b.toldBy === '' ? null : textField(b.toldBy, 'Who told you', 200);
    const title = TOPIC_TITLES[topic];
    return [title.ne, title.en, text, null, familyCategory(topic), [], 'Written in the app by a family member', toldBy, null, null, null];
  }

  /** One text per topic may wait at a time. The lock makes two taps count as one. */
  private async oneWaiting(c: PoolClient, userId: string, topic: FamilyTopic) {
    await c.query('SELECT pg_advisory_xact_lock(hashtext($1))', [`family-text:${userId}:${topic}`]);
    const waiting = await c.query(
      `SELECT 1 FROM cultural_documents d JOIN cultural_revisions r ON r.document_id = d.id AND r.state = 'REVIEW'
        WHERE d.family_topic = $1 AND r.author_id = $2 LIMIT 1`, [topic, userId]);
    if (waiting.rowCount) throw new ConflictException('What you wrote here before is still being checked');
  }

  /** The text belongs to the writer's own branch, or their own gotra, as recorded. The app never says which one that is. */
  async write(u: AuthenticatedUser, b: Body) {
    allowedFields(b, ['topic', 'text', 'toldBy', 'scope']);
    if (!isFamilyTopic(b.topic)) throw new BadRequestException('Unknown topic');
    const topic = b.topic;
    if (b.scope !== undefined && b.scope !== 'BRANCH' && b.scope !== 'GOTRA') throw new BadRequestException('Choose your branch or your gotra');
    const values = this.words(topic, b);
    return this.db.transaction(async (c) => {
      const place = await familyPlace(c, u.id, true);
      if (!place?.member) throw new ForbiddenException('Join the family tree before writing here');
      const gotra = b.scope === 'GOTRA' ? sharedGotra(place) : null;
      if (b.scope === 'GOTRA' && !gotra) throw new ForbiddenException('Your gotra is not confirmed yet');
      if (!gotra && !place.branchId) throw new ForbiddenException('Your branch is not known yet');
      await this.oneWaiting(c, u.id, topic);
      const d = (await c.query<DocumentRow>(
        'INSERT INTO cultural_documents(slug,family_topic,family_branch_id,family_gotra,family_id) VALUES($1,$2,$3,$4,$5) RETURNING *',
        [`family-${randomUUID()}`, topic, gotra ? null : place.branchId, gotra, await familyForWrite(c, u.id, { branchId: gotra ? null : place.branchId })])).rows[0];
      await this.sendForCheck(c, d, 1, u.id, values);
      return { id: d.id };
    });
  }

  private async sendForCheck(c: PoolClient, d: DocumentRow, revision: number, userId: string, values: unknown[]) {
    await this.content.insert(c, d.id, revision, userId, values, 'REVIEW');
    await this.content.event(c, d, revision, userId, 'SUBMIT', 'Sent for check');
  }

  /** Locked. Only the person who wrote a text can touch it; anybody else is told it is not there. */
  private async own(c: PoolClient, id: string, userId: string): Promise<DocumentRow & { family_topic: FamilyTopic }> {
    const d = (await c.query<DocumentRow & { family_topic: FamilyTopic }>(
      `SELECT * FROM cultural_documents d WHERE d.id = $1${selectedContentFamilySql('d.family_id')} AND d.family_topic IS NOT NULL AND EXISTS(
         SELECT 1 FROM cultural_revisions r WHERE r.document_id = d.id AND r.author_id = $2
           AND r.state IN ('DRAFT','REVIEW','FAMILY_PUBLISHED')) FOR UPDATE`, [uuid(id), userId])).rows[0];
    if (!d) throw new NotFoundException('This text was not found');
    return d;
  }

  /** Better words for one's own text. What the family already reads stays until the new words are checked. */
  async rewrite(id: string, u: AuthenticatedUser, b: Body) {
    allowedFields(b, ['text', 'toldBy']);
    return this.db.transaction(async (c) => {
      const d = await this.own(c, id, u.id);
      const values = this.words(d.family_topic, b);
      const place = await familyPlace(c, u.id, true);
      if (!place?.member) throw new ForbiddenException('Join the family tree before writing here');
      await this.oneWaiting(c, u.id, d.family_topic);
      d.version++;
      const returned = await this.content.pending(c, d.id);
      if (returned) {
        await c.query("UPDATE cultural_revisions SET state='ARCHIVED' WHERE document_id=$1 AND revision=$2", [d.id, returned.revision]);
        await this.content.event(c, d, returned.revision, u.id, 'DRAFT_REPLACED', 'Written again');
      }
      await this.sendForCheck(c, d, await this.content.nextRevision(c, d.id), u.id, values);
      await c.query('UPDATE cultural_documents SET version=$2 WHERE id=$1', [d.id, d.version]);
      return { id: d.id };
    });
  }

  /** People can always take back their own words, also after they left the family tree. */
  async withdraw(id: string, u: AuthenticatedUser) {
    return this.db.transaction(async (c) => {
      const d = await this.own(c, id, u.id);
      d.version++;
      await c.query('UPDATE cultural_documents SET published_revision=NULL,version=$2 WHERE id=$1', [d.id, d.version]);
      const taken = (await c.query<{ revision: number }>(
        `UPDATE cultural_revisions SET state='ARCHIVED' WHERE document_id=$1 AND state IN ('DRAFT','REVIEW','APPROVED','FAMILY_PUBLISHED')
         RETURNING revision`, [d.id])).rows;
      for (const { revision } of taken) await this.content.event(c, d, revision, u.id, 'WITHDRAWN', 'Taken back by the writer');
      return { ok: true };
    });
  }

  /** For admins: which topics nobody has written about yet, per branch and per confirmed gotra. Names and counts only. */
  async coverage(u: AuthenticatedUser) {
    if (!isAdmin(u.roles)) throw new ForbiddenException('Only an admin can see this');
    const counts = (await this.db.query<{ branch: string | null; gotra: string | null; topic: FamilyTopic; written: number; waiting: number }>(
      `SELECT d.family_branch_id AS branch, lower(d.family_gotra) AS gotra, d.family_topic AS topic,
              count(*) FILTER (WHERE d.published_revision IS NOT NULL)::int AS written,
              count(*) FILTER (WHERE EXISTS(SELECT 1 FROM cultural_revisions r WHERE r.document_id = d.id AND r.state = 'REVIEW'))::int AS waiting
         FROM cultural_documents d WHERE d.family_topic IS NOT NULL AND ${inFamilySql('$1::uuid', 'd.family_id')} GROUP BY 1, 2, 3`, [u.id])).rows;
    const behind = (await branchHidden(this.db, u.id)).persons;
    const branches = (await this.db.query<{ id: string; name: string; people: number }>(
      `SELECT b.id, b.name_english AS name, count(p.id)::int AS people FROM branches b
         JOIN persons p ON p.branch_id = b.id AND p.is_archived = FALSE AND NOT (p.id = ANY($2::uuid[])) WHERE ${inFamilySql('$1::uuid', 'b.family_id')}
        GROUP BY b.id ORDER BY b.name_english, b.id`, [u.id, behind])).rows;
    const gotras = (await this.db.query<{ name: string; people: number }>(
      `SELECT min(btrim(p.gotra)) AS name, count(*)::int AS people FROM persons p
        WHERE p.is_archived = FALSE AND ${gotraConfirmedSql('p')} AND ${inFamilySql('$1::uuid', 'p.family_id')} AND NOT (p.id = ANY($2::uuid[]))
        GROUP BY lower(btrim(p.gotra)) ORDER BY 1`, [u.id, behind])).rows;
    const unknown = (await this.db.query<{ people: number }>(
      `SELECT count(*)::int AS people FROM persons p
        WHERE p.is_archived = FALSE AND NOT coalesce(${gotraConfirmedSql('p')}, FALSE) AND ${inFamilySql('$1::uuid', 'p.family_id')}
          AND NOT (p.id = ANY($2::uuid[]))`, [u.id, behind])).rows[0].people;
    const topicsOf = (match: (row: (typeof counts)[number]) => boolean) => FAMILY_TOPICS.map((topic) => {
      const row = counts.find((x) => x.topic === topic && match(x));
      return { topic, written: row?.written ?? 0, waiting: row?.waiting ?? 0 };
    });
    return {
      gotras: gotras.map((g) => ({ ...g, topics: topicsOf((x) => x.gotra === g.name.toLowerCase()) })),
      branches: branches.map(({ id, ...b }) => ({ ...b, topics: topicsOf((x) => x.branch === id) })),
      peopleWithoutGotra: unknown,
    };
  }
}
