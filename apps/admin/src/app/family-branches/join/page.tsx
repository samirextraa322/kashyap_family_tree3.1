'use client';

import { navigateInFamily } from '../../../lib/session';

import React, { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import {
  AlertTriangle,
  ArrowLeft,
  ArrowRight,
  Check,
  FileText,
  GitMerge,
  Lock,
  Plus,
  Undo2,
  Users,
} from 'lucide-react';
import type { FamilyBranchAdminDto, FamilyBranchDto, FamilyBranchesDto } from '@kashyap/contracts';
import {
  canCreateBranch,
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  FAMILY_BRANCH_MAX_CREATE_ADMINS,
  isLostAnswerError,
  FamilyBranchesApi,
} from '../../../lib/family-branches';
import { BRANCH_JOIN_EXPLANATION } from '../../../lib/join-review';
import { Monogram } from '../../../components/Monogram';
import {
  Button,
  Dialog,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
} from '../../../components/ui';
import { BranchErrorBanner } from '../../../components/family-branches/BranchErrorBanner';
import { BranchGuard, type BranchContextValue } from '../../../components/family-branches/BranchGuard';
import { useBranchWrite } from '../../../components/family-branches/useBranchWrite';

interface AdminChoice {
  personId: string;
  nameEnglish: string;
  fromBranchName: string;
}

function JoinBranchesContent({ accessToken, family, isOwner }: BranchContextValue) {
  const router = useRouter();
  const searchParams = useSearchParams();
  const presetSourceId = searchParams?.get('source') || '';

  const [data, setData] = useState<FamilyBranchesDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<{ message: string; lost: boolean } | null>(null);

  const [sourceId, setSourceId] = useState('');
  const [intoId, setIntoId] = useState('');
  const [keptAdminIds, setKeptAdminIds] = useState<string[]>([]);
  const [adminsTouched, setAdminsTouched] = useState(false);

  const [confirmOpen, setConfirmOpen] = useState(false);
  const [confirmText, setConfirmText] = useState('');
  const { busy, error: writeError, clearError, run } = useBranchWrite();

  const load = useCallback(async () => {
    setLoading(true);
    setLoadError(null);
    try {
      const value = await FamilyBranchesApi.list(family.familyId, accessToken);
      setData(value);
      const open = value.branches.filter((b) => !b.isPrivate);
      if (open.length >= 2) {
        const pickedSource =
          open.find((b) => b.branchId === presetSourceId)?.branchId ?? open[0].branchId;
        const pickedInto =
          open.find((b) => b.branchId !== pickedSource)?.branchId ?? open[1].branchId;
        setSourceId((prev) => (open.some((b) => b.branchId === prev) ? prev : pickedSource));
        setIntoId((prev) =>
          open.some((b) => b.branchId === prev && b.branchId !== pickedSource)
            ? prev
            : pickedInto,
        );
      }
    } catch (err: unknown) {
      setData(null);
      setLoadError({
        message: familyBranchErrorMessage(
          err,
          'We could not load your branches right now. Nothing was changed.',
        ),
        lost: isLostAnswerError(err),
      });
    } finally {
      setLoading(false);
    }
  }, [accessToken, family.familyId, presetSourceId]);

  useEffect(() => {
    if (isOwner) void load();
    else setLoading(false);
  }, [isOwner, load]);

  const openBranches = useMemo(
    () => (data?.branches ?? []).filter((b) => !b.isPrivate),
    [data],
  );
  const privateBranches = useMemo(
    () => (data?.branches ?? []).filter((b) => b.isPrivate),
    [data],
  );

  const sourceBranch: FamilyBranchDto | undefined = openBranches.find(
    (b) => b.branchId === sourceId,
  );
  const intoBranch: FamilyBranchDto | undefined = openBranches.find((b) => b.branchId === intoId);

  const combinedAdmins = useMemo<AdminChoice[]>(() => {
    const map = new Map<string, AdminChoice>();
    const addFrom = (branch: FamilyBranchDto | undefined) => {
      if (!branch) return;
      const bName = englishBranchName(branch);
      branch.admins.forEach((admin: FamilyBranchAdminDto) => {
        if (!admin.personId) return;
        if (!map.has(admin.personId)) {
          map.set(admin.personId, {
            personId: admin.personId,
            nameEnglish: englishPersonName(admin, 'Admin'),
            fromBranchName: bName,
          });
        }
      });
    };
    addFrom(intoBranch);
    addFrom(sourceBranch);
    return Array.from(map.values());
  }, [intoBranch, sourceBranch]);

  useEffect(() => {
    if (!intoBranch || !sourceBranch || adminsTouched) return;
    const defaults = intoBranch.admins
      .map((a) => a.personId)
      .filter((id): id is string => Boolean(id))
      .slice(0, FAMILY_BRANCH_MAX_CREATE_ADMINS);
    setKeptAdminIds(defaults);
  }, [intoBranch, sourceBranch, adminsTouched]);

  const allowJoin = isOwner && (data === null || canCreateBranch(data));

  if (!allowJoin) {
    return (
      <PageContainer>
        <div className="max-w-lg space-y-4 rounded-[20px] bg-white p-6 shadow-warm">
          <h1 className="text-lg font-bold text-[#1F1A17]">Only the family owner can join branches</h1>
          <p className="text-sm text-[#574D44]">
            You can view branches and manage any branch you look after.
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

  const handleSelectSource = (nextId: string) => {
    setSourceId(nextId);
    setAdminsTouched(false);
    clearError();
    if (nextId === intoId) {
      const other = openBranches.find((b) => b.branchId !== nextId);
      if (other) setIntoId(other.branchId);
    }
  };

  const handleSelectInto = (nextId: string) => {
    setIntoId(nextId);
    setAdminsTouched(false);
    clearError();
    if (nextId === sourceId) {
      const other = openBranches.find((b) => b.branchId !== nextId);
      if (other) setSourceId(other.branchId);
    }
  };

  const toggleKeepAdmin = (personId: string) => {
    setAdminsTouched(true);
    setKeptAdminIds((prev) => {
      if (prev.includes(personId)) {
        return prev.filter((id) => id !== personId);
      }
      if (prev.length >= FAMILY_BRANCH_MAX_CREATE_ADMINS) {
        return prev;
      }
      return [...prev, personId];
    });
  };

  const handleJoin = async () => {
    if (!sourceBranch || !intoBranch || confirmText.trim().toUpperCase() !== 'JOIN') return;
    const payload = {
      intoBranchId: intoBranch.branchId,
      ...(combinedAdmins.length > 0 ? { adminPersonIds: keptAdminIds } : {}),
    };
    const result = await run(
      () => FamilyBranchesApi.join(sourceBranch.branchId, payload, accessToken),
      'We could not join these two branches. No people or posts were moved.',
    );
    if (!result) return;
    setConfirmOpen(false);
    setConfirmText('');
    if (result.ok) {
      navigateInFamily(`/family-branches/${encodeURIComponent(intoBranch.branchId)}`, router.push);
    }
  };

  const sourceName = englishBranchName(sourceBranch, 'Source branch');
  const intoName = englishBranchName(intoBranch, 'Kept branch');
  const readyToJoin = Boolean(sourceBranch && intoBranch && sourceBranch.branchId !== intoBranch.branchId) && !busy;

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={family.name}
        title="Join two branches into one"
        description={BRANCH_JOIN_EXPLANATION}
        actions={
          <Link
            href="/family-branches"
            className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] transition-colors hover:bg-[#E9E3DA] sm:min-h-[40px]"
          >
            <ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
            <span>Cancel</span>
          </Link>
        }
      />

      {loading && (
        <div className="space-y-4">
          <p role="status" className="text-sm text-[#574D44]">
            Checking people and admins in your open branches…
          </p>
          <Skeleton className="h-28 w-full rounded-[20px]" />
          <div className="grid gap-6 lg:grid-cols-2">
            <Skeleton className="h-64 w-full rounded-[20px]" />
            <Skeleton className="h-64 w-full rounded-[20px]" />
          </div>
        </div>
      )}

      {!loading && loadError && (
        <BranchErrorBanner
          title="We could not load your branches."
          message={loadError.message}
          lostAnswer={loadError.lost}
          onRetry={() => void load()}
        />
      )}

      {!loading && !loadError && openBranches.length < 2 && (
        <section className="rounded-[20px] bg-[#F3F0EB] p-6 sm:p-10">
          <div className="mx-auto max-w-md space-y-4 text-center">
            <span
              aria-hidden="true"
              className="mx-auto inline-flex h-12 w-12 items-center justify-center rounded-full bg-white text-[#7A5A1E] shadow-warm"
            >
              <GitMerge className="h-5 w-5" strokeWidth={1.65} />
            </span>
            <h2 className="text-lg font-bold text-[#1F1A17]">
              You need at least two open branches before you can join them.
            </h2>
            {privateBranches.length > 0 && (
              <p className="text-sm text-[#574D44]">
                Private branches cannot be joined until their own admins open them first.
              </p>
            )}
            <Link
              href="/family-branches"
              className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white hover:bg-[#8A1224] sm:min-h-[40px]"
            >
              Back to all branches
            </Link>
          </div>
        </section>
      )}

      {!loading && !loadError && openBranches.length >= 2 && sourceBranch && intoBranch && (
        <>
          {writeError && (
            <BranchErrorBanner
              title="We could not join these two branches."
              message={writeError.message}
              lostAnswer={writeError.lostAnswer}
              onRefresh={() => navigateInFamily('/family-branches', router.push)}
              onRetry={!writeError.lostAnswer ? clearError : undefined}
              retryLabel="Dismiss"
            />
          )}

          {/* Hero picker strip matching p4 */}
          <section
            aria-label="Select branches to join"
            className="grid min-w-0 gap-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-5 lg:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)_auto_minmax(0,1fr)] lg:items-center"
          >
            <div className="min-w-0 space-y-2 rounded-[16px] bg-white p-4 shadow-warm">
              <Field label="Branch to merge in" htmlFor="join-source-select">
                <Select
                  id="join-source-select"
                  value={sourceId}
                  onChange={(e) => handleSelectSource(e.target.value)}
                >
                  {openBranches.map((b) => (
                    <option key={b.branchId} value={b.branchId}>
                      {englishBranchName(b)}
                    </option>
                  ))}
                </Select>
              </Field>
              <p className="text-xs text-[#6B5F54]">
                {typeof sourceBranch.peopleCount === 'number'
                  ? `${sourceBranch.peopleCount} ${sourceBranch.peopleCount === 1 ? 'person' : 'people'}`
                  : 'People hidden'}{' '}
                · {sourceBranch.admins.length}{' '}
                {sourceBranch.admins.length === 1 ? 'admin' : 'admins'} · Open
              </p>
            </div>

            <div className="flex justify-center">
              <span
                aria-hidden="true"
                className="inline-flex h-9 w-9 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm"
              >
                <Plus className="h-4 w-4" strokeWidth={1.75} />
              </span>
            </div>

            <div className="min-w-0 space-y-2 rounded-[16px] bg-white p-4 shadow-warm">
              <Field label="Main branch kept" htmlFor="join-into-select">
                <Select
                  id="join-into-select"
                  value={intoId}
                  onChange={(e) => handleSelectInto(e.target.value)}
                >
                  {openBranches
                    .filter((b) => b.branchId !== sourceId)
                    .map((b) => (
                      <option key={b.branchId} value={b.branchId}>
                        {englishBranchName(b)}
                      </option>
                    ))}
                </Select>
              </Field>
              <p className="text-xs text-[#6B5F54]">
                {typeof intoBranch.peopleCount === 'number'
                  ? `${intoBranch.peopleCount} ${intoBranch.peopleCount === 1 ? 'person' : 'people'}`
                  : 'People hidden'}{' '}
                · {intoBranch.admins.length} {intoBranch.admins.length === 1 ? 'admin' : 'admins'}{' '}
                · Open
              </p>
            </div>

            <div className="flex justify-center">
              <span
                aria-hidden="true"
                className="inline-flex h-9 w-9 items-center justify-center rounded-full bg-white text-[#1F1A17] shadow-warm"
              >
                <ArrowRight className="h-4 w-4" strokeWidth={1.75} />
              </span>
            </div>

            <div className="min-w-0 rounded-[16px] bg-[#E7F0E6] p-4">
              <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#2B5930]">
                Joined result
              </p>
              <p className="mt-1 break-words text-base font-bold text-[#18331B]">{intoName}</p>
              <p className="mt-0.5 text-xs font-medium text-[#234A27]">
                {keptAdminIds.length}{' '}
                {keptAdminIds.length === 1 ? 'admin kept' : 'admins kept'} · Open
              </p>
              <p className="mt-1 text-[11px] text-[#2B5930]">
                People shared by both branches are counted once.
              </p>
            </div>
          </section>

          {privateBranches.length > 0 && (
            <div className="flex items-start gap-2.5 rounded-[16px] bg-[#F9ECED] px-4 py-3 text-xs leading-relaxed text-[#6E0E1D]">
              <Lock className="mt-0.5 h-4 w-4 shrink-0 text-[#A8182D]" strokeWidth={1.75} aria-hidden="true" />
              <p>
                {privateBranches.length === 1
                  ? `${englishBranchName(privateBranches[0])} is private and is not shown in this list. Its own admins must open it before it can be joined.`
                  : `${privateBranches.length} private branches are excluded from this list. Their own admins must open them before they can be joined.`}
              </p>
            </div>
          )}

          {/* Two columns matching p4 */}
          <div className="grid min-w-0 gap-6 lg:grid-cols-2 lg:items-start">
            <section
              aria-labelledby="what-happens-heading"
              className="min-w-0 space-y-3 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <h2 id="what-happens-heading" className="text-lg font-bold text-[#1F1A17]">
                What happens after joining
              </h2>

              <div className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                <Users className="mt-0.5 h-4 w-4 shrink-0 text-[#3D352E]" strokeWidth={1.65} aria-hidden="true" />
                <div>
                  <p className="text-sm font-semibold text-[#1F1A17]">
                    People and family links stay safe
                  </p>
                  <p className="mt-0.5 text-xs leading-relaxed text-[#574D44]">
                    People from {sourceName} join {intoName}. Parents, spouses, and children stay
                    connected. No duplicate records are created.
                  </p>
                </div>
              </div>

              <div className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                <FileText className="mt-0.5 h-4 w-4 shrink-0 text-[#3D352E]" strokeWidth={1.65} aria-hidden="true" />
                <div>
                  <p className="text-sm font-semibold text-[#1F1A17]">
                    Nothing is deleted
                  </p>
                  <p className="mt-0.5 text-xs leading-relaxed text-[#574D44]">
                    {sourceName} is marked as joined and kept in Move history. People, links, and
                    posts are never deleted by joining branches.
                  </p>
                </div>
              </div>

              <div className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                <Lock className="mt-0.5 h-4 w-4 shrink-0 text-[#3D352E]" strokeWidth={1.65} aria-hidden="true" />
                <div>
                  <p className="text-sm font-semibold text-[#1F1A17]">Privacy stays open</p>
                  <p className="mt-0.5 text-xs leading-relaxed text-[#574D44]">
                    Both branches are open, so {intoName} stays open. A private branch can never be
                    joined without its own admins opening it first.
                  </p>
                </div>
              </div>

              <div className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                <Undo2 className="mt-0.5 h-4 w-4 shrink-0 text-[#A8182D]" strokeWidth={1.65} aria-hidden="true" />
                <div>
                  <p className="text-sm font-semibold text-[#1F1A17]">Undo available for 7 days</p>
                  <p className="mt-0.5 text-xs leading-relaxed text-[#574D44]">
                    As long as nothing else changes on these branches, you can undo this join from
                    Move history within 7 days.
                  </p>
                </div>
              </div>
            </section>

            <section
              aria-labelledby="join-admins-heading"
              className="min-w-0 space-y-4 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2 id="join-admins-heading" className="text-lg font-bold text-[#1F1A17]">
                  Who looks after {intoName}
                </h2>
                {combinedAdmins.length > 0 && (
                  <span className="rounded-full bg-white px-3 py-1 text-xs font-semibold text-[#574D44]">
                    Pick up to {FAMILY_BRANCH_MAX_CREATE_ADMINS} to keep
                  </span>
                )}
              </div>

              {combinedAdmins.length === 0 ? (
                <div className="rounded-[16px] bg-white p-4 text-sm text-[#574D44]">
                  Neither branch has an admin yet. You can add admins on the Branch admins page
                  after joining.
                </div>
              ) : (
                <>
                  <p className="text-xs leading-relaxed text-[#574D44]">
                    There {combinedAdmins.length === 1 ? 'is 1 admin' : `are ${combinedAdmins.length} admins`}{' '}
                    across both branches. Choose up to 2 who will look after the joined {intoName}.
                    Anyone not picked becomes a regular member.
                  </p>
                  <ul className="space-y-2.5">
                    {combinedAdmins.map((admin) => {
                      const kept = keptAdminIds.includes(admin.personId);
                      const disabled =
                        !kept && keptAdminIds.length >= FAMILY_BRANCH_MAX_CREATE_ADMINS;
                      return (
                        <li key={admin.personId}>
                          <button
                            type="button"
                            disabled={disabled}
                            aria-pressed={kept}
                            onClick={() => toggleKeepAdmin(admin.personId)}
                            className={`flex min-h-[60px] w-full flex-col items-start gap-2.5 rounded-[16px] border p-3.5 text-left shadow-warm transition-colors disabled:cursor-not-allowed disabled:opacity-60 sm:flex-row sm:items-center sm:justify-between sm:gap-3 ${
                              kept
                                ? 'border-[#A8182D] bg-white'
                                : 'border-transparent bg-white/80 hover:bg-white'
                            }`}
                          >
                            <div className="flex min-w-0 items-center gap-3">
                              <span
                                aria-hidden="true"
                                className={`inline-flex h-5 w-5 shrink-0 items-center justify-center rounded-full border ${
                                  kept
                                    ? 'border-[#A8182D] bg-[#A8182D] text-white'
                                    : 'border-[#E2D5BC] bg-white'
                                }`}
                              >
                                {kept && <Check className="h-3 w-3" strokeWidth={2.5} />}
                              </span>
                              <Monogram
                                name={admin.nameEnglish}
                                seed={admin.personId}
                                size="sm"
                              />
                              <div className="min-w-0">
                                <p className="break-words text-sm font-semibold text-[#1F1A17]">
                                  {admin.nameEnglish}
                                </p>
                                <p className="break-words text-xs text-[#6B5F54]">
                                  Currently {admin.fromBranchName} admin
                                </p>
                              </div>
                            </div>
                            <span
                              className={`shrink-0 rounded-full px-3 py-1 text-xs font-semibold ${
                                kept
                                  ? 'bg-[#F9ECED] text-[#8A1224]'
                                  : 'bg-[#F3F0EB] text-[#574D44]'
                              }`}
                            >
                              {kept ? 'Keep' : 'Becomes member'}
                            </span>
                          </button>
                        </li>
                      );
                    })}
                  </ul>
                </>
              )}

              <div className="rounded-[14px] bg-[#F8F1E1] p-3.5 text-xs leading-relaxed text-[#543C12]">
                <strong>{sourceName} name:</strong> Kept inside Move history. You can rename{' '}
                {intoName} anytime from its branch page.
              </div>
            </section>
          </div>

          {/* Bottom confirmation bar matching p4 */}
          <div className="flex min-w-0 flex-col gap-3 rounded-[20px] bg-white p-4 shadow-warm sm:flex-row sm:items-center sm:justify-between sm:p-5">
            <p className="flex min-w-0 items-start gap-2 text-xs text-[#574D44]">
              <AlertTriangle
                className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <span>
                Joining two branches asks you to type <strong>JOIN</strong> to confirm once more
                before anything moves.
              </span>
            </p>
            <div className="flex min-w-0 flex-col gap-2 sm:shrink-0 sm:flex-row sm:flex-wrap">
              <Link
                href="/family-branches"
                className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#F3F0EB] px-5 py-2 text-center text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
              >
                Change branches
              </Link>
              <Button
                variant="primary"
                disabled={!readyToJoin}
                className="max-w-full whitespace-normal text-center"
                onClick={() => {
                  clearError();
                  setConfirmText('');
                  setConfirmOpen(true);
                }}
              >
                Join {sourceName} into {intoName}
              </Button>
            </div>
          </div>

          <Dialog
            open={confirmOpen}
            onClose={() => {
              if (!busy) {
                setConfirmOpen(false);
                setConfirmText('');
              }
            }}
            title="Confirm joining branches"
            variant="dialog"
            size="sm"
            closeLabel="Cancel and close"
            footer={
              <>
                <Button
                  variant="outline"
                  disabled={busy}
                  onClick={() => {
                    setConfirmOpen(false);
                    setConfirmText('');
                  }}
                >
                  Cancel
                </Button>
                <Button
                  variant="primary"
                  disabled={busy || confirmText.trim().toUpperCase() !== 'JOIN'}
                  onClick={() => void handleJoin()}
                >
                  {busy ? 'Joining…' : 'Yes, join branches'}
                </Button>
              </>
            }
          >
            <div className="space-y-4 text-sm text-[#3D352E]">
              <p>
                <strong className="text-[#1F1A17]">{sourceName}</strong> will be joined into{' '}
                <strong className="text-[#1F1A17]">{intoName}</strong>.
              </p>
              {combinedAdmins.length > 0 && (
                <p>
                  Kept admins:{' '}
                  <strong className="text-[#1F1A17]">
                    {keptAdminIds.length > 0
                      ? combinedAdmins
                          .filter((a) => keptAdminIds.includes(a.personId))
                          .map((a) => a.nameEnglish)
                          .join(', ')
                      : 'None'}
                  </strong>
                  .
                </p>
              )}
              <Field
                label="Type JOIN to confirm"
                htmlFor="join-confirm-input"
                hint="You can undo this move in Move history for 7 days if nothing else changes."
              >
                <Input
                  id="join-confirm-input"
                  value={confirmText}
                  onChange={(e) => setConfirmText(e.target.value)}
                  placeholder="JOIN"
                  autoComplete="off"
                />
              </Field>
            </div>
          </Dialog>
        </>
      )}
    </PageContainer>
  );
}

export default function JoinFamilyBranchesPage() {
  return (
    <BranchGuard>
      {(ctx) => (
        <Suspense
          fallback={
            <PageContainer>
              <p className="text-sm text-[#574D44]">Loading join form…</p>
            </PageContainer>
          }
        >
          <JoinBranchesContent {...ctx} />
        </Suspense>
      )}
    </BranchGuard>
  );
}
