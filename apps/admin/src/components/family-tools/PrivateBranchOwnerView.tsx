'use client';

import React, { useMemo, useRef, useState } from 'react';
import {
  AlertTriangle,
  ArrowLeft,
  Eye,
  EyeOff,
  FileText,
  Link2,
  Lock,
  MessageSquare,
  Search,
  ShieldCheck,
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
  Textarea,
} from '../ui';
import { formatDateOnly } from '../../lib/format';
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
  AdultMember,
  BranchAdminPerson,
  PrivateBranchOwnerViewProps,
} from './types';

function formatPrivateSince(value: string | null | undefined): string {
  const raw = cleanText(value);
  if (!raw) return '';
  const formatted = formatDateOnly(raw);
  return formatted === 'Unavailable' ? raw : formatted;
}

export function PrivateBranchOwnerView({
  familyName,
  viewer,
  branch,
  replacementAdminCandidates,
  loading = false,
  error,
  onRetry,
  onBack,
  onOpenBranch,
  onMessageAdmins,
  onAssignAdminWhenEmpty,
}: PrivateBranchOwnerViewProps) {
  const viewerId = cleanText(viewer?.id);
  const viewerName = displayName(viewer?.name, 'Family owner');
  const viewerRole = cleanText(viewer?.roleLabel) || 'Family owner';
  const branchName = branch ? displayName(branch.name, 'Private branch') : 'Private branch';
  const admins = branch ? asArray(branch.admins).filter((a) => Boolean(a && a.id)) : [];
  const hasNoAdmin = Boolean(branch && branch.isPrivate && admins.length === 0);

  // Never allow the owner to choose themselves, even if accidentally included.
  const eligibleReplacements = useMemo(() => {
    return asArray(replacementAdminCandidates).filter(
      (member) => Boolean(member && member.id && member.id !== viewerId),
    );
  }, [replacementAdminCandidates, viewerId]);

  const [replacementQuery, setReplacementQuery] = useState('');
  const [selectedReplacement, setSelectedReplacement] = useState<AdultMember | null>(null);

  const [messageOpen, setMessageOpen] = useState(false);
  const [messageRecipient, setMessageRecipient] = useState<BranchAdminPerson | null>(null);
  const [messageText, setMessageText] = useState('');

  const [submitting, setSubmitting] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const inFlightRef = useRef(false);

  const filteredReplacements = useMemo(() => {
    const q = replacementQuery.trim().toLowerCase();
    if (!q) return eligibleReplacements;
    return eligibleReplacements.filter((member) => {
      const hay = [member.name, member.subtitle, member.branchName]
        .filter((s): s is string => typeof s === 'string')
        .join(' ')
        .toLowerCase();
      return hay.indexOf(q) >= 0;
    });
  }, [eligibleReplacements, replacementQuery]);

  const madePrivateBy = branch ? cleanText(branch.madePrivateByName) : '';
  const privateSinceLabel = branch ? formatPrivateSince(branch.privateSince) : '';
  const firstAncestorName = branch?.firstAncestor
    ? displayName(branch.firstAncestor.name, 'First ancestor')
    : 'First ancestor not recorded';
  const firstAncestorYears = branch?.firstAncestor
    ? cleanText(branch.firstAncestor.lifeYears)
    : '';
  const sharedAncestors = branch ? cleanText(branch.sharedAncestorsLabel) : '';

  const subtitleParts: string[] = [];
  if (madePrivateBy && privateSinceLabel) {
    subtitleParts.push(`Made private by ${madePrivateBy} on ${privateSinceLabel}.`);
  } else if (privateSinceLabel) {
    subtitleParts.push(`Private since ${privateSinceLabel}.`);
  } else if (madePrivateBy) {
    subtitleParts.push(`Made private by ${madePrivateBy}.`);
  } else {
    subtitleParts.push('Private setting is turned on.');
  }
  subtitleParts.push(`Only ${branchName} admins can turn this off.`);

  const openMessageDialog = (recipient: BranchAdminPerson | null) => {
    setMessageRecipient(recipient);
    setMessageText('');
    setActionError(null);
    setMessageOpen(true);
  };

  const handleSendMessage = async () => {
    if (inFlightRef.current || !onMessageAdmins || !branch || !messageText.trim()) return;
    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const res = await onMessageAdmins({
        branchId: branch.id,
        recipientAdminId: messageRecipient?.id ?? null,
        message: messageText.trim(),
      });
      if (isActionFailure(res)) {
        setActionError(
          cleanText(res.error) ||
            `We could not send your message to the branch admins. Nothing inside ${branchName} was changed. Please try again.`,
        );
        return;
      }
      setMessageOpen(false);
      setMessageText('');
      setSuccessMessage(
        getActionSuccessMessage(
          res,
          messageRecipient
            ? `Your message was sent to ${displayName(messageRecipient.name)}.`
            : `Your message was sent to ${branchName} admins.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          `We could not send your message to the branch admins. Nothing inside ${branchName} was changed. Please try again.`,
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmitting(false);
    }
  };

  const handleConfirmReplacement = async () => {
    if (
      inFlightRef.current ||
      !onAssignAdminWhenEmpty ||
      !branch ||
      !hasNoAdmin ||
      !selectedReplacement ||
      selectedReplacement.id === viewerId
    ) {
      return;
    }
    inFlightRef.current = true;
    setSubmitting(true);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const res = await onAssignAdminWhenEmpty(branch.id, selectedReplacement.id);
      if (isActionFailure(res)) {
        setActionError(
          cleanText(res.error) ||
            `We could not assign a new admin. Everyone inside ${branchName} stays private. Please try again.`,
        );
        return;
      }
      const chosenName = displayName(selectedReplacement.name);
      setSelectedReplacement(null);
      setSuccessMessage(
        getActionSuccessMessage(
          res,
          `${chosenName} is now the admin of ${branchName}. Everyone in ${branchName} has been told.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          `We could not assign a new admin. Everyone inside ${branchName} stays private. Please try again.`,
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmitting(false);
    }
  };

  return (
    <PageContainer>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <FamilyBreadcrumb
          familyName={familyName}
          items={['Branches', branchName]}
        />
        <span className="inline-flex items-center gap-1.5 rounded-full bg-[#F3F0EB] px-3 py-1 text-xs font-medium text-[#3D352E]">
          <ShieldCheck className="h-3.5 w-3.5 text-[#7A5A1E]" strokeWidth={1.65} aria-hidden="true" />
          <span>Viewing as: {viewerRole}</span>
        </span>
      </div>

      {loading ? (
        <LoadingBlock label={`Checking privacy setting for ${branchName}…`} />
      ) : error ? (
        <ErrorState
          title={`We could not load ${branchName}`}
          message={error}
          onRetry={onRetry}
        />
      ) : !branch ? (
        <EmptyState
          icon={Lock}
          title="Branch details are unavailable."
          description="Try again in a moment or return to all branches."
          action={
            onBack ? (
              <Button variant="secondary" size="sm" onClick={onBack}>
                Back to all branches
              </Button>
            ) : undefined
          }
        />
      ) : !branch.isPrivate ? (
        /* Branch admins turned privacy off while the page was open */
        <div className="space-y-5">
          <div className="border-b border-[#EDE3CF] pb-5">
            <h1 className="break-words text-[26px] font-bold leading-tight text-[#1F1A17] sm:text-[28px]">
              {branchName}
            </h1>
          </div>
          <EmptyState
            icon={Eye}
            title={`${branchName} is now open to the whole family.`}
            description="The branch admins turned off the private setting."
            className="bg-[#E7F0E6]"
            action={
              <div className="flex flex-wrap justify-center gap-2.5">
                {onOpenBranch && (
                  <Button
                    variant="primary"
                    size="sm"
                    onClick={() => onOpenBranch(branch.id)}
                  >
                    Open {branchName}
                  </Button>
                )}
                {onBack && (
                  <Button variant="outline" size="sm" onClick={onBack} className="bg-white">
                    Back to all branches
                  </Button>
                )}
              </div>
            }
          />
        </div>
      ) : (
        <div className="space-y-5">
          {/* Header with branch name + Private branch pill */}
          <header className="flex flex-col gap-4 border-b border-[#EDE3CF] pb-5 sm:flex-row sm:items-end sm:justify-between">
            <div className="min-w-0 space-y-1.5">
              <div className="flex flex-wrap items-center gap-2.5">
                <h1 className="break-words text-[26px] font-bold leading-tight tracking-tight text-[#1F1A17] sm:text-[28px]">
                  {branchName}
                </h1>
                <Badge variant="danger">
                  <Lock className="mr-1 h-3 w-3" strokeWidth={1.75} aria-hidden="true" />
                  Private branch
                </Badge>
              </div>
              <p className="max-w-3xl break-words text-[15px] leading-relaxed text-[#574D44]">
                {subtitleParts.join(' ')}
              </p>
            </div>
            {onMessageAdmins && admins.length > 0 && (
              <Button
                variant="secondary"
                size="sm"
                onClick={() => openMessageDialog(null)}
                className="shrink-0"
              >
                <MessageSquare className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                <span>Message branch admins</span>
              </Button>
            )}
          </header>

          {successMessage && <Alert variant="success">{successMessage}</Alert>}

          {actionError && !messageOpen && !selectedReplacement && (
            <ErrorState
              title="That could not be saved"
              message={actionError}
              onRetry={onRetry}
            />
          )}

          {/* Top owner privacy banner */}
          <div className="flex items-start gap-3.5 rounded-[18px] bg-[#F9ECED] px-5 py-4">
            <span
              aria-hidden="true"
              className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-white text-[#A8182D] shadow-warm"
            >
              <Lock className="h-4 w-4" strokeWidth={1.65} />
            </span>
            <div className="min-w-0 space-y-0.5">
              <p className="break-words text-sm font-bold text-[#1F1A17]">
                You see that {branchName} exists and who looks after it — not its people.
              </p>
              <p className="break-words text-xs leading-relaxed text-[#574D44]">
                As family owner, {viewerName} cannot open the private member list, posts, or
                events of {branchName}.
              </p>
            </div>
          </div>

          {/* Only shown when NO admin is left */}
          {hasNoAdmin && (
            <section
              aria-labelledby="owner-replace-admin-heading"
              className="space-y-4 rounded-[22px] bg-[#F8F1E1] p-4 ring-1 ring-[#E6D7B7] sm:p-5"
            >
              <div className="flex items-start gap-3">
                <AlertTriangle
                  className="mt-0.5 h-5 w-5 shrink-0 text-[#7A5A1E]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <div className="min-w-0 space-y-1">
                  <h2
                    id="owner-replace-admin-heading"
                    className="text-base font-bold text-[#432F0D]"
                  >
                    No admin is left for {branchName}
                  </h2>
                  <p className="break-words text-sm leading-relaxed text-[#543C12]">
                    Because no admin is left, {viewerName} may choose a new admin.{' '}
                    <strong>{viewerName} cannot choose themselves.</strong> Everyone in{' '}
                    {branchName} is told when a new admin is chosen.
                  </p>
                </div>
              </div>

              {!onAssignAdminWhenEmpty ? (
                <p className="text-xs text-[#543C12]">
                  Contact support if you need help choosing a new admin for {branchName}.
                </p>
              ) : eligibleReplacements.length === 0 ? (
                <p className="rounded-[14px] bg-white px-4 py-4 text-sm text-[#574D44] shadow-warm">
                  No eligible adults are available to choose right now.
                </p>
              ) : (
                <div className="space-y-3">
                  {eligibleReplacements.length > 5 && (
                    <div className="relative max-w-xs">
                      <label htmlFor="owner-replacement-search" className="sr-only">
                        Find a replacement admin
                      </label>
                      <Search
                        className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6B5F54]"
                        strokeWidth={1.65}
                        aria-hidden="true"
                      />
                      <Input
                        id="owner-replacement-search"
                        type="search"
                        placeholder="Find a trusted adult…"
                        value={replacementQuery}
                        onChange={(e) => setReplacementQuery(e.target.value)}
                        className="pl-10"
                      />
                    </div>
                  )}

                  {filteredReplacements.length === 0 ? (
                    <p className="rounded-[14px] bg-white px-4 py-4 text-sm text-[#574D44] shadow-warm">
                      No adults match “{replacementQuery.trim()}”.
                    </p>
                  ) : (
                    <ul className="space-y-2">
                      {filteredReplacements.map((member) => (
                        <li
                          key={member.id}
                          className="flex flex-wrap items-center justify-between gap-3 rounded-[14px] bg-white px-4 py-3 shadow-warm"
                        >
                          <div className="flex min-w-0 flex-1 items-center gap-3">
                            <Monogram
                              name={displayName(member.name, '?')}
                              seed={member.id}
                              size="sm"
                            />
                            <div className="min-w-0">
                              <p className="break-words text-sm font-semibold text-[#1F1A17]">
                                {displayName(member.name)}
                              </p>
                              {(cleanText(member.subtitle) || cleanText(member.branchName)) && (
                                <p className="break-words text-xs text-[#6B5F54]">
                                  {[cleanText(member.branchName), cleanText(member.subtitle)]
                                    .filter(Boolean)
                                    .join(' · ')}
                                </p>
                              )}
                            </div>
                          </div>
                          <Button
                            variant="primary"
                            size="sm"
                            disabled={submitting}
                            onClick={() => {
                              setActionError(null);
                              setSelectedReplacement(member);
                            }}
                          >
                            Choose as admin
                          </Button>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              )}
            </section>
          )}

          {/* Two main cards: What you can see / Kept private */}
          <div className="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)] lg:items-start">
            {/* Left: What you can see */}
            <section
              aria-labelledby="owner-can-see-heading"
              className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="flex items-center gap-2.5">
                <span
                  aria-hidden="true"
                  className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-white text-[#2B5930] shadow-warm"
                >
                  <Eye className="h-4 w-4" strokeWidth={1.65} />
                </span>
                <h2 id="owner-can-see-heading" className="text-base font-bold text-[#1F1A17]">
                  What you can see
                </h2>
              </div>

              {/* Mini tree: shared ancestor -> first ancestor -> hidden pill */}
              <div className="flex flex-col items-center rounded-[18px] bg-white px-4 py-5 text-center shadow-warm">
                {sharedAncestors && (
                  <>
                    <div className="w-full max-w-xs rounded-[14px] border border-[#E2D5BC] bg-[#FAF8F5] px-4 py-3">
                      <p className="break-words text-sm font-bold text-[#1F1A17]">
                        {sharedAncestors}
                      </p>
                      <p className="mt-0.5 text-xs text-[#6B5F54]">
                        Shared ancestors · visible to all
                      </p>
                    </div>
                    <div aria-hidden="true" className="h-5 w-[1.5px] bg-[#C5A25D]" />
                  </>
                )}

                <div className="w-full max-w-xs rounded-[14px] border border-[#C5A25D] bg-[#FAF8F5] px-4 py-3">
                  <p className="break-words text-sm font-bold text-[#1F1A17]">
                    {firstAncestorName}
                    {firstAncestorYears ? ` (${firstAncestorYears})` : ''}
                  </p>
                  <p className="mt-0.5 text-xs text-[#6B5F54]">
                    First ancestor of {branchName}
                  </p>
                </div>

                <div aria-hidden="true" className="h-5 w-[1.5px] bg-[#A8182D]/60" />

                <div className="inline-flex max-w-full items-center gap-1.5 rounded-full border border-dashed border-[#D9A1AA] bg-[#F9ECED] px-4 py-2 text-xs font-semibold text-[#A8182D]">
                  <EyeOff className="h-3.5 w-3.5 shrink-0" strokeWidth={1.65} aria-hidden="true" />
                  <span className="break-words">
                    People below {firstAncestorName} are hidden
                  </span>
                </div>
              </div>

              {/* Branch admins (count of admins only, never people inside the branch) */}
              <div className="space-y-2.5">
                <p className="px-1 text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                  Branch admins ({admins.length}) · contact them with questions
                </p>

                {admins.length === 0 ? (
                  <p className="rounded-[14px] bg-white px-4 py-3.5 text-sm text-[#574D44] shadow-warm">
                    No branch admin is currently assigned.
                  </p>
                ) : (
                  <ul className="space-y-2">
                    {admins.map((admin) => {
                      const adminName = displayName(admin.name);
                      const subtitle =
                        cleanText(admin.roleNote) ||
                        cleanText(admin.sinceLabel) ||
                        `Branch admin · ${branchName}`;
                      return (
                        <li
                          key={admin.id}
                          className="flex flex-wrap items-center justify-between gap-3 rounded-[14px] bg-white px-4 py-3 shadow-warm"
                        >
                          <div className="flex min-w-0 flex-1 items-center gap-3">
                            <Monogram name={adminName} seed={admin.id} size="sm" />
                            <div className="min-w-0">
                              <p className="break-words text-sm font-bold text-[#1F1A17]">
                                {adminName}
                              </p>
                              <p className="break-words text-xs text-[#6B5F54]">{subtitle}</p>
                            </div>
                          </div>
                          {onMessageAdmins && (
                            <Button
                              variant="secondary"
                              size="sm"
                              onClick={() => openMessageDialog(admin)}
                            >
                              <MessageSquare
                                className="h-3.5 w-3.5"
                                strokeWidth={1.65}
                                aria-hidden="true"
                              />
                              <span>Write</span>
                            </Button>
                          )}
                        </li>
                      );
                    })}
                  </ul>
                )}
              </div>

              <p className="text-xs leading-relaxed text-[#574D44]">
                Branch admins may change the privacy switch back once a day. Everyone in{' '}
                {branchName} is told when it changes.
              </p>
            </section>

            {/* Right: Kept private (hidden from you) */}
            <section
              aria-labelledby="owner-hidden-heading"
              className="space-y-3 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-6"
            >
              <div className="flex items-center gap-2.5 pb-1">
                <span
                  aria-hidden="true"
                  className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm"
                >
                  <EyeOff className="h-4 w-4" strokeWidth={1.65} />
                </span>
                <h2 id="owner-hidden-heading" className="text-base font-bold text-[#1F1A17]">
                  Kept private (hidden from you)
                </h2>
              </div>

              <ul className="space-y-3">
                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <Users
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      Living people in {branchName}
                    </p>
                    <p className="mt-1 break-words text-xs leading-relaxed text-[#574D44]">
                      Names, initials, photos, ages, counts of children, and family lines below{' '}
                      {firstAncestorName} are not shown.
                    </p>
                  </div>
                </li>

                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <Link2
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      Connected couples inside this branch
                    </p>
                    <p className="mt-1 break-words text-xs leading-relaxed text-[#574D44]">
                      Only directly connected relatives see each other’s names. Other people,
                      including the family owner, do not.
                    </p>
                  </div>
                </li>

                <li className="flex items-start gap-3 rounded-[16px] bg-white p-4 shadow-warm">
                  <FileText
                    className="mt-0.5 h-4 w-4 shrink-0 text-[#574D44]"
                    strokeWidth={1.65}
                    aria-hidden="true"
                  />
                  <div className="min-w-0">
                    <p className="text-sm font-semibold text-[#1F1A17]">
                      Posts, events, chats, and branch notes
                    </p>
                    <p className="mt-1 break-words text-xs leading-relaxed text-[#574D44]">
                      Items sent to “{branchName}” stay strictly inside {branchName}.
                    </p>
                  </div>
                </li>
              </ul>

              <div className="flex items-start gap-3 rounded-[16px] bg-[#E7F0E6] p-4">
                <Link2
                  className="mt-0.5 h-4 w-4 shrink-0 text-[#2B5930]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <div className="min-w-0">
                  <p className="text-sm font-semibold text-[#1D3D21]">
                    Connected relatives still see each other
                  </p>
                  <p className="mt-1 text-xs leading-relaxed text-[#2B5930]">
                    Close relatives and married-in households keep chatting and inviting each other
                    to events, without opening the whole branch.
                  </p>
                </div>
              </div>
            </section>
          </div>

          {/* Footer row */}
          <div className="flex flex-col gap-3 border-t border-[#EDE3CF] pt-5 sm:flex-row sm:items-center sm:justify-between">
            {onBack ? (
              <Button variant="secondary" size="sm" onClick={onBack} className="self-start">
                <ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                <span>Back to all branches</span>
              </Button>
            ) : (
              <div />
            )}
            <p className="flex items-start gap-2 text-xs text-[#574D44]">
              <ShieldCheck
                className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
              <span>
                If someone reports danger or harm to a child, Jyphra support can handle the report
                directly and write down every step.
              </span>
            </p>
          </div>
        </div>
      )}

      {/* Message branch admins dialog */}
      <Dialog
        open={messageOpen}
        onClose={() => {
          if (!submitting) setMessageOpen(false);
        }}
        title={
          messageRecipient
            ? `Write to ${displayName(messageRecipient.name)}`
            : `Message ${branchName} admins`
        }
        description="Your message goes only to the branch admins. Nothing inside the branch becomes visible to you."
        variant="dialog"
        size="md"
        isDirty={Boolean(messageText.trim())}
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submitting}
              onClick={() => setMessageOpen(false)}
            >
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={submitting || !messageText.trim()}
              onClick={() => void handleSendMessage()}
            >
              {submitting ? 'Sending…' : 'Send message'}
            </Button>
          </>
        }
      >
        <div className="space-y-4">
          {actionError && <Alert variant="error">{actionError}</Alert>}
          <Field
            label="Your message"
            htmlFor="private-branch-admin-message"
            required
          >
            <Textarea
              id="private-branch-admin-message"
              maxLength={1500}
              disabled={submitting}
              placeholder="Write a quiet, polite note…"
              value={messageText}
              onChange={(e) => setMessageText(e.target.value)}
            />
          </Field>
        </div>
      </Dialog>

      {/* Confirm replacement admin dialog (only when no admin is left) */}
      <Dialog
        open={selectedReplacement !== null}
        onClose={() => {
          if (!submitting) setSelectedReplacement(null);
        }}
        title={
          selectedReplacement
            ? `Choose ${displayName(selectedReplacement.name)} as admin?`
            : 'Choose a new admin?'
        }
        description={`Branch: ${branchName}`}
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submitting}
              onClick={() => setSelectedReplacement(null)}
            >
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={submitting}
              onClick={() => void handleConfirmReplacement()}
            >
              {submitting
                ? 'Saving…'
                : selectedReplacement
                ? `Yes, choose ${displayName(selectedReplacement.name)}`
                : 'Yes, choose admin'}
            </Button>
          </>
        }
      >
        {selectedReplacement && (
          <div className="space-y-3 text-sm text-[#3D352E]">
            {actionError && <Alert variant="error">{actionError}</Alert>}
            <p className="leading-relaxed">
              <strong>{displayName(selectedReplacement.name)}</strong> will become the branch admin
              of <strong>{branchName}</strong>.
            </p>
            <Alert variant="warning">
              Everyone in {branchName} is told when a new admin is chosen. {viewerName} still
              cannot open the private people, posts, or events of {branchName}.
            </Alert>
          </div>
        )}
      </Dialog>
    </PageContainer>
  );
}
