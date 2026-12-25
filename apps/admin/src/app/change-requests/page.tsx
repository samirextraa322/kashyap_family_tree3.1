'use client';

import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { ChevronRight, FileCheck2, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { useAsk } from '../../components/confirm';
import { useReveal } from '../../components/useReveal';
import { useProposedNames } from './names';
import { fieldLabel, plainValue, reviewError, showField } from './words';
import { ChangeRequestDetailDto, Role } from '@kashyap/contracts';
import { formatDateOnly, formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
  Textarea,
} from '../../components/ui';
import { ReviewEvidence } from './review-evidence';
import { AddMePanel } from './add-me';
import { askedName, FamilyGroupHead, groupTogether } from './family-group';

function RelationshipPreview({ token, id, version }: { token: string; id: string; version: number }) {
  const [preview, setPreview] = useState<{ before: boolean; after: boolean } | null>();
  useEffect(() => {
    const controller = new AbortController();
    ApiClient.getChangeRequest(token, id, controller.signal)
      .then((detail) => {
        if (!controller.signal.aborted) {
          setPreview(
            detail.version === version ? detail.visualDiff?.graphImpact?.relationshipPreview ?? null : null,
          );
        }
      })
      .catch(() => {
        if (!controller.signal.aborted) setPreview(null);
      });
    return () => controller.abort();
  }, [id, token, version]);

  const label = (linked: boolean) => (linked ? 'Linked' : 'Unlinked');
  return preview ? (
    <dl className="mt-2 grid grid-cols-2 gap-2" aria-label="Relationship preview">
      <div>
        <dt className="text-slate-600">Current link</dt>
        <dd className="font-semibold text-slate-900">{label(preview.before)}</dd>
      </div>
      <div>
        <dt className="text-slate-600">If approved</dt>
        <dd className="font-semibold text-slate-900">{label(preview.after)}</dd>
      </div>
    </dl>
  ) : (
    <p role="status" className="mt-2 text-xs text-slate-600">
      {preview === null ? 'Preview unavailable' : 'Checking current link'}
    </p>
  );
}

const relativeWords = { PARENT: 'parent', CHILD: 'child', SPOUSE: 'spouse' };

export default function ChangeRequestsAdminPage() {
  const { accessToken, user, hasRole } = useAuth();
  const ask = useAsk();
  const identity = JSON.stringify([user?.id, user?.roles?.slice().sort()]);
  const scope = JSON.stringify([identity, accessToken]);
  const identityRef = useRef(identity);
  identityRef.current = identity;
  const scopeRef = useRef(scope);
  scopeRef.current = scope;
  const listSequence = useRef(0);
  const [requests, setRequests] = useState<ChangeRequestDetailDto[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [selectedStatus, setSelectedStatus] = useState<string>('PENDING');
  const [activeRequest, setActiveRequest] = useState<ChangeRequestDetailDto | null>(null);
  const activeIdRef = useRef<string | null>(null);
  activeIdRef.current = activeRequest?.id ?? null;
  const [reviewNotes, setReviewNotes] = useState('');
  const [actionLoading, setActionLoading] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  useLayoutEffect(() => {
    setRequests([]);
    setActiveRequest(null);
    setReviewNotes('');
    setMessage(null);
    setLoadError(null);
    setActionLoading(false);
  }, [identity]);

  useEffect(() => {
    void loadRequests();
  }, [accessToken, selectedStatus, identity]); // eslint-disable-line react-hooks/exhaustive-deps

  function changeStatus(status: string) {
    if (status === selectedStatus) return;
    setRequests([]);
    setActiveRequest(null);
    setReviewNotes('');
    setSelectedStatus(status);
  }

  async function loadRequests() {
    if (!accessToken) return;
    const sequence = ++listSequence.current;
    setLoading(true);
    setLoadError(null);
    try {
      const data = await ApiClient.listChangeRequests(
        accessToken,
        selectedStatus === 'ALL' ? undefined : { status: selectedStatus },
      );
      if (scopeRef.current !== scope || listSequence.current !== sequence) return;
      setRequests(groupTogether(data).flat());
      // A background refresh must never swap the request under review for another one.
      const open = data.find((r) => r.id === activeIdRef.current) ?? null;
      setActiveRequest(open);
      if (!open) setReviewNotes('');
    } catch (err: unknown) {
      if (scopeRef.current !== scope || listSequence.current !== sequence) return;
      setLoadError(err instanceof Error ? err.message : 'Unable to load change requests');
    } finally {
      if (scopeRef.current === scope && listSequence.current === sequence) setLoading(false);
    }
  }

  async function handleReview(status: 'APPROVED' | 'REJECTED') {
    if (!activeRequest || !accessToken) return;
    const answer = await ask(
      status === 'APPROVED'
        ? {
            title: `Approve the change for ${targetName}?`,
            message: `The family record for ${targetName} is changed as soon as you approve.`,
            confirmLabel: 'Yes, approve',
          }
        : {
            title: `Reject the change for ${targetName}?`,
            message: asksForSelf
              ? `${targetName} is told the request was not accepted.`
              : `The family record for ${targetName} stays as it is.`,
            confirmLabel: 'Yes, reject',
            danger: true,
          },
    );
    if (answer === null || identityRef.current !== identity) return;
    setActionLoading(true);
    setMessage(null);
    try {
      await ApiClient.reviewChangeRequest(accessToken, activeRequest.id, { status, reviewNotes });
      if (identityRef.current !== identity) return;
      setMessage({ type: 'success', text: `Change request ${status.toLowerCase()} successfully` });
      setReviewNotes('');
      await loadRequests();
    } catch (err: unknown) {
      if (identityRef.current !== identity) return;
      setMessage({ type: 'error', text: reviewError(err instanceof ApiError ? err : undefined) });
    } finally {
      if (identityRef.current === identity) setActionLoading(false);
    }
  }

  const proposedRelationship = activeRequest?.visualDiff?.graphImpact?.proposedRelationship;
  const names = useProposedNames(accessToken, activeRequest, hasRole(Role.SUPER_ADMIN));
  const detailsRef = useReveal(activeRequest?.id);
  const asksForSelf = activeRequest?.type === 'ADD_ME';
  const targetName =
    (asksForSelf
      ? activeRequest.proposedChanges.primaryNameNepali || activeRequest.proposedChanges.primaryNameEnglish
      : undefined) ||
    activeRequest?.currentSnapshot?.primaryNameNepali ||
    activeRequest?.currentSnapshot?.primaryNameEnglish ||
    (activeRequest?.targetPersonId ? 'This person' : 'A new person');
  const changes = (activeRequest?.visualDiff?.fields ?? []).filter(showField);
  const activeIndex = activeRequest ? requests.findIndex((r) => r.id === activeRequest.id) : -1;
  const nextRequest =
    activeIndex >= 0 && activeIndex + 1 < requests.length ? requests[activeIndex + 1] : null;

  const badgeVariant = (status: string) =>
    status === 'APPROVED'
      ? 'success'
      : status === 'CONFLICT_DETECTED'
      ? 'danger'
      : status === 'PENDING'
      ? 'warning'
      : 'neutral';

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Change requests"
        description="Changes family members have asked for. Check what changes, then approve or reject."
        actions={
          <Button variant="outline" size="sm" onClick={() => void loadRequests()}>
            <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
            Refresh
          </Button>
        }
      />

      {message && (
        <Alert variant={message.type === 'success' ? 'success' : 'error'}>{message.text}</Alert>
      )}

      {loadError && (
        <ErrorState
          title="Could not load change requests"
          message={loadError}
          onRetry={() => void loadRequests()}
        />
      )}

      <div className="flex flex-wrap gap-2 border-b border-slate-200 pb-3">
        {['ALL', 'PENDING', 'APPROVED', 'REJECTED', 'CONFLICT_DETECTED'].map((st) => (
          <Button
            key={st}
            size="sm"
            variant={selectedStatus === st ? 'primary' : 'secondary'}
            onClick={() => changeStatus(st)}
          >
            {st === 'ALL' ? 'All' : formatEnumLabel(st)}
          </Button>
        ))}
      </div>

      {loading && requests.length === 0 ? (
        <div
          className="grid grid-cols-1 gap-4 lg:grid-cols-[340px_1fr]"
          aria-label="Loading change requests"
        >
          <Skeleton className="h-80 w-full rounded-xl" />
          <Skeleton className="h-96 w-full rounded-xl" />
        </div>
      ) : requests.length === 0 ? (
        <EmptyState
          icon={FileCheck2}
          title="No change requests found"
          description="Proposed edits and relationship updates from members will appear here for side-by-side review."
          action={
            selectedStatus !== 'ALL' ? (
              <Button variant="outline" size="sm" onClick={() => changeStatus('ALL')}>
                Show all requests
              </Button>
            ) : undefined
          }
        />
      ) : (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[340px_minmax(0,1fr)]">
          {/* Left queue */}
          <Card className="overflow-hidden">
            <CardHeader className="py-3">
              <CardTitle className="text-sm">Queue ({requests.length})</CardTitle>
            </CardHeader>
            <div className="max-h-[68vh] divide-y divide-slate-100 overflow-y-auto">
              {groupTogether(requests).map((group) => (
                <div key={group[0].id} className={`divide-y divide-slate-100${group.length > 1 ? ' border-l-4 border-maroon-700' : ''}`}>
                  {group.length > 1 && accessToken && (
                    <FamilyGroupHead
                      key={scope}
                      token={accessToken}
                      requests={group}
                      onDone={(done) => {
                        setMessage(done);
                        void loadRequests();
                      }}
                    />
                  )}
              {group.map((req) => {
                const selected = activeRequest?.id === req.id;
                return (
                  <button
                    key={req.id}
                    type="button"
                    onClick={() => {
                      setActiveRequest(req);
                      setReviewNotes('');
                    }}
                    aria-current={selected ? 'true' : undefined}
                    className={`block w-full p-4 text-left transition-colors ${
                      selected
                        ? 'bg-maroon-50/80 ring-1 ring-inset ring-maroon-200'
                        : 'hover:bg-slate-50'
                    }`}
                  >
                    <div className="flex items-start justify-between gap-2">
                      <span className="text-xs font-semibold text-maroon-800">
                        {formatEnumLabel(req.type)}
                      </span>
                      <Badge variant={badgeVariant(req.status)}>
                        {formatEnumLabel(req.status)}
                      </Badge>
                    </div>
                    <p className="mt-1 break-words text-sm font-medium text-slate-900">
                      {[req.currentSnapshot?.primaryNameNepali, req.currentSnapshot?.primaryNameEnglish]
                        .filter(Boolean)
                        .join(' · ') || req.proposedChanges?.primaryNameNepali || req.proposedChanges?.primaryNameEnglish || (req.targetPersonId ? 'Name not shown' : 'A new person')}
                      {group.length > 1 && <span className="block text-xs font-normal">Adds: {askedName(req)}</span>}
                    </p>
                    <p className="mt-1 truncate text-xs text-slate-600">{req.reason}</p>
                    <p className="mt-1.5 text-[11px] text-slate-500">
                      Asked on {formatDateOnly(req.createdAt)}
                    </p>
                  </button>
                );
              })}
                </div>
              ))}
            </div>
          </Card>

          {/* Right review workspace */}
          {activeRequest ? (
            <div ref={detailsRef} className="min-w-0 scroll-mt-20">
            <Card className="flex flex-col overflow-hidden">
              <CardHeader className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                <div className="min-w-0 space-y-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h2 className="text-lg font-bold text-slate-900">
                      {formatEnumLabel(activeRequest.type)}
                    </h2>
                    <Badge variant={badgeVariant(activeRequest.status)}>
                      {formatEnumLabel(activeRequest.status)}
                    </Badge>
                  </div>
                  <p className="text-sm text-slate-600">
                    About <span className="font-semibold">{targetName}</span>
                  </p>
                  <p className="text-sm text-slate-600">
                    Asked by {names.requester ?? 'a family member'} on {formatDateOnly(activeRequest.createdAt)}
                  </p>
                </div>
                {nextRequest && (
                  <Button
                    variant="outline"
                    size="sm"
                    onClick={() => {
                      setActiveRequest(nextRequest);
                      setReviewNotes('');
                    }}
                  >
                    <span>Next item</span>
                    <ChevronRight className="h-3.5 w-3.5" aria-hidden="true" />
                  </Button>
                )}
              </CardHeader>

              <CardContent className="flex-1 space-y-6">
                <div className="rounded-xl bg-slate-50 p-4 text-sm">
                  <p className="text-xs font-medium text-slate-500">Their reason</p>
                  <p className="mt-1 text-slate-900">{activeRequest.reason || 'Not provided'}</p>
                </div>

                {activeRequest.status === 'CONFLICT_DETECTED' && (
                  <Alert variant="error" title="The record changed after this was asked">
                    Someone edited this person since the request was sent. Ask them to send it again.
                  </Alert>
                )}

                {activeRequest.type === 'ADD_ME' && accessToken ? (
                  <AddMePanel key={JSON.stringify([scope, activeRequest.id])} token={accessToken}
                    request={activeRequest}
                    mainAdmin={hasRole(Role.SUPER_ADMIN)}
                    onDone={() => {
                      setMessage({ type: 'success', text: 'Done. They are in the family tree.' });
                      void loadRequests();
                    }} />
                ) : (
                <div>
                  <h3 className="mb-3 text-xs font-bold uppercase tracking-wider text-slate-500">
                    What changes
                  </h3>
                  {changes.length === 0 ? (
                    <p className="text-xs italic text-slate-500">
                      {proposedRelationship ? 'Only a family link changes (see below).' : 'No details to show.'}
                    </p>
                  ) : (
                    <dl className="space-y-3 text-sm">
                      {changes.map((f) => (
                        <div key={f.field} className="rounded-lg border border-slate-200 p-3">
                          <dt className="font-semibold text-slate-800">{fieldLabel(f)}</dt>
                          <dd className="mt-1 flex flex-wrap items-baseline gap-x-2 gap-y-1 break-words">
                            <span className="sr-only">Now:</span>
                            <span className="min-w-0 break-words text-slate-600">{plainValue(f.oldValue)}</span>
                            <span aria-hidden="true">→</span>
                            <span className="sr-only">Change to:</span>
                            <span className="min-w-0 break-words font-semibold text-green-900">{plainValue(f.newValue)}</span>
                          </dd>
                        </div>
                      ))}
                    </dl>
                  )}
                </div>
                )}

                {accessToken && activeRequest.type !== 'ADD_ME' && activeRequest.requesterUserId !== user?.id && (
                  <ReviewEvidence
                    key={JSON.stringify([scope, activeRequest.id])}
                    requestId={activeRequest.id}
                    token={accessToken}
                  />
                )}

                {proposedRelationship && (
                  <section
                    aria-label="Proposed relationship"
                    className="rounded-xl border border-slate-200 bg-slate-50 p-4 text-sm"
                  >
                    <h3 className="font-semibold text-slate-900">Proposed relationship change</h3>
                    <p className="mt-2 break-words">
                      {proposedRelationship.action === 'ADD' ? 'Add' : 'Remove'}{' '}
                      <strong>{names.relative ?? 'a family member (name not available)'}</strong> as{' '}
                      {relativeWords[proposedRelationship.relationship]} of <strong>{targetName}</strong>.
                    </p>
                    {accessToken && (
                      <RelationshipPreview
                        key={JSON.stringify([scope, activeRequest.id, activeRequest.version])}
                        token={accessToken}
                        id={activeRequest.id}
                        version={activeRequest.version}
                      />
                    )}
                  </section>
                )}
              </CardContent>

              {/* Anchored decision footer */}
              <div className="sticky bottom-0 space-y-3 border-t border-slate-200 bg-slate-50 p-5">
                <div className="space-y-1.5">
                  <label
                    htmlFor="change-request-notes"
                    className="block text-xs font-semibold text-slate-700"
                  >
                    Review notes
                  </label>
                  <Textarea
                    id="change-request-notes"
                    value={reviewNotes}
                    onChange={(e) => setReviewNotes(e.target.value)}
                    placeholder="State the reason for approval or rejection..."
                    className="bg-white text-sm"
                    rows={2}
                  />
                </div>

                <div className="flex flex-wrap gap-2">
                  {activeRequest.status === 'PENDING' ? (
                    <>
                      {activeRequest.type !== 'ADD_ME' && (
                        <Button
                          variant="primary"
                          size="sm"
                          onClick={() => void handleReview('APPROVED')}
                          disabled={actionLoading}
                        >
                          Approve and apply
                        </Button>
                      )}
                      <Button
                        variant="danger"
                        size="sm"
                        onClick={() => void handleReview('REJECTED')}
                        disabled={actionLoading}
                      >
                        Reject
                      </Button>
                    </>
                  ) : (
                    <p className="text-xs text-slate-600">
                      No decision needed here. Status:{' '}
                      <strong>{formatEnumLabel(activeRequest.status)}</strong>.
                    </p>
                  )}
                </div>
              </div>
            </Card>
            </div>
          ) : (
            <EmptyState
              icon={FileCheck2}
              title="Select a change request"
              description="Choose a request from the queue to inspect field changes and decide."
            />
          )}
        </div>
      )}
    </PageContainer>
  );
}
