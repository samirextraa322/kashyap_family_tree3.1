import { dayGuestSql } from '../../common/family/event-day-guest';
import { familySqlScopeEnabled } from '../../common/family/request-place';
import { HttpException, HttpStatus, Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { branchHidden } from '../../database/repositories/branch-wall';

/**
 * R1-1 self-service export (doc 19 §3, "Access / export").
 *
 * Only the requesting member's own data: their account contact, their claimed Person's
 * facts and names, claims they filed, their RSVPs, messages they sent, posts and comments
 * they wrote, media they uploaded (metadata), and their preferences.
 *
 * Never included: other members' identities (no reviewer, creator or participant ids),
 * other people's messages, reviewer notes, storage keys, tokens, sessions or OTP data.
 * The audit row records counts only.
 */
export const DATA_EXPORT_RATE_LIMIT_MINUTES = 10;
export const DATA_EXPORT_SECTION_CAP = 20000;
export const DATA_EXPORT_AUDIT_ACTION = 'ACCOUNT_DATA_EXPORTED';

type Row = Record<string, unknown>;

export interface AccountDataExport {
  families?: Array<{[section:string]:unknown;familyId:string; membershipStatus:string; person:Row|null; personNames:Row[]; communityPosts:Row[]; communityComments:Row[]; rsvps:Row[]; messages:Row[]}>;
  format: 'kashyap-account-export';
  version: 1 | 2;
  generatedAt: string;
  account: Row | null;
  person: Row | null;
  personNames: Row[];
  claims: Row[];
  rsvps: Row[];
  messages: Row[];
  communityPosts: Row[];
  communityComments: Row[];
  familyTexts: Row[];
  mediaUploads: Row[];
  unplacedMemberships: Row[];
  relationPathDrafts: Row[];
  distantJoins: Row[];
  familyCodeJoinRequests: Row[];
  aloneDecisions: Row[];
  reports: Row[];
  /** DAYS-116: the member's answers to the days of events, and the lists they saved for their family. */
  eventDayAnswers?: Row[];
  eventTemplates?: Row[];
  notificationPreferences: Row | null;
  truncated: string[];
  notes: string[];
}

const exportRateLimited = () => new HttpException(
  { statusCode: 429, code: 'DATA_EXPORT_RATE_LIMITED', errorCode: 'DATA_EXPORT_RATE_LIMITED',
    message: 'An export was prepared recently. Please try again in a few minutes.' },
  HttpStatus.TOO_MANY_REQUESTS,
);

@Injectable()
export class ProfileExportService {
  constructor(
    private readonly db: DatabaseService,
    private readonly auditOutboxRepo: AuditOutboxRepository,
  ) {}

  async exportAccount(userId: string, now: Date = new Date()): Promise<AccountDataExport> {
    // One export per account at a time: the limit below only counts exports that have finished. Holding the
    // lock (and not waiting for it) stops parallel requests from all passing the check together.
    return this.db.transaction(async (tx) => {
      const free = (await tx.query<{ free: boolean }>(
        'SELECT pg_try_advisory_xact_lock(hashtextextended($1, 0)) AS free', [`data-export:${userId}`])).rows[0]?.free;
      if (!free) throw exportRateLimited();
      return this.buildExport(userId, now, tx);
    });
  }

  private async buildExport(userId: string, now: Date, tx: PoolClient): Promise<AccountDataExport> {
    const recent = await tx.query(
      `SELECT 1 FROM audit_outbox WHERE action = $1 AND entity_id = $2
         AND created_at > $3::timestamptz - make_interval(mins => $4) LIMIT 1`,
      [DATA_EXPORT_AUDIT_ACTION, userId, now.toISOString(), DATA_EXPORT_RATE_LIMIT_MINUTES],
    );
    if (recent.rows.length) throw exportRateLimited();

    if (familySqlScopeEnabled()) return this.buildSeveralExport(userId,now,tx);

    const cap = DATA_EXPORT_SECTION_CAP;
    const truncated: string[] = [];
    const capped = (name: string, rows: Row[]): Row[] => {
      if (rows.length > cap) { truncated.push(name); return rows.slice(0, cap); }
      return rows;
    };

    const account = (await this.db.query(
      `SELECT a.id, a.phone_number AS "phoneNumber", e.email, e.verified_at AS "emailVerifiedAt",
              a.preferred_language AS "preferredLanguage", a.consent_given AS "consentGiven",
              a.consent_version AS "consentVersion", a.consent_timestamp AS "consentTimestamp",
              a.created_at AS "createdAt"
         FROM user_accounts a LEFT JOIN account_email_identities e ON e.user_id = a.id
        WHERE a.id = $1`, [userId])).rows[0] ?? null;

    const person = (await this.db.query(
      `SELECT p.id, p.gender, p.living_status AS "livingStatus", p.generation,
              p.birth_year_bs AS "birthYearBs", p.birth_date_bs AS "birthDateBs",
              p.birth_date_ad::text AS "birthDateAd", p.birth_place AS "birthPlace",
              p.gotra, p.kuldevata, p.mool_ghar AS "moolGhar", p.current_address AS "currentAddress",
              p.occupation, p.education, p.biography,
              p.phone_visibility AS "phoneVisibility", p.address_visibility AS "addressVisibility",
              p.dob_visibility AS "dobVisibility", p.created_at AS "createdAt", p.updated_at AS "updatedAt"
         FROM persons p JOIN user_accounts a ON a.person_id = p.id
        WHERE a.id = $1 AND p.claimed_user_id = $1`, [userId])).rows[0] ?? null;

    const personNames = person ? (await this.db.query(
      `SELECT language, first_name AS "firstName", middle_name AS "middleName", last_name AS "lastName",
              full_name AS "fullName", is_primary AS "isPrimary"
         FROM person_names WHERE person_id = $1 ORDER BY is_primary DESC, created_at`, [person.id])).rows : [];

    const claims = (await this.db.query(
      `SELECT id, target_person_id AS "targetPersonId", status,
              relationship_description AS "relationshipDescription",
              known_family_members AS "knownFamilyMembers", statement_of_truth AS "statementOfTruth",
              created_at AS "createdAt", reviewed_at AS "decidedAt"
         FROM profile_claims WHERE claimant_user_id = $1 ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    // The member's own answer is theirs to take; the event is not, once its host is behind a private branch.
    const hidden = await branchHidden(this.db, userId);
    const behind = hidden.accounts;
    const hiddenPersons = new Set(hidden.persons);
    const rsvps = (await this.db.query(
      `SELECT i.event_id AS "eventId",
              CASE WHEN e.host_user_id = ANY($3::uuid[]) THEN NULL ELSE e.title END AS "eventTitle",
              CASE WHEN e.host_user_id = ANY($3::uuid[]) THEN NULL ELSE e.starts_at END AS "eventStartsAt",
              i.rsvp_status AS "rsvpStatus", i.notes, i.updated_at AS "updatedAt"
         FROM event_invitations i JOIN calendar_events e ON e.id = i.event_id JOIN user_accounts u ON u.id = i.invited_user_id
        WHERE i.invited_user_id = $1 AND i.revoked_at IS NULL
          -- Invited to none of an event's days is not yet told of it.
          AND (NOT e.has_days OR e.host_user_id = u.id
            OR EXISTS(SELECT 1 FROM event_days own WHERE own.event_id = e.id AND ${dayGuestSql('own', 'u')}))
        ORDER BY i.updated_at LIMIT $2`, [userId, cap + 1, behind])).rows;

    // Days they are a guest of, by name, with their own answer; no other day of the event is spoken of.
    const eventDayAnswers = (await this.db.query(
      `SELECT d.event_id AS "eventId", d.name_nepali AS "nameNepali", d.name_english AS "nameEnglish",
              d.date_ad::text AS date, d.date_bs AS "solarDate", a.response, a.party_size AS "partySize", a.responded_at AS "respondedAt"
         FROM event_invitations i JOIN calendar_events e ON e.id = i.event_id JOIN user_accounts u ON u.id = i.invited_user_id
         JOIN event_days d ON d.event_id = e.id AND d.cancelled_at IS NULL AND ${dayGuestSql('d', 'u')}
         LEFT JOIN event_day_answers a ON a.day_id = d.id AND a.invitation_id = i.id
        WHERE i.invited_user_id = $1 AND i.revoked_at IS NULL AND NOT e.host_user_id = ANY($3::uuid[])
        ORDER BY d.event_id, d.position LIMIT $2`, [userId, cap + 1, behind])).rows;
    const eventTemplates = (await this.db.query(this.templatesSql(), [userId, cap + 1])).rows;

    const messages = (await this.db.query(
      `SELECT id, conversation_id AS "conversationId", message_text AS "text", event_id AS "eventId",
              created_at AS "createdAt"
         FROM chat_messages WHERE sender_id = $1 AND deleted_at IS NULL
        ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    const communityPosts = (await this.db.query(
      `SELECT id, title, content, category, status, created_at AS "createdAt", updated_at AS "updatedAt"
         FROM community_posts WHERE author_user_id = $1 AND deleted_at IS NULL
        ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    const communityComments = (await this.db.query(
      `SELECT id, post_id AS "postId", content, created_at AS "createdAt"
         FROM community_comments WHERE author_user_id = $1 AND deleted_at IS NULL
        ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    const familyTexts = (await this.db.query(
      `SELECT d.family_topic AS topic, r.state, r.content_nepali AS text, r.told_by AS "toldBy", r.created_at AS "createdAt"
         FROM cultural_revisions r JOIN cultural_documents d ON d.id = r.document_id AND d.family_topic IS NOT NULL
        WHERE r.author_id = $1 ORDER BY r.created_at LIMIT $2`, [userId, cap + 1])).rows;

    const mediaUploads = (await this.db.query(
      `SELECT id, file_name AS "fileName", mime_type AS "mimeType", byte_size AS "byteSize",
              created_at AS "createdAt"
         FROM media_assets WHERE uploader_user_id = $1 ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    const unplacedMemberships = (await this.db.query(
      `SELECT id, family_id AS "familyId", status, note, created_at AS "createdAt", ended_at AS "endedAt"
         FROM unplaced_memberships WHERE account_id = $1 ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    const relationPathDrafts = (await this.db.query(
      `SELECT id, family_id AS "familyId", target_name AS "targetName", steps, status,
              created_at AS "createdAt", updated_at AS "updatedAt"
         FROM relation_path_drafts WHERE author_user_id = $1 ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows
      .filter((row) => !Array.isArray(row.steps) || !row.steps.some((step: unknown) =>
        Boolean(step && typeof step === 'object' && typeof (step as { personId?: unknown }).personId === 'string'
          && hiddenPersons.has((step as { personId: string }).personId))));

    const distantJoins = (await this.db.query(
      `SELECT id, family_id AS "familyId", way, status, created_at AS "createdAt",
              opened_at AS "openedAt", second_decided_at AS "decidedAt"
         FROM distant_relative_joins WHERE opened_by = $1 ORDER BY created_at LIMIT $2`, [userId, cap + 1])).rows;

    const familyCodeJoinRequests = (await this.db.query(
      `SELECT id, family_id AS "familyId", kind, status, relation_to_relative AS "relationToRelative",
              proposed_name AS "proposedName", proposed_name_language AS "proposedNameLanguage",
              note, decision_reason AS "decisionReason", first_approval_at AS "firstApprovalAt",
              created_at AS "createdAt", decided_at AS "decidedAt", ended_at AS "endedAt"
         FROM family_code_join_requests WHERE account_id = $1 ORDER BY created_at LIMIT $2`,
      [userId, cap + 1],
    )).rows;
    // Only the applicant's decision metadata. No admin, other person, or cleanup snapshot ids.
    const aloneDecisions = (await this.db.query(
      `SELECT id, decided_at AS "decidedAt", undone_at AS "undoneAt"
         FROM sole_admin_decisions WHERE account_id = $1 ORDER BY decided_at, id LIMIT $2`, [userId, cap + 1])).rows;

    const notificationPreferences = (await this.db.query(
      `SELECT push_enabled AS "pushEnabled", sms_enabled AS "smsEnabled",
              family_events_enabled AS "familyEventsEnabled", community_posts_enabled AS "communityPostsEnabled"
         FROM notification_preferences WHERE user_id = $1`, [userId])).rows[0] ?? null;

    const reports = capped('reports', await this.ownReports(tx, userId));
    const result: AccountDataExport = {
      format: 'kashyap-account-export',
      version: 1,
      generatedAt: now.toISOString(),
      account,
      person,
      personNames,
      claims: capped('claims', claims),
      rsvps: capped('rsvps', rsvps),
      messages: capped('messages', messages),
      communityPosts: capped('communityPosts', communityPosts),
      communityComments: capped('communityComments', communityComments),
      familyTexts: capped('familyTexts', familyTexts),
      mediaUploads: capped('mediaUploads', mediaUploads),
      unplacedMemberships: capped('unplacedMemberships', unplacedMemberships),
      relationPathDrafts: capped('relationPathDrafts', relationPathDrafts),
      distantJoins: capped('distantJoins', distantJoins),
      familyCodeJoinRequests: capped('familyCodeJoinRequests', familyCodeJoinRequests),
      aloneDecisions: capped('aloneDecisions', aloneDecisions),
      notificationPreferences,
      reports,
      ...(eventDayAnswers.length ? { eventDayAnswers: capped('eventDayAnswers', eventDayAnswers) } : {}),
      ...(eventTemplates.length ? { eventTemplates: capped('eventTemplates', eventTemplates) } : {}),
      truncated,
      notes: [
        'Contains only data about you or written by you. Other members\' details are not included.',
        'Media files are listed by name; download them from the app while signed in.',
        'Family-tree records you did not write are kept under the family genealogy policy; ask an administrator to correct them.',
      ],
    };

    await this.auditOutboxRepo.recordAuditIntent({
      action: DATA_EXPORT_AUDIT_ACTION, entityType: 'USER_ACCOUNT', entityId: userId,
      actorId: userId, actorRole: 'MEMBER', oldValue: {},
      newValue: {
        hasPerson: person !== null,
        counts: {
          claims: result.claims.length, rsvps: result.rsvps.length, messages: result.messages.length,
          communityPosts: result.communityPosts.length, communityComments: result.communityComments.length,
          familyTexts: result.familyTexts.length, mediaUploads: result.mediaUploads.length,
          unplacedMemberships: result.unplacedMemberships.length,
          relationPathDrafts: result.relationPathDrafts.length,
          distantJoins: result.distantJoins.length,
          familyCodeJoinRequests: result.familyCodeJoinRequests.length,
          aloneDecisions: result.aloneDecisions.length,
          reports: result.reports.length,
        },
        truncated,
      },
    }, tx);
    return result;
  }
  /** Account-only route: never borrows the selected family's identity or reads relatives' fields. */
  private async buildSeveralExport(userId:string,now:Date,tx:PoolClient):Promise<AccountDataExport> {
    const account=(await tx.query(`SELECT a.id,a.preferred_language AS "preferredLanguage",e.email,
      a.phone_number AS "phoneNumber",a.unlinked_profile AS "personalProfile",a.privacy_settings AS "privacySettings",a.created_at AS "createdAt" FROM user_accounts a
      LEFT JOIN account_email_identities e ON e.user_id=a.id WHERE a.id=$1 FOR SHARE OF a`,[userId])).rows[0]??null;
    const places=(await tx.query<{family_id:string;status:string;person_id:string|null}>(
      `SELECT own.family_id,COALESCE(m.status,'REQUESTED') AS status,m.person_id FROM (
        SELECT family_id FROM family_memberships WHERE account_id=$1
        UNION SELECT family_id FROM unplaced_memberships WHERE account_id=$1
        UNION SELECT family_id FROM family_code_join_requests WHERE account_id=$1
        UNION SELECT family_id FROM distant_relative_joins WHERE opened_by=$1
        UNION SELECT family_id FROM relation_path_drafts WHERE author_user_id=$1
        UNION SELECT family_id FROM community_posts WHERE author_user_id=$1
      ) own LEFT JOIN family_memberships m ON m.family_id=own.family_id AND m.account_id=$1 ORDER BY own.family_id`,[userId])).rows;
    const truncated:string[]=[];
    const rows=async(section:string,sql:string,params:unknown[]):Promise<Row[]>=>{
      const found=(await tx.query(sql,params)).rows;
      if(found.length>DATA_EXPORT_SECTION_CAP)truncated.push(section);
      return found.slice(0,DATA_EXPORT_SECTION_CAP);
    };
    const families:NonNullable<AccountDataExport['families']>=[];
    for(const place of places){
      const familyId=place.family_id,active=place.status==='ACTIVE';
      const person=active?(await tx.query(`SELECT id,gender,living_status AS "livingStatus",birth_date_ad::text AS "birthDateAd",
        birth_date_bs AS "birthDateBs",birth_place AS "birthPlace",biography,occupation,education,
        phone_visibility AS "phoneVisibility",address_visibility AS "addressVisibility",dob_visibility AS "dobVisibility"
        FROM persons WHERE id=$1 AND family_id=$2 AND claimed_user_id=$3`,[place.person_id,familyId,userId])).rows[0]??null:null;
      const personNames=person?(await tx.query(`SELECT language,full_name AS "fullName",is_primary AS "isPrimary"
        FROM person_names WHERE person_id=$1 ORDER BY id`,[person.id])).rows:[];
      const params=[userId,familyId,DATA_EXPORT_SECTION_CAP+1];
      const communityPosts=await rows(familyId+':posts',`SELECT id,title,content,category,status FROM community_posts
        WHERE author_user_id=$1 AND family_id=$2 AND deleted_at IS NULL ORDER BY id LIMIT $3`,params);
      const communityComments=await rows(familyId+':comments',`SELECT c.id,c.content,c.post_id AS "postId" FROM community_comments c
        JOIN community_posts p ON p.id=c.post_id WHERE c.author_user_id=$1 AND p.family_id=$2 AND c.deleted_at IS NULL ORDER BY c.id LIMIT $3`,params);
      // An answer belongs to the account; event names and dates belong to the host and are omitted.
      const rsvps=await rows(familyId+':rsvps',`SELECT i.event_id AS "eventId",i.rsvp_status AS "rsvpStatus",i.notes
        FROM event_invitations i JOIN calendar_events e ON e.id=i.event_id
        WHERE i.invited_user_id=$1 AND e.family_id=$2 ORDER BY i.id LIMIT $3`,params);
      const messages=await rows(familyId+':messages',`SELECT m.id,m.message_text AS text,m.conversation_id AS "conversationId"
        FROM chat_messages m JOIN chat_conversations c ON c.id=m.conversation_id
        WHERE m.sender_id=$1 AND c.family_id=$2 AND m.deleted_at IS NULL ORDER BY m.id LIMIT $3`,params);
      const claims=await rows(familyId+':claims',`SELECT c.id,c.status,c.relationship_description AS "relationshipDescription",
        c.statement_of_truth AS "statementOfTruth",c.created_at AS "createdAt" FROM profile_claims c JOIN persons p ON p.id=c.target_person_id
        WHERE c.claimant_user_id=$1 AND p.family_id=$2 ORDER BY c.id LIMIT $3`,params);
      const familyTexts=await rows(familyId+':familyTexts',`SELECT d.family_topic AS topic,r.state,r.content_nepali AS text,r.told_by AS "toldBy"
        FROM cultural_revisions r JOIN cultural_documents d ON d.id=r.document_id WHERE r.author_id=$1 AND d.family_id=$2
        AND d.family_topic IS NOT NULL ORDER BY r.created_at LIMIT $3`,params);
      const unplacedMemberships=await rows(familyId+':unplacedMemberships',`SELECT id,status,note,created_at AS "createdAt",ended_at AS "endedAt"
        FROM unplaced_memberships WHERE account_id=$1 AND family_id=$2 ORDER BY id LIMIT $3`,params);
      const relationPathDrafts=await rows(familyId+':relationPathDrafts',`SELECT id,target_name AS "targetName",status,created_at AS "createdAt"
        FROM relation_path_drafts WHERE author_user_id=$1 AND family_id=$2 ORDER BY id LIMIT $3`,params);
      const distantJoins=await rows(familyId+':distantJoins',`SELECT id,way,status,created_at AS "createdAt" FROM distant_relative_joins
        WHERE opened_by=$1 AND family_id=$2 ORDER BY id LIMIT $3`,params);
      const familyCodeJoinRequests=await rows(familyId+':familyCodeJoinRequests',`SELECT id,kind,status,note,relation_to_relative AS "relationToRelative",proposed_name_language AS "proposedNameLanguage",proposed_name AS "proposedName",
        created_at AS "createdAt" FROM family_code_join_requests WHERE account_id=$1 AND family_id=$2 ORDER BY id LIMIT $3`,params);
      const aloneDecisions=await rows(familyId+':aloneDecisions',`SELECT id,decided_at AS "decidedAt",undone_at AS "undoneAt" FROM sole_admin_decisions
        WHERE account_id=$1 AND family_id=$2 ORDER BY id LIMIT $3`,params);
      families.push({familyId,membershipStatus:place.status,person,personNames,communityPosts,communityComments,rsvps,messages,
        claims,familyTexts,unplacedMemberships,relationPathDrafts,distantJoins,familyCodeJoinRequests,aloneDecisions});
    }
    const messages=await rows('personalMessages',`SELECT m.id,m.message_text AS text,m.conversation_id AS "conversationId"
      FROM chat_messages m JOIN chat_conversations c ON c.id=m.conversation_id WHERE m.sender_id=$1 AND c.family_id IS NULL
      AND c.conversation_type='DIRECT' AND m.deleted_at IS NULL ORDER BY m.id LIMIT $2`,[userId,DATA_EXPORT_SECTION_CAP+1]);
    const mediaUploads=await rows('mediaUploads',`SELECT id,file_name AS "fileName",mime_type AS "mimeType",byte_size AS "byteSize"
      FROM media_assets WHERE uploader_user_id=$1 ORDER BY id LIMIT $2`,[userId,DATA_EXPORT_SECTION_CAP+1]);
    const notificationPreferences=(await tx.query(`SELECT push_enabled AS "pushEnabled",sms_enabled AS "smsEnabled"
      FROM notification_preferences WHERE user_id=$1`,[userId])).rows[0]??null;
    const reports=await rows('reports',this.reportsSql(),[userId,DATA_EXPORT_SECTION_CAP+1]);
    // The member's own answers only: the names and dates of days belong to the host and are left out.
    const eventDayAnswers=await rows('eventDayAnswers',`SELECT d.event_id AS "eventId",d.id AS "dayId",a.response,a.party_size AS "partySize",a.responded_at AS "respondedAt"
      FROM event_invitations i JOIN event_day_answers a ON a.invitation_id=i.id JOIN event_days d ON d.id=a.day_id
      WHERE i.invited_user_id=$1 ORDER BY d.event_id,d.position LIMIT $2`,[userId,DATA_EXPORT_SECTION_CAP+1]);
    const eventTemplates=await rows('eventTemplates',this.templatesSql(),[userId,DATA_EXPORT_SECTION_CAP+1]);
    const result:AccountDataExport={format:'kashyap-account-export',version:2,generatedAt:now.toISOString(),account,families,
      person:null,personNames:[],claims:[],rsvps:[],messages,...(eventDayAnswers.length?{eventDayAnswers}:{}),...(eventTemplates.length?{eventTemplates}:{}),communityPosts:[],communityComments:[],familyTexts:[],mediaUploads,
      unplacedMemberships:[],relationPathDrafts:[],distantJoins:[],familyCodeJoinRequests:[],aloneDecisions:[],notificationPreferences,reports,truncated,
      notes:['Family records are grouped by source. Only your own records and writing are included; event details and other people are omitted.']};
    await this.auditOutboxRepo.recordAuditIntent({action:DATA_EXPORT_AUDIT_ACTION,entityType:'USER_ACCOUNT',entityId:userId,
      actorId:userId,actorRole:'MEMBER',newValue:{familyCount:families.length,truncated}},tx);
    return result;
  }

  private templatesSql(): string {
    return `SELECT id, name, days, created_at AS "createdAt" FROM event_day_templates WHERE saved_by=$1 ORDER BY created_at, id LIMIT $2`;
  }

  // Account-scoped even after family access ends. No target identity or moderator text.
  private reportsSql(): string {
    return `SELECT * FROM (
      SELECT id::text, 'CHAT' AS kind, reason AS text, status, created_at AS "createdAt"
        FROM chat_message_reports WHERE reporter_id=$1
      UNION ALL SELECT id::text,'POST',reason,status,created_at FROM community_reports WHERE reporter_user_id=$1
      UNION ALL SELECT sequence::text,'COMMENT',reason,status,created_at FROM community_comment_reports WHERE reporter_user_id=$1
      UNION ALL SELECT id::text,'EVENT',reason,status,created_at FROM content_reports WHERE reporter_user_id=$1
      UNION ALL SELECT id::text,'CLAIM',reason,status,created_at FROM claim_disputes WHERE disputant_user_id=$1
      UNION ALL SELECT id::text,'DUPLICATE',report_note,status,reported_at FROM duplicate_candidates WHERE reported_by=$1
    ) own_reports ORDER BY "createdAt",kind,id LIMIT $2`;
  }

  private async ownReports(tx: PoolClient, userId: string): Promise<Row[]> {
    return (await tx.query(this.reportsSql(), [userId, DATA_EXPORT_SECTION_CAP + 1])).rows;
  }

}
