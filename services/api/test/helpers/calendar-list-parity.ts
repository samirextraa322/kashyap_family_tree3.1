import type { CalendarEventDetailDto } from '@kashyap/contracts';
import type { AuthenticatedUser } from '../../src/modules/auth';
import { CalendarService } from '../../src/modules/calendar/calendar.service';
import { withDeviceLocal } from '../../src/modules/calendar/calendar-local-time';

/** Compare serialized bytes, including omitted fields and object/array order, to event-page readers.
 * Page-only chat/change/notice extras are intentionally absent from both sides. */
export async function expectCalendarListParity(service:CalendarService,actor:AuthenticatedUser,
  options?:Parameters<CalendarService['listEvents']>[1]) {
  const actual=await service.listEvents(actor,options);
  const native=[];
  for(const event of actual)native.push(await service.getEvent(event.id,actor));
  const withInviters=Reflect.get(service,'withInviters') as
    (events:CalendarEventDetailDto[],viewer:AuthenticatedUser)=>Promise<CalendarEventDetailDto[]>;
  const expected=await withInviters.call(service,native.map(e=>withDeviceLocal(e,options?.tz)),actor);
  expect(JSON.stringify(actual)).toBe(JSON.stringify(expected));
  return actual;
}
