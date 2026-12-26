'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../context/auth-context';
import { ApiClient, ApiError } from '../lib/api-client';
import { formatDateTimeNepal } from '../lib/format';
import { Card, CardContent, ErrorState, Skeleton } from './ui';

interface FlooredCount {
  count: number | null;
  display: string;
  suppressed: boolean;
}

interface HowItIsGoingData {
  generatedAt: string;
  privacyFloor: number;
  invitedJoined7d: {
    invited: FlooredCount;
    joinedWithin7Days: FlooredCount;
    percent: number | null;
    note: string;
  };
  weeklyActiveMembers: {
    activeLast7Days: FlooredCount;
    estimated: true;
    note: string;
  };
  householdsConnected: {
    known: false;
    optInMapHouseholds: FlooredCount;
    note: string;
  };
  eventReplies3dBefore: {
    eventsCounted: FlooredCount;
    invited: FlooredCount;
    repliedBy3DaysBefore: FlooredCount;
    percent: number | null;
    note: string;
  };
  weeklyActiveOver55: {
    activeLast7Days: FlooredCount;
    knownBirthDateMembers: FlooredCount;
    note: string;
  };
  requestWaitHours: {
    totalOpen: FlooredCount;
    medianHours: number | null;
    oldestHours: number | null;
    queues: Array<{
      key: string;
      label: string;
      open: FlooredCount;
      medianHours: number | null;
      oldestHours: number | null;
    }>;
    note: string;
  };
}

function MetricCard({
  title,
  value,
  sub,
  note,
}: {
  title: string;
  value: string;
  sub?: string;
  note: string;
}) {
  return (
    <Card>
      <CardContent className="flex h-full flex-col gap-2 py-5">
        <p className="text-sm font-medium text-slate-600">{title}</p>
        <p className="text-2xl font-bold text-slate-900">{value}</p>
        {sub && <p className="text-xs font-medium text-slate-700">{sub}</p>}
        <p className="mt-auto pt-1 text-xs leading-5 text-slate-500">{note}</p>
      </CardContent>
    </Card>
  );
}

export function HowItIsGoing({ fullPage = false }: { fullPage?: boolean }) {
  const { user, accessToken } = useAuth();
  const isOwner = Boolean(user?.roles?.includes(Role.SUPER_ADMIN));
  const [data, setData] = useState<HowItIsGoingData | null>(null);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    if (!accessToken || !isOwner) return;
    setError('');
    try {
      const value = await ApiClient.json<HowItIsGoingData>(
        '/analytics/how-it-is-going',
        accessToken,
      );
      if (!value || !value.invitedJoined7d) throw new Error('Could not load these numbers');
      setData(value);
    } catch (e: unknown) {
      setError(
        e instanceof ApiError && e.status < 500
          ? e.message
          : 'Please try again in a moment.',
      );
    }
  }, [accessToken, isOwner]);

  useEffect(() => {
    void load();
  }, [load]);

  if (!isOwner) return null;

  return (
    <section aria-labelledby="how-it-is-going-heading" className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2
            id="how-it-is-going-heading"
            className="text-base font-semibold text-slate-900"
          >
            How it is going
          </h2>
          <p className="text-xs text-slate-600">
            Groups smaller than 5 are shown as &ldquo;fewer than 5&rdquo;. No names are included.
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-3 text-xs text-slate-600">
          {data && <span>Updated {formatDateTimeNepal(data.generatedAt)}</span>}
          {!fullPage && (
            <Link
              href="/how-it-is-going"
              className="inline-flex min-h-[44px] items-center font-medium text-maroon-800 underline underline-offset-2 sm:min-h-0"
            >
              Open full view
            </Link>
          )}
        </div>
      </div>

      {error && (
        <ErrorState
          title="Could not load numbers"
          message={error}
          onRetry={() => void load()}
        />
      )}

      {!data && !error && (
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          <Skeleton className="h-36 w-full rounded-xl" />
          <Skeleton className="h-36 w-full rounded-xl" />
          <Skeleton className="h-36 w-full rounded-xl" />
        </div>
      )}

      {data && (
        <>
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            <MetricCard
              title="Invited people joined within 7 days"
              value={
                data.invitedJoined7d.percent !== null
                  ? `${data.invitedJoined7d.percent}%`
                  : data.invitedJoined7d.joinedWithin7Days.display
              }
              sub={`${data.invitedJoined7d.joinedWithin7Days.display} joined · ${data.invitedJoined7d.invited.display} invited`}
              note={data.invitedJoined7d.note}
            />
            <MetricCard
              title="Members active this week"
              value={data.weeklyActiveMembers.activeLast7Days.display}
              sub="Estimate (no separate app-open ping yet)"
              note={data.weeklyActiveMembers.note}
            />
            <MetricCard
              title="Households with at least one member"
              value="Not tracked yet"
              sub={`Shared on map: ${data.householdsConnected.optInMapHouseholds.display}`}
              note={data.householdsConnected.note}
            />
            <MetricCard
              title="Event replies 3 days before"
              value={
                data.eventReplies3dBefore.percent !== null
                  ? `${data.eventReplies3dBefore.percent}%`
                  : data.eventReplies3dBefore.repliedBy3DaysBefore.display
              }
              sub={`${data.eventReplies3dBefore.repliedBy3DaysBefore.display} replied · ${data.eventReplies3dBefore.invited.display} invited (${data.eventReplies3dBefore.eventsCounted.display} events)`}
              note={data.eventReplies3dBefore.note}
            />
            <MetricCard
              title="Active this week, over 55"
              value={data.weeklyActiveOver55.activeLast7Days.display}
              sub={`Known birth dates: ${data.weeklyActiveOver55.knownBirthDateMembers.display}`}
              note={data.weeklyActiveOver55.note}
            />
            <MetricCard
              title="Hours an open request waits"
              value={
                data.requestWaitHours.medianHours !== null
                  ? `${data.requestWaitHours.medianHours} h`
                  : data.requestWaitHours.totalOpen.display === '0'
                  ? '0 waiting'
                  : 'Too few to show median'
              }
              sub={`${data.requestWaitHours.totalOpen.display} open${
                data.requestWaitHours.oldestHours !== null
                  ? ` · oldest ${data.requestWaitHours.oldestHours} h`
                  : ''
              }`}
              note={data.requestWaitHours.note}
            />
          </div>

          {fullPage && data.requestWaitHours.queues.length > 0 && (
            <Card>
              <CardContent className="space-y-3 py-5">
                <h3 className="text-sm font-semibold text-slate-900">
                  Open requests by queue
                </h3>
                <ul className="divide-y divide-slate-100 text-sm">
                  {data.requestWaitHours.queues.map((q) => (
                    <li
                      key={q.key}
                      className="flex flex-wrap items-center justify-between gap-2 py-2.5"
                    >
                      <span className="text-slate-800">{q.label}</span>
                      <span className="text-xs text-slate-600">
                        {q.open.display} open
                        {q.medianHours !== null ? ` · median ${q.medianHours} h` : ''}
                        {q.oldestHours !== null ? ` · oldest ${q.oldestHours} h` : ''}
                      </span>
                    </li>
                  ))}
                </ul>
              </CardContent>
            </Card>
          )}
        </>
      )}
    </section>
  );
}
