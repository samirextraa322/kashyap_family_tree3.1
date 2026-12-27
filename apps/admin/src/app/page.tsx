'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import {
  ArrowRight,
  Calendar,
  CheckCircle2,
  Copy,
  FileCheck2,
  Flag,
  GitBranch,
  HeartHandshake,
  Home,
  MapPin,
  MessageCircle,
  MessageSquare,
  UserCheck,
  UserCircle,
  UserMinus,
  Users,
} from 'lucide-react';
import { useAuth } from '../context/auth-context';
import { formatDateTimeNepal } from '../lib/format';
import { ApiClient, ApiError } from '../lib/api-client';
import { mayOpen } from '../lib/nav-roles';
import { branchDisplayLabel, visibleBranchCode } from '../lib/family-admin';
import type { AttentionDto, AttentionKey } from '@kashyap/contracts';
import {
  Alert,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../components/ui';
import { Monogram } from '../components/Monogram';
import { useDashboardCounts } from '../components/DashboardCountsContext';
import { HowItIsGoing } from '../components/HowItIsGoing';
import { FamilyHome } from '../components/family-branches/FamilyHome';
import { apiFetch } from '../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

interface QueueMeta {
  label: string;
  shortTitle: string;
  subtitle: string;
  action: string;
  href: string;
  tone: 'blush' | 'stone' | 'amber';
  icon: React.ComponentType<{ className?: string; strokeWidth?: number | string }>;
}

const QUEUES: Record<AttentionKey, QueueMeta> = {
  claims: {
    label: 'People asking to be linked to a family record',
    shortTitle: 'Link requests',
    subtitle: 'Waiting for review',
    action: 'Review',
    href: '/claims',
    tone: 'blush',
    icon: UserCheck,
  },
  changes: {
    label: 'Changes family members asked for',
    shortTitle: 'Change requests',
    subtitle: 'Waiting for a yes',
    action: 'Review',
    href: '/change-requests',
    tone: 'stone',
    icon: FileCheck2,
  },
  duplicates: {
    label: 'Possible duplicate people',
    shortTitle: 'Possible duplicates',
    subtitle: 'Never combined by itself',
    action: 'Compare',
    href: '/duplicates',
    tone: 'amber',
    icon: Copy,
  },
  marriages: {
    label: 'Marriages waiting to be verified',
    shortTitle: 'Marriages to check',
    subtitle: 'Waiting for review',
    action: 'Check',
    href: '/marriages',
    tone: 'stone',
    icon: HeartHandshake,
  },
  disputes: {
    label: 'Disputed links',
    shortTitle: 'Disputed links',
    subtitle: 'Needs a calm look',
    action: 'Open',
    href: '/claims',
    tone: 'blush',
    icon: UserCheck,
  },
  posts: {
    label: 'Posts to check',
    shortTitle: 'Posts to check',
    subtitle: 'Shared in community',
    action: 'Review',
    href: '/community',
    tone: 'stone',
    icon: Home,
  },
  comments: {
    label: 'Reported comments',
    shortTitle: 'Reported comments',
    subtitle: 'Needs a look',
    action: 'Review',
    href: '/community',
    tone: 'amber',
    icon: MessageCircle,
  },
  messages: {
    label: 'Reported messages',
    shortTitle: 'Reported messages',
    subtitle: 'Needs a look',
    action: 'Review',
    href: '/chat',
    tone: 'amber',
    icon: MessageSquare,
  },
  reports: {
    label: 'Reported events and photos',
    shortTitle: 'Event reports',
    subtitle: 'Needs a look',
    action: 'Review',
    href: '/reports',
    tone: 'amber',
    icon: Flag,
  },
  removals: {
    label: 'Requests to remove a person',
    shortTitle: 'Removal requests',
    subtitle: 'Two-person approval',
    action: 'Open',
    href: '/removal-requests',
    tone: 'blush',
    icon: UserMinus,
  },
  locations: {
    label: 'Household locations to check',
    shortTitle: 'Household map',
    subtitle: 'Waiting to confirm',
    action: 'Review',
    href: '/map',
    tone: 'stone',
    icon: MapPin,
  },
};

interface Health {
  status?: string;
  database?: string;
  mediaStorage?: string;
}

interface BranchSummary {
  id: string;
  nameNepali?: string;
  nameEnglish?: string;
  code: string;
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

const SUMMARY_TONES: Record<'blush' | 'stone' | 'amber', { card: string; count: string; iconBg: string }> = {
  blush: { card: 'bg-[#F9ECED]', count: 'text-[#A8182D]', iconBg: 'bg-white/80 text-[#A8182D]' },
  stone: { card: 'bg-[#F3F0EB]', count: 'text-[#1F1A17]', iconBg: 'bg-white/80 text-[#574D44]' },
  amber: { card: 'bg-[#F8F1E1]', count: 'text-[#7A5A1E]', iconBg: 'bg-white/80 text-[#7A5A1E]' },
};

export default function Dashboard() {
  const router = useRouter();
  const {
    user,
    accessToken,
    isLoading,
    reconnecting,
    familyAccess,
    familyAdmin,
    isFamilyOnlyAdmin,
    familyBranchesEnabled,
  } = useAuth();
  const { setCounts } = useDashboardCounts();
  const showFamilyHome =
    familyBranchesEnabled && isFamilyOnlyAdmin && familyAdmin !== null && !familyAdmin.hasAppRole;
  const [data, setData] = useState<AttentionDto | null>(null);
  const [persons, setPersons] = useState<number | null>(null);
  const [branches, setBranches] = useState<BranchSummary[] | null>(null);
  const [health, setHealth] = useState<Health | 'unreachable' | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!isLoading && !reconnecting && (!user || !accessToken)) router.replace('/login');
  }, [isLoading, reconnecting, user, accessToken, router]);

  const loadDashboard = useCallback(async () => {
    if (!accessToken) return;
    setError('');
    // The health answer carries its own 503 when something is down, so read the body either way.
    apiFetch(`${API}/health/ready`, { cache: 'no-store' })
      .then((response) => response.json().catch(() => null))
      .then((value: unknown) => {
        if (value && typeof value === 'object') {
          setHealth(value as Health);
        } else {
          setHealth('unreachable');
        }
      })
      .catch(() => setHealth('unreachable'));

    ApiClient.json<{ persons?: number }>('/audit/dashboard', accessToken)
      .then((value) => {
        setPersons(typeof value?.persons === 'number' ? value.persons : null);
      })
      .catch(() => setPersons(null));

    ApiClient.listBranches()
      .then((list) => {
        setBranches(Array.isArray(list) ? list : []);
      })
      .catch(() => setBranches(null));

    try {
      const value = await ApiClient.json<AttentionDto>('/audit/attention', accessToken);
      if (!value || !Array.isArray(value.items)) {
        setError('The server sent an unexpected answer. Please try again in a moment.');
        setData(null);
        return;
      }
      setData(value);
      setCounts(
        Object.fromEntries(
          value.items
            .filter((item) => item && typeof item.key === 'string' && typeof item.count === 'number')
            .map((item) => [item.key, item.count]),
        ),
      );
    } catch (e: unknown) {
      setError(e instanceof ApiError && e.status < 500 ? e.message : 'Please try again in a moment.');
    }
  }, [accessToken, setCounts]);

  useEffect(() => {
    if (isLoading || !accessToken || showFamilyHome) return;
    void loadDashboard();
  }, [accessToken, isLoading, loadDashboard, showFamilyHome]);

  const waiting = (data?.items ?? []).filter((item) => item && item.count > 0 && QUEUES[item.key]);
  const roles = user?.roles ?? [];
  const canOpenBranches = mayOpen('/branches', roles, familyAccess);

  if (isLoading || (reconnecting && !accessToken)) {
    return (
      <PageContainer aria-label="Loading dashboard">
        <Skeleton className="h-9 w-64" />
        <p className="text-sm text-[#574D44]">Loading today’s family tasks…</p>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <Skeleton className="h-32 w-full rounded-[20px]" />
          <Skeleton className="h-32 w-full rounded-[20px]" />
          <Skeleton className="h-32 w-full rounded-[20px]" />
          <Skeleton className="h-32 w-full rounded-[20px]" />
        </div>
      </PageContainer>
    );
  }

  if (!user || !accessToken) {
    return <p className="text-sm text-[#574D44]">Opening sign in...</p>;
  }

  if (showFamilyHome && familyAdmin) {
    return <FamilyHome accessToken={accessToken} family={familyAdmin} />;
  }

  // Pick up to 4 summary cards showing real waiting counts from /audit/attention.
  const summaryItems = waiting.slice(0, 4);

  return (
    <PageContainer className="space-y-8">
      <PageHeader
        eyebrow="Bansaj"
        title="Home dashboard"
        description="What needs you today, branches at a glance, and quiet shortcuts to your family records."
        actions={
          canOpenBranches ? (
            <Link
              href="/branches"
              className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white shadow-warm transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
            >
              <GitBranch className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
              <span>View all branches</span>
            </Link>
          ) : (
            <Link
              href="/people"
              className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white shadow-warm transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
            >
              <Users className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
              <span>Open people</span>
            </Link>
          )
        }
      />

      {error && (
        <ErrorState
          title="We could not load today’s list"
          message={error}
          onRetry={() => void loadDashboard()}
        />
      )}

      {!data && !error && (
        <div className="space-y-3" aria-label="Loading counts">
          <p className="text-sm text-[#574D44]">Loading today’s family tasks…</p>
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <Skeleton className="h-32 w-full rounded-[20px]" />
            <Skeleton className="h-32 w-full rounded-[20px]" />
            <Skeleton className="h-32 w-full rounded-[20px]" />
            <Skeleton className="h-32 w-full rounded-[20px]" />
          </div>
        </div>
      )}

      {/* Calm summary cards using real counts already loaded from /audit/attention */}
      {data && summaryItems.length > 0 && (
        <div
          aria-label="Today’s summary"
          className="grid grid-cols-2 gap-3 sm:gap-4 lg:grid-cols-4"
        >
          {summaryItems.map((item) => {
            const meta = QUEUES[item.key];
            const Icon = meta.icon;
            const palette = SUMMARY_TONES[meta.tone];
            return (
              <div
                key={item.key}
                className={`flex min-w-0 flex-col justify-between rounded-[20px] p-4 sm:p-5 ${palette.card}`}
              >
                <div className="flex items-start justify-between gap-2">
                  <span
                    className={`inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full sm:h-9 sm:w-9 ${palette.iconBg}`}
                    aria-hidden="true"
                  >
                    <Icon className="h-4 w-4" strokeWidth={1.65} />
                  </span>
                  <span className="rounded-full bg-white/80 px-2 py-0.5 text-[10px] font-semibold text-[#574D44] sm:px-2.5 sm:py-1 sm:text-[11px]">
                    Waiting
                  </span>
                </div>
                <div className="mt-3 sm:mt-4">
                  <p className={`text-2xl font-bold leading-none sm:text-3xl ${palette.count}`}>{item.count}</p>
                  <p className="mt-1.5 break-words text-xs font-semibold text-[#1F1A17] sm:mt-2 sm:text-sm">{meta.shortTitle}</p>
                  <p className="mt-0.5 break-words text-[11px] text-[#574D44] sm:text-xs">{meta.subtitle}</p>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {/* Main two-column area like p1: Waiting for your decision + Branches at a glance */}
      <div className="grid gap-6 lg:grid-cols-[minmax(0,1.55fr)_minmax(0,1fr)] lg:items-start">
        {data && (
          <section
            aria-labelledby="attention-heading"
            className="rounded-[20px] bg-[#F3F0EB] p-5 sm:p-6"
          >
            <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
              <div>
                <h2 id="attention-heading" className="text-lg font-bold text-[#1F1A17]">
                  What needs you today
                </h2>
                <p className="mt-0.5 text-xs text-[#574D44]">
                  Updated {formatDateTimeNepal(data.generatedAt)}
                </p>
              </div>
              {waiting.length > 0 && (
                <span className="rounded-full bg-white px-3 py-1 text-xs font-semibold text-[#574D44]">
                  {waiting.length} {waiting.length === 1 ? 'group' : 'groups'}
                </span>
              )}
            </div>

            {waiting.length === 0 ? (
              <div className="flex items-start gap-3.5 rounded-[16px] bg-[#E7F0E6] p-5">
                <CheckCircle2
                  className="mt-0.5 h-5 w-5 shrink-0 text-[#2B5930]"
                  strokeWidth={1.75}
                  aria-hidden="true"
                />
                <div>
                  <p className="text-sm font-semibold text-[#18331B]">
                    Nothing is waiting for you today.
                  </p>
                  <p className="mt-0.5 text-sm text-[#234A27]">
                    All caught up — no requests, duplicates, or reports need your answer right now.
                  </p>
                </div>
              </div>
            ) : (
              <ul className="space-y-3">
                {waiting.map((item, idx) => {
                  const meta = QUEUES[item.key];
                  const Icon = meta.icon;
                  return (
                    <li key={item.key}>
                      <Link
                        href={meta.href}
                        className="group flex min-h-[72px] flex-wrap items-center gap-3.5 rounded-[16px] bg-white p-4 shadow-warm transition-colors hover:bg-[#FAF8F5] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] sm:flex-nowrap"
                      >
                        <span
                          aria-hidden="true"
                          className={`inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full ${
                            idx === 0
                              ? 'bg-[#F9ECED] text-[#A8182D]'
                              : meta.tone === 'amber'
                              ? 'bg-[#F8F1E1] text-[#7A5A1E]'
                              : 'bg-[#F3F0EB] text-[#574D44]'
                          }`}
                        >
                          <Icon className="h-4 w-4" strokeWidth={1.65} />
                        </span>
                        <div className="min-w-0 flex-1">
                          <p className="text-sm font-semibold text-[#1F1A17]">
                            <span className="mr-1.5 inline-flex items-center rounded-full bg-[#F9ECED] px-2 py-0.5 text-xs font-bold text-[#8A1224]">
                              {item.count}
                            </span>
                            {meta.label}
                          </p>
                          <p className="mt-0.5 text-xs text-[#574D44]">{meta.subtitle}</p>
                        </div>
                        <span
                          className={`inline-flex shrink-0 items-center gap-1.5 rounded-full px-4 py-2 text-xs font-semibold transition-colors ${
                            idx === 0
                              ? 'bg-[#A8182D] text-white group-hover:bg-[#8A1224]'
                              : 'bg-[#F3F0EB] text-[#1F1A17] group-hover:bg-[#E9E3DA]'
                          }`}
                        >
                          <span>{meta.action}</span>
                          <ArrowRight className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                        </span>
                      </Link>
                    </li>
                  );
                })}
              </ul>
            )}

            <p className="mt-4 text-xs leading-relaxed text-[#574D44]">
              Simple approvals stay calm and clear here. Every decision asks before making lasting changes.
            </p>
          </section>
        )}

        {/* Right column: Branches at a glance (only real fields from /genealogy/branches) */}
        <section
          aria-labelledby="branches-glance-heading"
          className="rounded-[20px] bg-[#F3F0EB] p-5 sm:p-6"
        >
          <div className="mb-4 flex items-center justify-between gap-2">
            <h2 id="branches-glance-heading" className="text-lg font-bold text-[#1F1A17]">
              Branches at a glance
            </h2>
            {canOpenBranches && (
              <Link
                href="/branches"
                className="inline-flex min-h-[44px] items-center gap-1 text-xs font-semibold text-[#A8182D] hover:underline sm:min-h-0"
              >
                <span>Open map</span>
                <ArrowRight className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
              </Link>
            )}
          </div>

          {branches === null ? (
            <div className="space-y-2.5">
              <Skeleton className="h-14 w-full rounded-[14px] bg-white/70" />
              <Skeleton className="h-14 w-full rounded-[14px] bg-white/70" />
            </div>
          ) : branches.length === 0 ? (
            <div className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
              No branches listed yet.
            </div>
          ) : (
            <ul className="space-y-2.5">
              {branches.slice(0, 6).map((b) => {
                // Keep dashboard English-only (admin-shell E2E checks for no Devanagari on /).
                const label = branchDisplayLabel({ nameEnglish: b.nameEnglish, code: b.code }, 'Family branch', true);
                const code = visibleBranchCode(b.code);
                return (
                  <li
                    key={b.id}
                    className="flex items-center gap-3 rounded-[16px] bg-white px-4 py-3 shadow-warm"
                  >
                    <Monogram name={label} seed={b.id} size="sm" />
                    <div className="min-w-0 flex-1">
                      <p className="truncate text-sm font-semibold text-[#1F1A17]">{label}</p>
                      {code && <p className="truncate text-xs text-[#6B5F54]">{code}</p>}
                    </div>
                  </li>
                );
              })}
            </ul>
          )}

          {branches && branches.length > 6 && (
            <p className="mt-3 text-xs text-[#574D44]">
              Showing 6 of {branches.length} branches.
            </p>
          )}
        </section>
      </div>

      {/* Directory total & system status */}
      <div className="grid gap-4 sm:grid-cols-2">
        {persons !== null && (
          <div className="flex flex-wrap items-center justify-between gap-3 rounded-[20px] bg-white p-6 shadow-warm">
            <div>
              <p className="text-sm font-medium text-[#574D44]">Total people in directory</p>
              <p className="mt-1 text-3xl font-bold text-[#1F1A17]">{persons}</p>
            </div>
            <Link
              href="/people"
              className="inline-flex min-h-[44px] items-center rounded-full bg-[#F3F0EB] px-4 py-2 text-xs font-semibold text-[#1F1A17] transition-colors hover:bg-[#E9E3DA] sm:min-h-[36px]"
            >
              Open directory
            </Link>
          </div>
        )}
        {health && (
          <div
            className={`space-y-1.5 rounded-[20px] p-6 text-sm ${
              health === 'unreachable' || health.status !== 'ok'
                ? 'bg-[#F9ECED]'
                : 'bg-[#E7F0E6]'
            }`}
          >
            <h2 className="font-semibold text-[#1F1A17]">System</h2>
            {health === 'unreachable' ? (
              <p className="text-[#8A1224]">
                The server could not be reached. Try again in a few minutes.
              </p>
            ) : health.status === 'ok' ? (
              <p className="text-[#234A27]">Everything is working.</p>
            ) : (
              <>
                {health.database !== 'up' && (
                  <p className="text-[#8A1224]">The records database is not responding.</p>
                )}
                {health.mediaStorage !== 'up' && (
                  <p className="text-[#8A1224]">Photo and file storage is not working.</p>
                )}
                <p className="text-[#574D44]">
                  If this does not clear soon, tell your technical helper.
                </p>
              </>
            )}
          </div>
        )}
      </div>

      <section aria-labelledby="shortcuts-heading" className="space-y-4">
        <h2 id="shortcuts-heading" className="text-lg font-bold text-[#1F1A17]">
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
              className="group rounded-[20px] bg-white p-5 shadow-warm transition-colors hover:bg-[#F3F0EB] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]"
            >
              <div className="flex items-center gap-3">
                <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#574D44] transition-colors group-hover:bg-white group-hover:text-[#A8182D]">
                  <Icon className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                </div>
                <h3 className="text-sm font-semibold text-[#1F1A17]">{title}</h3>
              </div>
              <p className="mt-3 text-sm leading-relaxed text-[#574D44]">{description}</p>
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
