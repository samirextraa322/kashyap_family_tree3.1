'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { MailOpen } from 'lucide-react';
import {
  AdminRelativeInvitationDto, AdminRelativeInvitationPageDto, CloseRelation, PersonNamesDto, RelativeInvitationState, Role,
} from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { formatDateTimeNepal } from '../../lib/format';
import { useAsk } from '../../components/confirm';
import { useReveal } from '../../components/useReveal';
import { isRefusal } from '../../lib/plain-error';
import {
  Alert, Badge, Button, Card, CardContent, EmptyState, ErrorState, PageContainer, PageHeader, Skeleton,
} from '../../components/ui';

const FILTERS = [
  { id: '', label: 'All' },
  { id: 'WAITING', label: 'Waiting for an answer' },
  { id: 'JOINED', label: 'Joined' },
  { id: 'UNDONE', label: 'Undone' },
] as const;

const STATUS: Record<RelativeInvitationState, string> = {
  OPEN: 'Sent, not opened',
  WAITING: 'Waiting for the inviter',
  JOINED: 'Joined',
  DECLINED: 'Inviter said no',
  CANCELLED: 'Cancelled',
  REPLACED: 'Replaced by a newer link',
  WITHDRAWN: 'Newcomer stopped it',
  UNDONE: 'Join undone',
  EXPIRED: 'Expired',
};

const RELATION: Record<CloseRelation, string> = { PARENT: 'parent', CHILD: 'child', SPOUSE: 'spouse', SIBLING: 'brother or sister' };

const nameOf = (names: PersonNamesDto) => names.nameEn || names.nameNe || 'Name not given';

const plainError = (error: unknown) => {
  if (error instanceof ApiError && error.status === 403) return 'You cannot undo this one, because it is about you or your close family. Ask another Super Admin.';
  if (error instanceof ApiError && error.status === 409) return 'This invitation has changed. The list is up to date now.';
  return 'That did not work. Please try again.';
};

export default function FamilyInvitationsPage() {
  const { accessToken, hasRole, isLoading } = useAuth();
  const ask = useAsk();
  const allowed = hasRole(Role.SUPER_ADMIN);
  const [status, setStatus] = useState<string>('');
  const [items, setItems] = useState<AdminRelativeInvitationDto[] | null>(null);
  const [cursor, setCursor] = useState<string | null>(null);
  const [off, setOff] = useState(false);
  const [failed, setFailed] = useState(false);
  const [retryTick, setRetryTick] = useState(0);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  const [moreFailed, setMoreFailed] = useState(false);
  const messageRef = useReveal(message?.text);

  const fetchPage = useCallback((after?: string) => {
    const query = new URLSearchParams({ ...(status && { status }), ...(after && { cursor: after }) }).toString();
    return ApiClient.json<AdminRelativeInvitationPageDto>(`/admin/relative-invitations${query && `?${query}`}`, accessToken!);
  }, [accessToken, status]);

  useEffect(() => {
    if (!accessToken || !allowed) return undefined;
    let current = true;
    setItems(null);
    setFailed(false);
    setMoreFailed(false);
    fetchPage().then((page) => {
      if (!current) return;
      if (!page || !Array.isArray(page.items)) {
        setFailed(true);
        return;
      }
      setItems(page.items);
      setCursor(page.nextCursor ?? null);
    }).catch((error) => {
      if (!current) return;
      // The server answers "not found" while family invitations are switched off.
      if (error instanceof ApiError && error.status === 404) setOff(true);
      else setFailed(true);
    });
    return () => { current = false; };
  }, [accessToken, allowed, fetchPage, retryTick]);

  async function more() {
    if (!cursor) return;
    setBusy(true);
    setMoreFailed(false);
    try {
      const page = await fetchPage(cursor);
      if (!page || !Array.isArray(page.items)) {
        setMoreFailed(true);
        return;
      }
      setItems((before) => [...(before ?? []), ...page.items]);
      setCursor(page.nextCursor ?? null);
    } catch {
      setMoreFailed(true);
    } finally {
      setBusy(false);
    }
  }

  async function undo(item: AdminRelativeInvitationDto) {
    const reason = await ask({
      title: `Undo the join for ${nameOf(item.person)}?`,
      message: `${item.account?.name || 'This account'} loses access to the family. The family tree itself does not change, and the right person can be invited again.`,
      confirmLabel: 'Undo join',
      danger: true,
      reason: { label: 'Why?', minLength: 5 },
    });
    if (reason === null || !accessToken) return;
    setBusy(true);
    setMessage(null);
    try {
      await ApiClient.json(`/admin/relative-invitations/${item.id}/undo`, accessToken, 'POST', { reason });
      setMessage({ type: 'success', text: `The join for ${nameOf(item.person)} was undone.` });
    } catch (error) {
      setMessage({
        type: 'error',
        text: isRefusal(error)
          ? plainError(error)
          : 'We did not get an answer, so we cannot tell whether the join was undone. Check its status in the list before pressing again.',
      });
    }
    try {
      // Read back as far as the list already reached, so that the person just decided stays on the screen.
      const shown = items?.length ?? 0;
      let page = await fetchPage();
      const again = [...page.items];
      while (page.nextCursor && again.length < shown) {
        page = await fetchPage(page.nextCursor);
        again.push(...page.items);
      }
      setItems(again);
      setCursor(page.nextCursor);
    } catch {
      setFailed(true);
    } finally {
      setBusy(false);
    }
  }

  if (isLoading) return <PageContainer><Skeleton className="h-64 w-full" /></PageContainer>;
  if (!allowed || off) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Family invitations" />
        <Alert variant="info">
          {allowed ? 'Family invitations are not switched on yet.' : 'Only a Super Admin can see family invitations.'}
        </Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Family invitations"
        description="Members bring in a close relative with a link, or with a QR code shown on their phone. The member must say yes before anyone joins. If the wrong person joined, undo it here."
      />
      <div className="flex flex-wrap gap-2" role="group" aria-label="Show">
        {FILTERS.map((filter) => (
          <Button key={filter.id} size="sm" variant={status === filter.id ? 'primary' : 'secondary'} aria-pressed={status === filter.id}
            onClick={() => setStatus(filter.id)}>
            {filter.label}
          </Button>
        ))}
      </div>
      {message && (
        <div ref={messageRef} className="scroll-mt-20">
          <Alert variant={message.type}>{message.text}</Alert>
        </div>
      )}
      {failed && <ErrorState title="Invitations could not load" message="Please try again." onRetry={() => setRetryTick((n) => n + 1)} />}
      {!items && !failed && <Skeleton className="h-64 w-full rounded-xl" />}
      {items?.length === 0 && (
        <EmptyState icon={MailOpen} title="No invitations here" description="Invitations sent by members appear here." />
      )}
      {items && items.length > 0 && (
        <ul className="space-y-3">
          {items.map((item) => (
            <li key={item.id}>
              <Card>
                <CardContent className="flex flex-wrap items-start justify-between gap-4 p-4 text-sm">
                  <div className="min-w-0 space-y-1">
                    <p className="flex flex-wrap items-center gap-2">
                      <Link className="break-words text-base font-semibold underline" href={`/people/${item.person.id}`}>{nameOf(item.person)}</Link>
                      <Badge variant={item.status === 'JOINED' ? 'success' : item.status === 'WAITING' ? 'warning' : 'neutral'}>{STATUS[item.status]}</Badge>
                    </p>
                    <p className="break-words text-slate-600">
                      Invited by {nameOf(item.inviter)}{item.relation && ` as their ${RELATION[item.relation]}`}{item.way === 'QR' && ' with a QR code'} on {formatDateTimeNepal(item.createdAt)}
                    </p>
                    {item.account && (
                      <p className="break-words text-slate-600">
                        Opened by {[item.account.name, item.account.contact].filter(Boolean).join(', ') || 'an account without a name'}
                        {item.openedAt && ` on ${formatDateTimeNepal(item.openedAt)}`}
                      </p>
                    )}
                    {item.status === 'JOINED' && item.decidedAt && (
                      <p className="break-words text-slate-600">Confirmed by {nameOf(item.inviter)} on {formatDateTimeNepal(item.decidedAt)}</p>
                    )}
                    {item.later.length > 0 && (
                      <div className="rounded-lg border border-slate-200 p-3">
                        <p className="font-medium">{item.undoneAt ? 'Please check what came later through this account' : 'What came later through this account'}</p>
                        <p className="text-slate-600">Undoing this join does not undo these.</p>
                        <ul className="mt-1 list-disc space-y-1 pl-5">
                          {item.later.map((later) => (
                            <li key={`${later.kind}-${later.person?.id}-${later.at}`} className="break-words">
                              {later.kind === 'ADDITION' && 'Confirmed a relative added to '}
                              {later.kind === 'ACCESS_INVITE' && !later.person
                                ? 'An invitation to use the app, given out'
                                : later.person
                                ? <Link className="underline" href={`/people/${later.person.id}`}>{nameOf(later.person)}</Link>
                                : 'Somebody no longer in the tree'}
                              {later.kind === 'JOIN' && ' joined'}{later.kind === 'ACCESS_INVITE' && later.person && ' came with an invitation to use the app'} on {formatDateTimeNepal(later.at)}{!later.standing && (later.kind === 'ACCESS_INVITE' ? ' (no longer works)' : ' (already undone)')}
                            </li>
                          ))}
                        </ul>
                        {item.laterTruncated && <p className="mt-1 text-slate-600">Only the first 100 are shown. There is more to check.</p>}
                      </div>
                    )}
                    {item.undoneAt && <p className="text-slate-600">Undone on {formatDateTimeNepal(item.undoneAt)}</p>}
                  </div>
                  {item.canUndo && <Button variant="danger" size="sm" disabled={busy} onClick={() => void undo(item)}>Undo join</Button>}
                </CardContent>
              </Card>
            </li>
          ))}
        </ul>
      )}
      {moreFailed && <Alert variant="error">The older invitations could not be loaded. Press Show more to try again.</Alert>}
      {cursor && <Button disabled={busy} onClick={() => void more()}>Show more</Button>}
    </PageContainer>
  );
}
