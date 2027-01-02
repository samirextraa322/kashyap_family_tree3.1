/**
 * DAYS-116: lists of plain names to start an event from. The built-in ones are suggestions the organizer changes as
 * they like: they state no rule, no fast, no lunar day and nothing about what any community does. A family can keep
 * its own list: names, order and days after the first, never people or places.
 */
import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import {
  EVENT_DAYS_ERROR_CODES as CODES, EventTemplateDayDto, EventTemplateDto, EventTemplatesDto, MAX_EVENT_DAYS, MAX_EVENT_TEMPLATES,
} from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { lockContentActor } from '../../common/family/content-actor';
import { familyForWrite } from '../../database/repositories/families';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { calendarManagementGrantSql } from './calendar-detail-sql';
import { CalendarService } from './calendar.service';

const day = (nameNepali: string, nameEnglish: string, offsetDays: number): EventTemplateDayDto => ({ nameNepali, nameEnglish, offsetDays });
const builtIn = (key: NonNullable<EventTemplateDto['key']>, nameNepali: string, nameEnglish: string, days: EventTemplateDayDto[]): EventTemplateDto =>
  ({ id: null, key, nameNepali, nameEnglish, days, canDelete: false });

export const BUILT_IN_EVENT_TEMPLATES: readonly EventTemplateDto[] = [
  builtIn('WEDDING_1_DAY', 'विवाह, १ दिन', 'Wedding, 1 day', [day('विवाह', 'Wedding', 0), day('भोज', 'Feast', 0)]),
  builtIn('WEDDING_2_DAYS', 'विवाह, २ दिन', 'Wedding, 2 days', [day('विवाह', 'Wedding', 0), day('भोज', 'Feast', 1)]),
  builtIn('WEDDING_4_DAYS', 'विवाह, ४ दिन', 'Wedding, 4 days', [
    day('आफन्त भेला', 'Family gathering', 0), day('तयारी', 'Preparations', 1), day('विवाह', 'Wedding', 2), day('भोज', 'Feast', 3)]),
  builtIn('BRATABANDHA', 'ब्रतबन्ध', 'Bratabandha', [day('तयारी', 'Preparations', 0), day('ब्रतबन्ध', 'Bratabandha', 1), day('भोज', 'Feast', 1)]),
  builtIn('EMPTY', 'खाली सूची', 'Empty list', []),
];

interface TemplateRow { id: string; name: string; days: EventTemplateDayDto[]; can_delete: boolean }
/** The family's words are one text; it is shown whichever language the app is in. */
const own = (row: TemplateRow): EventTemplateDto =>
  ({ id: row.id, nameNepali: row.name, nameEnglish: row.name, days: row.days, canDelete: row.can_delete });

/** Who may delete: whoever saved it, or an admin of that family. */
const mayDeleteSql = (t: string, user: string) => `(${t}.saved_by=${user} OR ${calendarManagementGrantSql(user, 'NULL::uuid', `${t}.family_id`)})`;

@Injectable()
export class EventTemplatesService {
  constructor(private readonly db: DatabaseService, private readonly calendar: CalendarService) {}

  async list(userId: string, familyId?: string): Promise<EventTemplatesDto> {
    return this.db.transaction(async (client) => {
      await lockContentActor(client);
      // A family's list is read by whoever may make its events; anybody else gets the suggestions only.
      let family: string;
      try {
        await this.calendar.assertMayMakeFamilyEvents(userId, client);
        family = await familyForWrite(client, userId, { familyId: familyId ? uuid(familyId, 'family') : null });
      } catch (error) {
        if (error instanceof ForbiddenException || (error as { status?: number }).status === 422) return { builtIn: [...BUILT_IN_EVENT_TEMPLATES], family: [] };
        throw error;
      }
      const rows = (await client.query<TemplateRow>(
        `SELECT t.id,t.name,t.days,${mayDeleteSql('t', '$2')} AS can_delete FROM event_day_templates t
          WHERE t.family_id=$1 ORDER BY t.created_at DESC,t.id LIMIT $3`, [family, userId, MAX_EVENT_TEMPLATES])).rows;
      return { builtIn: [...BUILT_IN_EVENT_TEMPLATES], family: rows.map(own) };
    });
  }

  async save(userId: string, input: unknown): Promise<EventTemplateDto> {
    allowedFields(input, ['familyId', 'name', 'days']);
    const body = input as { familyId?: unknown; name?: unknown; days?: unknown };
    const invalid = (message: string) => new BadRequestException({ errorCode: CODES.INVALID, message });
    const name = textField(body.name, 'Name', 100).trim();
    if (!name) throw invalid('Give the list a name');
    if (!Array.isArray(body.days) || body.days.length < 1 || body.days.length > MAX_EVENT_DAYS) throw invalid(`Give 1 to ${MAX_EVENT_DAYS} days`);
    const days: EventTemplateDayDto[] = body.days.map((item: unknown) => {
      allowedFields(item, ['nameNepali', 'nameEnglish', 'offsetDays']);
      const raw = item as { nameNepali?: unknown; nameEnglish?: unknown; offsetDays?: unknown };
      const word = (value: unknown) => value === undefined || value === null || value === '' ? null : textField(value, 'Name', 100, 0).trim() || null;
      const nameNepali = word(raw.nameNepali), nameEnglish = word(raw.nameEnglish);
      if (!nameNepali && !nameEnglish) throw invalid('Each day needs a name');
      if (typeof raw.offsetDays !== 'number' || !Number.isInteger(raw.offsetDays) || raw.offsetDays < 0 || raw.offsetDays > 60) throw invalid('offsetDays is 0 to 60');
      return { nameNepali, nameEnglish, offsetDays: raw.offsetDays };
    });
    return this.db.transaction(async (client) => {
      await lockContentActor(client);
      await this.calendar.assertMayMakeFamilyEvents(userId, client);
      const family = await familyForWrite(client, userId, { familyId: body.familyId ? uuid(body.familyId, 'family') : null });
      // Two people saving at once may not both slip past the limit.
      await client.query("SELECT pg_advisory_xact_lock(hashtextextended('event-templates:' || $1::text, 0))", [family]);
      const kept = (await client.query<{ n: number }>('SELECT count(*)::int AS n FROM event_day_templates WHERE family_id=$1', [family])).rows[0].n;
      if (kept >= MAX_EVENT_TEMPLATES) throw new ConflictException({ errorCode: CODES.TEMPLATE_LIMIT, message: 'The family keeps too many lists; delete one first' });
      const row = (await client.query<TemplateRow>(
        `INSERT INTO event_day_templates(family_id,name,days,saved_by) VALUES($1,$2,$3::jsonb,$4) RETURNING id,name,days,TRUE AS can_delete`,
        [family, name, JSON.stringify(days), userId])).rows[0];
      return own(row);
    });
  }

  async remove(userId: string, templateId: string): Promise<{ deleted: true }> {
    const id = uuid(templateId, 'template');
    const notFound = () => new NotFoundException({ errorCode: CODES.TEMPLATE_NOT_FOUND, message: 'List not found' });
    return this.db.transaction(async (client) => {
      await lockContentActor(client);
      const row = (await client.query<{ family_id: string; may: boolean }>(
        `SELECT t.family_id,${mayDeleteSql('t', '$2')} AS may FROM event_day_templates t WHERE t.id=$1 FOR UPDATE`, [id, userId])).rows[0];
      if (!row) throw notFound();
      // Another family's list is as unknown as a deleted one.
      await this.calendar.assertMayMakeFamilyEvents(userId, client);
      try { await familyForWrite(client, userId, { familyId: row.family_id }); } catch { throw notFound(); }
      if (!row.may) throw new ForbiddenException('Only whoever saved this list, or a family admin, may delete it');
      await client.query('DELETE FROM event_day_templates WHERE id=$1', [id]);
      return { deleted: true as const };
    });
  }
}
