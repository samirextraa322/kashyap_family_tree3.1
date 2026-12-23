'use client';

import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { RefreshCw, X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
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
import ClaimDisputesPanel from './claim-disputes-panel';
import { ClaimDetailDto, Role } from '@kashyap/contracts';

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
  }, [accessToken, selectedStatus, isLoading]);

  async function loadClaims() {
    if (scopeRef.current !== scope || !accessToken || isLoading) return;
    const requestVersion = ++loadVersion.current;
    downloadBusy.current = null;
    setClaims([]);
    setLoadedScope('');
    setActiveClaim(null);
    setReviewNotes('');
    setEvidenceError(null);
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
      }
    } catch {
      if (requestVersion === loadVersion.current && scopeRef.current === scope) {
        setMessage({ type: 'error', text: 'Claim action unavailable; reload to retry.' });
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
      setMessage({ type: 'success', text: `Tier 1 review recorded: ${formatEnumLabel(decision)}` });
      setActiveClaim(null);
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
        text: `Tier 2 adjudication recorded: ${formatEnumLabel(decision)}`,
      });
      setActiveClaim(null);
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
  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="Profile Claims Queue"
        description="Two-tier verification: Tier 1 vouching and Tier 2 final approval."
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

      {/* Filter Tabs */}
      <div className="flex flex-wrap gap-2 border-b border-slate-200 pb-3">
        {['ALL', 'PENDING_TIER1', 'PENDING_TIER2', 'APPROVED', 'DISPUTED', 'CORRECTION_REQUESTED'].map(
          (st) => (
            <Button
              key={st}
              size="sm"
              variant={selectedStatus === st ? 'primary' : 'secondary'}
              onClick={() => setSelectedStatus(st)}
            >
              {st === 'ALL' ? 'All' : formatEnumLabel(st)}
            </Button>
          ),
        )}
      </div>

      {/* Claims Table */}
      <TableWrapper>
        <Table>
          <TableHead>
            <TableRow>
              <TableHeaderCell>Target Person</TableHeaderCell>
              <TableHeaderCell>Claimant</TableHeaderCell>
              <TableHeaderCell>Relationship</TableHeaderCell>
              <TableHeaderCell>Status</TableHeaderCell>
              <TableHeaderCell>Actions</TableHeaderCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {loading ? (
              <TableRow>
                <TableCell colSpan={5} className="py-8 text-center text-slate-500">
                  Loading claims...
                </TableCell>
              </TableRow>
            ) : loadedScope !== scope ? (
              <TableRow>
                <TableCell colSpan={5} className="py-8 text-center text-red-700" role="alert">
                  Claims unavailable; refresh to retry.
                </TableCell>
              </TableRow>
            ) : visibleClaims.length === 0 ? (
              <TableRow>
                <TableCell colSpan={5} className="py-8 text-center text-slate-500">
                  No claims found in this state.
                </TableCell>
              </TableRow>
            ) : (
              visibleClaims.map((claim) => (
                <TableRow key={claim.id}>
                  <TableCell>
                    <div lang="ne" className="font-medium text-slate-900">
                      {claim.targetPerson.primaryNameNepali}
                    </div>
                    <div className="text-xs text-slate-500">
                      {claim.targetPerson.primaryNameEnglish} · {claim.targetPerson.branchName}
                    </div>
                  </TableCell>
                  <TableCell className="font-mono text-xs text-slate-600">
                    {claim.claimantPhoneNumber}
                  </TableCell>
                  <TableCell className="max-w-xs truncate text-xs text-slate-600">
                    {claim.relationshipDescription || 'Family relationship'}
                  </TableCell>
                  <TableCell>
                    <Badge
                      variant={
                        claim.status === 'APPROVED'
                          ? 'success'
                          : claim.status === 'DISPUTED'
                          ? 'danger'
                          : claim.status === 'PENDING_TIER2'
                          ? 'info'
                          : 'warning'
                      }
                    >
                      {formatEnumLabel(claim.status)}
                    </Badge>
                  </TableCell>
                  <TableCell>
                    <Button
                      size="sm"
                      variant="outline"
                      onClick={() => {
                        if (scopeRef.current === scope) setActiveClaim(claim);
                      }}
                    >
                      Review
                    </Button>
                  </TableCell>
                </TableRow>
              ))
            )}
          </TableBody>
        </Table>
      </TableWrapper>

      {/* Review Modal */}
      {activeClaim && loadedScope === scope && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div
            role="dialog"
            aria-modal="true"
            aria-labelledby="claim-review-title"
            className="max-h-[90dvh] w-full max-w-2xl space-y-6 overflow-y-auto rounded-2xl border border-slate-200 bg-white p-6 shadow-xl"
          >
            <div className="flex items-start justify-between border-b border-slate-100 pb-4">
              <div>
                <h3 id="claim-review-title" className="text-lg font-bold text-slate-900">
                  Claim Review
                </h3>
                <p className="font-mono text-xs text-slate-500">ID: {activeClaim.id}</p>
              </div>
              <button
                type="button"
                aria-label="Close"
                onClick={() => setActiveClaim(null)}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
              >
                <X className="h-5 w-5" aria-hidden="true" />
              </button>
            </div>

            <div className="grid grid-cols-1 gap-4 rounded-xl bg-slate-50 p-4 text-xs sm:grid-cols-2">
              <div>
                <span className="block text-slate-500">Target person</span>
                <span className="text-sm font-semibold text-slate-900">
                  <span lang="ne">{activeClaim.targetPerson.primaryNameNepali}</span> (
                  {activeClaim.targetPerson.primaryNameEnglish})
                </span>
              </div>
              <div>
                <span className="block text-slate-500">Branch</span>
                <span className="font-semibold text-slate-800">
                  {activeClaim.targetPerson.branchName}
                </span>
              </div>
              <div>
                <span className="block text-slate-500">Claimant phone</span>
                <span className="font-mono text-slate-800">{activeClaim.claimantPhoneNumber}</span>
              </div>
              <div>
                <span className="block text-slate-500">Current status</span>
                <span className="font-bold text-maroon-700">
                  {formatEnumLabel(activeClaim.status)}
                </span>
              </div>
              <div>
                <span className="block text-slate-500">Version</span>
                <span>{activeClaim.version}</span>
              </div>
              <div>
                <span className="block text-slate-500">Resubmissions</span>
                <span>{activeClaim.resubmissionCount}</span>
              </div>
              {activeClaim.correctionRequestNotes && (
                <div className="sm:col-span-2">
                  <span className="block text-slate-500">Correction request</span>
                  <p className="whitespace-pre-wrap break-words">
                    {activeClaim.correctionRequestNotes}
                  </p>
                </div>
              )}
              <div className="sm:col-span-2">
                <span className="block text-slate-500">Relationship description</span>
                <span className="text-slate-700">
                  {activeClaim.relationshipDescription || 'Unavailable'}
                </span>
              </div>
            </div>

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

            {/* Evidence Attachments */}
            <div>
              <h4 className="mb-2 text-xs font-bold uppercase tracking-wider text-slate-500">
                Evidence Attachments
              </h4>
              {!activeClaim.evidenceAttachments || activeClaim.evidenceAttachments.length === 0 ? (
                <p className="text-xs italic text-slate-500">
                  No documents attached or restricted.
                </p>
              ) : (
                <div className="space-y-2">
                  {activeClaim.evidenceAttachments.map((ev) => (
                    <div
                      key={ev.id}
                      className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 p-2.5 text-xs"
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

            <div className="space-y-2">
              <label htmlFor="claim-review-notes" className="block text-xs font-medium text-slate-700">
                Reviewer Notes:
              </label>
              <Textarea
                id="claim-review-notes"
                value={reviewNotes}
                onChange={(e) => setReviewNotes(e.target.value)}
                placeholder="State the reason for verification, correction, or rejection..."
                className="text-xs"
                rows={2}
              />
            </div>

            <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-100 pt-4">
              <div className="flex flex-wrap gap-2">
                {activeClaim.status === 'PENDING_TIER1' && (
                  <>
                    <Button
                      variant="primary"
                      size="sm"
                      onClick={() => void handleTier1('VOUCHED')}
                      disabled={actionLoading}
                    >
                      Vouch (Tier 1)
                    </Button>
                    <Button
                      variant="secondary"
                      size="sm"
                      onClick={() => void handleTier1('CORRECTION_REQUESTED')}
                      disabled={actionLoading}
                    >
                      Need Correction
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
                      Approve & Link (Tier 2)
                    </Button>
                    <Button
                      variant="secondary"
                      size="sm"
                      onClick={() => void handleTier2('CORRECTION_REQUESTED')}
                      disabled={actionLoading}
                    >
                      Need Correction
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
              </div>

              <Button variant="ghost" size="sm" onClick={() => setActiveClaim(null)}>
                Close
              </Button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
