import type { PoolClient } from 'pg';
import type { DatabaseService } from '../../database/database.service';
import { branchHiddenSql } from '../../database/repositories/branch-wall';
import { inFamilySql } from '../../database/repositories/families';
import { memberNameFromRow, memberNameRowsSql, MemberNameRow } from './member-names';

export interface ReviewAnswerSummary {
  name: { ne?: string; en?: string };
  answer: 'YES' | 'NO' | 'ASK';
}

/** Call only after the existing detail authorization, never to discover a case. */
export async function reviewAnswerSummary(db: DatabaseService, viewer: string,
  reviewer: string | null | undefined, answer: ReviewAnswerSummary['answer'] | undefined,
  client?: PoolClient): Promise<ReviewAnswerSummary | undefined> {
  if (!reviewer || !answer) return undefined;
  const rows = (await db.query<MemberNameRow>(`WITH hidden AS (${branchHiddenSql('$2::uuid')})
    SELECT n.* FROM (${memberNameRowsSql()}) n CROSS JOIN hidden h
    WHERE NOT (n.id=ANY(h.accounts))
      AND (n.person->>'id')::uuid IN (SELECT p.id FROM persons p WHERE ${inFamilySql('$2::uuid', 'p.family_id')})`,
    [[reviewer], viewer, false], client)).rows;
  const who = rows[0] && memberNameFromRow(rows[0], viewer);
  if (!who || (!who.nepali && !who.english && !who.name)) return undefined;
  return { answer, name: {
    ...(who.nepali ? { ne: who.nepali } : {}),
    ...((who.english || who.name) ? { en: who.english || who.name! } : {}),
  } };
}
