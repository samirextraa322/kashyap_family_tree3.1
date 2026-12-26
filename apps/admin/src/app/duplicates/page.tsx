'use client';

import React, { useState, useEffect, useCallback, useRef } from 'react';
import Link from 'next/link';
import { ChevronRight, Copy, Info, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel, formatGeneration } from '../../lib/format';
import { Monogram } from '../../components/Monogram';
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
  Textarea,
} from '../../components/ui';
import {
  DuplicateCandidateDto,
  DuplicateCandidateStatus,
  DuplicateCompareDto,
  DuplicateDetectionSignals,
} from '@kashyap/contracts';
import { useAsk } from '../../components/confirm';
import { useReveal } from '../../components/useReveal';

const names = (links: Array<{ person?: { primaryNameNepali?: string; primaryNameEnglish?: string } }> | undefined) =>
  (links ?? []).map((link) => link.person?.primaryNameNepali || link.person?.primaryNameEnglish || 'Private relative').join(', ') ||
  'None recorded';

const personDisplayName = (
  person: { primaryNameNepali?: string; primaryNameEnglish?: string } | undefined,
  fallback: string,
) => person?.primaryNameNepali || person?.primaryNameEnglish || fallback;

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

/**
 * Plain-English reasons using only structured signals sent by the server
 * (DuplicateDetectionSignals). Never invents signals and never shows percentages.
 */
function matchReasons(sig: DuplicateDetectionSignals | undefined): string[] {
  const reasons: string[] = [];
  const nameSim = sig?.nameSimilarity ?? sig?.givenSimilarity;
  if (typeof nameSim === 'number') {
    if (nameSim >= 0.9) reasons.push('Same name');
    else if (nameSim >= 0.6) reasons.push('Similar name');
    else if (nameSim < 0.4) reasons.push('Names look different');
  }
  if ((sig?.sharedParentsCount ?? 0) > 0) {
    reasons.push(sig!.sharedParentsCount === 1 ? 'Same parent' : 'Same parents');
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

/** Extra plain-word details from the server's signals for the comparison card. */
function extraSignalNotes(sig: DuplicateDetectionSignals | undefined): string[] {
  if (!sig) return [];
  const notes: string[] = [];
  if (typeof sig.givenSimilarity === 'number' && typeof sig.nameSimilarity === 'number' && sig.nameSimilarity < 0.9) {
    if (sig.givenSimilarity >= 0.9) notes.push('First names are the same');
    else if (sig.givenSimilarity >= 0.6) notes.push('First names look similar');
  }
  if (typeof sig.familySimilarity === 'number' && typeof sig.nameSimilarity === 'number' && sig.nameSimilarity < 0.9) {
    if (sig.familySimilarity >= 0.9) notes.push('Family names are the same');
    else if (sig.familySimilarity >= 0.6) notes.push('Family names look similar');
  }
  if (sig.sharedParentsCount > 1) {
    notes.push(`Both records share ${sig.sharedParentsCount} recorded parents`);
  }
  if (typeof sig.birthYearDiff === 'number' && sig.birthYearDiff > 0) {
    notes.push(
      sig.birthYearDiff === 1
        ? 'Birth years are 1 year apart'
        : `Birth years are ${sig.birthYearDiff} years apart`,
    );
  }
  if (Array.isArray(sig.matchingNames) && sig.matchingNames.length > 0) {
    notes.push(`Matching name spellings: ${sig.matchingNames.join(', ')}`);
  }
  return notes;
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

  const [dismissReason] = useState('');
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
      setComparison(null);

      try {
        const comp = await ApiClient.compareDuplicates(
          c.personAId,
          c.personBId,
          c.id,
          tokenRef.current || undefined,
        );
        if (!comp || !comp.personA || !comp.personB) {
          setMergeError('The server sent an incomplete comparison. Please try again.');
          return;
        }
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
      if (!res || !Array.isArray(res.items)) {
        setCandidates([]);
        setTotal(0);
        setActiveCandidate(null);
        setComparison(null);
        setError('The server sent an unexpected duplicate list. Please try again.');
        return;
      }
      // Place strongest matches first and preserve the server's order within each strength group.
      const rank: Record<MatchStrength, number> = { strong: 0, possible: 1, weak: 2 };
      const sorted = [...res.items].sort((a, b) => rank[matchStrength(a)] - rank[matchStrength(b)]);
      setCandidates(sorted);
      setTotal(typeof res.total === 'number' ? res.total : sorted.length);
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
    setNotice(null);
    try {
      await ApiClient.resolveCandidate(
        activeCandidate.id,
        {
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: dismissReason.trim() || 'Confirmed as not a duplicate by administrator',
        },
        token,
      );
      setNotice('Marked as different people. This pair has been removed from the waiting list.');
      void fetchCandidates();
    } catch (err: unknown) {
      setMergeError(err instanceof Error ? err.message : 'Could not save your choice');
    } finally {
      setDismissing(false);
    }
  };

  const handleNotSure = () => {
    if (!activeCandidate) return;
    setMergeError(null);
    const currentIndex = candidates.findIndex((c) => c.id === activeCandidate.id);
    if (candidates.length <= 1) {
      setNotice('Nothing was saved. This is the only pair in this list.');
      return;
    }
    const target =
      currentIndex >= 0 && currentIndex + 1 < candidates.length
        ? candidates[currentIndex + 1]
        : candidates[0];
    const wrapped = currentIndex + 1 >= candidates.length;
    setTapped(target.id);
    setNotice(
      wrapped
        ? 'Nothing was saved. Moved back to the first pair in the list.'
        : 'Nothing was saved. Moved on to the next pair.',
    );
    void selectCandidate(target);
  };

  const handleExecuteMerge = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token || !activeCandidate || !comparison) return;
    if (!justificationReason.trim()) {
      setMergeError('Please write why these two records are the same person.');
      return;
    }

    const absorbedPersonId =
      survivingPersonId === comparison.personA.id ? comparison.personB.id : comparison.personA.id;
    const survivingPerson =
      survivingPersonId === comparison.personA.id ? comparison.personA : comparison.personB;
    const absorbedPerson =
      survivingPersonId === comparison.personA.id ? comparison.personB : comparison.personA;

    const sure = await ask({
      title: 'Combine these two records?',
      message: `“${personDisplayName(absorbedPerson, 'this record')}” will be joined into “${personDisplayName(survivingPerson, 'the record you chose to keep')}”. All parents, spouses, children, and family links move to the kept record, and the other record is closed. This cannot be undone.`,
      confirmLabel: 'Merge for good',
      danger: true,
    });
    if (sure === null) return;

    setMerging(true);
    setMergeError(null);
    setNotice(null);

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

  const activeSignals = comparison?.detectionSignals ?? activeCandidate?.detectionSignals;
  const activeReasons = matchReasons(activeSignals);
  const activeExtraNotes = extraSignalNotes(activeSignals);
  const isPendingPair = activeCandidate?.status === DuplicateCandidateStatus.DETECTED;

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
          ...(comparison.personA.gender || comparison.personB.gender
            ? [
                {
                  label: 'Gender',
                  a: formatEnumLabel(comparison.personA.gender),
                  b: formatEnumLabel(comparison.personB.gender),
                },
              ]
            : []),
          ...(comparison.personA.livingStatus || comparison.personB.livingStatus
            ? [
                {
                  label: 'Living or deceased',
                  a: formatEnumLabel(comparison.personA.livingStatus),
                  b: formatEnumLabel(comparison.personB.livingStatus),
                },
              ]
            : []),
          {
            label: 'Date of birth (BS)',
            a: comparison.personA.birthDateBs || 'Unavailable',
            b: comparison.personB.birthDateBs || 'Unavailable',
          },
          ...(comparison.personA.birthPlace || comparison.personB.birthPlace
            ? [
                {
                  label: 'Birth place',
                  a: comparison.personA.birthPlace || 'Unavailable',
                  b: comparison.personB.birthPlace || 'Unavailable',
                },
              ]
            : []),
          ...(comparison.personA.deathDateBs || comparison.personB.deathDateBs
            ? [
                {
                  label: 'Date of death (BS)',
                  a: comparison.personA.deathDateBs || 'Unavailable',
                  b: comparison.personB.deathDateBs || 'Unavailable',
                },
              ]
            : []),
          { label: 'Parents', a: names(comparison.personA.parents), b: names(comparison.personB.parents) },
          { label: 'Spouses', a: names(comparison.personA.spouses), b: names(comparison.personB.spouses) },
          { label: 'Children', a: names(comparison.personA.children), b: names(comparison.personB.children) },
          {
            label: 'Member account',
            a: comparison.personA.isClaimed ? 'Has an account' : 'No account',
            b: comparison.personB.isClaimed ? 'Has an account' : 'No account',
          },
        ]
      : [];

  const differenceCount = compareRows.filter((row) => row.a !== row.b).length;
  const strongAndPossible = candidates.filter((c) => matchStrength(c) !== 'weak');
  const weak = candidates.filter((c) => matchStrength(c) === 'weak');

  const renderQueueItem = (c: DuplicateCandidateDto) => {
    const selected = activeCandidate?.id === c.id;
    const strength = matchStrength(c);
    const reasons = matchReasons(c.detectionSignals);
    const nameA = personDisplayName(c.personA, 'Person A');
    const nameB = personDisplayName(c.personB, 'Person B');
    const cardTone = selected
      ? 'bg-[#F9ECED] ring-2 ring-[#A8182D]/35'
      : strength === 'strong'
      ? 'bg-[#F9ECED]/70 hover:bg-[#F9ECED]'
      : 'bg-[#F3F0EB] hover:bg-[#EAE5DC]';
    return (
      <button
        key={c.id}
        type="button"
        onClick={() => {
          setTapped(c.id);
          setNotice(null);
          void selectCandidate(c);
        }}
        aria-current={selected ? 'true' : undefined}
        className={`block w-full rounded-[16px] p-3.5 text-left transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] ${cardTone}`}
      >
        <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
          <Badge variant={STRENGTH_LABEL[strength].variant}>
            {STRENGTH_LABEL[strength].label}
          </Badge>
        </div>
        <div className="grid grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] items-center gap-2">
          <div className="flex min-w-0 items-center gap-2 rounded-[12px] bg-white p-2 shadow-warm">
            <Monogram name={nameA} seed={c.personAId} size="sm" className="h-8 w-8 text-[11px]" />
            <span lang="ne" className="min-w-0 break-words text-xs font-semibold text-[#1F1A17]">
              {nameA}
            </span>
          </div>
          <span aria-hidden="true" className="text-xs font-medium text-[#7A5A1E]">
            ↔
          </span>
          <div className="flex min-w-0 items-center gap-2 rounded-[12px] bg-white p-2 shadow-warm">
            <Monogram name={nameB} seed={c.personBId} size="sm" className="h-8 w-8 text-[11px]" />
            <span lang="ne" className="min-w-0 break-words text-xs font-semibold text-[#1F1A17]">
              {nameB}
            </span>
          </div>
        </div>
        <p className="mt-2.5 break-words text-xs leading-relaxed text-[#574D44]">
          {reasons.join(' · ')}
        </p>
      </button>
    );
  };

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Possible duplicate people"
        description="Strongest matches are shown first. Compare the two people side by side, then choose whether they are the same person, different people, or skip if you are not sure."
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <Select
              aria-label="Filter duplicate status"
              value={statusFilter}
              onChange={(e) => {
                setStatusFilter(e.target.value);
                setPage(1);
                setNotice(null);
              }}
              className="min-h-[44px] w-full sm:w-44 sm:min-h-[36px]"
            >
              <option value={DuplicateCandidateStatus.DETECTED}>Waiting to check</option>
              <option value={DuplicateCandidateStatus.MERGED}>Combined</option>
              <option value={DuplicateCandidateStatus.NOT_A_DUPLICATE}>Different people</option>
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
          title="Could not load possible duplicates"
          message={error}
          onRetry={() => void fetchCandidates()}
        />
      )}

      {loading ? (
        <div
          className="grid grid-cols-1 gap-5 lg:grid-cols-[360px_1fr]"
          aria-label="Loading possible duplicates"
        >
          <Skeleton className="h-80 w-full rounded-[20px]" />
          <Skeleton className="h-96 w-full rounded-[20px]" />
        </div>
      ) : candidates.length === 0 ? (
        <EmptyState
          icon={Copy}
          title="No pairs to check right now"
          description="When two family records look like the same person, they will appear here for you to compare."
        />
      ) : (
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-[360px_minmax(0,1fr)] lg:items-start">
          {/* Left queue (p7 style soft cards) */}
          <Card className="overflow-hidden">
            <CardHeader className="flex flex-wrap items-center justify-between gap-2 py-4">
              <div>
                <CardTitle className="text-sm">Pairs to check ({candidates.length})</CardTitle>
                <p className="mt-0.5 text-xs text-[#6B5F54]">Strongest matches first</p>
              </div>
              <Badge variant="success">Never combined by itself</Badge>
            </CardHeader>
            <div className="max-h-[70vh] space-y-2.5 overflow-y-auto p-4">
              {strongAndPossible.map(renderQueueItem)}
              {weak.length > 0 && (
                <div className="space-y-2.5 border-t border-[#EDE3CF] pt-3">
                  <p className="px-1 text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                    Weak matches ({weak.length})
                  </p>
                  {weak.map(renderQueueItem)}
                </div>
              )}
            </div>
          </Card>

          {/* Right comparison workspace (p8 style side-by-side cards) */}
          <div ref={detailsRef} className="min-w-0 scroll-mt-20">
            {activeCandidate ? (
              <Card className="flex flex-col overflow-hidden">
                <CardHeader className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                  <div className="min-w-0 flex-1 space-y-3">
                    <div className="flex flex-wrap items-center gap-2">
                      <h2 className="text-lg font-bold text-[#1F1A17]">
                        Side-by-side comparison
                      </h2>
                      <Badge variant={STRENGTH_LABEL[matchStrength(activeCandidate)].variant}>
                        {STRENGTH_LABEL[matchStrength(activeCandidate)].label}
                      </Badge>
                      {activeCandidate.status !== DuplicateCandidateStatus.DETECTED && (
                        <Badge variant="neutral">{formatEnumLabel(activeCandidate.status)}</Badge>
                      )}
                    </div>
                    <div className="flex items-start gap-2.5 rounded-[16px] bg-[#F9ECED] px-4 py-3 text-sm text-[#3D352E]">
                      <Info
                        className="mt-0.5 h-4 w-4 shrink-0 text-[#A8182D]"
                        strokeWidth={1.65}
                        aria-hidden="true"
                      />
                      <div className="min-w-0 flex-1">
                        <p className="font-semibold text-[#1F1A17]">Why they look alike</p>
                        <p className="mt-0.5 break-words">{activeReasons.join(' · ')}</p>
                        {activeExtraNotes.length > 0 && (
                          <ul className="mt-1.5 list-disc space-y-0.5 pl-5 text-xs text-[#574D44]">
                            {activeExtraNotes.map((note) => (
                              <li key={note} className="break-words">
                                {note}
                              </li>
                            ))}
                          </ul>
                        )}
                      </div>
                    </div>
                  </div>
                  {nextCandidate && (
                    <Button
                      variant="secondary"
                      size="sm"
                      onClick={handleNotSure}
                      className="shrink-0"
                    >
                      <span>Skip to next</span>
                      <ChevronRight className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                    </Button>
                  )}
                </CardHeader>

                <CardContent className="flex-1 space-y-6">
                  {loadingCompare ? (
                    <div className="space-y-3" aria-label="Loading comparison">
                      <p className="text-sm text-[#574D44]">Loading both entries side by side…</p>
                      <Skeleton className="h-24 w-full rounded-[20px]" />
                      <Skeleton className="h-56 w-full rounded-[20px]" />
                    </div>
                  ) : comparison ? (
                    <>
                      {bothClaimed && (
                        <Alert variant="error" title="Cannot combine these two records">
                          Each of these records is linked to a different member account, so they
                          cannot be combined here.
                        </Alert>
                      )}

                      {mergeError && <Alert variant="error">{mergeError}</Alert>}

                      {/* Difference summary */}
                      <div className="flex flex-wrap items-center justify-between gap-2 text-sm">
                        <p className="text-[#574D44]">
                          {differenceCount === 0
                            ? 'No differences in the details shown below.'
                            : differenceCount === 1
                            ? '1 detail is different between these two records.'
                            : `${differenceCount} details are different between these two records.`}
                        </p>
                        {differenceCount > 0 && (
                          <Badge variant="warning">Differences marked</Badge>
                        )}
                      </div>

                      {/* Two calm stone side-by-side panels like p8 (stack cleanly at 390px) */}
                      <div
                        className="grid grid-cols-1 gap-4 md:grid-cols-2"
                        aria-label="Person comparison"
                      >
                        {(
                          [
                            { side: 'a' as const, person: comparison.personA, fallback: 'Person A' },
                            { side: 'b' as const, person: comparison.personB, fallback: 'Person B' },
                          ]
                        ).map(({ side, person, fallback }) => (
                          <div
                            key={side}
                            className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-5"
                          >
                            <div className="flex flex-wrap items-center justify-between gap-2 pb-1">
                              <div className="flex min-w-0 items-center gap-3">
                                <Monogram
                                  name={personDisplayName(person, fallback)}
                                  seed={person.id}
                                  size="md"
                                />
                                <div className="min-w-0">
                                  <p className="text-[10px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                                    {fallback}
                                  </p>
                                  <p
                                    lang="ne"
                                    className="break-words text-base font-bold text-[#1F1A17]"
                                  >
                                    {personDisplayName(person, fallback)}
                                  </p>
                                </div>
                              </div>
                              <Badge variant={person.isClaimed ? 'success' : 'neutral'} className={person.isClaimed ? '' : 'bg-white text-[#574D44]'}>
                                {person.isClaimed ? 'Has app account' : 'No account yet'}
                              </Badge>
                            </div>

                            <div className="space-y-2">
                              {compareRows.map((row) => {
                                const value = side === 'a' ? row.a : row.b;
                                const missing = value === 'Unavailable' || value === 'None recorded';
                                const differs = row.a !== row.b;
                                const statusText = missing
                                  ? 'Missing'
                                  : differs
                                  ? 'Different'
                                  : 'Matches';
                                const statusVariant = missing
                                  ? 'neutral'
                                  : differs
                                  ? 'warning'
                                  : 'success';
                                return (
                                  <div
                                    key={row.label}
                                    className="flex items-start justify-between gap-2 rounded-[12px] bg-white px-3.5 py-2.5"
                                  >
                                    <div className="min-w-0 flex-1">
                                      <p className="text-[11px] font-medium text-[#6B5F54]">
                                        {row.label}
                                      </p>
                                      <p
                                        lang={row.isNepali && !missing ? 'ne' : undefined}
                                        className={`mt-0.5 break-words text-sm font-semibold ${
                                          missing ? 'font-normal italic text-[#6B5F54]' : 'text-[#1F1A17]'
                                        }`}
                                      >
                                        {value}
                                      </p>
                                    </div>
                                    <Badge variant={statusVariant} className="shrink-0 text-[11px]">
                                      {statusText}
                                    </Badge>
                                  </div>
                                );
                              })}
                            </div>
                          </div>
                        ))}
                      </div>

                      {/* Open links & record selector for combining */}
                      {isPendingPair ? (
                        <fieldset className="rounded-[20px] bg-[#F8F1E1] p-4 sm:p-5">
                          <legend className="px-1 text-sm font-semibold text-[#543C12]">
                            If they are the same person, which record should we keep?
                          </legend>
                          <div className="mt-2 grid grid-cols-1 gap-3 sm:grid-cols-2">
                            {[
                              { person: comparison.personA, label: 'Person A' },
                              { person: comparison.personB, label: 'Person B' },
                            ].map(({ person, label }) => (
                              <label
                                key={person.id}
                                className={`flex min-h-[44px] cursor-pointer items-start gap-3 rounded-[16px] bg-white p-3.5 transition-colors ${
                                  survivingPersonId === person.id
                                    ? 'ring-2 ring-[#A8182D]'
                                    : 'shadow-warm hover:bg-[#FAF8F5]'
                                }`}
                              >
                                <input
                                  type="radio"
                                  name="surviving"
                                  value={person.id}
                                  checked={survivingPersonId === person.id}
                                  onChange={() => setSurvivingPersonId(person.id)}
                                  className="mt-1 h-4 w-4 shrink-0 accent-[#A8182D]"
                                />
                                <div className="min-w-0">
                                  <p className="break-words text-sm font-semibold text-[#1F1A17]">
                                    <span lang="ne">
                                      {personDisplayName(person, label)}
                                    </span>{' '}
                                    <span className="text-xs font-normal text-[#6B5F54]">
                                      ({label})
                                    </span>
                                  </p>
                                  <Link
                                    href={`/people/${person.id}`}
                                    className="inline-flex min-h-[44px] items-center text-xs font-medium text-[#A8182D] underline sm:min-h-0"
                                  >
                                    Open full record
                                  </Link>
                                </div>
                              </label>
                            ))}
                          </div>
                        </fieldset>
                      ) : (
                        <div className="flex flex-wrap gap-3 text-sm">
                          <Link
                            href={`/people/${comparison.personA.id}`}
                            className="inline-flex min-h-[44px] items-center rounded-full bg-[#F3F0EB] px-4 py-2 text-xs font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[36px]"
                          >
                            Open {personDisplayName(comparison.personA, 'Person A')}
                          </Link>
                          <Link
                            href={`/people/${comparison.personB.id}`}
                            className="inline-flex min-h-[44px] items-center rounded-full bg-[#F3F0EB] px-4 py-2 text-xs font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[36px]"
                          >
                            Open {personDisplayName(comparison.personB, 'Person B')}
                          </Link>
                        </div>
                      )}
                    </>
                  ) : (
                    mergeError && <Alert variant="error">{mergeError}</Alert>
                  )}
                </CardContent>

                {/* Decision footer */}
                {comparison && (
                  <form
                    onSubmit={handleExecuteMerge}
                    className="space-y-4 border-t border-[#EDE3CF] bg-[#FAF8F5] p-5 lg:sticky lg:bottom-0"
                  >
                    {isPendingPair ? (
                      <>
                        <Alert variant="warning" title="Before combining two records">
                          If you choose <strong>Same person</strong>, the other record is folded
                          into the one you chose to keep, along with their parents, spouses, and
                          children. <strong>This cannot be undone.</strong>
                        </Alert>

                        <div className="space-y-1.5">
                          <label
                            htmlFor="merge-justification"
                            className="block text-sm font-medium text-slate-800"
                          >
                            If same person, why? <span className="text-red-700" aria-hidden="true">*</span>
                          </label>
                          <Textarea
                            id="merge-justification"
                            required
                            rows={2}
                            placeholder="Write briefly how you know these two records are the same person..."
                            value={justificationReason}
                            onChange={(e) => setJustificationReason(e.target.value)}
                            className="bg-white text-sm"
                          />
                        </div>

                        <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                          <div className="space-y-1">
                            <Button
                              type="submit"
                              variant="primary"
                              size="md"
                              className="w-full"
                              disabled={merging || bothClaimed}
                            >
                              {merging ? 'Combining...' : 'Same person'}
                            </Button>
                            <p className="text-xs text-slate-600">
                              Combines both records (cannot be undone).
                            </p>
                          </div>

                          <div className="space-y-1">
                            <Button
                              type="button"
                              variant="secondary"
                              size="md"
                              className="w-full"
                              onClick={() => void handleDismiss()}
                              disabled={dismissing || merging}
                            >
                              {dismissing ? 'Saving...' : 'Different people'}
                            </Button>
                            <p className="text-xs text-slate-600">
                              Keeps both records separate.
                            </p>
                          </div>

                          <div className="space-y-1">
                            <Button
                              type="button"
                              variant="outline"
                              size="md"
                              className="w-full"
                              onClick={handleNotSure}
                              disabled={merging || dismissing}
                            >
                              Not sure
                            </Button>
                            <p className="text-xs text-slate-600">
                              Moves to the next pair and saves nothing.
                            </p>
                          </div>
                        </div>
                      </>
                    ) : (
                      <p className="text-sm text-slate-600">
                        This pair is already marked as{' '}
                        <strong>{formatEnumLabel(activeCandidate.status)}</strong>. No more action
                        is needed.
                      </p>
                    )}
                  </form>
                )}
              </Card>
            ) : (
              <EmptyState
                icon={Copy}
                title="Choose a pair to compare"
                description="Select a pair from the list to see their details side by side."
              />
            )}
          </div>
        </div>
      )}
    </PageContainer>
  );
}
