'use client';

import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { ChevronRight, RefreshCw, UserCheck } from 'lucide-react';
import { useAsk } from '../../components/confirm';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { useReveal } from '../../components/useReveal';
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
  IdWithCopy,
  PageContainer,
  PageHeader,
  Skeleton,
  Textarea,
} from '../../components/ui';
import { AloneDecisions } from '../../components/join-review/AloneDecisions';
import { FamilyCodeGate } from '../../components/join-review/FamilyCodeGate';
import { FamilyCodeWaiting } from '../../components/join-review/FamilyCodeWaiting';
import { ALONE_EXPLANATION } from '../../lib/join-review';
import ClaimDisputesPanel from './claim-disputes-panel';
import { canViewClaimDisputes } from '../../lib/family-admin';
import { nameMatches } from '../../lib/queue-search';
import { Monogram } from '../../components/Monogram';
import { ClaimDetailDto, ClaimReviewBlock, ErrorCode } from '@kashyap/contracts';

const STATUS_FILTERS = [
  { id: 'ALL', label: 'All' },
  { id: 'PENDING_TIER1', label: 'First review' },
  { id: 'PENDING_TIER2', label: 'Final approval' },
  { id: 'APPROVED', label: 'Approved' },
  { id: 'DISPUTED', label: 'Disputed' },
  { id: 'CORRECTION_REQUESTED', label: 'Correction requested' },
  { id: 'RESUBMITTED', label: 'Sent again' },
  { id: 'REJECTED', label: 'Rejected' },
];

const STATUS_LABELS: Record<string, string> = {
  PENDING_TIER1: 'Waiting for first review',
  PENDING_TIER2: 'Waiting for final approval',
  RESUBMITTED: 'Sent again, waiting for first review',
};
const statusLabel = (status: string) => STATUS_LABELS[status] ?? formatEnumLabel(status);

const BLOCKED: Record<ClaimReviewBlock, string> = {
  OWN_CLAIM: 'This is your own claim, so someone else has to decide it.',
  CLOSE_FAMILY: 'This claim is about your close family, so another administrator has to decide it.',
  FIRST_REVIEWER: 'You gave the first approval. A different Super Admin has to give the final approval.',
  SUPER_ADMIN_ONLY: 'The final approval can only be given by a Super Admin.',
  OTHER_BRANCH: 'This claim belongs to a branch you do not look after.',
};

function reviewError(error: unknown): string {
  const code = error instanceof ApiError ? error.code : undefined;
  if (code === ErrorCode.SEPARATION_OF_DUTIES_VIOLATION) return BLOCKED.FIRST_REVIEWER;
  if (code === ErrorCode.SELF_VERIFICATION_PROHIBITED) return 'You cannot decide this claim: it is your own, or it is about your close family.';
  if (code === ErrorCode.INVALID_CLAIM_STATE) return 'This claim has already moved on. Press Refresh to see where it stands.';
  if (code === ErrorCode.BRANCH_MISMATCH) return BLOCKED.OTHER_BRANCH;
  if (code === ErrorCode.FORBIDDEN) return 'Your account is not allowed to do this step.';
  return 'That did not save. Press Refresh and try again.';
}

/** The family members the person typed; older records may hold objects. */
function typedMembers(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return value.map((item) => (typeof item === 'string' ? item : (item as { name?: string })?.name ?? '')).filter(Boolean);
}

const askedBy = (claim: ClaimDetailDto) => claim.claimantName || 'Name not given';

export default function ClaimsAdminPage() {
  const { accessToken, user, isLoading, familyAccess } = useAuth();
  const ask = useAsk();
  const scope = JSON.stringify([user?.id, accessToken, isLoading]);
  const scopeRef = useRef(scope);
  scopeRef.current = scope;
  const downloadBusy = useRef<object | null>(null);
  const loadVersion = useRef(0);
  const [loadedScope, setLoadedScope] = useState('');
  const [claims, setClaims] = useState<ClaimDetailDto[]>([]);
  const [aloneClaims, setAloneClaims] = useState<string[]>([]);
  const [search, setSearch] = useState('');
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
    let live = true;
    setAloneClaims([]);
    if (accessToken && familyAccess.family && !isLoading) {
      ApiClient.json<Array<{ id: string; alone?: boolean }>>(`/claims/to-decide?familyId=${encodeURIComponent(familyAccess.family.familyId)}`, accessToken)
        .then(items => { if (live) setAloneClaims(items.filter(item => item.alone === true).map(item => item.id)); }).catch(() => {});
    }
    return () => { live = false; };
  }, [scope, familyAccess.family?.familyId, isLoading]);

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
        if (!Array.isArray(data)) {
          setLoadError('The server sent an unexpected answer. Please try again.');
          return;
        }
        setClaims(data);
        setLoadedScope(scope);
      }
    } catch {
      if (requestVersion === loadVersion.current && scopeRef.current === scope) {
        setLoadError('Claim action unavailable; reload to retry.');
      }
    } finally {
      if (requestVersion === loadVersion.current && scopeRef.current === scope) setLoading(false);
    }
  }

  /** Rejecting and linking are asked about first, naming the people. */
  async function confirmed(decision: string): Promise<boolean> {
    if (!activeClaim || (decision !== 'REJECTED' && decision !== 'APPROVED')) return true;
    const who = askedBy(activeClaim);
    const record = activeClaim.targetPerson.primaryNameEnglish || activeClaim.targetPerson.primaryNameNepali;
    const answer = await ask(decision === 'REJECTED'
      ? {
          title: `Reject the request from ${who}?`,
          message: `Their account will not be linked to the family record of ${record}.`,
          confirmLabel: 'Yes, reject',
          danger: true,
        }
      : {
          title: `Link ${who} to ${record}?`,
          message: `The account of ${who} becomes ${record} in the family tree, and can see what ${record}'s relatives see. Check the place carefully before confirming.`,
          confirmLabel: 'Yes, link them',
        });
    return answer !== null;
  }

  async function handleTier1(decision: 'VOUCHED' | 'REJECTED' | 'CORRECTION_REQUESTED') {
    if (scopeRef.current !== scope || !activeClaim || !accessToken) return;
    if (!(await confirmed(decision))) return;
    setActionLoading(true);
    setMessage(null);
    try {
      await ApiClient.tier1Review(accessToken, activeClaim.id, { decision, notes: reviewNotes });
      if (scopeRef.current !== scope) return;
      setMessage({ type: 'success', text: `First review recorded: ${formatEnumLabel(decision)}` });
      setReviewNotes('');
      await loadClaims();
    } catch (error) {
      if (scopeRef.current !== scope) return;
      setMessage({ type: 'error', text: reviewError(error) });
    } finally {
      if (scopeRef.current === scope) setActionLoading(false);
    }
  }

  async function handleTier2(decision: 'APPROVED' | 'REJECTED' | 'CORRECTION_REQUESTED') {
    if (scopeRef.current !== scope || !activeClaim || !accessToken) return;
    if (!(await confirmed(decision))) return;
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
    } catch (error) {
      if (scopeRef.current !== scope) return;
      setMessage({ type: 'error', text: reviewError(error) });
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

  // What still needs an answer comes first, the longest wait at the top.
  const isWaiting = (status: string) => ['PENDING_TIER1', 'RESUBMITTED', 'PENDING_TIER2', 'DISPUTED'].includes(status);
  const listedClaims = loadedScope === scope
    ? [...claims].sort((a, b) => Number(isWaiting(b.status)) - Number(isWaiting(a.status))
        || (isWaiting(a.status) ? +new Date(a.createdAt) - +new Date(b.createdAt) : 0))
    : [];
  const visibleClaims = listedClaims.filter((c) =>
    nameMatches(search, [askedBy(c), c.targetPerson.primaryNameNepali, c.targetPerson.primaryNameEnglish]),
  );
  const waitingCount = visibleClaims.filter((c) => isWaiting(c.status)).length;
  const detailsRef = useReveal(activeClaim?.id);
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
        description="Review people asking to join and decisions you can still undo."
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

      {accessToken && familyAccess.status === 'ready' && familyAccess.family && <div className="space-y-8">
        <FamilyCodeGate>{token => <FamilyCodeWaiting key={`${token}:${familyAccess.family!.familyId}`} token={token} familyId={familyAccess.family!.familyId}/>}</FamilyCodeGate>
      </div>}

      {/* Status Filter Bar */}
      <div className="flex flex-wrap gap-2 border-b border-[#EDE3CF] pb-4">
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

      <div className="max-w-sm">
        <Input
          type="search"
          aria-label="Search by name"
          placeholder="Search by name"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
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
      ) : listedClaims.length === 0 ? (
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
              <CardTitle className="text-sm">{waitingCount} waiting · {visibleClaims.length} listed</CardTitle>
            </CardHeader>
            <div className="max-h-[68vh] divide-y divide-slate-100 overflow-y-auto">
              {visibleClaims.length === 0 && (
                <p role="status" className="p-4 text-sm text-slate-600">
                  Nobody in this list matches “{search.trim()}”.
                </p>
              )}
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
                        ? 'bg-[#F9ECED] ring-1 ring-inset ring-[#E7C2C8]'
                        : 'hover:bg-[#FAF8F5]'
                    }`}
                  >
                    <div className="flex flex-wrap items-start justify-between gap-2.5">
                      <Monogram
                        name={claim.targetPerson.primaryNameEnglish || claim.targetPerson.primaryNameNepali}
                        seed={claim.id}
                        size="sm"
                      />
                      <div className="min-w-0 flex-1">
                        <p lang="ne" className="break-words text-sm font-semibold text-[#1F1A17]">
                          {claim.targetPerson.primaryNameNepali}
                        </p>
                        <p className="break-words text-xs text-[#574D44]">
                          {claim.targetPerson.primaryNameEnglish || 'No English name'}
                        </p>
                      </div>
                      <Badge variant={badgeVariant(claim.status)}>
                        {statusLabel(claim.status)}
                      </Badge>
                    </div>
                    <div className="mt-2 flex flex-wrap items-center justify-between gap-2 text-xs text-[#6B5F54]">
                      <span className="min-w-0 break-words">Asked by {askedBy(claim)}</span>
                      <span className="shrink-0">{formatDateOnly(claim.createdAt)}</span>
                    </div>
                  </button>
                );
              })}
            </div>
          </Card>

          {/* Right review workspace */}
          {activeClaim ? (
            <div ref={detailsRef} className="min-w-0 scroll-mt-20">
            <Card className="flex flex-col overflow-hidden">
              <CardHeader className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                <div className="min-w-0 space-y-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h2 id="claim-review-title" className="break-words text-lg font-bold text-slate-900">
                      <span lang="ne">{activeClaim.targetPerson.primaryNameNepali}</span>
                    </h2>
                    <Badge variant={badgeVariant(activeClaim.status)}>
                      {statusLabel(activeClaim.status)}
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
                    <dt className="text-xs font-medium text-slate-500">Who is asking</dt>
                    <dd className="mt-0.5 font-semibold text-slate-900">
                      {activeClaim.claimantName || 'Name not given'}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Asked on</dt>
                    <dd className="mt-0.5 text-slate-900">{formatDateOnly(activeClaim.createdAt)}</dd>
                  </div>
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Current stage</dt>
                    <dd className="mt-0.5 font-semibold text-maroon-800">
                      {statusLabel(activeClaim.status)}
                    </dd>
                  </div>
                  {activeClaim.resubmissionCount > 0 && (
                    <div>
                      <dt className="text-xs font-medium text-slate-500">Times sent again</dt>
                      <dd className="mt-0.5 text-slate-900">{activeClaim.resubmissionCount}</dd>
                    </div>
                  )}
                  <div className="sm:col-span-2">
                    <dt className="text-xs font-medium text-slate-500">Relationship description</dt>
                    <dd className="mt-0.5 text-slate-800">
                      {activeClaim.relationshipDescription || 'Unavailable'}
                    </dd>
                  </div>
                  <div className="sm:col-span-2">
                    <dt className="text-xs font-medium text-slate-500">Family members they typed</dt>
                    <dd className="mt-0.5 break-words text-slate-800">
                      {typedMembers(activeClaim.knownFamilyMembers).join(', ') || 'None typed'}
                    </dd>
                  </div>
                  {activeClaim.tier1ReviewedAt && (
                    <div className="sm:col-span-2">
                      <dt className="text-xs font-medium text-slate-500">
                        First review by {activeClaim.tier1ReviewerName || 'another administrator'},{' '}
                        {formatDateOnly(activeClaim.tier1ReviewedAt)}
                      </dt>
                      <dd className="mt-0.5 whitespace-pre-wrap break-words text-slate-800">
                        {activeClaim.tier1Notes || 'No note was written'}
                      </dd>
                    </div>
                  )}
                  {activeClaim.correctionRequestNotes && (
                    <div className="sm:col-span-2">
                      <dt className="text-xs font-medium text-amber-800">Correction request</dt>
                      <dd className="mt-0.5 whitespace-pre-wrap break-words text-amber-950">
                        {activeClaim.correctionRequestNotes}
                      </dd>
                    </div>
                  )}
                </dl>

                {canViewClaimDisputes(user?.roles ?? [], familyAccess) && accessToken && user?.id && (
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
                          <div className="min-w-0 break-words">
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
              <div className="space-y-3 border-t border-slate-200 bg-slate-50 p-4 sm:p-5 lg:sticky lg:bottom-0">
                {aloneClaims.includes(activeClaim.id) && <Alert variant="info">{ALONE_EXPLANATION}</Alert>}
                {activeClaim.reviewBlock ? (
                  <Alert variant="info">{BLOCKED[activeClaim.reviewBlock]}</Alert>
                ) : (<>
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
                    {(activeClaim.status === 'PENDING_TIER1' || activeClaim.status === 'RESUBMITTED') && (
                      <>
                        <Button
                          variant="primary"
                          size="sm"
                          onClick={() => void (aloneClaims.includes(activeClaim.id) ? handleTier2('APPROVED') : handleTier1('VOUCHED'))}
                          disabled={actionLoading}
                        >
                          {aloneClaims.includes(activeClaim.id) ? 'Yes, confirm now' : 'Approve first review'}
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
                          Reject claim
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
                          Approve and link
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
                          Reject claim
                        </Button>
                      </>
                    )}

                    {activeClaim.status !== 'PENDING_TIER1' &&
                      activeClaim.status !== 'RESUBMITTED' &&
                      activeClaim.status !== 'PENDING_TIER2' && (
                        <p className="text-xs text-slate-600">
                          No decision buttons are available for status{' '}
                          <strong>{statusLabel(activeClaim.status)}</strong>.
                        </p>
                      )}
                  </div>
                </div>
                </>)}
              </div>
            </Card>
            </div>
          ) : (
            <EmptyState
              icon={UserCheck}
              title="Select a claim to review"
              description="Choose an item from the queue to inspect claimant details, evidence, and decision controls."
            />
          )}
        </div>
      )}
      {accessToken && familyAccess.status === 'ready' && familyAccess.family && (
        <AloneDecisions key={`${accessToken}:${familyAccess.family.familyId}`} token={accessToken} familyId={familyAccess.family.familyId}/>
      )}
    </PageContainer>
  );
}
