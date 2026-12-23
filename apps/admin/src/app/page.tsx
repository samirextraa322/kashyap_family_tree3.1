'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import {
  ArrowRight,
  Calendar,
  FileCheck2,
  Home,
  MapPin,
  MessageSquare,
  UserCheck,
  UserCircle,
  Users,
} from 'lucide-react';
import { useAuth } from '../context/auth-context';
import { formatEnumLabel } from '../lib/format';
import { Alert, Badge, Card, CardContent, PageHeader, Skeleton } from '../components/ui';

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
    title: 'Household localities',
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
  const [data, setData] = useState<DashboardData | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!isLoading && (!user || !accessToken)) router.replace('/login');
  }, [isLoading, user, accessToken, router]);

  useEffect(() => {
    if (isLoading || !accessToken) return;
    let stopped = false;
    fetch(`${API}/audit/dashboard`, { headers: { Authorization: `Bearer ${accessToken}` } })
      .then(async (r) => {
        const value = await r.json();
        if (!r.ok) throw new Error(value.message || 'Dashboard unavailable');
        if (!stopped) {
          setData(value);
          setError('');
        }
      })
      .catch((e: unknown) => {
        if (!stopped) setError(e instanceof Error ? e.message : 'Dashboard unavailable');
      });
    return () => {
      stopped = true;
    };
  }, [accessToken, isLoading]);

  if (isLoading) {
    return (
      <section className="space-y-6" aria-label="Loading dashboard">
        <Skeleton className="h-9 w-64" />
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          <Skeleton className="h-28 w-full rounded-xl" />
          <Skeleton className="h-28 w-full rounded-xl" />
          <Skeleton className="h-28 w-full rounded-xl" />
        </div>
      </section>
    );
  }

  if (!user || !accessToken) {
    return <p className="text-sm text-slate-600">Opening sign in...</p>;
  }

  const queueItems = data
    ? [
        {
          label: 'Pending claims',
          value: data.pendingClaims ?? 0,
          href: '/claims',
          icon: UserCheck,
        },
        {
          label: 'Change requests',
          value: data.pendingChanges ?? 0,
          href: '/change-requests',
          icon: FileCheck2,
        },
        {
          label: 'Location reviews',
          value: data.pendingLocations ?? 0,
          href: '/map',
          icon: MapPin,
        },
      ]
    : [];

  return (
    <section className="space-y-8">
      <PageHeader
        eyebrow="Nepali Bansawali"
        title="Executive Dashboard"
        description="Pending administrative reviews and family record areas in one place."
      />

      {error && <Alert variant="error">{error}</Alert>}

      {!data && !error && (
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          <Skeleton className="h-28 w-full rounded-xl" />
          <Skeleton className="h-28 w-full rounded-xl" />
          <Skeleton className="h-28 w-full rounded-xl" />
        </div>
      )}

      {data && (
        <div className="space-y-6">
          <div className="flex flex-wrap items-center gap-2 text-xs text-slate-600">
            <Badge variant="maroon">
              {data.scope === 'GLOBAL' ? formatEnumLabel('GLOBAL') : formatEnumLabel('BRANCH')}
            </Badge>
            {data.generatedAt && (
              <span>Updated {new Date(data.generatedAt).toLocaleString()}</span>
            )}
          </div>

          <section aria-labelledby="queue-heading" className="space-y-3">
            <h2 id="queue-heading" className="text-base font-semibold text-slate-900">
              Waiting for review
            </h2>
            <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
              {queueItems.map(({ label, value, href, icon: Icon }) => (
                <Link
                  key={label}
                  href={href}
                  className="group rounded-xl border border-slate-200 bg-white p-5 shadow-sm transition hover:border-maroon-500 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-maroon-600"
                >
                  <div className="flex items-start justify-between gap-3">
                    <div>
                      <p className="text-sm font-medium text-slate-600">{label}</p>
                      <p className="mt-2 text-3xl font-bold tracking-tight text-slate-900">
                        {value}
                      </p>
                    </div>
                    <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-maroon-50 text-maroon-700">
                      <Icon className="h-4 w-4" aria-hidden="true" />
                    </div>
                  </div>
                  <p className="mt-3 inline-flex items-center gap-1 text-xs font-medium text-maroon-700 group-hover:underline">
                    Review queue
                    <ArrowRight className="h-3 w-3" aria-hidden="true" />
                  </p>
                </Link>
              ))}
            </div>
          </section>

          <Card>
            <CardContent className="flex flex-wrap items-center justify-between gap-4 py-4">
              <div className="flex items-center gap-3">
                <div className="flex h-10 w-10 items-center justify-center rounded-lg bg-gold-100 text-gold-900">
                  <Users className="h-5 w-5" aria-hidden="true" />
                </div>
                <div>
                  <p className="text-sm font-medium text-slate-600">Persons</p>
                  <p className="text-2xl font-bold text-slate-900">{data.persons ?? 0}</p>
                </div>
              </div>
              <Link
                href="/people"
                className="inline-flex items-center gap-1.5 rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
              >
                Open directory
                <ArrowRight className="h-4 w-4" aria-hidden="true" />
              </Link>
            </CardContent>
          </Card>
        </div>
      )}

      <section aria-labelledby="areas-heading" className="space-y-3">
        <h2 id="areas-heading" className="text-base font-semibold text-slate-900">
          Application areas
        </h2>
        <nav
          aria-label="Application areas"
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
    </section>
  );
}
