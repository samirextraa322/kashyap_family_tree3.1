'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { ListChecks } from 'lucide-react';
import type { GotraToCheckDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { useAsk } from '../../components/confirm';
import { ApiClient, ApiError } from '../../lib/api-client';
import { mayOpen } from '../../lib/nav-roles';
import {
  Alert, Button, Card, EmptyState, ErrorState, PageContainer, PageHeader, Skeleton,
} from '../../components/ui';

type Person = GotraToCheckDto['items'][number];

const nameOf = (person: Person) => person.name || 'Name not recorded';
const plainError = (error: unknown) =>
  error instanceof ApiError && error.status < 500 ? error.message : 'That did not work. Please try again.';

export default function GotraToCheckPage() {
  const { accessToken, user, isLoading } = useAuth();
  const ask = useAsk();
  const allowed = mayOpen('/gotra', user?.roles ?? []);
  const [list, setList] = useState<GotraToCheckDto | null>(null);
  const [loadError, setLoadError] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    setLoadError('');
    try {
      const data = await ApiClient.json<GotraToCheckDto>('/admin/gotra-check', accessToken);
      if (!data || !Array.isArray(data.items)) {
        setLoadError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setList(data);
    } catch (error) {
      setLoadError(plainError(error));
    }
  }, [accessToken, allowed]);

  useEffect(() => {
    void load();
  }, [load]);

  async function confirm(person: Person) {
    if (!accessToken) return;
    const answer = await ask({
      title: `Is Kashyap right for ${nameOf(person)}?`,
      message: 'Say yes only if you know it, or the family told you. The record stays as it is and leaves this list.',
      confirmLabel: 'Yes, it is right',
    });
    if (answer === null) return;
    setBusy(person.id);
    setMessage(null);
    try {
      await ApiClient.json(`/admin/gotra-check/${person.id}/confirm`, accessToken, 'POST');
      setMessage({ type: 'success', text: `Kashyap is confirmed for ${nameOf(person)}.` });
    } catch (error) {
      setMessage({ type: 'error', text: plainError(error) });
    } finally {
      setBusy(null);
      await load();
    }
  }

  if (isLoading) return <PageContainer><Skeleton className="h-64 w-full" /></PageContainer>;
  if (!allowed) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Gotra to check" />
        <Alert variant="info">Only an admin or a branch verifier can see this list.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Gotra to check"
        description="Earlier, a person added without a gotra was saved as Kashyap. For these people nobody has said whether that is true, which is often doubtful for someone who married into the family. Nothing changes until you decide."
      />
      {loadError && <ErrorState title="The list could not load" message={loadError} onRetry={() => void load()} />}
      {message && <Alert variant={message.type}>{message.text}</Alert>}
      {!list && !loadError && <Skeleton className="h-64 w-full rounded-xl" />}
      {list && list.items.length === 0 && (
        <EmptyState icon={ListChecks} title="Nothing to check" description="No gotra in your branches is waiting to be checked." />
      )}
      {list && list.items.length > 0 && (
        <>
          <p className="text-sm font-medium text-slate-700">{list.total} to check</p>
          <Card className="divide-y divide-slate-100">
            {list.items.map((person) => (
              <div key={person.id} className="flex flex-wrap items-center justify-between gap-3 p-4">
                <div className="min-w-0 text-sm">
                  <p className="break-words font-semibold text-slate-900">{nameOf(person)}</p>
                  <p className="text-xs text-slate-500">
                    {[person.branchName, person.generation !== null ? `Generation ${person.generation}` : null]
                      .filter(Boolean).join(' · ')}
                  </p>
                </div>
                <div className="flex flex-wrap gap-2">
                  <Button
                    disabled={busy !== null}
                    aria-label={`Kashyap is right for ${nameOf(person)}`}
                    onClick={() => void confirm(person)}
                  >
                    {busy === person.id ? 'Saving…' : 'It is right'}
                  </Button>
                  <Link
                    href={`/people/${person.id}`}
                    aria-label={`Change or clear the gotra of ${nameOf(person)}`}
                    className="inline-flex min-h-[44px] items-center rounded-lg border border-slate-300 bg-white px-3.5 text-sm font-medium text-slate-700 hover:bg-slate-50 sm:min-h-[38px]"
                  >
                    Change or clear
                  </Link>
                </div>
              </div>
            ))}
          </Card>
          {list.total > list.items.length && (
            <p className="text-sm text-slate-600">
              Showing {list.items.length} of {list.total}. More appear as you check these.
            </p>
          )}
        </>
      )}
    </PageContainer>
  );
}
