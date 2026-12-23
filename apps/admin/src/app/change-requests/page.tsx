'use client';

import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { ChevronRight, FileCheck2, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { ChangeRequestDetailDto } from '@kashyap/contracts';
import { formatEnumLabel } from '../../lib/format';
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
  IdWithCopy,
  PageContainer,
  PageHeader,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeaderCell,
  TableRow,
  TableWrapper,
  Textarea,
} from '../../components/ui';
import { ReviewEvidence } from './review-evidence';

const relationshipLabels = {
  PARENT: 'Parent',
  CHILD: 'Child',
  SPOUSE: 'Spouse',
};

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

function formatDiffValue(value: unknown): string {
  if (value === null || value === undefined || value === '') return 'Empty';
  if (typeof value === 'string') return value;
  return JSON.stringify(value);
}

export default function ChangeRequestsAdminPage() {
  const { accessToken, user } = useAuth();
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
      setRequests(data);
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
      setMessage({ type: 'error', text: err instanceof Error ? err.message : 'Review failed' });
    } finally {
      if (identityRef.current === identity) setActionLoading(false);
    }
  }

  const proposedRelationship = activeRequest?.visualDiff?.graphImpact?.proposedRelationship;
  const activeIndex = activeRequest ? requests.findIndex((r) => r.id === activeRequest.id) : -1;
  const nextRequest =
    activeIndex >= 0 && activeIndex + 1 < requests.length ? requests[activeIndex + 1] : null;

  const badgeVariant = (status: string) =>
    status === 'APPROVED'
      ? 'success'
      : status === 'CONFLICT_DETECTED'
      ? 'danger'
      : status === 'REJECTED'
      ? 'neutral'
      : 'warning';

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Change requests"
        description="Compare current and proposed record values side by side, check version conflicts, and approve or reject."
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
              {requests.map((req) => {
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
                    <p className="mt-1 truncate text-sm font-medium text-slate-900">
                      {req.currentSnapshot?.primaryNameNepali ? (
                        <span lang="ne">{req.currentSnapshot.primaryNameNepali}</span>
                      ) : (
                        req.currentSnapshot?.primaryNameEnglish || 'New person entry'
                      )}
                    </p>
                    <p className="mt-1 truncate text-xs text-slate-600">{req.reason}</p>
                    <p className="mt-1.5 font-mono text-[11px] text-slate-500">
                      Base v{req.baseVersion}
                    </p>
                  </button>
                );
              })}
            </div>
          </Card>

          {/* Right review workspace */}
          {activeRequest ? (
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
                    Target:{' '}
                    {activeRequest.currentSnapshot?.primaryNameNepali ? (
                      <span lang="ne">{activeRequest.currentSnapshot.primaryNameNepali}</span>
                    ) : (
                      activeRequest.currentSnapshot?.primaryNameEnglish || 'New person entry'
                    )}{' '}
                    · <span className="font-mono text-xs">Base v{activeRequest.baseVersion}</span>
                  </p>
                  <IdWithCopy id={activeRequest.id} label="Request ID" />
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
                  <p className="text-xs font-medium text-slate-500">Requester reason</p>
                  <p className="mt-1 text-slate-900">{activeRequest.reason || 'Not provided'}</p>
                </div>

                {activeRequest.status === 'CONFLICT_DETECTED' && (
                  <Alert variant="error" title="Version conflict">
                    This request was submitted against base version v{activeRequest.baseVersion},
                    but the underlying record has since changed. Review carefully before deciding.
                  </Alert>
                )}

                {/* Side-by-side comparison */}
                <div>
                  <h3 className="mb-3 text-xs font-bold uppercase tracking-wider text-slate-500">
                    Field changes
                  </h3>
                  {!activeRequest.visualDiff?.fields ||
                  activeRequest.visualDiff.fields.length === 0 ? (
                    <p className="text-xs italic text-slate-500">No direct field diff available.</p>
                  ) : (
                    <TableWrapper>
                      <Table className="text-xs">
                        <TableHead>
                          <TableRow>
                            <TableHeaderCell>Field</TableHeaderCell>
                            <TableHeaderCell className="bg-red-50 text-red-900">
                              Current value
                            </TableHeaderCell>
                            <TableHeaderCell className="bg-green-50 text-green-900">
                              Proposed value
                            </TableHeaderCell>
                          </TableRow>
                        </TableHead>
                        <TableBody>
                          {activeRequest.visualDiff.fields.map(
                            (f: { field: string; oldValue: unknown; newValue: unknown }, idx: number) => {
                              const oldText = formatDiffValue(f.oldValue);
                              const newText = formatDiffValue(f.newValue);
                              const changed = oldText !== newText;
                              return (
                                <TableRow key={idx} className={changed ? 'bg-amber-50/30' : ''}>
                                  <TableCell className="font-semibold text-slate-800">
                                    {f.field}
                                  </TableCell>
                                  <TableCell
                                    className={
                                      changed
                                        ? 'break-words bg-red-50/60 font-mono text-red-900'
                                        : 'break-words font-mono text-slate-600'
                                    }
                                  >
                                    {oldText}
                                  </TableCell>
                                  <TableCell
                                    className={
                                      changed
                                        ? 'break-words bg-green-50/60 font-mono font-semibold text-green-900'
                                        : 'break-words font-mono text-slate-600'
                                    }
                                  >
                                    {newText}
                                  </TableCell>
                                </TableRow>
                              );
                            },
                          )}
                        </TableBody>
                      </Table>
                    </TableWrapper>
                  )}
                </div>

                {accessToken && activeRequest.requesterUserId !== user?.id && (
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
                    <dl className="mt-2 space-y-1">
                      <div>
                        <dt className="inline font-medium text-slate-700">Action · </dt>
                        <dd className="inline">
                          {proposedRelationship.action === 'ADD' ? 'Add link' : 'Remove link'}
                        </dd>
                      </div>
                      <div>
                        <dt className="inline font-medium text-slate-700">Target · </dt>
                        <dd className="inline">
                          {activeRequest.currentSnapshot?.primaryNameNepali ? (
                            <span lang="ne">{activeRequest.currentSnapshot.primaryNameNepali}</span>
                          ) : (
                            activeRequest.currentSnapshot?.primaryNameEnglish ||
                            activeRequest.targetPersonId
                          )}
                        </dd>
                      </div>
                      <div>
                        <dt className="inline font-medium text-slate-700">
                          {relationshipLabels[proposedRelationship.relationship]} ·{' '}
                        </dt>
                        <dd className="inline break-all">
                          {'personId' in proposedRelationship.relative
                            ? proposedRelationship.relative.personId
                            : `New person${
                                proposedRelationship.relative.proposedName
                                  ? ` · ${proposedRelationship.relative.proposedName}`
                                  : ''
                              }`}
                        </dd>
                      </div>
                    </dl>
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
                      <Button
                        variant="primary"
                        size="sm"
                        onClick={() => void handleReview('APPROVED')}
                        disabled={actionLoading}
                      >
                        Approve and apply
                      </Button>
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
                      This request is already{' '}
                      <strong>{formatEnumLabel(activeRequest.status)}</strong>.
                    </p>
                  )}
                </div>
              </div>
            </Card>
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
