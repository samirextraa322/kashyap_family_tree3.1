import { CulturalQuestionsService, nepalWeek } from '../src/modules/cultural-rules/cultural-questions.service';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';

describe('Question of the week', () => {
  // 3 January 2026 is a Saturday; Nepal reaches Sunday at 18:15 UTC.
  const saturdayLate = new Date('2026-01-03T18:14:59Z');
  const sundayStart = new Date('2026-01-03T18:15:00Z');
  const rows = ['a', 'b', 'c'].map((id) => ({ id, textNepali: id, textEnglish: null, isActive: true }));
  const service = new CulturalQuestionsService({ query: async () => ({ rows }) } as unknown as DatabaseService, {} as AuditOutboxRepository);
  const id = async (at: Date) => (await service.thisWeek(at)).question?.id;

  it('changes at Sunday midnight in Nepal, not in UTC', () => {
    expect(nepalWeek(sundayStart)).toBe(nepalWeek(saturdayLate) + 1);
    expect(nepalWeek(new Date('2026-01-10T18:14:59Z'))).toBe(nepalWeek(sundayStart));
    expect(nepalWeek(new Date('2026-01-04T00:00:00Z'))).toBe(nepalWeek(sundayStart));
  });

  it('moves through the active questions in order and starts again', async () => {
    const weeks = [0, 1, 2, 3].map((n) => new Date(sundayStart.getTime() + n * 7 * 86400000));
    const seen = await Promise.all(weeks.map(id));
    const start = rows.findIndex((r) => r.id === seen[0]);
    expect(seen).toEqual([0, 1, 2, 3].map((n) => rows[(start + n) % 3].id));
    expect(await id(saturdayLate)).not.toBe(seen[0]);
  });

  it('gives someone who has answered this week the next one they have not, and nothing when all are done', async () => {
    const at = sundayStart;
    const now = (await service.thisWeek(at)).question!.id;
    const start = rows.findIndex((r) => r.id === now);
    const next = (skip: string[]) => service.thisWeek(at, skip.join(',')).then((r) => r.question?.id ?? null);
    expect(await next([now])).toBe(rows[(start + 1) % 3].id);
    expect(await next([now, rows[(start + 1) % 3].id])).toBe(rows[(start + 2) % 3].id);
    expect(await next(rows.map((r) => r.id))).toBeNull();
    expect(await next(['not-a-question'])).toBe(now);
  });
});
