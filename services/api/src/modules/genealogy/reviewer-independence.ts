import { accountPersonSql } from '../../common/family/request-place';
import { ForbiddenException } from '@nestjs/common';
import type { PoolClient, QueryResult, QueryResultRow } from 'pg';
import type { KinshipReadPort } from './privacy/kinship-read';

/** What the rule needs to know about a link request. */
export interface IndependenceSubject {
  parent_account_id: string;
  parent_person_id: string;
  child_account_id?: string | null;
  linked_child_account_id?: string | null;
  child_person_id?: string | null;
  created_person_id?: string | null;
  proposer_account_id: string;
  decided_by?: string | null;
}

/**
 * 07 §2: a reviewer who is either party, proposed or decided the request, or is within verified kinship
 * distance 1 of either party may not review it.
 */
export async function assertReviewerIndependence(
  tx: { query: <T extends QueryResultRow>(text: string, values?: unknown[]) => Promise<QueryResult<T>> },
  kinship: KinshipReadPort,
  actorId: string,
  linkReq: IndependenceSubject,
  poolClient?: PoolClient,
): Promise<void> {
  const refused = () => new ForbiddenException({
    statusCode: 403,
    code: 'REVIEWER_INDEPENDENCE_VIOLATION',
    errorCode: 'REVIEWER_INDEPENDENCE_VIOLATION',
    message: 'You are part of this request or close family to someone in it. Another admin for this branch, or another Super Admin, has to check it.',
    messageNepali: 'तपाईं यो अनुरोधमा हुनुहुन्छ वा यसमा भएका व्यक्तिको नजिकको परिवार हुनुहुन्छ। यस शाखाका अर्का एडमिन वा अर्का सुपर एडमिनले जाँच्नुपर्छ।',
  });

  const childAccountId = linkReq.child_account_id ?? linkReq.linked_child_account_id ?? null;
  if (
    actorId === linkReq.parent_account_id ||
    actorId === childAccountId ||
    actorId === linkReq.proposer_account_id ||
    actorId === linkReq.decided_by
  ) {
    throw refused();
  }

  const accountRes = await tx.query<{ person_id: string | null }>(
    `SELECT ${accountPersonSql('reviewer')} AS person_id FROM user_accounts reviewer WHERE id = $1`,
    [actorId],
  );
  const reviewerPersonId = accountRes.rows[0]?.person_id ?? null;
  if (!reviewerPersonId) return;

  const childPersonId = linkReq.created_person_id ?? linkReq.child_person_id;
  for (const party of [linkReq.parent_person_id, childPersonId]) {
    if (!party) continue;
    if (reviewerPersonId === party) throw refused();
    const distance = await kinship.distance(reviewerPersonId, party, 1, poolClient);
    if (distance !== null && distance <= 1) throw refused();
  }
}
