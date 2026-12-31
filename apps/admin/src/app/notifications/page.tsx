'use client';

import { navigateInFamily } from '../../lib/session';

import { useCallback, useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { Bell, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { formatDateTimeNepal } from '../../lib/format';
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
import { apiFetch } from '../../lib/session';

interface Notice {
  id: string;
  category: string;
  message: string;
  destination: string;
  createdAt: string;
  readAt: string | null;
}
interface Inbox {
  items: Notice[];
  unreadCount: number;
  nextCursor: string | null;
}
type Options = {
  inAppEnabled: boolean;
  workflowEnabled: boolean;
  chatEnabled: boolean;
  familyEventsEnabled: boolean;
  postAnswersEnabled?: boolean;
};

const BASE = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const ALLOWED_DESTINATIONS: Record<string, string> = {
  '/claims': 'Open claims',
  '/change-requests': 'Open change requests',
  '/chat': 'Open messages',
  '/calendar': 'Open calendar',
  '/broadcasts': 'Open notices',
  '/community': 'Open community',
};

function destinationLabel(destination: string): string {
  return ALLOWED_DESTINATIONS[destination] ?? 'View update';
}

const settings: { key: keyof Options; label: string }[] = [
  { key: 'inAppEnabled', label: 'In app notifications' },
  { key: 'workflowEnabled', label: 'Claims and change requests' },
  { key: 'chatEnabled', label: 'Messages' },
  { key: 'familyEventsEnabled', label: 'Events' },
  { key: 'postAnswersEnabled', label: 'Answers to my posts' },
];

export default function NotificationsPage() {
  const { accessToken, isLoading } = useAuth();
  const router = useRouter();
  const [inbox, setInbox] = useState<Inbox | null>(null);
  const [options, setOptions] = useState<Options | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  const request = useCallback(
    async (path: string, method = 'GET', body?: unknown) => {
      const response = await apiFetch(`${BASE}/notifications${path}`, {
        method,
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
      const value = await response.json();
      if (!response.ok) throw new Error(value.message || 'Could not load notifications');
      return value;
    },
    [accessToken],
  );

  const load = useCallback(async () => {
    if (!accessToken || isLoading) return;
    try {
      const [page, prefs] = await Promise.all([request(''), request('/preferences')]);
      if (!page || !Array.isArray(page.items)) {
        setError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setInbox(page);
      setOptions(prefs && typeof prefs === 'object' ? prefs : null);
      setError('');
    } catch (e) {
      setError((e as Error).message);
    }
  }, [accessToken, isLoading, request]);

  useEffect(() => {
    void load();
  }, [load]);

  async function task(work: () => Promise<void>) {
    setBusy(true);
    setError('');
    try {
      await work();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function open(item: Notice) {
    await task(async () => {
      await request(`/${item.id}/read`, 'POST');
      if (item.destination in ALLOWED_DESTINATIONS) {
        navigateInFamily(item.destination, router.push);
        return;
      }
      await load();
    });
  }

  if (isLoading) {
    return (
      <PageContainer width="reading" aria-label="Loading notifications">
        <Skeleton className="h-9 w-48" />
        <Skeleton className="h-40 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">Sign in for notifications.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Operations"
        title="Notifications"
        description="View workflow alerts, message notices, and update your notification preferences."
        actions={
          <Link
            className="inline-flex min-h-[44px] items-center rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 sm:min-h-[34px] sm:text-xs"
            href="/follows"
          >
            Manage follows
          </Link>
        }
      />

      {error && (
        <ErrorState
          title="Could not load notifications"
          message={error}
          onRetry={() => void load()}
        />
      )}

      <div className="flex flex-wrap items-center justify-between gap-3">
        <div role="status" className="text-sm font-medium text-slate-700">
          Unread notifications: <Badge variant="maroon">{inbox?.unreadCount ?? 0}</Badge>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
            <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
            Refresh inbox
          </Button>
          <Button
            size="sm"
            variant="outline"
            disabled={busy || !inbox?.unreadCount}
            onClick={() =>
              void task(async () => {
                await request('/read-all', 'POST');
                await load();
              })
            }
          >
            Mark all read
          </Button>
        </div>
      </div>

      {options && (
        <Card>
          <CardContent>
            <fieldset className="space-y-2.5">
              <legend className="text-sm font-semibold text-slate-900">Preferences</legend>
              <div className="grid gap-2 sm:grid-cols-2">
                {settings.filter(({ key }) => key in options).map(({ key, label }) => (
                  <label
                    key={key}
                    className="flex min-h-[44px] items-center gap-2 rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm text-slate-800"
                  >
                    <input
                      type="checkbox"
                      checked={options[key]}
                      disabled={busy}
                      onChange={(e) =>
                        void task(async () =>
                          setOptions(
                            await request('/preferences', 'PATCH', { [key]: e.target.checked }),
                          ),
                        )
                      }
                    />
                    <span>{label}</span>
                  </label>
                ))}
              </div>
            </fieldset>
          </CardContent>
        </Card>
      )}

      <ol aria-label="Notification inbox" className="space-y-3">
        {inbox?.items.map((item) => (
          <li
            key={item.id}
            className={`rounded-xl border p-4 shadow-sm ${
              item.readAt ? 'border-slate-200 bg-white' : 'border-gold-300 bg-gold-100/40'
            }`}
          >
            <button
              type="button"
              disabled={busy}
              className="min-h-[44px] w-full break-words text-left"
              onClick={() => void open(item)}
            >
              <span className="block text-sm font-semibold text-slate-900">{item.message}</span>
              <span className="mt-1 block text-xs text-slate-600">
                {formatDateTimeNepal(item.createdAt)} · {item.readAt ? 'Read' : 'Unread'} ·{' '}
                {destinationLabel(item.destination)}
              </span>
            </button>
            {item.readAt && (
              <button
                type="button"
                disabled={busy}
                className="mt-1 inline-flex min-h-[44px] items-center text-xs font-medium text-maroon-700 underline sm:mt-2 sm:min-h-0"
                onClick={() =>
                  void task(async () => {
                    await request(`/${item.id}/unread`, 'POST');
                    await load();
                  })
                }
              >
                Mark unread
              </button>
            )}
          </li>
        ))}
      </ol>

      {!inbox && !error && (
        <div className="space-y-3" aria-label="Loading inbox">
          <Skeleton className="h-20 w-full rounded-xl" />
          <Skeleton className="h-20 w-full rounded-xl" />
        </div>
      )}

      {inbox?.items.length === 0 && (
        <EmptyState
          icon={Bell}
          title="No notifications yet"
          description="Workflow alerts, review updates, and messages will appear here."
        />
      )}

      {inbox?.nextCursor && (
        <Button
          size="sm"
          variant="outline"
          disabled={busy}
          onClick={() =>
            void task(async () => {
              const next = (await request(`?cursor=${encodeURIComponent(inbox.nextCursor!)}`)) as Inbox;
              setInbox((current) =>
                current ? { ...next, items: [...current.items, ...next.items] } : next,
              );
            })
          }
        >
          Load older notifications
        </Button>
      )}
    </PageContainer>
  );
}
