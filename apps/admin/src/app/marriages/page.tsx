'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { HeartHandshake } from 'lucide-react';
import type { WaitingMarriagesDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { useAsk } from '../../components/confirm';
import { ApiClient, ApiError } from '../../lib/api-client';
import { formatDateOnly } from '../../lib/format';
import { mayOpen } from '../../lib/nav-roles';
import {
  Alert, Badge, Button, Card, EmptyState, ErrorState, PageContainer, PageHeader, Skeleton,
} from '../../components/ui';

type Marriage = WaitingMarriagesDto['items'][number];

const STATUS: Record<string, string> = {
  CURRENT: 'Married', DIVORCED: 'Divorced', WIDOWED: 'Widowed', SEPARATED: 'Separated',
};
const keyOf = (m: Marriage) => m.people.map((p) => p.id).join('_');
const nameOf = (person: Marriage['people'][number]) => person.name || 'Name not recorded';
const plainError = (error: unknown) =>
  error instanceof ApiError && error.status < 500 ? error.message : 'That did not work. Please try again.';

export default function MarriagesPage() {
  const { accessToken, user, isLoading } = useAuth();
  const ask = useAsk();
  const allowed = mayOpen('/marriages', user?.roles ?? []);
  const [list, setList] = useState<WaitingMarriagesDto | null>(null);
  const [loadError, setLoadError] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    setLoadError('');
    try {
      const data = await ApiClient.json<WaitingMarriagesDto>('/admin/marriages/waiting', accessToken);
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

  async function verify(marriage: Marriage) {
    if (!accessToken) return;
    const [a, b] = marriage.people;
    const answer = await ask({
      title: `Verify the marriage of ${nameOf(a)} and ${nameOf(b)}?`,
      message: `The families of ${nameOf(a)} and ${nameOf(b)} will see each other in the app. Check with someone who knows them first.`,
      confirmLabel: 'Yes, verify',
    });
    if (answer === null) return;
    setBusy(keyOf(marriage));
    setMessage(null);
    try {
      await ApiClient.json(`/admin/marriages/${a.id}/${b.id}/verify`, accessToken, 'POST');
      setMessage({ type: 'success', text: `The marriage of ${nameOf(a)} and ${nameOf(b)} is verified.` });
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
        <PageHeader title="Marriages" />
        <Alert variant="info">Only an admin or a branch verifier can see marriages waiting to be verified.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Marriages"
        description="These marriages are on record, but nobody has verified them. Until one is verified, the two families do not see each other in the app. Marriages you add yourself are verified at once."
      />
      {loadError && <ErrorState title="Marriages could not load" message={loadError} onRetry={() => void load()} />}
      {message && <Alert variant={message.type}>{message.text}</Alert>}
      {!list && !loadError && <Skeleton className="h-64 w-full rounded-xl" />}
      {list && list.items.length === 0 && (
        <EmptyState icon={HeartHandshake} title="Nothing is waiting" description="Every marriage in your branches is verified." />
      )}
      {list && list.items.length > 0 && (
        <Card className="divide-y divide-slate-100">
          {list.items.map((marriage) => (
            <div key={keyOf(marriage)} className="flex flex-wrap items-center justify-between gap-3 p-4">
              <div className="min-w-0 space-y-1 text-sm">
                <p className="break-words font-semibold text-slate-900">
                  {marriage.people.map((person, index) => (
                    <React.Fragment key={person.id}>
                      {index > 0 && ' and '}
                      <Link className="underline" href={`/people/${person.id}`}>{nameOf(person)}</Link>
                      {person.generation !== null && (
                        <span className="font-normal text-slate-500"> (generation {person.generation})</span>
                      )}
                    </React.Fragment>
                  ))}
                </p>
                <p className="text-xs text-slate-500">
                  {STATUS[marriage.status] ?? 'Marriage'} · Added on {formatDateOnly(marriage.addedAt)}
                  {marriage.marriageDateBs ? ` · Married on ${marriage.marriageDateBs} BS` : ''}
                </p>
                {marriage.disputed && (
                  <p className="text-xs text-slate-600">Someone disputes this. Settle the request or claim first.</p>
                )}
              </div>
              {marriage.disputed ? (
                <Badge variant="warning">Disputed</Badge>
              ) : (
                <Button
                  variant="primary"
                  disabled={busy !== null}
                  aria-label={`Verify the marriage of ${marriage.people.map(nameOf).join(' and ')}`}
                  onClick={() => void verify(marriage)}
                >
                  {busy === keyOf(marriage) ? 'Saving…' : 'Verify'}
                </Button>
              )}
            </div>
          ))}
        </Card>
      )}
      {list && list.total > list.items.length && (
        <p className="text-sm text-slate-600">
          Showing the {list.items.length} oldest of {list.total}. More appear as you verify these.
        </p>
      )}
    </PageContainer>
  );
}
