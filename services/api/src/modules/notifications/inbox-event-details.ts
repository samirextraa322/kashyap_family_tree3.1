import type { DatabaseService } from '../../database/database.service';
import { pureRequestRead } from '../../database/request-query-budget';
import { memberNames, memberNameRowsSql, memberNameFromRow, type MemberNameRow } from '../../common/names/member-names';
import { eventNoticeDetails, eventNoticeRowsSql, eventNoticeDetailsFromRows, type EventNoticeRow } from '../calendar';

/** These two independent projections share one physical trip. Their JSON columns
 * contain no pg Date/numeric result values requiring a different decoder.
 * The unchanged renderers still enforce name and earlier-invitation visibility.
 */
export async function inboxEventDetails(
  db: DatabaseService, accounts: string[], notices: Array<{id:string;eventId:string;action:string}>, viewer: string,
) {
  if (!accounts.length || !notices.length) {
    const [names, details] = await Promise.all([memberNames(db, accounts, viewer), eventNoticeDetails(db, notices, viewer)]);
    return {names, details};
  }
  const row = (await pureRequestRead(() => db.query<{names: MemberNameRow[]; events: EventNoticeRow[]}>(
    `SELECT COALESCE((SELECT json_agg(n) FROM (${memberNameRowsSql()}) n),'[]'::json) AS names,
      COALESCE((SELECT json_agg(e) FROM (${eventNoticeRowsSql('$4', '$2', '$5')}) e),'[]'::json) AS events`,
    [[...new Set(accounts)], viewer, false, [...new Set(notices.map(n=>n.eventId))],
      [...new Set(notices.filter(n=>n.action==='CALENDAR_EVENT_UPDATED').map(n=>n.eventId))]],
  ))).rows[0];
  const names = new Map((row?.names ?? []).flatMap(n => {
    const name = memberNameFromRow(n, viewer);
    return name ? [[n.id, name] as const] : [];
  }));
  return {names, details: eventNoticeDetailsFromRows(row?.events ?? [], notices, viewer)};
}
