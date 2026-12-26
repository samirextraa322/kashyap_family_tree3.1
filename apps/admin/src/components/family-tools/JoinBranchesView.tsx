'use client';

import React, { useMemo, useRef, useState } from 'react';
import {
  AlertTriangle,
  ArrowLeft,
  ArrowRight,
  Check,
  FileText,
  GitMerge,
  Lock,
  Plus,
  RotateCcw,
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
  Select,
} from '../ui';
import { cn } from '../../lib/format';
import {
  asArray,
  cleanText,
  displayName,
  FamilyBreadcrumb,
  formatAdminCount,
  formatPeopleCount,
  getActionSuccessMessage,
  getErrorMessage,
  isActionFailure,
  LoadingBlock,
  safeCount,
} from './shared';
import type { BranchAdminPerson, JoinBranchesViewProps, JoinBranchOption } from './types';

interface CombinedAdmin {
  admin: BranchAdminPerson;
  sourceLabel: string;
}

export function JoinBranchesView({
  familyName,
  sourceBranch,
  targetBranch,
  availableBranches,
  onSelectBranches,
  maxKeptAdmins = 2,
  loading = false,
  error,
  onRetry,
  onCancel,
  onJoinBranches,
}: JoinBranchesViewProps) {
  const safeAvailable = asArray(availableBranches);
  const openBranchesCount = safeAvailable.filter((b) => b && !b.isPrivate).length;

  const [changeOpen, setChangeOpen] = useState(false);
  const [draftSourceId, setDraftSourceId] = useState('');
  const [draftTargetId, setDraftTargetId] = useState('');
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [confirmWord, setConfirmWord] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const inFlightRef = useRef(false);
  const confirmInputRef = useRef<HTMLInputElement>(null);

  const source: JoinBranchOption | null = sourceBranch ?? null;
  const target: JoinBranchOption | null = targetBranch ?? null;

  const sourceName = source ? displayName(source.name, 'Branch to join in') : 'Branch to join in';
  const targetName = target ? displayName(target.name, 'Main branch') : 'Main branch';
  const sourceCount = source ? safeCount(source.memberCount) : null;
  const targetCount = target ? safeCount(target.memberCount) : null;
  const totalCount =
    sourceCount !== null && targetCount !== null ? sourceCount + targetCount : null;

  const allAdmins = useMemo<CombinedAdmin[]>(() => {
    const seen: Record<string, boolean> = {};
    const list: CombinedAdmin[] = [];
    const add = (admin: BranchAdminPerson, branchName: string) => {
      if (!admin || !admin.id || seen[admin.id]) return;
      seen[admin.id] = true;
      list.push({
        admin,
        sourceLabel: `Currently ${branchName} admin`,
      });
    };
    if (target) {
      asArray(target.admins).forEach((admin) => add(admin, displayName(target.name, 'main branch')));
    }
    if (source) {
      asArray(source.admins).forEach((admin) => add(admin, displayName(source.name, 'source branch')));
    }
    return list;
  }, [source, target]);

  const targetAdminIds = useMemo<string[]>(() => {
    if (!target) return [];
    const seen: Record<string, boolean> = {};
    const ids: string[] = [];
    asArray(target.admins).forEach((admin) => {
      if (!admin || !admin.id || seen[admin.id]) return;
      seen[admin.id] = true;
      ids.push(admin.id);
    });
    return ids;
  }, [target]);

  const safeMaxKept = Math.max(1, safeCount(maxKeptAdmins) ?? 2);
  const keepLimit = Math.max(1, Math.min(safeMaxKept, allAdmins.length || safeMaxKept));

  const pairKey = `${source?.id ?? ''}:${target?.id ?? ''}`;
  const [keptByPair, setKeptByPair] = useState<Record<string, string[]>>({});
  const stored = keptByPair[pairKey];

  const keptIds: string[] = useMemo(() => {
    const validIds = allAdmins.map((item) => item.admin.id);
    const base = stored !== undefined ? stored : targetAdminIds;
    return base.filter((id) => validIds.indexOf(id) >= 0).slice(0, keepLimit);
  }, [allAdmins, keepLimit, stored, targetAdminIds]);

  const usingSuggestedAdmins = stored === undefined && keptIds.length > 0;

  const keptAdmins = allAdmins
    .filter((item) => keptIds.indexOf(item.admin.id) >= 0)
    .map((item) => item.admin);
  const steppingDownAdmins = allAdmins
    .filter((item) => keptIds.indexOf(item.admin.id) < 0)
    .map((item) => item.admin);

  const blockedPrivateBranch =
    source && source.isPrivate && !source.privateConsentGranted
      ? sourceName
      : target && target.isPrivate && !target.privateConsentGranted
      ? targetName
      : null;

  const sameBranch = Boolean(source && target && source.id === target.id);
  const missingPair = !source || !target || sameBranch;
  const bothOpen = Boolean(source && target && !source.isPrivate && !target.isPrivate);

  const hasEnoughOpen =
    safeAvailable.length > 0 ? openBranchesCount >= 2 || Boolean(!missingPair && !blockedPrivateBranch) : !missingPair;

  const canOpenConfirm =
    !missingPair &&
    !blockedPrivateBranch &&
    sourceCount !== null &&
    targetCount !== null &&
    (allAdmins.length === 0 || keptIds.length >= 1) &&
    !submitting;

  const toggleAdmin = (adminId: string) => {
    setActionError(null);
    setKeptByPair((prev) => {
      const current = prev[pairKey] ?? keptIds;
      const exists = current.indexOf(adminId) >= 0;
      let next: string[];
      if (exists) {
        if (current.length <= 1) return prev; // Keep at least one admin.
        next = current.filter((id) => id !== adminId);
      } else if (current.length < keepLimit) {
        next = [...current, adminId];
      } else {
        // Swap out the last kept admin so elders can switch in one tap.
        next = [...current.slice(0, keepLimit - 1), adminId];
      }
      return { ...prev, [pairKey]: next };
    });
  };

  const openChangeBranches = () => {
    setDraftSourceId(source?.id ?? safeAvailable[0]?.id ?? '');
    setDraftTargetId(target?.id ?? safeAvailable[1]?.id ?? '');
    setChangeOpen(true);
  };

  const applyBranchChange = () => {
    if (!onSelectBranches || !draftSourceId || !draftTargetId || draftSourceId === draftTargetId) {
      return;
    }
    setChangeOpen(false);
    setActionError(null);
    setSuccessMessage(null);
    void Promise.resolve(onSelectBranches(draftSourceId, draftTargetId)).catch(() => {
      // Caller surfaces errors via `error` prop.
    });
  };

  const handleConfirmJoin = async () => {
    if (inFlightRef.current || !source || !target || confirmWord.trim() !== 'JOIN') return;
    if (allAdmins.length > 0 && keptIds.length === 0) return;
    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const result = await onJoinBranches({
        sourceBranchId: source.id,
        targetBranchId: target.id,
        keptAdminIds: keptIds,
        confirmationWord: 'JOIN',
      });
      if (isActionFailure(result)) {
        setActionError(
          cleanText(result.error) ||
            'We could not join these two branches. No people or posts were moved. Please try again.',
        );
        return;
      }
      setConfirmOpen(false);
      setConfirmWord('');
      setSuccessMessage(
        getActionSuccessMessage(
          result,
          `${sourceName} was joined into ${targetName} (${formatPeopleCount(totalCount)}). You can undo this for 7 days in Move History.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          'We could not join these two branches. No people or posts were moved. Please try again.',
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmitting(false);
    }
  };

  const canSelectBranches = Boolean(onSelectBranches && safeAvailable.length >= 2);

  return (
    <PageContainer>
      <FamilyBreadcrumb
        familyName={familyName}
        items={['Branches', 'Join two branches']}
      />

      <PageHeader
        title="Join two branches into one"
        description="Review clearly what happens to people, past posts, and admins before confirming."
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
          title="We could not load these branches"
          message={error}
          onRetry={onRetry}
        />
      )}

      {actionError && !confirmOpen && (
        <ErrorState
          title="We could not join these two branches"
          message={actionError}
          onRetry={() => {
            setConfirmWord('');
            setConfirmOpen(true);
          }}
        />
      )}

      {loading ? (
        <LoadingBlock label="Checking posts, people, and admins in both branches…" />
      ) : !hasEnoughOpen || missingPair ? (
        <EmptyState
          icon={GitMerge}
          title="You need at least two open branches before you can join them."
          description="Once there are two open branches to choose from, you can review what happens to people, past posts, and admins here."
          action={
            canSelectBranches ? (
              <Button variant="primary" size="sm" onClick={openChangeBranches}>
                Choose branches
              </Button>
            ) : onCancel ? (
              <Button variant="secondary" size="sm" onClick={onCancel}>
                Back to all branches
              </Button>
            ) : undefined
          }
        />
      ) : (
        <div className="space-y-5">
          {blockedPrivateBranch && (
            <Alert variant="error" title="Private branch needs agreement first">
              {blockedPrivateBranch} is private. Ask {blockedPrivateBranch} admins before joining it
              with another branch.
            </Alert>
          )}

          {/* Top hero summary strip */}
          <section
            aria-label="Join summary"
            className="rounded-[24px] bg-[#F3F0EB] p-4 sm:p-5"
          >
            <div className="grid grid-cols-1 items-center gap-3 md:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)_auto_minmax(0,1fr)]">
              <div className="rounded-[18px] bg-white p-4 shadow-warm">
                <p className="text-[11px] font-semibold uppercase tracking-[0.07em] text-[#6B5F54]">
                  Branch to join in
                </p>
                <div className="mt-2.5 flex items-center gap-3">
                  <Monogram name={sourceName} seed={source?.id} size="md" />
                  <div className="min-w-0">
                    <p className="break-words text-sm font-bold text-[#1F1A17]">{sourceName}</p>
                    <p className="break-words text-xs text-[#574D44]">
                      {[
                        source?.isPrivate && !source.privateConsentGranted
                          ? 'Private'
                          : formatPeopleCount(sourceCount),
                        formatAdminCount(asArray(source?.admins).length),
                        source?.isPrivate ? 'Private' : 'Open',
                      ].join(' · ')}
                    </p>
                  </div>
                </div>
              </div>

              <div className="flex justify-center">
                <span
                  aria-hidden="true"
                  className="inline-flex h-9 w-9 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm ring-1 ring-[#E2D5BC]"
                >
                  <Plus className="h-4 w-4" strokeWidth={1.65} />
                </span>
              </div>

              <div className="rounded-[18px] bg-white p-4 shadow-warm">
                <p className="text-[11px] font-semibold uppercase tracking-[0.07em] text-[#6B5F54]">
                  Main branch kept
                </p>
                <div className="mt-2.5 flex items-center gap-3">
                  <Monogram name={targetName} seed={target?.id} size="md" />
                  <div className="min-w-0">
                    <p className="break-words text-sm font-bold text-[#1F1A17]">{targetName}</p>
                    <p className="break-words text-xs text-[#574D44]">
                      {[
                        target?.isPrivate && !target.privateConsentGranted
                          ? 'Private'
                          : formatPeopleCount(targetCount),
                        formatAdminCount(asArray(target?.admins).length),
                        target?.isPrivate ? 'Private' : 'Open',
                      ].join(' · ')}
                    </p>
                  </div>
                </div>
              </div>

              <div className="flex justify-center">
                <span
                  aria-hidden="true"
                  className="inline-flex h-9 w-9 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm ring-1 ring-[#C5A25D]"
                >
                  <ArrowRight className="h-4 w-4" strokeWidth={1.65} />
                </span>
              </div>

              <div className="rounded-[18px] bg-[#E7F0E6] p-4 ring-1 ring-[#C8DCC5]">
                <p className="text-[11px] font-semibold uppercase tracking-[0.07em] text-[#2B5930]">
                  Joined result
                </p>
                <p className="mt-2 break-words text-base font-bold text-[#1F1A17]">{targetName}</p>
                <p className="mt-0.5 break-words text-xs font-semibold text-[#2B5930]">
                  {[
                    blockedPrivateBranch ? 'Waiting on consent' : formatPeopleCount(totalCount),
                    formatAdminCount(keptIds.length),
                    bothOpen ? 'Open' : 'Private',
                  ].join(' · ')}
                </p>
              </div>
            </div>
          </section>

          {/* Two main columns */}
          <div className="grid grid-cols-1 gap-5 lg:grid-cols-2 lg:items-start">
            {/* Left: What happens after joining */}
            <section
              aria-labelledby="join-effects-heading"
              className="space-y-3 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <h2 id="join-effects-heading" className="text-base font-bold text-[#1F1A17]">
                What happens after joining
              </h2>

              <ul className="space-y-3">
                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <Users
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#2B5930]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      People and family links stay safe
                    </p>
                    <p className="mt-1 break-words text-sm leading-relaxed text-[#574D44]">
                      {blockedPrivateBranch
                        ? `All people from ${sourceName} would move into ${targetName}. Parents, spouses, and children stay connected. No duplicates are created.`
                        : `All ${formatPeopleCount(sourceCount)} from ${sourceName} move into ${targetName}. Parents, spouses, and children stay connected. No duplicates are created.`}
                    </p>
                  </div>
                </li>

                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <FileText
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      Posts, photos, and events are never deleted
                    </p>
                    <p className="mt-1 break-words text-sm leading-relaxed text-[#574D44]">
                      Old {sourceName} posts and events stay readable with a quiet label: “Earlier:{' '}
                      {sourceName}”. New posts go to everyone in {targetName}.
                    </p>
                  </div>
                </li>

                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <Lock
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      {bothOpen ? 'Privacy stays open' : 'Privacy rule'}
                    </p>
                    <p className="mt-1 break-words text-sm leading-relaxed text-[#574D44]">
                      {bothOpen
                        ? `Both branches are open, so ${targetName} stays open. (A private branch cannot be joined without its own admins agreeing first.)`
                        : 'A private branch cannot be joined without its own admins agreeing first.'}
                    </p>
                  </div>
                </li>

                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <RotateCcw
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#A8182D]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      Undo available for 7 days
                    </p>
                    <p className="mt-1 break-words text-sm leading-relaxed text-[#574D44]">
                      {blockedPrivateBranch
                        ? 'Everyone, their branch labels, and past admin roles can be restored from Move History within 7 days.'
                        : `All ${formatPeopleCount(totalCount)}, their branch labels, and past admin roles can be restored from Move History within 7 days.`}
                    </p>
                  </div>
                </li>
              </ul>
            </section>

            {/* Right: What happens to admins */}
            <section
              aria-labelledby="join-admins-heading"
              className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2 id="join-admins-heading" className="text-base font-bold text-[#1F1A17]">
                  What happens to admins
                </h2>
                <Badge variant="neutral" className="bg-white">
                  Pick {keepLimit} to keep
                </Badge>
              </div>

              {allAdmins.length === 0 ? (
                <p className="rounded-[16px] bg-white p-4 text-sm text-[#574D44] shadow-warm">
                  Neither branch has any recorded admins yet. You can choose admins after joining.
                </p>
              ) : (
                <>
                  <p className="break-words text-sm leading-relaxed text-[#574D44]">
                    There {allAdmins.length === 1 ? 'is' : 'are'}{' '}
                    {formatAdminCount(allAdmins.length)} across both branches. Choose the{' '}
                    {keepLimit} {keepLimit === 1 ? 'admin' : 'admins'} who will look after the
                    joined {targetName}. Anyone not picked becomes a regular member and receives a
                    kind notice.
                  </p>

                  {usingSuggestedAdmins && (
                    <p className="break-words rounded-[14px] bg-white px-3.5 py-2.5 text-xs font-medium text-[#574D44] shadow-warm">
                      Suggested to stay: {keptAdmins.map((a) => displayName(a.name)).join(', ')}{' '}
                      (already {targetName} {keptAdmins.length === 1 ? 'admin' : 'admins'}). You can
                      change this below.
                    </p>
                  )}

                  <ul className="space-y-2.5" aria-label="Choose admins to keep">
                    {allAdmins.map(({ admin, sourceLabel }) => {
                      const kept = keptIds.indexOf(admin.id) >= 0;
                      const lockedOnlyOne = kept && keptIds.length <= 1;
                      return (
                        <li key={admin.id}>
                          <button
                            type="button"
                            aria-pressed={kept}
                            disabled={submitting || lockedOnlyOne}
                            onClick={() => toggleAdmin(admin.id)}
                            className={cn(
                              'flex min-h-[60px] w-full items-start gap-3 rounded-[16px] bg-white px-4 py-3 text-left shadow-warm transition-colors sm:items-center',
                              'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] disabled:opacity-75',
                              kept ? 'ring-2 ring-[#A8182D]/35' : 'hover:bg-[#FAF8F5]',
                            )}
                          >
                            <span
                              aria-hidden="true"
                              className={cn(
                                'mt-2 inline-flex h-5 w-5 shrink-0 items-center justify-center rounded-full sm:mt-0',
                                kept ? 'bg-[#A8182D] text-white' : 'bg-[#E9E3DA]',
                              )}
                            >
                              {kept && <Check className="h-3 w-3" strokeWidth={2.5} />}
                            </span>
                            <Monogram
                              name={displayName(admin.name, '?')}
                              seed={admin.id}
                              size="sm"
                            />
                            <div className="flex min-w-0 flex-1 flex-col items-start gap-2 sm:flex-row sm:items-center sm:justify-between sm:gap-3">
                              <div className="min-w-0">
                                <p className="break-words text-sm font-semibold text-[#1F1A17]">
                                  {displayName(admin.name)}
                                </p>
                                <p className="break-words text-xs text-[#6B5F54]">{sourceLabel}</p>
                              </div>
                              <Badge variant={kept ? 'danger' : 'neutral'} className="shrink-0">
                                {kept ? 'Keep' : 'Becomes member'}
                              </Badge>
                            </div>
                          </button>
                        </li>
                      );
                    })}
                  </ul>
                </>
              )}

              <div className="rounded-[16px] bg-[#F8F1E1] px-4 py-3 text-xs leading-relaxed text-[#543C12]">
                <strong className="font-semibold">{sourceName} name:</strong> Kept inside old posts
                and Move History. You can rename the joined branch anytime.
              </div>
            </section>
          </div>

          {/* Bottom confirmation bar */}
          <div className="flex flex-col gap-4 border-t border-[#EDE3CF] pt-5 sm:flex-row sm:items-center sm:justify-between">
            <p className="flex items-start gap-2 text-sm text-[#574D44]">
              <AlertTriangle
                className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <span className="min-w-0 break-words">
                Joining two branches asks you to type <strong>JOIN</strong> to confirm once more
                {blockedPrivateBranch
                  ? ' before moving anyone.'
                  : ` before moving ${formatPeopleCount(sourceCount)}.`}
              </span>
            </p>
            <div className="flex flex-wrap items-center gap-2.5 sm:shrink-0">
              {canSelectBranches && (
                <Button
                  variant="secondary"
                  size="md"
                  disabled={submitting}
                  onClick={openChangeBranches}
                >
                  Change branches
                </Button>
              )}
              <Button
                variant="primary"
                size="md"
                disabled={!canOpenConfirm}
                onClick={() => {
                  setActionError(null);
                  setConfirmWord('');
                  setConfirmOpen(true);
                }}
                className="text-center"
              >
                Join {sourceName} into {targetName}
                {!blockedPrivateBranch && totalCount !== null
                  ? ` (${formatPeopleCount(totalCount)})`
                  : ''}
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Change branches dialog */}
      <Dialog
        open={changeOpen}
        onClose={() => setChangeOpen(false)}
        title="Change branches"
        description="Pick which branch joins into the main branch kept."
        variant="dialog"
        size="sm"
        closeLabel="Close branch picker"
        footer={
          <>
            <Button variant="outline" onClick={() => setChangeOpen(false)}>
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={!draftSourceId || !draftTargetId || draftSourceId === draftTargetId}
              onClick={applyBranchChange}
            >
              Use these branches
            </Button>
          </>
        }
      >
        <div className="space-y-4">
          <Field label="Branch to join in" htmlFor="join-source-branch">
            <Select
              id="join-source-branch"
              value={draftSourceId}
              onChange={(e) => setDraftSourceId(e.target.value)}
            >
              <option value="">Choose a branch</option>
              {safeAvailable.map((b) => (
                <option key={b.id} value={b.id}>
                  {displayName(b.name)} {b.isPrivate ? '(Private)' : ''}
                </option>
              ))}
            </Select>
          </Field>
          <Field label="Main branch kept" htmlFor="join-target-branch">
            <Select
              id="join-target-branch"
              value={draftTargetId}
              onChange={(e) => setDraftTargetId(e.target.value)}
            >
              <option value="">Choose a branch</option>
              {safeAvailable.map((b) => (
                <option key={b.id} value={b.id}>
                  {displayName(b.name)} {b.isPrivate ? '(Private)' : ''}
                </option>
              ))}
            </Select>
          </Field>
          {draftSourceId && draftTargetId && draftSourceId === draftTargetId && (
            <Alert variant="warning">Please choose two different branches.</Alert>
          )}
        </div>
      </Dialog>

      {/* Final confirmation dialog with typed word JOIN */}
      <Dialog
        open={confirmOpen}
        onClose={() => {
          if (!submitting) {
            setConfirmOpen(false);
            setConfirmWord('');
          }
        }}
        title={`Join ${sourceName} into ${targetName}?`}
        description="Please review the summary and type JOIN to confirm."
        variant="dialog"
        size="md"
        initialFocusRef={confirmInputRef}
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submitting}
              onClick={() => {
                setConfirmOpen(false);
                setConfirmWord('');
              }}
            >
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={submitting || confirmWord.trim() !== 'JOIN'}
              onClick={() => void handleConfirmJoin()}
            >
              {submitting ? 'Joining…' : 'Yes, join branches'}
            </Button>
          </>
        }
      >
        <div className="space-y-4">
          {actionError && <Alert variant="error">{actionError}</Alert>}

          <dl className="space-y-2.5 text-sm">
            <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
              <dt className="text-[#574D44]">Moving in</dt>
              <dd className="break-words font-semibold text-[#1F1A17]">
                {sourceName} ({formatPeopleCount(sourceCount)})
              </dd>
            </div>
            <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#E7F0E6] px-3.5 py-2.5">
              <dt className="text-[#2B5930]">Combined branch</dt>
              <dd className="break-words font-semibold text-[#1D3D21]">
                {targetName} ({formatPeopleCount(totalCount)})
              </dd>
            </div>
            {keptAdmins.length > 0 && (
              <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F3F0EB] px-3.5 py-2.5">
                <dt className="text-[#574D44]">Admins kept</dt>
                <dd className="break-words text-right font-semibold text-[#1F1A17]">
                  {keptAdmins.map((a) => displayName(a.name)).join(', ')}
                </dd>
              </div>
            )}
            {steppingDownAdmins.length > 0 && (
              <div className="flex flex-wrap justify-between gap-2 rounded-[12px] bg-[#F8F1E1] px-3.5 py-2.5">
                <dt className="text-[#543C12]">Become regular members</dt>
                <dd className="break-words text-right font-semibold text-[#432F0D]">
                  {steppingDownAdmins.map((a) => displayName(a.name)).join(', ')}
                </dd>
              </div>
            )}
          </dl>

          <p className="text-xs leading-relaxed text-[#574D44]">
            Old posts stay readable with “Earlier: {sourceName}”. All admins of both branches are
            told and members receive a quiet notice. This move can be undone within 7 days.
          </p>

          <Field
            label="Type JOIN to confirm"
            htmlFor="join-confirm-word"
            hint="Use capital letters: JOIN"
            required
          >
            <Input
              ref={confirmInputRef}
              id="join-confirm-word"
              type="text"
              autoComplete="off"
              disabled={submitting}
              value={confirmWord}
              onChange={(e) => setConfirmWord(e.target.value)}
              placeholder="JOIN"
            />
          </Field>
        </div>
      </Dialog>
    </PageContainer>
  );
}
