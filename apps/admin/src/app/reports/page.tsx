'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal } from '../../lib/format';
import { useAsk } from '../../components/confirm';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  EmptyState,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../../components/ui';
import { plainError } from '../../lib/plain-error';
import { ReportedPhoto } from './ReportedPhoto';

interface ContentReportItem {
  id: string;
  targetType: 'EVENT' | 'EVENT_PHOTO';
  targetId: string;
  eventId: string;
  eventTitle: string;
  reason: string;
  status: 'OPEN' | 'DISMISSED' | 'ACTIONED';
  reviewNotes: string | null;
  createdAt: string;
  reviewedAt: string | null;
}

export default function ContentReportsPage() {
  const router = useRouter();
  const ask = useAsk();
  const { user, accessToken, isLoading, reconnecting } = useAuth();
  const [status, setStatus] = useState<'OPEN' | 'ALL'>('OPEN');
  const [items, setItems] = useState<ContentReportItem[] | null>(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [notDone, setNotDone] = useState('');
  const [busyId, setBusyId] = useState<string | null>(null);
  const mountedRef = useRef(true);
  const loadSeqRef = useRef(0);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      loadSeqRef.current += 1;
    };
  }, []);

  useEffect(() => {
    if (!isLoading && !reconnecting && (!user || !accessToken)) router.replace('/login');
  }, [isLoading, reconnecting, user, accessToken, router]);

  const load = useCallback(async () => {
    if (!accessToken) return;
    const seq = ++loadSeqRef.current;
    const isCurrent = () => mountedRef.current && loadSeqRef.current === seq;
    setError('');
    setItems(null);
    try {
      const result = await ApiClient.json<{ items: ContentReportItem[] }>(
        `/calendar/content-reports?status=${status}`,
        accessToken,
      );
      if (!isCurrent()) return;
      setItems(result.items);
    } catch (e: unknown) {
      if (!isCurrent()) return;
      setError(plainError(e, 'Reports could not load'));
    }
  }, [accessToken, status]);

  useEffect(() => {
    if (isLoading || !accessToken) return;
    void load();
    return () => {
      loadSeqRef.current += 1;
    };
  }, [isLoading, accessToken, load]);

  async function resolve(item: ContentReportItem, decision: 'DISMISSED' | 'ACTIONED') {
    if (!accessToken || busyId) return;
    const { id } = item;
    if (decision === 'ACTIONED' && item.targetType === 'EVENT_PHOTO') {
      const sure = await ask({
        title: 'Remove this photo?',
        message: `The family will no longer see it in “${item.eventTitle}”.`,
        confirmLabel: 'Yes, remove',
        danger: true,
      });
      if (sure === null) return;
    }
    setBusyId(id);
    setNotDone('');
    setNotice('');
    try {
      await ApiClient.json(`/calendar/content-reports/${id}/resolve`, accessToken, 'POST', {
        decision,
      });
      if (!mountedRef.current) return;
      setNotice(decision === 'ACTIONED' ? 'Report handled.' : 'Report dismissed.');
      await load();
    } catch (e: unknown) {
      if (mountedRef.current) setNotDone(plainError(e, 'The report could not be updated. Refresh the list before you try again.'));
    } finally {
      if (mountedRef.current) setBusyId(null);
    }
  }

  if (isLoading || !user || !accessToken) {
    return (
      <PageContainer>
        <Skeleton className="h-32 w-full rounded-xl" />
      </PageContainer>
    );
  }

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow="Safety"
        title="Event and photo reports"
        description="Reports submitted by family members about events or event photos. Reporter names are kept private."
      />

      <div className="flex flex-wrap gap-2">
        <Button
          variant={status === 'OPEN' ? 'primary' : 'secondary'}
          size="sm"
          aria-pressed={status === 'OPEN'}
          onClick={() => setStatus('OPEN')}
        >
          Open
        </Button>
        <Button
          variant={status === 'ALL' ? 'primary' : 'secondary'}
          size="sm"
          aria-pressed={status === 'ALL'}
          onClick={() => setStatus('ALL')}
        >
          All
        </Button>
      </div>

      {notice && <Alert variant="success">{notice}</Alert>}
      {notDone && <Alert variant="error">{notDone}</Alert>}
      {error && <ErrorState title="Could not load reports" message={error} onRetry={() => void load()} />}

      {!items && !error && <Skeleton className="h-40 w-full rounded-xl" />}

      {items && items.length === 0 && (
        <EmptyState
          title="No reports here"
          description={status === 'OPEN' ? 'No open event or photo reports right now.' : 'No event or photo reports recorded yet.'}
        />
      )}

      {items && items.length > 0 && (
        <ul className="space-y-4">
          {items.map((item) => (
            <li key={item.id}>
              <Card>
                <CardContent className="space-y-3 py-5">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="space-y-0.5">
                      <p className="break-words text-sm font-semibold text-slate-900">
                        {item.targetType === 'EVENT_PHOTO' ? 'Event photo' : 'Event'}: {item.eventTitle}
                      </p>
                      <p className="text-xs text-slate-600">
                        Reported {formatDateTimeNepal(item.createdAt)}
                      </p>
                    </div>
                    <Badge variant={item.status === 'OPEN' ? 'warning' : item.status === 'ACTIONED' ? 'success' : 'neutral'}>
                      {item.status === 'OPEN' ? 'Open' : item.status === 'ACTIONED' ? 'Handled' : 'Dismissed'}
                    </Badge>
                  </div>
                  <p className="break-words rounded-lg bg-slate-50 px-3 py-2 text-sm text-slate-800">
                    {item.reason}
                  </p>
                  {item.status === 'OPEN' && item.targetType === 'EVENT_PHOTO' && (
                    <ReportedPhoto eventId={item.eventId} photoId={item.targetId} token={accessToken} />
                  )}
                  {item.reviewedAt && (
                    <p className="text-xs text-slate-600">
                      Reviewed {formatDateTimeNepal(item.reviewedAt)}
                      {item.reviewNotes ? ` · ${item.reviewNotes}` : ''}
                    </p>
                  )}
                  {item.status === 'OPEN' && item.targetType === 'EVENT' && (
                    <p className="text-xs text-slate-600">
                      “Mark handled” only closes this report. The event stays as it is; change or cancel it in Calendar.
                    </p>
                  )}
                  {item.status === 'OPEN' && (
                    <div className="flex flex-wrap gap-2 pt-1">
                      <Button
                        size="sm"
                        disabled={busyId !== null}
                        onClick={() => void resolve(item, 'ACTIONED')}
                      >
                        {item.targetType === 'EVENT_PHOTO' ? 'Remove photo' : 'Mark handled'}
                      </Button>
                      <Button
                        variant="secondary"
                        size="sm"
                        disabled={busyId !== null}
                        onClick={() => void resolve(item, 'DISMISSED')}
                      >
                        Dismiss
                      </Button>
                    </div>
                  )}
                </CardContent>
              </Card>
            </li>
          ))}
        </ul>
      )}
    </PageContainer>
  );
}
