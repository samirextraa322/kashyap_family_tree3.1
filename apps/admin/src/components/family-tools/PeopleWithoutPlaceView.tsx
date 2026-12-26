'use client';

import React, { useMemo, useRef, useState } from 'react';
import {
  ArrowRight,
  Info,
  Search,
  UserCheck,
  UserPlus,
  Users,
} from 'lucide-react';
import { Monogram } from '../Monogram';
import { useReveal } from '../useReveal';
import {
  Alert,
  Badge,
  Button,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Tabs,
} from '../ui';
import { cn } from '../../lib/format';
import {
  asArray,
  cleanText,
  displayName,
  FamilyBreadcrumb,
  getActionSuccessMessage,
  getErrorMessage,
  isActionFailure,
  LoadingBlock,
} from './shared';
import type {
  PeopleWithoutPlaceViewProps,
  PlacementRelation,
  RelativeOption,
  UnplacedPerson,
} from './types';

type ActiveTab = 'waiting' | 'friends';

const RELATION_OPTIONS: Array<{ id: PlacementRelation; label: string }> = [
  { id: 'child', label: 'Child' },
  { id: 'spouse', label: 'Spouse' },
  { id: 'parent', label: 'Parent' },
  { id: 'sibling', label: 'Brother or sister' },
  { id: 'distant', label: 'Distant relative' },
];

function relationSentence(
  relation: PlacementRelation,
  personName: string,
  relativeName: string,
  intermediateLabel?: string | null,
): string {
  switch (relation) {
    case 'child':
      return `${personName} is the child of ${relativeName}`;
    case 'spouse':
      return `${personName} is the spouse of ${relativeName}`;
    case 'parent':
      return `${personName} is the parent of ${relativeName}`;
    case 'sibling':
      return `${personName} is the brother or sister of ${relativeName}`;
    case 'distant': {
      const via = cleanText(intermediateLabel);
      return via
        ? `${personName} is a distant relative of ${relativeName} (via ${via})`
        : `${personName} is a distant relative of ${relativeName}`;
    }
  }
}

export function PeopleWithoutPlaceView({
  familyName,
  waiting,
  friendsAndMit,
  relativeOptions,
  loading = false,
  error,
  onRetry,
  onSearchRelatives,
  onPlacePerson,
  onKeepAsFriendOrMit,
}: PeopleWithoutPlaceViewProps) {
  const safeWaiting = asArray(waiting).filter((p) => Boolean(p && p.id));
  const safeFriends = asArray(friendsAndMit).filter((p) => Boolean(p && p.id));
  const safeRelatives = asArray(relativeOptions).filter((r) => Boolean(r && r.id));

  const [tab, setTab] = useState<ActiveTab>('waiting');
  const [selectedId, setSelectedId] = useState<string | null>(
    safeWaiting[0]?.id ?? null,
  );
  const [tappedId, setTappedId] = useState<string | null>(null);
  const detailsRef = useReveal<HTMLDivElement>(tappedId);

  const [draft, setDraft] = useState<{
    personId: string | null;
    relativeId: string | null;
    relation: PlacementRelation | null;
    middleLabel: string;
  }>({
    personId: null,
    relativeId: null,
    relation: null,
    middleLabel: '',
  });

  const [pickerOpen, setPickerOpen] = useState(false);
  const [relativeQuery, setRelativeQuery] = useState('');

  const [confirmKind, setConfirmKind] = useState<'place' | 'friend' | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const inFlightRef = useRef(false);

  const currentList = tab === 'waiting' ? safeWaiting : safeFriends;

  const activePerson: UnplacedPerson | null = useMemo(() => {
    if (tab === 'friends') {
      if (selectedId) {
        const hit = safeFriends.find((p) => p.id === selectedId);
        if (hit) return hit;
      }
      return null;
    }
    if (selectedId) {
      const hit = safeWaiting.find((p) => p.id === selectedId);
      if (hit) return hit;
    }
    return safeWaiting[0] ?? null;
  }, [safeFriends, safeWaiting, selectedId, tab]);

  const isCurrentDraft = Boolean(activePerson && draft.personId === activePerson.id);
  const relativeId = isCurrentDraft ? draft.relativeId : null;
  const relation: PlacementRelation | null = isCurrentDraft ? draft.relation : null;
  const middleLabel = isCurrentDraft ? draft.middleLabel : '';

  const activeRelative: RelativeOption | null = useMemo(() => {
    if (!relativeId) return null;
    return safeRelatives.find((r) => r.id === relativeId) ?? null;
  }, [relativeId, safeRelatives]);

  const filteredRelatives = useMemo(() => {
    const q = relativeQuery.trim().toLowerCase();
    if (!q) return safeRelatives;
    return safeRelatives.filter((r) => {
      const hay = [r.name, r.branchName, r.lifeYears]
        .filter((s): s is string => typeof s === 'string')
        .join(' ')
        .toLowerCase();
      return hay.indexOf(q) >= 0;
    });
  }, [relativeQuery, safeRelatives]);

  const personName = activePerson ? displayName(activePerson.name) : '';
  const inviterName = activePerson ? displayName(activePerson.invitedByName, 'the inviter') : '';
  const relativeName = activeRelative ? displayName(activeRelative.name) : '';
  const targetBranchName = activeRelative
    ? cleanText(activeRelative.branchName) || 'the same branch'
    : 'the selected branch';
  const isDistant = relation === 'distant';
  const pathMiddleText = cleanText(middleLabel) || 'name not known';
  const currentRelationSentence =
    activePerson && activeRelative && relation
      ? relationSentence(relation, personName, relativeName, isDistant ? pathMiddleText : null)
      : '';

  const canPlace = Boolean(activePerson && activeRelative && relation && !submitting);

  const placeButtonLabel = !activeRelative
    ? 'Choose a relative'
    : !relation
    ? 'Choose how they are related'
    : isDistant
    ? `Send to ${targetBranchName} for confirmation`
    : `Place in ${targetBranchName}`;

  const handleSelectPerson = (person: UnplacedPerson) => {
    if (person.id !== activePerson?.id) {
      setDraft({
        personId: person.id,
        relativeId: null,
        relation: null,
        middleLabel: '',
      });
      setRelativeQuery('');
      setPickerOpen(false);
      setConfirmKind(null);
    }
    setSelectedId(person.id);
    setTappedId(person.id);
    setActionError(null);
    setSuccessMessage(null);
  };

  const handleTabChange = (next: ActiveTab) => {
    setTab(next);
    setTappedId(null);
    setActionError(null);
    setSelectedId(next === 'waiting' ? safeWaiting[0]?.id ?? null : null);
    setDraft({
      personId: null,
      relativeId: null,
      relation: null,
      middleLabel: '',
    });
    setRelativeQuery('');
    setPickerOpen(false);
    setConfirmKind(null);
  };

  const handleRelativeSearchChange = (value: string) => {
    setRelativeQuery(value);
    if (onSearchRelatives) onSearchRelatives(value);
  };

  const handleConfirmPlace = async () => {
    if (inFlightRef.current || !activePerson || !activeRelative || !relation) return;
    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const res = await onPlacePerson({
        personId: activePerson.id,
        relativeId: activeRelative.id,
        relation,
        intermediateLabel: isDistant ? pathMiddleText : null,
      });
      if (isActionFailure(res)) {
        setActionError(
          cleanText(res.error) ||
            `We could not save this link. ${personName} is still in the waiting list and can keep chatting with ${inviterName}. Please try again.`,
        );
        return;
      }
      setConfirmKind(null);
      setDraft({
        personId: null,
        relativeId: null,
        relation: null,
        middleLabel: '',
      });
      setSuccessMessage(
        getActionSuccessMessage(
          res,
          isDistant
            ? `Sent ${personName} to ${targetBranchName} for a second yes.`
            : `${personName} has been placed in ${targetBranchName}.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          `We could not save this link. ${personName} is still in the waiting list and can keep chatting with ${inviterName}. Please try again.`,
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmitting(false);
    }
  };

  const handleConfirmFriend = async () => {
    if (inFlightRef.current || !activePerson) return;
    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const res = await onKeepAsFriendOrMit(activePerson.id);
      if (isActionFailure(res)) {
        setActionError(
          cleanText(res.error) ||
            `We could not save this choice. ${personName} is still in the waiting list. Please try again.`,
        );
        return;
      }
      setConfirmKind(null);
      setDraft({
        personId: null,
        relativeId: null,
        relation: null,
        middleLabel: '',
      });
      setSuccessMessage(
        getActionSuccessMessage(
          res,
          `${personName} is kept as a close friend / mit. You can find a place in the tree later anytime.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          `We could not save this choice. ${personName} is still in the waiting list. Please try again.`,
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmitting(false);
    }
  };

  return (
    <PageContainer>
      <FamilyBreadcrumb
        familyName={familyName}
        items={['People Without a Place']}
      />

      <PageHeader
        title="People without a place"
        description="Find each person’s place in the tree, or keep close family friends and mit without a branch link."
      />

      <Tabs<ActiveTab>
        ariaLabel="People without a place lists"
        value={tab}
        onChange={handleTabChange}
        items={[
          { id: 'waiting', label: 'Waiting for a place', count: safeWaiting.length },
          { id: 'friends', label: 'Close friends & mit', count: safeFriends.length },
        ]}
      />

      {successMessage && <Alert variant="success">{successMessage}</Alert>}

      {error && (
        <ErrorState
          title="We could not load people without a place"
          message={error}
          onRetry={onRetry}
        />
      )}

      {actionError && !confirmKind && (
        <ErrorState
          title="We could not save this link"
          message={actionError}
          onRetry={onRetry}
        />
      )}

      {loading ? (
        <LoadingBlock label="Loading people waiting for a place…" />
      ) : !error && tab === 'waiting' && safeWaiting.length === 0 ? (
        <div id="panel-waiting" role="tabpanel" aria-labelledby="tab-waiting">
          <EmptyState
            icon={UserCheck}
            title="Everyone has a place."
            description="No new relatives are waiting to be placed right now. Close friends and mit remain visible under their tab."
          />
        </div>
      ) : !error && tab === 'friends' && safeFriends.length === 0 ? (
        <div id="panel-friends" role="tabpanel" aria-labelledby="tab-friends">
          <EmptyState
            icon={Users}
            title="No close friends or mit listed yet."
            description="Anyone kept outside the bloodline tree will appear here and can be placed later anytime."
          />
        </div>
      ) : !error && (
        <div
          id={`panel-${tab}`}
          role="tabpanel"
          aria-labelledby={`tab-${tab}`}
          className="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,0.95fr)_minmax(0,1.2fr)] lg:items-start"
        >
          {/* Left queue (never shows phone number or email) */}
          <div className="min-w-0 space-y-4">
            <ul className="space-y-3" aria-label={tab === 'waiting' ? 'Waiting for a place' : 'Close friends and mit'}>
              {currentList.map((person) => {
                const selected = activePerson?.id === person.id;
                const name = displayName(person.name);
                const meta = [
                  cleanText(person.invitedByName)
                    ? `Invited by ${cleanText(person.invitedByName)}`
                    : 'Inviter not recorded',
                  cleanText(person.invitedAgoLabel),
                ]
                  .filter(Boolean)
                  .join(' · ');

                return (
                  <li key={person.id}>
                    <button
                      type="button"
                      aria-current={selected ? 'true' : undefined}
                      onClick={() => handleSelectPerson(person)}
                      className={cn(
                        'block w-full rounded-[18px] p-4 text-left transition-colors',
                        'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
                        selected
                          ? 'bg-[#F9ECED] ring-1 ring-[#A8182D]/40'
                          : 'bg-[#F3F0EB] hover:bg-[#EAE5DC]',
                      )}
                    >
                      <div className="flex items-start justify-between gap-3">
                        <div className="flex min-w-0 items-start gap-3">
                          <Monogram name={name} seed={person.id} size="md" />
                          <div className="min-w-0">
                            <p className="break-words text-sm font-bold text-[#1F1A17]">{name}</p>
                            <p className="mt-0.5 break-words text-xs text-[#574D44]">{meta}</p>
                          </div>
                        </div>
                        {selected ? (
                          <Badge variant="danger" className="shrink-0">
                            Selected
                          </Badge>
                        ) : cleanText(person.tagLabel) ? (
                          <Badge variant="neutral" className="shrink-0 bg-white">
                            {person.tagLabel}
                          </Badge>
                        ) : tab === 'friends' ? (
                          <Badge variant="neutral" className="shrink-0 bg-white">
                            Mit
                          </Badge>
                        ) : null}
                      </div>

                      {cleanText(person.note) && (
                        <p className="mt-3 break-words text-xs leading-relaxed text-[#574D44]">
                          “{person.note}”
                        </p>
                      )}
                    </button>
                  </li>
                );
              })}
            </ul>

            <div className="rounded-[18px] bg-[#F3F0EB] p-4 text-xs leading-relaxed text-[#574D44]">
              Until placed, these people cannot browse the family tree. They can chat with the
              person who invited them and see events when invited by name.
            </div>
          </div>

          {/* Right panel: How are they related? */}
          <div ref={detailsRef} className="min-w-0 scroll-mt-20">
            {!activePerson ? (
              <div className="rounded-[24px] bg-[#F3F0EB] p-6 text-center">
                <p className="text-sm font-semibold text-[#1F1A17]">
                  Select a person to view details
                </p>
                <p className="mt-1 text-xs text-[#574D44]">
                  You can find a place in the tree for any friend or mit later anytime.
                </p>
              </div>
            ) : (
              <section
                aria-labelledby="place-panel-heading"
                className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
              >
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="flex min-w-0 items-center gap-3">
                    <Monogram name={personName} seed={activePerson.id} size="lg" />
                    <div className="min-w-0">
                      <h2
                        id="place-panel-heading"
                        className="text-lg font-bold text-[#1F1A17]"
                      >
                        How are they related?
                      </h2>
                      <p className="mt-0.5 break-words text-xs text-[#574D44]">
                        Find the right place for <strong>{personName}</strong> · invited by{' '}
                        {inviterName}
                      </p>
                    </div>
                  </div>
                  {cleanText(activePerson.waitingLabel) && (
                    <Badge variant="neutral" className="shrink-0 bg-white">
                      {activePerson.waitingLabel}
                    </Badge>
                  )}
                </div>

                {/* Step 1: Pick relative */}
                <div className="space-y-3 rounded-[18px] bg-white p-4 shadow-warm">
                  <div className="flex items-center gap-2.5">
                    <span
                      aria-hidden="true"
                      className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#F9ECED] text-xs font-bold text-[#A8182D]"
                    >
                      1
                    </span>
                    <h3 className="min-w-0 break-words text-sm font-bold text-[#1F1A17]">
                      Pick a relative {personName} connects to
                    </h3>
                  </div>

                  {activeRelative ? (
                    <div className="flex flex-wrap items-center justify-between gap-3 rounded-[14px] bg-[#FAF8F5] px-3.5 py-2.5">
                      <div className="flex min-w-0 items-center gap-3">
                        <Monogram name={relativeName} seed={activeRelative.id} size="sm" />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {relativeName}
                          </p>
                          {(cleanText(activeRelative.branchName) ||
                            cleanText(activeRelative.lifeYears)) && (
                            <p className="break-words text-xs text-[#6B5F54]">
                              {[
                                cleanText(activeRelative.branchName),
                                cleanText(activeRelative.lifeYears),
                              ]
                                .filter(Boolean)
                                .join(' · ')}
                            </p>
                          )}
                        </div>
                      </div>
                      <button
                        type="button"
                        disabled={submitting || safeRelatives.length === 0}
                        onClick={() => {
                          setRelativeQuery('');
                          setPickerOpen(true);
                        }}
                        className="inline-flex min-h-[44px] items-center rounded-full px-3 text-xs font-semibold text-[#A8182D] hover:bg-[#F9ECED] disabled:opacity-50 sm:min-h-[34px]"
                      >
                        Change
                      </button>
                    </div>
                  ) : safeRelatives.length > 0 ? (
                    <div className="flex flex-wrap items-center justify-between gap-3 rounded-[14px] bg-[#FAF8F5] px-3.5 py-2.5">
                      <p className="min-w-0 break-words text-sm text-[#574D44]">
                        No relative chosen yet.
                      </p>
                      <button
                        type="button"
                        disabled={submitting}
                        onClick={() => {
                          setRelativeQuery('');
                          setPickerOpen(true);
                        }}
                        className="inline-flex min-h-[44px] shrink-0 items-center rounded-full bg-[#F9ECED] px-3.5 text-xs font-semibold text-[#A8182D] hover:bg-[#F3DFE2] disabled:opacity-50 sm:min-h-[34px]"
                      >
                        Choose a relative
                      </button>
                    </div>
                  ) : (
                    <div className="rounded-[14px] bg-[#FAF8F5] p-3.5 text-sm text-[#574D44]">
                      No relatives are available to pick yet. You can keep {personName} as a close
                      friend / mit for now.
                    </div>
                  )}
                </div>

                {/* Step 2: Relation */}
                <fieldset className="space-y-3 rounded-[18px] bg-white p-4 shadow-warm">
                  <div className="flex items-center gap-2.5">
                    <span
                      aria-hidden="true"
                      className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#F9ECED] text-xs font-bold text-[#A8182D]"
                    >
                      2
                    </span>
                    <legend className="min-w-0 break-words text-sm font-bold text-[#1F1A17]">
                      How is {personName} related to {relativeName || 'the chosen relative'}?
                    </legend>
                  </div>

                  <div className="flex flex-wrap gap-2">
                    {RELATION_OPTIONS.map((option) => {
                      const active = relation === option.id;
                      return (
                        <button
                          key={option.id}
                          type="button"
                          aria-pressed={active}
                          disabled={submitting}
                          onClick={() => {
                            if (!activePerson) return;
                            setDraft((prev) => ({
                              personId: activePerson.id,
                              relativeId: prev.personId === activePerson.id ? prev.relativeId : null,
                              relation: option.id,
                              middleLabel: prev.personId === activePerson.id ? prev.middleLabel : '',
                            }));
                          }}
                          className={cn(
                            'inline-flex min-h-[44px] items-center rounded-full px-4 py-2 text-xs font-semibold transition-colors sm:min-h-[36px]',
                            'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
                            active
                              ? 'bg-[#A8182D] text-white shadow-warm'
                              : 'bg-[#F3F0EB] text-[#3D352E] hover:bg-[#E9E3DA]',
                          )}
                        >
                          {option.label}
                        </button>
                      );
                    })}
                  </div>

                  {currentRelationSentence && (
                    <p className="break-words rounded-[14px] bg-[#FAF8F5] px-3.5 py-2.5 text-xs font-semibold text-[#1F1A17]">
                      {currentRelationSentence}.
                    </p>
                  )}

                  {isDistant && (
                    <div className="space-y-3 pt-1">
                      <div className="flex flex-wrap items-center gap-2 rounded-[14px] bg-[#FAF8F5] px-3.5 py-3 text-xs">
                        <span className="rounded-full bg-white px-3 py-1 font-semibold text-[#1F1A17] shadow-warm">
                          {relativeName || 'Relative'}
                        </span>
                        <ArrowRight
                          className="h-3.5 w-3.5 shrink-0 text-[#C5A25D]"
                          strokeWidth={1.65}
                          aria-hidden="true"
                        />
                        <span className="rounded-full border border-dashed border-[#C5A25D] bg-white px-3 py-1 font-medium text-[#574D44]">
                          {pathMiddleText}
                        </span>
                        <ArrowRight
                          className="h-3.5 w-3.5 shrink-0 text-[#C5A25D]"
                          strokeWidth={1.65}
                          aria-hidden="true"
                        />
                        <span className="rounded-full bg-[#F9ECED] px-3 py-1 font-semibold text-[#8A1224]">
                          {personName}
                        </span>
                      </div>

                      <Field
                        label="Link in between (optional)"
                        htmlFor="place-middle-label"
                        hint='A forgotten name stays “name not known” until an elder fills it in. Nothing is invented.'
                      >
                        <Input
                          id="place-middle-label"
                          type="text"
                          maxLength={120}
                          disabled={submitting}
                          placeholder="name not known"
                          value={middleLabel}
                          onChange={(e) => {
                            if (!activePerson) return;
                            const value = e.target.value;
                            setDraft((prev) => ({
                              personId: activePerson.id,
                              relativeId: prev.personId === activePerson.id ? prev.relativeId : null,
                              relation: prev.personId === activePerson.id ? prev.relation : null,
                              middleLabel: value,
                            }));
                          }}
                        />
                      </Field>
                    </div>
                  )}
                </fieldset>

                {/* Step 3: Branch after placing */}
                <div className="flex flex-wrap items-start justify-between gap-3 rounded-[18px] bg-white p-4 shadow-warm">
                  <div className="flex min-w-0 items-start gap-2.5">
                    <span
                      aria-hidden="true"
                      className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#F9ECED] text-xs font-bold text-[#A8182D]"
                    >
                      3
                    </span>
                    <div className="min-w-0">
                      <h3 className="text-sm font-bold text-[#1F1A17]">
                        Branch after placing
                      </h3>
                      <p className="mt-0.5 break-words text-xs text-[#574D44]">
                        {activeRelative ? (
                          <>
                            Follows {relativeName} into <strong>{targetBranchName}</strong>
                          </>
                        ) : (
                          'Choose a relative in step 1 to see the branch.'
                        )}
                      </p>
                    </div>
                  </div>
                  {isDistant && (
                    <Badge variant="warning" className="shrink-0">
                      Needs 2nd yes
                    </Badge>
                  )}
                </div>

                {/* Second yes note */}
                <p className="flex items-start gap-2 text-xs leading-relaxed text-[#574D44]">
                  <Info
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <span className="min-w-0 break-words">
                    {isDistant
                      ? `Because this is a distant relation, ${inviterName} or a closer relative confirms once more before ${personName} joins the tree.`
                      : activeRelative && relation
                      ? `You will confirm once more before placing ${personName} in ${targetBranchName}.`
                      : `Choose a relative and how they are related before placing ${personName}.`}
                  </span>
                </p>

                {/* Action buttons */}
                <div className="flex flex-col gap-2.5 pt-1 sm:flex-row">
                  <Button
                    variant="primary"
                    size="md"
                    disabled={!canPlace}
                    onClick={() => {
                      setActionError(null);
                      setConfirmKind('place');
                    }}
                    className="flex-1"
                  >
                    {placeButtonLabel}
                  </Button>
                  {tab === 'waiting' && (
                    <Button
                      variant="outline"
                      size="md"
                      disabled={submitting}
                      onClick={() => {
                        setActionError(null);
                        setConfirmKind('friend');
                      }}
                      className="sm:shrink-0"
                    >
                      Keep as friend / mit
                    </Button>
                  )}
                </div>
              </section>
            )}
          </div>
        </div>
      )}

      {/* Relative picker dialog */}
      <Dialog
        open={pickerOpen}
        onClose={() => {
          setPickerOpen(false);
          setRelativeQuery('');
        }}
        title="Pick a relative"
        description={
          activePerson
            ? `Choose who ${personName} connects to in the family tree.`
            : 'Choose a relative in the family tree.'
        }
        variant="dialog"
        size="md"
        closeLabel="Close relative picker"
      >
        <div className="space-y-4">
          <Field label="Find a relative" htmlFor="place-relative-search">
            <div className="relative">
              <Search
                className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <Input
                id="place-relative-search"
                type="search"
                placeholder="Search by name or branch…"
                value={relativeQuery}
                onChange={(e) => handleRelativeSearchChange(e.target.value)}
                className="pl-10"
              />
            </div>
          </Field>

          {filteredRelatives.length === 0 ? (
            <p className="rounded-[14px] bg-[#F3F0EB] px-4 py-6 text-center text-sm text-[#574D44]">
              {relativeQuery.trim()
                ? `No relatives match “${relativeQuery.trim()}”.`
                : 'No relatives available yet.'}
            </p>
          ) : (
            <ul className="space-y-2">
              {filteredRelatives.map((rel) => {
                const chosen = activeRelative?.id === rel.id;
                return (
                  <li key={rel.id}>
                    <button
                      type="button"
                      onClick={() => {
                        if (activePerson) {
                          setDraft((prev) => ({
                            personId: activePerson.id,
                            relativeId: rel.id,
                            relation: prev.personId === activePerson.id ? prev.relation : null,
                            middleLabel: prev.personId === activePerson.id ? prev.middleLabel : '',
                          }));
                        }
                        setPickerOpen(false);
                        setRelativeQuery('');
                      }}
                      className={cn(
                        'flex min-h-[56px] w-full items-center justify-between gap-3 rounded-[14px] px-3.5 py-2.5 text-left transition-colors',
                        'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
                        chosen
                          ? 'bg-[#F9ECED] ring-1 ring-[#A8182D]/40'
                          : 'bg-[#F3F0EB] hover:bg-[#E9E3DA]',
                      )}
                    >
                      <div className="flex min-w-0 items-center gap-3">
                        <Monogram name={displayName(rel.name, '?')} seed={rel.id} size="sm" />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {displayName(rel.name)}
                          </p>
                          {(cleanText(rel.branchName) || cleanText(rel.lifeYears)) && (
                            <p className="break-words text-xs text-[#574D44]">
                              {[cleanText(rel.branchName), cleanText(rel.lifeYears)]
                                .filter(Boolean)
                                .join(' · ')}
                            </p>
                          )}
                        </div>
                      </div>
                      <Badge variant={chosen ? 'danger' : 'neutral'} className="shrink-0">
                        {chosen ? 'Selected' : 'Choose'}
                      </Badge>
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>
      </Dialog>

      {/* Final confirmation dialog */}
      <Dialog
        open={confirmKind !== null}
        onClose={() => {
          if (!submitting) setConfirmKind(null);
        }}
        title={
          confirmKind === 'friend'
            ? `Keep ${personName} as friend / mit?`
            : isDistant
            ? `Send ${personName} for a second yes?`
            : `Place ${personName} in ${targetBranchName}?`
        }
        description="Review the details below before saving."
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submitting}
              onClick={() => setConfirmKind(null)}
            >
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={submitting}
              onClick={() =>
                void (confirmKind === 'friend' ? handleConfirmFriend() : handleConfirmPlace())
              }
            >
              {submitting
                ? 'Saving…'
                : confirmKind === 'friend'
                ? 'Yes, keep as friend / mit'
                : isDistant
                ? 'Yes, send for confirmation'
                : 'Yes, place in branch'}
            </Button>
          </>
        }
      >
        <div className="space-y-3 text-sm text-[#3D352E]">
          {actionError && <Alert variant="error">{actionError}</Alert>}

          {confirmKind === 'place' && activePerson && activeRelative && relation && (
            <>
              <dl className="space-y-2">
                <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
                  <dt className="text-[#574D44]">Person</dt>
                  <dd className="break-words font-semibold text-[#1F1A17]">{personName}</dd>
                </div>
                <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
                  <dt className="text-[#574D44]">Connected to</dt>
                  <dd className="break-words font-semibold text-[#1F1A17]">{relativeName}</dd>
                </div>
                <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
                  <dt className="text-[#574D44]">Relation</dt>
                  <dd className="break-words font-semibold text-[#1F1A17]">
                    {currentRelationSentence}
                  </dd>
                </div>
                <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#E7F0E6] px-3.5 py-2.5">
                  <dt className="text-[#2B5930]">Branch</dt>
                  <dd className="break-words font-semibold text-[#1D3D21]">{targetBranchName}</dd>
                </div>
              </dl>
              <p className="text-xs leading-relaxed text-[#574D44]">
                {isDistant
                  ? `${inviterName} or a closer relative confirms once more before ${personName} joins the tree. Nothing is invented for missing names.`
                  : `${personName} joins ${targetBranchName}. You can correct this later if needed.`}
              </p>
            </>
          )}

          {confirmKind === 'friend' && activePerson && (
            <div className="space-y-2.5">
              <div className="flex items-start gap-2 rounded-[14px] bg-[#F3F0EB] p-3.5 text-sm text-[#3D352E]">
                <UserPlus
                  className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <p>
                  <strong>{personName}</strong> stays outside the bloodline tree and sees events
                  only when invited by name.
                </p>
              </div>
              <p className="text-xs leading-relaxed text-[#574D44]">
                {inviterName} is told. You can find a place in the tree for {personName} later
                anytime.
              </p>
            </div>
          )}
        </div>
      </Dialog>
    </PageContainer>
  );
}
