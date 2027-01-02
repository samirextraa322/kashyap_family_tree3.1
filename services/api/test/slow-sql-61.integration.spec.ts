import { SeveralBackfillService } from '../src/database/several-backfill.service';
import { completeSeveralBackfills } from './helpers/family-fixture';
import { Role } from '@kashyap/contracts';
import type { AuthenticatedUser } from '../src/modules/auth';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { calendarPageSql } from '../src/modules/calendar/calendar-page';
import { expectCalendarListParity } from './helpers/calendar-list-parity';
import { randomUUID } from 'crypto';
import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
import { DatabaseService } from '../src/database/database.service';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { NotificationInboxService, notificationVisibleSql } from '../src/modules/notifications/notification-inbox.service';
import { broadcastEligibility } from '../src/modules/notifications/broadcast-eligibility';
import { communityNoticeEligibility } from '../src/modules/community/community-notice-eligibility';
import { birthdayNoticePersonId } from '../src/modules/calendar/birthday-eligibility';
import { calendarNoticeEligibility, eventListVisibility, eventManageability, recurrenceVisibility } from '../src/modules/calendar/calendar-eligibility';
import { accountFamiliesSql } from '../src/database/repositories/families';
import { liveFamilyCodeWaitingSql } from '../src/database/repositories/family-code-waiting';
import { accountPersonSql, familySqlScopeEnabled, runFamilyRequest, selectedFamilySql, setRequestPlace } from '../src/common/family/request-place';
import { chatFamilySql } from '../src/modules/chat/chat-family';
import { FAMILY_NOTICES } from '../src/database/repositories/family-notices';
import { POST_ANSWERED_ACTION, postAnswers } from '../src/modules/community/community-notice-eligibility';
import { remembranceNoticeStillValid } from '../src/modules/calendar/shraddha-eligibility';
import { eligibleDirectConversationIds } from '../src/modules/chat/direct-chat-safety';
import { branchHidden } from '../src/database/repositories/branch-wall';
import { FamilyCirclesService } from '../src/modules/genealogy';
import { inboxEventDetails } from '../src/modules/notifications/inbox-event-details';
import { eventNoticeDetails } from '../src/modules/calendar';
import { memberNames } from '../src/common/names/member-names';
import { countQueries } from './helpers/count-database-queries';
import * as request from 'supertest';
import { JwtService } from '@nestjs/jwt';
import { Pool } from 'pg';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { requestQueryBudget } from '../src/database/request-query-budget';
import { tripProbe } from './support/trip-probe';

interface ExplainTimes {
  planningMs: number;
  executionMs: number;
  totalMs: number;
  sharedHit: number;
}

async function explain(db: DatabaseService, sql: string, params: unknown[] = []): Promise<ExplainTimes> {
  const res = await db.query<{ 'QUERY PLAN': string }>(`EXPLAIN (ANALYZE, BUFFERS, SETTINGS) ${sql}`, params);
  const lines = res.rows.map((r) => r['QUERY PLAN']);
  const planLine = lines.find((l) => l.startsWith('Planning Time:'));
  const execLine = lines.find((l) => l.startsWith('Execution Time:'));
  const planningMs = planLine ? parseFloat(planLine.replace('Planning Time: ', '').replace(' ms', '')) : 0;
  const executionMs = execLine ? parseFloat(execLine.replace('Execution Time: ', '').replace(' ms', '')) : 0;
  const bufLine = lines.find((l) => l.includes('Buffers: shared')) ?? '';
  const hitMatch = /hit=(\d+)/.exec(bufLine);
  return {
    planningMs,
    executionMs,
    totalMs: planningMs + executionMs,
    sharedHit: hitMatch ? Number(hitMatch[1]) : 0,
  };
}

/** Exact pre-SLOW-SQL-61 inbox page SQL for byte-for-byte parity & relative timing comparisons. */
function oldPageSql(): string {
  return `SELECT n.id,n.outbox_id,${familySqlScopeEnabled() ? `n.family_id,(SELECT COALESCE(f.name_english,f.name_nepali) FROM families f WHERE f.id=n.family_id) AS family_name,` : ''}n.category,n.action,n.message,n.destination,n.created_at,n.read_at,
    CASE WHEN n.category='BROADCAST' AND n.action='NOTIFICATION_BROADCAST_CREATED' THEN (
      SELECT b.id FROM audit_outbox o JOIN notification_broadcasts b ON b.id::text=o.entity_id
      JOIN notification_broadcast_recipients r ON r.broadcast_id=b.id AND r.user_id=n.recipient_user_id
      WHERE o.id=n.outbox_id AND o.action='NOTIFICATION_BROADCAST_CREATED' AND o.entity_type='NOTIFICATION_BROADCAST'
        AND ${broadcastEligibility()}
    ) END AS broadcast_id,
    CASE WHEN n.category='BIRTHDAY' THEN ${birthdayNoticePersonId('n.outbox_id', 'n.recipient_user_id')} END AS birthday_person_id,
    CASE WHEN n.category='REMEMBRANCE' THEN (SELECT sr.person_id FROM shraddha_notice_recipients sr
      WHERE sr.outbox_id=n.outbox_id AND sr.user_id=n.recipient_user_id) END AS remembrance_person_id,
    ev.calendar_event_id,
    ev.rsvp_actor_id,
    ev.rsvp_response,
    ev.event_actor_id,
    CASE WHEN n.category='EVENT' THEN ev.calendar_event_title
    WHEN n.action='COMMUNITY_POST_MODERATED' THEN (
      SELECT p.title FROM audit_outbox o JOIN community_posts p ON p.id::text=o.entity_id
      JOIN user_accounts u ON u.id=n.recipient_user_id
      WHERE o.id=n.outbox_id AND ${communityNoticeEligibility()}
    ) END AS subject,
    n.chat_conversation_id,n.chat_sender_id,n.chat_unread,
    (SELECT json_build_object('type',c.conversation_type,'title',c.title) FROM chat_conversations c
      WHERE c.id=n.chat_conversation_id) AS chat
    FROM (
      SELECT n.*,m.conversation_id AS chat_conversation_id,m.sender_id AS chat_sender_id,
        (count(*) FILTER (WHERE n.read_at IS NULL) OVER (PARTITION BY COALESCE(m.conversation_id,n.id)))::int AS chat_unread,
        row_number() OVER (PARTITION BY COALESCE(m.conversation_id,n.id) ORDER BY n.created_at DESC,n.id DESC) AS line
      FROM notification_inbox n LEFT JOIN chat_messages m ON n.category='CHAT' AND m.id=n.chat_message_id
      WHERE n.recipient_user_id=$1 AND ${notificationVisibleSql('$5', '$6', '$7')}
    ) n JOIN user_accounts u ON u.id=n.recipient_user_id
    LEFT JOIN LATERAL (
      SELECT e.id AS calendar_event_id,
             e.title AS calendar_event_title,
             CASE WHEN n.action='CALENDAR_EVENT_RSVP_CHANGED' AND ${eventManageability('e', 'u')} THEN o.actor_id END AS rsvp_actor_id,
             CASE WHEN n.action='CALENDAR_EVENT_RSVP_CHANGED' AND ${eventManageability('e', 'u')} THEN o.new_value->>'response' END AS rsvp_response,
             o.actor_id AS event_actor_id
      FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
      JOIN calendar_events e ON e.id=nr.event_id JOIN user_accounts u ON u.id=nr.user_id
      WHERE n.category='EVENT' AND nr.outbox_id=n.outbox_id AND nr.user_id=n.recipient_user_id
        AND ${calendarNoticeEligibility()}
      LIMIT 1
    ) ev ON TRUE
    WHERE n.recipient_user_id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
    AND n.line=1 AND ($2::timestamptz IS NULL OR (n.created_at,n.id)<($2::timestamptz,$3::uuid))
    ORDER BY n.created_at DESC,n.id DESC LIMIT $4`;
}

function oldCountSql(): string {
  return `SELECT count(DISTINCT COALESCE(m.conversation_id,n.id))::int AS count FROM notification_inbox n
    LEFT JOIN chat_messages m ON n.category='CHAT' AND m.id=n.chat_message_id
    JOIN user_accounts u ON u.id=n.recipient_user_id WHERE n.recipient_user_id=$1
    AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
    AND n.read_at IS NULL AND ${notificationVisibleSql('$2', '$3', '$4')}`;
}

function newCombinedSql(): string {
  const familyScope = familySqlScopeEnabled();
  const inFamily = (family: string) => `${family}=ANY(actor.families)`;
  const activeFamily = (family: string) => `${family}=ANY(actor.active_families)`;
  return `WITH actor AS MATERIALIZED (
      SELECT u.id,
        ARRAY(${accountFamiliesSql('$1::uuid')}) AS families,
        ${familyScope
          ? `ARRAY(SELECT fm.family_id FROM family_memberships fm WHERE fm.account_id=u.id AND fm.status='ACTIVE') AS active_families,
             ARRAY(SELECT fm.family_id FROM family_memberships fm WHERE fm.account_id=u.id AND fm.status='ACTIVE'
                   UNION SELECT waiting.family_id FROM (${liveFamilyCodeWaitingSql()}) live_wait
                     JOIN family_code_join_requests waiting ON waiting.id=live_wait.id) AS notice_families,`
          : `NULL::uuid[] AS active_families,
             NULL::uuid[] AS notice_families,`}
        EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=u.id AND role.role NOT IN ('GUEST','REGISTERED_USER')) AS has_member_role,
        EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private) AS has_private_branch
      FROM user_accounts u
      WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
    ),
    visible AS MATERIALIZED (
      SELECT n.id,n.outbox_id,${familyScope ? 'n.family_id,' : ''}n.category,n.action,n.message,n.destination,n.created_at,n.read_at,
        bcast.broadcast_id,
        bday.birthday_person_id,
        ev.calendar_event_id,
        ev.calendar_event_title,
        ev.rsvp_actor_id,
        ev.rsvp_response,
        ev.event_actor_id,
        modpost.subject AS mod_subject,
        m.conversation_id AS chat_conversation_id,
        m.sender_id AS chat_sender_id,
        COALESCE(m.conversation_id,n.id) AS line_key,
        (count(*) FILTER (WHERE n.read_at IS NULL) OVER (PARTITION BY COALESCE(m.conversation_id,n.id)))::int AS chat_unread,
        row_number() OVER (PARTITION BY COALESCE(m.conversation_id,n.id) ORDER BY n.created_at DESC,n.id DESC) AS line
      FROM actor
      JOIN notification_inbox n ON n.recipient_user_id=$1
      LEFT JOIN chat_messages m ON m.id = CASE WHEN n.category='CHAT' THEN n.chat_message_id END
      LEFT JOIN LATERAL (
        SELECT e.id AS calendar_event_id,
               e.title AS calendar_event_title,
               CASE WHEN n.action='CALENDAR_EVENT_RSVP_CHANGED' AND ${eventManageability('e', 'u', 'TRUE')} THEN o.actor_id END AS rsvp_actor_id,
               CASE WHEN n.action='CALENDAR_EVENT_RSVP_CHANGED' AND ${eventManageability('e', 'u', 'TRUE')} THEN o.new_value->>'response' END AS rsvp_response,
               o.actor_id AS event_actor_id
        FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
        JOIN calendar_events e ON e.id=nr.event_id JOIN user_accounts u ON u.id=nr.user_id
        WHERE n.category='EVENT' AND nr.outbox_id=n.outbox_id AND nr.user_id=n.recipient_user_id
          AND ${calendarNoticeEligibility('nr', 'o', 'e', 'u', {
            inFamily,
            hasPrivateBranch: 'actor.has_private_branch',
            actorActive: 'TRUE',
          })}
        LIMIT 1
      ) ev ON TRUE
      LEFT JOIN LATERAL (
        SELECT TRUE AS ok,
          CASE WHEN o.action='NOTIFICATION_BROADCAST_CREATED' AND o.entity_type='NOTIFICATION_BROADCAST' THEN b.id END AS broadcast_id
        FROM audit_outbox o JOIN notification_broadcasts b ON o.entity_id=b.id::text
        JOIN notification_broadcast_recipients r ON r.broadcast_id=b.id AND r.user_id=n.recipient_user_id
        JOIN user_accounts u ON u.id=r.user_id
        WHERE n.category='BROADCAST' AND o.id=n.outbox_id
          AND ${broadcastEligibility('b', 'u', {
            inFamily,
            actorActive: 'TRUE',
            hasMemberRole: 'actor.has_member_role',
          })}
        LIMIT 1
      ) bcast ON TRUE
      LEFT JOIN LATERAL (
        SELECT bo.person_id AS birthday_person_id
        FROM birthday_notification_recipients bnr JOIN birthday_occurrences bo ON bo.id=bnr.occurrence_id
        JOIN persons bp ON bp.id=bo.person_id
        WHERE n.category='BIRTHDAY' AND bnr.outbox_id=n.outbox_id AND bnr.user_id=n.recipient_user_id
          ${familyScope ? 'AND bp.family_id=ANY(actor.active_families)' : ''}
          AND bp.living_status='LIVING' AND bp.is_archived=FALSE AND bp.privacy_redacted_at IS NULL
          AND bp.death_date_ad IS NULL AND bp.death_date_bs IS NULL AND bp.death_year_bs IS NULL
          AND NOT EXISTS(SELECT 1 FROM chat_blocks bb JOIN user_accounts ba ON ${familyScope ? '(ba.person_id=bp.id OR EXISTS(SELECT 1 FROM family_memberships birthday_place WHERE birthday_place.account_id=ba.id AND birthday_place.person_id=bp.id))' : 'ba.person_id=bp.id'}
            WHERE (bb.blocker_id=n.recipient_user_id AND bb.blocked_id=ba.id) OR (bb.blocker_id=ba.id AND bb.blocked_id=n.recipient_user_id))
        LIMIT 1
      ) bday ON TRUE
      LEFT JOIN LATERAL (
        SELECT TRUE AS ok, p.title AS subject
        FROM audit_outbox o JOIN community_posts p ON p.id::text=o.entity_id
        JOIN user_accounts u ON u.id=n.recipient_user_id
        WHERE n.action='COMMUNITY_POST_MODERATED' AND o.id=n.outbox_id
          AND ${communityNoticeEligibility({
            inFamily,
            actorActive: 'TRUE',
          })}
        LIMIT 1
      ) modpost ON TRUE
      WHERE (n.category NOT IN ('WORKFLOW','BROADCAST') OR ${familyScope ? 'n.family_id=ANY(actor.notice_families)' : 'TRUE'})
        ${selectedFamilySql() ? `AND (n.family_id IS NULL OR n.family_id=${selectedFamilySql()})` : ''}
        AND (cardinality($7::uuid[])=0 OR n.action IN (${Object.keys(FAMILY_NOTICES).map((action) => `'${action}'`).join(',')})
          OR NOT EXISTS(SELECT 1 FROM audit_outbox w WHERE w.id=n.outbox_id AND (w.actor_id=ANY(($7::uuid[])::text[])
            OR EXISTS(SELECT 1 FROM calendar_events we WHERE we.id::text=w.entity_id AND we.host_user_id=ANY($7::uuid[]))
            OR EXISTS(SELECT 1 FROM community_posts wp WHERE wp.id::text=w.entity_id AND wp.author_user_id=ANY($7::uuid[])))))
        AND (n.action <> '${POST_ANSWERED_ACTION}' OR n.outbox_id=ANY($6::uuid[]))
        AND (n.action <> 'COMMUNITY_POST_MODERATED' OR modpost.ok IS TRUE)
        AND (n.category <> 'REMEMBRANCE' OR ${remembranceNoticeStillValid('n.outbox_id', 'n.recipient_user_id', undefined, activeFamily)})
        AND (n.category <> 'BIRTHDAY' OR bday.birthday_person_id IS NOT NULL)
        AND (n.category <> 'EVENT' OR ev.calendar_event_id IS NOT NULL)
        AND (n.category <> 'BROADCAST' OR bcast.ok IS TRUE)
        AND (n.category <> 'CHAT' OR (
          m.id IS NOT NULL AND m.deleted_at IS NULL AND EXISTS (
            SELECT 1 FROM chat_participants p
            JOIN chat_conversations c ON c.id=m.conversation_id
            WHERE p.conversation_id=m.conversation_id
              AND p.user_id=n.recipient_user_id AND p.left_at IS NULL
              ${chatFamilySql('c', 'n.recipient_user_id').replace(/EXISTS \(SELECT 1 FROM family_memberships chat_place\s+WHERE chat_place\.account_id=n\.recipient_user_id AND chat_place\.family_id=c\.family_id AND chat_place\.status='ACTIVE'\)/, 'c.family_id=ANY(actor.active_families)')} AND m.sequence>p.history_from_sequence
              AND (c.conversation_type<>'DIRECT' OR c.id=ANY($5::uuid[]))
              AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id=n.recipient_user_id
                AND r.role NOT IN ('GUEST','REGISTERED_USER')
                AND (c.branch_id IS NULL OR r.branch_id=c.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')))
              AND NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE
                (b.blocker_id=n.recipient_user_id AND b.blocked_id=m.sender_id)
                OR (b.blocker_id=m.sender_id AND b.blocked_id=n.recipient_user_id))
          )
        ))
    ),
    page AS (
      SELECT v.id,v.outbox_id,${familyScope ? `v.family_id,(SELECT COALESCE(f.name_english,f.name_nepali) FROM families f WHERE f.id=v.family_id) AS family_name,` : ''}
        v.category,v.action,v.message,v.destination,v.created_at,v.read_at,
        v.broadcast_id,
        v.birthday_person_id,
        CASE WHEN v.category='REMEMBRANCE' THEN (SELECT sr.person_id FROM shraddha_notice_recipients sr
          WHERE sr.outbox_id=v.outbox_id AND sr.user_id=$1) END AS remembrance_person_id,
        v.calendar_event_id,
        v.rsvp_actor_id,
        v.rsvp_response,
        v.event_actor_id,
        CASE WHEN v.category='EVENT' THEN v.calendar_event_title
             WHEN v.action='COMMUNITY_POST_MODERATED' THEN v.mod_subject END AS subject,
        v.chat_conversation_id,v.chat_sender_id,v.chat_unread,
        (SELECT json_build_object('type',c.conversation_type,'title',c.title) FROM chat_conversations c
          WHERE c.id=v.chat_conversation_id) AS chat
      FROM visible v
      WHERE v.line=1 AND ($2::timestamptz IS NULL OR (v.created_at,v.id)<($2::timestamptz,$3::uuid))
      ORDER BY v.created_at DESC,v.id DESC LIMIT $4
    ),
    unread AS (
      SELECT count(DISTINCT line_key)::int AS count FROM visible WHERE read_at IS NULL
    )
    SELECT u.count AS unread_count, p.*
    FROM unread u
    LEFT JOIN page p ON TRUE
    ORDER BY p.created_at DESC NULLS LAST, p.id DESC NULLS LAST`;
}

function oldCalendarListSql(): string {
  const over = `COALESCE(CASE WHEN e.starts_at IS NOT NULL THEN e.starts_at<$8::timestamptz ELSE e.date_bs<$9::text END,false)`;
  const matching = `SELECT e.* FROM calendar_events e JOIN user_accounts u ON u.id=$1
    WHERE ${recurrenceVisibility()} AND ${eventListVisibility('e', 'u', '$1::uuid')}
    AND (($2::int IS NULL OR left(e.date_bs,4)=$2::text OR e.tithi_year_bs=$2)
      AND ($3::int IS NULL OR substring(e.date_bs,6,2)=$3::text OR substring(e.date_bs,6,2)=LPAD($3::text,2,'0') OR e.tithi_month_bs=$3)
      OR (e.date_bs IS NULL AND e.starts_at>=$6::timestamptz AND e.starts_at<$7::timestamptz))
    AND ($4::uuid IS NULL OR e.branch_id=$4)
    AND ($5::text IS NULL OR e.audience_scope=$5)`;
  const key = 'COALESCE(e.starts_at::text,e.date_bs,e.created_at::text)';
  return `SELECT e.* FROM (${matching} ORDER BY ${over},${key},e.id LIMIT 100) e ORDER BY ${key},e.id`;
}

function newCalendarListSql(): string {
  const over = `COALESCE(CASE WHEN e.starts_at IS NOT NULL THEN e.starts_at<$8::timestamptz ELSE e.date_bs<$9::text END,false)`;
  const actorCte = `actor AS MATERIALIZED (SELECT u.id, ARRAY(${accountFamiliesSql('$1::uuid')}) AS families, EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private) AS has_private_branch FROM user_accounts u WHERE u.id=$1)`;
  const eventVis = eventListVisibility('e', 'u', '$1::uuid', undefined, {
    inFamily: (family) => `${family}=ANY(actor.families)`,
    hasPrivateBranch: 'actor.has_private_branch',
  });
  const matching = `WITH ${actorCte} SELECT e.* FROM actor JOIN user_accounts u ON u.id=actor.id CROSS JOIN calendar_events e
    WHERE ${recurrenceVisibility()} AND ${eventVis}
    AND (($2::int IS NULL OR left(e.date_bs,4)=$2::text OR e.tithi_year_bs=$2)
      AND ($3::int IS NULL OR substring(e.date_bs,6,2)=$3::text OR substring(e.date_bs,6,2)=LPAD($3::text,2,'0') OR e.tithi_month_bs=$3)
      OR (e.date_bs IS NULL AND e.starts_at>=$6::timestamptz AND e.starts_at<$7::timestamptz))
    AND ($4::uuid IS NULL OR e.branch_id=$4)
    AND ($5::text IS NULL OR e.audience_scope=$5)`;
  const key = 'COALESCE(e.starts_at::text,e.date_bs,e.created_at::text)';
  return `SELECT e.* FROM (${matching} ORDER BY ${over},${key},e.id LIMIT 100) e ORDER BY ${key},e.id`;
}

describe('SLOW-SQL-61 parity and relative speed', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let inbox: NotificationInboxService;
  let circles: FamilyCirclesService;
  let familyId: string;
  let branchA: string;
  let readers: Record<'ordinary' | 'admin' | 'halfApproved' | 'blocked' | 'minor', string>;

  beforeAll(async () => {
    iso = await createDisposableDatabase('slowsql61');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    process.env.SHRADDHA_REMINDERS_ENABLED = 'true';
    const module = await Test.createTestingModule({ imports: [AppModule()] }).compile();
    app = module.createNestApplication();
    app.use(requestQueryBudget);
    await app.init();
    db = module.get(DatabaseService);
    // Otherwise the safety check closes the switch again a few seconds after the start.
    await completeSeveralBackfills(db, app.get<AppConfig>(APP_CONFIG), app.get(SeveralBackfillService));
    // It wakes every ten seconds, and its seven statements would be counted with the page's own.
    await app.get(SeveralBackfillService).onModuleDestroy();
    inbox = module.get(NotificationInboxService);
    circles = module.get(FamilyCirclesService);
    await assertDatabaseIsolation(db, iso.dbName);

    // Seed realistic family: 60 people, 30 accounts, 300 notices of all kinds per reader, 2,000 audit rows.
    familyId = '00000000-0000-4000-8000-000000000001';
    await db.query(`INSERT INTO families(id,name_english,name_nepali,status) VALUES($1,'Fictional Family','काल्पनिक परिवार','ACTIVE') ON CONFLICT DO NOTHING`, [familyId]);
    branchA = randomUUID();
    await db.query(`INSERT INTO branches(id,code,name_nepali,name_english,family_id) VALUES($1,'SQL61R','परीक्षण','Branch Realistic',$2)`, [branchA, familyId]);

    const personIds: string[] = [];
    const userIds: string[] = [];
    for (let i = 0; i < 60; i++) {
      const pid = randomUUID();
      const living = i < 54 ? 'LIVING' : 'DECEASED';
      const isMinor = i === 4;
      await db.query(
        `INSERT INTO persons(id,branch_id,family_id,gender,living_status,birth_year_bs,is_minor_protected)
         VALUES($1,$2,$3,'MALE',$4,$5,$6)`,
        [pid, branchA, familyId, living, isMinor ? 2075 : 2040, isMinor],
      );
      await db.query(
        `INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
         VALUES($1,'en',$2,'Fictional',$3,true)`,
        [pid, `Person${i}`, `Person${i} Fictional`],
      );
      personIds.push(pid);
    }

    for (let i = 0; i < 30; i++) {
      const uid = randomUUID();
      const pid = personIds[i];
      await db.query(
        `INSERT INTO user_accounts(id,phone_number,is_phone_verified,person_id,family_photo_initialized)
         VALUES($1,$2,true,$3,true)`,
        [uid, `+977983${String(i).padStart(7, '0')}`, i === 5 ? null : pid],
      );
      if (i !== 5) {
        await db.query(`UPDATE persons SET is_claimed=true,claimed_user_id=$1 WHERE id=$2`, [uid, pid]);
        await db.query(`INSERT INTO family_memberships(account_id,family_id,person_id,role,status) VALUES($1,$2,$3,$4,'ACTIVE')`,
          [uid, familyId, pid, i === 1 ? 'ADMIN' : 'MEMBER']);
      }
      const role = i === 1 ? 'SUPER_ADMIN' : i === 5 ? 'REGISTERED_USER' : 'VERIFIED_MEMBER';
      await db.query(`INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)`, [uid, role, i === 1 ? null : branchA]);
      userIds.push(uid);
    }

    readers = {
      ordinary: userIds[0],
      admin: userIds[1],
      blocked: userIds[2],
      minor: userIds[4],
      halfApproved: userIds[5],
    };
    const sender = userIds[3];

    // Half-approved reader has a waiting family code join request.
    const codeId = (await db.query<{ id: string }>(
      `INSERT INTO family_codes(code_hash,issuer_account_id,issuer_person_id,expires_at)
       VALUES($1,$2,$3,NOW()+interval '7 days') RETURNING id`,
      ['a'.repeat(64), readers.admin, personIds[1]],
    )).rows[0].id;
    await db.query(
      `INSERT INTO family_code_uses(code_id,account_id,issuer_person_id) VALUES($1,$2,$3)`,
      [codeId, readers.halfApproved, personIds[1]],
    );
    await db.query(
      `INSERT INTO family_code_join_requests(family_id,code_id,account_id,issuer_account_id,issuer_person_id,kind,status,target_person_id)
       VALUES($1,$2,$3,$4,$5,'CLAIM_EXISTING','WAITING',$6)`,
      [familyId, codeId, readers.halfApproved, readers.admin, personIds[1], personIds[5]],
    );

    await db.query(`INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)`, [readers.blocked, sender]);

    // Events
    const eventIds: string[] = [];
    for (let i = 0; i < 20; i++) {
      const eid = randomUUID();
      const host = i % 2 === 0 ? readers.admin : sender;
      await db.query(
        `INSERT INTO calendar_events(id,family_id,branch_id,host_user_id,title,event_type,audience_scope,is_public,starts_at,lifecycle_state,version)
         VALUES($1,$2,$3,$4,$5,'GENERAL_EVENT','PUBLIC',true,NOW()+($6 || ' days')::interval,'ACTIVE',1)`,
        [eid, familyId, branchA, host, `Event ${i}`, String(i + 1)],
      );
      for (let u = 0; u < 10; u++) {
        await db.query(
          `INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id,rsvp_status)
           VALUES($1,$2,$3,'INVITED') ON CONFLICT DO NOTHING`,
          [eid, userIds[u], personIds[u]],
        );
      }
      eventIds.push(eid);
    }

    // Direct & group chats
    const directConvIds: string[] = [];
    for (let i = 1; i < 10; i++) {
      const cid = randomUUID();
      await db.query(
        `INSERT INTO chat_conversations(id,conversation_type,is_group,created_by,title) VALUES($1,'DIRECT',false,$2,$3)`,
        [cid, userIds[i], `Direct ${i}`],
      );
      await db.query(`INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)`, [cid, readers.ordinary, userIds[i]]);
      directConvIds.push(cid);
    }
    const groupConvId = randomUUID();
    await db.query(
      `INSERT INTO chat_conversations(id,family_id,conversation_type,is_group,created_by,title) VALUES($1,$2,'GROUP',true,$3,'Family Group')`,
      [groupConvId, familyId, readers.admin],
    );
    for (let i = 0; i < 10; i++) {
      await db.query(`INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2)`, [groupConvId, userIds[i]]);
    }

    // Broadcast
    const broadcastId = randomUUID();
    await db.query(
      `INSERT INTO notification_broadcasts(id,family_id,created_by_user_id,request_id,title,body,scope) VALUES($1,$2,$3,$4,'Notice','Body','ALL')`,
      [broadcastId, familyId, readers.admin, randomUUID()],
    );
    for (const uid of userIds) {
      await db.query(`INSERT INTO notification_broadcast_recipients(broadcast_id,user_id) VALUES($1,$2)`, [broadcastId, uid]);
    }

    // Community post & moderation notice
    const postId = randomUUID();
    await db.query(
      `INSERT INTO community_posts(id,family_id,branch_id,author_user_id,title,content,category,status,audience,version) VALUES($1,$2,$3,$4,'Post','Body','DISCUSSION','PUBLISHED','EVERYONE',1)`,
      [postId, familyId, branchA, readers.ordinary],
    );
    await db.query(`INSERT INTO community_reactions(post_id,user_id) VALUES($1,$2)`, [postId, sender]);
    await db.query(`INSERT INTO community_post_answers(post_id,answered_on,user_id) VALUES($1,CURRENT_DATE,$2)`, [postId, sender]);

    // Birthday & Shraddha
    const bdayOccId = randomUUID();
    const bdayOutbox = randomUUID();
    await db.query(
      `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status) VALUES($1,$2,'BIRTHDAY_TODAY','BIRTHDAY_OCCURRENCE',$3,$4,'PENDING','SENT')`,
      [bdayOutbox, familyId, bdayOccId, readers.admin],
    );
    await db.query(
      `INSERT INTO birthday_occurrences(id,person_id,occurrence_year,celebrate_on,due_at,status,outbox_id) VALUES($1,$2,2027,CURRENT_DATE,NOW(),'EMITTED',$3)`,
      [bdayOccId, personIds[2], bdayOutbox],
    );
    const deadPerson = personIds[59];
    await db.query(`INSERT INTO shraddha_people(person_id,remember) VALUES($1,true)`, [deadPerson]);
    const sDayId = (await db.query<{ id: string }>(
      `INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,audience) VALUES($1,2083,'AD',CURRENT_DATE+5,'LINE') RETURNING id`,
      [deadPerson],
    )).rows[0].id;

    // 2000 audit rows
    await db.query(
      `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,new_value,created_at)
       SELECT uuid_generate_v4(), $1, 'NOISE_ACTION', 'CALENDAR_EVENT', $2, $3, 'PROCESSED', 'SENT', '{"eventVersion":1}'::jsonb, NOW() - (g || ' seconds')::interval
       FROM generate_series(1,2000) g`,
      [familyId, eventIds[0], readers.admin],
    );

    // 300 notices of all kinds for each reader
    const baseTs = Date.parse('2027-01-01T00:00:00.000Z');
    for (const reader of Object.values(readers)) {
      for (let i = 0; i < 300; i++) {
        const oid = randomUUID();
        const mod = i % 10;
        const ts = new Date(baseTs - i * 60_000).toISOString();
        const readAt = i % 3 === 0 ? ts : null;
        if (mod < 3) {
          await db.query(
            `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,created_at) VALUES($1,$2,'CLAIM_SUBMIT','PROFILE_CLAIM',$3,$4,'PENDING','SENT',$5)`,
            [oid, familyId, randomUUID(), sender, ts],
          );
          await db.query(
            `INSERT INTO notification_inbox(outbox_id,recipient_user_id,family_id,category,action,message,destination,created_at,read_at)
             VALUES($1,$2,$3,'WORKFLOW','CLAIM_SUBMIT','दाबी सम्बन्धी अपडेट छ। (A claim has an update)','/claims',$4,$5)`,
            [oid, reader, familyId, ts, readAt],
          );
        } else if (mod < 5) {
          const eid = eventIds[i % eventIds.length];
          await db.query(
            `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,new_value,created_at)
             VALUES($1,$2,'CALENDAR_EVENT_UPDATED','CALENDAR_EVENT',$3,$4,'PENDING','SENT','{"eventVersion":1}'::jsonb,$5)`,
            [oid, familyId, eid, sender, ts],
          );
          await db.query(
            `INSERT INTO calendar_notification_recipients(outbox_id,user_id,event_id,event_version) VALUES($1,$2,$3,1)`,
            [oid, reader, eid],
          );
          await db.query(
            `INSERT INTO notification_inbox(outbox_id,recipient_user_id,family_id,category,action,message,destination,created_at,read_at)
             VALUES($1,$2,$3,'EVENT','CALENDAR_EVENT_UPDATED','कार्यक्रममा केही फेरिएको छ। (An event update is available)','/calendar',$4,$5)`,
            [oid, reader, familyId, ts, readAt],
          );
        } else if (mod < 7) {
          const cid = reader === readers.ordinary && i % 2 === 0 ? directConvIds[i % directConvIds.length] : groupConvId;
          const mid = (await db.query<{ id: string }>(
            `INSERT INTO chat_messages(conversation_id,sender_id,message_text,created_at) VALUES($1,$2,'Fictional msg',$3) RETURNING id`,
            [cid, sender, ts],
          )).rows[0].id;
          await db.query(
            `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,created_at)
             VALUES($1,$2,'CHAT_MESSAGE_CREATED','chat_message',$3,$4,'PENDING','SENT',$5)`,
            [oid, familyId, mid, sender, ts],
          );
          await db.query(
            `INSERT INTO notification_inbox(outbox_id,recipient_user_id,family_id,category,action,message,destination,chat_message_id,created_at,read_at)
             VALUES($1,$2,$3,'CHAT','CHAT_MESSAGE_CREATED','नयाँ सन्देश आएको छ। (You have a new message)','/chat',$4,$5,$6)`,
            [oid, reader, familyId, mid, ts, readAt],
          );
        } else if (mod === 7) {
          await db.query(
            `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,created_at)
             VALUES($1,$2,'NOTIFICATION_BROADCAST_CREATED','NOTIFICATION_BROADCAST',$3,$4,'PENDING','SENT',$5)`,
            [oid, familyId, broadcastId, readers.admin, ts],
          );
          await db.query(
            `INSERT INTO notification_inbox(outbox_id,recipient_user_id,family_id,category,action,message,destination,created_at,read_at)
             VALUES($1,$2,$3,'BROADCAST','NOTIFICATION_BROADCAST_CREATED','प्रशासनिक सूचना उपलब्ध छ। (An official notice is available)','/broadcasts',$4,$5)`,
            [oid, reader, familyId, ts, readAt],
          );
        } else if (mod === 8) {
          await db.query(
            `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,created_at)
             VALUES($1,$2,'BIRTHDAY_TODAY','BIRTHDAY_OCCURRENCE',$3,$4,'PENDING','SENT',$5)`,
            [oid, familyId, bdayOccId, readers.admin, ts],
          );
          if (i < 10) {
            await db.query(
              `INSERT INTO birthday_notification_recipients(occurrence_id,outbox_id,user_id) VALUES($1,$2,$3) ON CONFLICT DO NOTHING`,
              [bdayOccId, oid, reader],
            );
          }
          await db.query(
            `INSERT INTO notification_inbox(outbox_id,recipient_user_id,family_id,category,action,message,destination,created_at,read_at)
             VALUES($1,$2,$3,'BIRTHDAY','BIRTHDAY_TODAY','जन्मदिनको शुभकामना (Happy birthday)','/calendar',$4,$5)`,
            [oid, reader, familyId, ts, readAt],
          );
        } else {
          await db.query(
            `INSERT INTO audit_outbox(id,family_id,action,entity_type,entity_id,actor_id,status,notification_status,created_at)
             VALUES($1,$2,'REMEMBRANCE_WEEK','SHRADDHA_DAY',$3,$4,'PENDING','SENT',$5)`,
            [oid, familyId, sDayId, readers.admin, ts],
          );
          await db.query(
            `INSERT INTO shraddha_notice_recipients(outbox_id,user_id,person_id,day_id,kind,marker)
             VALUES($1,$2,$3,$4,'WEEK',to_char(CURRENT_DATE+5,'YYYY-MM-DD'))`,
            [oid, reader, deadPerson, sDayId],
          );
          await db.query(
            `INSERT INTO notification_inbox(outbox_id,recipient_user_id,family_id,category,action,message,destination,created_at,read_at)
             VALUES($1,$2,$3,'REMEMBRANCE','REMEMBRANCE_WEEK','सम्झना (Remembrance)','/calendar',$4,$5)`,
            [oid, reader, familyId, ts, readAt],
          );
        }
      }
    }
    await db.query('ANALYZE');
  }, 120000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('DEPTH-62 reports delayed physical trips and pins HTTP bytes and the two-connection cap for mixed pages', async () => {
    for (const severalOn of [false,true]) {
      app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=severalOn;
      app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady=true;
      for (const [reader,uid] of Object.entries(readers)) {
        const session=await app.get(SessionRepository).createSession({userId:uid,refreshTokenHash:randomUUID(),
          devicePlatform:'WEB',ipAddress:'127.0.0.1',userAgent:'depth62-fixture',expiresAt:new Date(Date.now()+3600000)});
        const token=app.get(JwtService).sign({sub:uid,sid:session.id,tokenType:'access'},
          {secret:getJwtSecret(),issuer:JWT_ISSUER,audience:JWT_AUDIENCE,algorithm:JWT_ALGORITHM});
        for (const path of ['/notifications?limit=30','/calendar/events']) {
          const get=()=>request(app.getHttpServer()).get(path).set('Authorization',`Bearer ${token}`);
          const baseline=await get(); // warm deadline modes and catch-up writes
          if(reader==='ordinary')expect(baseline.status).toBe(200);
          if(reader==='ordinary' && path.startsWith('/notifications'))expect(baseline.body.items).toHaveLength(30);
          const probe=tripProbe(Reflect.get(db,'pool') as Pool,20,true);
          try {
            const measured=await probe.measure(async()=>get());
            expect(measured.result.status).toBe(baseline.status);
            expect(measured.result.text).toBe(baseline.text);
            expect(probe.snapshot().maximum).toBeLessThanOrEqual(2);
            // Wall time includes PostgreSQL/HTTP work. This reports the baseline;
            // it does not claim to enforce the still-unmet two-step depth target.
            expect(measured.calls).toBeGreaterThan(0);
            if(path==='/calendar/events')expect(measured.calls).toBeLessThanOrEqual(8);
            console.info('DEPTH-62',JSON.stringify({reader,severalOn,path,calls:measured.calls,
              elapsedMs:measured.elapsedMs,delayMs:20,maximum:measured.maximum}));
          } finally {
            // A refused answer may go out while a question asked beside it still runs.
            for(let i=0;i<100&&probe.snapshot().active;i++)await new Promise(done=>setTimeout(done,20));
            probe.stop();
          }
        }
      }
    }
  },120000);

  it('DEPTH-62: five and forty events have equal statement counts and byte parity with single-event readers',async()=>{
    const calendar=app.get(CalendarService);
    const testBranch=(await db.query<{id:string}>(`INSERT INTO branches(code,name_nepali,name_english,family_id)
      VALUES('DEPTH62','काल्पनिक','Fictional bulk calendar',$1) RETURNING id`,[familyId])).rows[0].id;
    const ids:string[]=[];
    const add=async(start:number,end:number)=>{
      for(let i=start;i<end;i++){
        const event=(await db.query<{id:string}>(`INSERT INTO calendar_events(family_id,branch_id,host_user_id,title,event_type,
          audience_scope,is_public,starts_at,lifecycle_state,version,ask_party_size,reminder_offsets)
          VALUES($1,$2,$3,$4,'GENERAL_EVENT','PUBLIC',TRUE,NOW()+INTERVAL '5 days',$5,1,TRUE,ARRAY[60]) RETURNING id`,
          [familyId,testBranch,i%2?readers.admin:readers.ordinary,`Fictional bulk event ${i}`,i%5===0?'CANCELLED':'ACTIVE'])).rows[0].id;
        ids.push(event);
        await db.query(`INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id,rsvp_status,party_size)
          SELECT $1,u.id,u.person_id,CASE WHEN u.id=$2 THEN 'GOING' ELSE 'INVITED' END,
            CASE WHEN u.id=$2 THEN 2 ELSE NULL END FROM user_accounts u WHERE u.id=ANY($3::uuid[])`,
          [event,readers.ordinary,Object.values(readers)]);
      }
    };
    const measure=async()=>{
      const totals:number[]=[];
      for(const severalOn of [false,true]){
        app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=severalOn;
        app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady=true;
        for(const [reader,uid] of Object.entries(readers)){
          const account=(await db.query<{person_id:string|null;roles:Role[]}>(`SELECT person_id,
            ARRAY(SELECT role FROM user_roles WHERE user_id=u.id) AS roles FROM user_accounts u WHERE id=$1`,[uid])).rows[0];
          const actor:AuthenticatedUser={id:uid,personId:account.person_id??undefined,roles:account.roles,
            phoneNumber:'',branchIds:[],roleAssignments:[],sessionId:''};
          const run=<T>(read:()=>Promise<T>)=>severalOn?runFamilyRequest(()=>{
            setRequestPlace({accountId:uid,familyId,personId:account.person_id});return read();
          }):read();
          const measured=await run(()=>countQueries(db,()=>calendar.listEvents(actor,{branchId:testBranch})));
          // Canonical old page SQL also pins list ordering independently of the new renderer.
          const native=await run(()=>db.query(oldCalendarListSql(),[uid,null,null,testBranch,null,null,null,
            new Date('2000-01-01T00:00:00Z').toISOString(),null]));
          expect(measured.result.map(e=>e.id)).toEqual(native.rows.map(e=>e.id));
          // Somebody let in halfway has no calendar yet; everybody else sees all of them.
          expect({reader,severalOn,seen:measured.result.length}).toEqual({reader,severalOn,seen:reader==='halfApproved'?0:ids.length});
          if(!measured.result.length)continue;
          expect(measured.report.total).toBe(5);
          totals.push(measured.report.total);
          await run(()=>expectCalendarListParity(calendar,actor,{branchId:testBranch}));
        }
      }
      return totals;
    };
    try{
      await add(0,5);const five=await measure();
      await add(5,40);expect(await measure()).toEqual(five);
      const person=(await db.query<{person_id:string|null}>('SELECT person_id FROM user_accounts WHERE id=$1',[readers.ordinary])).rows[0].person_id;
      app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=false;
      const plan=await explain(db,calendarPageSql(),[ids,readers.ordinary,3,null,null,person]);
      console.info('PLAN-62',JSON.stringify(plan));
      expect(plan.totalMs).toBeLessThan(1500);
      // Cross a real page boundary and pin browse/period items, count dots and cursors.
      app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=false;
      await add(40,55);
      const actor:AuthenticatedUser={id:readers.ordinary,roles:[Role.VERIFIED_MEMBER],phoneNumber:'',branchIds:[],roleAssignments:[],sessionId:''};
      const ordered=(await db.query<{id:string;browse_sequence:string;display_date:string;lifecycle_state:string}>(
        `SELECT id,browse_sequence,to_char(starts_at AT TIME ZONE 'Asia/Kathmandu','YYYY-MM-DD') AS display_date,lifecycle_state
         FROM calendar_events WHERE branch_id=$1 ORDER BY browse_sequence DESC`,[testBranch])).rows;
      const browse=await calendar.browseEvents(actor,{branchId:testBranch});
      expect(browse.items.map(e=>e.id)).toEqual(ordered.slice(0,50).map(e=>e.id));
      expect(browse.nextBefore).toBe(String(ordered[49].browse_sequence));
      const next=await calendar.browseEvents(actor,{branchId:testBranch,before:browse.nextBefore!});
      expect(next.items.map(e=>e.id)).toEqual(ordered.slice(50).map(e=>e.id));expect(next.nextBefore).toBeNull();
      for(const page of [browse,next]){
        const native=[];for(const item of page.items)native.push(await calendar.getEvent(item.id,actor));
        expect(JSON.stringify(page.items)).toBe(JSON.stringify(native));
      }
      const date=ordered[0].display_date;
      const period=await calendar.periodEvents(actor,{source:'AD',view:'DAY',date});
      // This fixture also has existing events on that date: derive expected day/cursor rows independently.
      const allDay=(await db.query<{id:string;browse_sequence:string;lifecycle_state:string}>(
        `SELECT id,browse_sequence,lifecycle_state FROM calendar_events WHERE
          (starts_at AT TIME ZONE 'Asia/Kathmandu')::date=$1::date ORDER BY browse_sequence DESC`,[date])).rows;
      expect(period.items.map(e=>e.id)).toEqual(allDay.slice(0,50).map(e=>e.id));
      expect(period.days[0].count).toBe(allDay.filter(e=>e.lifecycle_state!=='CANCELLED').length);
      expect(period.nextBefore).toBe(allDay.length>50?`${date}|${allDay[49].browse_sequence}`:null);
      const periodNext=await calendar.periodEvents(actor,{source:'AD',view:'DAY',date,before:period.nextBefore!});
      expect(periodNext.items.map(e=>e.id)).toEqual(allDay.slice(50).map(e=>e.id));
      for(const page of [period,periodNext]){
        const native=[];for(const item of page.items)native.push({...await calendar.getEvent(item.id,actor),displayDate:date});
        expect(JSON.stringify(page.items)).toBe(JSON.stringify(native));
      }

    }finally{
      for(const table of ['calendar_event_reminders','calendar_event_day_reminders'])await db.query(`DELETE FROM ${table} WHERE event_id=ANY($1::uuid[])`,[ids]);
      await db.query('DELETE FROM calendar_events WHERE id=ANY($1::uuid[])',[ids]);
      await db.query('DELETE FROM branches WHERE id=$1',[testBranch]);
      app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=false;
    }
  },180000);

  it('matches old page rows and unread count byte-for-byte for ordinary, admin, halfApproved, blocked, and minor readers', async () => {
    for (const severalOn of [false, true]) {
      app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = severalOn;
      app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady = true;
      for (const [roleName, uid] of Object.entries(readers)) {
        const exec = <T>(fn: () => Promise<T>) => severalOn
          ? runFamilyRequest(() => {
              setRequestPlace({ accountId: uid, familyId, personId: null });
              return fn();
            })
          : fn();
        await exec(async () => {
          const directIds = await eligibleDirectConversationIds(db, uid);
          const answered = [...(await postAnswers(db, circles, uid, 'LINE')).keys()];
          const hidden = (await branchHidden(db, uid)).accounts;
          const [oldPage, oldCount, newCombined] = await Promise.all([
            db.query(oldPageSql(), [uid, null, null, 31, directIds, answered, hidden]),
            db.query(oldCountSql(), [uid, directIds, answered, hidden]),
            db.query(newCombinedSql(), [uid, null, null, 31, directIds, answered, hidden]),
          ]);
          const newRows = newCombined.rows.filter((r) => r.id !== null && r.id !== undefined);
          const newCount = Number(newCombined.rows[0]?.unread_count ?? 0);
          expect({ roleName, severalOn, count: newCount }).toEqual({ roleName, severalOn, count: oldCount.rows[0].count });
          const strip = (rows: Record<string, unknown>[]) => rows.map(({ unread_count: _u, ...rest }) => rest);
          expect(JSON.stringify(strip(newRows))).toBe(JSON.stringify(oldPage.rows));

          // DEPTH-62: real PostgreSQL JSON decoding versus the unchanged native
          // projections, for all five readers and both family-switch states.
          const accountIds = oldPage.rows.flatMap(row => [row.event_actor_id, row.rsvp_actor_id, row.chat_sender_id])
            .filter((id): id is string => typeof id === 'string');
          const notices = oldPage.rows.filter(row => row.calendar_event_id &&
            ['CALENDAR_EVENT_UPDATED','CALENDAR_EVENT_CANCELLED'].includes(row.action as string))
            .map(row => ({id:row.id as string,eventId:row.calendar_event_id as string,action:row.action as string}));
          const expectedNames = await memberNames(db, accountIds, uid);
          const expectedDetails = await eventNoticeDetails(db, notices, uid);
          const merged = await countQueries(db, () => inboxEventDetails(db, accountIds, notices, uid));
          const entries = <T>(map: Map<string,T>) => [...map].sort(([a],[b]) => a.localeCompare(b));
          expect(JSON.stringify(entries(merged.result.names))).toBe(JSON.stringify(entries(expectedNames)));
          expect(JSON.stringify(entries(merged.result.details))).toBe(JSON.stringify(entries(expectedDetails)));
          expect(merged.report.total).toBe(accountIds.length || notices.length ? 1 : 0);

          // Also check page 2 stability via cursor if page 1 is full.
          if (oldPage.rows.length > 30) {
            const last = oldPage.rows[29];
            const cursorTs = new Date(last.created_at as string).toISOString();
            const cursorId = last.id as string;
            const [oldP2, newP2] = await Promise.all([
              db.query(oldPageSql(), [uid, cursorTs, cursorId, 31, directIds, answered, hidden]),
              db.query(newCombinedSql(), [uid, cursorTs, cursorId, 31, directIds, answered, hidden]),
            ]);
            const newP2Rows = newP2.rows.filter((r) => r.id !== null && r.id !== undefined);
            expect(JSON.stringify(strip(newP2Rows))).toBe(JSON.stringify(oldP2.rows));
            // Verify actual service output matches unreadCount and no duplicates across pages.
            // NOTICE-112: the seed files birthday and remembrance lines for readers who are no relatives of those two
            // people. The old statement showed them; the service keeps them back, and nothing else. One reader is the
            // birthday person, and keeps that line.
            const own = (await db.query('SELECT 1 FROM user_accounts u JOIN birthday_occurrences b ON b.person_id=u.person_id WHERE u.id=$1', [uid])).rows.length > 0;
            const every = (await db.query(oldPageSql(), [uid, null, null, 1000, directIds, answered, hidden])).rows;
            const aboutAPerson = (row: { category?: unknown }) => row.category === 'BIRTHDAY' || row.category === 'REMEMBRANCE';
            const held = (row: { category?: unknown }) => aboutAPerson(row) && !(own && row.category === 'BIRTHDAY');
            const kept = every.filter((row) => !held(row));
            const svcP1 = await inbox.list(uid, '30');
            expect(svcP1.items.map((item) => item.id)).toEqual(kept.slice(0, 30).map((row) => row.id));
            expect(svcP1.unreadCount).toBe(oldCount.rows[0].count - every.filter((row) => held(row) && !row.read_at).length);
            expect(svcP1.nextCursor).toBe(`${new Date(kept[29].created_at as string).toISOString()}|${kept[29].id}`);
          }
        });
      }
    }
  }, 60000);

  it('cuts combined planning+execution time below half of old page+count for the ordinary parameterised query', async () => {
    for (const severalOn of [false, true]) {
      app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled = severalOn;
      app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady = true;
      const uid = readers.ordinary;
      const exec = <T>(fn: () => Promise<T>) => severalOn
        ? runFamilyRequest(() => {
            setRequestPlace({ accountId: uid, familyId, personId: null });
            return fn();
          })
        : fn();
      await exec(async () => {
        const directIds = await eligibleDirectConversationIds(db, uid);
        const answered: string[] = [];
        const hidden: string[] = [];
        // Warm buffers once
        await db.query(oldPageSql(), [uid, null, null, 31, directIds, answered, hidden]);
        await db.query(newCombinedSql(), [uid, null, null, 31, directIds, answered, hidden]);

        const oldP = await explain(db, oldPageSql(), [uid, null, null, 31, directIds, answered, hidden]);
        const oldC = await explain(db, oldCountSql(), [uid, directIds, answered, hidden]);
        const newAll = await explain(db, newCombinedSql(), [uid, null, null, 31, directIds, answered, hidden]);

        const oldCal = await explain(db, oldCalendarListSql(), [uid, null, null, null, null, null, null, new Date().toISOString(), '2083-09-17']);
        const newCal = await explain(db, newCalendarListSql(), [uid, null, null, null, null, null, null, new Date().toISOString(), '2083-09-17']);

        const oldSum = oldP.totalMs + oldC.totalMs;
        console.log(`\n=== SLOW-SQL-61 BENCH (severalFamilies=${severalOn}) ===`);
        console.log(`OLD page     plan=${oldP.planningMs.toFixed(2)}ms exec=${oldP.executionMs.toFixed(2)}ms total=${oldP.totalMs.toFixed(2)}ms hit=${oldP.sharedHit}`);
        console.log(`OLD count    plan=${oldC.planningMs.toFixed(2)}ms exec=${oldC.executionMs.toFixed(2)}ms total=${oldC.totalMs.toFixed(2)}ms hit=${oldC.sharedHit}`);
        console.log(`OLD SUM      total=${oldSum.toFixed(2)}ms`);
        console.log(`NEW combined plan=${newAll.planningMs.toFixed(2)}ms exec=${newAll.executionMs.toFixed(2)}ms total=${newAll.totalMs.toFixed(2)}ms hit=${newAll.sharedHit}`);
        console.log(`CAL old      plan=${oldCal.planningMs.toFixed(2)}ms exec=${oldCal.executionMs.toFixed(2)}ms total=${oldCal.totalMs.toFixed(2)}ms`);
        console.log(`CAL new      plan=${newCal.planningMs.toFixed(2)}ms exec=${newCal.executionMs.toFixed(2)}ms total=${newCal.totalMs.toFixed(2)}ms`);
        console.log(`RATIO        new/old=${(newAll.totalMs / oldSum).toFixed(2)}x`);

        expect(newAll.totalMs).toBeLessThan(oldSum * 0.5);
      });
    }
  }, 60000);
});

function AppModule() {
  return require('../src/app.module').AppModule;
}
