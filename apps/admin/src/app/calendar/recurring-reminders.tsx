'use client';

import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  IdWithCopy,
  Input,
  Select,
} from '../../components/ui';
import { CalendarEventDetailDto, Role } from '@kashyap/contracts';
import { plainError } from '../../lib/plain-error';

interface RecurrenceRule {
  id: string;
  source_date: string;
  local_time: string;
  leap_policy: string;
  state: string;
  version: number;
  source_ref: string;
  source_event_id: string;
  source_version: number;
}

export function RecurringReminders({ events }: { events: CalendarEventDetailDto[] }) {
  const { accessToken, user, isLoading: sessionLoading } = useAuth();
  const epoch = useRef(0);
  const [rules, setRules] = useState<RecurrenceRule[]>([]);
  const [queue, setQueue] = useState<RecurrenceRule[]>([]);
  const [cursor, setCursor] = useState<string | null>(null);
  const [queueCursor, setQueueCursor] = useState<string | null>(null);
  const [source, setSource] = useState('');
  const [time, setTime] = useState('09:00');
  const [policy, setPolicy] = useState('');
  const [reference, setReference] = useState('');
  const [reason, setReason] = useState('');
  const [consent, setConsent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [preview, setPreview] = useState<{
    year: number;
    startsAt?: string | null;
    deliveryEnabled?: boolean;
    ruleVersion?: number;
  } | null>(null);

  const isReviewer = user?.roles?.includes(Role.SUPER_ADMIN);
  const sources = events.filter(
    (e) =>
      e.createdByUserId === user?.id &&
      e.lifecycleState !== 'CANCELLED' &&
      e.startsAt &&
      !e.recurrenceRuleId &&
      ['GENERAL_EVENT', 'COMMUNITY_MEETING'].includes(e.eventType),
  );

  async function request(path: string, method = 'GET', body?: unknown) {
    if (!accessToken) throw new Error('Session required');
    return ApiClient.calendarRecurrences<any>(path, accessToken, method, body);
  }

  async function refresh(generation: number) {
    const [own, review] = await Promise.all([
      request(''),
      isReviewer ? request('?queue=true') : Promise.resolve({ items: [], nextAfter: null }),
    ]);
    if (epoch.current !== generation) return;
    setRules(own.items);
    setCursor(own.nextAfter);
    setQueue(review.items);
    setQueueCursor(review.nextAfter);
  }

  const authorityKey = user?.roles?.slice().sort().join(',');
  useLayoutEffect(() => {
    epoch.current++;
    setRules([]);
    setQueue([]);
    setCursor(null);
    setQueueCursor(null);
    setSource('');
    setReference('');
    setReason('');
    setConsent(false);
    setPreview(null);
    setMessage('');
    setBusy(false);
  }, [user?.id, authorityKey]);

  useLayoutEffect(() => {
    epoch.current++;
    setPreview(null);
    setBusy(Boolean(accessToken));
  }, [accessToken]);

  useEffect(() => {
    const generation = epoch.current;
    if (sessionLoading || !accessToken) return;
    refresh(generation)
      .catch((e: unknown) => {
        if (epoch.current === generation) {
          setMessage(plainError(e, 'Unable to load reminders'));
        }
      })
      .finally(() => {
        if (epoch.current === generation) setBusy(false);
      });
    return () => {
      epoch.current++;
    };
  }, [accessToken, sessionLoading, isReviewer, user?.id, authorityKey]);

  async function run(action: () => Promise<void>, reload = true) {
    if (busy) return;
    const generation = epoch.current;
    setBusy(true);
    setMessage('');
    setPreview(null);
    let done = false;
    try {
      await action();
      done = true;
      if (reload && epoch.current === generation) await refresh(generation);
    } catch (e: unknown) {
      if (epoch.current === generation) {
        setMessage(done && reload ? 'Saved. The list could not be read again. Reload the page to see it.' : plainError(e, 'Request failed'));
      }
    } finally {
      if (epoch.current === generation) setBusy(false);
    }
  }

  function rows(items: RecurrenceRule[], review: boolean) {
    return items.map((r) => (
      <li
        key={r.id}
        className="space-y-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
      >
        <div className="flex flex-wrap items-center gap-2">
          <span className="font-medium text-slate-900">
            {r.source_date} · {r.local_time} Asia/Kathmandu
          </span>
          <Badge variant="neutral">{formatEnumLabel(r.leap_policy)}</Badge>
          <Badge variant={r.state === 'APPROVED' ? 'success' : 'warning'}>
            {formatEnumLabel(r.state)}
          </Badge>
          <span className="font-mono text-xs text-slate-500">v{r.version}</span>
        </div>
        <p className="break-words text-xs text-slate-600">Evidence: {r.source_ref}</p>
        <p className="flex flex-wrap items-center gap-2 text-xs text-slate-600">
          <span>
            Source event:{' '}
            {events.find((ev) => ev.id === r.source_event_id)?.title ?? 'Event'}
          </span>
          <IdWithCopy id={r.source_event_id} label="ID" />
        </p>
        <div className="flex flex-wrap gap-2">
          <Button
            size="sm"
            variant="outline"
            disabled={busy}
            onClick={() =>
              void run(async () => {
                const generation = epoch.current;
                const p = await request(
                  `/${r.id}/preview?year=${new Date().getUTCFullYear() + 1}`,
                );
                if (epoch.current === generation) setPreview(p);
              })
            }
          >
            Preview next year
          </Button>
          {review
            ? (['APPROVED', 'REJECTED'] as const).map((decision) => (
                <Button
                  key={decision}
                  size="sm"
                  variant={decision === 'APPROVED' ? 'primary' : 'danger'}
                  disabled={busy || reason.trim().length < 10}
                  onClick={() =>
                    void run(async () => {
                      await request(`/${r.id}/decisions`, 'POST', {
                        version: r.version,
                        decision,
                        reason,
                      });
                    })
                  }
                >
                  {decision === 'APPROVED' ? 'Approve' : 'Reject'}
                </Button>
              ))
            : ['PENDING', 'APPROVED'].includes(r.state) && (
                <Button
                  size="sm"
                  variant="danger"
                  disabled={busy || reason.trim().length < 10}
                  onClick={() =>
                    void run(async () => {
                      await request(`/${r.id}/decisions`, 'POST', {
                        version: r.version,
                        decision: 'WITHDRAWN',
                        reason,
                      });
                    })
                  }
                >
                  Withdraw
                </Button>
              )}
        </div>
      </li>
    ));
  }

  async function more(review: boolean) {
    const generation = epoch.current;
    const current = review ? queueCursor : cursor;
    if (!current) return;
    const page = await request(
      `?after=${encodeURIComponent(current)}${review ? '&queue=true' : ''}`,
    );
    if (epoch.current !== generation) return;
    if (review) {
      setQueue((q) => [...q, ...page.items]);
      setQueueCursor(page.nextAfter);
    } else {
      setRules((q) => [...q, ...page.items]);
      setCursor(page.nextAfter);
    }
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>Private annual reminders</CardTitle>
      </CardHeader>
      <CardContent>
        <section className="space-y-4" aria-label="Annual recurring reminders">
          <p className="text-xs text-slate-600">
            Own Gregorian general events only; independent approval required. Cultural recurrence is
            unavailable. Annual reminders begin in the year after the source event.
          </p>
          <form
            className="space-y-3"
            onSubmit={(e) => {
              e.preventDefault();
              const chosen = sources.find((ev) => ev.id === source);
              if (!chosen || sessionLoading) return;
              void run(async () => {
                await request('', 'POST', {
                  sourceEventId: source,
                  sourceVersion: chosen.version,
                  localTime: time,
                  leapDayPolicy: policy,
                  sourceRef: reference,
                  consent,
                });
              });
            }}
          >
            <fieldset disabled={busy || sessionLoading || !accessToken} className="grid gap-3">
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                <Field label="Source event" htmlFor="recurrence-source" required>
                  <Select
                    id="recurrence-source"
                    required
                    value={source}
                    onChange={(e) => setSource(e.target.value)}
                  >
                    <option value="">Select</option>
                    {sources.map((ev) => (
                      <option key={ev.id} value={ev.id}>
                        {ev.title} · v{ev.version}
                      </option>
                    ))}
                  </Select>
                </Field>
                <Field label="Nepal time" htmlFor="recurrence-time" required>
                  <Input
                    id="recurrence-time"
                    required
                    type="time"
                    value={time}
                    onChange={(e) => setTime(e.target.value)}
                  />
                </Field>
                <Field label="Leap-day policy" htmlFor="recurrence-leap" required>
                  <Select
                    id="recurrence-leap"
                    required
                    value={policy}
                    onChange={(e) => setPolicy(e.target.value)}
                  >
                    <option value="">Choose explicitly</option>
                    <option value="SKIP_YEAR">Skip non-leap year</option>
                    <option value="FEBRUARY_28">February 28</option>
                    <option value="MARCH_01">March 1</option>
                  </Select>
                </Field>
                <Field label="Date evidence reference" htmlFor="recurrence-ref" required>
                  <Input
                    id="recurrence-ref"
                    required
                    minLength={10}
                    maxLength={500}
                    value={reference}
                    onChange={(e) => setReference(e.target.value)}
                  />
                </Field>
              </div>
              <label className="flex min-h-[44px] items-center gap-2 text-sm text-slate-700 sm:min-h-0">
                <input
                  type="checkbox"
                  required
                  checked={consent}
                  onChange={(e) => setConsent(e.target.checked)}
                />
                <span>I consent to private annual reminders</span>
              </label>
              <div>
                <Button size="sm" variant="primary" type="submit" disabled={busy || !accessToken}>
                  Propose for approval
                </Button>
              </div>
            </fieldset>
          </form>

          <Field
            label="Review or withdrawal reason"
            htmlFor="recurrence-reason"
            hint="Minimum 10 characters."
          >
            <Input
              id="recurrence-reason"
              minLength={10}
              maxLength={1000}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
          </Field>

          {message && <Alert variant="error">{message}</Alert>}
          {preview && (
            <Alert variant="info" role="status">
              {preview.year}: {preview.startsAt ?? 'No occurrence this year'} ·{' '}
              {preview.deliveryEnabled ? 'Approved and current' : 'Delivery blocked'} ·{' '}
              {preview.ruleVersion}
            </Alert>
          )}

          <div className="space-y-2">
            <h3 className="text-sm font-semibold text-slate-900">My proposals</h3>
            <ul className="space-y-2">{rows(rules, false)}</ul>
            {cursor && (
              <Button size="sm" variant="outline" disabled={busy} onClick={() => void run(() => more(false), false)}>
                More proposals
              </Button>
            )}
          </div>

          {isReviewer && (
            <div className="space-y-2 border-t border-slate-200 pt-4">
              <h3 className="text-sm font-semibold text-slate-900">Independent review queue</h3>
              <ul className="space-y-2">{rows(queue, true)}</ul>
              {queueCursor && (
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy}
                  onClick={() => void run(() => more(true), false)}
                >
                  More reviews
                </Button>
              )}
            </div>
          )}
        </section>
      </CardContent>
    </Card>
  );
}
