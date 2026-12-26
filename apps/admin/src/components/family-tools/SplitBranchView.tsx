'use client';

import React, { useMemo, useRef, useState } from 'react';
import {
  ArrowLeft,
  Check,
  GitBranch,
  Info,
  Lock,
  Search,
  Users,
} from 'lucide-react';
import { Monogram } from '../Monogram';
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
  Skeleton,
} from '../ui';
import { cn } from '../../lib/format';
import {
  asArray,
  cleanText,
  displayName,
  FamilyBreadcrumb,
  formatBreakdownSentence,
  formatPeopleCount,
  getActionSuccessMessage,
  getErrorMessage,
  isActionFailure,
  LoadingBlock,
  safeCount,
} from './shared';
import type {
  AdultMember,
  SplitAncestorOption,
  SplitBranchViewProps,
} from './types';

function sameName(a: string, b: string): boolean {
  return a.trim().toLowerCase() === b.trim().toLowerCase();
}

export function SplitBranchView({
  familyName,
  sharedAncestorsLabel,
  ancestors,
  selectedAncestorId,
  onSelectAncestor,
  preview,
  previewLoading = false,
  previewError,
  onRetryPreview,
  adminCandidates,
  existingBranchNames,
  initialBranchName = '',
  initialAdminIds,
  loading = false,
  error,
  onRetry,
  onCancel,
  onSplitBranch,
}: SplitBranchViewProps) {
  const safeAncestors = asArray(ancestors);
  const safeCandidates = asArray(adminCandidates);
  const safeExistingNames = asArray(existingBranchNames);

  const [internalAncestorId, setInternalAncestorId] = useState<string | null>(
    selectedAncestorId ?? null,
  );
  const activeAncestorId =
    selectedAncestorId !== undefined ? selectedAncestorId : internalAncestorId;

  const [branchName, setBranchName] = useState(initialBranchName);
  const [adminIds, setAdminIds] = useState<string[]>(() =>
    asArray(initialAdminIds).slice(0, 2),
  );
  const [pickerSlot, setPickerSlot] = useState<0 | 1 | null>(null);
  const [pickerQuery, setPickerQuery] = useState('');
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const inFlightRef = useRef(false);

  const selectedAncestor: SplitAncestorOption | null = useMemo(() => {
    if (!activeAncestorId) return null;
    return safeAncestors.find((a) => a && a.id === activeAncestorId) ?? null;
  }, [activeAncestorId, safeAncestors]);

  const matchingPreview =
    preview && selectedAncestor && preview.ancestorId === selectedAncestor.id
      ? preview
      : null;

  const movingCount = matchingPreview ? safeCount(matchingPreview.totalMoving) : null;
  const childLines = matchingPreview ? asArray(matchingPreview.childLines) : [];
  const blockedReason = matchingPreview ? cleanText(matchingPreview.blockedReason) : '';

  const trimmedBranchName = branchName.trim();
  const duplicateName =
    trimmedBranchName.length > 0 &&
    safeExistingNames.some(
      (existing) => typeof existing === 'string' && sameName(existing, trimmedBranchName),
    );

  const nameError =
    branchName.length > 0 && !trimmedBranchName
      ? 'Please enter a name for the new branch.'
      : duplicateName
      ? 'Please choose a different name for this branch.'
      : null;

  const pickedAdmins = useMemo(() => {
    return [0, 1].map((slot) => {
      const id = adminIds[slot];
      if (!id) return null;
      return safeCandidates.find((c) => c && c.id === id) ?? null;
    });
  }, [adminIds, safeCandidates]);

  const validPickedAdmins: AdultMember[] = pickedAdmins.filter(
    (person): person is AdultMember => person !== null,
  );

  const isPrivateAncestor = Boolean(selectedAncestor?.isInPrivateBranch);
  const isBlocked = isPrivateAncestor || Boolean(blockedReason);

  const canOpenConfirm =
    Boolean(selectedAncestor) &&
    !isBlocked &&
    !previewLoading &&
    !previewError &&
    movingCount !== null &&
    movingCount > 0 &&
    trimmedBranchName.length > 0 &&
    !duplicateName &&
    validPickedAdmins.length >= 1 &&
    !submitting;

  const filteredCandidates = useMemo(() => {
    const q = pickerQuery.trim().toLowerCase();
    return safeCandidates.filter((member) => {
      if (!member || !member.id) return false;
      if (!q) return true;
      const hay = [member.name, member.subtitle, member.branchName]
        .filter((s): s is string => typeof s === 'string')
        .join(' ')
        .toLowerCase();
      return hay.indexOf(q) >= 0;
    });
  }, [pickerQuery, safeCandidates]);

  const handleChooseAncestor = (ancestor: SplitAncestorOption) => {
    setActionError(null);
    setSuccessMessage(null);
    if (selectedAncestorId === undefined) {
      setInternalAncestorId(ancestor.id);
    }
    if (onSelectAncestor) {
      void Promise.resolve(onSelectAncestor(ancestor.id)).catch(() => {
        // Caller reports preview errors via previewError prop.
      });
    }
  };

  const handlePickAdminForSlot = (memberId: string) => {
    if (pickerSlot === null) return;
    setAdminIds((prev) => {
      const next = [prev[0] ?? '', prev[1] ?? ''];
      const otherSlot = pickerSlot === 0 ? 1 : 0;
      if (next[otherSlot] === memberId) {
        next[otherSlot] = '';
      }
      next[pickerSlot] = memberId;
      return next.filter(Boolean);
    });
    setPickerSlot(null);
    setPickerQuery('');
  };

  const handleRemoveAdminSlot = (slot: 0 | 1) => {
    setAdminIds((prev) => prev.filter((_, idx) => idx !== slot));
  };

  const handleConfirmSplit = async () => {
    if (inFlightRef.current || !selectedAncestor || movingCount === null) return;
    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const result = await onSplitBranch({
        ancestorId: selectedAncestor.id,
        branchName: trimmedBranchName,
        adminIds: validPickedAdmins.map((a) => a.id),
      });
      if (isActionFailure(result)) {
        setActionError(
          cleanText(result.error) ||
            `We could not create ${trimmedBranchName}. Nobody was moved. Your family tree is unchanged.`,
        );
        return;
      }
      setConfirmOpen(false);
      setSuccessMessage(
        getActionSuccessMessage(
          result,
          `${trimmedBranchName} was created with ${formatPeopleCount(movingCount)}. This move can be undone for 7 days in Move History.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          `We could not create ${trimmedBranchName}. Nobody was moved. Your family tree is unchanged.`,
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmitting(false);
    }
  };

  const branchLabelForCopy = trimmedBranchName || 'the new branch';
  const ancestorNameForCopy = selectedAncestor
    ? displayName(selectedAncestor.name, 'this ancestor')
    : 'the chosen ancestor';

  return (
    <PageContainer>
      <FamilyBreadcrumb
        familyName={familyName}
        items={['Branches', 'Split a new branch']}
      />

      <PageHeader
        title="Split a new branch from an ancestor"
        description="Choose the first person of the new branch. Everyone below that person moves together — no code needed."
        actions={
          onCancel ? (
            <Button variant="secondary" size="sm" onClick={onCancel} disabled={submitting}>
              <ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
              <span>Cancel</span>
            </Button>
          ) : undefined
        }
      />

      {successMessage && <Alert variant="success">{successMessage}</Alert>}

      {error && (
        <ErrorState
          title="We could not load the ancestors"
          message={error}
          onRetry={onRetry}
        />
      )}

      {actionError && !confirmOpen && (
        <ErrorState
          title={`We could not create ${branchLabelForCopy}`}
          message={actionError}
          onRetry={() => setConfirmOpen(true)}
        />
      )}

      {loading ? (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[minmax(0,1.45fr)_minmax(300px,0.9fr)]">
          <LoadingBlock label="Loading your family tree…" className="min-h-[360px]" />
          <div className="space-y-4">
            <Skeleton className="h-24 w-full rounded-[20px]" />
            <Skeleton className="h-36 w-full rounded-[20px]" />
            <Skeleton className="h-44 w-full rounded-[20px]" />
          </div>
        </div>
      ) : !error && safeAncestors.length === 0 ? (
        <EmptyState
          icon={GitBranch}
          title="No ancestors available to split yet"
          description="When your family tree has ancestors to start a branch from, they will appear here."
          action={
            onCancel ? (
              <Button variant="secondary" size="sm" onClick={onCancel}>
                Back to all branches
              </Button>
            ) : undefined
          }
        />
      ) : (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[minmax(0,1.45fr)_minmax(300px,0.9fr)] lg:items-start">
          {/* Step 1: Tree card */}
          <section
            aria-labelledby="split-step-1-heading"
            className="min-w-0 space-y-5 rounded-[24px] bg-[#FAF8F5] p-4 shadow-warm ring-1 ring-[#EDE3CF] sm:p-6"
          >
            <div className="flex flex-wrap items-center justify-between gap-3">
              <h2
                id="split-step-1-heading"
                className="text-sm font-bold text-[#1F1A17]"
              >
                1. Click an ancestor in the tree
              </h2>
              <div className="flex flex-wrap items-center gap-3 text-xs text-[#574D44]">
                <span className="inline-flex items-center gap-1.5">
                  <span
                    aria-hidden="true"
                    className="h-2.5 w-2.5 rounded-full bg-[#F3DFE2] ring-1 ring-[#A8182D]/60"
                  />
                  <span>
                    Moving{movingCount !== null ? ` (${movingCount})` : ''}
                  </span>
                </span>
                <span className="inline-flex items-center gap-1.5">
                  <span
                    aria-hidden="true"
                    className="h-2.5 w-2.5 rounded-full bg-white ring-1 ring-[#E2D5BC]"
                  />
                  <span>Staying</span>
                </span>
              </div>
            </div>

            <div className="flex flex-col items-center">
              {/* Shared ancestors root pill */}
              <div className="w-full max-w-md rounded-[18px] bg-white px-5 py-3.5 text-center shadow-warm ring-1 ring-[#E2D5BC]">
                <p className="break-words text-sm font-bold text-[#1F1A17]">
                  {displayName(sharedAncestorsLabel, 'Shared ancestors')}
                </p>
                <p className="mt-0.5 text-xs text-[#6B5F54]">
                  Shared ancestors · stay visible to all
                </p>
              </div>

              <div aria-hidden="true" className="hidden h-6 w-[1.5px] bg-[#C5A25D] sm:block" />
              <div
                aria-hidden="true"
                className="hidden h-[1.5px] w-2/3 max-w-xl bg-[#C5A25D] sm:block"
              />

              {/* Selectable ancestors */}
              <ul
                aria-label="Choose the first ancestor of the new branch"
                className="mt-4 grid w-full grid-cols-1 gap-3 sm:mt-0 sm:grid-cols-2 xl:grid-cols-3"
              >
                {safeAncestors.map((ancestor) => {
                  const selected = selectedAncestor?.id === ancestor.id;
                  const count = ancestor.isInPrivateBranch
                    ? null
                    : safeCount(ancestor.peopleCount);
                  const currentLabel = ancestor.isInPrivateBranch
                    ? 'Private branch'
                    : [
                        cleanText(ancestor.currentBranchName) || 'Stays here',
                        count !== null ? String(count) : null,
                      ]
                        .filter(Boolean)
                        .join(' · ');

                  return (
                    <li key={ancestor.id} className="flex min-w-0 flex-col items-center">
                      <div
                        aria-hidden="true"
                        className={cn(
                          'hidden h-4 w-[1.5px] sm:block',
                          selected ? 'bg-[#A8182D]' : 'bg-[#C5A25D]',
                        )}
                      />
                      <button
                        type="button"
                        aria-pressed={selected}
                        disabled={submitting}
                        onClick={() => handleChooseAncestor(ancestor)}
                        className={cn(
                          'flex h-full min-h-[68px] w-full flex-col justify-between gap-2.5 rounded-[18px] bg-white p-3.5 text-left transition-colors motion-reduce:transition-none',
                          'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] disabled:opacity-50',
                          selected
                            ? 'shadow-warm ring-2 ring-[#A8182D]'
                            : 'shadow-warm ring-1 ring-[#E2D5BC] hover:bg-[#F3F0EB]',
                        )}
                      >
                        <div className="flex items-start gap-2.5">
                          <Monogram
                            name={displayName(ancestor.name, '?')}
                            seed={ancestor.id}
                            size="sm"
                            className={selected ? 'bg-[#F9ECED] text-[#A8182D] ring-1 ring-[#A8182D]' : undefined}
                          />
                          <div className="min-w-0 flex-1">
                            <p className="break-words text-sm font-bold text-[#1F1A17]">
                              {displayName(ancestor.name)}
                            </p>
                            <p
                              className={cn(
                                'mt-0.5 break-words text-xs',
                                selected
                                  ? 'font-semibold text-[#A8182D]'
                                  : 'text-[#6B5F54]',
                              )}
                            >
                              {selected ? 'Chosen first ancestor' : currentLabel}
                            </p>
                          </div>
                        </div>
                        <div className="flex flex-wrap items-center gap-1.5">
                          {selected && (
                            <Badge variant="danger">
                              <Check className="mr-1 h-3 w-3" strokeWidth={2} aria-hidden="true" />
                              Selected
                            </Badge>
                          )}
                          {ancestor.isInPrivateBranch && (
                            <Badge variant="neutral">
                              <Lock className="mr-1 h-3 w-3" strokeWidth={1.65} aria-hidden="true" />
                              Private
                            </Badge>
                          )}
                        </div>
                      </button>
                    </li>
                  );
                })}
              </ul>
            </div>

            {/* Warm blush highlight panel showing who moves below the selected ancestor */}
            {selectedAncestor && isPrivateAncestor && (
              <Alert variant="error" title="Private branch">
                Only {displayName(selectedAncestor.privateBranchName, 'that private branch')} admins
                can split people inside a private branch.
              </Alert>
            )}

            {selectedAncestor && !isPrivateAncestor && previewLoading && (
              <LoadingBlock
                label={`Counting everyone below ${ancestorNameForCopy}…`}
                className="rounded-[20px] bg-[#F9ECED]/70 p-4 sm:p-5"
              >
                <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                  <Skeleton className="h-20 w-full rounded-[14px] bg-white/80" />
                  <Skeleton className="h-20 w-full rounded-[14px] bg-white/80" />
                  <Skeleton className="h-20 w-full rounded-[14px] bg-white/80" />
                </div>
              </LoadingBlock>
            )}

            {selectedAncestor && !isPrivateAncestor && !previewLoading && previewError && (
              <ErrorState
                title={`Could not count everyone below ${ancestorNameForCopy}`}
                message={previewError}
                onRetry={onRetryPreview}
              />
            )}

            {selectedAncestor && !isPrivateAncestor && !previewLoading && !previewError && blockedReason && (
              <Alert variant="error" title="Cannot split here">
                {blockedReason}
              </Alert>
            )}

            {selectedAncestor &&
              !isPrivateAncestor &&
              !previewLoading &&
              !previewError &&
              !blockedReason &&
              matchingPreview && (
                <div className="space-y-4 rounded-[20px] bg-[#F9ECED] p-4 sm:p-5">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <p className="min-w-0 break-words text-[11px] font-bold uppercase tracking-[0.07em] text-[#8A1224]">
                      Below {ancestorNameForCopy} · coloured people move to{' '}
                      {branchLabelForCopy}
                    </p>
                    <span className="inline-flex shrink-0 rounded-full bg-white px-3 py-1 text-xs font-bold text-[#8A1224] shadow-warm">
                      {formatPeopleCount(movingCount)} total
                    </span>
                  </div>

                  {childLines.length > 0 ? (
                    <div className="flex flex-col items-center">
                      <div aria-hidden="true" className="hidden h-4 w-[1.5px] bg-[#A8182D] sm:block" />
                      <div
                        aria-hidden="true"
                        className="hidden h-[1.5px] w-2/3 bg-[#A8182D] sm:block"
                      />
                      <ul className="mt-2 grid w-full grid-cols-1 gap-3 sm:mt-0 sm:grid-cols-2 xl:grid-cols-3">
                        {childLines.map((line) => {
                          const below = safeCount(line.belowCount);
                          const total = safeCount(line.totalCount);
                          const samples = asArray(line.sampleNames).filter(Boolean);
                          const more = safeCount(line.moreCount);
                          return (
                            <li
                              key={line.id}
                              className="flex min-w-0 flex-col items-center gap-2"
                            >
                              <div
                                aria-hidden="true"
                                className="hidden h-3 w-[1.5px] bg-[#A8182D] sm:block"
                              />
                              <div className="w-full rounded-[14px] bg-white px-3.5 py-3 text-center shadow-warm ring-1 ring-[#E7C2C8]">
                                <p className="break-words text-sm font-bold text-[#1F1A17]">
                                  {displayName(line.name)}
                                </p>
                                <p className="mt-0.5 text-xs font-semibold text-[#A8182D]">
                                  {below !== null && total !== null
                                    ? `+${below} ${below === 1 ? 'person' : 'people'} below (${total})`
                                    : formatPeopleCount(total)}
                                </p>
                              </div>
                              {(samples.length > 0 || (more !== null && more > 0)) && (
                                <p className="max-w-full break-words rounded-full bg-white/80 px-3 py-1 text-center text-[11px] font-medium text-[#6E0E1D]">
                                  {[
                                    ...samples,
                                    more !== null && more > 0 ? `+${more}` : null,
                                  ]
                                    .filter(Boolean)
                                    .join(' · ')}
                                </p>
                              )}
                            </li>
                          );
                        })}
                      </ul>
                    </div>
                  ) : (
                    <p className="text-sm text-[#6E0E1D]">
                      {movingCount === 0
                        ? `No people are listed below ${ancestorNameForCopy} yet.`
                        : `${formatPeopleCount(movingCount)} below ${ancestorNameForCopy} will move to ${branchLabelForCopy}.`}
                    </p>
                  )}
                </div>
              )}

            <div className="flex items-start gap-2.5 text-xs leading-relaxed text-[#574D44]">
              <Info
                className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <p className="min-w-0 break-words">
                {selectedAncestor
                  ? `${ancestorNameForCopy} stays visible above the branch as its first ancestor. Children added later below ${ancestorNameForCopy} join ${branchLabelForCopy} by themselves.`
                  : 'The chosen ancestor stays visible above the branch as its first ancestor. Children added later below that ancestor join the new branch by themselves.'}
              </p>
            </div>
          </section>

          {/* Right column: Steps 2, 3, Summary, Action */}
          <div className="min-w-0 space-y-4">
            {/* Step 2: Name */}
            <section
              aria-labelledby="split-step-2-heading"
              className="rounded-[20px] bg-[#F3F0EB] p-4 sm:p-5"
            >
              <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2">
                <h2
                  id="split-step-2-heading"
                  className="text-sm font-bold text-[#1F1A17]"
                >
                  2. Name of the new branch
                </h2>
                <span className="text-xs text-[#6B5F54]">Open by default</span>
              </div>
              <Field
                label="New branch name"
                htmlFor="split-new-branch-name"
                error={nameError ?? undefined}
                required
              >
                <Input
                  id="split-new-branch-name"
                  type="text"
                  maxLength={100}
                  disabled={submitting}
                  placeholder="Enter a branch name"
                  value={branchName}
                  onChange={(e) => {
                    setBranchName(e.target.value);
                    setActionError(null);
                  }}
                />
              </Field>
            </section>

            {/* Move summary card */}
            <section
              aria-label="Move count summary"
              aria-live="polite"
              className="space-y-3 rounded-[20px] bg-[#F9ECED] p-4 sm:p-5"
            >
              {!selectedAncestor ? (
                <p className="text-sm leading-relaxed text-[#574D44]">
                  Pick an ancestor in the tree on the left to see how many people will move.
                </p>
              ) : isPrivateAncestor ? (
                <p className="text-sm leading-relaxed text-[#6E0E1D]">
                  Only {displayName(selectedAncestor.privateBranchName, 'that private branch')}{' '}
                  admins can split people inside a private branch.
                </p>
              ) : previewLoading ? (
                <p className="text-sm text-[#6E0E1D]">
                  Counting everyone below {ancestorNameForCopy}…
                </p>
              ) : previewError ? (
                <p className="text-sm text-[#6E0E1D]">
                  Could not count who moves. Please try again.
                </p>
              ) : movingCount !== null ? (
                <>
                  <p className="break-words text-sm font-semibold text-[#1F1A17]">
                    Everyone below {ancestorNameForCopy} becomes the {branchLabelForCopy}.
                  </p>
                  <div className="flex items-center gap-2.5 rounded-[14px] bg-white px-4 py-3 shadow-warm">
                    <Users
                      className="h-5 w-5 shrink-0 text-[#A8182D]"
                      strokeWidth={1.65}
                      aria-hidden="true"
                    />
                    <p className="text-base font-bold text-[#A8182D]">
                      This moves {formatPeopleCount(movingCount)}
                    </p>
                  </div>
                  <p className="break-words text-xs leading-relaxed text-[#574D44]">
                    {formatBreakdownSentence(childLines)}
                  </p>
                </>
              ) : (
                <p className="text-sm leading-relaxed text-[#574D44]">
                  Waiting for the exact count of people below {ancestorNameForCopy}.
                </p>
              )}
            </section>

            {/* Step 3: Choose two branch admins */}
            <section
              aria-labelledby="split-step-3-heading"
              className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-5"
            >
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2
                  id="split-step-3-heading"
                  className="text-sm font-bold text-[#1F1A17]"
                >
                  3. Choose two branch admins
                </h2>
                <Badge
                  variant={
                    validPickedAdmins.length === 2
                      ? 'success'
                      : validPickedAdmins.length === 1
                      ? 'warning'
                      : 'neutral'
                  }
                >
                  {validPickedAdmins.length} of 2 picked
                </Badge>
              </div>

              <div className="space-y-2.5">
                {([0, 1] as const).map((slot) => {
                  const chosen = pickedAdmins[slot];
                  const slotLabel = slot === 0 ? 'First admin' : 'Second admin';
                  return (
                    <div
                      key={slot}
                      className="flex items-center justify-between gap-3 rounded-[14px] bg-white px-3.5 py-3 shadow-warm"
                    >
                      {chosen ? (
                        <div className="flex min-w-0 items-center gap-3">
                          <Monogram
                            name={displayName(chosen.name, '?')}
                            seed={chosen.id}
                            size="sm"
                          />
                          <div className="min-w-0">
                            <p className="break-words text-sm font-semibold text-[#1F1A17]">
                              {displayName(chosen.name)}
                            </p>
                            <p className="break-words text-xs text-[#6B5F54]">
                              {[cleanText(chosen.branchName), slotLabel]
                                .filter(Boolean)
                                .join(' · ')}
                            </p>
                          </div>
                        </div>
                      ) : (
                        <div className="min-w-0">
                          <p className="text-sm font-medium text-[#574D44]">
                            {slotLabel}
                          </p>
                          <p className="text-xs text-[#6B5F54]">
                            {slot === 1 ? 'Recommended' : 'Required'}
                          </p>
                        </div>
                      )}
                      <div className="flex shrink-0 items-center gap-1.5">
                        {chosen && (
                          <button
                            type="button"
                            disabled={submitting}
                            onClick={() => handleRemoveAdminSlot(slot)}
                            aria-label={`Remove ${displayName(chosen.name)} as ${slotLabel.toLowerCase()}`}
                            className="inline-flex min-h-[44px] items-center rounded-full px-2.5 text-xs font-medium text-[#6B5F54] hover:bg-[#F3F0EB] hover:text-[#1F1A17] sm:min-h-[34px]"
                          >
                            Remove
                          </button>
                        )}
                        <button
                          type="button"
                          disabled={submitting || safeCandidates.length === 0}
                          onClick={() => {
                            setPickerQuery('');
                            setPickerSlot(slot);
                          }}
                          className="inline-flex min-h-[44px] items-center rounded-full px-3 text-xs font-semibold text-[#A8182D] hover:bg-[#F9ECED] disabled:opacity-50 sm:min-h-[34px]"
                        >
                          {chosen ? 'Change' : 'Choose'}
                        </button>
                      </div>
                    </div>
                  );
                })}
              </div>

              {safeCandidates.length === 0 && (
                <p className="text-xs text-[#6B5F54]">
                  No eligible adults are ready to be chosen as branch admins yet.
                </p>
              )}
            </section>

            {/* Primary action area */}
            <div className="space-y-3 pt-1">
              <p className="flex items-start gap-2 text-xs leading-relaxed text-[#574D44]">
                <Info
                  className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#7A5A1E]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <span>
                  You will confirm once more before moving. This move can be undone for 7 days.
                </span>
              </p>
              <Button
                variant="primary"
                size="lg"
                disabled={!canOpenConfirm}
                onClick={() => {
                  setActionError(null);
                  setConfirmOpen(true);
                }}
                className="w-full"
              >
                {movingCount !== null && trimmedBranchName
                  ? `Move ${formatPeopleCount(movingCount)} to ${trimmedBranchName}`
                  : 'Review and split branch'}
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Admin picker dialog */}
      <Dialog
        open={pickerSlot !== null}
        onClose={() => {
          setPickerSlot(null);
          setPickerQuery('');
        }}
        title={pickerSlot === 1 ? 'Choose second admin' : 'Choose first admin'}
        description={`Select a trusted adult to look after ${branchLabelForCopy}.`}
        variant="dialog"
        size="md"
        closeLabel="Close admin picker"
      >
        <div className="space-y-4">
          <Field label="Find a member" htmlFor="split-admin-search">
            <div className="relative">
              <Search
                className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <Input
                id="split-admin-search"
                type="search"
                placeholder="Find a member…"
                value={pickerQuery}
                onChange={(e) => setPickerQuery(e.target.value)}
                className="pl-10"
              />
            </div>
          </Field>

          {filteredCandidates.length === 0 ? (
            <p className="rounded-[14px] bg-[#F3F0EB] px-4 py-6 text-center text-sm text-[#574D44]">
              {pickerQuery.trim()
                ? `No members match “${pickerQuery.trim()}”.`
                : 'No eligible adults are available yet.'}
            </p>
          ) : (
            <ul className="space-y-2">
              {filteredCandidates.map((member) => {
                const alreadyPicked = adminIds.indexOf(member.id) >= 0;
                return (
                  <li key={member.id}>
                    <button
                      type="button"
                      onClick={() => handlePickAdminForSlot(member.id)}
                      className={cn(
                        'flex min-h-[56px] w-full items-center justify-between gap-3 rounded-[14px] px-3.5 py-2.5 text-left transition-colors',
                        'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
                        alreadyPicked
                          ? 'bg-[#F9ECED] ring-1 ring-[#A8182D]/40'
                          : 'bg-[#F3F0EB] hover:bg-[#E9E3DA]',
                      )}
                    >
                      <div className="flex min-w-0 items-center gap-3">
                        <Monogram name={displayName(member.name, '?')} seed={member.id} size="sm" />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {displayName(member.name)}
                          </p>
                          {(cleanText(member.subtitle) || cleanText(member.branchName)) && (
                            <p className="break-words text-xs text-[#574D44]">
                              {[cleanText(member.branchName), cleanText(member.subtitle)]
                                .filter(Boolean)
                                .join(' · ')}
                            </p>
                          )}
                        </div>
                      </div>
                      <Badge variant={alreadyPicked ? 'danger' : 'neutral'} className="shrink-0">
                        {alreadyPicked ? 'Picked' : 'Choose'}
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
        open={confirmOpen}
        onClose={() => {
          if (!submitting) setConfirmOpen(false);
        }}
        title={`Split ${branchLabelForCopy}?`}
        description="Check the names and count below before moving anyone."
        variant="dialog"
        size="md"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submitting}
              onClick={() => setConfirmOpen(false)}
            >
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={submitting || movingCount === null}
              onClick={() => void handleConfirmSplit()}
            >
              {submitting
                ? 'Moving…'
                : movingCount !== null
                ? `Yes, move ${formatPeopleCount(movingCount)}`
                : 'Yes, split branch'}
            </Button>
          </>
        }
      >
        <div className="space-y-4">
          {actionError && <Alert variant="error">{actionError}</Alert>}

          <div className="rounded-[16px] bg-[#F9ECED] p-4">
            <p className="text-base font-bold text-[#A8182D]">
              This moves {formatPeopleCount(movingCount)}
            </p>
            <p className="mt-1 break-words text-sm text-[#3D352E]">
              Everyone below <strong>{ancestorNameForCopy}</strong> becomes{' '}
              <strong>{branchLabelForCopy}</strong>.
            </p>
          </div>

          <dl className="space-y-2.5 text-sm">
            <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
              <dt className="text-[#574D44]">New branch</dt>
              <dd className="break-words font-semibold text-[#1F1A17]">{branchLabelForCopy}</dd>
            </div>
            <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
              <dt className="text-[#574D44]">First ancestor</dt>
              <dd className="break-words font-semibold text-[#1F1A17]">{ancestorNameForCopy}</dd>
            </div>
            <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
              <dt className="text-[#574D44]">Chosen branch admins</dt>
              <dd className="break-words text-right font-semibold text-[#1F1A17]">
                {validPickedAdmins.map((a) => displayName(a.name)).join(', ') || 'None chosen'}
              </dd>
            </div>
          </dl>

          {validPickedAdmins.length === 1 && (
            <Alert variant="warning">
              Only one branch admin is chosen. You can add a second admin right after splitting so
              no one gets locked out.
            </Alert>
          )}

          <p className="text-xs leading-relaxed text-[#574D44]">
            No records are deleted or copied. The chosen admins and affected branch admins are told.
            This move can be undone for 7 days in Move History.
          </p>
        </div>
      </Dialog>
    </PageContainer>
  );
}
