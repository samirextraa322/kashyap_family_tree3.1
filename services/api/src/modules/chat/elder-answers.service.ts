import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  Optional,
} from '@nestjs/common';
import { createHmac, timingSafeEqual } from 'crypto';
import type { PoolClient } from 'pg';
import { LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { MediaStorageService } from '../../media/media-storage.service';
import { assertReportQuota } from '../../common/abuse/report-quota';
import { getMediaHmacSecret } from '../../common/utils/media-hmac.config';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { member, type AuthenticatedUser } from '../auth';
import { FamilyCirclesService, gotraConfirmedSql, PrivacyEngineService, type ViewerContext } from '../genealogy';
import { isMinor, selfReportedAdBirthDate, todayInNepal } from '../profile';
import { CHAT_AUDIO_MAX_BYTES, CHAT_AUDIO_MIME_TYPE } from './chat-attachment-rules';
import { ChatService } from './chat.service';

export type ElderAnswerAudience = 'PRIVATE' | 'IMMEDIATE_FAMILY' | 'RELATIVES';
export type ElderSharedAudience = 'IMMEDIATE_FAMILY' | 'RELATIVES';

const AUDIO_URL_TTL_SECONDS = 300;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export interface ElderAnswerAudioDto {
  durationSeconds: number | null;
  url: string;
  expiresAt: string;
}

export interface ElderAnswerDto {
  id: string;
  questionId: string;
  questionNepali: string;
  questionEnglish: string | null;
  elderPersonId: string;
  elderNameNepali: string | null;
  elderNameEnglish: string | null;
  elderName: string | null;
  kind: 'VOICE' | 'TEXT';
  text: string | null;
  audio: ElderAnswerAudioDto | null;
  audience: ElderAnswerAudience;
  keptAt: string;
  isMine: boolean;
  canManage: boolean;
}

export interface ElderChoiceDto {
  personId: string;
  nameNepali: string | null;
  nameEnglish: string | null;
}

export interface ElderChoices {
  eldest: boolean;
  elders: ElderChoiceDto[];
  others: ElderChoiceDto[];
  /** Questions this member asked and got an answer to, or told a story on: Home stops asking them. */
  answeredQuestionIds: string[];
}

type Birth = { day: string | null; year: number } | null;

/** When someone was born, as closely as it is recorded; BS years are placed in the AD year they mostly fall in. */
function birthOf(p: PersonMinorRow): Birth {
  if (p.birth_date_ad) {
    const ad = p.birth_date_ad instanceof Date
      ? `${p.birth_date_ad.getFullYear()}-${String(p.birth_date_ad.getMonth() + 1).padStart(2, '0')}-${String(p.birth_date_ad.getDate()).padStart(2, '0')}`
      : p.birth_date_ad;
    return { day: ad, year: Number(ad.slice(0, 4)) };
  }
  const bs = p.birth_date_bs ? Number(p.birth_date_bs.slice(0, 4)) : p.birth_year_bs;
  return bs ? { day: null, year: bs - 57 } : null;
}

function bornBefore(a: Birth, b: Birth): boolean {
  if (!a || !b) return false;
  return a.day && b.day ? a.day < b.day : a.year < b.year;
}

interface ElderCandidateRow extends PersonMinorRow {
  user_id: string | null;
  reachable: boolean;
  name_ne: string | null;
  name_en: string | null;
}

interface PersonMinorRow {
  id: string;
  branch_id: string | null;
  living_status: LivingStatus;
  birth_year_bs: number | null;
  birth_date_bs: string | null;
  birth_date_ad: string | Date | null;
  is_minor_protected: boolean;
  is_archived: boolean;
  profile_visibility: PrivacyVisibility;
  claimed_user_id: string | null;
  unlinked_profile?: unknown;
}

interface AnswerCandidateRow {
  id: string;
  question_id: string;
  question_nepali: string;
  question_english: string | null;
  answer_message_id: string;
  elder_user_id: string;
  elder_person_id: string;
  asker_user_id: string;
  audience: ElderAnswerAudience;
  audio_access_version: number;
  kept_at: Date | string;
  withdrawn_at: Date | string | null;
  hidden_at: Date | string | null;
  message_text: string;
  message_deleted_at: Date | string | null;
  asset_id: string | null;
  mime_type: string | null;
  duration_seconds: number | null;
  branch_id: string | null;
  living_status: LivingStatus;
  birth_year_bs: number | null;
  birth_date_bs: string | null;
  birth_date_ad: string | Date | null;
  is_minor_protected: boolean;
  is_archived: boolean;
  profile_visibility: PrivacyVisibility;
  claimed_user_id: string | null;
  unlinked_profile: unknown;
  elder_name: string | null;
  elder_name_ne: string | null;
  elder_name_en: string | null;
}

interface AssetRow {
  id: string;
  bucket: string;
  file_name: string;
  storage_key: string;
  storage_path: string;
  mime_type: string;
  byte_size: number;
  sha256_checksum: string;
  quarantine_status: string;
  retention_status: string;
}

const PERSON_SELECT_COLUMNS = `
  p.branch_id, p.living_status, p.birth_year_bs, p.birth_date_bs, p.birth_date_ad,
  p.is_minor_protected, p.is_archived, p.profile_visibility, p.claimed_user_id`;

function tryUuid(value: string | undefined): string | null {
  if (typeof value !== 'string' || !UUID_RE.test(value)) return null;
  return value.toLowerCase();
}

function parseSelfBirthDate(unlinkedProfile: unknown): string | null {
  let profile = unlinkedProfile;
  if (typeof profile === 'string') {
    try {
      profile = JSON.parse(profile);
    } catch {
      return null;
    }
  }
  const birthDate = (profile as { personalProfile?: { birthDate?: { calendar?: unknown; value?: unknown } } } | null)
    ?.personalProfile?.birthDate;
  return selfReportedAdBirthDate(birthDate);
}

interface ElderKinRow {
  answered: string[];
  up: Array<{ id: string; depth: number }>;
  down: string[];
  above: string[];
  spouses: string[];
}

/** $1 the account, $2 its person (NULL: none). */
function elderKinSql(): string {
  const line = (name: string, from: 'child_id' | 'parent_id', to: 'child_id' | 'parent_id') => `${name}_walk(id, depth) AS (
       SELECT ${to}, 1 FROM parent_links WHERE ${from} = $2::uuid AND confidence = 'VERIFIED'
       UNION
       SELECT l.${to}, w.depth + 1 FROM parent_links l JOIN ${name}_walk w ON l.${from} = w.id
        WHERE l.confidence = 'VERIFIED' AND w.depth < 6),
     ${name} AS MATERIALIZED (SELECT id, min(depth)::int AS depth FROM ${name}_walk GROUP BY id)`;
  const spousesOf = (ids: string) => `SELECT CASE WHEN person_id = ANY(${ids}) THEN spouse_id ELSE person_id END AS id FROM spouse_links
       WHERE status = 'CURRENT' AND confidence = 'VERIFIED' AND (person_id = ANY(${ids}) OR spouse_id = ANY(${ids}))`;
  return `WITH RECURSIVE ${line('up', 'child_id', 'parent_id')},
     ${line('down', 'parent_id', 'child_id')},
     auncles AS MATERIALIZED (SELECT child_id AS id FROM parent_links WHERE confidence = 'VERIFIED'
       AND parent_id = ANY(ARRAY(SELECT id FROM up WHERE depth >= 2)) AND child_id NOT IN (SELECT id FROM up))
   SELECT ARRAY(SELECT q.question_id FROM chat_messages q
        WHERE q.sender_id = $1::uuid AND q.question_id IS NOT NULL AND q.deleted_at IS NULL
          AND EXISTS(SELECT 1 FROM chat_messages a WHERE a.conversation_id = q.conversation_id AND a.reply_to_message_id = q.id
            AND a.sender_id <> $1::uuid AND a.deleted_at IS NULL)
       UNION
       SELECT ea.question_id FROM elder_question_answers ea JOIN chat_messages a ON a.id = ea.answer_message_id
        WHERE (ea.elder_user_id = $1::uuid OR ea.asker_user_id = $1::uuid) AND a.deleted_at IS NULL) AS answered,
     COALESCE((SELECT json_agg(up) FROM up), '[]'::json) AS up,
     ARRAY(SELECT id FROM down) AS down,
     ARRAY(SELECT id FROM auncles
       UNION ${spousesOf('ARRAY(SELECT id FROM auncles UNION SELECT id FROM up)')}) AS above,
     ARRAY(${spousesOf('ARRAY[$2::uuid]')}) AS spouses`;
}

@Injectable()
export class ElderAnswersService {
  private readonly secret = getMediaHmacSecret();

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly chat: ChatService,
    private readonly privacy: PrivacyEngineService,
    private readonly circles: FamilyCirclesService,
    @Optional() private readonly storage: MediaStorageService = new MediaStorageService(),
  ) {}

  private signAudio(answerId: string, viewerUserId: string, version: number, expires: number): string {
    return createHmac('sha256', this.secret)
      .update(['elder-answer-audio', answerId, viewerUserId, String(version), String(expires)].join(':'))
      .digest('hex');
  }

  private verifyAudioSig(
    answerId: string,
    viewerUserId: string,
    version: number,
    expires: number,
    signature: unknown,
  ): boolean {
    if (
      typeof signature !== 'string' ||
      !/^[a-f0-9]{64}$/.test(signature) ||
      !Number.isFinite(expires) ||
      expires < Math.floor(Date.now() / 1000)
    ) {
      return false;
    }
    const expected = this.signAudio(answerId, viewerUserId, version, expires);
    return timingSafeEqual(Buffer.from(signature, 'hex'), Buffer.from(expected, 'hex'));
  }

  private buildAudioDto(answerId: string, viewerUserId: string, version: number, durationSeconds: number | null): ElderAnswerAudioDto {
    const expires = Math.floor(Date.now() / 1000) + AUDIO_URL_TTL_SECONDS;
    const sig = this.signAudio(answerId, viewerUserId, version, expires);
    return {
      durationSeconds,
      url: `/elder-answers/${answerId}/audio-signed?v=${version}&expires=${expires}&sig=${sig}`,
      expiresAt: new Date(expires * 1000).toISOString(),
    };
  }

  /**
   * True when the person is living and under 18 OR possibly under 18 (missing/year-only/protected/self-reported).
   * Deceased people keep answers that were already shared while they were living adults.
   */
  public isMinorOrPossiblyMinor(person: PersonMinorRow, now: Date = new Date()): boolean {
    if (person.living_status === LivingStatus.DECEASED) return false;
    if (this.privacy.isMinorOrUncertainAge(person, now)) return true;
    const selfDob = parseSelfBirthDate(person.unlinked_profile);
    if (selfDob !== null && isMinor(selfDob, todayInNepal(now)) !== false) return true;
    return false;
  }

  private async assertActiveMember(user: AuthenticatedUser, client: PoolClient): Promise<{ personId: string | null; roles: Role[] }> {
    member(user);
    // The account and its live roles in one statement.
    const account = (
      await client.query<{ person_id: string | null; is_active: boolean; is_suspended: boolean; deleted_at: Date | null; roles: Role[] }>(
        `SELECT person_id, is_active, is_suspended, deleted_at,
           ARRAY(SELECT role::text FROM user_roles WHERE user_id = $1 AND role NOT IN ('GUEST', 'REGISTERED_USER')) AS roles
         FROM user_accounts WHERE id = $1`,
        [user.id],
      )
    ).rows[0];
    if (!account || !account.is_active || account.is_suspended || account.deleted_at || !account.roles.length) {
      throw new ForbiddenException('Verified member access required');
    }
    return { personId: account.person_id, roles: account.roles };
  }

  private async viewerContext(user: AuthenticatedUser, client: PoolClient): Promise<ViewerContext> {
    const active = await this.assertActiveMember(user, client);
    const base: ViewerContext = {
      userId: user.id,
      personId: active.personId ?? undefined,
      roles: active.roles,
      roleAssignments: user.roleAssignments,
      branchIds: user.branchIds,
      isVerifiedMember: true,
    };
    return this.circles.withCircles(base, client);
  }

  private canViewerSeeAnswer(
    row: AnswerCandidateRow,
    viewerId: string,
    viewer: ViewerContext,
    blockedUserIds: ReadonlySet<string>,
  ): boolean {
    if (row.withdrawn_at || row.hidden_at || row.message_deleted_at || row.is_archived) return false;
    if (row.audience === 'PRIVATE') return false;
    if (row.elder_user_id === viewerId) return true;
    if (blockedUserIds.has(row.elder_user_id)) return false;
    if (this.isMinorOrPossiblyMinor(row)) return false;
    const circle = this.privacy.circleOf(viewer, row.elder_person_id);
    if (!circle) return false;
    if (row.audience === 'IMMEDIATE_FAMILY') return circle === 'CLOSE';
    if (row.audience === 'RELATIVES') return circle === 'CLOSE' || circle === 'RELATIVES';
    return false;
  }

  private async loadBlockedUsers(viewerId: string, elderUserIds: readonly string[], client: PoolClient): Promise<Set<string>> {
    if (!elderUserIds.length) return new Set();
    const rows = (
      await client.query<{ other_id: string }>(
        `SELECT CASE WHEN blocker_id = $1 THEN blocked_id ELSE blocker_id END AS other_id
         FROM chat_blocks
         WHERE (blocker_id = $1 AND blocked_id = ANY($2::uuid[]))
            OR (blocked_id = $1 AND blocker_id = ANY($2::uuid[]))`,
        [viewerId, elderUserIds],
      )
    ).rows;
    return new Set(rows.map((r) => r.other_id));
  }

  private toDto(row: AnswerCandidateRow, viewerId: string): ElderAnswerDto {
    const isVoice = row.mime_type === CHAT_AUDIO_MIME_TYPE && Boolean(row.asset_id);
    const isMine = row.elder_user_id === viewerId;
    return {
      id: row.id,
      questionId: row.question_id,
      questionNepali: row.question_nepali,
      questionEnglish: row.question_english,
      elderPersonId: row.elder_person_id,
      elderNameNepali: row.elder_name_ne,
      elderNameEnglish: row.elder_name_en,
      elderName: row.elder_name,
      kind: isVoice ? 'VOICE' : 'TEXT',
      text: isVoice ? null : row.message_text,
      audio: isVoice ? this.buildAudioDto(row.id, viewerId, row.audio_access_version, row.duration_seconds) : null,
      audience: row.audience,
      keptAt: new Date(row.kept_at).toISOString(),
      isMine,
      canManage: isMine,
    };
  }

  private async lockElderPerson(userId: string, client: PoolClient): Promise<PersonMinorRow> {
    const row = (
      await client.query<PersonMinorRow>(
        `SELECT p.id, ${PERSON_SELECT_COLUMNS}, u.unlinked_profile
         FROM user_accounts u
         JOIN persons p ON p.id = u.person_id
         WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
           AND p.is_archived = FALSE
         FOR SHARE OF p`,
        [userId],
      )
    ).rows[0];
    if (!row) {
      throw new ForbiddenException('A linked family profile is required to keep answers');
    }
    return row;
  }

  /**
   * Who "Ask an elder" may go to: living, older relatives with the app whom the viewer may message,
   * grandparents first, then parents, then other older relatives. `others` are the rest of the family a
   * message can reach. `eldest` is true when nobody living in the viewer's circle is older.
   */
  async elders(user: AuthenticatedUser): Promise<ElderChoices> {
    return this.db.reading(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const myId = viewer.personId;
      // Read together: the questions already answered, my line up and down by recorded parent links (with how many
      // steps away), and who married into it.
      const kin = (await client.query<ElderKinRow>(elderKinSql(), [user.id, myId ?? null])).rows[0];
      const answeredQuestionIds = kin.answered;
      const none: ElderChoices = { eldest: false, elders: [], others: [], answeredQuestionIds };
      if (!myId) return none;
      const circle = [...(viewer.circles?.seen.keys() ?? [])].filter((id) => id !== myId);
      const up = new Map(kin.up.map((r) => [r.id, r.depth]));
      const down = new Set(kin.down);
      // Uncles, aunts, great-uncles: the other children of a grandparent or further, and their spouses.
      const above = new Set(kin.above);
      const mySpouses = new Set(kin.spouses);

      const people = (await client.query<ElderCandidateRow>(
        `SELECT p.id, ${PERSON_SELECT_COLUMNS}, u.unlinked_profile, u.id AS user_id,
           (u.id IS NOT NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))
             AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id = $2 AND b.blocked_id = u.id) OR (b.blocker_id = u.id AND b.blocked_id = $2))) AS reachable,
           (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'ne' ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name_ne,
           (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'en' ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name_en
         FROM persons p
         LEFT JOIN user_accounts u ON u.person_id = p.id AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
         WHERE p.id = ANY($1::uuid[]) AND p.is_archived = FALSE`,
        [[...new Set([myId, ...circle, ...up.keys()])], user.id],
      )).rows;
      const me = people.find((p) => p.id === myId);
      if (!me) return none;
      const mine = birthOf(me);
      const living = people.filter((p) => p.id !== myId && p.living_status !== LivingStatus.DECEASED);
      const older = (p: ElderCandidateRow) =>
        !down.has(p.id) && !mySpouses.has(p.id) && (up.has(p.id) || above.has(p.id) || bornBefore(birthOf(p), mine));
      // My own age must allow messaging at all.
      const mayWrite = !this.privacy.isMinorOrUncertainAge(me);
      const reachable = living.filter((p) => mayWrite && circle.includes(p.id) && p.reachable && !this.privacy.isMinorOrUncertainAge(p));
      // 0 grandparents and further, 1 parents, 2 the generation above, 3 born earlier.
      const rank = (p: ElderCandidateRow) => {
        const depth = up.get(p.id);
        return depth !== undefined ? (depth >= 2 ? 0 : 1) : above.has(p.id) ? 2 : 3;
      };
      const name = (p: ElderCandidateRow) => p.name_en ?? p.name_ne ?? '';
      const dto = (p: ElderCandidateRow) => ({ personId: p.id, nameNepali: p.name_ne, nameEnglish: p.name_en });
      const elders = reachable.filter(older)
        .sort((a, b) => rank(a) - rank(b) || (up.get(a.id) ?? 0) - (up.get(b.id) ?? 0) || name(a).localeCompare(name(b)));
      const others = reachable.filter((p) => !older(p)).sort((a, b) => name(a).localeCompare(name(b)));
      return {
        // Only when it can be known: my own birth is recorded and there is family to tell.
        eldest: mine !== null && living.some((p) => circle.includes(p.id)) && !living.some(older),
        elders: elders.slice(0, 30).map(dto),
        others: others.slice(0, 30).map(dto),
        answeredQuestionIds,
      };
    });
  }

  /**
   * The elder (and ONLY the elder) chooses once after sending an answer:
   * - PRIVATE ("No, only for <asker>"): recorded so they are not asked again; never shared.
   * - IMMEDIATE_FAMILY ("Yes, close family"): kept for close family.
   * - RELATIVES ("Yes, whole family"): kept for relatives (capped by profile visibility).
   */
  async decide(answerMessageIdRaw: string, user: AuthenticatedUser, body: unknown) {
    const answerMessageId = uuid(answerMessageIdRaw, 'answer message');
    allowedFields(body, ['audience', 'questionId']);
    const audience = (body as { audience?: unknown }).audience;
    if (audience !== 'PRIVATE' && audience !== 'IMMEDIATE_FAMILY' && audience !== 'RELATIVES') {
      throw new BadRequestException('Choose PRIVATE, IMMEDIATE_FAMILY or RELATIVES');
    }
    // Given for a story nobody asked for: the eldest tells it on this week's question.
    const told = (body as { questionId?: unknown }).questionId;
    const storyQuestionId = told === undefined || told === null ? null : uuid(told, 'question');

    return this.db.transaction(async (client) => {
      await this.assertActiveMember(user, client);

      const answerMsg = (
        await client.query<{
          id: string;
          conversation_id: string;
          sender_id: string;
          reply_to_message_id: string | null;
          deleted_at: Date | null;
        }>(
          'SELECT id, conversation_id, sender_id, reply_to_message_id, deleted_at FROM chat_messages WHERE id = $1 FOR UPDATE',
          [answerMessageId],
        )
      ).rows[0];
      if (!answerMsg || answerMsg.deleted_at) {
        throw new NotFoundException('Answer message not found');
      }

      const conv = await this.chat.access(answerMsg.conversation_id, user, client);
      if (conv.conversation_type !== 'DIRECT') {
        throw new BadRequestException('Only a direct answer to a weekly question can be kept');
      }
      if (answerMsg.sender_id !== user.id) {
        throw new ForbiddenException('Only the elder who answered can choose whether to keep it');
      }
      const questionMsg = storyQuestionId
        ? await this.storyAsAnswer(answerMsg, storyQuestionId, user.id, client)
        : await this.askedQuestion(answerMsg, user.id, client);

      const existing = (
        await client.query<{ id: string; audience: ElderAnswerAudience; kept_at: Date | null }>(
          'SELECT id, audience, kept_at FROM elder_question_answers WHERE answer_message_id = $1 FOR UPDATE',
          [answerMessageId],
        )
      ).rows[0];
      if (existing) {
        if (existing.audience === audience) {
          return {
            id: existing.id,
            audience: existing.audience,
            keptAt: existing.kept_at ? new Date(existing.kept_at).toISOString() : null,
            alreadyDecided: true,
          };
        }
        throw new ConflictException('You already chose whether to keep this answer');
      }

      const elderPerson = await this.lockElderPerson(user.id, client);
      if (audience !== 'PRIVATE' && this.isMinorOrPossiblyMinor(elderPerson)) {
        throw new ForbiddenException({
          errorCode: 'MINOR_NOT_ALLOWED',
          message: 'Answers cannot be kept or shared for anyone under 18 or whose age is not known',
        });
      }

      const inserted = (
        await client.query<{ id: string; audience: ElderAnswerAudience; kept_at: Date | null }>(
          `INSERT INTO elder_question_answers
             (question_id, question_message_id, answer_message_id, conversation_id,
              elder_user_id, elder_person_id, asker_user_id, audience, kept_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, CASE WHEN $8 = 'PRIVATE' THEN NULL ELSE NOW() END)
           RETURNING id, audience, kept_at`,
          [
            questionMsg.question_id,
            questionMsg.id,
            answerMsg.id,
            answerMsg.conversation_id,
            user.id,
            elderPerson.id,
            questionMsg.sender_id,
            audience,
          ],
        )
      ).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'ELDER_ANSWER_DECIDED',
          entityType: 'elder_question_answer',
          entityId: inserted.id,
          actorId: user.id,
          newValue: { audience: inserted.audience },
        },
        client,
      );

      return {
        id: inserted.id,
        audience: inserted.audience,
        keptAt: inserted.kept_at ? new Date(inserted.kept_at).toISOString() : null,
      };
    });
  }

  /** The question this message replies to, asked by someone else. */
  private async askedQuestion(
    answerMsg: { conversation_id: string; reply_to_message_id: string | null },
    userId: string,
    client: PoolClient,
  ): Promise<{ id: string; sender_id: string; question_id: string }> {
    if (!answerMsg.reply_to_message_id) {
      throw new BadRequestException('This message is not a reply to a weekly question');
    }
    const asked = (
      await client.query<{ id: string; conversation_id: string; sender_id: string; question_id: string | null }>(
        'SELECT id, conversation_id, sender_id, question_id FROM chat_messages WHERE id = $1 FOR SHARE',
        [answerMsg.reply_to_message_id],
      )
    ).rows[0];
    if (!asked || asked.conversation_id !== answerMsg.conversation_id || !asked.question_id || asked.sender_id === userId) {
      throw new BadRequestException('Only an answer to a question asked by someone else can be kept');
    }
    return { id: asked.id, sender_id: asked.sender_id, question_id: asked.question_id };
  }

  /** The teller's own words or voice stand as the answer; the person told takes the asker's place. */
  private async storyAsAnswer(
    answerMsg: { id: string; conversation_id: string },
    questionId: string,
    userId: string,
    client: PoolClient,
  ): Promise<{ id: string; sender_id: string; question_id: string }> {
    const fits = (
      await client.query<{ listener: string | null }>(
        `SELECT (SELECT user_id FROM chat_participants WHERE conversation_id = m.conversation_id AND user_id <> $2 LIMIT 1) AS listener
           FROM chat_messages m
          WHERE m.id = $1 AND m.event_id IS NULL AND m.question_id IS NULL
            AND EXISTS(SELECT 1 FROM cultural_weekly_questions q WHERE q.id = $3)
            AND NOT EXISTS(SELECT 1 FROM chat_message_attachments l JOIN media_assets a ON a.id = l.asset_id
                            WHERE l.message_id = m.id AND a.mime_type <> $4)`,
        [answerMsg.id, userId, questionId, CHAT_AUDIO_MIME_TYPE],
      )
    ).rows[0];
    if (!fits?.listener) {
      throw new BadRequestException('Only your own words or voice can be kept as a story');
    }
    return { id: answerMsg.id, sender_id: fits.listener, question_id: questionId };
  }

  /** Only the elder may change the audience of a kept answer, invalidating older audio URLs. */
  async updateAudience(answerIdRaw: string, user: AuthenticatedUser, body: unknown) {
    const answerId = tryUuid(answerIdRaw);
    if (!answerId) throw new NotFoundException('Story not found');
    allowedFields(body, ['audience']);
    const audience = (body as { audience?: unknown }).audience;
    if (audience !== 'IMMEDIATE_FAMILY' && audience !== 'RELATIVES') {
      throw new BadRequestException('Choose IMMEDIATE_FAMILY or RELATIVES');
    }

    return this.db.transaction(async (client) => {
      await this.assertActiveMember(user, client);
      const row = (
        await client.query<{
          id: string;
          elder_user_id: string;
          withdrawn_at: Date | null;
          hidden_at: Date | null;
        }>('SELECT id, elder_user_id, withdrawn_at, hidden_at FROM elder_question_answers WHERE id = $1 FOR UPDATE', [
          answerId,
        ])
      ).rows[0];
      if (!row || row.withdrawn_at || row.hidden_at) {
        throw new NotFoundException('Story not found');
      }
      if (row.elder_user_id !== user.id) {
        throw new ForbiddenException('Only the elder who answered can change who sees it');
      }

      const elderPerson = await this.lockElderPerson(user.id, client);
      if (this.isMinorOrPossiblyMinor(elderPerson)) {
        throw new ForbiddenException({
          errorCode: 'MINOR_NOT_ALLOWED',
          message: 'Answers cannot be kept or shared for anyone under 18 or whose age is not known',
        });
      }

      const updated = (
        await client.query<{ id: string; audience: ElderAnswerAudience; audio_access_version: number }>(
          `UPDATE elder_question_answers
           SET audience = $2, kept_at = COALESCE(kept_at, NOW()),
               audio_access_version = audio_access_version + 1, updated_at = NOW()
           WHERE id = $1
           RETURNING id, audience, audio_access_version`,
          [answerId, audience],
        )
      ).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'ELDER_ANSWER_AUDIENCE_CHANGED',
          entityType: 'elder_question_answer',
          entityId: updated.id,
          actorId: user.id,
          newValue: { audience: updated.audience },
        },
        client,
      );

      return { id: updated.id, audience: updated.audience };
    });
  }

  /** Only the elder may take back a kept answer; old audio URLs stop working immediately. */
  async withdraw(answerIdRaw: string, user: AuthenticatedUser) {
    const answerId = tryUuid(answerIdRaw);
    if (!answerId) throw new NotFoundException('Story not found');

    return this.db.transaction(async (client) => {
      await this.assertActiveMember(user, client);
      const row = (
        await client.query<{ id: string; elder_user_id: string }>(
          'SELECT id, elder_user_id FROM elder_question_answers WHERE id = $1 FOR UPDATE',
          [answerId],
        )
      ).rows[0];
      if (!row) {
        throw new NotFoundException('Story not found');
      }
      if (row.elder_user_id !== user.id) {
        throw new ForbiddenException('Only the elder who answered can take it back');
      }

      await client.query(
        `UPDATE elder_question_answers
         SET audience = 'PRIVATE', withdrawn_at = COALESCE(withdrawn_at, NOW()),
             audio_access_version = audio_access_version + 1, updated_at = NOW()
         WHERE id = $1`,
        [answerId],
      );

      await this.audit.recordAuditIntent(
        {
          action: 'ELDER_ANSWER_WITHDRAWN',
          entityType: 'elder_question_answer',
          entityId: answerId,
          actorId: user.id,
        },
        client,
      );

      return { ok: true };
    });
  }

  private readonly candidateSelect = `
    SELECT
      ea.id, ea.question_id, q.text_nepali AS question_nepali, q.text_english AS question_english,
      ea.answer_message_id, ea.elder_user_id, ea.elder_person_id, ea.asker_user_id,
      ea.audience, ea.audio_access_version, ea.kept_at, ea.withdrawn_at, ea.hidden_at,
      m.message_text, m.deleted_at AS message_deleted_at,
      a.id AS asset_id, a.mime_type,
      (SELECT u.duration_seconds FROM chat_attachment_uploads u WHERE u.asset_id = a.id LIMIT 1) AS duration_seconds,
      ${PERSON_SELECT_COLUMNS},
      eu.unlinked_profile,
      (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id ORDER BY n.is_primary DESC, n.id LIMIT 1) AS elder_name,
      (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'ne' ORDER BY n.is_primary DESC, n.id LIMIT 1) AS elder_name_ne,
      (SELECT n.full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'en' ORDER BY n.is_primary DESC, n.id LIMIT 1) AS elder_name_en
    FROM elder_question_answers ea
    JOIN cultural_weekly_questions q ON q.id = ea.question_id
    JOIN chat_messages m ON m.id = ea.answer_message_id
    JOIN persons p ON p.id = ea.elder_person_id
    JOIN user_accounts eu ON eu.id = ea.elder_user_id
    LEFT JOIN chat_message_attachments link ON link.message_id = m.id
    LEFT JOIN media_assets a ON a.id = link.asset_id
      AND a.bucket = 'private-chat' AND a.quarantine_status = 'CLEAN' AND a.retention_status = 'ACTIVE'`;

  /** Kept answers for one person's "Stories" section. Strangers, blocked people and former members see none. */
  async listForPerson(personIdRaw: string, user: AuthenticatedUser): Promise<{ items: ElderAnswerDto[]; canManage: boolean }> {
    const personId = tryUuid(personIdRaw);
    if (!personId) return { items: [], canManage: false };

    return this.db.transaction(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const rows = (
        await client.query<AnswerCandidateRow>(
          `${this.candidateSelect}
           WHERE ea.elder_person_id = $1
             AND ea.audience <> 'PRIVATE'
             AND ea.withdrawn_at IS NULL
             AND ea.hidden_at IS NULL
             AND m.deleted_at IS NULL
             AND p.is_archived = FALSE
           ORDER BY ea.kept_at DESC, ea.id DESC
           LIMIT 50`,
          [personId],
        )
      ).rows;
      if (!rows.length) return { items: [], canManage: false };

      const blocked = await this.loadBlockedUsers(
        user.id,
        [...new Set(rows.map((r) => r.elder_user_id))],
        client,
      );
      const visible = rows.filter((row) => this.canViewerSeeAnswer(row, user.id, viewer, blocked));
      return {
        items: visible.map((row) => this.toDto(row, user.id)),
        canManage: visible.some((row) => row.elder_user_id === user.id),
      };
    });
  }

  /** At most one kept story card for Home, restricted strictly to what this viewer may see. */
  async forHome(user: AuthenticatedUser): Promise<{ answer: ElderAnswerDto | null }> {
    return this.db.reading(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const candidatePersonIds = [...(viewer.circles?.seen.keys() ?? [])];
      if (!candidatePersonIds.length) return { answer: null };

      const rows = (
        await client.query<AnswerCandidateRow>(
          `${this.candidateSelect}
           WHERE ea.elder_person_id = ANY($1::uuid[])
             AND ea.audience <> 'PRIVATE'
             AND ea.withdrawn_at IS NULL
             AND ea.hidden_at IS NULL
             AND m.deleted_at IS NULL
             AND p.is_archived = FALSE
           ORDER BY ea.kept_at DESC, ea.id DESC
           LIMIT 30`,
          [candidatePersonIds],
        )
      ).rows;
      if (!rows.length) return { answer: null };

      const blocked = await this.loadBlockedUsers(
        user.id,
        [...new Set(rows.map((r) => r.elder_user_id))],
        client,
      );
      const found = rows.find((row) => this.canViewerSeeAnswer(row, user.id, viewer, blocked));
      return { answer: found ? this.toDto(found, user.id) : null };
    });
  }

  /**
   * Kept answers to the questions about the family itself, for "Our roots". On top of who may hear an answer,
   * the elder must be of the viewer's own branch or confirmed gotra: another family's kuldevta is not ours.
   */
  async forTopics(user: AuthenticatedUser): Promise<{ items: (ElderAnswerDto & { topic: string })[] }> {
    return this.db.reading(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const candidatePersonIds = [...(viewer.circles?.seen.keys() ?? [])];
      if (!viewer.personId || !candidatePersonIds.length) return { items: [] };
      const rows = (await client.query<AnswerCandidateRow & { topic: string }>(
        `${this.candidateSelect.replace('SELECT', 'SELECT q.topic,')}
           JOIN persons me ON me.id = $2
           WHERE ea.elder_person_id = ANY($1::uuid[])
             AND q.topic IS NOT NULL
             AND ea.audience <> 'PRIVATE'
             AND ea.withdrawn_at IS NULL
             AND ea.hidden_at IS NULL
             AND m.deleted_at IS NULL
             AND p.is_archived = FALSE
             AND (p.branch_id = me.branch_id OR (lower(btrim(p.gotra)) = lower(btrim(me.gotra))
               AND ${gotraConfirmedSql('p')} AND ${gotraConfirmedSql('me')}))
           ORDER BY ea.kept_at DESC, ea.id DESC LIMIT 50`,
        [candidatePersonIds, viewer.personId],
      )).rows;
      const blocked = await this.loadBlockedUsers(user.id, [...new Set(rows.map((r) => r.elder_user_id))], client);
      return {
        items: rows.filter((row) => this.canViewerSeeAnswer(row, user.id, viewer, blocked))
          .map((row) => ({ ...this.toDto(row, user.id), topic: row.topic })),
      };
    });
  }

  /** Fresh short-lived signed URL for playing one visible kept answer's audio. */
  async getAudioUrl(answerIdRaw: string, user: AuthenticatedUser): Promise<ElderAnswerAudioDto> {
    const answerId = tryUuid(answerIdRaw);
    if (!answerId) throw new NotFoundException('Story audio not available');

    return this.db.transaction(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const row = (
        await client.query<AnswerCandidateRow>(
          `${this.candidateSelect} WHERE ea.id = $1 FOR SHARE OF ea, m`,
          [answerId],
        )
      ).rows[0];
      if (!row || !row.asset_id || row.mime_type !== CHAT_AUDIO_MIME_TYPE) {
        throw new NotFoundException('Story audio not available');
      }
      const blocked = await this.loadBlockedUsers(user.id, [row.elder_user_id], client);
      if (!this.canViewerSeeAnswer(row, user.id, viewer, blocked)) {
        throw new NotFoundException('Story audio not available');
      }
      return this.buildAudioDto(row.id, user.id, row.audio_access_version, row.duration_seconds);
    });
  }

  /** Streams audio bytes after re-checking signature (if signed), version, and current permissions. */
  async downloadAudio(
    answerIdRaw: string,
    user: AuthenticatedUser,
    signed?: { v?: string; expires?: string; sig?: string },
  ): Promise<{ buffer: Buffer; mimeType: string; fileName: string }> {
    const answerId = tryUuid(answerIdRaw);
    if (!answerId) throw new NotFoundException('Story audio not available');

    return this.db.transaction(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const row = (
        await client.query<AnswerCandidateRow>(
          `${this.candidateSelect} WHERE ea.id = $1 FOR SHARE OF ea, m`,
          [answerId],
        )
      ).rows[0];
      if (!row || !row.asset_id || row.mime_type !== CHAT_AUDIO_MIME_TYPE) {
        throw new NotFoundException('Story audio not available');
      }
      if (signed) {
        const version = Number(signed.v);
        const expires = Number(signed.expires);
        if (
          !Number.isInteger(version) ||
          version !== row.audio_access_version ||
          !this.verifyAudioSig(row.id, user.id, version, expires, signed.sig)
        ) {
          throw new NotFoundException('Story audio not available');
        }
      }
      const blocked = await this.loadBlockedUsers(user.id, [row.elder_user_id], client);
      if (!this.canViewerSeeAnswer(row, user.id, viewer, blocked)) {
        throw new NotFoundException('Story audio not available');
      }
      const asset = (
        await client.query<AssetRow>(
          `SELECT id, bucket, file_name, storage_key, storage_path, mime_type, byte_size, sha256_checksum,
                  quarantine_status, retention_status
           FROM media_assets
           WHERE id = $1 AND bucket = 'private-chat' AND quarantine_status = 'CLEAN' AND retention_status = 'ACTIVE'
           FOR SHARE`,
          [row.asset_id],
        )
      ).rows[0];
      if (!asset) throw new NotFoundException('Story audio not available');
      const buffer = await this.storage.read(asset, CHAT_AUDIO_MAX_BYTES);
      return { buffer, mimeType: asset.mime_type, fileName: asset.file_name };
    });
  }

  /** Reports a visible kept answer through the existing chat_message_reports table. */
  async report(answerIdRaw: string, user: AuthenticatedUser, body: unknown) {
    const answerId = tryUuid(answerIdRaw);
    if (!answerId) throw new NotFoundException('Story not found');
    allowedFields(body, ['reason']);
    const reason = textField((body as { reason?: unknown }).reason, 'Report reason', 1000);

    return this.db.transaction(async (client) => {
      const viewer = await this.viewerContext(user, client);
      const row = (
        await client.query<AnswerCandidateRow>(
          `${this.candidateSelect} WHERE ea.id = $1 FOR SHARE OF ea, m`,
          [answerId],
        )
      ).rows[0];
      if (!row) throw new NotFoundException('Story not found');
      const blocked = await this.loadBlockedUsers(user.id, [row.elder_user_id], client);
      if (!this.canViewerSeeAnswer(row, user.id, viewer, blocked)) {
        throw new NotFoundException('Story not found');
      }
      if (row.elder_user_id === user.id) {
        throw new BadRequestException('You can take your own story back instead of reporting it');
      }
      await assertReportQuota(client, user.id);
      const report = (
        await client.query<{ id: string; status: string }>(
          `INSERT INTO chat_message_reports (message_id, reporter_id, reason)
           VALUES ($1, $2, $3)
           ON CONFLICT (message_id, reporter_id) DO NOTHING
           RETURNING id, status`,
          [row.answer_message_id, user.id, reason],
        )
      ).rows[0];
      if (!report) return { alreadyReported: true };
      await this.audit.recordAuditIntent(
        { action: 'CHAT_MESSAGE_REPORTED', entityType: 'chat_report', entityId: report.id, actorId: user.id },
        client,
      );
      return { ...report, alreadyReported: false };
    });
  }
}
