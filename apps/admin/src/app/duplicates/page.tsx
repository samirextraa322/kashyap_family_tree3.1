'use client';

import React, { useState, useEffect, useCallback } from 'react';
import { X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  PageHeader,
  Select,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeaderCell,
  TableRow,
  TableWrapper,
  Textarea,
} from '../../components/ui';
import {
  DuplicateCandidateDto,
  DuplicateCandidateStatus,
  DuplicateCompareDto,
} from '@kashyap/contracts';

export default function DuplicatesPage() {
  const { accessToken } = useAuth();
  const token = accessToken;

  const [candidates, setCandidates] = useState<DuplicateCandidateDto[]>([]);
  const [, setTotal] = useState(0);
  const [statusFilter, setStatusFilter] = useState<string>(DuplicateCandidateStatus.DETECTED);
  const [page, setPage] = useState(1);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [activeCandidate, setActiveCandidate] = useState<DuplicateCandidateDto | null>(null);
  const [comparison, setComparison] = useState<DuplicateCompareDto | null>(null);
  const [loadingCompare, setLoadingCompare] = useState(false);

  const [survivingPersonId, setSurvivingPersonId] = useState<string>('');
  const [fieldOverrides, setFieldOverrides] = useState<Record<string, unknown>>({});
  const [justificationReason, setJustificationReason] = useState<string>('');
  const [merging, setMerging] = useState(false);
  const [mergeError, setMergeError] = useState<string | null>(null);

  const [dismissReason] = useState('');
  const [dismissing, setDismissing] = useState(false);

  const fetchCandidates = useCallback(async () => {
    if (!token) return;
    setLoading(true);
    setError(null);
    try {
      const res = await ApiClient.listDuplicateCandidates(
        {
          status: (statusFilter as DuplicateCandidateStatus) || undefined,
          page,
          limit: 15,
        },
        token,
      );
      setCandidates(res.items);
      setTotal(res.total);
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Unable to load duplicate candidates');
    } finally {
      setLoading(false);
    }
  }, [statusFilter, page, token]);

  useEffect(() => {
    void fetchCandidates();
  }, [fetchCandidates]);

  const openCompareModal = async (c: DuplicateCandidateDto) => {
    setActiveCandidate(c);
    setLoadingCompare(true);
    setMergeError(null);
    setSurvivingPersonId(c.personAId);
    setFieldOverrides({});
    setJustificationReason('');

    try {
      const comp = await ApiClient.compareDuplicates(
        c.personAId,
        c.personBId,
        c.id,
        token || undefined,
      );
      setComparison(comp);
    } catch (err: unknown) {
      setMergeError(err instanceof Error ? err.message : 'Unable to load comparison');
    } finally {
      setLoadingCompare(false);
    }
  };

  const handleDismiss = async () => {
    if (!token || !activeCandidate) return;
    setDismissing(true);
    try {
      await ApiClient.resolveCandidate(
        activeCandidate.id,
        {
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: dismissReason || 'Confirmed as not a duplicate by administrator',
        },
        token,
      );
      setActiveCandidate(null);
      setComparison(null);
      void fetchCandidates();
    } catch (err: unknown) {
      alert(`Dismiss failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    } finally {
      setDismissing(false);
    }
  };

  const handleExecuteMerge = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token || !activeCandidate || !comparison) return;
    if (!justificationReason.trim()) {
      setMergeError('Merge justification reason is required.');
      return;
    }

    const absorbedPersonId =
      survivingPersonId === comparison.personA.id ? comparison.personB.id : comparison.personA.id;
    const survivingPerson =
      survivingPersonId === comparison.personA.id ? comparison.personA : comparison.personB;
    const absorbedPerson =
      survivingPersonId === comparison.personA.id ? comparison.personB : comparison.personA;

    setMerging(true);
    setMergeError(null);

    try {
      await ApiClient.mergePersons(
        {
          survivingPersonId,
          mergedPersonId: absorbedPersonId,
          justificationReason: justificationReason.trim(),
          survivingPersonVersion: survivingPerson.version,
          mergedPersonVersion: absorbedPerson.version,
          fieldResolutions: fieldOverrides,
        },
        token,
      );
      setActiveCandidate(null);
      setComparison(null);
      void fetchCandidates();
      alert('Records merged successfully.');
    } catch (err: unknown) {
      setMergeError(err instanceof Error ? err.message : 'Failed to execute merge');
    } finally {
      setMerging(false);
    }
  };

  const bothClaimed = Boolean(comparison?.personA?.isClaimed && comparison?.personB?.isClaimed);

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="Duplicate Resolution & Merge"
        description="Review potential duplicate person records, compare details side by side, and run governed merges."
        actions={
          <Select
            aria-label="Filter duplicate status"
            value={statusFilter}
            onChange={(e) => {
              setStatusFilter(e.target.value);
              setPage(1);
            }}
            className="w-48"
          >
            <option value={DuplicateCandidateStatus.DETECTED}>Pending Review</option>
            <option value={DuplicateCandidateStatus.MERGED}>Merged</option>
            <option value={DuplicateCandidateStatus.NOT_A_DUPLICATE}>Dismissed</option>
          </Select>
        }
      />

      {error && <Alert variant="error">{error}</Alert>}

      <TableWrapper>
        <Table>
          <TableHead>
            <TableRow>
              <TableHeaderCell>Person A</TableHeaderCell>
              <TableHeaderCell>Person B</TableHeaderCell>
              <TableHeaderCell>Score</TableHeaderCell>
              <TableHeaderCell>Reason</TableHeaderCell>
              <TableHeaderCell>Status</TableHeaderCell>
              <TableHeaderCell className="text-right">Action</TableHeaderCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {loading ? (
              <TableRow>
                <TableCell colSpan={6} className="py-8 text-center text-slate-500">
                  Loading duplicates...
                </TableCell>
              </TableRow>
            ) : candidates.length === 0 ? (
              <TableRow>
                <TableCell colSpan={6} className="py-8 text-center text-slate-500">
                  No candidates found.
                </TableCell>
              </TableRow>
            ) : (
              candidates.map((c) => (
                <TableRow key={c.id}>
                  <TableCell>
                    <div lang="ne" className="font-semibold text-slate-900">
                      {c.personA?.primaryNameNepali || c.personAId}
                    </div>
                    <div className="text-xs text-slate-500">
                      {c.personA?.primaryNameEnglish || 'N/A'}
                    </div>
                  </TableCell>
                  <TableCell>
                    <div lang="ne" className="font-semibold text-slate-900">
                      {c.personB?.primaryNameNepali || c.personBId}
                    </div>
                    <div className="text-xs text-slate-500">
                      {c.personB?.primaryNameEnglish || 'N/A'}
                    </div>
                  </TableCell>
                  <TableCell>
                    <Badge
                      variant={
                        c.confidenceScore >= 0.9
                          ? 'danger'
                          : c.confidenceScore >= 0.75
                          ? 'warning'
                          : 'info'
                      }
                    >
                      {Math.round(c.confidenceScore * 100)}%
                    </Badge>
                  </TableCell>
                  <TableCell className="text-xs text-slate-600">
                    {c.detectionSignals?.reasons?.join(', ') || 'Similar name and branch'}
                  </TableCell>
                  <TableCell>
                    <Badge variant="neutral">{formatEnumLabel(c.status)}</Badge>
                  </TableCell>
                  <TableCell className="text-right">
                    <Button size="sm" variant="primary" onClick={() => void openCompareModal(c)}>
                      Compare & Merge
                    </Button>
                  </TableCell>
                </TableRow>
              ))
            )}
          </TableBody>
        </Table>
      </TableWrapper>

      {/* Side-by-Side Comparison & Merge Modal */}
      {activeCandidate && (
        <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-slate-900/60 p-4">
          <div
            role="dialog"
            aria-modal="true"
            aria-label="Duplicate Comparison & Governed Merge"
            className="my-8 max-h-[90vh] w-full max-w-4xl overflow-y-auto rounded-2xl border border-slate-200 bg-white p-6 shadow-2xl"
          >
            <div className="mb-4 flex items-center justify-between border-b border-slate-100 pb-3">
              <div>
                <h3 className="text-lg font-bold text-slate-900">
                  Duplicate Comparison & Governed Merge
                </h3>
                <p className="text-xs text-slate-500">
                  Similarity score:{' '}
                  <strong>{Math.round(activeCandidate.confidenceScore * 100)}%</strong> ·{' '}
                  {activeCandidate.detectionSignals?.reasons?.join(', ') || 'Possible duplicate'}
                </p>
              </div>
              <button
                type="button"
                aria-label="Close"
                onClick={() => {
                  setActiveCandidate(null);
                  setComparison(null);
                }}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
              >
                <X className="h-5 w-5" aria-hidden="true" />
              </button>
            </div>

            {loadingCompare ? (
              <div className="py-12 text-center text-sm text-slate-500">
                Loading comparison data...
              </div>
            ) : comparison ? (
              <div className="space-y-6">
                {bothClaimed && (
                  <Alert variant="error" title="Merge blocked">
                    Both profiles are claimed by separate user accounts. For identity safety, two
                    claimed profiles cannot be merged directly (CANNOT_MERGE_CLAIMED_PERSONS).
                  </Alert>
                )}

                {mergeError && <Alert variant="error">{mergeError}</Alert>}

                {/* Primary Surviving Record Selector */}
                <div className="rounded-xl border border-amber-200 bg-amber-50 p-4">
                  <p className="mb-2 text-xs font-bold text-amber-900">
                    Select Primary Surviving Person:
                  </p>
                  <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                    <label
                      className={`flex cursor-pointer items-center gap-3 rounded-lg border-2 bg-white p-3 ${
                        survivingPersonId === comparison.personA.id
                          ? 'border-maroon-600 bg-maroon-50/40'
                          : 'border-slate-200'
                      }`}
                    >
                      <input
                        type="radio"
                        name="surviving"
                        value={comparison.personA.id}
                        checked={survivingPersonId === comparison.personA.id}
                        onChange={() => setSurvivingPersonId(comparison.personA.id)}
                      />
                      <div className="min-w-0">
                        <p className="text-xs font-bold text-slate-900">
                          <span lang="ne">{comparison.personA.primaryNameNepali}</span> (Person A)
                        </p>
                        <p className="truncate font-mono text-[11px] text-slate-500">
                          {comparison.personA.id}
                        </p>
                      </div>
                    </label>

                    <label
                      className={`flex cursor-pointer items-center gap-3 rounded-lg border-2 bg-white p-3 ${
                        survivingPersonId === comparison.personB.id
                          ? 'border-maroon-600 bg-maroon-50/40'
                          : 'border-slate-200'
                      }`}
                    >
                      <input
                        type="radio"
                        name="surviving"
                        value={comparison.personB.id}
                        checked={survivingPersonId === comparison.personB.id}
                        onChange={() => setSurvivingPersonId(comparison.personB.id)}
                      />
                      <div className="min-w-0">
                        <p className="text-xs font-bold text-slate-900">
                          <span lang="ne">{comparison.personB.primaryNameNepali}</span> (Person B)
                        </p>
                        <p className="truncate font-mono text-[11px] text-slate-500">
                          {comparison.personB.id}
                        </p>
                      </div>
                    </label>
                  </div>
                </div>

                {/* Side-by-Side Table */}
                <TableWrapper>
                  <Table className="text-xs">
                    <TableHead>
                      <TableRow>
                        <TableHeaderCell className="w-1/4">Field</TableHeaderCell>
                        <TableHeaderCell className="w-3/8">Person A</TableHeaderCell>
                        <TableHeaderCell className="w-3/8">Person B</TableHeaderCell>
                      </TableRow>
                    </TableHead>
                    <TableBody>
                      <TableRow>
                        <TableCell className="font-semibold text-slate-500">Name in Nepali</TableCell>
                        <TableCell lang="ne" className="font-semibold text-slate-900">
                          {comparison.personA.primaryNameNepali}
                        </TableCell>
                        <TableCell lang="ne" className="font-semibold text-slate-900">
                          {comparison.personB.primaryNameNepali}
                        </TableCell>
                      </TableRow>
                      <TableRow>
                        <TableCell className="font-semibold text-slate-500">Name in English</TableCell>
                        <TableCell>{comparison.personA.primaryNameEnglish || '—'}</TableCell>
                        <TableCell>{comparison.personB.primaryNameEnglish || '—'}</TableCell>
                      </TableRow>
                      <TableRow>
                        <TableCell className="font-semibold text-slate-500">Branch</TableCell>
                        <TableCell>{comparison.personA.branchName || '—'}</TableCell>
                        <TableCell>{comparison.personB.branchName || '—'}</TableCell>
                      </TableRow>
                      <TableRow>
                        <TableCell className="font-semibold text-slate-500">Generation</TableCell>
                        <TableCell>
                          {comparison.personA.generation ? `G${comparison.personA.generation}` : '—'}
                        </TableCell>
                        <TableCell>
                          {comparison.personB.generation ? `G${comparison.personB.generation}` : '—'}
                        </TableCell>
                      </TableRow>
                      <TableRow>
                        <TableCell className="font-semibold text-slate-500">Date of birth (BS)</TableCell>
                        <TableCell>{comparison.personA.birthDateBs || '—'}</TableCell>
                        <TableCell>{comparison.personB.birthDateBs || '—'}</TableCell>
                      </TableRow>
                      <TableRow>
                        <TableCell className="font-semibold text-slate-500">Account claimed</TableCell>
                        <TableCell>
                          {comparison.personA.isClaimed ? (
                            <Badge variant="warning">Claimed</Badge>
                          ) : (
                            <span className="text-slate-500">Unclaimed</span>
                          )}
                        </TableCell>
                        <TableCell>
                          {comparison.personB.isClaimed ? (
                            <Badge variant="warning">Claimed</Badge>
                          ) : (
                            <span className="text-slate-500">Unclaimed</span>
                          )}
                        </TableCell>
                      </TableRow>
                    </TableBody>
                  </Table>
                </TableWrapper>

                <form onSubmit={handleExecuteMerge} className="space-y-4">
                  <div className="space-y-1.5">
                    <label
                      htmlFor="merge-justification"
                      className="block text-xs font-bold text-slate-800"
                    >
                      Merge Justification <span className="text-red-700">*</span>
                    </label>
                    <Textarea
                      id="merge-justification"
                      required
                      rows={2}
                      placeholder="Explain why these two records represent the same person..."
                      value={justificationReason}
                      onChange={(e) => setJustificationReason(e.target.value)}
                      className="text-xs"
                    />
                  </div>

                  <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-100 pt-4">
                    <Button
                      type="button"
                      variant="secondary"
                      size="sm"
                      onClick={() => void handleDismiss()}
                      disabled={dismissing}
                    >
                      Dismiss Candidate
                    </Button>

                    <div className="flex flex-wrap gap-2">
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        onClick={() => {
                          setActiveCandidate(null);
                          setComparison(null);
                        }}
                      >
                        Close
                      </Button>
                      <Button
                        type="submit"
                        variant="primary"
                        size="sm"
                        disabled={merging || bothClaimed}
                      >
                        {merging ? 'Merging...' : 'Execute Merge'}
                      </Button>
                    </div>
                  </div>
                </form>
              </div>
            ) : null}
          </div>
        </div>
      )}
    </div>
  );
}
