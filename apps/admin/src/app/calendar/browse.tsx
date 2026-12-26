'use client';

import { useEffect, useRef, useState } from 'react';
import { CalendarEventDetailDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { formatBsDate, formatBsMonth, formatEnumLabel } from '../../lib/format';
import { Alert, Button, Field, Input, Select } from '../../components/ui';

export function CalendarBrowse({ token }: { token: string }) {
  const [items, setItems] = useState<CalendarEventDetailDto[]>([]);
  const [next, setNext] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [year, setYear] = useState('');
  const [month, setMonth] = useState('');
  const generation = useRef(0);

  async function load(before?: string) {
    const request = ++generation.current;
    setBusy(true);
    setError('');
    setItems([]);
    setNext(null);
    try {
      const query = new URLSearchParams({
        ...(before ? { before } : {}),
        ...(year ? { yearBs: year } : {}),
        ...(month ? { monthBs: month } : {}),
      });
      const result = (await ApiClient.calendarRequest(token, `browse?${query}`)) as {
        items: CalendarEventDetailDto[];
        nextBefore: string | null;
      };
      if (generation.current === request) {
        setItems(result.items);
        setNext(result.nextBefore);
      }
    } catch (e) {
      if (generation.current === request) setError((e as Error).message);
    } finally {
      if (generation.current === request) setBusy(false);
    }
  }

  useEffect(() => {
    void load();
    return () => {
      generation.current++;
    };
  }, [token]);

  return (
    <section aria-label="Browse all calendar events" className="space-y-4">
      <div className="space-y-1">
        <h2 className="text-base font-semibold text-slate-900">Browse all events</h2>
        <p className="text-xs text-slate-600">
          Newest submissions first. BS filters use stored BS/Tithi metadata; AD events are not
          converted. Earlier records are available through older pages.
        </p>
      </div>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          void load();
        }}
        className="flex flex-wrap items-end gap-3"
      >
        <Field label="BS year" htmlFor="browse-bs-year">
          <Input
            id="browse-bs-year"
            aria-label="Browse BS year"
            type="number"
            min={2000}
            max={2090}
            value={year}
            onChange={(e) => {
              setYear(e.target.value);
              setItems([]);
              setNext(null);
            }}
            className="w-full sm:w-28"
          />
        </Field>
        <Field label="BS month" htmlFor="browse-bs-month">
          <Select
            id="browse-bs-month"
            aria-label="Browse BS month"
            value={month}
            onChange={(e) => {
              setMonth(e.target.value);
              setItems([]);
              setNext(null);
            }}
          >
            <option value="">All months</option>
            {Array.from({ length: 12 }, (_, i) => (
              <option key={i + 1} value={i + 1}>
                {i + 1} · {formatBsMonth(i + 1)}
              </option>
            ))}
          </Select>
        </Field>
        <Button size="sm" variant="outline" type="submit" disabled={busy}>
          Apply calendar filters
        </Button>
      </form>
      {error && <Alert variant="error">{error}</Alert>}
      {busy ? (
        <p className="text-sm text-slate-600">Loading events...</p>
      ) : items.length === 0 ? (
        <p className="text-sm text-slate-600">No accessible events in this page.</p>
      ) : (
        <div className="space-y-2">
          {items.map((e) => (
            <div key={e.id} className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm">
              <h3 className="break-words font-semibold text-slate-900">{e.title}</h3>
              <p className="text-xs text-slate-700">
                {e.solarDate
                  ? `BS: ${e.solarDate}`
                  : e.startsAt
                  ? `AD: ${e.startsAt}`
                  : `Tithi: ${formatBsDate(e.tithiYearBs, e.tithiMonthBs)} · ${formatEnumLabel(
                      e.tithiPaksha,
                    )} ${e.tithiNumber} (conversion unavailable)`}
              </p>
              <p className="text-xs text-slate-500">
                {formatEnumLabel(e.eventType)} · {formatEnumLabel(e.audienceScope)} ·{' '}
                {formatEnumLabel(e.lifecycleState)}
              </p>
              {e.description && <p className="break-words text-xs text-slate-600">{e.description}</p>}
            </div>
          ))}
        </div>
      )}
      <div className="flex flex-wrap gap-2">
        <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
          Latest calendar events
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={busy || !next}
          onClick={() => void load(next!)}
        >
          Older calendar events
        </Button>
      </div>
    </section>
  );
}
