'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../context/auth-context';
import { formatEnumLabel } from '../lib/format';
import { Alert, Button, Card, CardContent, Field, Select } from './ui';
import { apiFetch } from '../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

interface RecoveryData {
  exhausted: { id: string; created_at: string; retry_count: number }[];
  requests: {
    id: string;
    outbox_id: string;
    proposed_by: string;
    reason_code: string;
    expires_at: string;
    outcome: string | null;
  }[];
}

export function AuditRecoveryPanel() {
  const { user, accessToken, isLoading } = useAuth();
  const allowed = !!user?.roles.includes(Role.SUPER_ADMIN);
  const [data, setData] = useState<RecoveryData | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [reason, setReason] = useState('DEPENDENCY_RECOVERED');
  const active = useRef<AbortController | null>(null);

  const load = useCallback(async () => {
    active.current?.abort();
    if (!allowed || !accessToken || isLoading) return;
    const controller = new AbortController();
    active.current = controller;
    setBusy(true);
    setData(null);
    setError('');
    try {
      const r = await apiFetch(`${API}/audit/delivery/recovery`, {
        headers: { Authorization: `Bearer ${accessToken}` },
        cache: 'no-store',
        signal: controller.signal,
      });
      if (!r.ok) {
        throw new Error(
          'Recovery review is unavailable; check your current authority and authenticator verification.',
        );
      }
      const value = await r.json();
      if (controller.signal.aborted) return;
      if (!Array.isArray(value?.exhausted) || !Array.isArray(value?.requests)) {
        setError('The server sent an unexpected answer. Please try again in a moment.');
        return;
      }
      setData(value);
    } catch (e) {
      if (!controller.signal.aborted) {
        setError(e instanceof Error ? e.message : 'Recovery review unavailable');
      }
    } finally {
      if (!controller.signal.aborted) setBusy(false);
    }
  }, [allowed, accessToken, isLoading]);

  useEffect(() => {
    setNotice('');
    setReason('DEPENDENCY_RECOVERED');
    void load();
    return () => {
      active.current?.abort();
    };
  }, [load, user?.id]);

  async function command(url: string, body: object) {
    if (busy || !accessToken) return;
    active.current?.abort();
    const controller = new AbortController();
    active.current = controller;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const r = await apiFetch(`${API}${url}`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
        signal: controller.signal,
      });
      if (!r.ok) {
        throw new Error('Action unconfirmed or denied; refresh and review before retrying.');
      }
      const value = await r.json();
      if (controller.signal.aborted) return;
      setNotice(
        value.outcome === 'FAILED'
          ? 'Retry failed; evidence remains retained.'
          : value.outcome
          ? `Recorded outcome: ${formatEnumLabel(value.outcome)}`
          : 'Proposal saved. A different Super Admin must review and approve.',
      );
      await load();
    } catch (e) {
      if (!controller.signal.aborted) {
        setData(null);
        setError(e instanceof Error ? e.message : 'Action unconfirmed');
      }
    } finally {
      if (!controller.signal.aborted) setBusy(false);
    }
  }

  if (!allowed || isLoading || !accessToken) return null;

  return (
    <Card>
      <CardContent>
        <section aria-labelledby="audit-recovery-heading" className="space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 id="audit-recovery-heading" className="text-lg font-semibold text-slate-900">
              Reviewed audit retry
            </h2>
            <div className="flex flex-wrap items-center gap-3">
              <Link href="/mfa" className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 underline sm:min-h-0">
                Verify authenticator
              </Link>
              <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
                Refresh recovery review
              </Button>
            </div>
          </div>

          <p className="text-xs text-slate-600">
            Two different Super Admins with current authenticator verification are required. Each
            approval permits one delivery attempt. Failure history is preserved; proposals expire
            after 24 hours.
          </p>

          {error && <Alert variant="error">{error}</Alert>}
          {notice && <Alert variant="success">{notice}</Alert>}

          {data && (
            <div className="space-y-4">
              <div className="max-w-sm">
                <Field label="Recovery reason" htmlFor="audit-recovery-reason">
                  <Select
                    id="audit-recovery-reason"
                    disabled={busy}
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                  >
                    <option value="DEPENDENCY_RECOVERED">Dependency recovered</option>
                    <option value="DELIVERY_CONFIGURATION_REPAIRED">
                      Delivery configuration repaired
                    </option>
                  </Select>
                </Field>
              </div>

              <div className="space-y-2">
                <h3 className="text-sm font-semibold text-slate-900">
                  Exhausted events (oldest 20)
                </h3>
                {!data.exhausted.length && (
                  <p className="text-sm text-slate-600">No exhausted events in this view.</p>
                )}
                <ul className="space-y-2 text-xs">
                  {data.exhausted.map((event) => (
                    <li
                      key={event.id}
                      className="flex flex-wrap items-center justify-between gap-2 break-words rounded-lg border border-slate-200 bg-slate-50 p-3"
                    >
                      <span className="min-w-0">
                        <span className="break-all font-mono">{event.id}</span> · {event.retry_count} failed
                        attempts · {new Date(event.created_at).toLocaleString()}
                      </span>
                      <Button
                        size="sm"
                        variant="outline"
                        disabled={
                          busy ||
                          data.requests.some(
                            (r) =>
                              r.outbox_id === event.id &&
                              !r.outcome &&
                              Date.parse(r.expires_at) > Date.now(),
                          )
                        }
                        onClick={() =>
                          void command(`/audit/delivery/${event.id}/recovery`, {
                            requestId: crypto.randomUUID(),
                            reasonCode: reason,
                          })
                        }
                      >
                        Propose one retry
                      </Button>
                    </li>
                  ))}
                </ul>
              </div>

              <div className="space-y-2">
                <h3 className="text-sm font-semibold text-slate-900">Latest 20 proposals</h3>
                <ul className="space-y-2 text-xs">
                  {data.requests.map((r) => (
                    <li
                      key={r.id}
                      className="flex flex-wrap items-center justify-between gap-2 break-words rounded-lg border border-slate-200 bg-slate-50 p-3"
                    >
                      <span className="min-w-0">
                        <span className="break-all font-mono">{r.outbox_id}</span> ·{' '}
                        {r.reason_code === 'DEPENDENCY_RECOVERED'
                          ? 'Dependency recovered'
                          : 'Delivery configuration repaired'}{' '}
                        · {r.outcome ? formatEnumLabel(r.outcome) : 'Awaiting distinct approval'} ·
                        Expires {new Date(r.expires_at).toLocaleString()}
                      </span>
                      {!r.outcome && (
                        <Button
                          size="sm"
                          variant="primary"
                          disabled={
                            busy ||
                            r.proposed_by === user?.id ||
                            Date.parse(r.expires_at) <= Date.now()
                          }
                          onClick={() =>
                            void command(`/audit/delivery/recovery/${r.id}/approve`, {})
                          }
                        >
                          Approve one attempt
                        </Button>
                      )}
                    </li>
                  ))}
                </ul>
              </div>
            </div>
          )}
        </section>
      </CardContent>
    </Card>
  );
}
