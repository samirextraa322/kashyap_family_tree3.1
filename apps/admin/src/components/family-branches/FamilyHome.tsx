'use client';

import { CodeSharingSetting } from './CodeSharingSetting';
import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import {
  AlertTriangle,
  ArrowRight,
  CheckCircle2,
  Copy,
  FileCheck2,
  Flag,
  GitBranch,
  HeartHandshake,
  History,
  Home,
  Lock,
  MapPin,
  MessageCircle,
  MessageSquare,
  Undo2,
  UserCheck,
  UserMinus,
} from 'lucide-react';
import type {
  AttentionDto,
  AttentionKey,
  FamilyBranchChangeDto,
  FamilyBranchesDto,
} from '@kashyap/contracts';
import { ApiClient, ApiError } from '../../lib/api-client';
import type { FamilyAdminInfo } from '../../lib/family-admin';
import {
  describeBranchChange,
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  getUndoWindowInfo,
  isLostAnswerError,
  FamilyBranchesApi,
} from '../../lib/family-branches';
import { Monogram } from '../Monogram';
import { useDashboardCounts } from '../DashboardCountsContext';
import { PageContainer, PageHeader, Skeleton } from '../ui';
import { BranchErrorBanner } from './BranchErrorBanner';

interface QueueMeta {
  shortTitle: string;
  subtitle: string;
  badge: string;
  title: (count: number) => string;
  action: string;
  href: string;
  tone: 'blush' | 'stone' | 'amber';
  icon: React.ComponentType<{ className?: string; strokeWidth?: number | string }>;
}

const ATTENTION_QUEUES: Record<AttentionKey, QueueMeta> = {
  claims: {
    shortTitle: 'New relatives',
    subtitle: 'Waiting for review',
    badge: 'Needs yes',
    title: (n) => `${n} ${n === 1 ? 'person' : 'people'} asking to link to a record`,
    action: 'Review',
    href: '/claims',
    tone: 'blush',
    icon: UserCheck,
  },
  changes: {
    shortTitle: 'Change requests',
    subtitle: 'Waiting for a yes',
    badge: 'To check',
    title: (n) => `${n} ${n === 1 ? 'change request' : 'change requests'} waiting`,
    action: 'Review',
    href: '/change-requests',
    tone: 'stone',
    icon: FileCheck2,
  },
  duplicates: {
    shortTitle: 'Possible duplicates',
    subtitle: 'Never combined by itself',
    badge: 'Inside family',
    title: (n) => `${n} possible ${n === 1 ? 'duplicate' : 'duplicates'} to compare`,
    action: 'Compare',
    href: '/duplicates',
    tone: 'stone',
    icon: Copy,
  },
  marriages: {
    shortTitle: 'Marriages to check',
    subtitle: 'Waiting for review',
    badge: 'To check',
    title: (n) => `${n} ${n === 1 ? 'marriage' : 'marriages'} waiting to be verified`,
    action: 'Check',
    href: '/marriages',
    tone: 'stone',
    icon: HeartHandshake,
  },
  disputes: {
    shortTitle: 'Disputed links',
    subtitle: 'Needs a calm look',
    badge: 'Needs look',
    title: (n) => `${n} disputed ${n === 1 ? 'link' : 'links'}`,
    action: 'Open',
    href: '/claims',
    tone: 'blush',
    icon: UserCheck,
  },
  posts: {
    shortTitle: 'Posts to check',
    subtitle: 'Shared in community',
    badge: 'Community',
    title: (n) => `${n} ${n === 1 ? 'post' : 'posts'} to review`,
    action: 'Review',
    href: '/community',
    tone: 'stone',
    icon: Home,
  },
  comments: {
    shortTitle: 'Reported comments',
    subtitle: 'Needs a look',
    badge: 'Attention',
    title: (n) => `${n} reported ${n === 1 ? 'comment' : 'comments'}`,
    action: 'Review',
    href: '/community',
    tone: 'amber',
    icon: MessageCircle,
  },
  messages: {
    shortTitle: 'Reported messages',
    subtitle: 'Needs a look',
    badge: 'Attention',
    title: (n) => `${n} reported ${n === 1 ? 'message' : 'messages'}`,
    action: 'Review',
    href: '/chat',
    tone: 'amber',
    icon: MessageSquare,
  },
  reports: {
    shortTitle: 'Event reports',
    subtitle: 'Needs a look',
    badge: 'Attention',
    title: (n) => `${n} reported ${n === 1 ? 'event' : 'events'}`,
    action: 'Review',
    href: '/reports',
    tone: 'amber',
    icon: Flag,
  },
  removals: {
    shortTitle: 'Removal requests',
    subtitle: 'Two-person approval',
    badge: 'Attention',
    title: (n) => `${n} removal ${n === 1 ? 'request' : 'requests'}`,
    action: 'Open',
    href: '/removal-requests',
    tone: 'blush',
    icon: UserMinus,
  },
  locations: {
    shortTitle: 'Household map',
    subtitle: 'Waiting to confirm',
    badge: 'To check',
    title: (n) => `${n} household ${n === 1 ? 'location' : 'locations'} to confirm`,
    action: 'Review',
    href: '/map',
    tone: 'stone',
    icon: MapPin,
  },
};

const TONE_CLASSES = {
  blush: { card: 'bg-[#F9ECED]', iconBg: 'bg-white text-[#A8182D]', count: 'text-[#A8182D]' },
  stone: { card: 'bg-[#F3F0EB]', iconBg: 'bg-white text-[#3D352E]', count: 'text-[#1F1A17]' },
  amber: { card: 'bg-[#F8F1E1]', iconBg: 'bg-white text-[#7A5A1E]', count: 'text-[#7A5A1E]' },
};

export function FamilyHome({
  accessToken,
  family,
}: {
  accessToken: string;
  family: FamilyAdminInfo;
}) {
  const { setCounts } = useDashboardCounts();
  const [attention, setAttention] = useState<AttentionDto | null>(null);
  const [branchesDto, setBranchesDto] = useState<FamilyBranchesDto | null>(null);
  const [changes, setChanges] = useState<FamilyBranchChangeDto[] | null>(null);
  const [loading, setLoading] = useState(true);
  const [attentionError, setAttentionError] = useState<{ message: string; lost: boolean } | null>(null);
  const [branchesError, setBranchesError] = useState<{ message: string; lost: boolean } | null>(null);
  const [canViewHistory, setCanViewHistory] = useState(family.role === 'OWNER');

  const load = useCallback(async () => {
    setLoading(true);
    setAttentionError(null);
    setBranchesError(null);

    const attentionTask = ApiClient.json<AttentionDto>('/audit/attention', accessToken)
      .then((value) => {
        if (!value || !Array.isArray(value.items)) {
          throw new Error('Unexpected response');
        }
        setAttention(value);
        setCounts(
          Object.fromEntries(
            value.items
              .filter((item) => item && typeof item.key === 'string' && typeof item.count === 'number')
              .map((item) => [item.key, item.count]),
          ),
        );
      })
      .catch((err: unknown) => {
        setAttention(null);
        setAttentionError({
          message: isLostAnswerError(err)
            ? 'Nothing in your family tree was changed. Please check your internet connection and try again.'
            : err instanceof ApiError && err.status < 500
            ? err.message
            : 'Nothing in your family tree was changed. Please try again in a moment.',
          lost: isLostAnswerError(err),
        });
      });

    const branchesTask = FamilyBranchesApi.list(family.familyId, accessToken)
      .then((value) => {
        setBranchesDto(value);
        if (value.canCreate) setCanViewHistory(true);
      })
      .catch((err: unknown) => {
        setBranchesDto(null);
        setBranchesError({
          message: familyBranchErrorMessage(
            err,
            'Your branches are safe. Please try again in a moment.',
          ),
          lost: isLostAnswerError(err),
        });
      });

    const changesTask = FamilyBranchesApi.changes(family.familyId, accessToken)
      .then((value) => {
        setChanges(Array.isArray(value?.changes) ? value.changes : []);
        setCanViewHistory(true);
      })
      .catch((err: unknown) => {
        setChanges(null);
        if (err instanceof ApiError && err.status === 403) {
          setCanViewHistory(false);
        }
      });

    await Promise.allSettled([attentionTask, branchesTask, changesTask]);
    setLoading(false);
  }, [accessToken, family.familyId, setCounts]);

  useEffect(() => {
    void load();
  }, [load]);

  const waitingItems = (attention?.items ?? []).filter(
    (item) => item && item.count > 0 && ATTENTION_QUEUES[item.key],
  );
  const branches = branchesDto?.branches ?? [];
  const lowAdminBranches = branches.filter((b) => b.needsSecondAdmin);
  const recentUndoable = (changes ?? []).find((c) => c.canUndo) ?? null;

  const summaryCards: Array<{
    key: string;
    count: number;
    title: string;
    subtitle: string;
    badge: string;
    tone: 'blush' | 'stone' | 'amber';
    icon: React.ComponentType<{ className?: string; strokeWidth?: number | string }>;
  }> = [
    ...waitingItems.slice(0, lowAdminBranches.length > 0 ? 3 : 4).map((item) => {
      const meta = ATTENTION_QUEUES[item.key];
      return {
        key: item.key,
        count: item.count,
        title: meta.shortTitle,
        subtitle: meta.subtitle,
        badge: meta.badge,
        tone: meta.tone,
        icon: meta.icon,
      };
    }),
    ...(lowAdminBranches.length > 0
      ? [
          {
            key: 'low-admins',
            count: lowAdminBranches.length,
            title:
              lowAdminBranches.length === 1 ? 'Branch needs admin' : 'Branches need admin',
            subtitle:
              lowAdminBranches.length === 1
                ? `${englishBranchName(lowAdminBranches[0])} needs a second`
                : 'Fewer than two admins',
            badge: 'Attention',
            tone: 'amber' as const,
            icon: AlertTriangle,
          },
        ]
      : []),
  ];

  const totalGroups = waitingItems.length + (lowAdminBranches.length > 0 ? 1 : 0);

  return (
    <PageContainer className="space-y-6 sm:space-y-8">
      <PageHeader
        eyebrow={family.name}
        title="What needs you today"
        description={`Here are the quiet tasks waiting inside ${family.name}.`}
        actions={
          <>
            {canViewHistory && (
              <Link
                href="/family-branches/history"
                className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] transition-colors hover:bg-[#E9E3DA] sm:min-h-[40px]"
              >
                <History className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                <span>Move history</span>
              </Link>
            )}
            <Link
              href="/family-branches"
              className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white shadow-warm transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
            >
              <GitBranch className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
              <span>View all branches</span>
            </Link>
          </>
        }
      />

      {loading && (
        <div className="space-y-3" aria-label="Loading family home">
          <p role="status" className="text-sm text-[#574D44]">
            Loading today’s family tasks…
          </p>
          <div className="grid grid-cols-2 gap-3 sm:gap-4 lg:grid-cols-4">
            <Skeleton className="h-28 w-full rounded-[20px]" />
            <Skeleton className="h-28 w-full rounded-[20px]" />
            <Skeleton className="h-28 w-full rounded-[20px]" />
            <Skeleton className="h-28 w-full rounded-[20px]" />
          </div>
        </div>
      )}

      {!loading && attentionError && (
        <BranchErrorBanner
          title="We could not load today’s list."
          message={attentionError.message}
          lostAnswer={attentionError.lost}
          onRetry={() => void load()}
        />
      )}

      {!loading && summaryCards.length > 0 && (
        <div
          aria-label="Today’s summary"
          className="grid grid-cols-2 gap-3 sm:gap-4 lg:grid-cols-4"
        >
          {summaryCards.map((card) => {
            const Icon = card.icon;
            const tone = TONE_CLASSES[card.tone];
            return (
              <div
                key={card.key}
                className={`flex min-w-0 flex-col justify-between rounded-[20px] p-4 sm:p-5 ${tone.card}`}
              >
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <span
                    aria-hidden="true"
                    className={`inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full sm:h-9 sm:w-9 ${tone.iconBg}`}
                  >
                    <Icon className="h-4 w-4" strokeWidth={1.65} />
                  </span>
                  <span className="max-w-full rounded-full bg-white/90 px-2 py-0.5 text-[10px] font-semibold text-[#574D44] sm:px-2.5 sm:py-1 sm:text-[11px]">
                    {card.badge}
                  </span>
                </div>
                <div className="mt-3 sm:mt-4">
                  <p className={`text-2xl font-bold leading-none sm:text-3xl ${tone.count}`}>
                    {card.count}
                  </p>
                  <p className="mt-1.5 break-words text-xs font-semibold text-[#1F1A17] sm:mt-2 sm:text-sm">
                    {card.title}
                  </p>
                  <p className="mt-0.5 break-words text-[11px] text-[#574D44] sm:text-xs">
                    {card.subtitle}
                  </p>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {!loading && (
        <div className="grid min-w-0 gap-6 lg:grid-cols-[minmax(0,1.55fr)_minmax(0,1fr)] lg:items-start">
          <section
            aria-labelledby="family-home-decisions"
            className="min-w-0 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
          >
            <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
              <h2 id="family-home-decisions" className="text-lg font-bold text-[#1F1A17]">
                Waiting for your decision
              </h2>
              {totalGroups > 0 && (
                <span className="rounded-full bg-white px-3 py-1 text-xs font-semibold text-[#574D44]">
                  {totalGroups} {totalGroups === 1 ? 'group' : 'groups'}
                </span>
              )}
            </div>

            {!attention && !lowAdminBranches.length ? (
              <p className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
                Tasks could not be loaded right now.
              </p>
            ) : totalGroups === 0 ? (
              <div className="space-y-4 rounded-[16px] bg-[#E7F0E6] p-5">
                <div className="flex items-start gap-3">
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
                      Every branch has enough admins and there are no waiting requests right now.
                    </p>
                  </div>
                </div>
                <Link
                  href="/family-branches"
                  className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-white px-4 py-2 text-xs font-semibold text-[#234A27] hover:bg-[#FAF8F5] sm:min-h-[36px]"
                >
                  View all branches
                </Link>
              </div>
            ) : (
              <ul className="space-y-3">
                {waitingItems.map((item) => {
                  const meta = ATTENTION_QUEUES[item.key];
                  const Icon = meta.icon;
                  return (
                    <li key={item.key}>
                      <Link
                        href={meta.href}
                        className="flex min-h-[72px] flex-wrap items-center gap-3 rounded-[16px] bg-white p-4 shadow-warm transition-colors hover:bg-[#FAF8F5] sm:flex-nowrap sm:gap-3.5"
                      >
                        <span
                          aria-hidden="true"
                          className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#3D352E]"
                        >
                          <Icon className="h-4 w-4" strokeWidth={1.65} />
                        </span>
                        <div className="min-w-0 flex-1">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {meta.title(item.count)}
                          </p>
                          <p className="mt-0.5 break-words text-xs text-[#574D44]">
                            {meta.subtitle}
                          </p>
                        </div>
                        <span className="inline-flex min-h-[36px] shrink-0 items-center rounded-full bg-[#F3F0EB] px-4 py-1.5 text-xs font-semibold text-[#1F1A17]">
                          {meta.action}
                        </span>
                      </Link>
                    </li>
                  );
                })}

                {lowAdminBranches.map((branch) => {
                  const name = englishBranchName(branch);
                  const adminCount = branch.admins.length;
                  return (
                    <li key={branch.branchId}>
                      <Link
                        href={`/family-branches/admins?branchId=${encodeURIComponent(branch.branchId)}`}
                        className="flex min-h-[72px] flex-wrap items-center gap-3 rounded-[16px] bg-white p-4 shadow-warm transition-colors hover:bg-[#FAF8F5] sm:flex-nowrap sm:gap-3.5"
                      >
                        <span
                          aria-hidden="true"
                          className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F8F1E1] text-[#7A5A1E]"
                        >
                          <AlertTriangle className="h-4 w-4" strokeWidth={1.65} />
                        </span>
                        <div className="min-w-0 flex-1">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {adminCount === 0
                              ? `${name} has no admin left`
                              : `${name} has only 1 admin left`}
                          </p>
                          <p className="mt-0.5 break-words text-xs text-[#574D44]">
                            {branch.isPrivate
                              ? adminCount === 0
                                ? 'Review member offers to look after this private branch.'
                                : 'Only this branch’s own admins can add a second admin.'
                              : 'Every branch should have two admins.'}
                          </p>
                        </div>
                        <span className="inline-flex min-h-[36px] shrink-0 items-center rounded-full bg-[#A8182D] px-4 py-1.5 text-xs font-semibold text-white">
                          {branch.isPrivate && adminCount === 0 ? 'View offers' : 'Add admin'}
                        </span>
                      </Link>
                    </li>
                  );
                })}
              </ul>
            )}

            <p className="mt-4 text-xs leading-relaxed text-[#574D44]">
              Simple one-tap approvals can also be done in the phone app. Big lists and branch moves
              happen here.
            </p>
          </section>

          <div className="min-w-0 space-y-4">
            <section
              aria-labelledby="family-home-branches"
              className="min-w-0 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="mb-4 flex items-center justify-between gap-2">
                <h2 id="family-home-branches" className="text-lg font-bold text-[#1F1A17]">
                  Branches at a glance
                </h2>
                <Link
                  href="/family-branches"
                  className="inline-flex min-h-[44px] items-center gap-1 text-xs font-semibold text-[#A8182D] hover:underline sm:min-h-0"
                >
                  <span>Open map</span>
                  <ArrowRight className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                </Link>
              </div>

              {branchesError ? (
                <BranchErrorBanner
                  message={branchesError.message}
                  lostAnswer={branchesError.lost}
                  onRetry={() => void load()}
                />
              ) : branches.length === 0 ? (
                <div className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
                  No branches yet. Small families do not need branches until they grow larger.
                </div>
              ) : (
                <ul className="space-y-2.5">
                  {branches.slice(0, 6).map((branch) => {
                    const name = englishBranchName(branch);
                    const adminNames = branch.admins
                      .map((a) => englishPersonName(a, 'Admin'))
                      .join(', ');
                    return (
                      <li key={branch.branchId}>
                        <Link
                          href={`/family-branches/${encodeURIComponent(branch.branchId)}`}
                          className="flex items-center gap-3 rounded-[16px] bg-white px-4 py-3 shadow-warm transition-colors hover:bg-[#FAF8F5]"
                        >
                          <Monogram name={name} seed={branch.branchId} size="sm" />
                          <div className="min-w-0 flex-1">
                            <div className="flex flex-wrap items-center gap-1.5">
                              <p className="truncate text-sm font-semibold text-[#1F1A17]">
                                {name}
                              </p>
                              {branch.isPrivate ? (
                                <span className="inline-flex items-center gap-1 rounded-full bg-[#F9ECED] px-2 py-0.5 text-[11px] font-semibold text-[#8A1224]">
                                  <Lock className="h-3 w-3" strokeWidth={1.75} aria-hidden="true" />
                                  Private
                                </span>
                              ) : typeof branch.peopleCount === 'number' ? (
                                <span className="rounded-full bg-[#F3F0EB] px-2 py-0.5 text-[11px] font-semibold text-[#574D44]">
                                  {branch.peopleCount}{' '}
                                  {branch.peopleCount === 1 ? 'person' : 'people'}
                                </span>
                              ) : null}
                              {branch.needsSecondAdmin && (
                                <span className="rounded-full bg-[#F8F1E1] px-2 py-0.5 text-[11px] font-semibold text-[#7A5A1E]">
                                  {branch.admins.length === 0 ? 'No admin' : '1 admin'}
                                </span>
                              )}
                            </div>
                            <p className="mt-0.5 break-words text-xs text-[#6B5F54]">
                              {branch.peopleCount === null
                                ? adminNames
                                  ? `${adminNames} · People hidden`
                                  : 'People hidden'
                                : adminNames || 'No admin yet'}
                            </p>
                          </div>
                        </Link>
                      </li>
                    );
                  })}
                </ul>
              )}

              {branches.length > 6 && (
                <p className="mt-3 text-xs text-[#574D44]">
                  Showing 6 of {branches.length} branches.
                </p>
              )}
            </section>

            {recentUndoable && (
              <Link
                href="/family-branches/history"
                className="flex items-start gap-3 rounded-[20px] bg-[#E7F0E6] p-4 transition-colors hover:bg-[#D7E7D5] sm:p-5"
              >
                <span
                  aria-hidden="true"
                  className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#2B5930]"
                >
                  <Undo2 className="h-4 w-4" strokeWidth={1.75} />
                </span>
                <div className="min-w-0">
                  <p className="text-sm font-semibold text-[#18331B]">
                    Recent move can still be undone
                  </p>
                  <p className="mt-0.5 break-words text-xs leading-relaxed text-[#234A27]">
                    {describeBranchChange(recentUndoable).title}.{' '}
                    <span className="font-semibold">
                      {getUndoWindowInfo(recentUndoable).label}
                    </span>{' '}
                    to undo in Move history.
                  </p>
                </div>
              </Link>
            )}
          </div>
        </div>
      )}
      <CodeSharingSetting key={family.familyId} familyId={family.familyId} accessToken={accessToken} />
    </PageContainer>
  );
}
