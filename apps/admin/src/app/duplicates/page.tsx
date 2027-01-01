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
  Input,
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
import { plainError } from '../../lib/plain-error';

const names = (links: Array<{ person?: { primaryNameNepali?: string; primaryNameEnglish?: string } }> | undefined) =>
  (links ?? []).map((link) => link.person?.primaryNameNepali || link.person?.primaryNameEnglish || 'Private relative').join(', ') ||
  'None recorded';

const personDisplayName = (
  person: { primaryNameNepali?: string; primaryNameEnglish?: string } | undefined,
  fallback: string,
) => person?.primaryNameNepali || person?.primaryNameEnglish || fallback;

const PAGE_SIZE = 15;

type MatchStrength = 'reported' | 'strong' | 'possible' | 'weak';

function matchStrength(c: DuplicateCandidateDto): MatchStrength {
  // A relative's word is looked at first, however little the records themselves say.
  if (c.memberReport) return 'reported';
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
  reported: { label: 'Reported by a family member', variant: 'warning' },
  strong: { label: 'Strong match', variant: 'danger' },
  possible: { label: 'Possible match', variant: 'warning' },
  weak: { label: 'Weak match', variant: 'neutral' },
};

type ConflictFieldKey =
  | 'generation'
  | 'gender'
  | 'living_status'
  | 'birth_year_bs'
  | 'birth_place'
  | 'death_year_bs'
  | 'death_place'
  | 'gotra'
  | 'mool_ghar';

type PersonPropKey =
  | 'generation'
  | 'gender'
  | 'livingStatus'
  | 'birthYearBs'
  | 'birthPlace'
  | 'deathYearBs'
  | 'deathPlace'
  | 'gotra'
  | 'moolGhar';

type ChoiceSide = 'a' | 'b';

interface ConflictFieldDef {
  key: ConflictFieldKey;
  prop: PersonPropKey;
  label: string;
  format: (value: unknown) => string;
}

/** Exact material conflict keys enforced by DuplicateService.mergePersons. */
const CONFLICT_FIELDS: ConflictFieldDef[] = [
  { key: 'generation', prop: 'generation', label: 'Generation', format: (v) => formatGeneration(Number(v)) },
  { key: 'gender', prop: 'gender', label: 'Gender', format: (v) => formatEnumLabel(String(v)) },
  { key: 'living_status', prop: 'livingStatus', label: 'Living status', format: (v) => formatEnumLabel(String(v)) },
  { key: 'birth_year_bs', prop: 'birthYearBs', label: 'Birth year (BS)', format: (v) => String(v) },
  { key: 'birth_place', prop: 'birthPlace', label: 'Birth place', format: (v) => String(v) },
  { key: 'death_year_bs', prop: 'deathYearBs', label: 'Death year (BS)', format: (v) => String(v) },
  { key: 'death_place', prop: 'deathPlace', label: 'Death place', format: (v) => String(v) },
  { key: 'gotra', prop: 'gotra', label: 'Gotra', format: (v) => String(v) },
  { key: 'mool_ghar', prop: 'moolGhar', label: 'Mool ghar', format: (v) => String(v) },
];

type PersonDates = {
  birth_year_bs: number | null;
  birth_date_bs: string | null;
  birth_date_ad: string | null;
  death_year_bs: number | null;
  death_date_bs: string | null;
  death_date_ad: string | null;
};

function isPresent(value: unknown): boolean {
  return value !== null && value !== undefined;
}

function isNonEmpty(value: unknown): boolean {
  return value !== null && value !== undefined && value !== '';
}

function isMaterialConflict(valA: unknown, valB: unknown): boolean {
  return isPresent(valA) && isPresent(valB) && String(valA) !== String(valB);
}

function isSingleSided(valA: unknown, valB: unknown): boolean {
  return isNonEmpty(valA) !== isNonEmpty(valB);
}

function formatConflictValue(def: ConflictFieldDef, value: unknown): string {
  if (!isNonEmpty(value)) return 'Not recorded';
  return def.format(value);
}

function datesOf(person: DuplicateCompareDto['personA']): PersonDates {
  return {
    birth_year_bs: isPresent(person.birthYearBs) ? Number(person.birthYearBs) : null,
    birth_date_bs: isNonEmpty(person.birthDateBs) ? String(person.birthDateBs) : null,
    birth_date_ad: isNonEmpty(person.birthDateAd) ? String(person.birthDateAd) : null,
    death_year_bs: isPresent(person.deathYearBs) ? Number(person.deathYearBs) : null,
    death_date_bs: isNonEmpty(person.deathDateBs) ? String(person.deathDateBs) : null,
    death_date_ad: isNonEmpty(person.deathDateAd) ? String(person.deathDateAd) : null,
  };
}

/** Matches mergedPersonColumns in services/api/src/database/repositories/person-merge.ts. */
function datesContradict(d: PersonDates): boolean {
  if (
    d.birth_date_ad &&
    d.death_date_ad &&
    new Date(d.death_date_ad).getTime() < new Date(d.birth_date_ad).getTime()
  ) {
    return true;
  }
  if (d.birth_year_bs !== null && d.death_year_bs !== null && d.death_year_bs < d.birth_year_bs) {
    return true;
  }
  return false;
}

function formatDatesSummary(d: PersonDates): string {
  const birth =
    d.birth_date_bs ||
    (d.birth_year_bs !== null
      ? `${d.birth_year_bs} BS`
      : d.birth_date_ad
      ? `${d.birth_date_ad} AD`
      : 'Not recorded');
  const death =
    d.death_date_bs ||
    (d.death_year_bs !== null
      ? `${d.death_year_bs} BS`
      : d.death_date_ad
      ? `${d.death_date_ad} AD`
      : 'Not recorded');
  return `Born: ${birth} · Died: ${death}`;
}

function computeEffectiveDates(
  survivor: DuplicateCompareDto['personA'],
  merged: DuplicateCompareDto['personA'],
  resolved: Record<string, unknown>,
): PersonDates {
  const sDates = datesOf(survivor);
  const mDates = datesOf(merged);
  const afterLivingStatus = isPresent(resolved.living_status)
    ? String(resolved.living_status)
    : survivor.livingStatus;

  const copyBirth =
    !('birth_year_bs' in resolved) &&
    !('birth_date_bs' in resolved) &&
    !('birth_date_ad' in resolved) &&
    sDates.birth_year_bs === null &&
    sDates.birth_date_bs === null &&
    sDates.birth_date_ad === null &&
    (mDates.birth_year_bs !== null || mDates.birth_date_bs !== null || mDates.birth_date_ad !== null);

  const copyDeath =
    afterLivingStatus === 'DECEASED' &&
    !('death_year_bs' in resolved) &&
    !('death_date_bs' in resolved) &&
    !('death_date_ad' in resolved) &&
    sDates.death_year_bs === null &&
    sDates.death_date_bs === null &&
    sDates.death_date_ad === null &&
    (mDates.death_year_bs !== null || mDates.death_date_bs !== null || mDates.death_date_ad !== null);

  const pick = <K extends keyof PersonDates>(key: K, copy: boolean): PersonDates[K] => {
    if (key in resolved) return (resolved[key] ?? null) as PersonDates[K];
    return copy ? mDates[key] : sDates[key];
  };

  return {
    birth_year_bs: pick('birth_year_bs', copyBirth),
    birth_date_bs: pick('birth_date_bs', copyBirth),
    birth_date_ad: pick('birth_date_ad', copyBirth),
    death_year_bs: pick('death_year_bs', copyDeath),
    death_date_bs: pick('death_date_bs', copyDeath),
    death_date_ad: pick('death_date_ad', copyDeath),
  };
}

function pairIdsMatch(
  candidate: DuplicateCandidateDto | null,
  comp: DuplicateCompareDto | null,
): boolean {
  if (!candidate || !comp || !comp.personA || !comp.personB) return false;
  if (comp.candidateId && comp.candidateId !== candidate.id) return false;
  if (!candidate.personAId || !candidate.personBId) return false;
  if (comp.personA.id === comp.personB.id) return false;
  const candKey = [candidate.personAId, candidate.personBId].sort().join('\0');
  const compKey = [comp.personA.id, comp.personB.id].sort().join('\0');
  return candKey === compKey;
}

function selectionIdsMatch(
  candidate: DuplicateCandidateDto | null,
  comp: DuplicateCompareDto | null,
  keptId: string,
): boolean {
  if (!pairIdsMatch(candidate, comp)) return false;
  return keptId === comp!.personA.id || keptId === comp!.personB.id;
}

function buildFieldResolutions(
  comp: DuplicateCompareDto,
  survivingPersonId: string,
  fieldChoices: Partial<Record<ConflictFieldKey, ChoiceSide>>,
  dateChoice: ChoiceSide | null,
): {
  resolutions: Record<string, unknown>;
  materialConflicts: ConflictFieldDef[];
  missingConflicts: ConflictFieldDef[];
  singleSidedFields: Array<{ def: ConflictFieldDef; side: ChoiceSide }>;
  effectiveDates: PersonDates;
  dateContradicts: boolean;
} {
  const materialConflicts: ConflictFieldDef[] = [];
  const missingConflicts: ConflictFieldDef[] = [];
  const singleSidedFields: Array<{ def: ConflictFieldDef; side: ChoiceSide }> = [];
  const resolutions: Record<string, unknown> = {};

  for (const def of CONFLICT_FIELDS) {
    const valA = comp.personA[def.prop];
    const valB = comp.personB[def.prop];
    if (isMaterialConflict(valA, valB)) {
      materialConflicts.push(def);
      const choice = fieldChoices[def.key];
      if (!choice) {
        missingConflicts.push(def);
      } else {
        const chosenPerson = choice === 'a' ? comp.personA : comp.personB;
        resolutions[def.key] = chosenPerson[def.prop];
        // The exact dates go with the year. Without one, the other record's date must not stay beside this year.
        if (def.key === 'birth_year_bs') {
          resolutions.birth_date_bs = chosenPerson.birthDateBs || null;
          resolutions.birth_date_ad = chosenPerson.birthDateAd || null;
        }
        if (def.key === 'death_year_bs') {
          resolutions.death_date_bs = chosenPerson.deathDateBs || null;
          resolutions.death_date_ad = chosenPerson.deathDateAd || null;
        }
      }
    } else if (isSingleSided(valA, valB)) {
      singleSidedFields.push({ def, side: isNonEmpty(valA) ? 'a' : 'b' });
    }
  }

  if (dateChoice) {
    const chosenDates = datesOf(dateChoice === 'a' ? comp.personA : comp.personB);
    resolutions.birth_year_bs = chosenDates.birth_year_bs;
    resolutions.birth_date_bs = chosenDates.birth_date_bs;
    resolutions.birth_date_ad = chosenDates.birth_date_ad;
    resolutions.death_year_bs = chosenDates.death_year_bs;
    resolutions.death_date_bs = chosenDates.death_date_bs;
    resolutions.death_date_ad = chosenDates.death_date_ad;
  }

  const survivor = survivingPersonId === comp.personB.id ? comp.personB : comp.personA;
  const merged = survivingPersonId === comp.personB.id ? comp.personA : comp.personB;
  const effectiveDates = computeEffectiveDates(survivor, merged, resolutions);
  return {
    resolutions,
    materialConflicts,
    missingConflicts,
    singleSidedFields,
    effectiveDates,
    dateContradicts: datesContradict(effectiveDates),
  };
}

export default function DuplicatesPage() {
  const { accessToken, user } = useAuth();
  const token = accessToken;
  // A background session refresh replaces the token. Read the newest one when needed, but do not reload:
  // that would throw away what the reviewer has open.
  const tokenRef = useRef(token);
  tokenRef.current = token;

  const [candidates, setCandidates] = useState<DuplicateCandidateDto[]>([]);
  const [total, setTotal] = useState(0);
  const [statusFilter, setStatusFilter] = useState<string>(DuplicateCandidateStatus.DETECTED);
  const [page, setPage] = useState(1);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const [activeCandidate, setActiveCandidate] = useState<DuplicateCandidateDto | null>(null);
  const [comparison, setComparison] = useState<DuplicateCompareDto | null>(null);
  const [loadingCompare, setLoadingCompare] = useState(false);

  const [survivingPersonId, setSurvivingPersonId] = useState<string>('');
  const [fieldChoices, setFieldChoices] = useState<Partial<Record<ConflictFieldKey, ChoiceSide>>>({});
  const [dateChoice, setDateChoice] = useState<ChoiceSide | null>(null);
  const [justificationReason, setJustificationReason] = useState<string>('');
  const [merging, setMerging] = useState(false);
  const [mergeError, setMergeError] = useState<string | null>(null);

  const [dismissReason, setDismissReason] = useState('');
  const [dismissing, setDismissing] = useState(false);
  // Only a tap scrolls the details into view; the first item is selected on load without moving the page.
  const [tapped, setTapped] = useState<string | null>(null);
  const detailsRef = useReveal(tapped);
  const ask = useAsk();

  // Guards against late responses from older requests, filter/page changes, and unmounted updates.
  const mountedRef = useRef(true);
  const listSeqRef = useRef(0);
  const compareSeqRef = useRef(0);
  const mergingRef = useRef(false);
  const dismissingRef = useRef(false);
  const activeCandidateRef = useRef<DuplicateCandidateDto | null>(null);
  const comparisonRef = useRef<DuplicateCompareDto | null>(null);
  const survivingPersonIdRef = useRef<string>('');

  activeCandidateRef.current = activeCandidate;
  comparisonRef.current = comparison;
  survivingPersonIdRef.current = survivingPersonId;

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      listSeqRef.current += 1;
      compareSeqRef.current += 1;
    };
  }, []);

  const resetSelection = useCallback(() => {
    compareSeqRef.current += 1;
    setActiveCandidate(null);
    setComparison(null);
    setLoadingCompare(false);
    setSurvivingPersonId('');
    setFieldChoices({});
    setDateChoice(null);
    setJustificationReason('');
    setDismissReason('');
    setMergeError(null);
  }, []);

  const selectCandidate = useCallback(
    async (c: DuplicateCandidateDto, options?: { allowDuringMerge?: boolean }) => {
      if (mergingRef.current && !options?.allowDuringMerge) return;
      const seq = ++compareSeqRef.current;
      const isCurrent = () => mountedRef.current && compareSeqRef.current === seq;

      setActiveCandidate(c);
      setLoadingCompare(true);
      setMergeError(null);
      setSurvivingPersonId(c.personAId);
      setFieldChoices({});
      setDateChoice(null);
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
        if (!isCurrent()) return;
        if (!comp || !comp.personA || !comp.personB) {
          setMergeError('The server sent an incomplete comparison. Please try again.');
          return;
        }
        if (!pairIdsMatch(c, comp)) {
          setMergeError('The server returned details for a different pair. Please refresh and try again.');
          return;
        }
        setComparison(comp);
      } catch (err: unknown) {
        if (!isCurrent()) return;
        setMergeError(plainError(err, 'Unable to load comparison'));
      } finally {
        if (isCurrent()) {
          setLoadingCompare(false);
        }
      }
    },
    [],
  );

  const signedInAs = token ? user?.id : undefined;
  const fetchCandidates = useCallback(async (options?: { allowDuringMerge?: boolean }) => {
    const activeToken = tokenRef.current;
    if (!signedInAs || !activeToken) return;
    if (mergingRef.current && !options?.allowDuringMerge) return;

    const seq = ++listSeqRef.current;
    compareSeqRef.current += 1;
    const isCurrent = () => mountedRef.current && listSeqRef.current === seq;

    setLoading(true);
    setError(null);
    setActiveCandidate(null);
    setComparison(null);
    setLoadingCompare(false);
    setSurvivingPersonId('');
    setFieldChoices({});
    setDateChoice(null);
    setJustificationReason('');
    setDismissReason('');
    setMergeError(null);

    try {
      const res = await ApiClient.listDuplicateCandidates(
        {
          status: (statusFilter as DuplicateCandidateStatus) || undefined,
          page,
          limit: PAGE_SIZE,
        },
        activeToken,
      );
      if (!isCurrent()) return;
      if (!res || !Array.isArray(res.items)) {
        setCandidates([]);
        setTotal(0);
        resetSelection();
        setError('The server sent an unexpected duplicate list. Please try again.');
        return;
      }
      // Place strongest matches first and preserve the server's order within each strength group.
      const rank: Record<MatchStrength, number> = { reported: 0, strong: 1, possible: 2, weak: 3 };
      const sorted = [...res.items].sort((a, b) => rank[matchStrength(a)] - rank[matchStrength(b)]);
      setCandidates(sorted);
      setTotal(typeof res.total === 'number' ? res.total : sorted.length);
      // The last pair of the last page was just decided.
      if (sorted.length === 0 && page > 1) setPage(page - 1);
      if (sorted.length > 0) {
        void selectCandidate(sorted[0], { allowDuringMerge: options?.allowDuringMerge });
      } else {
        resetSelection();
      }
    } catch (err: unknown) {
      if (!isCurrent()) return;
      setError(plainError(err, 'Unable to load duplicate candidates'));
    } finally {
      if (isCurrent()) {
        setLoading(false);
      }
    }
  }, [statusFilter, page, signedInAs, selectCandidate, resetSelection]);

  useEffect(() => {
    void fetchCandidates();
    return () => {
      listSeqRef.current += 1;
      compareSeqRef.current += 1;
    };
  }, [fetchCandidates]);

  const handleDismiss = async () => {
    const activeToken = tokenRef.current;
    if (!activeToken || loadingCompare || mergingRef.current || dismissingRef.current) return;
    const candidate = activeCandidateRef.current;
    const comp = comparisonRef.current;
    const keptId = survivingPersonIdRef.current;
    if (!candidate || !selectionIdsMatch(candidate, comp, keptId)) {
      setMergeError('The selected pair and comparison do not match. Please select the pair again.');
      return;
    }
    const seq = compareSeqRef.current;
    dismissingRef.current = true;
    setDismissing(true);
    setMergeError(null);
    setNotice(null);
    try {
      await ApiClient.resolveCandidate(
        candidate.id,
        {
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: dismissReason.trim() || 'Confirmed as not a duplicate by administrator',
        },
        activeToken,
      );
      if (!mountedRef.current || compareSeqRef.current !== seq) return;
      setNotice('Marked as different people. This pair has been removed from the waiting list.');
      await fetchCandidates();
    } catch (err: unknown) {
      if (!mountedRef.current || compareSeqRef.current !== seq) return;
      setMergeError(plainError(err, 'Could not save your choice'));
    } finally {
      dismissingRef.current = false;
      if (mountedRef.current) {
        setDismissing(false);
      }
    }
  };

  const handleNotSure = () => {
    if (loadingCompare || mergingRef.current || dismissingRef.current) return;
    const candidate = activeCandidateRef.current;
    const comp = comparisonRef.current;
    const keptId = survivingPersonIdRef.current;
    if (!candidate || !selectionIdsMatch(candidate, comp, keptId)) {
      setMergeError('The selected pair and comparison do not match. Please select the pair again.');
      return;
    }
    setMergeError(null);
    const currentIndex = candidates.findIndex((c) => c.id === candidate.id);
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
    const activeToken = tokenRef.current;
    if (!activeToken || loadingCompare || mergingRef.current || dismissingRef.current) return;

    const candidate = activeCandidateRef.current;
    const comp = comparisonRef.current;
    const keptId = survivingPersonIdRef.current;
    if (!candidate || !comp || !selectionIdsMatch(candidate, comp, keptId)) {
      setMergeError('The selected pair and comparison do not match. Please select the pair again.');
      return;
    }

    const plan = buildFieldResolutions(comp, keptId, fieldChoices, dateChoice);
    if (plan.missingConflicts.length > 0) {
      setMergeError(
        `Please choose which value is right for: ${plan.missingConflicts.map((f) => f.label).join(', ')}.`,
      );
      return;
    }
    if (plan.dateContradicts) {
      setMergeError('Birth and death dates conflict. Please choose the right dates before merging.');
      return;
    }
    const reason = justificationReason.trim();
    if (!reason) {
      setMergeError('Please write why these two records are the same person.');
      return;
    }

    const seq = compareSeqRef.current;
    const absorbedPersonId = keptId === comp.personA.id ? comp.personB.id : comp.personA.id;
    const survivingPerson = keptId === comp.personA.id ? comp.personA : comp.personB;
    const absorbedPerson = keptId === comp.personA.id ? comp.personB : comp.personA;
    const fieldResolutionsPayload = plan.resolutions;

    const sure = await ask({
      title: 'Combine these two records?',
      message: `“${personDisplayName(absorbedPerson, 'this record')}” will be joined into “${personDisplayName(survivingPerson, 'the record you chose to keep')}”. All parents, spouses, children, and family links move to the kept record, and the other record is closed. This cannot be undone.`,
      confirmLabel: 'Merge for good',
      danger: true,
    });
    if (sure === null) return;

    // Re-verify after the confirmation dialog that the active pair, comparison, and kept record have not changed.
    if (
      !mountedRef.current ||
      compareSeqRef.current !== seq ||
      mergingRef.current ||
      dismissingRef.current ||
      activeCandidateRef.current?.id !== candidate.id ||
      comparisonRef.current?.personA.id !== comp.personA.id ||
      comparisonRef.current?.personB.id !== comp.personB.id ||
      survivingPersonIdRef.current !== keptId ||
      !selectionIdsMatch(activeCandidateRef.current, comparisonRef.current, survivingPersonIdRef.current)
    ) {
      if (mountedRef.current) {
        setMergeError('The selected pair changed while the confirmation dialog was open. Nothing was merged.');
      }
      return;
    }

    const latestToken = tokenRef.current;
    if (!latestToken) return;

    mergingRef.current = true;
    setMerging(true);
    setMergeError(null);
    setNotice(null);

    try {
      await ApiClient.mergePersons(
        {
          survivingPersonId: keptId,
          mergedPersonId: absorbedPersonId,
          justificationReason: reason,
          survivingPersonVersion: survivingPerson.version,
          mergedPersonVersion: absorbedPerson.version,
          fieldResolutions: fieldResolutionsPayload,
        },
        latestToken,
      );
      if (!mountedRef.current) return;
      setNotice('Records merged successfully.');
      await fetchCandidates({ allowDuringMerge: true });
    } catch (err: unknown) {
      if (!mountedRef.current) return;
      setMergeError(plainError(err, 'Failed to execute merge'));
    } finally {
      mergingRef.current = false;
      if (mountedRef.current) {
        setMerging(false);
      }
    }
  };

  const idsMatch = selectionIdsMatch(activeCandidate, comparison, survivingPersonId);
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

  const resolutionPlan = comparison ? buildFieldResolutions(comparison, survivingPersonId, fieldChoices, dateChoice) : null;
  const missingConflicts = resolutionPlan?.missingConflicts ?? [];
  const materialConflicts = resolutionPlan?.materialConflicts ?? [];
  const singleSidedFields = resolutionPlan?.singleSidedFields ?? [];
  const dateContradicts = resolutionPlan?.dateContradicts ?? false;
  const showDateChoice = Boolean(dateContradicts || dateChoice !== null);
  const datesA = comparison ? datesOf(comparison.personA) : null;
  const datesB = comparison ? datesOf(comparison.personB) : null;
  const datesAValid = datesA ? !datesContradict(datesA) : false;
  const datesBValid = datesB ? !datesContradict(datesB) : false;

  const missingRequirements: string[] = [];
  if (!idsMatch) {
    missingRequirements.push('matching pair details');
  } else {
    for (const f of missingConflicts) missingRequirements.push(f.label);
    if (dateContradicts) missingRequirements.push('non-conflicting birth and death dates');
    if (!justificationReason.trim()) missingRequirements.push('a reason why they are the same person');
  }

  let mergeButtonLabel = 'Same person';
  if (merging) {
    mergeButtonLabel = 'Combining...';
  } else if (loadingCompare) {
    mergeButtonLabel = 'Loading comparison...';
  } else if (!idsMatch && comparison) {
    mergeButtonLabel = 'Same person — pair mismatch';
  } else if (missingConflicts.length === 1) {
    mergeButtonLabel = `Same person — choose ${missingConflicts[0].label}`;
  } else if (missingConflicts.length > 1) {
    mergeButtonLabel = `Same person — choose ${missingConflicts.length} details`;
  } else if (dateContradicts) {
    mergeButtonLabel = 'Same person — choose dates';
  } else if (!justificationReason.trim()) {
    mergeButtonLabel = 'Same person — add a reason';
  }

  const actionsDisabled = loadingCompare || merging || dismissing || !idsMatch;
  // A family branch may stand in the way of keeping this record; the server says so before the button is pressed.
  const branchRefusal = comparison
    ? comparison.branchRefusals?.[survivingPersonId === comparison.personB.id ? 'keepB' : 'keepA']
    : undefined;
  const mergeDisabled = actionsDisabled || bothClaimed || Boolean(branchRefusal) || missingConflicts.length > 0 || dateContradicts || !justificationReason.trim();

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
            a: comparison.personA.birthDateBs || (isPresent(comparison.personA.birthYearBs) ? `${comparison.personA.birthYearBs} BS` : 'Unavailable'),
            b: comparison.personB.birthDateBs || (isPresent(comparison.personB.birthYearBs) ? `${comparison.personB.birthYearBs} BS` : 'Unavailable'),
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
          ...(comparison.personA.deathDateBs || comparison.personB.deathDateBs || isPresent(comparison.personA.deathYearBs) || isPresent(comparison.personB.deathYearBs)
            ? [
                {
                  label: 'Date of death (BS)',
                  a: comparison.personA.deathDateBs || (isPresent(comparison.personA.deathYearBs) ? `${comparison.personA.deathYearBs} BS` : 'Unavailable'),
                  b: comparison.personB.deathDateBs || (isPresent(comparison.personB.deathYearBs) ? `${comparison.personB.deathYearBs} BS` : 'Unavailable'),
                },
              ]
            : []),
          ...(comparison.personA.deathPlace || comparison.personB.deathPlace
            ? [
                {
                  label: 'Death place',
                  a: comparison.personA.deathPlace || 'Unavailable',
                  b: comparison.personB.deathPlace || 'Unavailable',
                },
              ]
            : []),
          ...(comparison.personA.gotra || comparison.personB.gotra
            ? [
                {
                  label: 'Gotra',
                  a: comparison.personA.gotra || 'Unavailable',
                  b: comparison.personB.gotra || 'Unavailable',
                },
              ]
            : []),
          ...(comparison.personA.moolGhar || comparison.personB.moolGhar
            ? [
                {
                  label: 'Mool ghar',
                  a: comparison.personA.moolGhar || 'Unavailable',
                  b: comparison.personB.moolGhar || 'Unavailable',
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
        disabled={merging}
        onClick={() => {
          if (mergingRef.current) return;
          setTapped(c.id);
          setNotice(null);
          void selectCandidate(c);
        }}
        aria-current={selected ? 'true' : undefined}
        className={`block w-full rounded-[16px] p-3.5 text-left transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] disabled:cursor-not-allowed disabled:opacity-60 ${cardTone}`}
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
        {c.memberReport?.note && (
          <p className="mt-1 break-words text-xs leading-relaxed text-[#1F1A17]">
            Their note: {c.memberReport.note}
          </p>
        )}
      </button>
    );
  };

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Possible duplicate people"
        description="Pairs reported by family members are shown first, then the strongest matches. Compare the two people side by side, then choose whether they are the same person, different people, or skip if you are not sure."
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <Select
              aria-label="Filter duplicate status"
              value={statusFilter}
              disabled={merging}
              onChange={(e) => {
                // The same choice again asks for nothing new, so it must not drop the answer under way.
                if (mergingRef.current || e.target.value === statusFilter) return;
                listSeqRef.current += 1;
                resetSelection();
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
            <Button variant="outline" size="sm" disabled={merging} onClick={() => void fetchCandidates()}>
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
                <CardTitle className="text-sm">Pairs to check ({total})</CardTitle>
                <p className="mt-0.5 text-xs text-[#6B5F54]">Family reports first, then strongest matches</p>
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
            {total > PAGE_SIZE && (
              <nav
                aria-label="Pages of pairs"
                className="flex items-center justify-between gap-2 border-t border-[#EDE3CF] p-3"
              >
                <Button variant="outline" size="sm" disabled={page === 1 || merging || dismissing} onClick={() => setPage(page - 1)}>
                  Previous
                </Button>
                <span className="text-xs text-[#6B5F54]">
                  Page {page} of {Math.ceil(total / PAGE_SIZE)}
                </span>
                <Button
                  variant="outline"
                  size="sm"
                  disabled={page * PAGE_SIZE >= total || merging || dismissing}
                  onClick={() => setPage(page + 1)}
                >
                  Next
                </Button>
              </nav>
            )}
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
                        {activeCandidate.memberReport?.note && (
                          <p className="mt-1 break-words">Their note: {activeCandidate.memberReport.note}</p>
                        )}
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
                      disabled={actionsDisabled}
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

                      {branchRefusal && (
                        <Alert variant="error" title="Cannot combine these two records yet">
                          {branchRefusal}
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
                        <div className="space-y-4">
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
                                    disabled={merging || loadingCompare}
                                    checked={survivingPersonId === person.id}
                                    onChange={() => {
                                      if (mergingRef.current) return;
                                      setSurvivingPersonId(person.id);
                                      setDateChoice(null);
                                    }}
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

                          {(materialConflicts.length > 0 || showDateChoice || singleSidedFields.length > 0) && (
                            <section
                              aria-label="Resolve differing details"
                              className="space-y-4 rounded-[20px] border border-[#EDE3CF] bg-[#FAF8F5] p-4 sm:p-5"
                            >
                              <div className="space-y-1">
                                <h3 className="text-sm font-semibold text-[#1F1A17]">
                                  Which is right?
                                </h3>
                                <p className="text-xs text-[#574D44]">
                                  When both records have different details, pick the one to keep before combining them.
                                </p>
                              </div>

                              {materialConflicts.map((def) => {
                                const nameA = personDisplayName(comparison.personA, 'Person A');
                                const nameB = personDisplayName(comparison.personB, 'Person B');
                                const chosen = fieldChoices[def.key];
                                const valA = formatConflictValue(def, comparison.personA[def.prop]);
                                const valB = formatConflictValue(def, comparison.personB[def.prop]);
                                return (
                                  <fieldset
                                    key={def.key}
                                    className="space-y-2 rounded-[16px] bg-white p-3.5 shadow-warm"
                                  >
                                    <legend className="flex flex-wrap items-center gap-2 text-sm font-semibold text-[#1F1A17]">
                                      <span>{def.label} — Which is right?</span>
                                      {!chosen && <Badge variant="warning">Choose one</Badge>}
                                    </legend>
                                    <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
                                      {(
                                        [
                                          { side: 'a' as const, value: valA, owner: nameA, slot: 'Person A' },
                                          { side: 'b' as const, value: valB, owner: nameB, slot: 'Person B' },
                                        ]
                                      ).map((opt) => (
                                        <label
                                          key={opt.side}
                                          className={`flex min-h-[44px] min-w-0 cursor-pointer items-start gap-2.5 rounded-[12px] border p-3 transition-colors ${
                                            chosen === opt.side
                                              ? 'border-[#A8182D] bg-[#F9ECED]/60'
                                              : 'border-[#E2D5BC] bg-white hover:bg-[#FAF8F5]'
                                          }`}
                                        >
                                          <input
                                            type="radio"
                                            name={`conflict-${def.key}`}
                                            value={opt.side}
                                            disabled={merging || loadingCompare}
                                            checked={chosen === opt.side}
                                            onChange={() => {
                                              if (mergingRef.current) return;
                                              setFieldChoices((prev) => ({ ...prev, [def.key]: opt.side }));
                                              if (def.key === 'birth_year_bs' || def.key === 'death_year_bs' || def.key === 'living_status') {
                                                setDateChoice(null);
                                              }
                                              setMergeError(null);
                                            }}
                                            className="mt-1 h-4 w-4 shrink-0 accent-[#A8182D]"
                                          />
                                          <span className="min-w-0 flex-1 break-words">
                                            <span className="block text-sm font-semibold text-[#1F1A17]">
                                              {opt.value}
                                            </span>
                                            <span className="block text-xs text-[#6B5F54]">
                                              From <span lang="ne">{opt.owner}</span> ({opt.slot})
                                            </span>
                                          </span>
                                        </label>
                                      ))}
                                    </div>
                                  </fieldset>
                                );
                              })}

                              {showDateChoice && datesA && datesB && (
                                <fieldset className="space-y-2 rounded-[16px] border border-[#E7C2C8] bg-white p-3.5 shadow-warm">
                                  <legend className="flex flex-wrap items-center gap-2 text-sm font-semibold text-[#1F1A17]">
                                    <span>Birth and death dates — Which is right?</span>
                                    {dateContradicts && <Badge variant="danger">Dates conflict</Badge>}
                                  </legend>
                                  <p className="text-xs text-[#574D44]">
                                    Combining these records gives a death date earlier than the birth date. Choose which record’s dates to keep.
                                  </p>
                                  {!datesAValid && !datesBValid && (
                                    <Alert variant="error">
                                      Neither record has a valid birth and death date pair on its own. Fix the dates on the person record first.
                                    </Alert>
                                  )}
                                  <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
                                    {(
                                      [
                                        {
                                          side: 'a' as const,
                                          summary: formatDatesSummary(datesA),
                                          owner: personDisplayName(comparison.personA, 'Person A'),
                                          slot: 'Person A',
                                          valid: datesAValid,
                                        },
                                        {
                                          side: 'b' as const,
                                          summary: formatDatesSummary(datesB),
                                          owner: personDisplayName(comparison.personB, 'Person B'),
                                          slot: 'Person B',
                                          valid: datesBValid,
                                        },
                                      ]
                                    ).map((opt) => (
                                      <label
                                        key={opt.side}
                                        className={`flex min-h-[44px] min-w-0 items-start gap-2.5 rounded-[12px] border p-3 transition-colors ${
                                          !opt.valid
                                            ? 'cursor-not-allowed border-[#EDE3CF] bg-[#F3F0EB] opacity-70'
                                            : dateChoice === opt.side
                                            ? 'cursor-pointer border-[#A8182D] bg-[#F9ECED]/60'
                                            : 'cursor-pointer border-[#E2D5BC] bg-white hover:bg-[#FAF8F5]'
                                        }`}
                                      >
                                        <input
                                          type="radio"
                                          name="conflict-dates"
                                          value={opt.side}
                                          disabled={merging || loadingCompare || !opt.valid}
                                          checked={dateChoice === opt.side}
                                          onChange={() => {
                                            if (mergingRef.current || !opt.valid) return;
                                            setDateChoice(opt.side);
                                            setMergeError(null);
                                          }}
                                          className="mt-1 h-4 w-4 shrink-0 accent-[#A8182D]"
                                        />
                                        <span className="min-w-0 flex-1 break-words">
                                          <span className="block text-sm font-semibold text-[#1F1A17]">
                                            {opt.summary}
                                          </span>
                                          <span className="block text-xs text-[#6B5F54]">
                                            From <span lang="ne">{opt.owner}</span> ({opt.slot})
                                            {!opt.valid ? ' · Invalid dates' : ''}
                                          </span>
                                        </span>
                                      </label>
                                    ))}
                                  </div>
                                </fieldset>
                              )}

                              {singleSidedFields.length > 0 && (
                                <div className="space-y-2 border-t border-[#EDE3CF] pt-3">
                                  <p className="text-xs font-semibold text-[#574D44]">
                                    Already filled from the only record that has a value:
                                  </p>
                                  {singleSidedFields.map(({ def, side }) => {
                                    const owner =
                                      side === 'a'
                                        ? personDisplayName(comparison.personA, 'Person A')
                                        : personDisplayName(comparison.personB, 'Person B');
                                    const slot = side === 'a' ? 'Person A' : 'Person B';
                                    const value = formatConflictValue(
                                      def,
                                      side === 'a'
                                        ? comparison.personA[def.prop]
                                        : comparison.personB[def.prop],
                                    );
                                    return (
                                      <fieldset
                                        key={def.key}
                                        className="rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5"
                                      >
                                        <legend className="text-xs font-semibold text-[#3D352E]">
                                          {def.label}
                                        </legend>
                                        <label className="mt-1 flex min-h-[44px] min-w-0 items-center gap-2.5 sm:min-h-0">
                                          <input
                                            type="radio"
                                            name={`single-${def.key}`}
                                            value={side}
                                            checked
                                            readOnly
                                            disabled={merging || loadingCompare}
                                            className="h-4 w-4 shrink-0 accent-[#A8182D]"
                                          />
                                          <span className="min-w-0 break-words text-xs text-[#1F1A17]">
                                            <strong className="font-semibold">{value}</strong>{' '}
                                            <span className="text-[#6B5F54]">
                                              from <span lang="ne">{owner}</span> ({slot}) — kept automatically
                                            </span>
                                          </span>
                                        </label>
                                      </fieldset>
                                    );
                                  })}
                                </div>
                              )}
                            </section>
                          )}
                        </div>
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
                            disabled={merging || loadingCompare}
                            placeholder="Write briefly how you know these two records are the same person..."
                            value={justificationReason}
                            onChange={(e) => setJustificationReason(e.target.value)}
                            className="bg-white text-sm"
                          />
                        </div>

                        {missingRequirements.length > 0 && !bothClaimed && (
                          <p role="status" className="break-words text-xs font-medium text-[#543C12]">
                            Still needed before combining: {missingRequirements.join(', ')}.
                          </p>
                        )}

                        <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                          <div className="space-y-1">
                            <Button
                              type="submit"
                              variant="primary"
                              size="md"
                              className="w-full"
                              disabled={mergeDisabled}
                            >
                              {mergeButtonLabel}
                            </Button>
                            <p className="text-xs text-slate-600">
                              Combines both records (cannot be undone).
                            </p>
                          </div>

                          <div className="space-y-1">
                            <Input
                              aria-label="Why they are different people (optional)"
                              placeholder="Why different? (optional)"
                              maxLength={300}
                              value={dismissReason}
                              disabled={actionsDisabled}
                              onChange={(e) => setDismissReason(e.target.value)}
                            />
                            <Button
                              type="button"
                              variant="secondary"
                              size="md"
                              className="w-full"
                              onClick={() => void handleDismiss()}
                              disabled={actionsDisabled}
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
                              disabled={actionsDisabled}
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
