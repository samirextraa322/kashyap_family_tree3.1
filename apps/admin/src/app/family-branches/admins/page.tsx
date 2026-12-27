'use client';

import React, { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import {
  AlertTriangle,
  CheckCircle2,
  Hand,
  Info,
  Lock,
  Search,
  UserPlus,
  Users,
} from 'lucide-react';
import type {
  FamilyBranchAdminDto,
  FamilyBranchAdminOfferDto,
  FamilyBranchDetailDto,
  FamilyBranchDto,
  FamilyBranchesDto,
} from '@kashyap/contracts';
import {
  canAddBranchAdmin,
  canOfferToLookAfterBranch,
  canRemoveBranchAdmin,
  canReviewBranchOffers,
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  FAMILY_BRANCH_MAX_ADMINS,
  formatShortBranchDate,
  isLostAnswerError,
  FamilyBranchesApi,
} from '../../../lib/family-branches';
import { Monogram } from '../../../components/Monogram';
import { Button, Dialog, Input, PageContainer, PageHeader, Skeleton } from '../../../components/ui';
import { BranchErrorBanner } from '../../../components/family-branches/BranchErrorBanner';
import { BranchGuard, type BranchContextValue } from '../../../components/family-branches/BranchGuard';
import { useBranchWrite } from '../../../components/family-branches/useBranchWrite';

function BranchAdminsContent({ accessToken, family }: BranchContextValue) {
  const searchParams = useSearchParams();
  const initialBranchId = searchParams?.get('branchId') || '';

  const [listDto, setListDto] = useState<FamilyBranchesDto | null>(null);
  const [listLoading, setListLoading] = useState(true);
  const [listError, setListError] = useState<{ message: string; lost: boolean } | null>(null);

  const [selectedId, setSelectedId] = useState<string>('');
  const [detail, setDetail] = useState<FamilyBranchDetailDto | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState<{ message: string; lost: boolean } | null>(null);

  const [offers, setOffers] = useState<FamilyBranchAdminOfferDto[] | null>(null);
  const [offersError, setOffersError] = useState<string | null>(null);

  const [search, setSearch] = useState('');
  const [successNote, setSuccessNote] = useState<string | null>(null);
  const [pendingRemove, setPendingRemove] = useState<FamilyBranchAdminDto | null>(null);
  const [pendingAdd, setPendingAdd] = useState<{ personId: string; nameEnglish: string } | null>(null);
  const [pendingAccept, setPendingAccept] = useState<FamilyBranchAdminOfferDto | null>(null);
  const [confirmOfferOpen, setConfirmOfferOpen] = useState(false);

  const { busy, error: writeError, clearError, run } = useBranchWrite();

  const loadList = useCallback(async () => {
    setListLoading(true);
    setListError(null);
    try {
      const value = await FamilyBranchesApi.list(family.familyId, accessToken);
      setListDto(value);
      const all = value.branches;
      if (all.length > 0) {
        setSelectedId((prev) => {
          if (prev && all.some((b) => b.branchId === prev)) return prev;
          if (initialBranchId && all.some((b) => b.branchId === initialBranchId)) {
            return initialBranchId;
          }
          return all.find((b) => b.needsSecondAdmin)?.branchId ?? all[0].branchId;
        });
      } else {
        setSelectedId('');
      }
    } catch (err: unknown) {
      setListDto(null);
      setListError({
        message: familyBranchErrorMessage(
          err,
          'We could not load your branches right now. Nothing was changed.',
        ),
        lost: isLostAnswerError(err),
      });
    } finally {
      setListLoading(false);
    }
  }, [accessToken, family.familyId, initialBranchId]);

  const loadDetail = useCallback(
    async (branchId: string) => {
      if (!branchId) {
        setDetail(null);
        setOffers(null);
        return;
      }
      setDetailLoading(true);
      setDetailError(null);
      setOffers(null);
      setOffersError(null);
      try {
        const value = await FamilyBranchesApi.getOne(branchId, accessToken);
        setDetail(value);
        if (canReviewBranchOffers(value)) {
          try {
            const offerData = await FamilyBranchesApi.listOffers(branchId, accessToken);
            setOffers(Array.isArray(offerData?.offers) ? offerData.offers : []);
          } catch (err: unknown) {
            setOffersError(
              familyBranchErrorMessage(err, 'Could not load offers right now.'),
            );
          }
        }
      } catch (err: unknown) {
        setDetail(null);
        setDetailError({
          message: familyBranchErrorMessage(
            err,
            'We could not load this branch’s admins right now.',
          ),
          lost: isLostAnswerError(err),
        });
      } finally {
        setDetailLoading(false);
      }
    },
    [accessToken],
  );

  useEffect(() => {
    void loadList();
  }, [loadList]);

  useEffect(() => {
    if (selectedId) {
      void loadDetail(selectedId);
      setSearch('');
      clearError();
      setSuccessNote(null);
    }
  }, [selectedId, loadDetail, clearError]);

  const branches: FamilyBranchDto[] = listDto?.branches ?? [];

  const candidateMembers = useMemo(() => {
    if (!detail || (detail.isPrivate && !detail.isMember)) return [];
    const existingAdminIds = new Set(
      detail.admins.map((a) => a.personId).filter((id): id is string => Boolean(id)),
    );
    const query = search.trim().toLowerCase();
    return detail.members.filter((member) => {
      if (existingAdminIds.has(member.personId)) return false;
      if (!query) return true;
      return englishPersonName(member).toLowerCase().includes(query);
    });
  }, [detail, search]);

  const handleAddAdmin = async () => {
    if (!detail || !pendingAdd) return;
    setSuccessNote(null);
    const target = pendingAdd;
    const result = await run(
      () => FamilyBranchesApi.addAdmin(detail.branchId, target.personId, accessToken),
      'We could not add this admin. Nobody lost access.',
    );
    if (!result) return;
    setPendingAdd(null);
    if (result.ok) {
      setDetail(result.value);
      setSuccessNote(`${target.nameEnglish} is now an admin of ${englishBranchName(detail)}.`);
      void loadList();
    }
  };

  const handleRemoveAdmin = async () => {
    if (!detail || !pendingRemove?.personId) return;
    setSuccessNote(null);
    const target = pendingRemove;
    const targetName = englishPersonName(target, 'This admin');
    const result = await run(
      () => FamilyBranchesApi.removeAdmin(detail.branchId, target.personId!, accessToken),
      'We could not remove this admin. Nobody lost access.',
    );
    if (!result) return;
    setPendingRemove(null);
    if (result.ok) {
      setDetail(result.value);
      setSuccessNote(
        target.me
          ? `You stepped down as an admin of ${englishBranchName(detail)}.`
          : `${targetName} is no longer an admin of ${englishBranchName(detail)}. They remain a regular member.`,
      );
      if (canReviewBranchOffers(result.value)) {
        void loadDetail(result.value.branchId);
      }
      void loadList();
    }
  };

  const handleOffer = async () => {
    if (!detail) return;
    setSuccessNote(null);
    const result = await run(
      () => FamilyBranchesApi.offerToLookAfter(detail.branchId, accessToken),
      'We could not send your offer right now.',
    );
    if (!result) return;
    setConfirmOfferOpen(false);
    if (result.ok) {
      setDetail(result.value);
      setSuccessNote('Your offer was sent to the family owner.');
    }
  };

  const handleAcceptOffer = async () => {
    if (!detail || !pendingAccept) return;
    setSuccessNote(null);
    const target = pendingAccept;
    const targetName = englishPersonName(target, 'This member');
    const result = await run(
      () => FamilyBranchesApi.acceptOffer(detail.branchId, target.offerId, accessToken),
      'We could not accept this offer right now.',
    );
    if (!result) return;
    setPendingAccept(null);
    if (result.ok) {
      setDetail(result.value);
      setOffers(null);
      setSuccessNote(`${targetName} is now an admin of ${englishBranchName(detail)}.`);
      void loadList();
    }
  };

  const branchName = englishBranchName(detail);
  const allowAdd = detail ? canAddBranchAdmin(detail) : false;
  const allowReviewOffers = detail ? canReviewBranchOffers(detail) : false;
  const allowOfferSelf = detail ? canOfferToLookAfterBranch(detail) : false;
  const isPrivateOutside = Boolean(detail && detail.isPrivate && !detail.isMember);

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={family.name}
        title="Branch admins"
        description="Choose, change, or remove who looks after each branch. Every branch should have two admins."
        actions={
          <Link
            href="/family-branches"
            className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
          >
            Back to branches
          </Link>
        }
      />

      {listLoading && (
        <div className="space-y-3">
          <p role="status" className="text-sm text-[#574D44]">
            Loading branches…
          </p>
          <div className="grid gap-6 lg:grid-cols-[300px_minmax(0,1fr)]">
            <Skeleton className="h-64 w-full rounded-[20px]" />
            <Skeleton className="h-64 w-full rounded-[20px]" />
          </div>
        </div>
      )}

      {!listLoading && listError && (
        <BranchErrorBanner
          title="We could not load your branches."
          message={listError.message}
          lostAnswer={listError.lost}
          onRetry={() => void loadList()}
        />
      )}

      {!listLoading && !listError && branches.length === 0 && (
        <section className="rounded-[20px] bg-[#F3F0EB] p-6 sm:p-10">
          <div className="mx-auto max-w-md space-y-3 text-center">
            <h2 className="text-lg font-bold text-[#1F1A17]">No branches yet.</h2>
            <p className="text-sm text-[#574D44]">
              Create a branch first before assigning branch admins.
            </p>
          </div>
        </section>
      )}

      {!listLoading && !listError && branches.length > 0 && (
        <div className="grid gap-6 lg:grid-cols-[300px_minmax(0,1fr)] lg:items-start">
          {/* Left selector list */}
          <div className="space-y-4">
            <section aria-label="All branches" className="space-y-2">
              <p className="px-1 text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                All branches ({branches.length})
              </p>
              <ul className="space-y-2">
                {branches.map((branch) => {
                  const name = englishBranchName(branch);
                  const active = branch.branchId === selectedId;
                  const adminNames = branch.admins
                    .map((a) => englishPersonName(a, 'Admin'))
                    .join(', ');
                  return (
                    <li key={branch.branchId}>
                      <button
                        type="button"
                        onClick={() => setSelectedId(branch.branchId)}
                        aria-current={active ? 'true' : undefined}
                        className={`flex min-h-[64px] w-full items-center justify-between gap-3 rounded-[16px] border p-3.5 text-left transition-colors ${
                          active
                            ? 'border-[#E7C2C8] bg-[#F9ECED]'
                            : 'border-transparent bg-[#F3F0EB] hover:bg-[#E9E3DA]'
                        }`}
                      >
                        <div className="flex min-w-0 items-center gap-3">
                          <Monogram name={name} seed={branch.branchId} size="sm" />
                          <div className="min-w-0">
                            <p className="truncate text-sm font-bold text-[#1F1A17]">{name}</p>
                            <p className="mt-0.5 truncate text-xs text-[#574D44]">
                              {branch.isPrivate
                                ? branch.admins.length === 0
                                  ? 'Private · No admin'
                                  : `Private · ${branch.admins.length} ${branch.admins.length === 1 ? 'admin' : 'admins'}`
                                : branch.needsSecondAdmin
                                ? branch.admins.length === 0
                                  ? 'No admin yet'
                                  : '1 of 2 admins · needs help'
                                : adminNames}
                            </p>
                          </div>
                        </div>
                        <span
                          className={`inline-flex h-6 min-w-[24px] shrink-0 items-center justify-center rounded-full px-1.5 text-xs font-bold ${
                            branch.needsSecondAdmin
                              ? 'bg-[#F1E4C6] text-[#7A5A1E]'
                              : 'bg-white text-[#3D352E]'
                          }`}
                        >
                          {branch.isPrivate && !branch.isMember && !branch.canManage
                            ? '—'
                            : branch.admins.length}
                        </span>
                      </button>
                    </li>
                  );
                })}
              </ul>
            </section>

            <div className="hidden rounded-[20px] bg-[#F3F0EB] p-4 text-xs leading-relaxed text-[#574D44] lg:block">
              <p className="font-semibold text-[#1F1A17]">Good to know</p>
              <p className="mt-1">
                Branch admins care for their own branch. Having two admins ensures nobody gets
                locked out if one elder loses their phone.
              </p>
            </div>
          </div>

          {/* Right detail panel */}
          <div className="min-w-0 space-y-5">
            {successNote && (
              <div
                role="status"
                className="flex items-center gap-2.5 rounded-[16px] bg-[#E7F0E6] px-4 py-3 text-sm font-medium text-[#18331B]"
              >
                <CheckCircle2
                  className="h-4 w-4 shrink-0 text-[#2B5930]"
                  strokeWidth={1.75}
                  aria-hidden="true"
                />
                <span>{successNote}</span>
              </div>
            )}

            {writeError && (
              <BranchErrorBanner
                title="We could not update the branch admins."
                message={writeError.message}
                lostAnswer={writeError.lostAnswer}
                onRefresh={() => {
                  clearError();
                  void loadDetail(selectedId);
                  void loadList();
                }}
                onRetry={!writeError.lostAnswer ? clearError : undefined}
                retryLabel="Dismiss"
              />
            )}

            {detailLoading && (
              <div className="space-y-4">
                <p role="status" className="text-sm text-[#574D44]">
                  Loading admins…
                </p>
                <Skeleton className="h-24 w-full rounded-[20px]" />
                <Skeleton className="h-48 w-full rounded-[20px]" />
              </div>
            )}

            {!detailLoading && detailError && (
              <BranchErrorBanner
                title="We could not load this branch."
                message={detailError.message}
                lostAnswer={detailError.lost}
                onRetry={() => void loadDetail(selectedId)}
              />
            )}

            {!detailLoading && !detailError && detail && (
              <>
                {/* Warning banner when under 2 admins */}
                {detail.needsSecondAdmin && (
                  <div
                    role="status"
                    className="flex items-start gap-3 rounded-[20px] bg-[#F9ECED] p-4 sm:p-5"
                  >
                    <AlertTriangle
                      className="mt-0.5 h-5 w-5 shrink-0 text-[#A8182D]"
                      strokeWidth={1.75}
                      aria-hidden="true"
                    />
                    <div className="min-w-0 space-y-1">
                      <p className="text-sm font-bold text-[#8A1224]">
                        {detail.admins.length === 0
                          ? `No admin is left for ${branchName}`
                          : `Only 1 admin is left for ${branchName}`}
                      </p>
                      <p className="text-xs leading-relaxed text-[#6E0E1D]">
                        {detail.isPrivate && !detail.isMember
                          ? detail.admins.length === 0
                            ? 'Members of this private branch can offer to look after it. As family owner, you only see the names of those who offer.'
                            : 'This branch is private. Only its own admins can choose a second admin.'
                          : detail.admins.length === 0
                          ? 'Please add a trusted adult from this branch so it has someone to look after it.'
                          : 'Please add a second trusted adult from this branch so it is never left with nobody.'}
                      </p>
                    </div>
                  </div>
                )}

                {/* Current admins card */}
                <section
                  aria-labelledby="current-admins-heading"
                  className="space-y-4 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
                >
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <h2 id="current-admins-heading" className="text-base font-bold text-[#1F1A17]">
                      Current admins · {branchName}
                      {typeof detail.peopleCount === 'number'
                        ? ` (${detail.peopleCount} ${detail.peopleCount === 1 ? 'person' : 'people'})`
                        : ''}
                    </h2>
                    {detail.isPrivate && !detail.isMember ? (
                      <span className="inline-flex items-center gap-1 rounded-full bg-white px-3 py-1 text-xs font-semibold text-[#8A1224]">
                        <Lock className="h-3 w-3" strokeWidth={1.75} aria-hidden="true" />
                        Private
                      </span>
                    ) : (
                      <span
                        className={`rounded-full px-3 py-1 text-xs font-semibold ${
                          detail.admins.length >= 2
                            ? 'bg-[#E7F0E6] text-[#2B5930]'
                            : 'bg-[#F8F1E1] text-[#7A5A1E]'
                        }`}
                      >
                        {detail.admins.length} of 2 recommended (max {FAMILY_BRANCH_MAX_ADMINS})
                      </span>
                    )}
                  </div>

                  {detail.admins.length === 0 ? (
                    <div className="rounded-[16px] bg-white p-5 text-sm text-[#574D44]">
                      {isPrivateOutside && !detail.canManage
                        ? 'This branch is private. Its admin details are not shown to you.'
                        : 'No admin is looking after this branch right now.'}
                    </div>
                  ) : (
                    <div className="grid gap-3 sm:grid-cols-2">
                      {detail.admins.map((admin, idx) => {
                        const name = englishPersonName(admin, 'Admin');
                        const canRemove = canRemoveBranchAdmin(detail, admin);
                        return (
                          <div
                            key={admin.personId ?? `admin-${idx}`}
                            className="flex flex-col justify-between gap-3 rounded-[16px] bg-white p-4 shadow-warm"
                          >
                            <div className="flex items-center gap-3">
                              <Monogram
                                name={name}
                                seed={admin.personId ?? `${detail.branchId}-${idx}`}
                                size="md"
                              />
                              <div className="min-w-0">
                                <p className="break-words text-sm font-bold text-[#1F1A17]">
                                  {name}
                                </p>
                                <p className="text-xs text-[#6B5F54]">
                                  {admin.me ? 'Branch admin (you)' : 'Branch admin'}
                                </p>
                              </div>
                            </div>

                            {canRemove && (
                              <div className="space-y-1.5">
                                <Button
                                  variant="secondary"
                                  size="sm"
                                  disabled={busy}
                                  className="w-full"
                                  onClick={() => {
                                    clearError();
                                    setPendingRemove(admin);
                                  }}
                                >
                                  {admin.me ? 'Step down' : 'Remove'}
                                </Button>
                                {detail.admins.length === 1 && (
                                  <p className="text-[11px] font-medium text-[#8A1224]">
                                    Warning: removing leaves this branch with no admin.
                                  </p>
                                )}
                              </div>
                            )}
                          </div>
                        );
                      })}

                      {detail.admins.length === 1 && !isPrivateOutside && (
                        <div className="flex flex-col items-center justify-center rounded-[16px] border border-dashed border-[#C5A25D] bg-[#FAF8F5] p-4 text-center">
                          <UserPlus
                            className="h-5 w-5 text-[#7A5A1E]"
                            strokeWidth={1.65}
                            aria-hidden="true"
                          />
                          <p className="mt-2 text-sm font-semibold text-[#1F1A17]">
                            Second admin needed
                          </p>
                          <p className="mt-0.5 text-xs text-[#574D44]">
                            {allowAdd
                              ? 'Pick a member below to share care of this branch.'
                              : 'Only the family owner or this branch’s admins can add one.'}
                          </p>
                        </div>
                      )}
                    </div>
                  )}

                  {isPrivateOutside && detail.admins.length > 0 && (
                    <p className="text-xs text-[#574D44]">
                      Because {branchName} is private, only its own admins can add or remove admins.
                    </p>
                  )}
                </section>

                {/* Member offer to rescue a private branch with no admin */}
                {allowOfferSelf && (
                  <section className="space-y-3 rounded-[20px] bg-[#F8F1E1] p-4 sm:p-6">
                    <div className="flex items-start gap-3">
                      <Hand
                        className="mt-0.5 h-5 w-5 shrink-0 text-[#7A5A1E]"
                        strokeWidth={1.65}
                        aria-hidden="true"
                      />
                      <div className="space-y-1">
                        <h2 className="text-base font-bold text-[#1F1A17]">
                          Offer to look after {branchName}
                        </h2>
                        <p className="text-xs leading-relaxed text-[#543C12]">
                          This private branch has no admin left. You can offer to become its admin.
                          The family owner only sees the names of members who offer.
                        </p>
                      </div>
                    </div>
                    <Button
                      variant="primary"
                      size="sm"
                      disabled={busy}
                      onClick={() => {
                        clearError();
                        setConfirmOfferOpen(true);
                      }}
                    >
                      Offer to look after this branch
                    </Button>
                  </section>
                )}

                {/* Owner reviewing offers for a private branch with no admin */}
                {allowReviewOffers && (
                  <section
                    aria-labelledby="admin-offers-heading"
                    className="space-y-4 rounded-[20px] bg-[#F8F1E1] p-4 sm:p-6"
                  >
                    <div>
                      <h2 id="admin-offers-heading" className="text-base font-bold text-[#1F1A17]">
                        Offers to look after {branchName}
                      </h2>
                      <p className="mt-0.5 text-xs leading-relaxed text-[#543C12]">
                        Members who offered appear by name only. You cannot browse the private
                        member list.
                      </p>
                    </div>

                    {offersError ? (
                      <BranchErrorBanner message={offersError} />
                    ) : offers === null ? (
                      <Skeleton className="h-16 w-full rounded-[14px] bg-white/80" />
                    ) : offers.length === 0 ? (
                      <div className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
                        No members have offered yet. When a member of {branchName} offers, their
                        name will appear here.
                      </div>
                    ) : (
                      <ul className="space-y-2.5">
                        {offers.map((offer) => {
                          const name = englishPersonName(offer, 'Branch member');
                          return (
                            <li
                              key={offer.offerId}
                              className="flex flex-wrap items-center justify-between gap-3 rounded-[16px] bg-white p-4 shadow-warm"
                            >
                              <div className="flex min-w-0 items-center gap-3">
                                <Monogram name={name} seed={offer.offerId} size="sm" />
                                <div className="min-w-0">
                                  <p className="truncate text-sm font-semibold text-[#1F1A17]">
                                    {name}
                                  </p>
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

                {/* Candidate members list when viewer may add an admin */}
                {detail.admins.length >= FAMILY_BRANCH_MAX_ADMINS &&
                (detail.isPrivate ? detail.isAdmin : detail.canManage) ? (
                  <div className="rounded-[20px] bg-[#E7F0E6] p-4 text-sm text-[#234A27]">
                    {branchName} already has {FAMILY_BRANCH_MAX_ADMINS} admins, which is the most
                    allowed.
                  </div>
                ) : allowAdd ? (
                  <section
                    aria-labelledby="candidate-members-heading"
                    className="space-y-4 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
                  >
                    <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                      <h2
                        id="candidate-members-heading"
                        className="text-base font-bold text-[#1F1A17]"
                      >
                        Members in {branchName}
                      </h2>
                      <div className="relative w-full sm:w-60">
                        <Search
                          className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                          strokeWidth={1.65}
                          aria-hidden="true"
                        />
                        <Input
                          aria-label="Find a member"
                          value={search}
                          onChange={(e) => setSearch(e.target.value)}
                          placeholder="Find a member…"
                          className="h-10 pl-9"
                        />
                      </div>
                    </div>

                    {candidateMembers.length === 0 ? (
                      <div className="rounded-[16px] bg-white p-5 text-sm text-[#574D44]">
                        {search.trim()
                          ? 'No matching members found.'
                          : 'No other members are available to pick in this branch yet.'}
                      </div>
                    ) : (
                      <ul className="space-y-2.5">
                        {candidateMembers.slice(0, 40).map((member) => {
                          const name = englishPersonName(member);
                          return (
                            <li
                              key={member.personId}
                              className="flex flex-wrap items-center justify-between gap-3 rounded-[16px] bg-white p-4 shadow-warm"
                            >
                              <div className="flex min-w-0 items-center gap-3">
                                <Monogram name={name} seed={member.personId} size="sm" />
                                <p className="truncate text-sm font-semibold text-[#1F1A17]">
                                  {name}
                                </p>
                              </div>
                              <Button
                                variant="secondary"
                                size="sm"
                                disabled={busy}
                                onClick={() => {
                                  clearError();
                                  setPendingAdd({ personId: member.personId, nameEnglish: name });
                                }}
                              >
                                Make admin
                              </Button>
                            </li>
                          );
                        })}
                      </ul>
                    )}

                    <div className="flex items-start gap-2.5 text-xs leading-relaxed text-[#574D44]">
                      <Info
                        className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                        strokeWidth={1.65}
                        aria-hidden="true"
                      />
                      <p>
                        Only adults (18 or older) who have joined with their own account can be made
                        an admin. The server checks this when you confirm.
                      </p>
                    </div>
                  </section>
                ) : null}

                {!isPrivateOutside && detail.admins.length > 0 && (
                  <div className="flex items-start gap-2.5 rounded-[16px] bg-[#FAF8F5] px-4 py-3 text-xs leading-relaxed text-[#574D44]">
                    <Users
                      className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                      strokeWidth={1.65}
                      aria-hidden="true"
                    />
                    <p>
                      Removing an admin asks for a second confirmation and sends a polite notice.
                      They remain a regular member of the branch.
                    </p>
                  </div>
                )}
              </>
            )}
          </div>
        </div>
      )}

      {/* Confirm add admin */}
      <Dialog
        open={pendingAdd !== null}
        onClose={() => {
          if (!busy) setPendingAdd(null);
        }}
        title="Confirm branch admin"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setPendingAdd(null)}>
              Cancel
            </Button>
            <Button variant="primary" disabled={busy} onClick={() => void handleAddAdmin()}>
              {busy ? 'Saving…' : 'Yes, make admin'}
            </Button>
          </>
        }
      >
        {pendingAdd && (
          <p className="text-sm text-[#3D352E]">
            Make <strong className="text-[#1F1A17]">{pendingAdd.nameEnglish}</strong> an admin of{' '}
            <strong className="text-[#1F1A17]">{branchName}</strong>? They will be notified.
          </p>
        )}
      </Dialog>

      {/* Confirm remove/step down admin */}
      <Dialog
        open={pendingRemove !== null}
        onClose={() => {
          if (!busy) setPendingRemove(null);
        }}
        title={pendingRemove?.me ? 'Step down as admin?' : 'Remove branch admin?'}
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setPendingRemove(null)}>
              Cancel
            </Button>
            <Button variant="danger" disabled={busy} onClick={() => void handleRemoveAdmin()}>
              {busy ? 'Removing…' : pendingRemove?.me ? 'Yes, step down' : 'Yes, remove admin'}
            </Button>
          </>
        }
      >
        {pendingRemove && (
          <div className="space-y-3 text-sm text-[#3D352E]">
            <p>
              {pendingRemove.me ? (
                <>
                  You will step down as an admin of{' '}
                  <strong className="text-[#1F1A17]">{branchName}</strong> and stay a regular
                  member.
                </>
              ) : (
                <>
                  <strong className="text-[#1F1A17]">
                    {englishPersonName(pendingRemove, 'This admin')}
                  </strong>{' '}
                  will no longer be an admin of{' '}
                  <strong className="text-[#1F1A17]">{branchName}</strong>. They remain a regular
                  member.
                </>
              )}
            </p>
            {detail && detail.admins.length === 1 && (
              <p className="rounded-[12px] bg-[#F9ECED] px-3.5 py-2.5 text-xs font-semibold text-[#8A1224]">
                This leaves {branchName} with no admin.
                {detail.isPrivate
                  ? ' Because it is private, members will need to offer to look after it.'
                  : ''}
              </p>
            )}
          </div>
        )}
      </Dialog>

      {/* Confirm member offer */}
      <Dialog
        open={confirmOfferOpen}
        onClose={() => {
          if (!busy) setConfirmOfferOpen(false);
        }}
        title="Offer to look after this branch?"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setConfirmOfferOpen(false)}>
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
          <strong className="text-[#1F1A17]">{branchName}</strong>. Nothing else inside this private
          branch is revealed.
        </p>
      </Dialog>

      {/* Confirm accept offer */}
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
            <Button variant="primary" disabled={busy} onClick={() => void handleAcceptOffer()}>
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
            to look after <strong className="text-[#1F1A17]">{branchName}</strong>?
          </p>
        )}
      </Dialog>
    </PageContainer>
  );
}

export default function FamilyBranchAdminsPage() {
  return (
    <BranchGuard>
      {(ctx) => (
        <Suspense
          fallback={
            <PageContainer>
              <p className="text-sm text-[#574D44]">Loading branch admins…</p>
            </PageContainer>
          }
        >
          <BranchAdminsContent {...ctx} />
        </Suspense>
      )}
    </BranchGuard>
  );
}
