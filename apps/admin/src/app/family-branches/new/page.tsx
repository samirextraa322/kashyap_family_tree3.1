'use client';

import { navigateInFamily } from '../../../lib/session';

import React, { Suspense, useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import {
  ArrowLeft,
  CheckCircle2,
  GitBranch,
  Info,
  Undo2,
  Users,
  X,
} from 'lucide-react';
import type {
  FamilyBranchDetailDto,
  FamilyBranchPersonDto,
  FamilyBranchPreviewDto,
} from '@kashyap/contracts';
import {
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  FAMILY_BRANCH_MAX_CREATE_ADMINS,
  FAMILY_BRANCH_MAX_NAME_LENGTH,
  isLostAnswerError,
  validateBranchNameInput,
  FamilyBranchesApi,
} from '../../../lib/family-branches';
import { Monogram } from '../../../components/Monogram';
import { Button, Dialog, Field, Input, PageContainer, PageHeader, Skeleton } from '../../../components/ui';
import { BranchErrorBanner } from '../../../components/family-branches/BranchErrorBanner';
import { BranchGuard, type BranchContextValue } from '../../../components/family-branches/BranchGuard';
import {
  EnglishPersonPicker,
  type PickedPerson,
} from '../../../components/family-branches/EnglishPersonPicker';
import { useBranchWrite } from '../../../components/family-branches/useBranchWrite';

function MakeOrSplitBranchContent({ accessToken, family, isOwner }: BranchContextValue) {
  const router = useRouter();
  const searchParams = useSearchParams();
  const fromBranchId = searchParams?.get('from') || null;
  const presetPersonId = searchParams?.get('personId') || null;
  const presetPersonName = searchParams?.get('personName') || null;

  const [sourceBranch, setSourceBranch] = useState<FamilyBranchDetailDto | null>(null);
  const [sourceLoading, setSourceLoading] = useState(Boolean(fromBranchId));
  const [sourceError, setSourceError] = useState<string | null>(null);
  const [memberFilter, setMemberFilter] = useState('');
  const [suggestions, setSuggestions] = useState<FamilyBranchPersonDto[]>([]);
  const [suggestionsFailed, setSuggestionsFailed] = useState(false);
  const [suggestionsAttempt, setSuggestionsAttempt] = useState(0);

  useEffect(() => {
    if (!isOwner) return;
    let active = true;
    setSuggestions([]);
    setSuggestionsFailed(false);
    FamilyBranchesApi.ancestors(family.familyId, accessToken)
      .then(result => { if (active) setSuggestions(result.ancestors); })
      .catch(() => { if (active) setSuggestionsFailed(true); });
    return () => { active = false; };
  }, [accessToken, family.familyId, isOwner, suggestionsAttempt]);

  const [ancestor, setAncestor] = useState<PickedPerson | null>(
    presetPersonId
      ? {
          personId: presetPersonId,
          nameEnglish:
            presetPersonName && !/[\u0900-\u097F]/.test(presetPersonName)
              ? presetPersonName.trim()
              : 'Selected person',
        }
      : null,
  );
  const [branchName, setBranchName] = useState('');
  const [nameError, setNameError] = useState<string | null>(null);

  const [preview, setPreview] = useState<FamilyBranchPreviewDto | null>(null);
  const [previewLoading, setPreviewLoading] = useState(false);
  const [previewError, setPreviewError] = useState<{ message: string; lost: boolean } | null>(null);

  const [admins, setAdmins] = useState<PickedPerson[]>([]);
  const [adminPick, setAdminPick] = useState<PickedPerson | null>(null);
  const [confirmOpen, setConfirmOpen] = useState(false);

  const { busy, error: writeError, clearError, run } = useBranchWrite();

  useEffect(() => {
    if (!isOwner || !fromBranchId) {
      setSourceLoading(false);
      return;
    }
    let active = true;
    setSourceLoading(true);
    setSourceError(null);
    FamilyBranchesApi.getOne(fromBranchId, accessToken)
      .then((detail) => {
        if (!active) return;
        setSourceBranch(detail);
        if (detail.isPrivate && !detail.isMember) {
          setSourceError('Only this private branch’s own admins can split people inside it.');
        }
      })
      .catch((err: unknown) => {
        if (!active) return;
        setSourceError(
          familyBranchErrorMessage(err, 'We could not load that branch right now.'),
        );
      })
      .finally(() => {
        if (active) setSourceLoading(false);
      });
    return () => {
      active = false;
    };
  }, [accessToken, fromBranchId, isOwner]);

  const loadPreview = useCallback(
    async (personId: string) => {
      setPreview(null);
      setPreviewError(null);
      setPreviewLoading(true);
      try {
        const result = await FamilyBranchesApi.preview(family.familyId, personId, accessToken);
        setPreview(result);
      } catch (err: unknown) {
        setPreviewError({
          message: familyBranchErrorMessage(
            err,
            'We could not count how many people would move. Please try another ancestor or try again.',
          ),
          lost: isLostAnswerError(err),
        });
      } finally {
        setPreviewLoading(false);
      }
    },
    [accessToken, family.familyId],
  );

  useEffect(() => {
    if (!isOwner || !ancestor?.personId) {
      setPreview(null);
      setPreviewError(null);
      return;
    }
    void loadPreview(ancestor.personId);
  }, [ancestor?.personId, isOwner, loadPreview]);

  if (!isOwner) {
    return (
      <PageContainer>
        <div className="max-w-lg space-y-4 rounded-[20px] bg-white p-6 shadow-warm">
          <h1 className="text-lg font-bold text-[#1F1A17]">Only the family owner can make a branch</h1>
          <p className="text-sm text-[#574D44]">
            You can view existing branches and manage any branch you look after.
          </p>
          <Link
            href="/family-branches"
            className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
          >
            Back to all branches
          </Link>
        </div>
      </PageContainer>
    );
  }

  const pickAdmin = (person: PickedPerson | null) => {
    if (!person) return;
    if (admins.length >= FAMILY_BRANCH_MAX_CREATE_ADMINS) return;
    if (admins.some((a) => a.personId === person.personId)) return;
    setAdmins((prev) => [...prev, person]);
    setAdminPick(null);
  };

  const removeAdmin = (personId: string) => {
    setAdmins((prev) => prev.filter((a) => a.personId !== personId));
  };

  const handleOpenConfirm = () => {
    clearError();
    const validation = validateBranchNameInput(branchName);
    setNameError(validation);
    if (!ancestor || !preview || previewLoading || validation) return;
    setConfirmOpen(true);
  };

  const handleCreate = async () => {
    if (!ancestor || !preview) return;
    const trimmedName = branchName.normalize('NFC').replace(/\s+/g, ' ').trim();
    const result = await run(
      () =>
        FamilyBranchesApi.create(
          family.familyId,
          {
            personId: ancestor.personId,
            nameEnglish: trimmedName,
            ...(admins.length > 0 ? { adminPersonIds: admins.map((a) => a.personId) } : {}),
          },
          accessToken,
        ),
      'We could not create this branch. Nobody was moved.',
    );
    if (!result) return;
    if (result.ok) {
      setConfirmOpen(false);
      navigateInFamily(`/family-branches/${encodeURIComponent(result.value.branchId)}`, router.push);
    } else {
      setConfirmOpen(false);
    }
  };

  const sourceMembers: FamilyBranchPersonDto[] =
    sourceBranch && (!sourceBranch.isPrivate || sourceBranch.isMember)
      ? sourceBranch.members
      : [];
  const filteredSourceMembers = memberFilter.trim()
    ? sourceMembers.filter((m) =>
        englishPersonName(m).toLowerCase().includes(memberFilter.trim().toLowerCase()),
      )
    : sourceMembers;

  const isSplit = Boolean(sourceBranch);
  const sourceName = sourceBranch ? englishBranchName(sourceBranch) : null;
  const normalizedName = branchName.trim();
  const canSubmit =
    Boolean(ancestor && preview && !previewLoading && !previewError && normalizedName) && !busy;

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={isSplit && sourceName ? `Split from ${sourceName}` : family.name}
        title={isSplit ? 'Split a new branch from an ancestor' : 'Make a branch from an ancestor'}
        description="Choose the first person of the new branch. Everyone below that person moves together."
        actions={
          <Link
            href={
              fromBranchId
                ? `/family-branches/${encodeURIComponent(fromBranchId)}`
                : '/family-branches'
            }
            className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] transition-colors hover:bg-[#E9E3DA] sm:min-h-[40px]"
          >
            <ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
            <span>Cancel</span>
          </Link>
        }
      />

      {writeError && (
        <BranchErrorBanner
          title={
            normalizedName ? `We could not create ${normalizedName}.` : 'Could not create branch.'
          }
          message={writeError.message}
          lostAnswer={writeError.lostAnswer}
          onRefresh={() => navigateInFamily('/family-branches', router.push)}
          onRetry={!writeError.lostAnswer ? clearError : undefined}
          retryLabel="Dismiss"
        />
      )}

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)] lg:items-start">
        {/* Step 1: Pick ancestor + live preview by child */}
        <section
          aria-labelledby="step-ancestor-heading"
          className="space-y-5 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
        >
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 id="step-ancestor-heading" className="text-base font-bold text-[#1F1A17]">
              1. Pick the first ancestor
            </h2>
            {preview && (
              <span className="rounded-full bg-[#F9ECED] px-3 py-1 text-xs font-semibold text-[#8A1224]">
                Moving ({preview.peopleCount})
              </span>
            )}
          </div>

          {!ancestor && suggestions.length > 0 && (
            <div className="space-y-2">
              <p className="text-sm text-[#574D44]">Earlier generations first. You can also search for anyone else.</p>
              <ul className="space-y-2">
                {suggestions.map(person => (
                  <li key={person.personId}>
                    <Button variant="secondary" disabled={busy} onClick={() => {
                      setAncestor({ personId: person.personId, nameEnglish: englishPersonName(person) });
                      clearError();
                    }}>{englishPersonName(person)}</Button>
                  </li>
                ))}
              </ul>
            </div>
          )}
          {!ancestor && suggestionsFailed && (
            <Button variant="secondary" onClick={() => setSuggestionsAttempt(n => n + 1)}>
              Suggestions unavailable. Try again.
            </Button>
          )}

          <EnglishPersonPicker
            id="branch-ancestor-search"
            label="Search for an ancestor"
            token={accessToken}
            value={ancestor}
            onChange={(person) => {
              setAncestor(person);
              clearError();
            }}
          />

          {fromBranchId && (
            <div className="space-y-2.5 rounded-[16px] bg-white p-4">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <p className="text-xs font-semibold uppercase tracking-[0.06em] text-[#6B5F54]">
                  {sourceName ? `Or pick from ${sourceName}` : 'Or pick from branch members'}
                </p>
                {sourceMembers.length > 6 && (
                  <Input
                    aria-label="Filter branch members"
                    value={memberFilter}
                    onChange={(e) => setMemberFilter(e.target.value)}
                    placeholder="Find a member…"
                    className="h-9 max-w-[200px] text-xs"
                  />
                )}
              </div>
              {sourceLoading ? (
                <Skeleton className="h-16 w-full rounded-[12px]" />
              ) : sourceError ? (
                <p className="text-xs text-[#8A1224]">{sourceError}</p>
              ) : filteredSourceMembers.length === 0 ? (
                <p className="text-xs text-[#6B5F54]">No matching members available to pick.</p>
              ) : (
                <ul className="grid max-h-60 gap-2 overflow-y-auto sm:grid-cols-2">
                  {filteredSourceMembers.map((member) => {
                    const name = englishPersonName(member);
                    const selected = ancestor?.personId === member.personId;
                    return (
                      <li key={member.personId}>
                        <button
                          type="button"
                          onClick={() =>
                            setAncestor({ personId: member.personId, nameEnglish: name })
                          }
                          className={`flex min-h-[44px] w-full items-center gap-2.5 rounded-[12px] border px-3 py-2 text-left text-sm transition-colors ${
                            selected
                              ? 'border-[#A8182D] bg-[#F9ECED] font-semibold text-[#8A1224]'
                              : 'border-[#EDE3CF] bg-[#FAF8F5] text-[#1F1A17] hover:bg-[#F3F0EB]'
                          }`}
                        >
                          <Monogram name={name} seed={member.personId} size="sm" />
                          <span className="min-w-0 truncate">{name}</span>
                        </button>
                      </li>
                    );
                  })}
                </ul>
              )}
            </div>
          )}

          {/* Preview by child */}
          {previewLoading && (
            <div className="space-y-3 rounded-[16px] bg-white p-5">
              <p role="status" className="text-sm text-[#574D44]">
                Counting everyone below {ancestor?.nameEnglish ?? 'the selected ancestor'}…
              </p>
              <Skeleton className="h-12 w-full rounded-[12px]" />
              <div className="grid gap-2 sm:grid-cols-3">
                <Skeleton className="h-16 w-full rounded-[12px]" />
                <Skeleton className="h-16 w-full rounded-[12px]" />
                <Skeleton className="h-16 w-full rounded-[12px]" />
              </div>
            </div>
          )}

          {!previewLoading && previewError && (
            <BranchErrorBanner
              message={previewError.message}
              lostAnswer={previewError.lost}
              onRetry={ancestor ? () => void loadPreview(ancestor.personId) : undefined}
            />
          )}

          {!previewLoading && !previewError && preview && ancestor && (
            <div
              aria-label="Preview of people moving"
              className="space-y-4 rounded-[16px] bg-[#F9ECED] p-4 sm:p-5"
            >
              <div className="flex flex-wrap items-center justify-between gap-2">
                <p className="text-xs font-semibold uppercase tracking-[0.06em] text-[#8A1224]">
                  Below {ancestor.nameEnglish} · Moving to {normalizedName || 'new branch'}
                </p>
                <span className="rounded-full bg-white px-3 py-1 text-xs font-bold text-[#8A1224]">
                  {preview.peopleCount} {preview.peopleCount === 1 ? 'person' : 'people'} total
                </span>
              </div>

              <div className="flex flex-col items-center">
                <div className="inline-flex items-center gap-2 rounded-[14px] border-[1.5px] border-[#A8182D] bg-white px-4 py-2.5 text-sm font-semibold text-[#1F1A17] shadow-warm">
                  <CheckCircle2
                    className="h-4 w-4 shrink-0 text-[#A8182D]"
                    strokeWidth={1.75}
                    aria-hidden="true"
                  />
                  <span>{ancestor.nameEnglish}</span>
                </div>
                {preview.byChild.length > 0 && (
                  <div aria-hidden="true" className="h-5 w-[1.5px] bg-[#A8182D]/60" />
                )}
              </div>

              {preview.byChild.length > 0 && (
                <div className="grid gap-2.5 sm:grid-cols-2 lg:grid-cols-3">
                  {preview.byChild.map((child) => (
                    <div
                      key={child.personId}
                      className="rounded-[14px] border border-[#E7C2C8] bg-white p-3 text-center shadow-warm"
                    >
                      <p className="break-words text-sm font-semibold text-[#1F1A17]">
                        {englishPersonName(child)}
                      </p>
                      <p className="mt-0.5 text-xs font-medium text-[#8A1224]">
                        {child.peopleCount} {child.peopleCount === 1 ? 'person' : 'people'}
                      </p>
                    </div>
                  ))}
                </div>
              )}
            </div>
          )}

          <div className="flex items-start gap-2.5 text-xs leading-relaxed text-[#574D44]">
            <Info
              className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
              strokeWidth={1.65}
              aria-hidden="true"
            />
            <p>
              The first ancestor stays visible above the branch. Children added later below them
              join this branch by themselves.
            </p>
          </div>
        </section>

        {/* Right column: name, summary, admins, submit */}
        <div className="space-y-4">
          <section
            aria-labelledby="step-name-heading"
            className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
          >
            <h2 id="step-name-heading" className="text-base font-bold text-[#1F1A17]">
              2. Name of the new branch
            </h2>
            <Field
              label="Branch name (English)"
              htmlFor="new-branch-name"
              hint="Open by default · Up to 60 characters"
              error={nameError ?? undefined}
            >
              <Input
                id="new-branch-name"
                value={branchName}
                maxLength={FAMILY_BRANCH_MAX_NAME_LENGTH}
                onChange={(e) => {
                  setBranchName(e.target.value);
                  if (nameError) setNameError(null);
                }}
                placeholder="For example: Pokhara branch"
              />
            </Field>
          </section>

          <section
            aria-label="Move summary"
            className="space-y-3 rounded-[20px] bg-[#F9ECED] p-4 sm:p-6"
          >
            {!ancestor ? (
              <p className="text-sm text-[#574D44]">
                Pick an ancestor on the left to see how many people will move.
              </p>
            ) : previewLoading ? (
              <p className="text-sm text-[#574D44]">Counting people below {ancestor.nameEnglish}…</p>
            ) : preview ? (
              <>
                <p className="text-sm font-semibold text-[#1F1A17]">
                  Everyone below {ancestor.nameEnglish} becomes{' '}
                  {normalizedName || 'the new branch'}.
                </p>
                <div className="flex items-center gap-2.5 rounded-[14px] bg-white px-4 py-3 text-[#8A1224] shadow-warm">
                  <Users className="h-4 w-4 shrink-0" strokeWidth={1.75} aria-hidden="true" />
                  <p className="text-base font-bold">
                    This moves {preview.peopleCount}{' '}
                    {preview.peopleCount === 1 ? 'person' : 'people'}
                  </p>
                </div>
                {preview.byChild.length > 0 && (
                  <p className="break-words text-xs leading-relaxed text-[#574D44]">
                    {preview.byChild
                      .map((c) => `${c.peopleCount} from ${englishPersonName(c)}`)
                      .join(', ')}
                    . No records are deleted or copied.
                  </p>
                )}
              </>
            ) : (
              <p className="text-sm text-[#8A1224]">
                Choose another ancestor to see who will move.
              </p>
            )}
          </section>

          <section
            aria-labelledby="step-admins-heading"
            className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
          >
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 id="step-admins-heading" className="text-base font-bold text-[#1F1A17]">
                3. Choose up to two branch admins
              </h2>
              <span className="rounded-full bg-[#E7F0E6] px-2.5 py-1 text-xs font-semibold text-[#2B5930]">
                {admins.length} of {FAMILY_BRANCH_MAX_CREATE_ADMINS} picked
              </span>
            </div>
            <p className="text-xs leading-relaxed text-[#574D44]">
              Optional while creating, though two adults who have joined with their own accounts are
              recommended.
            </p>

            {admins.length > 0 && (
              <ul className="space-y-2">
                {admins.map((admin, index) => (
                  <li
                    key={admin.personId}
                    className="flex items-center justify-between gap-3 rounded-[14px] bg-white px-4 py-3 shadow-warm"
                  >
                    <div className="flex min-w-0 items-center gap-3">
                      <Monogram name={admin.nameEnglish} seed={admin.personId} size="sm" />
                      <div className="min-w-0">
                        <p className="truncate text-sm font-semibold text-[#1F1A17]">
                          {admin.nameEnglish}
                        </p>
                        <p className="text-xs text-[#6B5F54]">
                          {index === 0 ? 'First admin' : 'Second admin'}
                        </p>
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => removeAdmin(admin.personId)}
                      aria-label={`Remove ${admin.nameEnglish}`}
                      className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#3D352E] hover:bg-[#E9E3DA]"
                    >
                      <X className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                    </button>
                  </li>
                ))}
              </ul>
            )}

            {admins.length < FAMILY_BRANCH_MAX_CREATE_ADMINS && (
              <EnglishPersonPicker
                id="branch-admin-search"
                label="Add a branch admin (optional)"
                hint="Only adults who belong to the new branch can look after it"
                token={accessToken}
                value={adminPick}
                excludeIds={admins.map((a) => a.personId)}
                onChange={pickAdmin}
              />
            )}
          </section>

          <div className="space-y-3 rounded-[20px] bg-white p-4 shadow-warm sm:p-5">
            <div className="flex items-start gap-2.5 text-xs text-[#574D44]">
              <Undo2
                className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <p>
                You will confirm once more before moving. This move can be undone for 7 days in Move
                history.
              </p>
            </div>
            <Button
              variant="primary"
              size="lg"
              className="w-full"
              disabled={!canSubmit}
              onClick={handleOpenConfirm}
            >
              <GitBranch className="h-4 w-4" strokeWidth={1.75} aria-hidden="true" />
              <span>
                {preview && normalizedName
                  ? `Move ${preview.peopleCount} ${preview.peopleCount === 1 ? 'person' : 'people'} to ${normalizedName}`
                  : 'Create branch'}
              </span>
            </Button>
          </div>
        </div>
      </div>

      <Dialog
        open={confirmOpen}
        onClose={() => {
          if (!busy) setConfirmOpen(false);
        }}
        title="Confirm new branch"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setConfirmOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handleCreate()}>
              {busy
                ? 'Creating…'
                : preview
                ? `Yes, move ${preview.peopleCount} ${preview.peopleCount === 1 ? 'person' : 'people'}`
                : 'Yes, create branch'}
            </Button>
          </>
        }
      >
        <div className="space-y-3 text-sm text-[#3D352E]">
          <p>
            You are creating <strong className="text-[#1F1A17]">{normalizedName}</strong> starting
            from <strong className="text-[#1F1A17]">{ancestor?.nameEnglish}</strong>.
          </p>
          {preview && (
            <p className="rounded-[12px] bg-[#F9ECED] px-3.5 py-2.5 font-semibold text-[#8A1224]">
              This moves {preview.peopleCount}{' '}
              {preview.peopleCount === 1 ? 'person' : 'people'}. No records are deleted or copied.
            </p>
          )}
          {admins.length > 0 ? (
            <p>
              Branch {admins.length === 1 ? 'admin' : 'admins'}:{' '}
              <strong className="text-[#1F1A17]">
                {admins.map((a) => a.nameEnglish).join(', ')}
              </strong>
              .
            </p>
          ) : (
            <p className="text-[#7A5A1E]">
              No branch admins picked yet. You can add two after creating the branch.
            </p>
          )}
          <p className="text-xs text-[#6B5F54]">
            You can undo this move in Move history for 7 days.
          </p>
        </div>
      </Dialog>
    </PageContainer>
  );
}

export default function NewFamilyBranchPage() {
  return (
    <BranchGuard>
      {(ctx) => (
        <Suspense
          fallback={
            <PageContainer>
              <p className="text-sm text-[#574D44]">Loading branch form…</p>
            </PageContainer>
          }
        >
          <MakeOrSplitBranchContent {...ctx} />
        </Suspense>
      )}
    </BranchGuard>
  );
}
