import { connectedPeopleSql } from '../../database/repositories/family-door';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { getCurrentBsDate } from '@kashyap/localization';
import { accountPersonSql, selectedFamilySql } from '../../common/family/request-place';
import { livingMinorSql, accountMinorSql } from '../../common/privacy/known-minor';
import { hiddenPersonsSql } from '../../database/repositories/branch-wall';
import { confirmationBsYearSql, confirmationMinorSql } from './confirmation-birth-sql';
import { confirmationNameKeysSql } from './confirmation-name-sql';

/** Facts used only by neverAsked: bounded duplicate candidates and requester visibility. */
export function confirmationOlderCtesSql(family:string):string {
  const proposalNames=`SELECT DISTINCT r.id::text AS id,n.raw FROM candidates r CROSS JOIN LATERAL (VALUES(r.proposed_changes->>'primaryNameNepali'),(r.proposed_changes->>'primaryNameEnglish')) n(raw) WHERE r.relative_state IS NULL AND n.raw IS NOT NULL`;
  const connected=familiesConnectEnabled()?connectedPeopleSql('r.account_id'):'SELECT NULL::uuid AS person_id WHERE FALSE';
  const candidateNames=`SELECT DISTINCT n.person_id::text AS id,n.full_name AS raw FROM person_names n WHERE n.person_id IN (SELECT person_id FROM possible_duplicates)`;
  return `proposal_keys AS MATERIALIZED (${confirmationNameKeysSql(proposalNames)}),
    possible_duplicates AS MATERIALIZED (
      SELECT r.id AS request_id,hit.person_id FROM candidates r JOIN persons target ON target.id=r.target_person_id
      CROSS JOIN LATERAL (
        SELECT n.person_id FROM person_names n JOIN persons p ON p.id=n.person_id JOIN proposal_keys q ON q.id=r.id::text
        WHERE NOT p.is_archived AND p.family_id=${family}
          AND (n.name_key % q.nk OR n.phonetic_key % q.pk OR strpos(n.name_key,q.nk)>0 OR (n.name_key IS NULL AND n.full_name % q.raw))
        GROUP BY n.person_id ORDER BY max(GREATEST(similarity(n.name_key,q.nk),similarity(n.phonetic_key,q.pk),CASE WHEN n.name_key IS NULL THEN similarity(n.full_name,q.raw) ELSE 0 END)) DESC LIMIT 50
      ) hit WHERE r.relative_state IS NULL),
    duplicate_keys AS MATERIALIZED (${confirmationNameKeysSql(candidateNames)}),
    readers AS MATERIALIZED (
      SELECT DISTINCT r.requester_user_id AS account_id,${accountPersonSql('u')} AS person_id FROM candidates r JOIN user_accounts u ON u.id=r.requester_user_id WHERE r.relative_state IS NULL),
    circle_links AS MATERIALIZED (SELECT l.parent_id,l.child_id FROM parent_links l JOIN persons a ON a.id=l.parent_id AND NOT a.is_archived JOIN persons b ON b.id=l.child_id AND NOT b.is_archived
      WHERE l.family_id=${family} AND l.confidence='VERIFIED' AND l.parent_type IN ('BIOLOGICAL','ADOPTIVE')),
    circle_couples AS MATERIALIZED (SELECT s.person_id AS a,s.spouse_id AS b FROM spouse_links s JOIN persons a ON a.id=s.person_id AND NOT a.is_archived JOIN persons b ON b.id=s.spouse_id AND NOT b.is_archived
      WHERE s.family_id=${family} AND s.confidence='VERIFIED' AND (s.status IS NULL OR s.status IN ('CURRENT','WIDOWED'))
      UNION SELECT s.spouse_id,s.person_id FROM spouse_links s JOIN persons a ON a.id=s.person_id AND NOT a.is_archived JOIN persons b ON b.id=s.spouse_id AND NOT b.is_archived
      WHERE s.family_id=${family} AND s.confidence='VERIFIED' AND (s.status IS NULL OR s.status IN ('CURRENT','WIDOWED'))),
    close_people(account_id,id) AS (
      SELECT account_id,person_id FROM readers
      UNION SELECT r.account_id,l.parent_id FROM readers r JOIN circle_links l ON l.child_id=r.person_id
      UNION SELECT r.account_id,l.child_id FROM readers r JOIN circle_links l ON l.parent_id=r.person_id
      UNION SELECT r.account_id,c.b FROM readers r JOIN circle_couples c ON c.a=r.person_id
      UNION SELECT r.account_id,l.parent_id FROM readers r JOIN circle_links p ON p.child_id=r.person_id JOIN circle_links l ON l.child_id=p.parent_id
      UNION SELECT r.account_id,l.child_id FROM readers r JOIN circle_links p ON p.child_id=r.person_id JOIN circle_links l ON l.parent_id=p.parent_id
      UNION SELECT r.account_id,l.child_id FROM readers r JOIN circle_links p ON p.parent_id=r.person_id JOIN circle_links l ON l.parent_id=p.child_id),
    circle_up(account_id,id,depth) AS (
      SELECT account_id,person_id,0 FROM readers UNION SELECT u.account_id,l.parent_id,u.depth+1 FROM circle_up u JOIN circle_links l ON l.child_id=u.id
      WHERE u.depth<1+(SELECT value::int FROM application_settings WHERE setting_key='visibility.relatives_generations')),
    circle_down(account_id,id,room) AS (
      SELECT account_id,id,depth+1 FROM circle_up WHERE depth BETWEEN 1 AND (SELECT value::int FROM application_settings WHERE setting_key='visibility.relatives_generations')
      UNION SELECT d.account_id,l.child_id,d.room-1 FROM circle_down d JOIN circle_links l ON l.parent_id=d.id WHERE d.room>0),
    own_down(account_id,id) AS (SELECT account_id,person_id FROM readers UNION SELECT d.account_id,l.child_id FROM own_down d JOIN circle_links l ON l.parent_id=d.id),
    blood_near AS (SELECT account_id,id FROM circle_up UNION SELECT account_id,id FROM circle_down UNION SELECT account_id,id FROM own_down),
    reader_spouses AS (SELECT r.account_id,c.b AS id FROM readers r JOIN circle_couples c ON c.a=r.person_id),
    spouse_siblings AS (SELECT s.account_id,l.child_id AS id FROM reader_spouses s JOIN circle_links p ON p.child_id=s.id JOIN circle_links l ON l.parent_id=p.parent_id WHERE l.child_id<>s.id),
    relative_people AS (
      SELECT * FROM blood_near
      UNION SELECT n.account_id,c.b FROM blood_near n JOIN circle_couples c ON c.a=n.id JOIN readers r ON r.account_id=n.account_id WHERE n.id<>r.person_id
      UNION SELECT s.account_id,l.child_id FROM reader_spouses s JOIN circle_links l ON l.parent_id=s.id
      UNION SELECT s.account_id,l.parent_id FROM reader_spouses s JOIN circle_links l ON l.child_id=s.id
      UNION SELECT * FROM spouse_siblings
      UNION SELECT s.account_id,l.child_id FROM spouse_siblings s JOIN circle_links l ON l.parent_id=s.id
      UNION SELECT r.account_id,p.parent_id FROM readers r JOIN circle_links l ON l.parent_id=r.person_id JOIN circle_couples c ON c.a=l.child_id JOIN circle_links p ON p.child_id=c.b),
    requester_hidden AS MATERIALIZED (SELECT r.account_id,hidden.person_id FROM readers r CROSS JOIN LATERAL (${hiddenPersonsSql('r.account_id',true)}) hidden
      WHERE hidden.person_id NOT IN (SELECT person_id FROM (${connected}) connected)),
    visible_duplicates AS MATERIALIZED (
      SELECT DISTINCT d.request_id FROM possible_duplicates d JOIN candidates r ON r.id=d.request_id
      JOIN persons p ON p.id=d.person_id LEFT JOIN user_accounts person_account ON person_account.id=p.claimed_user_id
      JOIN persons target ON target.id=r.target_person_id JOIN readers reader ON reader.account_id=r.requester_user_id
      WHERE p.id<>r.target_person_id AND NOT p.is_archived
        AND NOT EXISTS(SELECT 1 FROM requester_hidden h WHERE h.account_id=reader.account_id AND h.person_id=p.id)
        AND (${duplicateVisibleSql()})
        AND (${duplicateScoreSql()})>=0.7)`;
}

function duplicateVisibleSql():string {
  return `(p.claimed_user_id=reader.account_id OR p.id=reader.person_id
    OR EXISTS(SELECT 1 FROM user_roles a WHERE a.user_id=reader.account_id AND (a.role IN ('SUPER_ADMIN','CENTRAL_ADMIN') OR (a.role IN ('BRANCH_ADMIN','BRANCH_VERIFIER') AND a.branch_id=p.branch_id)))
    OR (p.profile_visibility='PUBLIC' AND NOT ${livingMinorSql('p')})
    OR (p.profile_visibility IN ('PUBLIC','IMMEDIATE_FAMILY','RELATIVES','VERIFIED_COMMUNITY') AND EXISTS(SELECT 1 FROM close_people c WHERE c.account_id=reader.account_id AND c.id=p.id))
    OR (p.profile_visibility IN ('PUBLIC','RELATIVES','VERIFIED_COMMUNITY') AND NOT (${livingMinorSql('p')} OR (p.living_status<>'DECEASED' AND ${accountMinorSql('person_account')}))
      AND EXISTS(SELECT 1 FROM user_roles a WHERE a.user_id=reader.account_id AND a.role IN ('VERIFIED_MEMBER','BRANCH_VERIFIER','BRANCH_ADMIN','CENTRAL_ADMIN','SUPER_ADMIN'))
      AND EXISTS(SELECT 1 FROM relative_people c WHERE c.account_id=reader.account_id AND c.id=p.id)))`;
}

function duplicateScoreSql():string {
  const year=confirmationBsYearSql("r.proposed_changes->>'birthDateBs'","r.proposed_changes->>'birthYearBs'");
  const diff=`CASE WHEN p.birth_year_bs IS NOT NULL THEN abs(${year}-p.birth_year_bs) WHEN p.birth_date_ad IS NOT NULL THEN LEAST(abs(extract(year FROM p.birth_date_ad)-(${year}-57)),abs(extract(year FROM p.birth_date_ad)-(${year}-56))) END`;
  return `round(LEAST(0.99,GREATEST(0.1,
    COALESCE((SELECT max(0.6*GREATEST(similarity(q.gk,k.gk),GREATEST(0,similarity(q.gp,k.gp)-0.05))
      +0.1*CASE WHEN q.fk='' OR k.fk='' THEN 0 WHEN q.fk=k.fk THEN 1 ELSE GREATEST(similarity(q.fk,k.fk),similarity(q.fp,k.fp)) END)
      FROM proposal_keys q CROSS JOIN duplicate_keys k WHERE q.id=r.id::text AND k.id=p.id::text),0)
    +CASE WHEN ${diff}=0 THEN 0.25 WHEN ${diff}<=2 THEN 0.15 WHEN ${diff}>10 THEN -0.3 ELSE 0 END
    +CASE WHEN p.branch_id=target.branch_id THEN 0.15 ELSE 0 END
    -CASE WHEN r.proposed_changes->>'gender' IN ('MALE','FEMALE') AND p.gender IN ('MALE','FEMALE') AND r.proposed_changes->>'gender'<>p.gender::text THEN 0.4 ELSE 0 END
    ))::numeric,2)`;
}

export function confirmationOlderSql():string {
  const first=(value:string)=>`split_part(regexp_replace(lower(regexp_replace(normalize(COALESCE(${value},''),NFC),'^[[:space:]]+|[[:space:]]+$','','g')),'[[:space:]]+',' ','g'),' ',1)`;
  const wanted=`ARRAY[${first("r.proposed_changes->>'primaryNameNepali'")},${first("r.proposed_changes->>'primaryNameEnglish'")}]`;
  const changes='r.proposed_changes';
  const born=roughYearSql(changes);
  const died=confirmationBsYearSql(`${changes}->>'deathDateBs'`,`${changes}->>'deathYearBs'`);
  const targetBorn=`COALESCE(${confirmationBsYearSql('target.birth_date_bs','target.birth_year_bs::text')},extract(year FROM target.birth_date_ad)::int+57)`;
  const year=getCurrentBsDate()?.year??Number(new Date(Date.now()+20700000).toISOString().slice(0,4))+57;
  return `(NOT EXISTS(SELECT 1 FROM visible_duplicates duplicate WHERE duplicate.request_id=r.id)
    AND EXISTS(SELECT 1 FROM persons target LEFT JOIN user_accounts target_account ON target_account.id=target.claimed_user_id
      WHERE target.id=r.target_person_id AND NOT target.is_archived
      AND (${born} IS NULL OR (${born}<=${year} AND (${changes}->>'livingStatus'='DECEASED' OR ${year}-${born}<=120)))
      AND (${died} IS NULL OR (${died}<=${year} AND (${born} IS NULL OR ${died}>=${born})))
      AND (r.request_type='ADD_SPOUSE' OR ${born} IS NULL OR ${targetBorn} IS NULL OR
        CASE WHEN r.request_type='ADD_CHILD' THEN ${born}-${targetBorn} ELSE ${targetBorn}-${born} END BETWEEN 15 AND 60)
      AND (r.request_type<>'ADD_PARENT' OR ((SELECT count(*) FROM parent_links l WHERE l.child_id=target.id AND l.parent_type='BIOLOGICAL')<=1
        AND NOT EXISTS(SELECT 1 FROM parent_links l JOIN persons parent ON parent.id=l.parent_id WHERE l.child_id=target.id AND l.parent_type='BIOLOGICAL'
          AND (parent.gender NOT IN ('MALE','FEMALE') OR COALESCE(${changes}->>'gender','') NOT IN ('MALE','FEMALE') OR parent.gender::text=${changes}->>'gender'))))
      AND (r.request_type<>'ADD_SPOUSE' OR (NOT EXISTS(SELECT 1 FROM spouse_links s WHERE (s.person_id=target.id OR s.spouse_id=target.id) AND s.status='CURRENT')
        AND ${confirmationMinorSql('target.birth_date_ad',confirmationBsYearSql('target.birth_date_bs','target.birth_year_bs::text'),'target_account.unlinked_profile')} IS NOT TRUE
        AND ${confirmationMinorSql(`CASE WHEN ${changes}->>'birthDateAd' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN (${changes}->>'birthDateAd')::date END`,confirmationBsYearSql(`${changes}->>'birthDateBs'`,`${changes}->>'birthYearBs'`),"'{}'::jsonb")} IS NOT TRUE)))
    AND NOT EXISTS(SELECT 1 FROM edges e JOIN person_names n ON n.person_id=e.b
      WHERE e.a=r.target_person_id AND e.rel=CASE r.request_type WHEN 'ADD_PARENT' THEN 'PARENT' WHEN 'ADD_CHILD' THEN 'CHILD' ELSE 'SPOUSE' END
        AND ${first('n.full_name')}<>'' AND ${first('n.full_name')}=ANY(${wanted}))
    AND NOT EXISTS(SELECT 1 FROM genealogy_change_requests earlier WHERE earlier.id<>r.id AND earlier.request_type=r.request_type
      ${selectedFamilySql() ? `AND EXISTS(SELECT 1 FROM persons earlier_target JOIN persons current_target ON current_target.family_id=earlier_target.family_id
        WHERE earlier_target.id=earlier.target_person_id AND current_target.id=r.target_person_id)` : ''}
      AND (earlier.relative_state IN ('OBJECTED','ADMIN') OR earlier.status='REJECTED')
      AND (earlier.target_person_id=r.target_person_id OR earlier.requester_user_id=r.requester_user_id)
      AND ((${first("earlier.proposed_changes->>'primaryNameNepali'")}<>'' AND ${first("earlier.proposed_changes->>'primaryNameNepali'")}=ANY(${wanted}))
        OR (${first("earlier.proposed_changes->>'primaryNameEnglish'")}<>'' AND ${first("earlier.proposed_changes->>'primaryNameEnglish'")}=ANY(${wanted})))))`;
}

function roughYearSql(changes:string):string {
  return `COALESCE(${confirmationBsYearSql(`${changes}->>'birthDateBs'`,`${changes}->>'birthYearBs'`)},CASE WHEN ${changes}->>'birthDateAd' ~ '^[0-9]{4}' THEN substring(${changes}->>'birthDateAd',1,4)::int+57 END)`;
}
