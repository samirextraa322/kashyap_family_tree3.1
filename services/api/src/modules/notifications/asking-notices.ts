import type { DatabaseService } from '../../database/database.service';
import type { FamilyAddService } from '../change-requests';
import { memberNames } from '../../common/names/member-names';
import { additionReviewers } from '../../database/repositories/addition-reviewers';
import { addition } from './request-notices';

export interface Said { ne: string; en: string }

/** What a notice that asked for an answer says once there is nothing left to answer. No names. */
export const TAKEN_BACK: Said = {
  ne: 'यो अनुरोध फिर्ता लिइयो। तपाईंले केही गर्नुपर्दैन।',
  en: 'This request was taken back. You do not need to do anything.',
};
export const ANSWERED: Said = {
  ne: 'यसको जवाफ आइसकेको छ। तपाईंले केही गर्नुपर्दैन।',
  en: 'This has already been answered. You do not need to do anything.',
};
export const OVER: Said = {
  ne: 'यो अनुरोध अब तपाईंको जवाफ पर्खिरहेको छैन। तपाईंले केही गर्नुपर्दैन।',
  en: 'This is no longer waiting for your answer. You do not need to do anything.',
};

export interface AskingNotice extends Said {
  /** Nothing is left to do: the app marks it read and opens no page. */
  settled: boolean;
}

/** The notices that ask their reader for something. */
export const ASKING_ACTIONS = [
  'FAMILY_ADD_TO_CONFIRM', 'FAMILY_ADD_FOR_ADMIN', 'FAMILY_ADD_FOR_BRANCH_ADMIN', 'JOIN_CLAIM_FOR_ADMIN', 'LINK_REQUEST_PROPOSED', 'LINK_REQUEST_REMINDER',
  'RELATIVE_INVITE_TO_CONFIRM', 'RELATIVE_INVITE_REMINDER',
];

interface Row {
  id: string; action: string; entity_id: string;
  add_status: string | null; closed_because: string | null; relative_state: string | null; relative_over: boolean | null;
  claim_status: string | null;
  link_status: string | null; link_over: boolean | null; link_yes_said: boolean | null; link_left_over: boolean | null;
  invite_status: string | null; invite_over: boolean | null;
}

const WAITING_ADD = ['PENDING', 'RESUBMITTED', 'ESCALATED', 'CONFLICT_DETECTED'];
const WAITING_CLAIM = ['PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED'];

/** Null while the request still waits for this reader. */
function settledAs(row: Row): Said | null {
  if (row.action === 'FAMILY_ADD_TO_CONFIRM' || row.action === 'FAMILY_ADD_FOR_ADMIN' || row.action === 'FAMILY_ADD_FOR_BRANCH_ADMIN') {
    if (!row.add_status) return OVER;
    if (row.add_status === 'WITHDRAWN') return row.closed_because && row.closed_because !== 'FIRST_TAKEN_BACK' ? OVER : TAKEN_BACK;
    if (row.action !== 'FAMILY_ADD_TO_CONFIRM') return WAITING_ADD.includes(row.add_status) ? null : ANSWERED;
    if (row.add_status !== 'PENDING' || row.relative_state !== 'OPEN') return ANSWERED;
    return row.relative_over ? OVER : null;
  }
  if (row.action === 'JOIN_CLAIM_FOR_ADMIN') {
    if (row.claim_status === 'WITHDRAWN') return TAKEN_BACK;
    return row.claim_status && WAITING_CLAIM.includes(row.claim_status) ? null : ANSWERED;
  }
  if (row.action.startsWith('LINK_REQUEST_')) {
    if (!row.link_status) return OVER;
    if (row.link_status === 'withdrawn') return row.link_left_over ? OVER : TAKEN_BACK;
    if (row.link_status === 'expired') return OVER;
    // The reader's own yes: their notice keeps its words; it was not somebody else who answered.
    if (row.link_yes_said) return null;
    if (row.link_status === 'proposed' || row.link_status === 'half_accepted') return row.link_over ? OVER : null;
    return ANSWERED;
  }
  if (!row.invite_status) return OVER;
  if (['WITHDRAWN', 'CANCELLED', 'REPLACED', 'OPEN'].includes(row.invite_status)) return TAKEN_BACK;
  if (row.invite_status !== 'WAITING') return ANSWERED;
  return row.invite_over ? OVER : null;
}

const SELECT = `SELECT n.id, n.action, o.entity_id,
    r.status AS add_status, r.closed_because, r.relative_state, r.relative_expires_at <= NOW() AS relative_over,
    c.status AS claim_status,
    l.status AS link_status, l.expires_at <= NOW() AS link_over,
    CASE WHEN l.parent_account_id = n.recipient_user_id THEN l.parent_accepted_at IS NOT NULL
         ELSE l.child_accepted_at IS NOT NULL END AS link_yes_said,
    EXISTS (SELECT 1 FROM audit_outbox x WHERE x.action = 'LINK_CLOSED_ALREADY_CONNECTED' AND x.entity_id = l.id::text) AS link_left_over,
    i.status AS invite_status, i.expires_at <= NOW() AS invite_over
  FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
  LEFT JOIN genealogy_change_requests r ON n.action IN ('FAMILY_ADD_TO_CONFIRM', 'FAMILY_ADD_FOR_ADMIN', 'FAMILY_ADD_FOR_BRANCH_ADMIN') AND r.id::text = o.entity_id
  LEFT JOIN profile_claims c ON n.action = 'JOIN_CLAIM_FOR_ADMIN' AND c.id::text = o.entity_id
  LEFT JOIN link_requests l ON n.action IN ('LINK_REQUEST_PROPOSED', 'LINK_REQUEST_REMINDER') AND l.id::text = o.entity_id
  LEFT JOIN relative_invitations i ON n.action IN ('RELATIVE_INVITE_TO_CONFIRM', 'RELATIVE_INVITE_REMINDER') AND i.id::text = o.entity_id`;

/**
 * Read when the list is opened, like a changed event: a request taken back or answered says so calmly, and an
 * addition that still waits says who asks to add whom. Names only what the reader's own confirmation page shows.
 */
export async function askingNotices(
  db: DatabaseService, noticeIds: string[], readerId: string, familyAdd?: FamilyAddService,
): Promise<Map<string, AskingNotice>> {
  const out = new Map<string, AskingNotice>();
  if (!noticeIds.length) return out;
  const rows = (await db.query<Row>(
    `${SELECT} WHERE n.id = ANY($1::uuid[]) AND n.recipient_user_id = $2 AND n.action = ANY($3::text[])`,
    [noticeIds, readerId, ASKING_ACTIONS])).rows;
  const open: Row[] = [];
  for (const row of rows) {
    const said = settledAs(row);
    if (said) out.set(row.id, { ...said, settled: true });
    else if (row.action === 'FAMILY_ADD_TO_CONFIRM') open.push(row);
    else if (row.action === 'FAMILY_ADD_FOR_ADMIN' && familyAdd) {
      const said = await forAdmin(db, row.entity_id, readerId, familyAdd);
      if (said) out.set(row.id, { ...said, settled: false });
    }
  }
  if (!open.length || !familyAdd) return out;
  const mine = await familyAdd.toConfirm(readerId);
  for (const row of open) {
    const item = mine.find((each) => each.id === row.entity_id);
    if (!item) {
      out.set(row.id, { ...OVER, settled: true });
      continue;
    }
    const { requesterName: by, personName: who } = item;
    const byNe = by.ne ?? by.en, byEn = by.en ?? by.ne;
    const said = who.ne || who.en ? addition(item.type, who, item.targetName ?? undefined, item.targetIsYou ? 'ASKED' : undefined) : null;
    if (!byNe || !byEn || !said) continue;
    out.set(row.id, {
      ne: `${byNe} ${said.ne} थप्न चाहनुहुन्छ। कृपया हेर्नुहोस्।`,
      en: `${byEn} wants to ${said.en}. Please check.`,
      settled: false,
    });
  }
  return out;
}

/** For a family admin who may decide it: who asks to add whom to whose record. Null keeps the general line. */
async function forAdmin(db: DatabaseService, requestId: string, readerId: string, familyAdd: FamilyAddService): Promise<Said | null> {
  return db.transaction(async (client) => {
    if (!(await additionReviewers(client, requestId)).includes(readerId)) return null;
    const request = (await client.query(
      'SELECT request_type, requester_user_id, target_person_id, proposed_changes FROM genealogy_change_requests WHERE id = $1',
      [requestId])).rows[0];
    if (!request?.target_person_id) return null;
    const changes = request.proposed_changes ?? {};
    const by = (await memberNames(db, [request.requester_user_id], readerId, client)).get(request.requester_user_id);
    const byNe = by?.nepali ?? by?.name ?? 'एक सदस्य', byEn = by?.english ?? by?.name ?? 'A member';
    const target = (await familyAdd.canSee(client, readerId, request.target_person_id))
      ? await familyAdd.names(client, request.target_person_id) : undefined;
    const said = addition(request.request_type, { ne: changes.primaryNameNepali, en: changes.primaryNameEnglish }, target);
    if (!said || (!changes.primaryNameNepali && !changes.primaryNameEnglish)) return null;
    return {
      ne: `${byNe} ${said.ne} थप्न चाहनुहुन्छ। व्यवस्थापकले हेर्नुपर्नेछ।`,
      en: `${byEn} asks to ${said.en}. A family admin needs to check.`,
    };
  });
}

/** Whether a tapped push still has something to answer. */
export async function askingIsSettled(db: DatabaseService, outboxId: string, readerId: string): Promise<boolean> {
  const rows = (await db.query<Row>(
    `${SELECT} WHERE n.outbox_id = $1 AND n.recipient_user_id = $2 AND n.action = ANY($3::text[])`,
    [outboxId, readerId, ASKING_ACTIONS])).rows;
  return rows.length > 0 && settledAs(rows[0]) !== null;
}
