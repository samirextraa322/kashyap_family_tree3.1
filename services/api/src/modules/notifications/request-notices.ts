import { accountPersonSql } from '../../common/family/request-place';
import type { DatabaseService } from '../../database/database.service';

interface Said { ne: string; en: string }
type Name = { ne?: string; en?: string };

const RELATION: Record<string, Said> = {
  ADD_PARENT: { ne: 'आमाबुबा', en: 'parent' },
  ADD_CHILD: { ne: 'सन्तान', en: 'child' },
  ADD_SPOUSE: { ne: 'जीवनसाथी', en: 'spouse' },
};

const both = (name?: Name): Said | null => {
  const ne = name?.ne ?? name?.en, en = name?.en ?? name?.ne;
  return ne && en ? { ne, en } : null;
};

/**
 * "add X as a parent of Y", so that nobody reads Y as the one who asked. `own` says the reader's part: the sender
 * whose own record it is, or the one being asked about theirs. A name the reader may not see is left out. The
 * Nepali stops before the verb. Null for anything that is not an addition.
 */
export function addition(type: string, who?: Name, target?: Name, own?: 'SENDER' | 'ASKED'): Said | null {
  const as = RELATION[type];
  if (!as) return null;
  const person = both(who), to = both(target);
  const place = own
    ? { ne: `${own === 'SENDER' ? 'आफ्नो' : 'तपाईंको'} ${as.ne}का रूपमा`, en: `as your ${as.en}` }
    : to ? { ne: `${to.ne}को ${as.ne}का रूपमा`, en: `as a ${as.en} of ${to.en}` }
      : { ne: `${as.ne}का रूपमा`, en: `as a ${as.en}` };
  const unnamed = own ? `your ${as.en}` : to ? `a ${as.en} of ${to.en}` : `a ${as.en}`;
  return {
    ne: `${place.ne} ${person ? `${person.ne}लाई` : 'कसैलाई'}`,
    en: person ? `add ${person.en} ${place.en}` : `add ${unnamed}`,
  };
}

/** What was asked for, in the words of somebody who asked. */
function asked(type: string, who?: Name, target?: Name, own = false): Said {
  const named = who || target ? addition(type, who, target, own ? 'SENDER' : undefined) : null;
  if (named) return { ne: `${named.ne} थप्ने तपाईंको अनुरोध`, en: `Your request to ${named.en}` };
  const of = both(target);
  if (type === 'EDIT_PERSON' && (of || own)) {
    return own
      ? { ne: 'आफ्नो विवरण सच्याउने तपाईंको अनुरोध', en: 'Your request to correct your details' }
      : { ne: `${of!.ne}को विवरण सच्याउने तपाईंको अनुरोध`, en: `Your request to correct the details of ${of!.en}` };
  }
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
  CHANGE_REQUEST_CONFIRMED_BY_RELATIVE: { ne: 'एक आफन्तले पुष्टि गर्नुभयो।', en: 'was confirmed by a relative.' },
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
  /** The reader's own request: the words name everybody, so no name stands above them as if they had made it. */
  own?: boolean;
}

/** Names of people already in the tree, only those the reader may see. */
export type NamesOf = (personIds: string[]) => Promise<Map<string, Name>>;

/** After "Not right": kind words and what happens next. Who said it is not told. */
const NOT_RIGHT: Said = {
  ne: 'अझै पर्खिरहेको छ। एक आफन्तलाई केही मिलेको छैन जस्तो लागेकोले अब परिवारको व्यवस्थापकले हेर्नुहुनेछ। तपाईंले केही गर्नुपर्दैन।',
  en: 'is still waiting. A relative thought something may not be right, so a family admin will look at it next. You do not need to do anything.',
};

const NOT_RIGHT_OVER: Said = {
  ne: 'अब पर्खिरहेको छैन। तपाईंले केही गर्नुपर्दैन।',
  en: 'is no longer waiting. You do not need to do anything.',
};

/**
 * What became of a request, for the person who made it. Somebody who follows the person learns only that
 * the record changed; an admin who handled it keeps the general line. Read when the list is opened.
 */
export async function requestNotices(
  db: DatabaseService, noticeIds: string[], readerId: string, namesOf?: NamesOf,
): Promise<Map<string, RequestNotice>> {
  if (!noticeIds.length) return new Map();
  const rows = (await db.query<{
    id: string; action: string; actor_id: string | null; request_type: string | null;
    requester: string | null; target_person_id: string | null; claimant: string | null;
    changes: Record<string, string> | null; reader_person_id: string | null; status: string | null;
  }>(
    `SELECT n.id, n.action, o.actor_id, r.request_type, r.requester_user_id AS requester, r.target_person_id, c.claimant_user_id AS claimant,
            r.proposed_changes AS changes, r.status, (SELECT ${accountPersonSql('reader')} FROM user_accounts reader WHERE id = $2) AS reader_person_id
       FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
       LEFT JOIN genealogy_change_requests r ON o.entity_type IN ('CHANGE_REQUEST','GENEALOGY_CHANGE_REQUEST') AND r.id::text = o.entity_id
       LEFT JOIN profile_claims c ON o.entity_type = 'PROFILE_CLAIM' AND c.id::text = o.entity_id
      WHERE n.id = ANY($1::uuid[]) AND n.recipient_user_id = $2`,
    [noticeIds, readerId])).rows;
  // An addition names the new person as written, or the relative already in the tree who was chosen.
  const existing = (row: (typeof rows)[number]) => row.changes?.parentPersonId ?? row.changes?.spousePersonId;
  const mine = rows.filter((row) => row.requester === readerId);
  const named = await namesOf?.([...new Set(mine.flatMap((row) => [row.target_person_id, existing(row)])
    .filter((id): id is string => !!id))]) ?? new Map<string, Name>();
  const words = (row: (typeof rows)[number]) => {
    const written = { ne: row.changes?.primaryNameNepali, en: row.changes?.primaryNameEnglish };
    const chosen = existing(row);
    return asked(row.request_type!, both(written) ? written : chosen ? named.get(chosen) : undefined,
      row.target_person_id ? named.get(row.target_person_id) : undefined,
      !!row.target_person_id && row.target_person_id === row.reader_person_id);
  };
  return new Map(rows.flatMap((row): Array<[string, RequestNotice]> => {
    if (row.claimant === readerId && CLAIMS[row.action]) {
      return [[row.id, { messageNe: CLAIMS[row.action].ne, messageEn: CLAIMS[row.action].en }]];
    }
    const outcome = row.action === 'FAMILY_ADD_OBJECTED'
      ? (row.status === 'PENDING' ? NOT_RIGHT : NOT_RIGHT_OVER) : OUTCOMES[row.action];
    if (!outcome || !row.request_type) return [];
    const personId = row.target_person_id ?? undefined;
    if (row.requester === readerId) {
      const what = words(row);
      const joint = outcome.ne.startsWith('मा ') ? '' : ' ';
      return [[row.id, { messageNe: `${what.ne}${joint}${outcome.ne}`, messageEn: `${what.en} ${outcome.en}`, personId, own: true }]];
    }
    if (row.action !== 'CHANGE_REQUEST_APPROVED_AND_MERGED' || row.actor_id === readerId) return [];
    return [[row.id, { messageNe: 'वंशवृक्षमा विवरण बदलियो।', messageEn: 'The details in the family tree were changed.', personId }]];
  }));
}
