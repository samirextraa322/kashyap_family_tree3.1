'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import {
  ArrowRight,
  Calendar,
  CheckCircle2,
  Copy,
  HeartHandshake,
  MessageCircle,
  UserMinus,
  FileCheck2,
  Home,
  MapPin,
  MessageSquare,
  UserCheck,
  UserCircle,
  Users,
} from 'lucide-react';
import { useAuth } from '../context/auth-context';
import { formatDateTimeNepal } from '../lib/format';
import { ApiClient, ApiError } from '../lib/api-client';
import type { AttentionDto, AttentionKey } from '@kashyap/contracts';
import {
  Alert,
  Card,
  CardContent,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../components/ui';
import { useDashboardCounts } from '../components/DashboardCountsContext';
import { HowItIsGoing } from '../components/HowItIsGoing';
import { apiFetch } from '../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

const QUEUES: Record<AttentionKey, { label: string; href: string; icon: React.ComponentType<{ className?: string }> }> = {
  claims: { label: 'People asking to be linked to a family record', href: '/claims', icon: UserCheck },
  changes: { label: 'Changes family members asked for', href: '/change-requests', icon: FileCheck2 },
  duplicates: { label: 'Possible duplicate people', href: '/duplicates', icon: Copy },
  marriages: { label: 'Marriages waiting to be verified', href: '/marriages', icon: HeartHandshake },
  disputes: { label: 'Disputed links', href: '/claims', icon: UserCheck },
  posts: { label: 'Posts to check', href: '/community', icon: Home },
  comments: { label: 'Reported comments', href: '/community', icon: MessageCircle },
  messages: { label: 'Reported messages', href: '/chat', icon: MessageSquare },
  removals: { label: 'Requests to remove a person', href: '/removal-requests', icon: UserMinus },
  locations: { label: 'Household locations to check', href: '/map', icon: MapPin },
};

interface Health { status?: string; database?: string; mediaStorage?: string }

const APPLICATION_AREAS = [
  {
    title: 'Family records',
    description: 'Browse, verify, and update family tree entries.',
    href: '/people',
    icon: Users,
  },
  {
    title: 'Community',
    description: 'Review discussions, posts, and moderation cases.',
    href: '/community',
    icon: Home,
  },
  {
    title: 'Calendar',
    description: 'Manage events, audiences, and recurring reminders.',
    href: '/calendar',
    icon: Calendar,
  },
  {
    title: 'Messages',
    description: 'Administer member messaging, groups, and reports.',
    href: '/chat',
    icon: MessageSquare,
  },
  {
    title: 'Household map',
    description: 'Inspect and review submitted household locations.',
    href: '/map',
    icon: MapPin,
  },
  {
    title: 'Your profile',
    description: 'Manage account details, photo, and privacy settings.',
    href: '/profile',
    icon: UserCircle,
  },
] as const;

export default function Dashboard() {
  const router = useRouter();
  const { user, accessToken, isLoading } = useAuth();
  const { setCounts } = useDashboardCounts();
  const [data, setData] = useState<AttentionDto | null>(null);
  const [persons, setPersons] = useState<number | null>(null);
  const [health, setHealth] = useState<Health | 'unreachable' | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!isLoading && (!user || !accessToken)) router.replace('/login');
  }, [isLoading, user, accessToken, router]);

  const loadDashboard = useCallback(async () => {
    if (!accessToken) return;
    setError('');
    // The health answer carries its own 503 when something is down, so read the body either way.
    apiFetch(`${API}/health/ready`, { cache: 'no-store' })
      .then((response) => response.json())
      .then((value: Health) => setHealth(value))
      .catch(() => setHealth('unreachable'));
    ApiClient.json<{ persons?: number }>('/audit/dashboard', accessToken)
      .then((value) => setPersons(value.persons ?? null))
      .catch(() => setPersons(null));
    try {
      const value = await ApiClient.json<AttentionDto>('/audit/attention', accessToken);
      setData(value);
      setCounts(Object.fromEntries(value.items.map((item) => [item.key, item.count])));
    } catch (e: unknown) {
      setError(e instanceof ApiError && e.status < 500 ? e.message : 'Please try again in a moment.');
    }
  }, [accessToken, setCounts]);

  useEffect(() => {
    if (isLoading || !accessToken) return;
    void loadDashboard();
  }, [accessToken, isLoading, loadDashboard]);

  const waiting = (data?.items ?? []).filter((item) => item.count > 0 && QUEUES[item.key]);

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading dashboard">
        <Skeleton className="h-9 w-64" />
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          <Skeleton className="h-32 w-full rounded-xl" />
          <Skeleton className="h-32 w-full rounded-xl" />
          <Skeleton className="h-32 w-full rounded-xl" />
        </div>
      </PageContainer>
    );
  }

  if (!user || !accessToken) {
    return <p className="text-sm text-slate-600">Opening sign in...</p>;
  }

  return (
    <PageContainer className="space-y-8">
      <PageHeader
        eyebrow="Nepali Bansawali"
        title="Home dashboard"
        description="What is waiting for you, and shortcuts to the family records."
      />

      {error && (
        <ErrorState
          title="Dashboard could not load"
          message={error}
          onRetry={() => void loadDashboard()}
        />
      )}

      {!data && !error && <Skeleton className="h-40 w-full rounded-xl" aria-label="Loading counts" />}

      {data && (
        <section aria-labelledby="attention-heading" className="space-y-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 id="attention-heading" className="text-base font-semibold text-slate-900">
              Needs your attention
            </h2>
            <span className="text-xs text-slate-600">Updated {formatDateTimeNepal(data.generatedAt)}</span>
          </div>
          {waiting.length === 0 ? (
            <Card className="border-green-200 bg-green-50/70">
              <CardContent className="flex items-start gap-3 py-5">
                <CheckCircle2 className="mt-0.5 h-5 w-5 shrink-0 text-green-700" aria-hidden="true" />
                <div>
                  <p className="text-sm font-semibold text-green-950">All caught up</p>
                  <p className="text-sm text-green-900/90">Nothing is waiting for you right now.</p>
                </div>
              </CardContent>
            </Card>
          ) : (
            <ul className="divide-y divide-slate-100 overflow-hidden rounded-xl border border-slate-200 bg-white">
              {waiting.map((item) => {
                const { label, href, icon: Icon } = QUEUES[item.key];
                return (
                  <li key={item.key}>
                    <Link href={href} className="flex min-h-[56px] items-center gap-3 px-4 py-3 hover:bg-slate-50">
                      <Icon className="h-5 w-5 shrink-0 text-maroon-700" aria-hidden="true" />
                      <span className="min-w-0 flex-1 text-sm font-medium text-slate-900">{label}</span>
                      <span className="rounded-full bg-maroon-50 px-2.5 py-0.5 text-sm font-bold text-maroon-800">
                        {item.count}
                      </span>
                      <ArrowRight className="h-4 w-4 shrink-0 text-slate-400" aria-hidden="true" />
                    </Link>
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      )}

      <div className="grid gap-4 sm:grid-cols-2">
        {persons !== null && (
          <Card>
            <CardContent className="flex flex-wrap items-center justify-between gap-3 py-5">
              <div>
                <p className="text-sm font-medium text-slate-600">Total people in directory</p>
                <p className="text-2xl font-bold text-slate-900">{persons}</p>
              </div>
              <Link href="/people" className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-800 underline sm:min-h-0">
                Open directory
              </Link>
            </CardContent>
          </Card>
        )}
        {health && (
          <Card>
            <CardContent className="space-y-1 py-5 text-sm">
              <h2 className="font-semibold text-slate-900">System</h2>
              {health === 'unreachable' ? (
                <p className="text-red-800">The server could not be reached. Try again in a few minutes.</p>
              ) : health.status === 'ok' ? (
                <p className="text-green-800">Everything is working.</p>
              ) : (
                <>
                  {health.database !== 'up' && <p className="text-red-800">The records database is not responding.</p>}
                  {health.mediaStorage !== 'up' && <p className="text-red-800">Photo and file storage is not working.</p>}
                  <p className="text-slate-600">If this does not clear soon, tell your technical helper.</p>
                </>
              )}
            </CardContent>
          </Card>
        )}
      </div>

      <section aria-labelledby="shortcuts-heading" className="space-y-3">
        <h2 id="shortcuts-heading" className="text-base font-semibold text-slate-900">
          Shortcuts
        </h2>
        <nav
          aria-label="Application shortcuts"
          className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3"
        >
          {APPLICATION_AREAS.map(({ title, description, href, icon: Icon }) => (
            <Link
              key={href}
              href={href}
              className="group rounded-xl border border-slate-200 bg-white p-5 shadow-sm transition hover:border-maroon-400 hover:bg-slate-50/50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-maroon-600"
            >
              <div className="flex items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-slate-100 text-slate-700 group-hover:bg-maroon-50 group-hover:text-maroon-700">
                  <Icon className="h-4 w-4" aria-hidden="true" />
                </div>
                <h3 className="text-sm font-semibold text-slate-900">{title}</h3>
              </div>
              <p className="mt-2.5 text-sm text-slate-600">{description}</p>
            </Link>
          ))}
        </nav>
      </section>

      <HowItIsGoing />

      <Alert variant="info">
        Cultural calculations display unavailable when approved rules or calendar sources are
        missing. Factual family-tree records remain accessible according to privacy settings.
      </Alert>
    </PageContainer>
  );
}
