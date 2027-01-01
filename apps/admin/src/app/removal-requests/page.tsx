'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { UserMinus } from 'lucide-react';
import { PersonSearchItemDto, Role } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { formatDateOnly } from '../../lib/format';
import { useAsk } from '../../components/confirm';
import { PersonPicker } from '../../components/PersonPicker';
import { useReveal } from '../../components/useReveal';
import { isRefusal } from '../../lib/plain-error';
import {
  Alert, Badge, Button, Card, CardContent, CardHeader, CardTitle, EmptyState, ErrorState,
  PageContainer, PageHeader, Skeleton,
} from '../../components/ui';

/** Shape served by GET /admin/removal-requests. */
interface RemovalRequest {
  id: string;
  status: 'received' | 'first_approved' | 'granted' | 'declined';
  relationship: 'self' | 'guardian';
  requesterName: string;
  requesterContact: string;
  subjectDescription: string;
  personId: string | null;
  firstApproverId: string | null;
  firstApprovedAt: string | null;
  decidedAt: string | null;
  decisionReason: string | null;
  dueAt: string;
  createdAt: string;
}

const STATUS = {
  received: 'New',
  first_approved: 'Waiting for second approval',
  granted: 'Removed',
  declined: 'Declined',
} as const;
const open = (r: RemovalRequest) => r.status === 'received' || r.status === 'first_approved';

const plainError = (error: unknown) =>
  error instanceof ApiError && error.status < 500 ? error.message : 'That did not work. Please try again.';

export default function RemovalRequestsPage() {
  const { accessToken, user, hasRole, isLoading } = useAuth();
  const ask = useAsk();
  const allowed = hasRole(Role.SUPER_ADMIN) || hasRole(Role.CENTRAL_ADMIN);
  const [items, setItems] = useState<RemovalRequest[] | null>(null);
  const [loadError, setLoadError] = useState('');
  const [selected, setSelected] = useState<string | null>(null);
  const [person, setPerson] = useState<PersonSearchItemDto | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);
  const detailsRef = useReveal(selected);
  const messageRef = useReveal(message?.text);
  // The name of the record the first approver chose. The second approver must see it before erasing anything.
  const [chosen, setChosen] = useState<{ id: string; name: string | null } | null>(null);
  const [chosenTick, setChosenTick] = useState(0);

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    setLoadError('');
    try {
      const data = await ApiClient.json<{ items: RemovalRequest[] }>('/admin/removal-requests', accessToken);
      if (!data || !Array.isArray(data.items)) {
        setLoadError('The server sent an unexpected answer. Please try again.');
        return;
      }
      // Open requests first; the server already orders by the date they are due.
      setItems([...data.items].sort((a, b) => Number(open(b)) - Number(open(a))));
    } catch (error) {
      setLoadError(plainError(error));
    }
  }, [accessToken, allowed]);

  useEffect(() => {
    void load();
  }, [load]);

  const request = items?.find((item) => item.id === selected);

  const chosenId = request?.status === 'first_approved' ? request.personId : null;
  const chosenName = chosen && chosen.id === chosenId ? chosen.name : null;
  const chosenFailed = !!chosen && chosen.id === chosenId && chosen.name === null;

  useEffect(() => {
    if (!chosenId || !accessToken) return undefined;
    let current = true;
    setChosen(null);
    ApiClient.getPerson(chosenId, accessToken)
      .then((found) => current && setChosen({
        id: chosenId, name: found.primaryNameEnglish || found.primaryNameNepali || null,
      }))
      .catch(() => current && setChosen({ id: chosenId, name: null }));
    return () => {
      current = false;
    };
  }, [chosenId, accessToken, chosenTick]);

  async function decide(action: 'first-approval' | 'grant' | 'decline') {
    if (!request || !accessToken) return;
    const personLabel =
      chosenName || person?.primaryNameEnglish || person?.primaryNameNepali || 'the chosen person';
    const requester = request.requesterName;
    const unsent = 'The app does not send them a message, so tell them yourself.';
    const done = {
      'first-approval': `First approval saved for ${personLabel}. Nothing is removed yet: a different Super Admin has to agree. The app does not send ${requester} a message.`,
      grant: `The details of ${personLabel} are removed. The app does not send ${requester} a message, so tell them yourself.`,
      decline: `The request from ${requester} was declined. Nothing was removed. ${unsent}`,
    }[action];
    const words = {
      'first-approval': {
        title: `Give the first approval for ${personLabel}?`,
        message: `You matched the request from ${request.requesterName} to ${personLabel}. A different Super Admin still has to agree before anything is removed.`,
        confirmLabel: 'Give first approval',
      },
      grant: {
        title: `Remove ${personLabel}’s details?`,
        message: `The names, dates, places and photo for ${personLabel} (requested by ${request.requesterName}) are erased and they show as “Private relative”. This cannot be undone.`,
        confirmLabel: 'Remove details for good',
        danger: true,
      },
      decline: {
        title: `Decline the request from ${request.requesterName}?`,
        message: `Nothing is removed. This cannot be taken back. ${unsent}`,
        confirmLabel: 'Decline request',
      },
    }[action];
    const reason = await ask({ ...words, reason: { label: 'Reason', minLength: 5 } });
    if (reason === null) return;
    setBusy(true);
    setMessage(null);
    try {
      await ApiClient.json(`/admin/removal-requests/${request.id}/${action}`, accessToken, 'POST',
        action === 'first-approval' ? { personId: person?.id, reason } : { reason });
      setMessage({ type: 'success', text: done });
      setPerson(null);
      await load();
    } catch (error) {
      setMessage({
        type: 'error',
        text: isRefusal(error)
          ? plainError(error)
          : 'We did not get an answer, so we cannot tell whether this was saved. Check the status of this request before pressing again.',
      });
      await load();
    } finally {
      setBusy(false);
    }
  }

  if (isLoading) return <PageContainer><Skeleton className="h-64 w-full" /></PageContainer>;
  if (!allowed) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Removal requests" />
        <Alert variant="info">Only a Super Admin or Central Admin can see removal requests.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Removal requests"
        description="Living people who are not members can ask for their details to be removed. Two different administrators must agree: the first finds the person, then a Super Admin who is someone else removes the details."
      />
      {loadError && <ErrorState title="Requests could not load" message={loadError} onRetry={() => void load()} />}
      {!items && !loadError && <Skeleton className="h-64 w-full rounded-xl" />}
      {items && items.length === 0 && (
        <EmptyState icon={UserMinus} title="No removal requests" description="Requests from the public form appear here." />
      )}
      {items && items.length > 0 && (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[340px_minmax(0,1fr)]">
          <Card className="overflow-hidden">
            <CardHeader className="py-3">
              <CardTitle className="text-sm">Requests ({items.length})</CardTitle>
            </CardHeader>
            <div className="divide-y divide-slate-100">
              {items.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  aria-current={selected === item.id ? 'true' : undefined}
                  onClick={() => {
                    setSelected(item.id);
                    setPerson(null);
                    setMessage(null);
                  }}
                  className={`block w-full p-4 text-left ${selected === item.id ? 'bg-maroon-50/80' : 'hover:bg-slate-50'}`}
                >
                  <span className="flex flex-wrap items-center justify-between gap-2">
                    <span className="break-words text-sm font-semibold text-slate-900">{item.requesterName}</span>
                    <Badge variant={open(item) ? 'warning' : 'neutral'}>{STATUS[item.status]}</Badge>
                  </span>
                  <span className="mt-1 block text-xs text-slate-500">
                    {open(item) ? `Answer by ${formatDateOnly(item.dueAt)}` : `Asked on ${formatDateOnly(item.createdAt)}`}
                  </span>
                </button>
              ))}
            </div>
          </Card>

          <div ref={detailsRef} className="min-w-0 scroll-mt-20 space-y-3">
            {message && (
              <div ref={messageRef} className="scroll-mt-20">
                <Alert variant={message.type}>{message.text}</Alert>
              </div>
            )}
            {!request ? (
              <EmptyState icon={UserMinus} title="Select a request" description="Choose one to read it and decide." />
            ) : (
              <Card>
                <CardHeader>
                  <CardTitle>{request.requesterName}</CardTitle>
                </CardHeader>
                <CardContent className="space-y-4 text-sm">
                  <p className="text-slate-600">
                    {request.relationship === 'self' ? 'Asking for themselves' : 'Asking as a guardian'} ·{' '}
                    {STATUS[request.status]}
                  </p>
                  <p className="break-all"><strong>Contact:</strong> {request.requesterContact}</p>
                  <div>
                    <p className="font-semibold">Who they say should be removed</p>
                    <p className="whitespace-pre-wrap break-words">{request.subjectDescription}</p>
                  </div>
                  {request.personId && (
                    <p>
                      <Link className="inline-flex min-h-[44px] items-center underline sm:min-h-0" href={`/people/${request.personId}`}>
                        Open the family record that was chosen
                      </Link>
                    </p>
                  )}
                  {request.decisionReason && (
                    <p className="break-words"><strong>Reason written:</strong> {request.decisionReason}</p>
                  )}

                  {request.status === 'received' && accessToken && (
                    <div className="space-y-3 border-t border-slate-200 pt-4">
                      <PersonPicker key={request.id} id="removal-person" label="Which family record is this?" token={accessToken}
                        value={person} onChange={setPerson} />
                      <div className="flex flex-wrap gap-2">
                        <Button variant="primary" disabled={busy || !person} onClick={() => void decide('first-approval')}>
                          Give first approval
                        </Button>
                        <Button disabled={busy} onClick={() => void decide('decline')}>Decline</Button>
                      </div>
                    </div>
                  )}
                  {request.status === 'first_approved' && (
                    <div className="space-y-3 border-t border-slate-200 pt-4">
                      {chosenName ? (
                        <p className="break-words"><strong>Record to be erased:</strong> {chosenName}</p>
                      ) : chosenFailed ? (
                        <div className="space-y-2">
                          <Alert variant="error">The name of the chosen record could not be loaded, so nothing can be erased yet.</Alert>
                          <Button onClick={() => setChosenTick((n) => n + 1)}>Try the name again</Button>
                        </div>
                      ) : (
                        <p className="text-slate-600">Loading the name of the chosen record…</p>
                      )}
                      {request.firstApproverId === user?.id ? (
                        <Alert variant="info">You gave the first approval. A different Super Admin has to finish this.</Alert>
                      ) : !hasRole(Role.SUPER_ADMIN) ? (
                        <Alert variant="info">A Super Admin has to give the second approval.</Alert>
                      ) : null}
                      <div className="flex flex-wrap gap-2">
                        {request.firstApproverId !== user?.id && hasRole(Role.SUPER_ADMIN) && (
                          <Button variant="danger" disabled={busy || !chosenName} onClick={() => void decide('grant')}>
                            Approve and remove details
                          </Button>
                        )}
                        <Button disabled={busy} onClick={() => void decide('decline')}>Decline</Button>
                      </div>
                    </div>
                  )}
                </CardContent>
              </Card>
            )}
          </div>
        </div>
      )}
    </PageContainer>
  );
}
