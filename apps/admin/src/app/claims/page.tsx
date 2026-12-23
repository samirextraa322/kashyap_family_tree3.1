'use client';

import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { ChevronRight, RefreshCw, UserCheck } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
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
  Textarea,
} from '../../components/ui';
import ClaimDisputesPanel from './claim-disputes-panel';
import { ClaimDetailDto, Role } from '@kashyap/contracts';

const STATUS_FILTERS = [
  { id: 'ALL', label: 'All' },
  { id: 'PENDING_TIER1', label: 'First review' },
  { id: 'PENDING_TIER2', label: 'Final approval' },
  { id: 'APPROVED', label: 'Approved' },
  { id: 'DISPUTED', label: 'Disputed' },
  { id: 'CORRECTION_REQUESTED', label: 'Correction requested' },
];

export default function ClaimsAdminPage() {
  const { accessToken, user, hasRole, isLoading } = useAuth();
  const scope = JSON.stringify([user?.id, accessToken, isLoading]);
  const scopeRef = useRef(scope);
  scopeRef.current = scope;
  const downloadBusy = useRef<object | null>(null);
  const loadVersion = useRef(0);
  const [loadedScope, setLoadedScope] = useState('');
  const [claims, setClaims] = useState<ClaimDetailDto[]>([]);
  const [loading, setLoading] = useState(true);
  const [selectedStatus, setSelectedStatus] = useState<string>('ALL');
  const [activeClaim, setActiveClaim] = useState<ClaimDetailDto | null>(null);
  const [reviewNotes, setReviewNotes] = useState('');
  const [actionLoading, setActionLoading] = useState(false);
  const [downloadingAsset, setDownloadingAsset] = useState<string | null>(null);
  const [evidenceError, setEvidenceError] = useState<string | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  useLayoutEffect(() => {
    scopeRef.current = scope;
    loadVersion.current++;
    downloadBusy.current = null;
    setClaims([]);
    setLoadedScope('');
    setActiveClaim(null);
    setReviewNotes('');
    setMessage(null);
    setLoadError(null);
    setEvidenceError(null);
    setDownloadingAsset(null);
    setActionLoading(false);
    return () => {
      scopeRef.current = '';
      loadVersion.current++;
      downloadBusy.current = null;
    };
  }, [scope]);

  useEffect(() => {
    if (!isLoading) void loadClaims();
    return () => {
      loadVersion.current += 1;
    };
  }, [accessToken, selectedStatus, isLoading]); // eslint-disable-line react-hooks/exhaustive-deps

  async function loadClaims() {
    if (scopeRef.current !== scope || !accessToken || isLoading) return;
    const requestVersion = ++loadVersion.current;
    downloadBusy.current = null;
    setClaims([]);
    setLoadedScope('');
    setActiveClaim(null);
    setReviewNotes('');
    setEvidenceError(null);
    setLoadError(null);
    setDownloadingAsset(null);
    setLoading(true);
    try {
      const data = await ApiClient.listClaims(
        accessToken,
        selectedStatus === 'ALL' ? undefined : { status: selectedStatus },
      );
      if (requestVersion === loadVersion.current && scopeRef.current === scope) {
        setClaims(data);
        setLoadedScope(scope);
        if (data.length > 0) setActiveClaim(data[0]);
      }
    } catch {
      if (requestVersion === loadVersion.current && scopeRef.current === scope) {
        setLoadError('Claim action unavailable; reload to retry.');
      }
    } finally {
      if (requestVersion === loadVersion.current && scopeRef.current === scope) setLoading(false);
    }
  }

  async function handleTier1(decision: 'VOUCHED' | 'REJECTED' | 'CORRECTION_REQUESTED') {
    if (scopeRef.current !== scope || !activeClaim || !accessToken) return;
    setActionLoading(true);
    setMessage(null);
    try {
      await ApiClient.tier1Review(accessToken, activeClaim.id, { decision, notes: reviewNotes });
      if (scopeRef.current !== scope) return;
      setMessage({ type: 'success', text: `First review recorded: ${formatEnumLabel(decision)}` });
      setReviewNotes('');
      await loadClaims();
    } catch {
      if (scopeRef.current !== scope) return;
      setMessage({ type: 'error', text: 'Claim action unavailable; reload to retry.' });
    } finally {
      if (scopeRef.current === scope) setActionLoading(false);
    }
  }

  async function handleTier2(decision: 'APPROVED' | 'REJECTED' | 'CORRECTION_REQUESTED') {
    if (scopeRef.current !== scope || !activeClaim || !accessToken) return;
    setActionLoading(true);
    setMessage(null);
    try {
      await ApiClient.tier2Review(accessToken, activeClaim.id, { decision, notes: reviewNotes });
      if (scopeRef.current !== scope) return;
      setMessage({
        type: 'success',
        text: `Final approval decision recorded: ${formatEnumLabel(decision)}`,
      });
      setReviewNotes('');
      await loadClaims();
    } catch {
      if (scopeRef.current !== scope) return;
      setMessage({ type: 'error', text: 'Claim action unavailable; reload to retry.' });
    } finally {
      if (scopeRef.current === scope) setActionLoading(false);
    }
  }

  async function downloadEvidence(assetId: string) {
    if (scopeRef.current !== scope || !accessToken || downloadBusy.current) return;
    const operation = {};
    downloadBusy.current = operation;
    setDownloadingAsset(assetId);
    setEvidenceError(null);
    try {
      const blob = await ApiClient.downloadClaimEvidence(accessToken, assetId);
      if (scopeRef.current !== scope || downloadBusy.current !== operation) return;
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = `claim-evidence-${assetId}`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch {
      if (scopeRef.current === scope && downloadBusy.current === operation) {
        setEvidenceError('Evidence unavailable; reload to retry.');
      }
    } finally {
      if (downloadBusy.current === operation) {
        downloadBusy.current = null;
        setDownloadingAsset(null);
      }
    }
  }

  const visibleClaims = loadedScope === scope ? claims : [];
  const activeIndex = activeClaim ? visibleClaims.findIndex((c) => c.id === activeClaim.id) : -1;
  const nextClaim =
    activeIndex >= 0 && activeIndex + 1 < visibleClaims.length
      ? visibleClaims[activeIndex + 1]
      : null;

  const badgeVariant = (status: string) =>
    status === 'APPROVED'
      ? 'success'
      : status === 'DISPUTED'
      ? 'danger'
      : status === 'PENDING_TIER2'
      ? 'info'
      : 'warning';

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Profile claims queue"
        description="Two-step verification: first review to vouch for the relationship, then final approval to link the account."
        actions={
          <Button variant="outline" size="sm" onClick={() => void loadClaims()}>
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
          title="Claims could not load"
          message={loadError}
          onRetry={() => void loadClaims()}
        />
      )}

      {/* Status Filter Bar */}
      <div className="flex flex-wrap gap-2 border-b border-slate-200 pb-3">
        {STATUS_FILTERS.map((st) => (
          <Button
            key={st.id}
            size="sm"
            variant={selectedStatus === st.id ? 'primary' : 'secondary'}
            onClick={() => setSelectedStatus(st.id)}
          >
            {st.label}
          </Button>
        ))}
      </div>

      {loading ? (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-[340px_1fr]" aria-label="Loading claims">
          <Skeleton className="h-80 w-full rounded-xl" />
          <Skeleton className="h-96 w-full rounded-xl" />
        </div>
      ) : loadedScope !== scope ? (
        <ErrorState
          title="Claims unavailable"
          message="Reload to retry loading the claims queue."
          onRetry={() => void loadClaims()}
        />
      ) : visibleClaims.length === 0 ? (
        <EmptyState
          icon={UserCheck}
          title="No claims in this queue"
          description="Submitted identity claims matching this status will appear here for first review and final approval."
          action={
            selectedStatus !== 'ALL' ? (
              <Button variant="outline" size="sm" onClick={() => setSelectedStatus('ALL')}>
                Show all claims
              </Button>
            ) : undefined
          }
        />
      ) : (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[340px_minmax(0,1fr)]">
          {/* Left queue */}
          <Card className="overflow-hidden">
            <CardHeader className="py-3">
              <CardTitle className="text-sm">Queue ({visibleClaims.length})</CardTitle>
            </CardHeader>
            <div className="max-h-[68vh] divide-y divide-slate-100 overflow-y-auto">
              {visibleClaims.map((claim) => {
                const selected = activeClaim?.id === claim.id;
                return (
                  <button
                    key={claim.id}
                    type="button"
                    onClick={() => {
                      if (scopeRef.current === scope) {
                        setActiveClaim(claim);
                        setReviewNotes('');
                        setEvidenceError(null);
                      }
                    }}
                    aria-current={selected ? 'true' : undefined}
                    className={`block w-full p-4 text-left transition-colors ${
                      selected
                        ? 'bg-maroon-50/80 ring-1 ring-inset ring-maroon-200'
                        : 'hover:bg-slate-50'
                    }`}
                  >
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <p lang="ne" className="truncate text-sm font-semibold text-slate-900">
                          {claim.targetPerson.primaryNameNepali}
                        </p>
                        <p className="truncate text-xs text-slate-600">
                          {claim.targetPerson.primaryNameEnglish || 'No English name'}
                        </p>
                      </div>
                      <Badge variant={badgeVariant(claim.status)}>
                        {formatEnumLabel(claim.status)}
                      </Badge>
                    </div>
                    <div className="mt-2 flex items-center justify-between gap-2 text-xs text-slate-500">
                      <span className="truncate">{claim.targetPerson.branchName || 'Unavailable'}</span>
                      <span className="shrink-0 font-mono">{claim.claimantPhoneNumber}</span>
                    </div>
                  </button>
                );
              })}
            </div>
          </Card>

          {/* Right review workspace */}
          {activeClaim ? (
            <Card className="flex flex-col overflow-hidden">
              <CardHeader className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                <div className="min-w-0 space-y-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h2 id="claim-review-title" className="text-lg font-bold text-slate-900">
                      <span lang="ne">{activeClaim.targetPerson.primaryNameNepali}</span>
                    </h2>
                    <Badge variant={badgeVariant(activeClaim.status)}>
                      {formatEnumLabel(activeClaim.status)}
                    </Badge>
                  </div>
                  <p className="text-sm text-slate-600">
                    {activeClaim.targetPerson.primaryNameEnglish} ·{' '}
                    {activeClaim.targetPerson.branchName || 'Branch unavailable'}
                  </p>
                  <IdWithCopy id={activeClaim.id} label="Claim ID" />
                </div>
                {nextClaim && (
                  <Button
                    variant="outline"
                    size="sm"
                    onClick={() => {
                      setActiveClaim(nextClaim);
                      setReviewNotes('');
                      setEvidenceError(null);
                    }}
                  >
                    <span>Next item</span>
                    <ChevronRight className="h-3.5 w-3.5" aria-hidden="true" />
                  </Button>
                )}
              </CardHeader>

              <CardContent className="flex-1 space-y-6">
                <dl className="grid grid-cols-1 gap-4 rounded-xl bg-slate-50 p-4 text-sm sm:grid-cols-2">
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Claimant phone</dt>
                    <dd className="mt-0.5 font-mono text-slate-900">
                      {activeClaim.claimantPhoneNumber}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Current stage</dt>
                    <dd className="mt-0.5 font-semibold text-maroon-800">
                      {formatEnumLabel(activeClaim.status)}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Resubmissions</dt>
                    <dd className="mt-0.5 text-slate-900">{activeClaim.resubmissionCount}</dd>
                  </div>
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Record version</dt>
                    <dd className="mt-0.5 font-mono text-xs text-slate-700">
                      v{activeClaim.version}
                    </dd>
                  </div>
                  <div className="sm:col-span-2">
                    <dt className="text-xs font-medium text-slate-500">Relationship description</dt>
                    <dd className="mt-0.5 text-slate-800">
                      {activeClaim.relationshipDescription || 'Unavailable'}
                    </dd>
                  </div>
                  {activeClaim.correctionRequestNotes && (
                    <div className="sm:col-span-2">
                      <dt className="text-xs font-medium text-amber-800">Correction request</dt>
                      <dd className="mt-0.5 whitespace-pre-wrap break-words text-amber-950">
                        {activeClaim.correctionRequestNotes}
                      </dd>
                    </div>
                  )}
                </dl>

                {hasRole(Role.SUPER_ADMIN) && accessToken && user?.id && (
                  <ClaimDisputesPanel
                    key={activeClaim.id}
                    claimId={activeClaim.id}
                    token={accessToken}
                    accountId={user.id}
                    onResolved={() => {
                      void loadClaims();
                    }}
                  />
                )}

                <div>
                  <h3 className="mb-2 text-xs font-bold uppercase tracking-wider text-slate-500">
                    Evidence attachments
                  </h3>
                  {!activeClaim.evidenceAttachments ||
                  activeClaim.evidenceAttachments.length === 0 ? (
                    <p className="text-xs text-slate-500">No documents attached or restricted.</p>
                  ) : (
                    <div className="space-y-2">
                      {activeClaim.evidenceAttachments.map((ev) => (
                        <div
                          key={ev.id}
                          className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs"
                        >
                          <div>
                            <span className="font-semibold text-slate-800">{ev.documentType}</span>
                            {ev.description && (
                              <span className="ml-2 text-slate-500">— {ev.description}</span>
                            )}
                          </div>
                          {ev.mediaAssetId && (
                            <Button
                              size="sm"
                              variant="outline"
                              onClick={() => void downloadEvidence(ev.mediaAssetId)}
                              disabled={downloadingAsset !== null}
                            >
                              {downloadingAsset === ev.mediaAssetId
                                ? 'Downloading...'
                                : 'Download evidence'}
                            </Button>
                          )}
                        </div>
                      ))}
                    </div>
                  )}
                </div>

                {evidenceError && <Alert variant="error">{evidenceError}</Alert>}
              </CardContent>

              {/* Anchored decision footer */}
              <div className="sticky bottom-0 space-y-3 border-t border-slate-200 bg-slate-50 p-5">
                <div className="space-y-1.5">
                  <label
                    htmlFor="claim-review-notes"
                    className="block text-xs font-semibold text-slate-700"
                  >
                    Reviewer notes
                  </label>
                  <Textarea
                    id="claim-review-notes"
                    value={reviewNotes}
                    onChange={(e) => setReviewNotes(e.target.value)}
                    placeholder="State the reason for verification, correction, or rejection..."
                    className="bg-white text-sm"
                    rows={2}
                  />
                </div>

                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div className="flex flex-wrap gap-2">
                    {activeClaim.status === 'PENDING_TIER1' && (
                      <>
                        <Button
                          variant="primary"
                          size="sm"
                          onClick={() => void handleTier1('VOUCHED')}
                          disabled={actionLoading}
                        >
                          Vouch (first review)
                        </Button>
                        <Button
                          variant="secondary"
                          size="sm"
                          onClick={() => void handleTier1('CORRECTION_REQUESTED')}
                          disabled={actionLoading}
                        >
                          Request correction
                        </Button>
                        <Button
                          variant="danger"
                          size="sm"
                          onClick={() => void handleTier1('REJECTED')}
                          disabled={actionLoading}
                        >
                          Reject
                        </Button>
                      </>
                    )}

                    {activeClaim.status === 'PENDING_TIER2' && (
                      <>
                        <Button
                          variant="primary"
                          size="sm"
                          onClick={() => void handleTier2('APPROVED')}
                          disabled={actionLoading}
                        >
                          Approve and link (final approval)
                        </Button>
                        <Button
                          variant="secondary"
                          size="sm"
                          onClick={() => void handleTier2('CORRECTION_REQUESTED')}
                          disabled={actionLoading}
                        >
                          Request correction
                        </Button>
                        <Button
                          variant="danger"
                          size="sm"
                          onClick={() => void handleTier2('REJECTED')}
                          disabled={actionLoading}
                        >
                          Reject
                        </Button>
                      </>
                    )}

                    {activeClaim.status !== 'PENDING_TIER1' &&
                      activeClaim.status !== 'PENDING_TIER2' && (
                        <p className="text-xs text-slate-600">
                          No decision buttons are available for status{' '}
                          <strong>{formatEnumLabel(activeClaim.status)}</strong>.
                        </p>
                      )}
                  </div>
                </div>
              </div>
            </Card>
          ) : (
            <EmptyState
              icon={UserCheck}
              title="Select a claim to review"
              description="Choose an item from the queue to inspect claimant details, evidence, and decision controls."
            />
          )}
        </div>
      )}
    </PageContainer>
  );
}
