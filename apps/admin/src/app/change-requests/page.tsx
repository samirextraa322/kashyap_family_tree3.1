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
  Input,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
  Textarea,
} from '../../components/ui';
import { ReviewEvidence } from './review-evidence';
import { AddMePanel } from './add-me';
import { askedName, FamilyGroupHead, groupTogether } from './family-group';
import { nameMatches } from '../../lib/queue-search';
import { Monogram } from '../../components/Monogram';
import { plainError } from '../../lib/plain-error';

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

const STATUS_FILTERS: Array<{ id: string; label: string }> = [
  { id: 'ALL', label: 'All' },
  { id: 'PENDING', label: 'Waiting' },
  { id: 'APPROVED', label: 'Approved' },
  { id: 'REJECTED', label: 'Rejected' },
  { id: 'CONFLICT_DETECTED', label: 'Needs re-send' },
];

const WAITING_STATUSES = new Set([
  'PENDING',
  'SUBMITTED',
  'RESUBMITTED',
  'ESCALATED',
  'CORRECTION_REQUESTED',
  'CONFLICT_DETECTED',
]);

function formatWaitDuration(createdAt: string, status: string, now: number | null): string | null {
  if (!WAITING_STATUSES.has(status) || now === null) return null;
  const created = Date.parse(createdAt);
  if (Number.isNaN(created)) return null;
  const diffMs = now - created;
  if (diffMs < 0) return 'Asked today';
  const hours = Math.floor(diffMs / 3_600_000);
  if (hours < 1) return 'Waiting less than an hour';
  if (hours < 24) return hours === 1 ? 'Waiting 1 hour' : `Waiting ${hours} hours`;
  const days = Math.floor(hours / 24);
  if (days === 1) return 'Waiting 1 day';
  if (days < 30) return `Waiting ${days} days`;
  const months = Math.floor(days / 30);
  return months === 1 ? 'Waiting about 1 month' : `Waiting about ${months} months`;
}

function personTargetName(req: ChangeRequestDetailDto): string {
  if (req.type === 'ADD_ME') {
    return (
      req.proposedChanges?.primaryNameNepali ||
      req.proposedChanges?.primaryNameEnglish ||
      'A new person'
    );
  }
  return (
    req.currentSnapshot?.primaryNameNepali ||
    req.currentSnapshot?.primaryNameEnglish ||
    (req.targetPersonId ? 'this person' : 'a new person')
  );
}

function requestSummarySentence(
  req: ChangeRequestDetailDto,
  requesterName?: string,
  relativeName?: string,
  secondParentName?: string,
): string {
  const who = requesterName || 'A family member';
  const target = personTargetName(req);
  const added =
    req.proposedChanges?.primaryNameNepali ||
    req.proposedChanges?.primaryNameEnglish ||
    'a new person';
  const rel = relativeName || 'a family member';

  switch (req.type) {
    case 'ADD_ME':
      return `${who} asks to be added to the family tree as ${added}.`;
    case 'ADD_CHILD':
      return req.proposedChanges?.secondParentPersonId
        ? `${who} asks to add ${added} as a child of ${target} and ${secondParentName || 'the other parent'}.`
        : `${who} asks to add ${added} as a child of ${target}.`;
    case 'ADD_PARENT':
      return `${who} asks to add ${added} as a parent of ${target}.`;
    case 'ADD_SPOUSE':
      return `${who} asks to add ${added} as a spouse of ${target}.`;
    case 'NEW_PERSON':
      return `${who} asks to add ${added} to the family tree.`;
    case 'EDIT_PERSON':
      return `${who} asks to update details for ${target}.`;
    case 'RECORD_DEATH':
      return `${who} asks to record the passing of ${target}.`;
    case 'MEMORIAL':
      return `${who} asks to add a memorial note for ${target}.`;
    case 'MERGE_PERSON':
      return `${who} asks to combine ${target} with another record.`;
    case 'BRANCH_TRANSFER':
      return `${who} asks to move ${target} to another branch.`;
    case 'ADD_PARENT_LINK':
      return `${who} asks to link ${rel} as a parent of ${target}.`;
    case 'REMOVE_PARENT_LINK':
      return `${who} asks to remove ${rel} as a parent of ${target}.`;
    case 'ADD_SPOUSE_LINK':
      return `${who} asks to link ${rel} as a spouse of ${target}.`;
    case 'REMOVE_SPOUSE_LINK':
      return `${who} asks to remove ${rel} as a spouse of ${target}.`;
    default:
      return `${who} sent a request about ${target}.`;
  }
}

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
  const [search, setSearch] = useState('');
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [selectedStatus, setSelectedStatus] = useState<string>('PENDING');
  const [activeRequest, setActiveRequest] = useState<ChangeRequestDetailDto | null>(null);
  const activeIdRef = useRef<string | null>(null);
  activeIdRef.current = activeRequest?.id ?? null;
  const [reviewNotes, setReviewNotes] = useState('');
  const [actionLoading, setActionLoading] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);
  // Compute wait duration only after mount so server and client render identically.
  const [now, setNow] = useState<number | null>(null);

  useEffect(() => {
    setNow(Date.now());
  }, []);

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
      if (!Array.isArray(data)) {
        setLoadError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setRequests(groupTogether(data).flat());
      // A background refresh must never swap the request under review for another one.
      const open = data.find((r) => r.id === activeIdRef.current) ?? null;
      setActiveRequest(open);
      if (!open) setReviewNotes('');
    } catch (err: unknown) {
      if (scopeRef.current !== scope || listSequence.current !== sequence) return;
      setLoadError(plainError(err, 'Unable to load change requests'));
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

  // A family sent together stays together when one of them matches.
  const shownGroups = groupTogether(requests).filter((group) =>
    group.some((r) =>
      nameMatches(search, [
        r.currentSnapshot?.primaryNameNepali,
        r.currentSnapshot?.primaryNameEnglish,
        r.proposedChanges?.primaryNameNepali,
        r.proposedChanges?.primaryNameEnglish,
      ]),
    ),
  );
  const shownCount = shownGroups.flat().length;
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
  const activeWait = activeRequest
    ? formatWaitDuration(activeRequest.createdAt, activeRequest.status, now)
    : null;

  const badgeVariant = (status: string) =>
    status === 'APPROVED'
      ? 'success'
      : status === 'CONFLICT_DETECTED'
      ? 'danger'
      : status === 'PENDING'
      ? 'warning'
      : 'neutral';

  const statusLabel = (status: string) => {
    if (status === 'PENDING') return 'Waiting';
    if (status === 'CONFLICT_DETECTED') return 'Needs re-send';
    return formatEnumLabel(status);
  };

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Change requests"
        description="Requests from family members to add someone or update details. Read who is asking first, then choose Yes or No."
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

      <div
        role="group"
        aria-label="Filter change requests by status"
        className="flex flex-wrap gap-2 border-b border-[#EDE3CF] pb-4"
      >
        {STATUS_FILTERS.map((st) => (
          <Button
            key={st.id}
            size="sm"
            variant={selectedStatus === st.id ? 'primary' : 'secondary'}
            aria-pressed={selectedStatus === st.id}
            onClick={() => changeStatus(st.id)}
          >
            {st.label}
          </Button>
        ))}
      </div>

      <div className="max-w-sm">
        <Input
          type="search"
          aria-label="Search by the person's name"
          placeholder="Search by the person's name"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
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
          title="No change requests here"
          description="When family members ask to add someone or update a record, their requests will appear here."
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
              <CardTitle className="text-sm">Requests ({shownCount === requests.length ? shownCount : `${shownCount} of ${requests.length}`})</CardTitle>
            </CardHeader>
            <div className="max-h-[68vh] divide-y divide-slate-100 overflow-y-auto">
              {shownGroups.length === 0 && (
                <p role="status" className="p-4 text-sm text-slate-600">
                  Nobody in this list matches “{search.trim()}”.
                </p>
              )}
              {shownGroups.map((group) => (
                <div
                  key={group[0].id}
                  className={`divide-y divide-slate-100${group.length > 1 ? ' border-l-4 border-maroon-700' : ''}`}
                >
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
                    const wait = formatWaitDuration(req.createdAt, req.status, now);
                    const queueNepali =
                      req.currentSnapshot?.primaryNameNepali ||
                      req.proposedChanges?.primaryNameNepali;
                    const queueEnglish =
                      req.currentSnapshot?.primaryNameEnglish ||
                      req.proposedChanges?.primaryNameEnglish;
                    return (
                      <button
                        key={req.id}
                        type="button"
                        onClick={() => {
                          setActiveRequest(req);
                          setReviewNotes('');
                        }}
                        aria-current={selected ? 'true' : undefined}
                        className={`block w-full p-4 text-left transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-inset focus-visible:outline-[#A8182D] ${
                          selected
                            ? 'bg-[#F9ECED] ring-1 ring-inset ring-[#E7C2C8]'
                            : 'hover:bg-[#FAF8F5]'
                        }`}
                      >
                        <div className="flex flex-wrap items-start justify-between gap-2">
                          <span className="text-xs font-semibold text-[#8A1224]">
                            {formatEnumLabel(req.type)}
                          </span>
                          <Badge variant={badgeVariant(req.status)}>{statusLabel(req.status)}</Badge>
                        </div>
                        <div className="mt-2 flex items-start gap-2.5">
                          <Monogram
                            name={queueEnglish || queueNepali || '?'}
                            seed={req.id}
                            size="sm"
                          />
                          <p className="min-w-0 flex-1 break-words text-sm font-medium text-[#1F1A17]">
                            {queueNepali && (
                              <span lang="ne" className="break-words">
                                {queueNepali}
                              </span>
                            )}
                            {queueNepali && queueEnglish && ' · '}
                            {queueEnglish && <span className="break-words">{queueEnglish}</span>}
                            {!queueNepali && !queueEnglish && (
                              <span>{req.targetPersonId ? 'Name not shown' : 'A new person'}</span>
                            )}
                            {group.length > 1 && (
                              <span className="block break-words text-xs font-normal text-[#3D352E]">
                                Adds: <span lang="ne">{askedName(req)}</span>
                              </span>
                            )}
                          </p>
                        </div>
                        {req.reason && (
                          <p className="mt-1 break-words text-xs text-slate-600">{req.reason}</p>
                        )}
                        <p className="mt-1.5 text-[11px] font-medium text-slate-600">
                          {wait ? `${wait} · ` : ''}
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
                  <div className="min-w-0 flex-1 space-y-2">
                    <div className="flex flex-wrap items-center gap-2">
                      <Badge variant={badgeVariant(activeRequest.status)}>
                        {statusLabel(activeRequest.status)}
                      </Badge>
                      {activeWait && <Badge variant="neutral">{activeWait}</Badge>}
                    </div>
                    {/* One plain sentence first: who asks, who is added, and to whom */}
                    <h2 className="break-words text-lg font-bold leading-snug text-slate-900">
                      {requestSummarySentence(activeRequest, names.requester, names.relative, names.secondParent)}
                    </h2>
                    <p className="text-xs text-slate-600">
                      {formatEnumLabel(activeRequest.type)} · Asked on{' '}
                      {formatDateOnly(activeRequest.createdAt)}
                      {activeRequest.reviewedAt
                        ? ` · Decided on ${formatDateOnly(activeRequest.reviewedAt)}`
                        : ''}
                    </p>
                  </div>
                  {nextRequest && (
                    <Button
                      variant="outline"
                      size="sm"
                      className="shrink-0"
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
                    <p className="text-xs font-medium text-slate-600">Why they asked</p>
                    <p className="mt-1 break-words text-slate-900">
                      {activeRequest.reason || 'Not provided'}
                    </p>
                  </div>

                  {activeRequest.status === 'CONFLICT_DETECTED' && (
                    <Alert variant="error" title="The record changed after this was asked">
                      Someone edited this person since the request was sent. Ask them to send it
                      again.
                    </Alert>
                  )}

                  {activeRequest.type === 'ADD_ME' && accessToken ? (
                    <AddMePanel
                      key={JSON.stringify([scope, activeRequest.id])}
                      token={accessToken}
                      request={activeRequest}
                      mainAdmin={hasRole(Role.SUPER_ADMIN)}
                      onDone={() => {
                        setMessage({ type: 'success', text: 'Done. They are in the family tree.' });
                        void loadRequests();
                      }}
                    />
                  ) : (
                    <div>
                      <h3 className="mb-3 text-xs font-bold uppercase tracking-wider text-slate-600">
                        What changes
                      </h3>
                      {changes.length === 0 ? (
                        <p className="text-xs italic text-slate-600">
                          {proposedRelationship
                            ? 'Only a family link changes (see below).'
                            : 'No details to show.'}
                        </p>
                      ) : (
                        <dl className="space-y-3 text-sm">
                          {changes.map((f) => (
                            <div key={f.field} className="rounded-lg border border-slate-200 p-3">
                              <dt className="break-words font-semibold text-slate-800">
                                {fieldLabel(f)}
                              </dt>
                              <dd className="mt-2 grid grid-cols-1 gap-2 sm:grid-cols-2">
                                <div className="rounded-md bg-slate-50 p-2.5">
                                  <span className="block text-[11px] font-medium uppercase tracking-wide text-slate-500">
                                    Now
                                  </span>
                                  <span className="mt-0.5 block break-words text-slate-700">
                                    {plainValue(f.oldValue)}
                                  </span>
                                </div>
                                <div className="rounded-md bg-green-50 p-2.5">
                                  <span className="block text-[11px] font-medium uppercase tracking-wide text-green-800">
                                    After approval
                                  </span>
                                  <span className="mt-0.5 block break-words font-semibold text-green-900">
                                    {plainValue(f.newValue)}
                                  </span>
                                </div>
                              </dd>
                            </div>
                          ))}
                        </dl>
                      )}
                    </div>
                  )}

                  {accessToken &&
                    activeRequest.type !== 'ADD_ME' &&
                    activeRequest.requesterUserId !== user?.id && (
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
                      <h3 className="font-semibold text-slate-900">Family link change</h3>
                      <p className="mt-2 break-words">
                        {proposedRelationship.action === 'ADD' ? 'Add' : 'Remove'}{' '}
                        <strong>
                          {names.relative ?? 'a family member (name not available)'}
                        </strong>{' '}
                        as {relativeWords[proposedRelationship.relationship]} of{' '}
                        <strong>{targetName}</strong>.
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

                {/* Decision footer */}
                <div className="space-y-4 border-t border-slate-200 bg-slate-50 p-4 sm:p-5 lg:sticky lg:bottom-0">
                  <div className="space-y-1.5">
                    <label
                      htmlFor="change-request-notes"
                      className="block text-sm font-medium text-slate-800"
                    >
                      Note about your decision (optional)
                    </label>
                    <Textarea
                      id="change-request-notes"
                      value={reviewNotes}
                      onChange={(e) => setReviewNotes(e.target.value)}
                      placeholder="Write a short note if helpful..."
                      className="bg-white text-sm"
                      rows={2}
                    />
                  </div>

                  {activeRequest.status === 'PENDING' ? (
                    <div
                      className={`grid grid-cols-1 gap-3 ${
                        activeRequest.type !== 'ADD_ME' ? 'sm:grid-cols-2' : ''
                      }`}
                    >
                      {activeRequest.type !== 'ADD_ME' && (
                        <div className="space-y-1">
                          <Button
                            variant="primary"
                            size="md"
                            className="w-full"
                            onClick={() => void handleReview('APPROVED')}
                            disabled={actionLoading}
                          >
                            Yes, approve
                          </Button>
                          <p className="text-xs text-slate-600">
                            Changes the family record right away.
                          </p>
                        </div>
                      )}
                      <div className="space-y-1">
                        <Button
                          variant="danger"
                          size="md"
                          className="w-full"
                          onClick={() => void handleReview('REJECTED')}
                          disabled={actionLoading}
                        >
                          No, reject
                        </Button>
                        <p className="text-xs text-slate-600">
                          {asksForSelf
                            ? 'Leaves the tree unchanged and tells them it was not accepted.'
                            : 'Leaves the family record as it is.'}
                        </p>
                        {asksForSelf && (
                          <p className="text-xs text-slate-600">
                            To say Yes, use the family tree options above.
                          </p>
                        )}
                      </div>
                    </div>
                  ) : (
                    <p className="text-sm text-slate-600">
                      No decision needed here. Status:{' '}
                      <strong>{statusLabel(activeRequest.status)}</strong>.
                    </p>
                  )}
                </div>
              </Card>
            </div>
          ) : (
            <EmptyState
              icon={FileCheck2}
              title="Choose a request to read"
              description="Select a request from the list to see who asked and decide Yes or No."
            />
          )}
        </div>
      )}
    </PageContainer>
  );
}
