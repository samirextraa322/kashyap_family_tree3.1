'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import {
  AlertTriangle,
  ArrowRight,
  GitBranch,
  GitMerge,
  Info,
  Lock,
  Plus,
} from 'lucide-react';
import type { FamilyBranchesDto } from '@kashyap/contracts';
import {
  canAddBranchAdmin,
  canCreateBranch,
  englishBranchName,
  englishPersonName,
  familyBranchErrorMessage,
  isLostAnswerError,
  FamilyBranchesApi,
} from '../../lib/family-branches';
import { Monogram } from '../../components/Monogram';
import { PageContainer, PageHeader, Skeleton } from '../../components/ui';
import { BranchErrorBanner } from '../../components/family-branches/BranchErrorBanner';
import { BranchGuard, type BranchContextValue } from '../../components/family-branches/BranchGuard';

function BranchesMapContent({ accessToken, family }: BranchContextValue) {
  const [data, setData] = useState<FamilyBranchesDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<{ message: string; lost: boolean } | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const value = await FamilyBranchesApi.list(family.familyId, accessToken);
      setData(value);
    } catch (err: unknown) {
      setData(null);
      setError({
        message: familyBranchErrorMessage(
          err,
          'Your branches and people are safe. Try again in a moment.',
        ),
        lost: isLostAnswerError(err),
      });
    } finally {
      setLoading(false);
    }
  }, [accessToken, family.familyId]);

  useEffect(() => {
    void load();
  }, [load]);

  const branches = data?.branches ?? [];
  const openBranchesCount = branches.filter((b) => !b.isPrivate).length;
  const allowCreate = canCreateBranch(data);
  const allowJoin = allowCreate && openBranchesCount >= 2;

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={family.name}
        title={`Branches of ${family.name}`}
        description={
          data
            ? `${branches.length} ${branches.length === 1 ? 'branch' : 'branches'}. Every branch starts from one ancestor and grows by itself.`
            : 'Every branch starts from one ancestor and grows by itself.'
        }
        actions={
          allowCreate ? (
            <>
              {allowJoin && (
                <Link
                  href="/family-branches/join"
                  className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] transition-colors hover:bg-[#E9E3DA] sm:min-h-[40px]"
                >
                  <GitMerge className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                  <span>Join two branches</span>
                </Link>
              )}
              <Link
                href="/family-branches/new"
                className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white shadow-warm transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
              >
                <Plus className="h-4 w-4" strokeWidth={1.75} aria-hidden="true" />
                <span>Make a branch</span>
              </Link>
            </>
          ) : undefined
        }
      />

      {loading && (
        <div className="space-y-4 rounded-[20px] bg-[#F3F0EB] p-5 sm:p-6">
          <p role="status" className="text-sm text-[#574D44]">
            Loading your family branches…
          </p>
          <Skeleton className="mx-auto h-20 w-full max-w-sm rounded-[16px] bg-white/80" />
          <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
            <Skeleton className="h-56 w-full rounded-[16px] bg-white/80" />
            <Skeleton className="h-56 w-full rounded-[16px] bg-white/80" />
            <Skeleton className="h-56 w-full rounded-[16px] bg-white/80" />
            <Skeleton className="h-56 w-full rounded-[16px] bg-white/80" />
          </div>
        </div>
      )}

      {!loading && error && (
        <BranchErrorBanner
          title="We could not load the branch map."
          message={error.message}
          lostAnswer={error.lost}
          onRetry={() => void load()}
        />
      )}

      {!loading && !error && branches.length === 0 && (
        <section className="rounded-[20px] bg-[#F3F0EB] p-6 sm:p-10">
          <div className="mx-auto max-w-md space-y-4 text-center">
            <span
              aria-hidden="true"
              className="mx-auto inline-flex h-12 w-12 items-center justify-center rounded-full bg-white text-[#A8182D] shadow-warm"
            >
              <GitBranch className="h-5 w-5" strokeWidth={1.65} />
            </span>
            <h2 className="text-lg font-bold text-[#1F1A17]">No branches yet.</h2>
            <p className="text-sm leading-relaxed text-[#574D44]">
              A small family does not need branches. When your family grows larger, you can start a
              branch from any ancestor who has children in the tree.
            </p>
            {allowCreate && (
              <Link
                href="/family-branches/new"
                className="inline-flex min-h-[44px] items-center justify-center gap-2 rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white shadow-warm transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
              >
                <Plus className="h-4 w-4" strokeWidth={1.75} aria-hidden="true" />
                <span>Make a branch</span>
              </Link>
            )}
          </div>
        </section>
      )}

      {!loading && !error && branches.length > 0 && (
        <section
          aria-label="Branch map"
          className="rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6"
        >
          {/* Root family node */}
          <div className="flex flex-col items-center">
            <div className="w-full max-w-md rounded-[16px] border border-[#E2D5BC] bg-white px-5 py-4 text-center shadow-warm">
              <p className="text-[11px] font-semibold uppercase tracking-[0.08em] text-[#7A5A1E]">
                {family.name} · Shared root
              </p>
              <p className="mt-1 text-base font-bold text-[#1F1A17]">{family.name}</p>
              <p className="mt-0.5 text-xs text-[#6B5F54]">
                {branches.length} {branches.length === 1 ? 'branch' : 'branches'} connected below
              </p>
            </div>
            {/* Thin gold vertical stem */}
            <div aria-hidden="true" className="h-6 w-[1.5px] bg-[#C5A25D]" />
          </div>

          {/* Horizontal gold connector rail on wider screens */}
          <div
            aria-hidden="true"
            className="mx-auto hidden h-[1.5px] w-3/4 bg-[#C5A25D] sm:block"
          />

          <div className="mt-4 grid gap-4 sm:mt-0 sm:grid-cols-2 xl:grid-cols-3 2xl:grid-cols-4">
            {branches.map((branch) => {
              const name = englishBranchName(branch);
              const isPrivateOutside = branch.isPrivate && !branch.isMember;
              const isNeedsAdmin = branch.needsSecondAdmin && !isPrivateOutside;
              const cardBg = isPrivateOutside || branch.isPrivate
                ? 'bg-[#F9ECED]'
                : isNeedsAdmin
                ? 'bg-[#F8F1E1]'
                : 'bg-white';
              const actionHref =
                branch.needsSecondAdmin && canAddBranchAdmin(branch)
                  ? `/family-branches/admins?branchId=${encodeURIComponent(branch.branchId)}`
                  : `/family-branches/${encodeURIComponent(branch.branchId)}`;
              const actionLabel =
                branch.isPrivate && !branch.isMember
                  ? branch.canManage
                    ? 'Owner summary'
                    : 'View summary'
                  : branch.needsSecondAdmin && canAddBranchAdmin(branch)
                  ? branch.admins.length === 0
                    ? 'Add admin'
                    : 'Add second admin'
                  : 'Manage branch';

              return (
                <div key={branch.branchId} className="flex flex-col items-center">
                  <div
                    aria-hidden="true"
                    className="hidden h-5 w-[1.5px] bg-[#C5A25D] sm:block"
                  />
                  <article
                    className={`flex h-full w-full min-w-0 flex-col rounded-[16px] p-4 shadow-warm sm:p-5 ${cardBg}`}
                  >
                    <div className="flex items-start gap-3">
                      <Monogram name={name} seed={branch.branchId} size="md" />
                      <div className="min-w-0 flex-1">
                        <h2 className="break-words text-base font-bold text-[#1F1A17]">{name}</h2>
                        <p className="mt-0.5 inline-flex items-center gap-1 text-xs font-medium text-[#574D44]">
                          {branch.isPrivate ? (
                            <>
                              <Lock
                                className="h-3 w-3 shrink-0 text-[#A8182D]"
                                strokeWidth={1.75}
                                aria-hidden="true"
                              />
                              <span className="text-[#8A1224]">Private</span>
                            </>
                          ) : (
                            <span>Open to family</span>
                          )}
                        </p>
                      </div>
                    </div>

                    {/* Status pills — strictly from server fields */}
                    <div className="mt-3 flex flex-wrap gap-1.5">
                      {branch.peopleCount === null ? (
                        <span className="rounded-full bg-white/90 px-2.5 py-1 text-xs font-semibold text-[#574D44]">
                          People hidden
                        </span>
                      ) : (
                        <span className="rounded-full bg-[#F3F0EB] px-2.5 py-1 text-xs font-semibold text-[#3D352E]">
                          {branch.peopleCount} {branch.peopleCount === 1 ? 'person' : 'people'}
                        </span>
                      )}

                      {branch.admins.length >= 2 ? (
                        <span className="rounded-full bg-[#E7F0E6] px-2.5 py-1 text-xs font-semibold text-[#2B5930]">
                          {branch.admins.length} admins
                        </span>
                      ) : branch.needsSecondAdmin ? (
                        <span className="inline-flex items-center gap-1 rounded-full bg-[#F1E4C6] px-2.5 py-1 text-xs font-semibold text-[#7A5A1E]">
                          <AlertTriangle className="h-3 w-3" strokeWidth={1.75} aria-hidden="true" />
                          {branch.admins.length === 0 ? 'No admin' : 'Only 1 admin'}
                        </span>
                      ) : null}
                    </div>

                    {/* First ancestor */}
                    <div className="mt-3 rounded-[14px] bg-white/80 p-3">
                      <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54]">
                        First ancestor
                      </p>
                      <p className="mt-0.5 break-words text-sm font-medium text-[#1F1A17]">
                        {branch.firstAncestor
                          ? englishPersonName(branch.firstAncestor)
                          : 'Not listed'}
                      </p>
                    </div>

                    {/* Admins */}
                    <div className="mt-2.5 flex-1 rounded-[14px] bg-white/80 p-3">
                      <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54]">
                        {branch.admins.length === 1 ? 'Branch admin' : 'Branch admins'}
                      </p>
                      {branch.admins.length === 0 ? (
                        <p className="mt-0.5 text-sm text-[#6B5F54]">
                          {isPrivateOutside && !branch.canManage
                            ? 'Hidden'
                            : branch.isPrivate && branch.canManage
                            ? 'No admin left'
                            : 'No admin chosen yet'}
                        </p>
                      ) : (
                        <ul className="mt-0.5 space-y-0.5">
                          {branch.admins.map((admin, idx) => (
                            <li
                              key={admin.personId ?? `${branch.branchId}-admin-${idx}`}
                              className="break-words text-sm text-[#1F1A17]"
                            >
                              {englishPersonName(admin, 'Admin')}
                              {admin.me ? (
                                <span className="ml-1.5 text-xs font-medium text-[#6B5F54]">
                                  (you)
                                </span>
                              ) : null}
                            </li>
                          ))}
                        </ul>
                      )}
                      {branch.needsSecondAdmin && (
                        <p className="mt-1 text-xs font-semibold text-[#7A5A1E]">
                          {branch.admins.length === 0
                            ? 'Needs an admin'
                            : 'Needs a second admin'}
                        </p>
                      )}
                    </div>

                    <Link
                      href={actionHref}
                      className={`mt-4 inline-flex min-h-[44px] items-center justify-between gap-2 text-sm font-semibold transition-colors hover:underline sm:min-h-[32px] ${
                        branch.isPrivate && !branch.isMember
                          ? 'text-[#8A1224]'
                          : isNeedsAdmin
                          ? 'text-[#7A5A1E]'
                          : 'text-[#1F1A17]'
                      }`}
                    >
                      <span>{actionLabel}</span>
                      <ArrowRight className="h-4 w-4 shrink-0" strokeWidth={1.65} aria-hidden="true" />
                    </Link>
                  </article>
                </div>
              );
            })}
          </div>

          <div className="mt-6 flex flex-wrap items-center justify-between gap-3 border-t border-[#E2D5BC] pt-4 text-xs text-[#574D44]">
            <div className="flex flex-wrap items-center gap-4">
              <span className="inline-flex items-center gap-1.5">
                <span aria-hidden="true" className="h-[2px] w-4 rounded-full bg-[#C5A25D]" />
                Connected from shared root
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span aria-hidden="true" className="h-3 w-3 rounded-[4px] bg-[#F3DFE2]" />
                Private branch (people hidden)
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span aria-hidden="true" className="h-3 w-3 rounded-[4px] bg-[#F1E4C6]" />
                Needs a second admin
              </span>
            </div>
            <p>
              Showing {branches.length} {branches.length === 1 ? 'branch' : 'branches'}
            </p>
          </div>
        </section>
      )}

      <div className="flex items-start gap-3 rounded-[16px] bg-[#FAF8F5] px-4 py-3 text-xs leading-relaxed text-[#574D44]">
        <Info className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]" strokeWidth={1.65} aria-hidden="true" />
        <p>
          Each branch should have two admins. Even when a branch is private, connected relatives can
          still see each other directly.
        </p>
      </div>
    </PageContainer>
  );
}

export default function FamilyBranchesPage() {
  return <BranchGuard>{(ctx) => <BranchesMapContent {...ctx} />}</BranchGuard>;
}
