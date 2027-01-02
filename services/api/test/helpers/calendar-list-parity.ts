import type { CalendarEventDetailDto } from '@kashyap/contracts';
import type { DatabaseService } from '../../src/database/database.service';
import type { AuthenticatedUser } from '../../src/modules/auth';
import type { CalendarAudienceService } from '../../src/modules/calendar/calendar-audience.service';
import { namesByPerson } from '../../src/modules/calendar/calendar-event-view';
import { withDeviceLocal } from '../../src/modules/calendar/calendar-local-time';
import { inviterHostsSql } from '../../src/modules/calendar/calendar-page';
import { CalendarService } from '../../src/modules/calendar/calendar.service';

/**
 * Compare serialized bytes, including omitted fields and object/array order, to the per-event reader.
 * TRIPS-103: the event page now uses the list's own projection, so the reference is built here from the renderer
 * that writes still use (`detail`, one event at a time) and the "Invited by" rule, and stays independent of it.
 * Page-only chat/change/notice extras are intentionally absent from both sides.
 */
export async function expectCalendarListParity(service:CalendarService,actor:AuthenticatedUser,
  options?:Parameters<CalendarService['listEvents']>[1]) {
  const actual=await service.listEvents(actor,options);
  const db=Reflect.get(service,'db') as DatabaseService;
  const audiences=Reflect.get(service,'audiences') as CalendarAudienceService;
  const detail=Reflect.get(service,'detail') as (event:unknown,userId:string)=>Promise<CalendarEventDetailDto>;
  const native:CalendarEventDetailDto[]=[];
  for(const event of actual){
    const row=(await db.query('SELECT * FROM calendar_events WHERE id=$1',[event.id])).rows[0];
    native.push(withDeviceLocal(await detail.call(service,row,actor.id),options?.tz));
  }
  const others=[...new Set(native.filter(e=>e.createdByUserId!==actor.id).map(e=>e.createdByUserId))];
  let expected=native;
  if(others.length){
    const hosts=(await db.query(inviterHostsSql('$1::uuid[]','$2'),[others,actor.id])).rows as Array<{id:string;person_id:string;reader_person_id:string|null}>;
    const shown=await audiences.namesShownTo({userId:actor.id,personId:hosts[0]?.reader_person_id??null,roles:actor.roles},hosts.map(h=>h.person_id),db);
    const names=await namesByPerson(db,[...shown]);
    const byHost=new Map(hosts.map(h=>[h.id,names.get(h.person_id)]));
    expected=native.map(e=>{const name=byHost.get(e.createdByUserId);return name?{...e,invitedBy:name}:e;});
  }
  expect(JSON.stringify(actual)).toBe(JSON.stringify(expected));
  return actual;
}
