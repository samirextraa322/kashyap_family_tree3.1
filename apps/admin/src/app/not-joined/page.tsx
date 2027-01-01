'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { Mail } from 'lucide-react';
import type { NotJoinedDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { formatDateOnly } from '../../lib/format';
import { mayOpen } from '../../lib/nav-roles';
import { Monogram } from '../../components/Monogram';
import { Alert, Badge, Card, EmptyState, ErrorState, PageContainer, PageHeader, Skeleton } from '../../components/ui';

const INVITE_STATUS_LABEL: Record<string, { label: string; variant: 'info' | 'warning' | 'neutral' }> = {
  PENDING: { label: 'Invited — waiting', variant: 'info' },
  OPEN: { label: 'Link sent — not opened', variant: 'info' },
  WAITING: { label: 'Opened — waiting confirmation', variant: 'warning' },
  EXPIRED: { label: 'Invite expired', variant: 'warning' },
  REVOKED: { label: 'Invite cancelled', variant: 'neutral' },
  CANCELLED: { label: 'Invite cancelled', variant: 'neutral' },
  DECLINED: { label: 'Declined', variant: 'neutral' },
  WITHDRAWN: { label: 'Withdrawn', variant: 'neutral' },
  UNDONE: { label: 'Join undone', variant: 'neutral' },
};

export default function NotJoinedPage() {
  const { accessToken, user, isLoading } = useAuth();
  const allowed = mayOpen('/not-joined', user?.roles ?? []);
  const [list, setList] = useState<NotJoinedDto | null>(null);
  const [loadError, setLoadError] = useState('');

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    setLoadError('');
    try {
      const data = await ApiClient.json<NotJoinedDto>('/admin/not-joined', accessToken);
      if (!data || !Array.isArray(data.items)) {
        setLoadError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setList(data);
    } catch (error) {
      setLoadError(error instanceof ApiError && error.status < 500 ? error.message : 'That did not work. Please try again.');
    }
  }, [accessToken, allowed]);

  useEffect(() => {
    void load();
  }, [load]);

  if (isLoading) return <PageContainer><Skeleton className="h-64 w-full" /></PageContainer>;
  if (!allowed) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Not joined yet" />
        <Alert variant="info">Only a Super Admin, branch admin or branch verifier can see this list.</Alert>
      </PageContainer>
    );
  }

  const invitedCount = list ? list.items.filter((p) => (p.inviteCount ?? 0) > 0).length : 0;

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Not joined yet"
        description="Living grown-ups in the tree who have no account. See who was already invited and when, or send a new invitation."
      />
      {loadError && <ErrorState title="The list could not load" message={loadError} onRetry={() => void load()} />}
      {!list && !loadError && <Skeleton className="h-64 w-full rounded-xl" />}
      {list && list.items.length === 0 && (
        <EmptyState icon={Mail} title="Everyone has joined" description="Every living grown-up in your branches has an account." />
      )}
      {list && list.items.length > 0 && (
        <>
          <p className="text-sm font-medium text-slate-700">
            {list.total} not joined yet
            {invitedCount > 0 ? ` · ${invitedCount} already invited` : ''}
          </p>
          <Card className="divide-y divide-[#F0E8D9] overflow-hidden">
            {list.items.map((person) => {
              const invited = (person.inviteCount ?? 0) > 0 && Boolean(person.lastInvitedAt);
              const statusInfo = person.lastInvitedStatus
                ? INVITE_STATUS_LABEL[person.lastInvitedStatus] ?? { label: 'Invited', variant: 'neutral' as const }
                : null;
              return (
                <div
                  key={person.id}
                  className="flex flex-wrap items-center justify-between gap-3 p-5 text-sm transition-colors hover:bg-[#FAF8F5]"
                >
                  <div className="flex min-w-0 items-center gap-3.5">
                    <Monogram name={person.name || '?'} seed={person.id} size="md" />
                    <div className="min-w-0 space-y-1">
                      <Link
                        href={`/people/${person.id}`}
                        className="flex min-h-[44px] items-center break-words font-semibold text-[#1F1A17] hover:text-[#A8182D] hover:underline"
                      >
                        {person.name || 'Name not recorded'}
                      </Link>
                      <p className="text-xs text-[#6B5F54]">
                        {[
                          person.branchName,
                          person.generation !== null ? `Generation ${person.generation}` : 'Generation not known',
                        ]
                          .filter(Boolean)
                          .join(' · ')}
                      </p>
                      {invited ? (
                        <div className="flex flex-wrap items-center gap-2 text-xs text-[#574D44]">
                          {statusInfo && <Badge variant={statusInfo.variant}>{statusInfo.label}</Badge>}
                          <span>
                            Last invited {formatDateOnly(person.lastInvitedAt)}
                            {(person.inviteCount ?? 0) > 1 ? ` (${person.inviteCount} times)` : ''}
                          </span>
                        </div>
                      ) : (
                        <p className="text-xs text-[#6B5F54]">Not invited yet</p>
                      )}
                    </div>
                  </div>
                  <Link
                    href={`/people/${person.id}?tab=invitation`}
                    className="inline-flex min-h-[44px] shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] px-4 py-2 text-xs font-semibold text-[#1F1A17] transition-colors hover:bg-[#F9ECED] hover:text-[#8A1224] sm:min-h-[36px]"
                  >
                    {invited ? 'Send again' : 'Invite'}
                  </Link>
                </div>
              );
            })}
          </Card>
          {list.total > list.items.length && (
            <p className="text-sm text-slate-600">
              Showing the first {list.items.length} of {list.total}. Use People to find someone else.
            </p>
          )}
        </>
      )}
    </PageContainer>
  );
}
