'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { ListChecks } from 'lucide-react';
import type { MissingDetailKind, MissingDetailsDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { mayOpen } from '../../lib/nav-roles';
import { Monogram } from '../../components/Monogram';
import {
  Alert,
  Badge,
  Button,
  Card,
  EmptyState,
  ErrorState,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
} from '../../components/ui';

const FILTERS: Array<{ id: '' | MissingDetailKind; label: string }> = [
  { id: '', label: 'Any missing detail' },
  { id: 'birth', label: 'No birth date' },
  { id: 'photo', label: 'No photo' },
  { id: 'parents', label: 'No parents' },
];

const MISSING_BADGE: Record<MissingDetailKind, { label: string; variant: 'warning' | 'neutral' | 'info' }> = {
  birth: { label: 'No birth date', variant: 'warning' },
  photo: { label: 'No photo', variant: 'neutral' },
  parents: { label: 'No parents', variant: 'info' },
};

export default function MissingDetailsPage() {
  const { accessToken, user, isLoading } = useAuth();
  const allowed = mayOpen('/missing-details', user?.roles ?? []);
  const [branchId, setBranchId] = useState('');
  const [missing, setMissing] = useState<'' | MissingDetailKind>('');
  const [data, setData] = useState<MissingDetailsDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState('');

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    setLoading(true);
    setLoadError('');
    try {
      const q = new URLSearchParams();
      if (branchId) q.set('branchId', branchId);
      if (missing) q.set('missing', missing);
      const path = `/admin/missing-details${q.toString() ? `?${q.toString()}` : ''}`;
      const res = await ApiClient.json<MissingDetailsDto>(path, accessToken);
      if (!res || !Array.isArray(res.items) || !res.counts || !Array.isArray(res.branches)) {
        setLoadError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setData(res);
    } catch (error) {
      setLoadError(
        error instanceof ApiError && error.status < 500
          ? error.message
          : 'That did not work. Please try again.',
      );
    } finally {
      setLoading(false);
    }
  }, [accessToken, allowed, branchId, missing]);

  useEffect(() => {
    void load();
  }, [load]);

  if (isLoading) {
    return (
      <PageContainer>
        <Skeleton className="h-64 w-full" />
      </PageContainer>
    );
  }

  if (!allowed) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Missing details" />
        <Alert variant="info">
          Only a Super Admin, Central Admin, branch admin or branch verifier can see this list.
        </Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Missing details"
        description="People in your branches who are missing a birth date, photo, or recorded parents. Open anyone to fill in what you know."
      />

      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap gap-2" role="group" aria-label="Filter by missing detail">
          {FILTERS.map((f) => {
            const count =
              f.id === ''
                ? null
                : data?.counts[f.id] ?? null;
            return (
              <Button
                key={f.id || 'all'}
                size="sm"
                variant={missing === f.id ? 'primary' : 'secondary'}
                aria-pressed={missing === f.id}
                onClick={() => setMissing(f.id)}
              >
                {f.label}
                {count !== null ? ` (${count})` : ''}
              </Button>
            );
          })}
        </div>

        {data && data.branches.length > 1 && (
          <Select
            aria-label="Filter by branch"
            value={branchId}
            onChange={(e) => setBranchId(e.target.value)}
            className="w-full sm:w-56"
          >
            <option value="">All your branches</option>
            {data.branches.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name}
              </option>
            ))}
          </Select>
        )}
      </div>

      {loadError && (
        <ErrorState
          title="The list could not load"
          message={loadError}
          onRetry={() => void load()}
        />
      )}

      {loading && !data && !loadError && <Skeleton className="h-64 w-full rounded-xl" />}

      {data && data.items.length === 0 && !loadError && (
        <EmptyState
          icon={ListChecks}
          title="Nothing missing here"
          description="Every person in this view has the details you filtered for."
        />
      )}

      {data && data.items.length > 0 && (
        <>
          <p className="text-sm font-medium text-slate-700">
            {data.total} {data.total === 1 ? 'person' : 'people'} with missing details
          </p>
          <Card className="divide-y divide-[#F0E8D9] overflow-hidden">
            {data.items.map((person) => (
              <Link
                key={person.id}
                href={`/people/${person.id}`}
                className="flex flex-wrap items-center justify-between gap-3 p-5 text-sm transition-colors hover:bg-[#FAF8F5]"
              >
                <div className="flex min-w-0 items-center gap-3.5">
                  <Monogram name={person.name || '?'} seed={person.id} size="md" />
                  <div className="min-w-0 space-y-1">
                    <span className="block break-words font-semibold text-[#1F1A17]">
                      {person.name || 'Name not recorded'}
                    </span>
                    <span className="block text-xs text-[#6B5F54]">
                      {[
                        person.branchName,
                        person.generation !== null ? `Generation ${person.generation}` : 'Generation not known',
                      ]
                        .filter(Boolean)
                        .join(' · ')}
                    </span>
                  </div>
                </div>
                <div className="flex flex-wrap items-center gap-1.5">
                  {person.missing.map((kind) => (
                    <Badge key={kind} variant={MISSING_BADGE[kind].variant}>
                      {MISSING_BADGE[kind].label}
                    </Badge>
                  ))}
                </div>
              </Link>
            ))}
          </Card>
          {data.total > data.items.length && (
            <p className="text-sm text-slate-600">
              Showing the first {data.items.length} of {data.total}. Choose a branch or filter above
              to narrow the list.
            </p>
          )}
        </>
      )}
    </PageContainer>
  );
}
