/** Request-local bulk inputs for the existing event renderer. No per-event database calls. */
import { Role } from '@kashyap/contracts';
import { accountPersonSql, selectedRoleSql, requestPlace } from '../../common/family/request-place';
import { branchHiddenSql, type BranchHidden } from '../../database/repositories/branch-wall';
import { DatabaseService } from '../../database/database.service';
import { type AuthenticatedUser } from '../auth';
import { NO_CIRCLES, viewerCircleDataSql, viewerCircles, type ViewerCircleData, type ViewerContext } from '../genealogy';
import { CalendarAudienceService, nameSubjectsSql } from './calendar-audience.service';
import { buildViewerContext } from './calendar-audience-presets';
import { invitationSql, countsSql, proxiesSql, selectionSql, invitedIdsSql, calendarCanManageSql } from './calendar-detail-sql';
import { bothNamesOf, bothNamesSql, type BothNames } from './calendar-event-view';
import { proxyCandidatesSql, proxyViewerSql, proxyViewerOf, pickDualNames, type DualNames, type ProxyCandidateRow, type ProxyPersonVisibilityRow, type PersonNameRow } from './calendar-proxy';

export interface CalendarInvitation extends Pick<ProxyCandidateRow,
  'pp_id'|'pp_branch_id'|'pp_living_status'|'pp_birth_date_ad'|'pp_birth_date_bs'|'pp_birth_year_bs'|
  'pp_is_minor_protected'|'pp_is_archived'|'pp_profile_visibility'|'pp_claimed_user_id'> {
  rsvp_status: string; party_size: number|null; proxy_by: string|null;
}
interface RsvpProxy {personId:string|null;userId:string|null;response:string;proxyBy:string;proxyByName:string;byPersonId?:string|null}
interface Counts {going:number;maybe:number;declined:number;awaiting:number}
export interface CalendarDetailData {
  invitation: CalendarInvitation|undefined;
  canManage: boolean;
  behind: BranchHidden;
  selection: unknown;
  counts: Counts|undefined;
  proxies: RsvpProxy[]|undefined;
  invitedUserIds: string[]|undefined;
  dualNames: Map<string,DualNames>;
}
interface DetailRow {
  id:string; invitation:CalendarInvitation|null; can_manage:boolean; selection:unknown;
  counts:Counts|null; proxies:RsvpProxy[]|null; invited_ids:Array<{invited_user_id:string|null}>|null;
}
interface HostRow {id:string;person_id:string;reader_person_id:string|null}
interface ViewerRow {
  person_id:string|null;roles:string[];assignments:Array<{role:Role;branchId:string|null}>;name_roles:string[];
}
interface PageProjection {
  details:DetailRow[]; candidates:ProxyCandidateRow[]; viewer:ViewerRow|null;
  hosts:HostRow[]; people:ProxyPersonVisibilityRow[]; names:Array<PersonNameRow & {full_name:string}>;
  proxy_circles:ViewerCircleData; name_circles:ViewerCircleData; behind:BranchHidden;
}
export const inviterHostsSql = (hosts:string,user:string) => `SELECT u.id,${accountPersonSql('u')} AS person_id,
      (SELECT ${accountPersonSql('reader')} FROM user_accounts reader WHERE reader.id=${user}) AS reader_person_id
      FROM user_accounts u WHERE u.id=ANY(${hosts}) AND ${accountPersonSql('u')} IS NOT NULL AND u.deleted_at IS NULL`;

/** Every subprojection is the canonical event-page query, with event expressions in place of $1.
 * The only event input is a bounded uuid array; array aggregates preserve each query's ORDER BY. */
export function calendarPageSql():string {
  return `WITH events AS MATERIALIZED (SELECT e.*,${calendarCanManageSql('e','$2')} AS can_manage
      FROM calendar_events e WHERE e.id=ANY($1::uuid[])),
    viewer AS MATERIALIZED (${proxyViewerSql().replaceAll('$1','$2')}),
    behind AS MATERIALIZED (${branchHiddenSql('$2::uuid')}),
    details AS MATERIALIZED (
      SELECT e.id,e.can_manage,
        (SELECT to_jsonb(i) FROM (${invitationSql('e.id','$2')}) i) AS invitation,
        CASE WHEN e.can_manage AND e.audience_preview_id IS NOT NULL
          THEN (SELECT selection FROM (${selectionSql('e.audience_preview_id')}) selection) END AS selection,
        CASE WHEN e.host_user_id=$2 AND e.recurrence_rule_id IS NULL
          THEN (SELECT to_jsonb(c) FROM (${countsSql('e.id','behind.accounts','behind.persons')}) c) END AS counts,
        CASE WHEN e.can_manage THEN COALESCE((SELECT jsonb_agg(p) FROM (${proxiesSql('e.id')}) p),'[]'::jsonb) END AS proxies,
        CASE WHEN e.can_manage THEN COALESCE((SELECT jsonb_agg(i) FROM (${invitedIdsSql('e.id')}) i),'[]'::jsonb) END AS invited_ids
      FROM events e CROSS JOIN behind),
    candidates AS MATERIALIZED (${proxyCandidatesSql().replace('e.id = ANY($1::uuid[])',
      "e.id = ANY($1::uuid[]) AND e.lifecycle_state='ACTIVE' AND e.recurrence_rule_id IS NULL")}),
    hosts AS MATERIALIZED (${inviterHostsSql('ARRAY(SELECT DISTINCT host_user_id FROM events WHERE host_user_id<>$2)','$2')}),
    ids AS MATERIALIZED (
      SELECT person_id AS id FROM hosts UNION SELECT id FROM candidates
      UNION SELECT "proxyByPersonId" FROM candidates
      UNION SELECT (invitation->>'pp_id')::uuid FROM details
      UNION SELECT (p->>'byPersonId')::uuid FROM details CROSS JOIN LATERAL jsonb_array_elements(proxies) p),
    people AS MATERIALIZED (${nameSubjectsSql('ARRAY(SELECT id FROM ids WHERE id IS NOT NULL)')}),
    names AS MATERIALIZED (${bothNamesSql('ARRAY(SELECT id FROM ids WHERE id IS NOT NULL)')}),
    circle_inputs AS (SELECT CASE WHEN $2::uuid=$5::uuid THEN $6::uuid ELSE v.person_id END AS person_id,EXISTS(SELECT 1 FROM unnest(v.roles) role WHERE role NOT IN ('GUEST','REGISTERED_USER')) AS verified FROM viewer v)
    SELECT COALESCE((SELECT jsonb_agg(d) FROM details d),'[]'::jsonb) AS details,
      COALESCE((SELECT jsonb_agg(c) FROM candidates c),'[]'::jsonb) AS candidates,
      (SELECT to_jsonb(v) || jsonb_build_object('name_roles',ARRAY(SELECT role FROM user_roles r WHERE r.user_id=$2${selectedRoleSql('r')})) FROM viewer v) AS viewer,
      COALESCE((SELECT jsonb_agg(h) FROM hosts h),'[]'::jsonb) AS hosts,
      COALESCE((SELECT jsonb_agg(p) FROM people p),'[]'::jsonb) AS people,
      COALESCE((SELECT jsonb_agg(n) FROM names n),'[]'::jsonb) AS names,
      (SELECT to_jsonb(b) FROM behind b) AS behind,
      (SELECT to_jsonb(c) FROM circle_inputs v CROSS JOIN LATERAL (${viewerCircleDataSql('v.person_id','v.verified','$3::int','$4::int')}) c) AS proxy_circles,
      (SELECT to_jsonb(c) FROM circle_inputs v CROSS JOIN LATERAL (${viewerCircleDataSql('v.person_id','TRUE','$3::int','$4::int')}) c) AS name_circles`;
}

export async function loadCalendarPage(db:DatabaseService,ids:readonly string[],actor:AuthenticatedUser,
  audiences:CalendarAudienceService,reach:{relativesGenerations:number;lineGenerations:number|null},withProxyCircles:boolean) {
  const place=requestPlace();
  const data=(await db.query<PageProjection>(calendarPageSql(),[[...ids],actor.id,reach.relativesGenerations,
    reach.lineGenerations,place?.accountId??null,place?.personId??null])).rows[0];
  const dualNames=new Map<string,DualNames>();
  for(const id of new Set(data.people.map(p=>p.id)))dualNames.set(id,pickDualNames(data.names,id));
  const bothNames=bothNamesOf(data.names);
  const viewer=data.viewer?await proxyViewerOf(data.viewer,actor.id):undefined;
  const circlePerson=place?.accountId===actor.id?place.personId:data.viewer?.person_id;
  if(viewer&&withProxyCircles){
    viewer.personId=circlePerson??undefined;
    viewer.circles=viewer.personId?viewerCircles(viewer.personId,Boolean(viewer.isVerifiedMember),reach,data.proxy_circles):NO_CIRCLES;
  }
  const nameViewer=(roles:string[]):ViewerContext=>{
    const v=buildViewerContext(actor.id,circlePerson??null,roles);
    v.circles=v.personId?viewerCircles(v.personId,true,reach,data.name_circles):NO_CIRCLES;
    return v;
  };
  const proxyShown=audiences.namesShownIn(nameViewer(data.viewer?.name_roles??[]),data.people);
  const hostShown=audiences.namesShownIn(nameViewer(actor.roles),data.people);
  const invitedBy=new Map<string,BothNames>();
  for(const host of data.hosts){
    const names=hostShown.has(host.person_id)?bothNames.get(host.person_id):undefined;
    if(names)invitedBy.set(host.id,names);
  }
  const details=new Map<string,CalendarDetailData>();
  for(const d of data.details){
    const proxies=d.proxies?.map(p=>{
      return {personId:p.personId,userId:p.userId,response:p.response,proxyBy:p.proxyBy,
        proxyByName:p.proxyBy!==actor.id&&!(p.byPersonId&&proxyShown.has(p.byPersonId))?'Member':p.proxyByName};
    });
    details.set(d.id,{
      invitation:d.invitation??undefined,canManage:d.can_manage,behind:data.behind,
      selection:d.selection??undefined,
      counts:d.counts?{going:d.counts.going,maybe:d.counts.maybe,declined:d.counts.declined,awaiting:d.counts.awaiting}:undefined,proxies,
      invitedUserIds:d.invited_ids?.map(i=>i.invited_user_id).filter((id):id is string=>Boolean(id)),dualNames,
    });
  }
  return {details,invitedBy,proxy:{candidates:data.candidates,viewer,names:dualNames}};
}
