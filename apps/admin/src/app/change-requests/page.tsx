'use client';

import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { RefreshCw, X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { ChangeRequestDetailDto } from '@kashyap/contracts';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  PageHeader,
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
  const [selectedStatus, setSelectedStatus] = useState<string>('PENDING');
  const [activeRequest, setActiveRequest] = useState<ChangeRequestDetailDto | null>(null);
  const [reviewNotes, setReviewNotes] = useState('');
  const [actionLoading, setActionLoading] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  useLayoutEffect(() => {
    setRequests([]);
    setActiveRequest(null);
    setReviewNotes('');
    setMessage(null);
    setActionLoading(false);
  }, [identity]);

  useEffect(() => {
    void loadRequests();
  }, [accessToken, selectedStatus, identity]);

  async function loadRequests() {
    if (!accessToken) return;
    const sequence = ++listSequence.current;
    setLoading(true);
    try {
      const data = await ApiClient.listChangeRequests(
        accessToken,
        selectedStatus === 'ALL' ? undefined : { status: selectedStatus },
      );
      if (scopeRef.current !== scope || listSequence.current !== sequence) return;
      setRequests(data);
    } catch (err: unknown) {
      if (scopeRef.current !== scope || listSequence.current !== sequence) return;
      setMessage({ type: 'error', text: err instanceof Error ? err.message : 'Unable to load change requests' });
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
      setActiveRequest(null);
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

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="Change Requests"
        description="Review proposed genealogy updates, inspect version conflicts, and compare field diffs."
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

      {/* Status Filter Tabs */}
      <div className="flex flex-wrap gap-2 border-b border-slate-200 pb-3">
        {['ALL', 'PENDING', 'APPROVED', 'REJECTED', 'CONFLICT_DETECTED'].map((st) => (
          <Button
            key={st}
            size="sm"
            variant={selectedStatus === st ? 'primary' : 'secondary'}
            onClick={() => setSelectedStatus(st)}
          >
            {st === 'ALL' ? 'All' : formatEnumLabel(st)}
          </Button>
        ))}
      </div>

      {/* Requests Table */}
      <TableWrapper>
        <Table>
          <TableHead>
            <TableRow>
              <TableHeaderCell>Type</TableHeaderCell>
              <TableHeaderCell>Target Person</TableHeaderCell>
              <TableHeaderCell>Reason</TableHeaderCell>
              <TableHeaderCell>Base Version</TableHeaderCell>
              <TableHeaderCell>Status</TableHeaderCell>
              <TableHeaderCell>Actions</TableHeaderCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {loading ? (
              <TableRow>
                <TableCell colSpan={6} className="py-8 text-center text-slate-500">
                  Loading change requests...
                </TableCell>
              </TableRow>
            ) : requests.length === 0 ? (
              <TableRow>
                <TableCell colSpan={6} className="py-8 text-center text-slate-500">
                  No change requests found.
                </TableCell>
              </TableRow>
            ) : (
              requests.map((req) => (
                <TableRow key={req.id}>
                  <TableCell className="whitespace-nowrap text-xs font-semibold text-maroon-700">
                    {formatEnumLabel(req.type)}
                  </TableCell>
                  <TableCell className="text-xs text-slate-800">
                    {req.currentSnapshot?.primaryNameNepali ? (
                      <>
                        <span lang="ne">{req.currentSnapshot.primaryNameNepali}</span>{' '}
                        {req.currentSnapshot.primaryNameEnglish
                          ? `(${req.currentSnapshot.primaryNameEnglish})`
                          : ''}
                      </>
                    ) : (
                      req.currentSnapshot?.primaryNameEnglish ||
                      req.targetPersonId ||
                      'New person entry'
                    )}
                  </TableCell>
                  <TableCell className="max-w-xs truncate text-xs text-slate-600">
                    {req.reason}
                  </TableCell>
                  <TableCell className="font-mono text-xs text-slate-500">
                    v{req.baseVersion}
                  </TableCell>
                  <TableCell>
                    <Badge
                      variant={
                        req.status === 'APPROVED'
                          ? 'success'
                          : req.status === 'CONFLICT_DETECTED'
                          ? 'danger'
                          : req.status === 'REJECTED'
                          ? 'neutral'
                          : 'warning'
                      }
                    >
                      {formatEnumLabel(req.status)}
                    </Badge>
                  </TableCell>
                  <TableCell>
                    <Button size="sm" variant="outline" onClick={() => setActiveRequest(req)}>
                      Visual Diff
                    </Button>
                  </TableCell>
                </TableRow>
              ))
            )}
          </TableBody>
        </Table>
      </TableWrapper>

      {/* Visual Diff & Review Modal */}
      {activeRequest && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Visual Diff Review"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <div className="max-h-[90vh] w-full max-w-3xl space-y-6 overflow-y-auto rounded-2xl border border-slate-200 bg-white p-6 shadow-xl">
            <div className="flex items-start justify-between border-b border-slate-100 pb-4">
              <div className="min-w-0">
                <h3 className="text-lg font-bold text-slate-900">Visual Diff Review</h3>
                <p className="mt-0.5 text-xs text-slate-600">
                  Type: {formatEnumLabel(activeRequest.type)} · Target:{' '}
                  {activeRequest.currentSnapshot?.primaryNameNepali ? (
                    <span lang="ne">{activeRequest.currentSnapshot.primaryNameNepali}</span>
                  ) : (
                    activeRequest.currentSnapshot?.primaryNameEnglish ||
                    activeRequest.targetPersonId ||
                    'New'
                  )}
                </p>
              </div>
              <button
                type="button"
                aria-label="Close"
                onClick={() => setActiveRequest(null)}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
              >
                <X className="h-5 w-5" aria-hidden="true" />
              </button>
            </div>

            {/* Visual Diff Table */}
            <div>
              <h4 className="mb-3 text-xs font-bold uppercase tracking-wider text-slate-500">
                Field Changes
              </h4>
              {!activeRequest.visualDiff?.fields || activeRequest.visualDiff.fields.length === 0 ? (
                <p className="text-xs italic text-slate-500">No direct field diff available.</p>
              ) : (
                <TableWrapper>
                  <Table className="text-xs">
                    <TableHead>
                      <TableRow>
                        <TableHeaderCell>Field</TableHeaderCell>
                        <TableHeaderCell className="bg-red-50 text-red-800">
                          Current Value
                        </TableHeaderCell>
                        <TableHeaderCell className="bg-green-50 text-green-800">
                          Proposed Value
                        </TableHeaderCell>
                      </TableRow>
                    </TableHead>
                    <TableBody className="font-mono">
                      {activeRequest.visualDiff.fields.map((f: { field: string; oldValue: unknown; newValue: unknown }, idx: number) => (
                        <TableRow key={idx}>
                          <TableCell className="font-semibold text-slate-700">{f.field}</TableCell>
                          <TableCell className="bg-red-50/40 text-red-800">
                            {JSON.stringify(f.oldValue ?? null)}
                          </TableCell>
                          <TableCell className="bg-green-50/40 font-bold text-green-800">
                            {JSON.stringify(f.newValue ?? null)}
                          </TableCell>
                        </TableRow>
                      ))}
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
                <h4 className="font-semibold text-slate-900">Proposed relationship change</h4>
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

            {/* Conflict Warning if detected */}
            {activeRequest.status === 'CONFLICT_DETECTED' && (
              <Alert variant="error" title="Version conflict">
                This request was submitted against base version v{activeRequest.baseVersion}, but
                the underlying record has since changed. Review carefully before deciding.
              </Alert>
            )}

            {/* Review Notes */}
            <div className="space-y-2">
              <label htmlFor="change-request-notes" className="block text-xs font-medium text-slate-700">
                Review Notes:
              </label>
              <Textarea
                id="change-request-notes"
                value={reviewNotes}
                onChange={(e) => setReviewNotes(e.target.value)}
                placeholder="State the reason for approval or rejection..."
                className="text-xs"
                rows={2}
              />
            </div>

            {/* Review Buttons */}
            <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-100 pt-4">
              <div className="flex flex-wrap gap-2">
                {activeRequest.status === 'PENDING' && (
                  <>
                    <Button
                      variant="primary"
                      size="sm"
                      onClick={() => void handleReview('APPROVED')}
                      disabled={actionLoading}
                    >
                      Approve & Merge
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
                )}
              </div>
              <Button variant="ghost" size="sm" onClick={() => setActiveRequest(null)}>
                Close
              </Button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
