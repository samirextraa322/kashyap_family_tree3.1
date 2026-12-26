'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../context/auth-context';
import { formatEnumLabel } from '../lib/format';
import { Alert, Button, Card, CardContent } from './ui';
import { AuditRecoveryPanel } from './audit-recovery-panel';
import { PushInvestigationPanel } from './push-investigation-panel';
import { apiFetch } from '../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const pushMetrics = [
  ['pendingDispatches', 'Pending push dispatches'],
  ['processingDispatches', 'Processing push dispatches'],
  ['failedDispatches', 'Failed push dispatches'],
  ['heldDispatches', 'Held push dispatches'],
  ['plannedDevices', 'Planned devices'],
  ['inFlightDevices', 'In-flight device requests'],
  ['expiredClaims', 'Expired provider claims'],
  ['unknownDevices', 'Unknown device outcomes'],
  ['rejectedDevices', 'Rejected device requests'],
  ['confirmedDevicesAwaitingReconciliation', 'Confirmed devices awaiting reconciliation'],
  ['oldestHeldDispatchAgeSeconds', 'Oldest held push age, seconds'],
  ['oldestUnresolvedDeviceAgeSeconds', 'Oldest unresolved device age, seconds'],
] as const;

type PushSummary = { acceptanceOnly: true } & Record<(typeof pushMetrics)[number][0], number>;

function pushSummary(value: unknown): PushSummary | null {
  if (!value || typeof value !== 'object') return null;
  const data = value as Record<string, unknown>;
  if (
    data.acceptanceOnly !== true ||
    pushMetrics.some(
      ([key]) =>
        typeof data[key] !== 'number' ||
        !Number.isFinite(data[key]) ||
        (data[key] as number) < 0 ||
        (!key.endsWith('Seconds') && !Number.isSafeInteger(data[key])),
    )
  ) {
    return null;
  }
  return data as PushSummary;
}

interface NotificationWorkerStatus {
  scope: string;
  lifecycle: string;
  inFlight: boolean;
  lastCompletedAt: string | null;
  lastFailureAt: string | null;
  lastFailureCodes: string[];
}

function notificationWorker(value: unknown): NotificationWorkerStatus | null {
  if (!value || typeof value !== 'object') return null;
  const data = value as Record<string, unknown>;
  if (
    data.scope !== 'THIS_API_PROCESS' ||
    !['STARTING', 'RUNNING', 'TEST_DISABLED', 'STOPPED', 'IN_WORKER_PROCESS'].includes(
      data.lifecycle as string,
    ) ||
    typeof data.inFlight !== 'boolean' ||
    !['lastCompletedAt', 'lastFailureAt'].every(
      (key) =>
        data[key] === null ||
        (typeof data[key] === 'string' && Number.isFinite(Date.parse(data[key] as string))),
    ) ||
    !Array.isArray(data.lastFailureCodes) ||
    data.lastFailureCodes.length > 3 ||
    data.lastFailureCodes.some(
      (code) =>
        ![
          'PUSH_TOKEN_RETENTION_UNAVAILABLE',
          'PUSH_PROVIDER_RECONCILIATION_UNAVAILABLE',
          'NOTIFICATION_WORKER_UNAVAILABLE',
        ].includes(code),
    )
  ) {
    return null;
  }
  return data as unknown as NotificationWorkerStatus;
}

interface DeliveryStatus {
  backlog: {
    pending: number;
    due: number;
    delayed: number;
    failed: number;
    exhausted: number;
    oldestPendingAgeSeconds: number;
    oldestDueAgeSeconds: number;
    unresolvedOtpAttempts: number;
    pushProvider?: unknown;
  };
  worker: {
    scope: string;
    lifecycle: string;
    inFlight: boolean;
    intervalSeconds: number;
    batchSize: number;
    lastStartedAt: string | null;
    lastCompletedAt: string | null;
    lastFailureAt: string | null;
    lastResult: { processed: number; failed: number } | null;
  };
  generatedAt: string;
  notificationWorker?: unknown;
}

export function AuditDeliveryPanel() {
  const { accessToken, isLoading, user } = useAuth();
  const allowed = !!user?.roles.some(
    (role) => role === Role.SUPER_ADMIN || role === Role.CENTRAL_ADMIN,
  );
  const [data, setData] = useState<DeliveryStatus | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const active = useRef<AbortController | null>(null);

  const load = useCallback(async () => {
    active.current?.abort();
    if (!accessToken || isLoading || !allowed) return;
    const controller = new AbortController();
    active.current = controller;
    setBusy(true);
    setError('');
    setData(null);
    try {
      const response = await apiFetch(`${API}/audit/delivery`, {
        headers: { Authorization: `Bearer ${accessToken}` },
        cache: 'no-store',
        signal: controller.signal,
      });
      if (!response.ok) throw new Error('Audit delivery status is unavailable.');
      const result: DeliveryStatus = await response.json();
      if (!result?.backlog || !result.worker) throw new Error('The server sent an unexpected answer. Please try again in a moment.');
      if (!controller.signal.aborted) setData(result);
    } catch (failure) {
      if (!controller.signal.aborted) {
        setError(
          failure instanceof Error ? failure.message : 'Audit delivery status is unavailable.',
        );
      }
    } finally {
      if (!controller.signal.aborted) setBusy(false);
    }
  }, [accessToken, isLoading, allowed]);

  useEffect(() => {
    setData(null);
    setError('');
    setBusy(false);
    void load();
    return () => {
      active.current?.abort();
    };
  }, [load]);

  if (!allowed || isLoading || !accessToken) return null;
  const push = pushSummary(data?.backlog.pushProvider);
  const notification = notificationWorker(data?.notificationWorker);

  return (
    <>
      <Card>
        <CardContent>
          <section aria-labelledby="audit-delivery-heading" className="space-y-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 id="audit-delivery-heading" className="text-lg font-semibold text-slate-900">
                Audit delivery
              </h2>
              <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
                {busy ? 'Checking...' : 'Refresh delivery status'}
              </Button>
            </div>

            {error && <Alert variant="error">{error}</Alert>}

            {data && (
              <>
                <dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                  {(
                    [
                      ['Pending', data.backlog.pending],
                      ['Due', data.backlog.due],
                      ['Delayed', data.backlog.delayed],
                      ['Failed', data.backlog.failed],
                      ['Exhausted', data.backlog.exhausted],
                      ['Oldest pending age, seconds', Math.floor(data.backlog.oldestPendingAgeSeconds)],
                      ['Oldest due age, seconds', Math.floor(data.backlog.oldestDueAgeSeconds)],
                      ['Unresolved OTP attempts', data.backlog.unresolvedOtpAttempts],
                    ] as [string, number][]
                  ).map(([metricLabel, value]) => (
                    <div
                      key={metricLabel}
                      className="rounded-lg border border-slate-200 bg-slate-50 p-3"
                    >
                      <dt className="text-xs text-slate-600">{metricLabel}</dt>
                      <dd className="mt-1 text-xl font-semibold text-slate-900">{value}</dd>
                    </div>
                  ))}
                </dl>

                <div className="space-y-1 break-words text-sm text-slate-700">
                  <p>
                    This API process: {data.worker.lifecycle} ({formatEnumLabel(data.worker.lifecycle)})
                    {data.worker.inFlight ? ' · processing' : ''}. Last completed cycle:{' '}
                    {data.worker.lastCompletedAt || 'No completed cycle recorded'}.
                  </p>
                  <p>
                    Last failed cycle: {data.worker.lastFailureAt || 'None recorded'}. Last batch:{' '}
                    {data.worker.lastResult
                      ? `${data.worker.lastResult.processed} processed, ${data.worker.lastResult.failed} failed`
                      : 'Not recorded'}
                    .
                  </p>
                  <p className="text-xs text-slate-600">
                    Snapshot: {new Date(data.generatedAt).toLocaleString()}. Refresh to check again.
                    Queue counts cover all API processes; worker activity describes this process
                    only.
                  </p>
                </div>

                {(data.backlog.exhausted > 0 || data.backlog.unresolvedOtpAttempts > 0) && (
                  <Alert variant="error">
                    Review retained evidence through the approved incident process. Exhausted events
                    are retained; automatic delivery has stopped. OTP attempts without a recorded
                    outcome for ten minutes are shown for investigation.
                  </Alert>
                )}

                <p className="text-xs text-slate-600">
                  These counts support investigation. Alert routing, fleet monitoring, and governed
                  recovery still require operational configuration.
                </p>

                <section
                  aria-labelledby="push-provider-heading"
                  className="space-y-3 border-t border-slate-200 pt-4"
                >
                  <h3 id="push-provider-heading" className="text-base font-semibold text-slate-900">
                    Push provider status
                  </h3>
                  {push ? (
                    <>
                      <dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                        {pushMetrics.map(([key, metricLabel]) => (
                          <div
                            key={key}
                            className="rounded-lg border border-slate-200 bg-slate-50 p-3"
                          >
                            <dt className="text-xs text-slate-600">{metricLabel}</dt>
                            <dd className="mt-1 text-xl font-semibold text-slate-900">
                              {Math.floor(push[key])}
                            </dd>
                          </div>
                        ))}
                      </dl>
                      {(push.heldDispatches > 0 ||
                        push.expiredClaims > 0 ||
                        push.unknownDevices > 0 ||
                        push.rejectedDevices > 0) && (
                        <Alert variant="error">
                          Push outcomes require review. Uncertain requests remain held; refreshing
                          this view does not resend notifications.
                        </Alert>
                      )}
                      <p className="text-xs text-slate-600">
                        Provider acceptance does not confirm delivery to a device.
                      </p>
                    </>
                  ) : (
                    <Alert variant="error">
                      Push status is unavailable; no healthy state is inferred.
                    </Alert>
                  )}

                  {notification ? (
                    <div className="space-y-1 break-words text-sm text-slate-700">
                      <p>
                        Notification worker, this API process: {notification.lifecycle}
                        {notification.inFlight ? ' · processing' : ''}. Last completed notification
                        cycle: {notification.lastCompletedAt || 'No completed cycle recorded'}.
                      </p>
                      <p>Last failed notification cycle: {notification.lastFailureAt || 'None recorded'}.</p>
                      {!!notification.lastFailureCodes.length && (
                        <Alert variant="error">
                          Notification cycle unavailable: {notification.lastFailureCodes.join(', ')}.
                          Follow the approved incident process.
                        </Alert>
                      )}
                    </div>
                  ) : (
                    <p className="text-sm text-slate-600">Notification worker status is unavailable.</p>
                  )}

                  <p className="text-xs text-slate-600">
                    Counts cover open push dispatches across all API processes. Worker activity
                    describes this process only. Incident routing and reviewed provider recovery
                    still require operational configuration.
                  </p>
                </section>
              </>
            )}
          </section>
        </CardContent>
      </Card>
      <PushInvestigationPanel key={`push-${user?.id}`} />
      <AuditRecoveryPanel key={user?.id} />
    </>
  );
}
