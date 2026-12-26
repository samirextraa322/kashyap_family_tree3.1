'use client';

import React, { useMemo, useRef, useState } from 'react';
import {
  CheckCircle2,
  Clock,
  GitBranch,
  GitMerge,
  History,
  Info,
  Lock,
  RotateCcw,
  Users,
} from 'lucide-react';
import {
  Alert,
  Badge,
  Button,
  Dialog,
  EmptyState,
  ErrorState,
  PageContainer,
  PageHeader,
  Select,
} from '../ui';
import { cn, formatDateTimeNepal } from '../../lib/format';
import {
  asArray,
  cleanText,
  DAY_MS,
  displayName,
  FamilyBreadcrumb,
  formatDayCount,
  formatPeopleCount,
  getActionSuccessMessage,
  getErrorMessage,
  isActionFailure,
  LoadingBlock,
  parseTimestamp,
  safeCount,
  UNDO_WINDOW_DAYS,
} from './shared';
import type { MoveHistoryEntry, MoveHistoryRange, MoveHistoryViewProps } from './types';

interface UndoState {
  status: 'open' | 'expired' | 'undone' | 'private' | 'unavailable';
  daysLeft: number;
  progressPercent: number;
  urgent: boolean;
  undoneLabel: string;
}

function computeUndoState(entry: MoveHistoryEntry, nowMs: number | null): UndoState {
  if (entry.undoneAt) {
    const undoneMs = parseTimestamp(entry.undoneAt);
    let undoneLabel = 'Undone';
    if (undoneMs !== null && nowMs !== null) {
      const diffDays = Math.floor((nowMs - undoneMs) / DAY_MS);
      if (diffDays <= 0) undoneLabel = 'Undone today';
      else if (diffDays === 1) undoneLabel = 'Undone 1 day ago';
      else undoneLabel = `Undone ${diffDays} days ago`;
    }
    return {
      status: 'undone',
      daysLeft: 0,
      progressPercent: 100,
      urgent: false,
      undoneLabel,
    };
  }

  if (entry.isPrivate) {
    return {
      status: 'private',
      daysLeft: 0,
      progressPercent: 0,
      urgent: false,
      undoneLabel: '',
    };
  }

  const createdMs = parseTimestamp(entry.createdAt);
  if (createdMs === null || nowMs === null) {
    return {
      status: 'unavailable',
      daysLeft: 0,
      progressPercent: 0,
      urgent: false,
      undoneLabel: '',
    };
  }

  const sevenDayCap = createdMs + UNDO_WINDOW_DAYS * DAY_MS;
  const explicitExpiry = parseTimestamp(entry.undoExpiresAt);
  const expiresMs =
    explicitExpiry !== null ? Math.min(sevenDayCap, explicitExpiry) : sevenDayCap;
  const remainingMs = expiresMs - nowMs;

  if (remainingMs <= 0) {
    return {
      status: 'expired',
      daysLeft: 0,
      progressPercent: 0,
      urgent: false,
      undoneLabel: '',
    };
  }

  if (entry.canUndo === false) {
    return {
      status: 'unavailable',
      daysLeft: 0,
      progressPercent: 0,
      urgent: false,
      undoneLabel: '',
    };
  }

  const rawDays = Math.ceil(remainingMs / DAY_MS);
  const daysLeft = Math.min(UNDO_WINDOW_DAYS, Math.max(1, rawDays));
  const progressPercent = Math.round((daysLeft / UNDO_WINDOW_DAYS) * 100);
  return {
    status: 'open',
    daysLeft,
    progressPercent,
    urgent: daysLeft <= 2,
    undoneLabel: '',
  };
}

function formatWhenLabel(entry: MoveHistoryEntry, nowMs: number | null): string {
  const createdMs = parseTimestamp(entry.createdAt);
  if (createdMs === null) return 'Date unavailable';
  if (nowMs === null) return formatDateTimeNepal(createdMs, { includeTime: true, labelZone: false });
  const diffDays = Math.floor((nowMs - createdMs) / DAY_MS);
  if (diffDays <= 0 && nowMs >= createdMs) {
    return `Today · ${formatDateTimeNepal(createdMs, { includeTime: true, labelZone: false })}`;
  }
  if (diffDays === 1) return '1 day ago';
  if (diffDays > 1 && diffDays < 30) return `${diffDays} days ago`;
  return formatDateTimeNepal(createdMs, { includeTime: false, labelZone: false });
}

function MoveIconBadge({ entry, undoState }: { entry: MoveHistoryEntry; undoState: UndoState }) {
  if (undoState.status === 'undone') {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#E7F0E6] text-[#2B5930]"
      >
        <CheckCircle2 className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  if (entry.isPrivate) {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#574D44]"
      >
        <Lock className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  if (entry.kind === 'join') {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F8F1E1] text-[#7A5A1E]"
      >
        <GitMerge className="h-4 w-4" strokeWidth={1.65} />
      </span>
    );
  }
  if (entry.kind === 'move') {
    return (
      <span
        aria-hidden="true"
        className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#574D44]"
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

export function MoveHistoryView({
  familyName,
  now,
  entries,
  range,
  onRangeChange,
  loading = false,
  error,
  onRetry,
  onUndoMove,
}: MoveHistoryViewProps) {
  const safeEntries = asArray(entries);
  const nowMs = parseTimestamp(now);

  const [internalRange, setInternalRange] = useState<MoveHistoryRange>(range ?? '30d');
  const activeRange: MoveHistoryRange = range ?? internalRange;

  const [pendingEntry, setPendingEntry] = useState<MoveHistoryEntry | null>(null);
  const [submittingId, setSubmittingId] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const inFlightRef = useRef(false);

  const filteredRows = useMemo(() => {
    const windowDays = activeRange === '30d' ? 30 : activeRange === '90d' ? 90 : null;
    return safeEntries
      .filter((entry) => Boolean(entry && entry.id))
      .filter((entry) => {
        if (windowDays === null || nowMs === null) return true;
        const createdMs = parseTimestamp(entry.createdAt);
        if (createdMs === null) return true;
        return nowMs - createdMs <= windowDays * DAY_MS;
      })
      .map((entry) => ({
        entry,
        undo: computeUndoState(entry, nowMs),
        whenLabel: formatWhenLabel(entry, nowMs),
      }));
  }, [activeRange, nowMs, safeEntries]);

  const openUndoCount = filteredRows.filter((row) => row.undo.status === 'open').length;
  const undoneCount = filteredRows.filter((row) => row.undo.status === 'undone').length;

  const handleRangeChange = (next: MoveHistoryRange) => {
    if (range === undefined) setInternalRange(next);
    if (onRangeChange) onRangeChange(next);
  };

  const handleConfirmUndo = async () => {
    if (inFlightRef.current || !pendingEntry) return;
    const target = pendingEntry;
    inFlightRef.current = true;
    setSubmittingId(target.id);
    setActionError(null);
    setSuccessMessage(null);
    try {
      const result = await onUndoMove(target.id);
      if (isActionFailure(result)) {
        setActionError(
          cleanText(result.error) ||
            'The 7-day Undo window for this move has ended. Nobody was moved.',
        );
        return;
      }
      setPendingEntry(null);
      setSuccessMessage(
        getActionSuccessMessage(
          result,
          `Undone safely. Everyone has been returned to their earlier branch.`,
        ),
      );
    } catch (err: unknown) {
      setActionError(
        getErrorMessage(
          err,
          'We could not undo this move. Nobody was moved. Please try again.',
        ),
      );
    } finally {
      inFlightRef.current = false;
      setSubmittingId(null);
    }
  };

  const getEntryHeading = (entry: MoveHistoryEntry): string => {
    if (entry.isPrivate) {
      return `${displayName(entry.branchName, 'Private branch')} updated`;
    }
    return displayName(entry.title, 'Branch move');
  };

  const getEntryDetail = (entry: MoveHistoryEntry): string => {
    if (entry.isPrivate) {
      return 'Moved by branch admins · Details private';
    }
    return cleanText(entry.description) || 'Details unavailable';
  };

  const getActorLine = (entry: MoveHistoryEntry, whenLabel: string): string => {
    const role = cleanText(entry.actorRole) || (entry.isPrivate ? 'Branch admin' : '');
    return [role, whenLabel].filter(Boolean).join(' · ');
  };

  return (
    <PageContainer>
      <FamilyBreadcrumb familyName={familyName} items={['Move History']} />

      <PageHeader
        title="Move history"
        description={`Every branch split, join, and move inside ${displayName(
          familyName,
          'your family',
        )}. Undo is open for ${UNDO_WINDOW_DAYS} days.`}
        actions={
          <div className="w-full sm:w-44">
            <label htmlFor="move-history-range" className="sr-only">
              Filter by time range
            </label>
            <Select
              id="move-history-range"
              value={activeRange}
              onChange={(e) => handleRangeChange(e.target.value as MoveHistoryRange)}
            >
              <option value="30d">Last 30 days</option>
              <option value="90d">Last 90 days</option>
              <option value="all">All moves</option>
            </Select>
          </div>
        }
      />

      {successMessage && <Alert variant="success">{successMessage}</Alert>}

      {actionError && !pendingEntry && (
        <ErrorState
          title="Could not undo that move"
          message={actionError}
          onRetry={onRetry}
        />
      )}

      {error && (
        <ErrorState
          title="We could not load move history right now."
          message={error}
          onRetry={onRetry}
        />
      )}

      {loading ? (
        <LoadingBlock label="Loading recent branch moves…" />
      ) : !error && (
        <>
          {/* Summary strip */}
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
            <div className="flex items-center gap-3.5 rounded-[18px] bg-[#F9ECED] px-4 py-4">
              <span
                aria-hidden="true"
                className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-white text-[#A8182D] shadow-warm"
              >
                <RotateCcw className="h-4 w-4" strokeWidth={1.65} />
              </span>
              <div className="min-w-0">
                <p className="text-lg font-bold leading-tight text-[#1F1A17]">
                  {openUndoCount} {openUndoCount === 1 ? 'move' : 'moves'}
                </p>
                <p className="text-xs text-[#574D44]">Still open to undo</p>
              </div>
            </div>

            <div className="flex items-center gap-3.5 rounded-[18px] bg-[#E7F0E6] px-4 py-4">
              <span
                aria-hidden="true"
                className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-white text-[#2B5930] shadow-warm"
              >
                <CheckCircle2 className="h-4 w-4" strokeWidth={1.65} />
              </span>
              <div className="min-w-0">
                <p className="text-lg font-bold leading-tight text-[#1F1A17]">
                  {undoneCount} undone
                </p>
                <p className="text-xs text-[#2B5930]">
                  {activeRange === '30d' ? 'Reversed safely this month' : 'Reversed safely'}
                </p>
              </div>
            </div>

            <div className="flex items-center gap-3.5 rounded-[18px] bg-[#F3F0EB] px-4 py-4">
              <span
                aria-hidden="true"
                className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-white text-[#7A5A1E] shadow-warm"
              >
                <Clock className="h-4 w-4" strokeWidth={1.65} />
              </span>
              <div className="min-w-0">
                <p className="text-base font-bold leading-tight text-[#1F1A17]">
                  {UNDO_WINDOW_DAYS}-day safety rule
                </p>
                <p className="text-xs text-[#574D44]">After {UNDO_WINDOW_DAYS} days, Undo closes</p>
              </div>
            </div>
          </div>

          {filteredRows.length === 0 ? (
            <EmptyState
              icon={History}
              title="No branch moves yet."
              description={`When you split, join, or move people between branches, each change will appear here with a ${UNDO_WINDOW_DAYS}-day Undo button.`}
            />
          ) : (
            <section
              aria-label="Branch move history"
              className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-4 sm:p-5"
            >
              {/* Desktop table header */}
              <div
                aria-hidden="true"
                className="hidden grid-cols-[minmax(0,1.7fr)_minmax(0,1fr)_minmax(0,1fr)_auto] gap-4 px-4 text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54] md:grid"
              >
                <span>What was moved</span>
                <span>Changed by</span>
                <span>Undo window</span>
                <span className="text-right">Action</span>
              </div>

              <ul className="space-y-2.5">
                {filteredRows.map(({ entry, undo, whenLabel }) => {
                  const busyThis = submittingId === entry.id;
                  const heading = getEntryHeading(entry);
                  const detail = getEntryDetail(entry);
                  const actorName = entry.isPrivate
                    ? displayName(entry.actorName, 'Branch admins')
                    : displayName(entry.actorName, 'Name not recorded');
                  const actorLine = getActorLine(entry, whenLabel);

                  return (
                    <li
                      key={entry.id}
                      className="rounded-[18px] bg-white p-4 shadow-warm"
                    >
                      <div className="grid grid-cols-1 gap-3 md:grid-cols-[minmax(0,1.7fr)_minmax(0,1fr)_minmax(0,1fr)_auto] md:items-center md:gap-4">
                        {/* What was moved */}
                        <div className="flex min-w-0 items-start gap-3">
                          <MoveIconBadge entry={entry} undoState={undo} />
                          <div className="min-w-0">
                            <p className="break-words text-sm font-bold text-[#1F1A17]">
                              {heading}
                            </p>
                            <p className="mt-0.5 break-words text-xs text-[#574D44]">{detail}</p>
                          </div>
                        </div>

                        {/* Changed by */}
                        <div className="min-w-0 pl-[52px] md:pl-0">
                          <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54] md:hidden">
                            Changed by
                          </p>
                          <p className="break-words text-sm font-semibold text-[#1F1A17]">
                            {actorName}
                          </p>
                          <p className="mt-0.5 break-words text-xs text-[#6B5F54]">{actorLine}</p>
                        </div>

                        {/* Undo window */}
                        <div className="min-w-0 space-y-1.5">
                          <p className="text-[11px] font-semibold uppercase tracking-[0.06em] text-[#6B5F54] md:hidden">
                            Undo window
                          </p>
                          {undo.status === 'undone' ? (
                            <p className="text-xs font-semibold text-[#2B5930]">
                              {undo.undoneLabel}
                            </p>
                          ) : undo.status === 'private' ? (
                            <p className="text-xs text-[#6B5F54]">Details private</p>
                          ) : undo.status === 'unavailable' ? (
                            <p className="text-xs text-[#6B5F54]">Undo unavailable</p>
                          ) : (
                            <>
                              <p
                                className={cn(
                                  'text-xs font-semibold',
                                  undo.status === 'expired'
                                    ? 'text-[#6B5F54]'
                                    : undo.urgent
                                    ? 'text-[#A8182D]'
                                    : 'text-[#1F1A17]',
                                )}
                              >
                                {undo.status === 'expired'
                                  ? `0 days left of ${UNDO_WINDOW_DAYS}`
                                  : `${formatDayCount(undo.daysLeft)} left of ${UNDO_WINDOW_DAYS}`}
                              </p>
                              <div
                                aria-hidden="true"
                                className="h-1.5 w-full max-w-[160px] overflow-hidden rounded-full bg-[#EDE8DF]"
                              >
                                <div
                                  className={cn(
                                    'h-full rounded-full',
                                    undo.urgent ? 'bg-[#A8182D]' : 'bg-[#C5A25D]',
                                  )}
                                  style={{ width: `${undo.progressPercent}%` }}
                                />
                              </div>
                            </>
                          )}
                        </div>

                        {/* Action */}
                        <div className="flex items-center md:justify-end">
                          {undo.status === 'open' ? (
                            <Button
                              variant="secondary"
                              size="sm"
                              disabled={submittingId !== null}
                              onClick={() => {
                                setActionError(null);
                                setPendingEntry(entry);
                              }}
                              className="bg-[#F9ECED] text-[#A8182D] hover:bg-[#F3DFE2]"
                            >
                              <RotateCcw className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                              <span>{busyThis ? 'Undoing…' : 'Undo'}</span>
                            </Button>
                          ) : undo.status === 'undone' ? (
                            <Badge variant="success">
                              <CheckCircle2 className="mr-1 h-3 w-3" strokeWidth={2} aria-hidden="true" />
                              Undone
                            </Badge>
                          ) : undo.status === 'private' ? (
                            <Badge variant="neutral">Private</Badge>
                          ) : (
                            <Badge variant="neutral">
                              {undo.status === 'expired' ? 'Undo closed' : 'Unavailable'}
                            </Badge>
                          )}
                        </div>
                      </div>
                    </li>
                  );
                })}
              </ul>

              <p className="flex items-start gap-2 pt-1 text-xs leading-relaxed text-[#574D44]">
                <Info
                  className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
                <span>
                  Undoing puts everyone back in their earlier branch and sends a quiet notice to
                  the branch admins. No posts, photos, or chats are deleted.
                </span>
              </p>
            </section>
          )}
        </>
      )}

      {/* Undo confirmation dialog */}
      <Dialog
        open={pendingEntry !== null}
        onClose={() => {
          if (submittingId === null) setPendingEntry(null);
        }}
        title="Undo this move?"
        description="Everyone affected will return to their earlier branch."
        variant="dialog"
        size="md"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button
              variant="outline"
              disabled={submittingId !== null}
              onClick={() => setPendingEntry(null)}
            >
              Cancel
            </Button>
            <Button
              variant="primary"
              disabled={submittingId !== null}
              onClick={() => void handleConfirmUndo()}
            >
              {submittingId !== null ? 'Undoing…' : 'Yes, undo this move'}
            </Button>
          </>
        }
      >
        {pendingEntry && (
          <div className="space-y-4">
            {actionError && <Alert variant="error">{actionError}</Alert>}

            <div className="space-y-1.5 rounded-[16px] bg-[#F3F0EB] p-4">
              <p className="break-words text-sm font-bold text-[#1F1A17]">
                {getEntryHeading(pendingEntry)}
              </p>
              {!pendingEntry.isPrivate && cleanText(pendingEntry.description) && (
                <p className="break-words text-xs text-[#574D44]">
                  {pendingEntry.description}
                </p>
              )}
              {!pendingEntry.isPrivate && safeCount(pendingEntry.peopleCount) !== null && (
                <p className="pt-1 text-sm font-semibold text-[#A8182D]">
                  {formatPeopleCount(pendingEntry.peopleCount)} will return to their earlier branch.
                </p>
              )}
            </div>

            <p className="text-xs leading-relaxed text-[#574D44]">
              No posts, photos, or chats are deleted. Affected branch admins receive a quiet notice.
              This move can only be undone once.
            </p>
          </div>
        )}
      </Dialog>
    </PageContainer>
  );
}
