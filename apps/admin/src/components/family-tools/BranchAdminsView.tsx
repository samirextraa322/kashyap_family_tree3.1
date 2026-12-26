'use client';

import React, { useMemo, useRef, useState } from 'react';
import {
  AlertTriangle,
  Info,
  Lock,
  Plus,
  Search,
  Shield,
  UserPlus,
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
  formatAdminCount,
  formatPeopleCount,
  getActionSuccessMessage,
  getErrorMessage,
  isActionFailure,
  LoadingBlock,
  safeCount,
} from './shared';
import type {
  AdultMember,
  BranchAdminPerson,
  BranchAdminsRecord,
  BranchAdminsViewProps,
} from './types';

type PendingAction =
  | { kind: 'add'; branchId: string; branchName: string; member: AdultMember }
  | { kind: 'remove'; branchId: string; branchName: string; admin: BranchAdminPerson }
  | {
      kind: 'replace';
      branchId: string;
      branchName: string;
      oldAdmin: BranchAdminPerson;
      newMember: AdultMember;
    };

export function BranchAdminsView({
  familyName,
  branches,
  selectedBranchId,
  onSelectBranch,
  loading = false,
  error,
  onRetry,
  onAddAdmin,
  onRemoveAdmin,
  onReplaceAdmin,
}: BranchAdminsViewProps) {
  const safeBranches = asArray(branches).filter((item) => Boolean(item && item.branch && item.branch.id));

  const [internalBranchId, setInternalBranchId] = useState<string | null>(
    selectedBranchId ?? safeBranches[0]?.branch.id ?? null,
  );
  const effectiveBranchId =
    selectedBranchId !== undefined
      ? selectedBranchId
      : internalBranchId && safeBranches.some((b) => b.branch.id === internalBranchId)
      ? internalBranchId
      : safeBranches[0]?.branch.id ?? null;

  const activeRecord: BranchAdminsRecord | null = useMemo(() => {
    if (!effectiveBranchId) return null;
    return safeBranches.find((item) => item.branch.id === effectiveBranchId) ?? null;
  }, [effectiveBranchId, safeBranches]);

  const [searchQuery, setSearchQuery] = useState('');
  const [replaceTarget, setReplaceTarget] = useState<BranchAdminPerson | null>(null);
  const [replaceQuery, setReplaceQuery] = useState('');
  const [pendingAction, setPendingAction] = useState<PendingAction | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const inFlightRef = useRef(false);
  const searchInputRef = useRef<HTMLInputElement>(null);

  const admins = activeRecord ? asArray(activeRecord.admins) : [];
  const candidates = activeRecord ? asArray(activeRecord.candidates) : [];
  const activeBranchName = activeRecord
    ? displayName(activeRecord.branch.name, 'this branch')
    : 'this branch';
  const activeIsPrivate = Boolean(activeRecord?.branch.isPrivate);
  const activeMemberCount =
    activeRecord && !activeIsPrivate ? safeCount(activeRecord.branch.memberCount) : null;

  const isOnlyAdmin = admins.length === 1;
  const hasNoAdmins = admins.length === 0;

  const filterMembers = (list: AdultMember[], query: string) => {
    const q = query.trim().toLowerCase();
    return list.filter((member) => {
      if (!member || !member.id) return false;
      if (!q) return true;
      const hay = [member.name, member.subtitle, member.branchName]
        .filter((s): s is string => typeof s === 'string')
        .join(' ')
        .toLowerCase();
      return hay.indexOf(q) >= 0;
    });
  };

  const filteredCandidates = useMemo(
    () => filterMembers(candidates, searchQuery),
    [candidates, searchQuery],
  );
  const filteredReplaceCandidates = useMemo(
    () => filterMembers(candidates, replaceQuery),
    [candidates, replaceQuery],
  );

  const handleChooseBranch = (branchId: string) => {
    setSearchQuery('');
    setActionError(null);
    setSuccessMessage(null);
    if (selectedBranchId === undefined) setInternalBranchId(branchId);
    if (onSelectBranch) onSelectBranch(branchId);
  };

  const focusCandidatesSearch = () => {
    searchInputRef.current?.focus();
    searchInputRef.current?.scrollIntoView({ block: 'center' });
  };

  const handleConfirmAction = async () => {
    if (inFlightRef.current || !pendingAction) return;
    // Extra safety guard: never allow removing the last admin.
    if (pendingAction.kind === 'remove' && admins.length <= 1) {
      setActionError(
        `${displayName(pendingAction.admin.name)} cannot be removed while ${displayName(
          pendingAction.admin.name,
        )} is the only admin. Choose another admin first.`,
      );
      return;
    }

    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      if (pendingAction.kind === 'add') {
        const res = await onAddAdmin(pendingAction.branchId, pendingAction.member.id);
        if (isActionFailure(res)) {
          setActionError(
            cleanText(res.error) ||
              `We could not update the branch admins. Nobody lost access. Please try again.`,
          );
          return;
        }
        setPendingAction(null);
        setSuccessMessage(
          getActionSuccessMessage(
            res,
            `${displayName(pendingAction.member.name)} is now an admin of ${pendingAction.branchName}.`,
          ),
        );
      } else if (pendingAction.kind === 'remove') {
        const res = await onRemoveAdmin(pendingAction.branchId, pendingAction.admin.id);
        if (isActionFailure(res)) {
          setActionError(
            cleanText(res.error) ||
              `We could not update the branch admins. ${displayName(
                pendingAction.admin.name,
              )} is still an admin and nobody lost access. Please try again.`,
          );
          return;
        }
        setPendingAction(null);
        setSuccessMessage(
          getActionSuccessMessage(
            res,
            `${displayName(pendingAction.admin.name)} was removed as admin of ${pendingAction.branchName} and stays a regular member.`,
          ),
        );
      } else {
        const res = await onReplaceAdmin({
          branchId: pendingAction.branchId,
          removeAdminId: pendingAction.oldAdmin.id,
          addMemberId: pendingAction.newMember.id,
        });
        if (isActionFailure(res)) {
          setActionError(
            cleanText(res.error) ||
              `We could not update the branch admins. ${displayName(
                pendingAction.oldAdmin.name,
              )} is still the admin and nobody lost access. Please try again.`,
          );
          return;
        }
        setPendingAction(null);
        setSuccessMessage(
          getActionSuccessMessage(
            res,
            `${displayName(pendingAction.newMember.name)} replaced ${displayName(
              pendingAction.oldAdmin.name,
            )} as admin of ${pendingAction.branchName}.`,
          ),
        );
      }
    } catch (err: unknown) {
      const keepName =
        pendingAction.kind === 'remove'
          ? displayName(pendingAction.admin.name)
          : pendingAction.kind === 'replace'
          ? displayName(pendingAction.oldAdmin.name)
          : null;
      setActionError(
        getErrorMessage(
          err,
          keepName
            ? `We could not update the branch admins. ${keepName} is still the admin and nobody lost access. Please try again.`
            : 'We could not update the branch admins. Nobody lost access. Please try again.',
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
        items={
          activeRecord ? ['Branch Admins', activeBranchName] : ['Branch Admins']
        }
      />

      <PageHeader
        title="Branch admins"
        description="Choose, change, or remove who looks after each branch. Every branch should have two admins."
      />

      {successMessage && <Alert variant="success">{successMessage}</Alert>}

      {error && (
        <ErrorState
          title="We could not load branch admins"
          message={error}
          onRetry={onRetry}
        />
      )}

      {actionError && !pendingAction && (
        <ErrorState
          title="We could not update the branch admins"
          message={actionError}
          onRetry={onRetry}
        />
      )}

      {loading ? (
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-[290px_minmax(0,1fr)]">
          <div className="space-y-2.5">
            <Skeleton className="h-16 w-full rounded-[16px]" />
            <Skeleton className="h-16 w-full rounded-[16px]" />
            <Skeleton className="h-16 w-full rounded-[16px]" />
          </div>
          <LoadingBlock
            label={
              activeRecord
                ? `Loading admins for ${activeBranchName}…`
                : 'Loading branch admins…'
            }
          />
        </div>
      ) : !error && safeBranches.length === 0 ? (
        <EmptyState
          icon={Shield}
          title="No branches yet"
          description="Once your family has a branch, you can choose and manage its admins here."
        />
      ) : activeRecord && (
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-[290px_minmax(0,1fr)] lg:items-start">
          {/* Left column: All branches + calm tip */}
          <aside aria-label="Branches" className="min-w-0 space-y-5">
            <div className="space-y-2.5">
              <p className="px-1 text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                All branches ({safeBranches.length})
              </p>
              <ul className="space-y-2">
                {safeBranches.map((record) => {
                  const selected = record.branch.id === activeRecord.branch.id;
                  const count = asArray(record.admins).length;
                  const needsHelp = count <= 1;
                  const names = asArray(record.admins)
                    .map((a) => displayName(a.name))
                    .filter(Boolean);
                  const subtitle = record.branch.isPrivate
                    ? `Private · ${formatAdminCount(count)}`
                    : count === 0
                    ? 'No admin left · needs help'
                    : count === 1
                    ? '1 of 2 admins · needs help'
                    : names.join(', ');

                  return (
                    <li key={record.branch.id}>
                      <button
                        type="button"
                        aria-current={selected ? 'true' : undefined}
                        onClick={() => handleChooseBranch(record.branch.id)}
                        className={cn(
                          'flex min-h-[64px] w-full items-center justify-between gap-3 rounded-[16px] px-3.5 py-3 text-left transition-colors',
                          'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
                          selected
                            ? 'bg-[#F9ECED] ring-1 ring-[#A8182D]/40'
                            : 'bg-[#F3F0EB] hover:bg-[#EAE5DC]',
                        )}
                      >
                        <div className="flex min-w-0 items-center gap-3">
                          <Monogram
                            name={displayName(record.branch.name, '?')}
                            seed={record.branch.id}
                            size="sm"
                          />
                          <div className="min-w-0">
                            <p className="break-words text-sm font-bold text-[#1F1A17]">
                              {displayName(record.branch.name)}
                            </p>
                            <p
                              className={cn(
                                'mt-0.5 flex items-center gap-1 break-words text-xs',
                                needsHelp && !record.branch.isPrivate
                                  ? 'font-semibold text-[#A8182D]'
                                  : 'text-[#574D44]',
                              )}
                            >
                              {record.branch.isPrivate && (
                                <Lock
                                  className="h-3 w-3 shrink-0"
                                  strokeWidth={1.65}
                                  aria-hidden="true"
                                />
                              )}
                              <span className="min-w-0 break-words">{subtitle}</span>
                            </p>
                          </div>
                        </div>
                        <span
                          className={cn(
                            'inline-flex h-6 min-w-[24px] shrink-0 items-center justify-center rounded-full px-2 text-xs font-bold',
                            count === 0
                              ? 'bg-[#F3DFE2] text-[#A8182D]'
                              : count === 1
                              ? 'bg-[#F8F1E1] text-[#7A5A1E]'
                              : 'bg-white text-[#3D352E]',
                          )}
                        >
                          {count}
                        </span>
                      </button>
                    </li>
                  );
                })}
              </ul>
            </div>

            <div className="rounded-[18px] bg-[#F3F0EB] p-4 text-xs leading-relaxed text-[#574D44]">
              <p className="font-bold text-[#1F1A17]">Good to know</p>
              <p className="mt-1.5">
                Branch admins approve relatives and care for their own branch. Having two admins
                ensures nobody gets locked out if one elder loses their phone.
              </p>
            </div>
          </aside>

          {/* Right column: Selected branch details */}
          <div className="min-w-0 space-y-5">
            {/* Protective warning banner when 1 or 0 admins remain */}
            {isOnlyAdmin && (
              <Alert
                variant="error"
                title={`Only 1 admin is left for ${activeBranchName}`}
              >
                <p>
                  {displayName(admins[0]?.name)} cannot be removed until a second admin is chosen.
                  Please add one more trusted adult from {activeBranchName}.
                </p>
              </Alert>
            )}

            {hasNoAdmins && (
              <Alert
                variant="error"
                title={`No admin is left for ${activeBranchName}`}
              >
                <p>
                  Please choose a trusted adult from {activeBranchName} to look after it.
                </p>
              </Alert>
            )}

            {/* Current admins */}
            <section
              aria-labelledby="current-admins-heading"
              className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2 id="current-admins-heading" className="break-words text-base font-bold text-[#1F1A17]">
                  Current admins · {activeBranchName}
                  {activeMemberCount !== null ? ` (${formatPeopleCount(activeMemberCount)})` : ''}
                </h2>
                <Badge
                  variant={admins.length >= 2 ? 'success' : 'warning'}
                >
                  {admins.length >= 2
                    ? `${admins.length} admins`
                    : `${admins.length} of 2 recommended`}
                </Badge>
              </div>

              <div className="grid grid-cols-1 gap-3.5 md:grid-cols-2">
                {admins.map((admin) => {
                  const adminName = displayName(admin.name);
                  const subtitle = [
                    cleanText(admin.sinceLabel),
                    cleanText(admin.location),
                    cleanText(admin.roleNote),
                  ]
                    .filter(Boolean)
                    .join(' · ');

                  return (
                    <div
                      key={admin.id}
                      className="flex flex-col justify-between gap-4 rounded-[18px] bg-white p-4 shadow-warm"
                    >
                      <div className="flex items-start gap-3">
                        <Monogram name={adminName} seed={admin.id} size="md" />
                        <div className="min-w-0">
                          <p className="break-words text-sm font-bold text-[#1F1A17]">
                            {adminName}
                          </p>
                          <p className="mt-0.5 break-words text-xs text-[#574D44]">
                            {subtitle || 'Branch admin'}
                          </p>
                        </div>
                      </div>

                      <div className="space-y-2">
                        <div className="flex flex-wrap items-center gap-2">
                          <Button
                            variant="secondary"
                            size="sm"
                            disabled={submitting || candidates.length === 0}
                            onClick={() => {
                              setActionError(null);
                              setReplaceQuery('');
                              setReplaceTarget(admin);
                            }}
                            className="flex-1"
                          >
                            Change admin
                          </Button>
                          <Button
                            variant="secondary"
                            size="sm"
                            disabled={submitting || isOnlyAdmin}
                            aria-disabled={isOnlyAdmin ? 'true' : undefined}
                            onClick={() => {
                              if (isOnlyAdmin) return;
                              setActionError(null);
                              setPendingAction({
                                kind: 'remove',
                                branchId: activeRecord.branch.id,
                                branchName: activeBranchName,
                                admin,
                              });
                            }}
                            className={cn(
                              'flex-1',
                              isOnlyAdmin
                                ? 'bg-[#EAE5DC] text-[#6B5F54]'
                                : 'bg-[#F9ECED] text-[#A8182D] hover:bg-[#F3DFE2]',
                            )}
                          >
                            Remove
                          </Button>
                        </div>
                        {isOnlyAdmin && (
                          <p className="text-xs font-medium text-[#A8182D]">
                            Remove is locked while {adminName} is the only admin.
                          </p>
                        )}
                      </div>
                    </div>
                  );
                })}

                {/* Open slot card when fewer than 2 admins */}
                {(isOnlyAdmin || hasNoAdmins) && (
                  <div className="flex flex-col items-center justify-center rounded-[18px] border border-dashed border-[#C5A25D] bg-[#FAF8F5] px-4 py-6 text-center">
                    <span
                      aria-hidden="true"
                      className="mb-2.5 inline-flex h-10 w-10 items-center justify-center rounded-full bg-[#F8F1E1] text-[#7A5A1E]"
                    >
                      <UserPlus className="h-4 w-4" strokeWidth={1.65} />
                    </span>
                    <p className="text-sm font-bold text-[#1F1A17]">
                      {hasNoAdmins ? 'First admin needed' : 'Second admin needed'}
                    </p>
                    <p className="mt-1 max-w-[220px] text-xs text-[#574D44]">
                      Pick a member below to share care of {activeBranchName}.
                    </p>
                    {candidates.length > 0 && (
                      <Button
                        variant="primary"
                        size="sm"
                        onClick={focusCandidatesSearch}
                        className="mt-3.5"
                      >
                        <Plus className="h-3.5 w-3.5" strokeWidth={1.8} aria-hidden="true" />
                        <span>{hasNoAdmins ? 'Choose first admin' : 'Choose second admin'}</span>
                      </Button>
                    )}
                  </div>
                )}
              </div>
            </section>

            {/* Eligible candidates */}
            <section
              aria-labelledby="branch-candidates-heading"
              className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                <h2
                  id="branch-candidates-heading"
                  className="break-words text-base font-bold text-[#1F1A17]"
                >
                  Active adults in {activeBranchName}
                </h2>
                {candidates.length > 0 && (
                  <div className="relative w-full sm:w-56">
                    <label htmlFor="branch-admin-search" className="sr-only">
                      Find a member in {activeBranchName}
                    </label>
                    <Search
                      className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                      strokeWidth={1.65}
                      aria-hidden="true"
                    />
                    <Input
                      ref={searchInputRef}
                      id="branch-admin-search"
                      type="search"
                      placeholder="Find a member…"
                      value={searchQuery}
                      onChange={(e) => setSearchQuery(e.target.value)}
                      className="pl-10"
                    />
                  </div>
                )}
              </div>

              {candidates.length === 0 ? (
                <EmptyState
                  icon={UserPlus}
                  title="No other adults are ready in this branch yet."
                  description={`Invite a trusted adult from ${activeBranchName} first, then come back to make them an admin.`}
                  className="bg-white py-8 shadow-warm"
                />
              ) : filteredCandidates.length === 0 ? (
                <p className="rounded-[16px] bg-white px-4 py-6 text-center text-sm text-[#574D44] shadow-warm">
                  No members match “{searchQuery.trim()}”.
                </p>
              ) : (
                <ul className="space-y-2.5">
                  {filteredCandidates.map((member) => {
                    const memberName = displayName(member.name);
                    return (
                      <li
                        key={member.id}
                        className="flex flex-wrap items-center justify-between gap-3 rounded-[16px] bg-white px-4 py-3 shadow-warm"
                      >
                        <div className="flex min-w-0 flex-1 items-center gap-3">
                          <Monogram name={memberName} seed={member.id} size="sm" />
                          <div className="min-w-0">
                            <p className="break-words text-sm font-semibold text-[#1F1A17]">
                              {memberName}
                            </p>
                            {cleanText(member.subtitle) && (
                              <p className="break-words text-xs text-[#6B5F54]">
                                {member.subtitle}
                              </p>
                            )}
                          </div>
                        </div>
                        <Button
                          variant="secondary"
                          size="sm"
                          disabled={submitting}
                          onClick={() => {
                            setActionError(null);
                            setPendingAction({
                              kind: 'add',
                              branchId: activeRecord.branch.id,
                              branchName: activeBranchName,
                              member,
                            });
                          }}
                        >
                          Make admin
                        </Button>
                      </li>
                    );
                  })}
                </ul>
              )}

              <p className="flex items-start gap-2 pt-1 text-xs leading-relaxed text-[#574D44]">
                <Info
                  className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <span>
                  Removing an admin asks for a second confirmation and sends a polite notice. They
                  remain a regular member.
                </span>
              </p>
            </section>
          </div>
        </div>
      )}

      {/* Replace admin picker dialog */}
      <Dialog
        open={replaceTarget !== null}
        onClose={() => {
          setReplaceTarget(null);
          setReplaceQuery('');
        }}
        title={
          replaceTarget
            ? `Choose who replaces ${displayName(replaceTarget.name)}`
            : 'Change admin'
        }
        description={`Pick a trusted adult from ${activeBranchName} to take over as admin.`}
        variant="dialog"
        size="md"
        closeLabel="Close replacement picker"
      >
        <div className="space-y-4">
          <Field label="Find a member" htmlFor="replace-admin-search">
            <div className="relative">
              <Search
                className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <Input
                id="replace-admin-search"
                type="search"
                placeholder="Find a member…"
                value={replaceQuery}
                onChange={(e) => setReplaceQuery(e.target.value)}
                className="pl-10"
              />
            </div>
          </Field>

          {filteredReplaceCandidates.length === 0 ? (
            <p className="rounded-[14px] bg-[#F3F0EB] px-4 py-6 text-center text-sm text-[#574D44]">
              {replaceQuery.trim()
                ? `No members match “${replaceQuery.trim()}”.`
                : 'No other eligible adults are ready in this branch yet.'}
            </p>
          ) : (
            <ul className="space-y-2">
              {filteredReplaceCandidates.map((member) => (
                <li key={member.id}>
                  <button
                    type="button"
                    onClick={() => {
                      if (!replaceTarget || !activeRecord) return;
                      const oldAdmin = replaceTarget;
                      setReplaceTarget(null);
                      setReplaceQuery('');
                      setActionError(null);
                      setPendingAction({
                        kind: 'replace',
                        branchId: activeRecord.branch.id,
                        branchName: activeBranchName,
                        oldAdmin,
                        newMember: member,
                      });
                    }}
                    className="flex min-h-[56px] w-full items-center justify-between gap-3 rounded-[14px] bg-[#F3F0EB] px-3.5 py-2.5 text-left transition-colors hover:bg-[#E9E3DA] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]"
                  >
                    <div className="flex min-w-0 items-center gap-3">
                      <Monogram name={displayName(member.name, '?')} seed={member.id} size="sm" />
                      <div className="min-w-0">
                        <p className="break-words text-sm font-semibold text-[#1F1A17]">
                          {displayName(member.name)}
                        </p>
                        {cleanText(member.subtitle) && (
                          <p className="break-words text-xs text-[#574D44]">
                            {member.subtitle}
                          </p>
                        )}
                      </div>
                    </div>
                    <Badge variant="neutral" className="shrink-0 bg-white">
                      Choose
                    </Badge>
                  </button>
                </li>
              ))}
            </ul>
          )}
        </div>
      </Dialog>

      {/* Single confirmation dialog for add / remove / replace */}
      <Dialog
        open={pendingAction !== null}
        onClose={() => {
          if (!submitting) setPendingAction(null);
        }}
        title={
          pendingAction?.kind === 'add'
            ? `Make ${displayName(pendingAction.member.name)} an admin?`
            : pendingAction?.kind === 'remove'
            ? `Remove ${displayName(pendingAction.admin.name)} as admin?`
            : pendingAction?.kind === 'replace'
            ? `Replace ${displayName(pendingAction.oldAdmin.name)}?`
            : 'Confirm change'
        }
        description={
          pendingAction ? `Branch: ${pendingAction.branchName}` : undefined
        }
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submitting}
              onClick={() => setPendingAction(null)}
            >
              Cancel
            </Button>
            <Button
              variant={pendingAction?.kind === 'remove' ? 'danger' : 'primary'}
              disabled={submitting}
              onClick={() => void handleConfirmAction()}
            >
              {submitting
                ? 'Saving…'
                : pendingAction?.kind === 'add'
                ? 'Yes, make admin'
                : pendingAction?.kind === 'remove'
                ? 'Yes, remove admin'
                : 'Yes, replace admin'}
            </Button>
          </>
        }
      >
        {pendingAction && (
          <div className="space-y-3 text-sm text-[#3D352E]">
            {actionError && <Alert variant="error">{actionError}</Alert>}

            {pendingAction.kind === 'add' && (
              <p className="leading-relaxed">
                <strong>{displayName(pendingAction.member.name)}</strong> will become a branch
                admin of <strong>{pendingAction.branchName}</strong> and can approve relatives and
                care for the branch. {displayName(pendingAction.member.name)} receives a polite
                notice.
              </p>
            )}

            {pendingAction.kind === 'remove' && (
              <div className="space-y-2.5">
                <div className="flex items-start gap-2 rounded-[14px] bg-[#F8F1E1] p-3 text-xs text-[#543C12]">
                  <AlertTriangle
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <span>
                    {displayName(pendingAction.admin.name)} will step down as admin of{' '}
                    <strong>{pendingAction.branchName}</strong> and remain a regular member.
                  </span>
                </div>
                <p className="text-xs leading-relaxed text-[#574D44]">
                  Both {displayName(pendingAction.admin.name)} and the remaining admin receive a
                  polite notice. You can re-add {displayName(pendingAction.admin.name)} anytime.
                </p>
              </div>
            )}

            {pendingAction.kind === 'replace' && (
              <dl className="space-y-2 text-sm">
                <div className="rounded-[12px] bg-[#F8F1E1] px-3.5 py-2.5">
                  <dt className="text-xs font-medium text-[#7A5A1E]">Steps down (stays member)</dt>
                  <dd className="mt-0.5 font-semibold text-[#1F1A17]">
                    {displayName(pendingAction.oldAdmin.name)}
                  </dd>
                </div>
                <div className="rounded-[12px] bg-[#E7F0E6] px-3.5 py-2.5">
                  <dt className="text-xs font-medium text-[#2B5930]">New branch admin</dt>
                  <dd className="mt-0.5 font-semibold text-[#1F1A17]">
                    {displayName(pendingAction.newMember.name)}
                  </dd>
                </div>
                <p className="pt-1 text-xs leading-relaxed text-[#574D44]">
                  Both receive a polite notice. The branch never goes without an admin.
                </p>
              </dl>
            )}
          </div>
        )}
      </Dialog>
    </PageContainer>
  );
}
