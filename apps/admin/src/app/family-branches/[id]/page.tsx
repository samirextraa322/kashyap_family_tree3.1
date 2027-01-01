'use client';

import { navigateInFamily } from '../../../lib/session';

import React, { useCallback, useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import {
  Archive,
  ArrowLeft,
  CheckCircle2,
  Eye,
  EyeOff,
  GitBranch,
  GitMerge,
  Lock,
  MessageSquare,
  Pencil,
  Search,
  ShieldCheck,
  UserPlus,
  Users,
} from 'lucide-react';
import type {
  FamilyBranchAdminOfferDto,
  FamilyBranchDetailDto,
} from '@kashyap/contracts';
import {
  canArchiveBranch,
  canJoinBranch,
  canMoveIntoBranch,
  canOfferToLookAfterBranch,
  canRenameBranch,
  canReviewBranchOffers,
  canToggleBranchPrivacy,
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  FAMILY_BRANCH_MAX_NAME_LENGTH,
  formatShortBranchDate,
  isLostAnswerError,
  isPrivateOutsideView,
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

function PrivateOwnerView({
  branch,
  familyName,
  accessToken,
  onReload,
}: {
  branch: FamilyBranchDetailDto;
  familyName: string;
  accessToken: string;
  onReload: () => Promise<void>;
}) {
  const name = englishBranchName(branch);
  const allowOffers = canReviewBranchOffers(branch);
  const [offers, setOffers] = useState<FamilyBranchAdminOfferDto[] | null>(null);
  const [offersError, setOffersError] = useState<string | null>(null);
  const [pendingAccept, setPendingAccept] = useState<FamilyBranchAdminOfferDto | null>(null);
  const [successNote, setSuccessNote] = useState<string | null>(null);
  const { busy, error: writeError, clearError, run } = useBranchWrite();

  useEffect(() => {
    if (!allowOffers) return;
    let active = true;
    setOffersError(null);
    FamilyBranchesApi.listOffers(branch.branchId, accessToken)
      .then((res) => {
        if (active) setOffers(Array.isArray(res?.offers) ? res.offers : []);
      })
      .catch((err: unknown) => {
        if (active) {
          setOffersError(familyBranchErrorMessage(err, 'Could not load offers right now.'));
        }
      });
    return () => {
      active = false;
    };
  }, [accessToken, allowOffers, branch.branchId]);

  const handleAccept = async () => {
    if (!pendingAccept) return;
    const target = pendingAccept;
    const targetName = englishPersonName(target, 'This member');
    const result = await run(
      () => FamilyBranchesApi.acceptOffer(branch.branchId, target.offerId, accessToken),
      'We could not accept this offer right now.',
    );
    if (!result) return;
    setPendingAccept(null);
    if (result.ok) {
      setSuccessNote(`${targetName} is now an admin of ${name}.`);
      setOffers(null);
      await onReload();
    }
  };

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={familyName}
        title={name}
        description="This branch is private. Only its own admins can turn privacy off."
        actions={
          <span className="inline-flex min-h-[36px] items-center gap-1.5 rounded-full bg-[#F9ECED] px-4 py-1.5 text-xs font-semibold text-[#8A1224]">
            <Lock className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
            Private branch
          </span>
        }
      />

      {successNote && (
        <div
          role="status"
          className="flex items-center gap-2.5 rounded-[16px] bg-[#E7F0E6] px-4 py-3 text-sm font-medium text-[#18331B]"
        >
          <CheckCircle2 className="h-4 w-4 shrink-0 text-[#2B5930]" strokeWidth={1.75} aria-hidden="true" />
          <span>{successNote}</span>
        </div>
      )}

      {writeError && (
        <BranchErrorBanner
          title="Could not accept offer."
          message={writeError.message}
          lostAnswer={writeError.lostAnswer}
          onRefresh={() => void onReload()}
          onRetry={!writeError.lostAnswer ? clearError : undefined}
          retryLabel="Dismiss"
        />
      )}

      <div
        role="status"
        className="flex items-start gap-3 rounded-[20px] bg-[#F9ECED] p-4 sm:p-5"
      >
        <span
          aria-hidden="true"
          className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#A8182D]"
        >
          <Lock className="h-4 w-4" strokeWidth={1.75} />
        </span>
        <div className="min-w-0 space-y-0.5">
          <p className="text-sm font-bold text-[#1F1A17]">
            You see that {name} exists and who looks after it — not its people.
          </p>
          <p className="text-xs leading-relaxed text-[#574D44]">
            Member lists, counts, posts, events, and chats inside {name} are hidden.
          </p>
        </div>
      </div>

      <div className="grid gap-6 lg:grid-cols-2 lg:items-start">
        {/* Left card: strictly what the server returns */}
        <section
          aria-labelledby="what-you-see-heading"
          className="space-y-4 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
        >
          <div className="flex items-center gap-2.5">
            <Eye className="h-4 w-4 text-[#2B5930]" strokeWidth={1.75} aria-hidden="true" />
            <h2 id="what-you-see-heading" className="text-base font-bold text-[#1F1A17]">
              What you can see
            </h2>
          </div>

          <div className="rounded-[16px] bg-white p-5 shadow-warm">
            <div className="flex flex-col items-center text-center">
              <div className="w-full max-w-xs rounded-[14px] border border-[#E2D5BC] bg-[#FAF8F5] px-4 py-3">
                <p className="text-xs font-semibold text-[#6B5F54]">{familyName}</p>
                <p className="mt-0.5 text-sm font-bold text-[#1F1A17]">{name}</p>
              </div>
              <div aria-hidden="true" className="h-5 w-[1.5px] bg-[#C5A25D]" />
              <div className="w-full max-w-xs rounded-[14px] border border-[#E2D5BC] bg-white px-4 py-3">
                <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54]">
                  First ancestor
                </p>
                <p className="mt-0.5 break-words text-sm font-bold text-[#1F1A17]">
                  {branch.firstAncestor ? englishPersonName(branch.firstAncestor) : 'Not listed'}
                </p>
              </div>
              <div aria-hidden="true" className="h-5 w-[1.5px] bg-[#E7C2C8]" />
              <div className="inline-flex items-center gap-1.5 rounded-full border border-dashed border-[#D9A1AA] bg-[#F9ECED] px-4 py-2 text-xs font-semibold text-[#8A1224]">
                <EyeOff className="h-3.5 w-3.5 shrink-0" strokeWidth={1.75} aria-hidden="true" />
                <span>People below are hidden</span>
              </div>
            </div>
          </div>

          {branch.canManage && (
            <div className="space-y-2.5">
              <p className="text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                Branch admins ({branch.admins.length})
              </p>
              {branch.admins.length === 0 ? (
                <div className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
                  No admin is looking after {name} right now.
                </div>
              ) : (
                <ul className="space-y-2">
                  {branch.admins.map((admin, idx) => {
                    const adminName = englishPersonName(admin, 'Admin');
                    return (
                      <li
                        key={`private-admin-${idx}`}
                        className="flex items-center gap-3 rounded-[16px] bg-white p-3.5 shadow-warm"
                      >
                        <Monogram name={adminName} seed={`${branch.branchId}-a-${idx}`} size="sm" />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {adminName}
                          </p>
                          <p className="text-xs text-[#6B5F54]">Branch admin</p>
                        </div>
                      </li>
                    );
                  })}
                </ul>
              )}
            </div>
          )}

          <p className="text-xs leading-relaxed text-[#574D44]">
            Branch admins may change the privacy switch once a day.
          </p>
        </section>

        {/* Right card: kept private explanation */}
        <section
          aria-labelledby="kept-private-heading"
          className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
        >
          <div className="flex items-center gap-2.5">
            <EyeOff className="h-4 w-4 text-[#574D44]" strokeWidth={1.75} aria-hidden="true" />
            <h2 id="kept-private-heading" className="text-base font-bold text-[#1F1A17]">
              Kept private (hidden from you)
            </h2>
          </div>

          <div className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
            <Users className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]" strokeWidth={1.65} aria-hidden="true" />
            <div>
              <p className="text-sm font-semibold text-[#1F1A17]">Living people in {name}</p>
              <p className="mt-0.5 text-xs leading-relaxed text-[#574D44]">
                Names, initials, photos, ages, counts, and family lines below the first ancestor are
                not shown.
              </p>
            </div>
          </div>

          <div className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
            <MessageSquare
              className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]"
              strokeWidth={1.65}
              aria-hidden="true"
            />
            <div>
              <p className="text-sm font-semibold text-[#1F1A17]">
                Posts, events, chats, and branch notes
              </p>
              <p className="mt-0.5 text-xs leading-relaxed text-[#574D44]">
                Items sent to {name} stay strictly inside {name}.
              </p>
            </div>
          </div>

          <div className="rounded-[16px] bg-[#E7F0E6] p-4 text-xs leading-relaxed text-[#234A27]">
            <p className="font-semibold text-[#18331B]">Connected relatives still see each other</p>
            <p className="mt-0.5">
              Close relatives and married-in households keep chatting and inviting each other to
              events, without opening the whole branch.
            </p>
          </div>
        </section>
      </div>

      {/* Rescue offers panel — only allowed server action when private + 0 admins + owner */}
      {allowOffers && (
        <section
          aria-labelledby="private-offers-heading"
          className="space-y-4 rounded-[20px] bg-[#F8F1E1] p-4 sm:p-6"
        >
          <div>
            <h2 id="private-offers-heading" className="text-base font-bold text-[#1F1A17]">
              Offers to look after {name}
            </h2>
            <p className="mt-0.5 text-xs leading-relaxed text-[#543C12]">
              Because this private branch has no admin left, members who offered appear by name
              only.
            </p>
          </div>

          {offersError ? (
            <BranchErrorBanner message={offersError} />
          ) : offers === null ? (
            <Skeleton className="h-16 w-full rounded-[14px] bg-white/80" />
          ) : offers.length === 0 ? (
            <p className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
              No members have offered yet.
            </p>
          ) : (
            <ul className="space-y-2.5">
              {offers.map((offer) => {
                const offerName = englishPersonName(offer, 'Branch member');
                return (
                  <li
                    key={offer.offerId}
                    className="flex flex-wrap items-center justify-between gap-3 rounded-[16px] bg-white p-4 shadow-warm"
                  >
                    <div className="flex min-w-0 items-center gap-3">
                      <Monogram name={offerName} seed={offer.offerId} size="sm" />
                      <div className="min-w-0">
                        <p className="truncate text-sm font-semibold text-[#1F1A17]">{offerName}</p>
                        <p className="text-xs text-[#6B5F54]">
                          Offered {formatShortBranchDate(offer.offeredAt)}
                        </p>
                      </div>
                    </div>
                    <Button
                      variant="primary"
                      size="sm"
                      disabled={busy}
                      onClick={() => {
                        clearError();
                        setPendingAccept(offer);
                      }}
                    >
                      Accept offer
                    </Button>
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      )}

      <div>
        <Link
          href="/family-branches"
          className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
        >
          <ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
          <span>Back to all branches</span>
        </Link>
      </div>

      <Dialog
        open={pendingAccept !== null}
        onClose={() => {
          if (!busy) setPendingAccept(null);
        }}
        title="Accept offer?"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setPendingAccept(null)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handleAccept()}>
              {busy ? 'Accepting…' : 'Yes, make admin'}
            </Button>
          </>
        }
      >
        {pendingAccept && (
          <p className="text-sm text-[#3D352E]">
            Accept the offer from{' '}
            <strong className="text-[#1F1A17]">
              {englishPersonName(pendingAccept, 'this member')}
            </strong>{' '}
            to look after <strong className="text-[#1F1A17]">{name}</strong>?
          </p>
        )}
      </Dialog>
    </PageContainer>
  );
}

function BranchDetailContent({ accessToken, family }: BranchContextValue) {
  const params = useParams<{ id: string }>();
  const router = useRouter();
  const branchId = typeof params?.id === 'string' ? params.id : '';

  const [branch, setBranch] = useState<FamilyBranchDetailDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<{ message: string; lost: boolean } | null>(null);

  const [memberFilter, setMemberFilter] = useState('');
  const [successNote, setSuccessNote] = useState<string | null>(null);

  const [renameOpen, setRenameOpen] = useState(false);
  const [renameValue, setRenameValue] = useState('');
  const [renameError, setRenameError] = useState<string | null>(null);

  const [archiveOpen, setArchiveOpen] = useState(false);
  const [privacyOpen, setPrivacyOpen] = useState(false);
  const [movePerson, setMovePerson] = useState<PickedPerson | null>(null);
  const [moveConfirmOpen, setMoveConfirmOpen] = useState(false);
  const [offerConfirmOpen, setOfferConfirmOpen] = useState(false);

  const { busy, error: writeError, clearError, run } = useBranchWrite();

  const load = useCallback(async () => {
    if (!branchId) return;
    setLoading(true);
    setLoadError(null);
    try {
      const value = await FamilyBranchesApi.getOne(branchId, accessToken);
      setBranch(value);
    } catch (err: unknown) {
      setBranch(null);
      setLoadError({
        message: familyBranchErrorMessage(err, 'We could not load this branch right now.'),
        lost: isLostAnswerError(err),
      });
    } finally {
      setLoading(false);
    }
  }, [accessToken, branchId]);

  useEffect(() => {
    void load();
  }, [load]);

  const filteredMembers = useMemo(() => {
    if (!branch || isPrivateOutsideView(branch)) return [];
    const q = memberFilter.trim().toLowerCase();
    if (!q) return branch.members;
    return branch.members.filter((m) => englishPersonName(m).toLowerCase().includes(q));
  }, [branch, memberFilter]);

  if (loading) {
    return (
      <PageContainer className="space-y-4">
        <p role="status" className="text-sm text-[#574D44]">
          Checking branch details…
        </p>
        <Skeleton className="h-10 w-64 rounded-[12px]" />
        <div className="grid gap-6 lg:grid-cols-2">
          <Skeleton className="h-56 w-full rounded-[20px]" />
          <Skeleton className="h-56 w-full rounded-[20px]" />
        </div>
      </PageContainer>
    );
  }

  if (loadError || !branch) {
    return (
      <PageContainer className="space-y-4">
        <BranchErrorBanner
          title="We could not open this branch."
          message={loadError?.message ?? 'This branch could not be found.'}
          lostAnswer={loadError?.lost ?? false}
          onRetry={() => void load()}
        />
        <Link
          href="/family-branches"
          className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
        >
          Back to all branches
        </Link>
      </PageContainer>
    );
  }

  if (isPrivateOutsideView(branch)) {
    return (
      <PrivateOwnerView
        branch={branch}
        familyName={family.name}
        accessToken={accessToken}
        onReload={load}
      />
    );
  }

  const name = englishBranchName(branch);
  const allowRename = canRenameBranch(branch);
  const allowArchive = canArchiveBranch(branch);
  const allowMove = canMoveIntoBranch(branch);
  const allowJoin = canJoinBranch(branch);
  const allowPrivacy = canToggleBranchPrivacy(branch);
  const allowOffer = canOfferToLookAfterBranch(branch);

  const handleRename = async () => {
    const validation = validateBranchNameInput(renameValue);
    setRenameError(validation);
    if (validation) return;
    setSuccessNote(null);
    const trimmed = renameValue.normalize('NFC').replace(/\s+/g, ' ').trim();
    const result = await run(
      () =>
        FamilyBranchesApi.rename(
          branch.branchId,
          { nameEnglish: trimmed, version: branch.version },
          accessToken,
        ),
      'We could not rename this branch right now.',
    );
    if (!result) return;
    setRenameOpen(false);
    if (result.ok) {
      setBranch(result.value);
      setSuccessNote(`Branch renamed to ${englishBranchName(result.value)}.`);
    }
  };

  const handleArchive = async () => {
    setSuccessNote(null);
    const result = await run(
      () => FamilyBranchesApi.archive(branch.branchId, accessToken),
      'We could not archive this branch right now.',
    );
    if (!result) return;
    setArchiveOpen(false);
    if (result.ok) {
      navigateInFamily('/family-branches', router.push);
    }
  };

  const handlePrivacyToggle = async () => {
    const nextPrivate = !branch.isPrivate;
    setSuccessNote(null);
    const result = await run(
      () => FamilyBranchesApi.setPrivacy(branch.branchId, nextPrivate, accessToken),
      'We could not change the privacy setting right now.',
    );
    if (!result) return;
    setPrivacyOpen(false);
    if (result.ok) {
      setBranch(result.value);
      setSuccessNote(
        result.value.isPrivate
          ? `${name} is now private.`
          : `${name} is now open to the family.`,
      );
    }
  };

  const handleMove = async () => {
    if (!movePerson) return;
    setSuccessNote(null);
    const target = movePerson;
    const result = await run(
      () => FamilyBranchesApi.move(branch.branchId, { personId: target.personId }, accessToken),
      'We could not move this person right now.',
    );
    if (!result) return;
    setMoveConfirmOpen(false);
    if (result.ok) {
      setBranch(result.value);
      setMovePerson(null);
      setSuccessNote(`${target.nameEnglish} and everyone below them moved into ${name}.`);
    }
  };

  const handleOffer = async () => {
    setSuccessNote(null);
    const result = await run(
      () => FamilyBranchesApi.offerToLookAfter(branch.branchId, accessToken),
      'We could not send your offer right now.',
    );
    if (!result) return;
    setOfferConfirmOpen(false);
    if (result.ok) {
      setBranch(result.value);
      setSuccessNote('Your offer was sent to the family owner.');
    }
  };

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={family.name}
        title={name}
        description={
          branch.isPrivate
            ? 'Private branch. You are viewing this as a member.'
            : 'Open to the family.'
        }
        actions={
          <div className="flex flex-wrap gap-2">
            {allowRename && (
              <Button
                variant="secondary"
                size="md"
                onClick={() => {
                  clearError();
                  setRenameError(null);
                  setRenameValue(branch.nameEnglish ?? '');
                  setRenameOpen(true);
                }}
              >
                <Pencil className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                <span>Rename</span>
              </Button>
            )}
            <Link
              href={`/family-branches/admins?branchId=${encodeURIComponent(branch.branchId)}`}
              className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
            >
              <ShieldCheck className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
              <span>Branch admins</span>
            </Link>
            {allowMove && (
              <Link
                href={`/family-branches/new?from=${encodeURIComponent(branch.branchId)}`}
                className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white shadow-warm hover:bg-[#8A1224] sm:min-h-[40px]"
              >
                <GitBranch className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                <span>Split branch</span>
              </Link>
            )}
          </div>
        }
      />

      {successNote && (
        <div
          role="status"
          className="flex items-center gap-2.5 rounded-[16px] bg-[#E7F0E6] px-4 py-3 text-sm font-medium text-[#18331B]"
        >
          <CheckCircle2 className="h-4 w-4 shrink-0 text-[#2B5930]" strokeWidth={1.75} aria-hidden="true" />
          <span>{successNote}</span>
        </div>
      )}

      {writeError && (
        <BranchErrorBanner
          title="That change could not be completed."
          message={writeError.message}
          lostAnswer={writeError.lostAnswer}
          onRefresh={() => {
            clearError();
            void load();
          }}
          onRetry={!writeError.lostAnswer ? clearError : undefined}
          retryLabel="Dismiss"
        />
      )}

      {/* Status chips */}
      <div className="flex flex-wrap gap-2">
        {branch.isPrivate ? (
          <span className="inline-flex items-center gap-1.5 rounded-full bg-[#F9ECED] px-3.5 py-1.5 text-xs font-semibold text-[#8A1224]">
            <Lock className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
            Private branch
          </span>
        ) : (
          <span className="rounded-full bg-[#E7F0E6] px-3.5 py-1.5 text-xs font-semibold text-[#2B5930]">
            Open to family
          </span>
        )}
        {typeof branch.peopleCount === 'number' && (
          <span className="rounded-full bg-[#F3F0EB] px-3.5 py-1.5 text-xs font-semibold text-[#3D352E]">
            {branch.peopleCount} {branch.peopleCount === 1 ? 'person' : 'people'}
          </span>
        )}
        {branch.needsSecondAdmin ? (
          <span className="rounded-full bg-[#F8F1E1] px-3.5 py-1.5 text-xs font-semibold text-[#7A5A1E]">
            {branch.admins.length === 0 ? 'No admin left' : 'Only 1 admin · needs a second'}
          </span>
        ) : (
          <span className="rounded-full bg-[#E7F0E6] px-3.5 py-1.5 text-xs font-semibold text-[#2B5930]">
            {branch.admins.length} admins
          </span>
        )}
      </div>

      {allowOffer && (
        <section className="flex flex-col gap-3 rounded-[20px] bg-[#F8F1E1] p-4 sm:flex-row sm:items-center sm:justify-between sm:p-5">
          <div>
            <p className="text-sm font-bold text-[#1F1A17]">
              This private branch has no admin left.
            </p>
            <p className="text-xs text-[#543C12]">
              You can offer to look after {name}. The family owner only sees your name.
            </p>
          </div>
          <Button
            variant="primary"
            size="sm"
            disabled={busy}
            onClick={() => {
              clearError();
              setOfferConfirmOpen(true);
            }}
          >
            Offer to look after
          </Button>
        </section>
      )}

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.4fr)] lg:items-start">
        <div className="space-y-4">
          {/* First ancestor & admins */}
          <section className="space-y-4 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6">
            <div className="rounded-[16px] bg-white p-4 shadow-warm">
              <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54]">
                First ancestor
              </p>
              <p className="mt-1 break-words text-sm font-bold text-[#1F1A17]">
                {branch.firstAncestor ? englishPersonName(branch.firstAncestor) : 'Not listed'}
              </p>
            </div>

            <div className="space-y-2.5">
              <div className="flex items-center justify-between gap-2">
                <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54]">
                  Branch admins ({branch.admins.length})
                </p>
                <Link
                  href={`/family-branches/admins?branchId=${encodeURIComponent(branch.branchId)}`}
                  className="inline-flex min-h-[44px] items-center text-xs font-semibold text-[#A8182D] hover:underline"
                >
                  Manage
                </Link>
              </div>
              {branch.admins.length === 0 ? (
                <div className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
                  No admin chosen yet.
                </div>
              ) : (
                <ul className="space-y-2">
                  {branch.admins.map((admin, idx) => {
                    const adminName = englishPersonName(admin, 'Admin');
                    return (
                      <li
                        key={admin.personId ?? `admin-${idx}`}
                        className="flex items-center gap-3 rounded-[16px] bg-white p-3.5 shadow-warm"
                      >
                        <Monogram
                          name={adminName}
                          seed={admin.personId ?? `${branch.branchId}-${idx}`}
                          size="sm"
                        />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {adminName}
                          </p>
                          <p className="text-xs text-[#6B5F54]">
                            {admin.me ? 'Branch admin (you)' : 'Branch admin'}
                          </p>
                        </div>
                      </li>
                    );
                  })}
                </ul>
              )}
            </div>
          </section>

          {/* Privacy switch (branch admin only) */}
          {allowPrivacy && (
            <section className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6">
              <h2 className="text-base font-bold text-[#1F1A17]">Branch privacy</h2>
              <p className="text-xs leading-relaxed text-[#574D44]">
                {branch.isPrivate
                  ? 'Right now, people outside this branch cannot see its member list, posts, or events. You can open it once a day.'
                  : 'Right now, everyone in the family can see this branch. As a branch admin, you can make it private once a day.'}
              </p>
              <Button
                variant={branch.isPrivate ? 'secondary' : 'outline'}
                size="sm"
                disabled={busy}
                onClick={() => {
                  clearError();
                  setPrivacyOpen(true);
                }}
              >
                <Lock className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
                <span>{branch.isPrivate ? 'Make branch open' : 'Make branch private'}</span>
              </Button>
            </section>
          )}

          {/* Move a person into this branch (owner, open branch) */}
          {allowMove && (
            <section className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6">
              <h2 className="text-base font-bold text-[#1F1A17]">Move a line into {name}</h2>
              <p className="text-xs leading-relaxed text-[#574D44]">
                Pick a person to bring them and everyone below them into {name}. This can be undone
                for 7 days.
              </p>
              <EnglishPersonPicker
                id="move-person-search"
                label="Person to move in"
                token={accessToken}
                value={movePerson}
                onChange={(person) => {
                  clearError();
                  setMovePerson(person);
                }}
              />
              {movePerson && (
                <Button
                  variant="primary"
                  size="sm"
                  disabled={busy}
                  onClick={() => setMoveConfirmOpen(true)}
                >
                  <UserPlus className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
                  <span>Move into {name}</span>
                </Button>
              )}
            </section>
          )}

          {/* Join & Archive actions (owner, open branch) */}
          {(allowJoin || allowArchive) && (
            <section className="space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6">
              <h2 className="text-base font-bold text-[#1F1A17]">Branch actions</h2>
              <div className="flex flex-col gap-2.5 sm:flex-row sm:flex-wrap">
                {allowJoin && (
                  <Link
                    href={`/family-branches/join?source=${encodeURIComponent(branch.branchId)}`}
                    className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-white px-4 py-2 text-xs font-semibold text-[#1F1A17] shadow-warm hover:bg-[#FAF8F5] sm:min-h-[36px]"
                  >
                    <GitMerge className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                    <span>Join into another branch</span>
                  </Link>
                )}
                {allowArchive && (
                  <Button
                    variant="outline"
                    size="sm"
                    disabled={busy}
                    className="border-[#E7C2C8] bg-[#F9ECED] text-[#8A1224] hover:bg-[#F3DFE2]"
                    onClick={() => {
                      clearError();
                      setArchiveOpen(true);
                    }}
                  >
                    <Archive className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                    <span>Archive branch</span>
                  </Button>
                )}
              </div>
              {allowArchive && (
                <p className="text-xs text-[#6B5F54]">
                  Archiving puts this branch away without deleting any people. You can undo it
                  within 7 days in Move history.
                </p>
              )}
            </section>
          )}
        </div>

        {/* Members list */}
        <section
          aria-labelledby="branch-members-heading"
          className="space-y-4 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
        >
          <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
            <h2 id="branch-members-heading" className="text-base font-bold text-[#1F1A17]">
              Members ({branch.members.length})
            </h2>
            {branch.members.length > 5 && (
              <div className="relative w-full sm:w-56">
                <Search
                  className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <Input
                  aria-label="Filter members"
                  value={memberFilter}
                  onChange={(e) => setMemberFilter(e.target.value)}
                  placeholder="Find a member…"
                  className="h-10 pl-9"
                />
              </div>
            )}
          </div>

          {filteredMembers.length === 0 ? (
            <div className="rounded-[16px] bg-white p-5 text-sm text-[#574D44]">
              {memberFilter.trim() ? 'No matching members found.' : 'No members listed yet.'}
            </div>
          ) : (
            <ul className="space-y-2">
              {filteredMembers.slice(0, 60).map((member) => {
                const memberName = englishPersonName(member);
                return (
                  <li
                    key={member.personId}
                    className="flex flex-wrap items-center justify-between gap-3 rounded-[16px] bg-white px-4 py-3 shadow-warm"
                  >
                    <div className="flex min-w-0 items-center gap-3">
                      <Monogram name={memberName} seed={member.personId} size="sm" />
                      <p className="truncate text-sm font-semibold text-[#1F1A17]">{memberName}</p>
                    </div>
                    {allowMove && (
                      <Link
                        href={`/family-branches/new?from=${encodeURIComponent(branch.branchId)}&personId=${encodeURIComponent(member.personId)}&personName=${encodeURIComponent(memberName)}`}
                        className="inline-flex min-h-[44px] shrink-0 items-center rounded-full bg-[#F3F0EB] px-3 py-1 text-xs font-semibold text-[#1F1A17] hover:bg-[#E9E3DA]"
                      >
                        Split from here
                      </Link>
                    )}
                  </li>
                );
              })}
            </ul>
          )}

          {filteredMembers.length > 60 && (
            <p className="text-xs text-[#574D44]">
              Showing 60 of {filteredMembers.length} members. Filter by name to find someone.
            </p>
          )}
        </section>
      </div>

      <div>
        <Link
          href="/family-branches"
          className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
        >
          <ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
          <span>Back to all branches</span>
        </Link>
      </div>

      {/* Rename dialog */}
      <Dialog
        open={renameOpen}
        onClose={() => {
          if (!busy) setRenameOpen(false);
        }}
        title="Rename branch"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setRenameOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handleRename()}>
              {busy ? 'Saving…' : 'Save name'}
            </Button>
          </>
        }
      >
        <Field
          label="Branch name (English)"
          htmlFor="rename-branch-input"
          hint="Up to 60 characters"
          error={renameError ?? undefined}
        >
          <Input
            id="rename-branch-input"
            value={renameValue}
            maxLength={FAMILY_BRANCH_MAX_NAME_LENGTH}
            onChange={(e) => {
              setRenameValue(e.target.value);
              if (renameError) setRenameError(null);
            }}
          />
        </Field>
      </Dialog>

      {/* Archive confirmation dialog */}
      <Dialog
        open={archiveOpen}
        onClose={() => {
          if (!busy) setArchiveOpen(false);
        }}
        title="Archive this branch?"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setArchiveOpen(false)}>
              Cancel
            </Button>
            <Button variant="danger" disabled={busy} onClick={() => void handleArchive()}>
              {busy ? 'Archiving…' : 'Yes, archive branch'}
            </Button>
          </>
        }
      >
        <div className="space-y-3 text-sm text-[#3D352E]">
          <p>
            Are you sure you want to archive <strong className="text-[#1F1A17]">{name}</strong>?
          </p>
          <p>
            No people, links, posts, or photos are deleted. The branch label is put away and can be
            restored from Move history within 7 days.
          </p>
        </div>
      </Dialog>

      {/* Privacy toggle confirmation dialog */}
      <Dialog
        open={privacyOpen}
        onClose={() => {
          if (!busy) setPrivacyOpen(false);
        }}
        title={branch.isPrivate ? 'Make this branch open?' : 'Make this branch private?'}
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setPrivacyOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handlePrivacyToggle()}>
              {busy
                ? 'Saving…'
                : branch.isPrivate
                ? 'Yes, make open'
                : 'Yes, make private'}
            </Button>
          </>
        }
      >
        <p className="text-sm text-[#3D352E]">
          {branch.isPrivate
            ? `Everyone in ${family.name} will be able to see ${name} again. You can only change privacy once a day.`
            : `People outside ${name} (including the family owner) will only see that it exists, its first ancestor, and who looks after it. Directly connected relatives still see each other. You can only change privacy once a day.`}
        </p>
      </Dialog>

      {/* Move confirmation dialog */}
      <Dialog
        open={moveConfirmOpen}
        onClose={() => {
          if (!busy) setMoveConfirmOpen(false);
        }}
        title="Confirm move"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setMoveConfirmOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handleMove()}>
              {busy ? 'Moving…' : 'Yes, move into branch'}
            </Button>
          </>
        }
      >
        {movePerson && (
          <p className="text-sm text-[#3D352E]">
            Move <strong className="text-[#1F1A17]">{movePerson.nameEnglish}</strong> and everyone
            below them into <strong className="text-[#1F1A17]">{name}</strong>? You can undo this
            within 7 days in Move history.
          </p>
        )}
      </Dialog>

      {/* Member offer confirmation dialog */}
      <Dialog
        open={offerConfirmOpen}
        onClose={() => {
          if (!busy) setOfferConfirmOpen(false);
        }}
        title="Offer to look after this branch?"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setOfferConfirmOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handleOffer()}>
              {busy ? 'Sending…' : 'Yes, send offer'}
            </Button>
          </>
        }
      >
        <p className="text-sm text-[#3D352E]">
          Your name will be shown to the family owner as offering to look after{' '}
          <strong className="text-[#1F1A17]">{name}</strong>.
        </p>
      </Dialog>
    </PageContainer>
  );
}

export default function FamilyBranchDetailPage() {
  return <BranchGuard>{(ctx) => <BranchDetailContent {...ctx} />}</BranchGuard>;
}
