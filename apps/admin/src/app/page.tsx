'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import {
  ArrowRight,
  Calendar,
  CheckCircle2,
  FileCheck2,
  Home,
  MapPin,
  MessageSquare,
  UserCheck,
  UserCircle,
  Users,
} from 'lucide-react';
import { useAuth } from '../context/auth-context';
import { formatDateTimeNepal, formatEnumLabel } from '../lib/format';
import {
  Alert,
  Badge,
  Card,
  CardContent,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../components/ui';
import { useDashboardCounts } from '../components/DashboardCountsContext';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

interface DashboardData {
  scope?: string;
  generatedAt?: string;
  persons?: number;
  pendingClaims?: number;
  pendingChanges?: number;
  pendingLocations?: number;
}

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
  const [data, setData] = useState<DashboardData | null>(null);
  const [error, setError] = useState('');
  const [loadingData, setLoadingData] = useState(false);

  useEffect(() => {
    if (!isLoading && (!user || !accessToken)) router.replace('/login');
  }, [isLoading, user, accessToken, router]);

  const loadDashboard = useCallback(async () => {
    if (!accessToken) return;
    setLoadingData(true);
    setError('');
    try {
      const response = await fetch(`${API}/audit/dashboard`, {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      const value = await response.json();
      if (!response.ok) throw new Error(value.message || 'Dashboard unavailable');
      setData(value);
      setCounts({
        pendingClaims: typeof value.pendingClaims === 'number' ? value.pendingClaims : 0,
        pendingChanges: typeof value.pendingChanges === 'number' ? value.pendingChanges : 0,
        pendingLocations: typeof value.pendingLocations === 'number' ? value.pendingLocations : 0,
      });
    } catch (e: unknown) {
      setError(e instanceof Error ? e.message : 'Dashboard unavailable');
    } finally {
      setLoadingData(false);
    }
  }, [accessToken, setCounts]);

  useEffect(() => {
    if (isLoading || !accessToken) return;
    void loadDashboard();
  }, [accessToken, isLoading, loadDashboard]);

  const queueItems = useMemo(() => {
    if (!data) return [];
    const items = [
      {
        label: 'Pending claims',
        description: 'Identity claims waiting for review',
        value: data.pendingClaims ?? 0,
        href: '/claims',
        icon: UserCheck,
      },
      {
        label: 'Change requests',
        description: 'Suggested record updates waiting for approval',
        value: data.pendingChanges ?? 0,
        href: '/change-requests',
        icon: FileCheck2,
      },
      {
        label: 'Location reviews',
        description: 'Household locations waiting for verification',
        value: data.pendingLocations ?? 0,
        href: '/map',
        icon: MapPin,
      },
    ];
    return items.sort((a, b) => b.value - a.value);
  }, [data]);

  const totalPending = queueItems.reduce((sum, item) => sum + item.value, 0);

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
        title="Executive dashboard"
        description="Pending reviews and family record shortcuts in one place."
      />

      {error && (
        <ErrorState
          title="Dashboard could not load"
          message={error}
          onRetry={() => void loadDashboard()}
        />
      )}

      {!data && !error && (
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3" aria-label="Loading counts">
          <Skeleton className="h-32 w-full rounded-xl" />
          <Skeleton className="h-32 w-full rounded-xl" />
          <Skeleton className="h-32 w-full rounded-xl" />
        </div>
      )}

      {data && (
        <div className="space-y-6">
          <section aria-labelledby="attention-heading" className="space-y-3">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 id="attention-heading" className="text-base font-semibold text-slate-900">
                Needs your attention
              </h2>
              <div className="flex flex-wrap items-center gap-2 text-xs text-slate-600">
                <Badge variant="maroon">
                  {data.scope === 'GLOBAL' ? formatEnumLabel('GLOBAL') : formatEnumLabel('BRANCH')}
                </Badge>
                {data.generatedAt && (
                  <span>Updated {formatDateTimeNepal(data.generatedAt)}</span>
                )}
              </div>
            </div>

            {totalPending === 0 ? (
              <Card className="border-green-200 bg-green-50/70">
                <CardContent className="flex flex-col items-start gap-3 py-5 sm:flex-row sm:items-center sm:justify-between">
                  <div className="flex items-start gap-3">
                    <CheckCircle2
                      className="mt-0.5 h-5 w-5 shrink-0 text-green-700"
                      aria-hidden="true"
                    />
                    <div>
                      <p className="text-sm font-semibold text-green-950">All caught up</p>
                      <p className="text-sm text-green-900/90">
                        There are no pending claims, change requests, or location reviews right now.
                      </p>
                    </div>
                  </div>
                  <Link
                    href="/people"
                    className="inline-flex min-h-[44px] items-center gap-1.5 rounded-lg border border-green-300 bg-white px-3.5 py-2 text-sm font-medium text-green-900 hover:bg-green-100/60 sm:min-h-[38px]"
                  >
                    Browse people
                    <ArrowRight className="h-4 w-4" aria-hidden="true" />
                  </Link>
                </CardContent>
              </Card>
            ) : (
              <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
                {queueItems.map(({ label, description, value, href, icon: Icon }) => (
                  <Link
                    key={label}
                    href={href}
                    className={`group rounded-xl border p-5 shadow-sm transition focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-maroon-600 ${
                      value > 0
                        ? 'border-maroon-200 bg-white hover:border-maroon-500'
                        : 'border-slate-200 bg-white/80 hover:border-slate-300'
                    }`}
                  >
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0">
                        <p className="text-sm font-semibold text-slate-800">{label}</p>
                        <p className="mt-0.5 text-xs text-slate-500">{description}</p>
                        <p
                          className={`mt-3 text-3xl font-bold tracking-tight ${
                            value > 0 ? 'text-maroon-800' : 'text-slate-400'
                          }`}
                        >
                          {value}
                        </p>
                      </div>
                      <div
                        className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-lg ${
                          value > 0
                            ? 'bg-maroon-50 text-maroon-700'
                            : 'bg-slate-100 text-slate-500'
                        }`}
                      >
                        <Icon className="h-5 w-5" aria-hidden="true" />
                      </div>
                    </div>
                    <p className="mt-3 inline-flex items-center gap-1 text-xs font-medium text-maroon-700 group-hover:underline">
                      {value > 0 ? 'Open queue' : 'View history'}
                      <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
                    </p>
                  </Link>
                ))}
              </div>
            )}
          </section>

          <Card>
            <CardContent className="flex flex-wrap items-center justify-between gap-4 py-5">
              <div className="flex items-center gap-3.5">
                <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-lg bg-gold-100 text-gold-900">
                  <Users className="h-5 w-5" aria-hidden="true" />
                </div>
                <div>
                  <p className="text-sm font-medium text-slate-600">Total people in directory</p>
                  <p className="text-2xl font-bold text-slate-900">
                    {loadingData ? '...' : data.persons ?? 0}
                  </p>
                </div>
              </div>
              <Link
                href="/people"
                className="inline-flex min-h-[44px] items-center gap-1.5 rounded-lg border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 sm:min-h-[38px]"
              >
                Open directory
                <ArrowRight className="h-4 w-4" aria-hidden="true" />
              </Link>
            </CardContent>
          </Card>
        </div>
      )}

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

      <Alert variant="info">
        Cultural calculations display unavailable when approved rules or calendar sources are
        missing. Factual family-tree records remain accessible according to privacy settings.
      </Alert>
    </PageContainer>
  );
}
