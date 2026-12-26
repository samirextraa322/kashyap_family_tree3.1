'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../context/auth-context';
import { formatEnumLabel } from '../lib/format';
import { Alert, Button, Card, CardContent } from './ui';
import { apiFetch } from '../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const dispatchStates = ['PENDING', 'PROCESSING', 'FAILED', 'RECONCILIATION_REQUIRED', 'SENT', 'SKIPPED'];
const attemptStates = ['PLANNED', 'SENDING', 'ACCEPTED', 'INVALID_TOKEN', 'REJECTED', 'UNKNOWN', 'SKIPPED'];
const observationStates = ['ACCEPTED', 'INVALID_TOKEN', 'REJECTED', 'UNKNOWN', 'SKIPPED'];
const unavailable =
  'Push investigation is unavailable; verify current authority and authenticator.';

interface Dispatch {
  id: string;
  deliveryStatus: string;
  createdAt: string;
}
interface Page {
  items: Dispatch[];
  nextCursor: string | null;
}
interface Attempt {
  id: string;
  status: string;
  effectiveOutcome: string;
  recordedOutcome: string | null;
  observationRecorded: boolean;
  claimExpired: boolean;
}
interface Detail extends Dispatch {
  attempts: Attempt[];
}

const object = (value: unknown): Record<string, unknown> | null =>
  value !== null && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
const date = (value: unknown): value is string =>
  typeof value === 'string' && value.length <= 32 && Number.isFinite(Date.parse(value));

function dispatch(value: unknown): Dispatch | null {
  const row = object(value);
  return row &&
    typeof row.id === 'string' &&
    uuid.test(row.id) &&
    typeof row.deliveryStatus === 'string' &&
    dispatchStates.includes(row.deliveryStatus) &&
    date(row.createdAt)
    ? { id: row.id, deliveryStatus: row.deliveryStatus, createdAt: row.createdAt }
    : null;
}

function parsePage(value: unknown): Page | null {
  const row = object(value);
  if (
    !row ||
    row.acceptanceOnly !== true ||
    !Array.isArray(row.items) ||
    row.items.length > 50 ||
    !(
      row.nextCursor === null ||
      (typeof row.nextCursor === 'string' &&
        /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z\|[0-9a-f-]{36}$/i.test(row.nextCursor))
    )
  ) {
    return null;
  }
  const items = row.items.map(dispatch);
  if (items.some((item) => !item) || new Set(items.map((item) => item?.id)).size !== items.length) {
    return null;
  }
  return { items: items as Dispatch[], nextCursor: row.nextCursor as string | null };
}

function parseDetail(value: unknown, id: string): Detail | null {
  const row = object(value);
  const parent = dispatch(value);
  if (
    !row ||
    !parent ||
    parent.id !== id ||
    row.acceptanceOnly !== true ||
    !Array.isArray(row.attempts) ||
    row.attempts.length > 50
  ) {
    return null;
  }
  const attempts: Attempt[] = [];
  for (const item of row.attempts) {
    const a = object(item);
    if (
      !a ||
      typeof a.id !== 'string' ||
      !uuid.test(a.id) ||
      typeof a.status !== 'string' ||
      !attemptStates.includes(a.status) ||
      !(
        a.recordedOutcome === null ||
        (typeof a.recordedOutcome === 'string' && observationStates.includes(a.recordedOutcome))
      ) ||
      typeof a.observationRecorded !== 'boolean' ||
      a.observationRecorded !== (a.recordedOutcome !== null) ||
      typeof a.claimExpired !== 'boolean' ||
      (a.claimExpired && a.status !== 'SENDING') ||
      a.effectiveOutcome !==
        (a.status === 'UNKNOWN' && a.recordedOutcome !== null ? a.recordedOutcome : a.status)
    ) {
      return null;
    }
    attempts.push({
      id: a.id,
      status: a.status,
      recordedOutcome: a.recordedOutcome as string | null,
      effectiveOutcome: a.effectiveOutcome as string,
      observationRecorded: a.observationRecorded,
      claimExpired: a.claimExpired,
    });
  }
  return new Set(attempts.map((a) => a.id)).size === attempts.length
    ? { ...parent, attempts }
    : null;
}

export function PushInvestigationPanel() {
  const { user, accessToken, isLoading } = useAuth();
  const allowed = !!user?.roles.includes(Role.SUPER_ADMIN);
  const [page, setPage] = useState<Page | null>(null);
  const [detail, setDetail] = useState<Detail | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const active = useRef<AbortController | null>(null);

  const load = useCallback(
    async (cursor?: string) => {
      active.current?.abort();
      if (!allowed || !accessToken || isLoading) return;
      const controller = new AbortController();
      active.current = controller;
      setBusy(true);
      setError('');
      setPage(null);
      setDetail(null);
      try {
        const r = await apiFetch(
          `${API}/audit/delivery/pushes${cursor ? `?cursor=${encodeURIComponent(cursor)}` : ''}`,
          {
            headers: { Authorization: `Bearer ${accessToken}` },
            cache: 'no-store',
            signal: controller.signal,
          },
        );
        if (!r.ok) throw new Error();
        const result = parsePage(await r.json());
        if (!result) throw new Error();
        if (!controller.signal.aborted) setPage(result);
      } catch {
        if (!controller.signal.aborted) {
          setPage(null);
          setDetail(null);
          setError(unavailable);
        }
      } finally {
        if (!controller.signal.aborted) setBusy(false);
      }
    },
    [allowed, accessToken, isLoading],
  );

  useEffect(() => {
    setPage(null);
    setDetail(null);
    setError('');
    setBusy(false);
    void load();
    return () => {
      active.current?.abort();
    };
  }, [load, user?.id]);

  async function inspect(id: string) {
    if (busy || !allowed || !accessToken || !uuid.test(id)) return;
    active.current?.abort();
    const controller = new AbortController();
    active.current = controller;
    setBusy(true);
    setDetail(null);
    setError('');
    try {
      const r = await apiFetch(`${API}/audit/delivery/pushes/${id}`, {
        headers: { Authorization: `Bearer ${accessToken}` },
        cache: 'no-store',
        signal: controller.signal,
      });
      if (!r.ok) throw new Error();
      const result = parseDetail(await r.json(), id);
      if (!result) throw new Error();
      if (!controller.signal.aborted) setDetail(result);
    } catch {
      if (!controller.signal.aborted) {
        setPage(null);
        setDetail(null);
        setError(unavailable);
      }
    } finally {
      if (!controller.signal.aborted) setBusy(false);
    }
  }

  if (!allowed || !accessToken || isLoading) return null;

  return (
    <Card>
      <CardContent>
        <section
          aria-labelledby="push-investigation-heading"
          className="space-y-4"
          aria-busy={busy}
        >
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 id="push-investigation-heading" className="text-lg font-semibold text-slate-900">
              Held push investigation
            </h2>
            <div className="flex flex-wrap items-center gap-3">
              <Link href="/mfa" className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 underline sm:min-h-0">
                Verify authenticator
              </Link>
              <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
                Refresh push investigation
              </Button>
            </div>
          </div>

          <div className="space-y-1 text-xs text-slate-600">
            <p>Current Super Admin authority and authenticator verification are required.</p>
            <p>Read-only investigation; uncertain notifications are not resent.</p>
            <p>Provider acceptance does not confirm device delivery.</p>
          </div>

          {error ? <Alert variant="error">{error}</Alert> : null}

          {page ? (
            <div className="space-y-3">
              {!page.items.length ? (
                <p className="text-sm text-slate-600">
                  No push dispatches require review in this view.
                </p>
              ) : null}
              <ul className="space-y-2 text-xs">
                {page.items.map((item) => (
                  <li
                    key={item.id}
                    className="flex flex-wrap items-center justify-between gap-2 break-words rounded-lg border border-slate-200 bg-slate-50 p-3"
                  >
                    <span className="min-w-0">
                      <span className="break-all font-mono">{item.id}</span> ·{' '}
                      {formatEnumLabel(item.deliveryStatus)} ·{' '}
                      {new Date(item.createdAt).toLocaleString()}
                    </span>
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={busy}
                      onClick={() => void inspect(item.id)}
                      aria-label={`Inspect push dispatch ${item.id}`}
                    >
                      Inspect outcomes
                    </Button>
                  </li>
                ))}
              </ul>
              {page.nextCursor ? (
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy}
                  onClick={() => void load(page.nextCursor!)}
                >
                  Next review page
                </Button>
              ) : null}
            </div>
          ) : null}

          {detail ? (
            <section
              aria-labelledby="push-dispatch-heading"
              className="space-y-2 border-t border-slate-200 pt-4 text-xs"
            >
              <h3 id="push-dispatch-heading" className="text-sm font-semibold text-slate-900">
                Dispatch outcomes
              </h3>
              <p className="break-all font-mono text-slate-700">
                {detail.id} · {formatEnumLabel(detail.deliveryStatus)}
              </p>
              {!detail.attempts.length ? (
                <p className="text-slate-600">
                  No retained device attempts; no provider result is inferred.
                </p>
              ) : null}
              <ul className="space-y-2">
                {detail.attempts.map((a) => (
                  <li
                    key={a.id}
                    className="break-words rounded-lg border border-slate-200 bg-slate-50 p-3"
                  >
                    <span className="break-all font-mono">{a.id}</span> · State:{' '}
                    {formatEnumLabel(a.status)} · Effective outcome:{' '}
                    {formatEnumLabel(a.effectiveOutcome)} · Recorded provider outcome:{' '}
                    {a.recordedOutcome ? formatEnumLabel(a.recordedOutcome) : 'Not recorded'}
                    {a.claimExpired ? <span> · Provider claim expired</span> : null}
                  </li>
                ))}
              </ul>
            </section>
          ) : null}
        </section>
      </CardContent>
    </Card>
  );
}
