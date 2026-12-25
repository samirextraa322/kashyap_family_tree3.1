'use client';

import React, { useState, useEffect, useCallback, useRef } from 'react';
import Link from 'next/link';
import { ChevronRight, Copy, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel, formatGeneration } from '../../lib/format';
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
  Select,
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
import {
  DuplicateCandidateDto,
  DuplicateCandidateStatus,
  DuplicateCompareDto,
} from '@kashyap/contracts';
import { useAsk } from '../../components/confirm';
import { useReveal } from '../../components/useReveal';

const names = (links: Array<{ person?: { primaryNameNepali?: string; primaryNameEnglish?: string } }> | undefined) =>
  (links ?? []).map((link) => link.person?.primaryNameNepali || link.person?.primaryNameEnglish || 'Private relative').join(', ') ||
  'None recorded';

type MatchStrength = 'strong' | 'possible' | 'weak';

function matchStrength(c: DuplicateCandidateDto): MatchStrength {
  const sig = c.detectionSignals;
  const nameSim = sig?.nameSimilarity ?? sig?.givenSimilarity ?? 0;
  const sharedParents = sig?.sharedParentsCount ?? 0;
  const birthDiff = sig?.birthYearDiff;
  if (c.confidenceScore >= 0.85 && (nameSim >= 0.6 || sharedParents > 0)) return 'strong';
  if (
    c.confidenceScore < 0.7 ||
    (nameSim < 0.4 && sharedParents === 0 && (birthDiff === undefined || birthDiff > 2))
  ) {
    return 'weak';
  }
  return 'possible';
}

function matchReasons(c: DuplicateCandidateDto): string[] {
  const sig = c.detectionSignals;
  const reasons: string[] = [];
  const nameSim = sig?.nameSimilarity ?? sig?.givenSimilarity;
  if (typeof nameSim === 'number') {
    if (nameSim >= 0.9) reasons.push('Same name');
    else if (nameSim >= 0.6) reasons.push('Similar name');
    else if (nameSim < 0.4) reasons.push('Names look different');
  }
  if ((sig?.sharedParentsCount ?? 0) > 0) {
    reasons.push(
      sig!.sharedParentsCount === 1 ? 'Same parent' : 'Same parents',
    );
  }
  if (sig?.birthYearDiff === 0) reasons.push('Same birth year');
  else if (typeof sig?.birthYearDiff === 'number' && sig.birthYearDiff <= 2) {
    reasons.push('Close birth year');
  } else if (typeof sig?.birthYearDiff === 'number' && sig.birthYearDiff > 10) {
    reasons.push('Birth years far apart');
  }
  if (sig?.sameBranch) reasons.push('Same branch');
  if (sig?.sexMismatch) reasons.push('Recorded gender differs');
  return reasons.length > 0 ? reasons : ['Check details side by side'];
}

const STRENGTH_LABEL: Record<MatchStrength, { label: string; variant: 'danger' | 'warning' | 'neutral' }> = {
  strong: { label: 'Strong match', variant: 'danger' },
  possible: { label: 'Possible match', variant: 'warning' },
  weak: { label: 'Weak match', variant: 'neutral' },
};

export default function DuplicatesPage() {
  const { accessToken, user } = useAuth();
  const token = accessToken;
  // A background session refresh replaces the token. Read the newest one when needed, but do not reload:
  // that would throw away what the reviewer has open.
  const tokenRef = useRef(token);
  tokenRef.current = token;

  const [candidates, setCandidates] = useState<DuplicateCandidateDto[]>([]);
  const [, setTotal] = useState(0);
  const [statusFilter, setStatusFilter] = useState<string>(DuplicateCandidateStatus.DETECTED);
  const [page, setPage] = useState(1);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const [activeCandidate, setActiveCandidate] = useState<DuplicateCandidateDto | null>(null);
  const [comparison, setComparison] = useState<DuplicateCompareDto | null>(null);
  const [loadingCompare, setLoadingCompare] = useState(false);

  const [survivingPersonId, setSurvivingPersonId] = useState<string>('');
  const [fieldOverrides, setFieldOverrides] = useState<Record<string, unknown>>({});
  const [justificationReason, setJustificationReason] = useState<string>('');
  const [merging, setMerging] = useState(false);
  const [mergeError, setMergeError] = useState<string | null>(null);

  const [dismissReason, setDismissReason] = useState('');
  const [dismissing, setDismissing] = useState(false);
  // Only a tap scrolls the details into view; the first item is selected on load without moving the page.
  const [tapped, setTapped] = useState<string | null>(null);
  const detailsRef = useReveal(tapped);
  const ask = useAsk();

  const selectCandidate = useCallback(
    async (c: DuplicateCandidateDto) => {
      setActiveCandidate(c);
      setLoadingCompare(true);
      setMergeError(null);
      setSurvivingPersonId(c.personAId);
      setFieldOverrides({});
      setJustificationReason('');
      setDismissReason('');
      setComparison(null);

      try {
        const comp = await ApiClient.compareDuplicates(
          c.personAId,
          c.personBId,
          c.id,
          tokenRef.current || undefined,
        );
        setComparison(comp);
      } catch (err: unknown) {
        setMergeError(err instanceof Error ? err.message : 'Unable to load comparison');
      } finally {
        setLoadingCompare(false);
      }
    },
    [],
  );

  const signedInAs = token ? user?.id : undefined;
  const fetchCandidates = useCallback(async () => {
    const token = tokenRef.current;
    if (!signedInAs || !token) return;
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
      const sorted = [...res.items].sort((a, b) => {
        const rank: Record<MatchStrength, number> = { strong: 0, possible: 1, weak: 2 };
        const diff = rank[matchStrength(a)] - rank[matchStrength(b)];
        return diff !== 0 ? diff : b.confidenceScore - a.confidenceScore;
      });
      setCandidates(sorted);
      setTotal(res.total);
      if (sorted.length > 0) {
        void selectCandidate(sorted[0]);
      } else {
        setActiveCandidate(null);
        setComparison(null);
      }
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Unable to load duplicate candidates');
    } finally {
      setLoading(false);
    }
  }, [statusFilter, page, signedInAs, selectCandidate]);

  useEffect(() => {
    void fetchCandidates();
  }, [fetchCandidates]);

  const handleDismiss = async () => {
    if (!token || !activeCandidate) return;
    setDismissing(true);
    setMergeError(null);
    try {
      await ApiClient.resolveCandidate(
        activeCandidate.id,
        {
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: dismissReason.trim() || 'Confirmed as not a duplicate by administrator',
        },
        token,
      );
      setNotice('Duplicate candidate dismissed.');
      void fetchCandidates();
    } catch (err: unknown) {
      setMergeError(err instanceof Error ? err.message : 'Dismiss failed');
    } finally {
      setDismissing(false);
    }
  };

  const handleExecuteMerge = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token || !activeCandidate || !comparison) return;
    if (!justificationReason.trim()) {
      setMergeError('Say why these two records are the same person.');
      return;
    }

    const absorbedPersonId =
      survivingPersonId === comparison.personA.id ? comparison.personB.id : comparison.personA.id;
    const survivingPerson =
      survivingPersonId === comparison.personA.id ? comparison.personA : comparison.personB;
    const absorbedPerson =
      survivingPersonId === comparison.personA.id ? comparison.personB : comparison.personA;

    const sure = await ask({
      title: 'Merge these two records?',
      message: `“${absorbedPerson.primaryNameNepali}” will be folded into “${survivingPerson.primaryNameNepali}” (the record you chose to keep), with their family links. This cannot be undone.`,
      confirmLabel: 'Merge for good',
      danger: true,
    });
    if (sure === null) return;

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
      setNotice('Records merged successfully.');
      void fetchCandidates();
    } catch (err: unknown) {
      setMergeError(err instanceof Error ? err.message : 'Failed to execute merge');
    } finally {
      setMerging(false);
    }
  };

  const bothClaimed = Boolean(comparison?.personA?.isClaimed && comparison?.personB?.isClaimed);
  const activeIndex = activeCandidate
    ? candidates.findIndex((c) => c.id === activeCandidate.id)
    : -1;
  const nextCandidate =
    activeIndex >= 0 && activeIndex + 1 < candidates.length ? candidates[activeIndex + 1] : null;

  const compareRows: Array<{ label: string; a: string; b: string; isNepali?: boolean }> =
    comparison
      ? [
          {
            label: 'Name in Nepali',
            a: comparison.personA.primaryNameNepali || 'Unavailable',
            b: comparison.personB.primaryNameNepali || 'Unavailable',
            isNepali: true,
          },
          {
            label: 'Name in English',
            a: comparison.personA.primaryNameEnglish || 'Unavailable',
            b: comparison.personB.primaryNameEnglish || 'Unavailable',
          },
          {
            label: 'Branch',
            a: comparison.personA.branchName || 'Unavailable',
            b: comparison.personB.branchName || 'Unavailable',
          },
          {
            label: 'Generation',
            a: comparison.personA.generation
              ? formatGeneration(comparison.personA.generation)
              : 'Unavailable',
            b: comparison.personB.generation
              ? formatGeneration(comparison.personB.generation)
              : 'Unavailable',
          },
          {
            label: 'Date of birth (BS)',
            a: comparison.personA.birthDateBs || 'Unavailable',
            b: comparison.personB.birthDateBs || 'Unavailable',
          },
          { label: 'Parents', a: names(comparison.personA.parents), b: names(comparison.personB.parents) },
          { label: 'Spouses', a: names(comparison.personA.spouses), b: names(comparison.personB.spouses) },
          { label: 'Children', a: names(comparison.personA.children), b: names(comparison.personB.children) },
          {
            label: 'Account claimed',
            a: comparison.personA.isClaimed ? 'Claimed' : 'Unclaimed',
            b: comparison.personB.isClaimed ? 'Claimed' : 'Unclaimed',
          },
        ]
      : [];

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Duplicate resolution and merge"
        description="Compare possible duplicate records side by side and merge confirmed matches with a documented reason."
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <Select
              aria-label="Filter duplicate status"
              value={statusFilter}
              onChange={(e) => {
                setStatusFilter(e.target.value);
                setPage(1);
              }}
              className="w-44"
            >
              <option value={DuplicateCandidateStatus.DETECTED}>Pending review</option>
              <option value={DuplicateCandidateStatus.MERGED}>Merged</option>
              <option value={DuplicateCandidateStatus.NOT_A_DUPLICATE}>Dismissed</option>
            </Select>
            <Button variant="outline" size="sm" onClick={() => void fetchCandidates()}>
              <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
              Refresh
            </Button>
          </div>
        }
      />

      {notice && <Alert variant="success">{notice}</Alert>}
      {error && (
        <ErrorState
          title="Could not load duplicates"
          message={error}
          onRetry={() => void fetchCandidates()}
        />
      )}

      {loading ? (
        <div
          className="grid grid-cols-1 gap-4 lg:grid-cols-[340px_1fr]"
          aria-label="Loading duplicates"
        >
          <Skeleton className="h-80 w-full rounded-xl" />
          <Skeleton className="h-96 w-full rounded-xl" />
        </div>
      ) : candidates.length === 0 ? (
        <EmptyState
          icon={Copy}
          title="No duplicate candidates in this view"
          description="When similar person records are detected, they will appear here for side-by-side comparison and merging."
        />
      ) : (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[340px_minmax(0,1fr)]">
          {/* Left queue */}
          <Card className="overflow-hidden">
            <CardHeader className="py-3">
              <CardTitle className="text-sm">Queue ({candidates.length})</CardTitle>
            </CardHeader>
            <div className="max-h-[68vh] divide-y divide-slate-100 overflow-y-auto">
              {(() => {
                const strongAndPossible = candidates.filter((c) => matchStrength(c) !== 'weak');
                const weak = candidates.filter((c) => matchStrength(c) === 'weak');
                const renderItem = (c: DuplicateCandidateDto) => {
                  const selected = activeCandidate?.id === c.id;
                  const strength = matchStrength(c);
                  const reasons = matchReasons(c);
                  return (
                    <button
                      key={c.id}
                      type="button"
                      onClick={() => {
                        setTapped(c.id);
                        void selectCandidate(c);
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
                            {c.personA?.primaryNameNepali || 'Person A'}
                          </p>
                          <p lang="ne" className="truncate text-xs text-slate-600">
                            vs {c.personB?.primaryNameNepali || 'Person B'}
                          </p>
                        </div>
                        <Badge variant={STRENGTH_LABEL[strength].variant}>
                          {STRENGTH_LABEL[strength].label}
                        </Badge>
                      </div>
                      <p className="mt-1.5 text-xs text-slate-600">
                        {reasons.join(' · ')}
                      </p>
                    </button>
                  );
                };
                return (
                  <>
                    {strongAndPossible.map(renderItem)}
                    {weak.length > 0 && (
                      <div className="border-t border-slate-200">
                        <p className="bg-slate-50 px-4 py-2 text-[11px] font-semibold uppercase tracking-wide text-slate-500">
                          Weak matches ({weak.length})
                        </p>
                        <div className="divide-y divide-slate-100">{weak.map(renderItem)}</div>
                      </div>
                    )}
                  </>
                );
              })()}
            </div>
          </Card>

          {/* Right comparison workspace */}
          <div ref={detailsRef} className="min-w-0 scroll-mt-20">
          {activeCandidate ? (
            <Card className="flex flex-col overflow-hidden">
              <CardHeader className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                <div className="min-w-0 space-y-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h2 className="text-lg font-bold text-slate-900">
                      Side-by-side comparison
                    </h2>
                    <Badge variant="neutral">{formatEnumLabel(activeCandidate.status)}</Badge>
                    <Badge variant={STRENGTH_LABEL[matchStrength(activeCandidate)].variant}>
                      {STRENGTH_LABEL[matchStrength(activeCandidate)].label}
                    </Badge>
                  </div>
                  <div className="flex flex-wrap gap-1.5 pt-1">
                    {matchReasons(activeCandidate).map((reason) => (
                      <Badge key={reason} variant="neutral">
                        {reason}
                      </Badge>
                    ))}
                  </div>
                </div>
                {nextCandidate && (
                  <Button
                    variant="outline"
                    size="sm"
                    onClick={() => void selectCandidate(nextCandidate)}
                  >
                    <span>Next item</span>
                    <ChevronRight className="h-3.5 w-3.5" aria-hidden="true" />
                  </Button>
                )}
              </CardHeader>

              <CardContent className="flex-1 space-y-6">
                {loadingCompare ? (
                  <div className="space-y-3" aria-label="Loading comparison">
                    <Skeleton className="h-20 w-full rounded-xl" />
                    <Skeleton className="h-48 w-full rounded-xl" />
                  </div>
                ) : comparison ? (
                  <>
                    {bothClaimed && (
                      <Alert variant="error" title="Merge blocked">
                        Each of these records is linked to a different member account, so they
                        cannot be merged.
                      </Alert>
                    )}

                    {mergeError && <Alert variant="error">{mergeError}</Alert>}

                    {/* Surviving record selector */}
                    <div className="rounded-xl border border-amber-200 bg-amber-50 p-4">
                      <p className="mb-2 text-xs font-bold text-amber-900">
                        Choose which record to keep:
                      </p>
                      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                        {[
                          { person: comparison.personA, label: 'Person A' },
                          { person: comparison.personB, label: 'Person B' },
                        ].map(({ person, label }) => (
                          <label
                            key={person.id}
                            className={`flex cursor-pointer items-start gap-3 rounded-lg border-2 bg-white p-3 ${
                              survivingPersonId === person.id
                                ? 'border-maroon-600 bg-maroon-50/40'
                                : 'border-slate-200'
                            }`}
                          >
                            <input
                              type="radio"
                              name="surviving"
                              value={person.id}
                              checked={survivingPersonId === person.id}
                              onChange={() => setSurvivingPersonId(person.id)}
                              className="mt-1"
                            />
                            <div className="min-w-0">
                              <p className="text-sm font-semibold text-slate-900">
                                <span lang="ne">{person.primaryNameNepali}</span>{' '}
                                <span className="text-xs font-normal text-slate-500">
                                  ({label})
                                </span>
                              </p>
                              <Link href={`/people/${person.id}`} className="text-xs font-normal underline">
                                Open this record
                              </Link>
                            </div>
                          </label>
                        ))}
                      </div>
                    </div>

                    <TableWrapper>
                      <Table className="text-xs">
                        <TableHead>
                          <TableRow>
                            <TableHeaderCell className="w-1/4">Field</TableHeaderCell>
                            <TableHeaderCell>Person A</TableHeaderCell>
                            <TableHeaderCell>Person B</TableHeaderCell>
                          </TableRow>
                        </TableHead>
                        <TableBody>
                          {compareRows.map((row) => {
                            const differs = row.a !== row.b;
                            return (
                              <TableRow key={row.label} className={differs ? 'bg-amber-50/50' : ''}>
                                <TableCell className="font-semibold text-slate-600">
                                  {row.label}
                                  {differs && (
                                    <span className="ml-1.5 rounded bg-amber-100 px-1.5 py-0.5 text-[10px] font-medium text-amber-900">
                                      Differs
                                    </span>
                                  )}
                                </TableCell>
                                <TableCell
                                  lang={row.isNepali ? 'ne' : undefined}
                                  className="text-slate-900"
                                >
                                  {row.a}
                                </TableCell>
                                <TableCell
                                  lang={row.isNepali ? 'ne' : undefined}
                                  className="text-slate-900"
                                >
                                  {row.b}
                                </TableCell>
                              </TableRow>
                            );
                          })}
                        </TableBody>
                      </Table>
                    </TableWrapper>
                  </>
                ) : (
                  mergeError && <Alert variant="error">{mergeError}</Alert>
                )}
              </CardContent>

              {/* Anchored decision footer */}
              {comparison && (
                <form
                  onSubmit={handleExecuteMerge}
                  className="sticky bottom-0 space-y-3 border-t border-slate-200 bg-slate-50 p-5"
                >
                  <div className="space-y-1.5">
                    <label
                      htmlFor="merge-justification"
                      className="block text-xs font-semibold text-slate-800"
                    >
                      Why are these the same person? <span className="text-red-700">*</span>
                    </label>
                    <Textarea
                      id="merge-justification"
                      required
                      rows={2}
                      placeholder="Explain why these two records represent the same person..."
                      value={justificationReason}
                      onChange={(e) => setJustificationReason(e.target.value)}
                      className="bg-white text-sm"
                    />
                  </div>

                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <Button
                      type="button"
                      variant="secondary"
                      size="sm"
                      onClick={() => void handleDismiss()}
                      disabled={dismissing}
                    >
                      {dismissing ? 'Dismissing...' : 'Not a duplicate'}
                    </Button>
                    <Button
                      type="submit"
                      variant="primary"
                      size="sm"
                      disabled={merging || bothClaimed}
                    >
                      {merging ? 'Merging...' : 'Merge records'}
                    </Button>
                  </div>
                </form>
              )}
            </Card>
          ) : (
            <EmptyState
              icon={Copy}
              title="Select a candidate pair"
              description="Choose a pair from the queue to compare details side by side."
            />
          )}
          </div>
        </div>
      )}
    </PageContainer>
  );
}
