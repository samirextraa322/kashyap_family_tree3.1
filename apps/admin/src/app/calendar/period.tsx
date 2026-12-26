'use client';

import { useEffect, useRef, useState } from 'react';
import { ApiClient } from '../../lib/api-client';
import { formatBsDate, formatEnumLabel } from '../../lib/format';
import { Alert, Button, Card, CardContent, CardHeader, CardTitle, Field, Input, Select } from '../../components/ui';

type PeriodPage = {
  period: {
    source: string;
    view: string;
    date: string;
    daysInMonth: number;
    previousDate: string | null;
    nextDate: string | null;
  };
  days: { date: string; count: number }[];
  undatedCount: number;
  items: Array<{
    id: string;
    title: string;
    displayDate?: string | null;
    startsAt?: string | null;
    solarDate?: string | null;
    tithiYearBs?: number | null;
    tithiMonthBs?: number | null;
    tithiPaksha?: string | null;
    tithiNumber?: number | null;
    eventType?: string;
    lifecycleState?: string;
    description?: string | null;
  }>;
  nextBefore: string | null;
};

export function CalendarPeriod({ token }: { token: string }) {
  const [source, setSource] = useState('AD');
  const [view, setView] = useState('MONTH');
  const [date, setDate] = useState(
    new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Kathmandu',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }).format(new Date()),
  );
  const [storedPage, setPage] = useState<PeriodPage | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const generation = useRef(0);
  const session = useRef(token);
  const loadedToken = useRef(token);
  session.current = token;
  const page = loadedToken.current === token ? storedPage : null;

  async function load(nextView = view, nextDate = date, before?: string) {
    const request = ++generation.current;
    const auth = token;
    setBusy(true);
    setError('');
    setPage(null);
    setView(nextView);
    setDate(nextDate);
    try {
      const query = new URLSearchParams({
        source,
        view: nextView,
        date: nextDate,
        ...(before ? { before } : {}),
      });
      const result = (await ApiClient.calendarRequest(token, `period?${query}`)) as PeriodPage;
      if (generation.current === request && session.current === auth) {
        loadedToken.current = auth;
        setPage(result);
      }
    } catch (e) {
      if (generation.current === request && session.current === auth) setError((e as Error).message);
    } finally {
      if (generation.current === request && session.current === auth) setBusy(false);
    }
  }

  function clear() {
    generation.current++;
    setPage(null);
    setBusy(false);
    setError('');
  }

  useEffect(() => {
    clear();
    return () => {
      generation.current++;
    };
  }, [token]);

  const groups = page ? Array.from(new Set(page.items.map((e) => e.displayDate ?? 'UNDATED'))) : [];

  return (
    <Card>
      <CardHeader>
        <CardTitle>Calendar views</CardTitle>
      </CardHeader>
      <CardContent>
        <section aria-label="Calendar day month agenda" className="space-y-4">
          <p className="text-xs text-slate-600">
            AD times use Asia/Kathmandu. Select the original calendar; switching source does not
            convert an event or the selected date. BS month cells are numbered days; weekday
            conversion is unavailable.
          </p>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void load();
            }}
            className="flex flex-wrap items-end gap-3"
          >
            <Field label="Date source" htmlFor="period-source">
              <Select
                id="period-source"
                aria-label="View calendar source"
                disabled={busy}
                value={source}
                onChange={(e) => {
                  clear();
                  setSource(e.target.value);
                }}
              >
                <option value="AD">AD</option>
                <option value="BS">BS</option>
              </Select>
            </Field>
            <Field label="View" htmlFor="period-view">
              <Select
                id="period-view"
                aria-label="Calendar view mode"
                disabled={busy}
                value={view}
                onChange={(e) => {
                  clear();
                  setView(e.target.value);
                }}
              >
                <option value="DAY">Day</option>
                <option value="MONTH">Month</option>
                <option value="AGENDA">Agenda for month</option>
              </Select>
            </Field>
            <Field label="Source date" htmlFor="period-date">
              <Input
                id="period-date"
                aria-label="Calendar source date"
                required
                pattern="[0-9]{4}-[0-9]{2}-[0-9]{2}"
                value={date}
                disabled={busy}
                onChange={(e) => {
                  clear();
                  setDate(e.target.value);
                }}
                placeholder="YYYY-MM-DD"
                className="w-full sm:w-40"
              />
            </Field>
            <Button size="sm" variant="primary" type="submit" disabled={busy}>
              Show calendar period
            </Button>
          </form>

          {error && <Alert variant="error">{error}</Alert>}
          {busy && <p className="text-sm text-slate-600">Loading calendar period...</p>}

          {page && (
            <div className="space-y-4">
              <p className="text-xs text-slate-600">
                {page.period.source} · {formatEnumLabel(page.period.view)} ·{' '}
                {page.period.date.slice(0, page.period.view === 'DAY' ? 10 : 7)}. Counts cover all
                currently accessible events; each event page contains at most 50.
              </p>
              <div className="flex flex-wrap gap-2">
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy || !page.period.previousDate}
                  onClick={() => void load(view, page.period.previousDate!)}
                >
                  Previous calendar period
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy || !page.period.nextDate}
                  onClick={() => void load(view, page.period.nextDate!)}
                >
                  Next calendar period
                </Button>
              </div>
              {page.period.view === 'MONTH' && (
                <div
                  aria-label="Calendar month days"
                  className="grid grid-cols-4 gap-2 sm:grid-cols-7"
                >
                  {page.days.map((d) => (
                    <button
                      key={d.date}
                      type="button"
                      aria-label={`Open calendar day ${d.date}, ${d.count} events`}
                      className="min-h-[48px] rounded-lg border border-slate-200 bg-slate-50 p-2 text-center text-sm hover:border-maroon-400 sm:p-2.5"
                      onClick={() => void load('DAY', d.date)}
                    >
                      <span className="font-semibold text-slate-900">{Number(d.date.slice(-2))}</span>
                      <span className="block text-[11px] text-slate-600">{d.count} events</span>
                    </button>
                  ))}
                </div>
              )}
              {page.undatedCount > 0 && (
                <p className="text-xs text-slate-600">
                  Undated Tithi: {page.undatedCount} events. Conversion unavailable; these events
                  are not assigned to a day.
                </p>
              )}
              {!page.items.length && (
                <p className="text-sm text-slate-600">No accessible events in this period.</p>
              )}
              {groups.map((group) => (
                <div key={group} className="space-y-2">
                  <h3 className="text-sm font-semibold text-slate-900">
                    {group === 'UNDATED' ? 'Undated Tithi — conversion unavailable' : group}
                  </h3>
                  {page.items
                    .filter((e) => (e.displayDate ?? 'UNDATED') === group)
                    .map((e) => (
                      <div key={e.id} className="rounded-lg border border-slate-200 p-3 text-sm">
                        <h4 className="break-words font-semibold text-slate-900">{e.title}</h4>
                        <p className="text-xs text-slate-700">
                          {e.startsAt
                            ? `AD instant: ${e.startsAt}`
                            : e.solarDate
                            ? `BS: ${e.solarDate}`
                            : `Tithi: ${formatBsDate(e.tithiYearBs, e.tithiMonthBs)} · ${formatEnumLabel(
                                e.tithiPaksha,
                              )} ${e.tithiNumber}`}
                        </p>
                        <p className="text-xs text-slate-500">
                          {formatEnumLabel(e.eventType)} · {formatEnumLabel(e.lifecycleState)}
                        </p>
                        {e.description && <p className="mt-1 break-words text-xs text-slate-600">{e.description}</p>}
                      </div>
                    ))}
                </div>
              ))}
              <div className="flex flex-wrap gap-2">
                <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
                  First calendar period page
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy || !page.nextBefore}
                  onClick={() => void load(view, date, page.nextBefore!)}
                >
                  More period events
                </Button>
              </div>
            </div>
          )}
        </section>
      </CardContent>
    </Card>
  );
}
