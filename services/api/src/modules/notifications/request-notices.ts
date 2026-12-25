import type { DatabaseService } from '../../database/database.service';

interface Said { ne: string; en: string }

/** What was asked for, in the words of somebody who asked. */
function asked(type: string): Said {
  if (type === 'ADD_ME') return { ne: 'आफूलाई वंशवृक्षमा थप्ने तपाईंको अनुरोध', en: 'Your request to be added to the family tree' };
  if (type === 'ADD_CHILD') return { ne: 'सन्तान थप्ने तपाईंको अनुरोध', en: 'Your request to add a child' };
  if (type === 'ADD_PARENT' || type === 'ADD_PARENT_LINK') return { ne: 'आमाबुबा थप्ने तपाईंको अनुरोध', en: 'Your request to add a parent' };
  if (type === 'ADD_SPOUSE' || type === 'ADD_SPOUSE_LINK') return { ne: 'जीवनसाथी थप्ने तपाईंको अनुरोध', en: 'Your request to add a spouse' };
  if (type === 'NEW_PERSON') return { ne: 'नयाँ व्यक्ति थप्ने तपाईंको अनुरोध', en: 'Your request to add a person' };
  if (type === 'RECORD_DEATH' || type === 'MEMORIAL') return { ne: 'देहान्तको विवरण राख्ने तपाईंको अनुरोध', en: 'Your request to record a passing' };
  return { ne: 'विवरण सच्याउने तपाईंको अनुरोध', en: 'Your request to correct the details' };
}

const OUTCOMES: Record<string, Said> = {
  CHANGE_REQUEST_SUBMITTED: { ne: 'पठाइयो।', en: 'was sent.' },
  CHANGE_REQUEST_RESUBMITTED: { ne: 'फेरि पठाइयो।', en: 'was sent again.' },
  CHANGE_REQUEST_CORRECTION_REQUESTED: { ne: 'मा केही मिलाउनुपर्ने छ।', en: 'needs something put right. Please look.' },
  CHANGE_REQUEST_WITHDRAWN: { ne: 'फिर्ता लिइयो।', en: 'was taken back.' },
  CHANGE_REQUEST_ESCALATED: { ne: 'अर्को व्यवस्थापकले हेर्दै हुनुहुन्छ।', en: 'was passed to another admin.' },
  CHANGE_REQUEST_REJECTED: { ne: 'स्वीकार भएन।', en: 'was not accepted.' },
  CHANGE_REQUEST_CONFLICT_DETECTED: { ne: 'फेरि हेर्नुपर्ने भयो, किनकि बीचमा विवरण बदलियो।', en: 'needs another look, because the record changed meanwhile.' },
  CHANGE_REQUEST_APPROVED_AND_MERGED: { ne: 'स्वीकार भयो।', en: 'was accepted.' },
};

const CLAIMS: Record<string, Said> = {
  CLAIM_SUBMITTED: { ne: 'वंशवृक्षमा यो म हुँ भन्ने तपाईंको अनुरोध पठाइयो।', en: 'Your request “this is me” in the family tree was sent.' },
  CLAIM_RESUBMITTED: { ne: 'वंशवृक्षमा यो म हुँ भन्ने तपाईंको अनुरोध फेरि पठाइयो।', en: 'Your request “this is me” in the family tree was sent again.' },
  CLAIM_CORRECTION_REQUESTED: { ne: 'वंशवृक्षमा यो म हुँ भन्ने तपाईंको अनुरोधमा केही मिलाउनुपर्ने छ।', en: 'Your request “this is me” needs something put right. Please look.' },
  CLAIM_TIER2_CORRECTION_REQUIRED: { ne: 'वंशवृक्षमा यो म हुँ भन्ने तपाईंको अनुरोधमा केही मिलाउनुपर्ने छ।', en: 'Your request “this is me” needs something put right. Please look.' },
  CLAIM_TIER2_REJECTED: { ne: 'वंशवृक्षमा यो म हुँ भन्ने तपाईंको अनुरोध स्वीकार भएन।', en: 'Your request “this is me” in the family tree was not accepted.' },
  CLAIM_WITHDRAWN: { ne: 'वंशवृक्षमा यो म हुँ भन्ने तपाईंको अनुरोध फिर्ता लिइयो।', en: 'Your request “this is me” in the family tree was taken back.' },
  CLAIM_APPROVED_AND_LINKED: { ne: 'अब तपाईं वंशवृक्षमा जोडिनुभयो।', en: 'You are now joined to your place in the family tree.' },
};

export interface RequestNotice {
  messageNe: string;
  messageEn: string;
  /** The person already in the tree; the caller names them only if the reader still sees them. */
  personId?: string;
}

/**
 * What became of a request, for the person who made it. Somebody who follows the person learns only that
 * the record changed; an admin who handled it keeps the general line. Read when the list is opened.
 */
export async function requestNotices(db: DatabaseService, noticeIds: string[], readerId: string): Promise<Map<string, RequestNotice>> {
  if (!noticeIds.length) return new Map();
  const rows = (await db.query<{
    id: string; action: string; actor_id: string | null; request_type: string | null;
    requester: string | null; target_person_id: string | null; claimant: string | null;
  }>(
    `SELECT n.id, n.action, o.actor_id, r.request_type, r.requester_user_id AS requester, r.target_person_id, c.claimant_user_id AS claimant
       FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
       LEFT JOIN genealogy_change_requests r ON o.entity_type IN ('CHANGE_REQUEST','GENEALOGY_CHANGE_REQUEST') AND r.id::text = o.entity_id
       LEFT JOIN profile_claims c ON o.entity_type = 'PROFILE_CLAIM' AND c.id::text = o.entity_id
      WHERE n.id = ANY($1::uuid[]) AND n.recipient_user_id = $2`,
    [noticeIds, readerId])).rows;
  return new Map(rows.flatMap((row): Array<[string, RequestNotice]> => {
    if (row.claimant === readerId && CLAIMS[row.action]) {
      return [[row.id, { messageNe: CLAIMS[row.action].ne, messageEn: CLAIMS[row.action].en }]];
    }
    const outcome = OUTCOMES[row.action];
    if (!outcome || !row.request_type) return [];
    const personId = row.target_person_id ?? undefined;
    if (row.requester === readerId) {
      const what = asked(row.request_type);
      const joint = outcome.ne.startsWith('मा ') ? '' : ' ';
      return [[row.id, { messageNe: `${what.ne}${joint}${outcome.ne}`, messageEn: `${what.en} ${outcome.en}`, personId }]];
    }
    if (row.action !== 'CHANGE_REQUEST_APPROVED_AND_MERGED' || row.actor_id === readerId) return [];
    return [[row.id, { messageNe: 'वंशवृक्षमा विवरण बदलियो।', messageEn: 'The details in the family tree were changed.', personId }]];
  }));
}
