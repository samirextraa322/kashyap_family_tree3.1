'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import {
  CheckCircle2,
  Clock,
  GitBranch,
  GitMerge,
  Info,
  Lock,
  Undo2,
  Users,
} from 'lucide-react';
import type { FamilyBranchChangeDto } from '@kashyap/contracts';
import {
  describeBranchChange,
  englishPersonName,
  familyBranchErrorMessage,
  formatShortBranchDate,
  getUndoWindowInfo,
  isLostAnswerError,
  FamilyBranchesApi,
} from '../../../lib/family-branches';
import { Button, Dialog, PageContainer, PageHeader, Skeleton } from '../../../components/ui';
import { BranchErrorBanner } from '../../../components/family-branches/BranchErrorBanner';
import { BranchGuard, type BranchContextValue } from '../../../components/family-branches/BranchGuard';
import { useBranchWrite } from '../../../components/family-branches/useBranchWrite';

function ChangeIcon({ change }: { change: FamilyBranchChangeDto }) {
  if (change.peopleCount === null) {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#574D44]"
      >
        <Lock className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  if (change.undoneAt) {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#E7F0E6] text-[#2B5930]"
      >
        <CheckCircle2 className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  if (change.kind === 'JOIN') {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F8F1E1] text-[#7A5A1E]"
      >
        <GitMerge className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  if (change.kind === 'MOVE') {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#3D352E]"
      >
        <Users className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  return (
    <span
      aria-hidden="true"
      className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F9ECED] text-[#A8182D]"
    >
      <GitBranch className="h-4 w-4" strokeWidth={1.65} />
    </span>
  );
}

function MoveHistoryContent({ accessToken, family, isOwner }: BranchContextValue) {
  const [changes, setChanges] = useState<FamilyBranchChangeDto[] | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<{ message: string; lost: boolean } | null>(null);
  const [pendingUndo, setPendingUndo] = useState<FamilyBranchChangeDto | null>(null);
  const [successNote, setSuccessNote] = useState<string | null>(null);
  const { busy, error: writeError, clearError, run } = useBranchWrite();

  const load = useCallback(async () => {
    setLoading(true);
    setLoadError(null);
    try {
      const value = await FamilyBranchesApi.changes(family.familyId, accessToken);
      setChanges(Array.isArray(value?.changes) ? value.changes : []);
    } catch (err: unknown) {
      setChanges(null);
      setLoadError({
        message: familyBranchErrorMessage(
          err,
          'Your past moves are safely saved. Try again in a moment.',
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

  const handleConfirmUndo = async () => {
    if (!pendingUndo) return;
    const target = pendingUndo;
    setSuccessNote(null);
    const result = await run(
      () => FamilyBranchesApi.undoChange(target.changeId, accessToken),
      'We could not undo this move. Nobody was moved.',
    );
    if (!result) return;
    setPendingUndo(null);
    if (result.ok) {
      setSuccessNote('Move undone. Everyone is back in their earlier branch.');
      await load();
    }
  };

  const list = changes ?? [];
  const openCount = list.filter((c) => c.canUndo).length;
  const undoneCount = list.filter((c) => Boolean(c.undoneAt)).length;

  return (
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow={family.name}
        title="Move history"
        description={`Branch moves and privacy changes inside ${family.name}. Moves can be undone for 7 days.`}
        actions={
          <Link
            href="/family-branches"
            className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#F3F0EB] px-5 py-2 text-sm font-semibold text-[#1F1A17] hover:bg-[#E9E3DA] sm:min-h-[40px]"
          >
            Back to branches
          </Link>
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
          title="Could not undo this move."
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

      {loading && (
        <div className="space-y-4">
          <p role="status" className="text-sm text-[#574D44]">
            Loading recent branch moves…
          </p>
          <div className="grid gap-3 sm:grid-cols-3">
            <Skeleton className="h-20 w-full rounded-[20px]" />
            <Skeleton className="h-20 w-full rounded-[20px]" />
            <Skeleton className="h-20 w-full rounded-[20px]" />
          </div>
          <Skeleton className="h-48 w-full rounded-[20px]" />
        </div>
      )}

      {!loading && loadError && (
        <BranchErrorBanner
          title="We could not load move history right now."
          message={loadError.message}
          lostAnswer={loadError.lost}
          onRetry={() => void load()}
        />
      )}

      {!loading && !loadError && (
        <>
          {/* Summary strip — strictly real counts from the returned list */}
          <div className="grid gap-3 sm:grid-cols-3">
            <div className="flex items-center gap-3 rounded-[20px] bg-[#F9ECED] p-4">
              <span
                aria-hidden="true"
                className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#A8182D]"
              >
                <Undo2 className="h-4 w-4" strokeWidth={1.75} />
              </span>
              <div>
                <p className="text-base font-bold text-[#1F1A17]">
                  {openCount} {openCount === 1 ? 'move' : 'moves'}
                </p>
                <p className="text-xs text-[#574D44]">Still open to undo</p>
              </div>
            </div>

            <div className="flex items-center gap-3 rounded-[20px] bg-[#E7F0E6] p-4">
              <span
                aria-hidden="true"
                className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#2B5930]"
              >
                <CheckCircle2 className="h-4 w-4" strokeWidth={1.75} />
              </span>
              <div>
                <p className="text-base font-bold text-[#18331B]">{undoneCount} undone</p>
                <p className="text-xs text-[#234A27]">Reversed safely</p>
              </div>
            </div>

            <div className="flex items-center gap-3 rounded-[20px] bg-[#F3F0EB] p-4">
              <span
                aria-hidden="true"
                className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#574D44]"
              >
                <Clock className="h-4 w-4" strokeWidth={1.75} />
              </span>
              <div>
                <p className="text-base font-bold text-[#1F1A17]">7-day safety rule</p>
                <p className="text-xs text-[#574D44]">After 7 days, Undo closes</p>
              </div>
            </div>
          </div>

          {list.length === 0 ? (
            <section className="rounded-[20px] bg-[#F3F0EB] p-6 sm:p-10">
              <div className="mx-auto max-w-md space-y-3 text-center">
                <span
                  aria-hidden="true"
                  className="mx-auto inline-flex h-12 w-12 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm"
                >
                  <Clock className="h-5 w-5" strokeWidth={1.65} />
                </span>
                <h2 className="text-lg font-bold text-[#1F1A17]">No branch moves yet.</h2>
                <p className="text-sm leading-relaxed text-[#574D44]">
                  When you split, join, or move people between branches, each change will appear
                  here with a 7-day Undo button.
                </p>
              </div>
            </section>
          ) : (
            <section
              aria-label="Recent branch moves"
              className="rounded-[20px] bg-[#F3F0EB] p-3 sm:p-5"
            >
              <div className="hidden grid-cols-[minmax(0,2fr)_minmax(0,1.1fr)_minmax(0,1.1fr)_auto] gap-4 px-4 pb-3 text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54] lg:grid">
                <span>What was moved</span>
                <span>Changed by</span>
                <span>Undo window</span>
                <span className="text-right">Action</span>
              </div>

              <ul className="space-y-2.5">
                {list.map((change) => {
                  const summary = describeBranchChange(change);
                  const undoInfo = getUndoWindowInfo(change);
                  const privacyChange = change.kind === 'MADE_PRIVATE' || change.kind === 'MADE_OPEN';
                  const actorName =
                    change.byNameEnglish || change.byNameNepali
                      ? englishPersonName(
                          { nameEnglish: change.byNameEnglish, nameNepali: change.byNameNepali },
                          'Family member',
                        )
                      : 'Family member';

                  return (
                    <li
                      key={change.changeId}
                      className="grid gap-3 rounded-[16px] bg-white p-4 shadow-warm lg:grid-cols-[minmax(0,2fr)_minmax(0,1.1fr)_minmax(0,1.1fr)_auto] lg:items-center lg:gap-4"
                    >
                      <div className="flex min-w-0 items-start gap-3">
                        <ChangeIcon change={change} />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {summary.title}
                          </p>
                          <p className="mt-0.5 break-words text-xs text-[#574D44]">
                            {summary.detail}
                          </p>
                        </div>
                      </div>

                      <div className="min-w-0 text-xs">
                        <p className="font-semibold text-[#1F1A17]">{actorName}</p>
                        <p className="mt-0.5 text-[#6B5F54]">
                          {formatShortBranchDate(change.madeAt, true)}
                        </p>
                      </div>

                      <div className="min-w-0 space-y-1.5">
                        {privacyChange ? (
                          <p className="text-xs text-[#6B5F54]">Privacy change</p>
                        ) : (
                          <>
                            <p
                              className={`text-xs font-semibold ${
                                undoInfo.state === 'undone'
                                  ? 'text-[#2B5930]'
                                  : undoInfo.isUrgent
                                  ? 'text-[#A8182D]'
                                  : undoInfo.state === 'closed'
                                  ? 'text-[#6B5F54]'
                                  : 'text-[#1F1A17]'
                              }`}
                            >
                              {undoInfo.label}
                            </p>
                            {undoInfo.state !== 'undone' && (
                              <div
                                aria-hidden="true"
                                className="h-1.5 w-full max-w-[160px] overflow-hidden rounded-full bg-[#EDE3CF]"
                              >
                                <div
                                  className={`h-full rounded-full ${
                                    undoInfo.isUrgent ? 'bg-[#A8182D]' : 'bg-[#C5A25D]'
                                  }`}
                                  style={{ width: `${undoInfo.progressPercent}%` }}
                                />
                              </div>
                            )}
                          </>
                        )}
                      </div>

                      <div className="flex flex-wrap items-center justify-start lg:justify-end">
                        {privacyChange ? null : change.canUndo ? (
                          <Button
                            variant="outline"
                            size="sm"
                            disabled={busy}
                            className="border-[#E7C2C8] bg-[#F9ECED] text-[#8A1224] hover:bg-[#F3DFE2]"
                            onClick={() => {
                              clearError();
                              setPendingUndo(change);
                            }}
                          >
                            <Undo2 className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
                            <span>Undo</span>
                          </Button>
                        ) : undoInfo.state === 'undone' ? (
                          <span className="inline-flex items-center gap-1 rounded-full bg-[#E7F0E6] px-3 py-1 text-xs font-semibold text-[#2B5930]">
                            <CheckCircle2 className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
                            Undone
                          </span>
                        ) : undoInfo.state === 'closed' ? (
                          <span className="rounded-full bg-[#F3F0EB] px-3 py-1 text-xs font-semibold text-[#6B5F54]">
                            Undo closed
                          </span>
                        ) : isOwner ? (
                          <span className="rounded-full bg-[#F8F1E1] px-3 py-1 text-xs font-semibold text-[#7A5A1E]">
                            Changed since
                          </span>
                        ) : (
                          <span className="rounded-full bg-[#F3F0EB] px-3 py-1 text-xs font-semibold text-[#6B5F54]">
                            Owner only
                          </span>
                        )}
                      </div>
                    </li>
                  );
                })}
              </ul>
            </section>
          )}
        </>
      )}

      <div className="flex items-start gap-3 rounded-[16px] bg-[#FAF8F5] px-4 py-3 text-xs leading-relaxed text-[#574D44]">
        <Info className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]" strokeWidth={1.65} aria-hidden="true" />
        <p>
          Undoing puts everyone back in their earlier branch and sends a quiet notice to the branch
          admins. No posts, photos, or chats are deleted. If something changed on a branch after a
          move, the server safely refuses to undo so newer work is never lost.
        </p>
      </div>

      <Dialog
        open={pendingUndo !== null}
        onClose={() => {
          if (!busy) setPendingUndo(null);
        }}
        title="Confirm undo"
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" disabled={busy} onClick={() => setPendingUndo(null)}>
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={busy}
              onClick={() => void handleConfirmUndo()}
            >
              {busy ? 'Undoing…' : 'Yes, undo this move'}
            </Button>
          </>
        }
      >
        {pendingUndo && (
          <div className="space-y-3 text-sm text-[#3D352E]">
            <p className="font-semibold text-[#1F1A17]">
              {describeBranchChange(pendingUndo).title}
            </p>
            <p>
              Everyone will return to their earlier branch. Posts, photos, and chats stay intact.
            </p>
            <p className="text-xs text-[#6B5F54]">
              If anything changed after this move, nothing will be changed and we will let you know.
            </p>
          </div>
        )}
      </Dialog>
    </PageContainer>
  );
}

export default function FamilyBranchHistoryPage() {
  return <BranchGuard>{(ctx) => <MoveHistoryContent {...ctx} />}</BranchGuard>;
}
