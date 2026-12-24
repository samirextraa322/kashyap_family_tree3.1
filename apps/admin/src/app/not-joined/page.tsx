'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { Mail } from 'lucide-react';
import type { NotJoinedDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { mayOpen } from '../../lib/nav-roles';
import { Alert, Card, EmptyState, ErrorState, PageContainer, PageHeader, Skeleton } from '../../components/ui';

export default function NotJoinedPage() {
  const { accessToken, user, isLoading } = useAuth();
  const allowed = mayOpen('/not-joined', user?.roles ?? []);
  const [list, setList] = useState<NotJoinedDto | null>(null);
  const [loadError, setLoadError] = useState('');

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    setLoadError('');
    try {
      setList(await ApiClient.json<NotJoinedDto>('/admin/not-joined', accessToken));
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

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Not joined yet"
        description="Living grown-ups in the tree who have no account. Open a person and use the Invitation tab to invite them."
      />
      {loadError && <ErrorState title="The list could not load" message={loadError} onRetry={() => void load()} />}
      {!list && !loadError && <Skeleton className="h-64 w-full rounded-xl" />}
      {list && list.items.length === 0 && (
        <EmptyState icon={Mail} title="Everyone has joined" description="Every living grown-up in your branches has an account." />
      )}
      {list && list.items.length > 0 && (
        <>
          <p className="text-sm font-medium text-slate-700">{list.total} not joined yet</p>
          <Card className="divide-y divide-slate-100">
            {list.items.map((person) => (
              <Link key={person.id} href={`/people/${person.id}`} className="block p-4 text-sm hover:bg-slate-50">
                <span className="block break-words font-semibold text-slate-900">{person.name || 'Name not recorded'}</span>
                <span className="text-xs text-slate-500">
                  {[person.branchName, person.generation !== null ? `Generation ${person.generation}` : null]
                    .filter(Boolean).join(' · ')}
                </span>
              </Link>
            ))}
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
