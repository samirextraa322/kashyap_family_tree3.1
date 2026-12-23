'use client';

import { GenealogyAudience } from './genealogy-audience';
import { CalendarPeriod } from './period';
import { RecurringReminders } from './recurring-reminders';
import { CalendarBrowse } from './browse';
import { nepalWallTimeToUtc, formatNepalInstant, calendarManagement } from '@kashyap/localization';
import React, { useState, useEffect, useLayoutEffect, useRef } from 'react';
import { Plus, RefreshCw, X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatBsDate, formatBsMonth, formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  EmptyState,
  Field,
  Input,
  PageHeader,
  Select,
  Textarea,
} from '../../components/ui';
import {
  CalendarEventDetailDto,
  EventAudienceScope,
  GenealogyAudienceSelection,
} from '@kashyap/contracts';

const calendarApiBase = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const pendingCreateStorageKey = 'kashyap_calendar_pending_create';
type PendingCreate = { creationKey: string; payload?: Record<string, unknown> };

const label = (key: keyof typeof calendarManagement.en) => calendarManagement.en[key];

const initialCalendarForm = () => ({
  title: '',
  description: '',
  eventType: 'KUL_PUJA',
  audienceScope: EventAudienceScope.COMMUNITY,
  solarDate: '',
  branchId: '',
  tithiYearBs: 2083,
  tithiMonthBs: 1,
  tithiPaksha: 'SHUKLA',
  tithiNumber: 1,
});

export default function CalendarAdminPage() {
  const { accessToken, user, isLoading: sessionLoading } = useAuth();
  const authorityKey = user?.roles?.slice().sort().join(',');
  const [events, setEvents] = useState<CalendarEventDetailDto[]>([]);
  const [loading, setLoading] = useState(true);
  const [showCreateModal, setShowCreateModal] = useState(false);
  const [pendingCreate, setPendingCreate] = useState<PendingCreate | null>(null);
  const pendingCreateRef = useRef<PendingCreate | null>(null);
  const createBusyRef = useRef<object | null>(null);
  const ownerScope = JSON.stringify([user?.id, authorityKey]);
  const ownerScopeRef = useRef(ownerScope);
  ownerScopeRef.current = ownerScope;
  const [formData, setFormData] = useState(initialCalendarForm);
  const [branches, setBranches] = useState<Array<{ id: string; nameNepali: string; nameEnglish: string }>>([]);
  const [dateMode, setDateMode] = useState<'BS' | 'AD'>('BS');
  const [startsAt, setStartsAt] = useState('');
  const [reminder, setReminder] = useState(false);
  const [search, setSearch] = useState('');
  const [candidates, setCandidates] = useState<Array<{ userId: string; name: string }>>([]);
  const [invitees, setInvitees] = useState<string[]>([]);
  const [previewKey, setPreviewKey] = useState<string | null>(null);
  const [derivedEnabled, setDerivedEnabled] = useState(false);
  const [selection, setSelection] = useState<GenealogyAudienceSelection | undefined>();
  const [derivedPreview, setDerivedPreview] = useState<{
    key: string;
    previewId: string;
    recipientCount: number;
    expiresAt: string;
    recipients: Array<{ userId: string; name: string }>;
  } | null>(null);
  const requestScope = JSON.stringify([user?.id, authorityKey, accessToken]);
  const requestScopeRef = useRef(requestScope);
  requestScopeRef.current = requestScope;
  const eventListSequence = useRef(0);

  useEffect(() => {
    setDerivedPreview(null);
    setPreviewKey(null);
  }, [selection, formData.audienceScope, formData.branchId]);

  useEffect(() => {
    setDerivedPreview(null);
    setPreviewKey(null);
  }, [accessToken]);

  const [editing, setEditing] = useState<CalendarEventDetailDto | null>(null);
  const [editTitle, setEditTitle] = useState('');
  const [editDescription, setEditDescription] = useState('');
  const [editLocation, setEditLocation] = useState('');
  const [blockedEdits, setBlockedEdits] = useState<Set<string>>(() => new Set());
  const manageBusyRef = useRef<object | null>(null);
  const editOrdinary =
    !!editing &&
    ['GENERAL_EVENT', 'COMMUNITY_MEETING'].includes(editing.eventType) &&
    !editing.recurrenceRuleId;
  const [editStart, setEditStart] = useState('');
  const [editTimeChanged, setEditTimeChanged] = useState(false);
  const editCanReschedule =
    !!editing?.startsAt &&
    !editing.recurrenceRuleId &&
    ['GENERAL_EVENT', 'COMMUNITY_MEETING'].includes(editing.eventType);
  const [cancelReason, setCancelReason] = useState('');
  const [history, setHistory] = useState<Array<{
    version: number;
    audienceEvidence?: { basis: { selection: { type: string }; recipients: unknown[] } };
  }>>([]);
  const [actionLoading, setActionLoading] = useState(false);
  const [rsvpPending, setRsvpPending] = useState<string | null>(null);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  useLayoutEffect(() => {
    pendingCreateRef.current = null;
    setPendingCreate(null);
    createBusyRef.current = null;
    manageBusyRef.current = null;
    setBlockedEdits(new Set());
    setEditDescription('');
    setEditLocation('');
    setShowCreateModal(false);
    setFormData(initialCalendarForm());
    setDateMode('BS');
    setStartsAt('');
    setReminder(false);
    setSearch('');
    setDerivedEnabled(false);
    setSelection(undefined);
    setDerivedPreview(null);
    setInvitees([]);
    setCandidates([]);
    setPreviewKey(null);
    setEvents([]);
    setEditing(null);
    setEditTitle('');
    setEditStart('');
    setEditTimeChanged(false);
    setCancelReason('');
    setHistory([]);
    setMessage(null);
    setActionLoading(false);
    setRsvpPending(null);
    if (sessionLoading) return;
    try {
      const saved = sessionStorage.getItem(pendingCreateStorageKey);
      if (saved && user?.id) {
        const value = JSON.parse(saved);
        if (
          value.owner === user.id &&
          value.server === calendarApiBase &&
          /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(
            value.creationKey,
          )
        ) {
          const pending = { creationKey: value.creationKey };
          pendingCreateRef.current = pending;
          setPendingCreate(pending);
        } else {
          sessionStorage.removeItem(pendingCreateStorageKey);
        }
      } else if (!user?.id) {
        sessionStorage.removeItem(pendingCreateStorageKey);
      }
    } catch {
      /* Storage failure blocks submission below; no private payload is stored. */
    }
  }, [user?.id, authorityKey, sessionLoading]);

  useEffect(() => {
    void loadEvents();
    ApiClient.listBranches()
      .then(setBranches)
      .catch(() => setBranches([]));
  }, [accessToken, user?.id, authorityKey]);

  async function loadEvents() {
    if (!accessToken) return;
    const sequence = ++eventListSequence.current;
    const mayUnblock = !manageBusyRef.current;
    setLoading(true);
    try {
      const data = await ApiClient.listCalendarEvents(accessToken);
      if (requestScopeRef.current !== requestScope || eventListSequence.current !== sequence) return;
      setEvents(data);
      if (mayUnblock) setBlockedEdits(new Set());
    } catch (err: unknown) {
      if (requestScopeRef.current !== requestScope || eventListSequence.current !== sequence) return;
      setMessage({ type: 'error', text: err instanceof Error ? err.message : 'Unable to load events' });
    } finally {
      if (requestScopeRef.current === requestScope && eventListSequence.current === sequence) {
        setLoading(false);
      }
    }
  }

  function rememberCreate(pending: PendingCreate) {
    if (!user?.id) throw new Error('Active account required');
    sessionStorage.setItem(
      pendingCreateStorageKey,
      JSON.stringify({
        owner: user.id,
        server: calendarApiBase,
        creationKey: pending.creationKey,
      }),
    );
  }

  async function finishCreate(text: string) {
    sessionStorage.removeItem(pendingCreateStorageKey);
    pendingCreateRef.current = null;
    setPendingCreate(null);
    setDerivedPreview(null);
    setDerivedEnabled(false);
    setSelection(undefined);
    setMessage({ type: 'success', text });
    setShowCreateModal(false);
    setInvitees([]);
    setCandidates([]);
    setPreviewKey(null);
    setStartsAt('');
    setReminder(false);
    setDateMode('BS');
    setFormData(initialCalendarForm());
    await loadEvents();
  }

  async function handleCreate(e: React.FormEvent) {
    e.preventDefault();
    if (!accessToken || !user?.id || sessionLoading || createBusyRef.current) return;
    const task = {};
    createBusyRef.current = task;
    setActionLoading(true);
    setMessage(null);
    try {
      let payload: Record<string, unknown> | undefined = pendingCreateRef.current?.payload;
      if (pendingCreateRef.current && !payload) {
        throw new Error('Recover or close the pending creation before starting again');
      }
      if (!payload) {
        payload = {
          title: formData.title,
          description: formData.description || undefined,
          eventType: formData.eventType,
          audienceScope: formData.audienceScope,
          ...(formData.audienceScope === EventAudienceScope.BRANCH
            ? { branchId: formData.branchId }
            : {}),
          tithiYearBs: Number(formData.tithiYearBs),
          tithiMonthBs: Number(formData.tithiMonthBs),
          tithiPaksha: formData.tithiPaksha,
          tithiNumber: Number(formData.tithiNumber),
        };
        if (dateMode === 'AD') {
          payload.startsAt = nepalWallTimeToUtc(startsAt);
          payload.reminderOffsets = reminder ? [60] : [];
          delete payload.tithiYearBs;
          delete payload.tithiMonthBs;
          delete payload.tithiPaksha;
          delete payload.tithiNumber;
        }
        if (derivedEnabled) {
          if (!selection) throw new Error('Choose an invitation audience');
          payload.audienceSelection = selection;
          const key = JSON.stringify({
            selection,
            scope: formData.audienceScope,
            branch: payload.branchId ?? null,
          });
          if (
            !derivedPreview ||
            derivedPreview.key !== key ||
            new Date(derivedPreview.expiresAt).getTime() <= Date.now()
          ) {
            const result = await ApiClient.calendarRequest(accessToken, 'events/preview', 'POST', {
              audienceSelection: selection,
              audienceScope: formData.audienceScope,
              ...(payload.branchId ? { branchId: payload.branchId } : {}),
            });
            if (requestScopeRef.current !== requestScope) return;
            setDerivedPreview({ ...result, key });
            return;
          }
          payload.audiencePreviewId = derivedPreview.previewId;
        } else {
          payload.invitedUserIds = invitees;
        }
        const key = JSON.stringify({
          ids: invitees,
          scope: formData.audienceScope,
          branch: formData.branchId,
        });
        if (!derivedEnabled && invitees.length && previewKey !== key) {
          await ApiClient.calendarRequest(accessToken, 'events/preview', 'POST', {
            invitedUserIds: invitees,
            audienceScope: formData.audienceScope,
            ...(formData.audienceScope === EventAudienceScope.BRANCH
              ? { branchId: formData.branchId }
              : {}),
          });
          if (requestScopeRef.current !== requestScope) return;
          setPreviewKey(key);
          return;
        }
        if (dateMode === 'BS' && formData.solarDate) {
          payload.solarDate = formData.solarDate;
        }
        const pending = {
          creationKey: crypto.randomUUID(),
          payload: JSON.parse(JSON.stringify(payload)),
        };
        pendingCreateRef.current = pending;
        setPendingCreate(pending);
      }
      const pending = pendingCreateRef.current!;
      rememberCreate(pending);
      const result = await ApiClient.createCalendarEvent(accessToken, {
        ...pending.payload,
        creationKey: pending.creationKey,
      });
      if (requestScopeRef.current !== requestScope) return;
      if (!result || typeof result.id !== 'string') throw new Error('Unconfirmed creation');
      await finishCreate('Event saved');
    } catch (err: unknown) {
      if (requestScopeRef.current !== requestScope) return;
      if (!pendingCreateRef.current) {
        setDerivedPreview(null);
        setPreviewKey(null);
      }
      setMessage({
        type: 'error',
        text: pendingCreateRef.current
          ? 'Not confirmed; retry or recover the same creation.'
          : err instanceof Error
          ? err.message
          : 'Failed to save event',
      });
    } finally {
      if (createBusyRef.current === task) {
        createBusyRef.current = null;
        if (ownerScopeRef.current === ownerScope) setActionLoading(false);
      }
    }
  }

  async function resolvePendingCreate() {
    const pending = pendingCreateRef.current;
    if (!pending || !accessToken || !user?.id || sessionLoading || createBusyRef.current) return;
    const task = {};
    createBusyRef.current = task;
    setActionLoading(true);
    setMessage(null);
    try {
      rememberCreate(pending);
      const result = await ApiClient.calendarRequest(
        accessToken,
        'events/creation-resolution',
        'POST',
        { ...pending.payload, creationKey: pending.creationKey },
      );
      if (requestScopeRef.current !== requestScope) return;
      if (
        !result ||
        !['CREATED', 'ABANDONED'].includes(result.outcome) ||
        (result.outcome === 'CREATED' && typeof result.eventId !== 'string')
      ) {
        throw new Error('Unconfirmed resolution');
      }
      await finishCreate(
        result.outcome === 'CREATED'
          ? 'Existing event recovered'
          : 'No event created; you can start again',
      );
    } catch {
      if (requestScopeRef.current === requestScope) {
        setMessage({
          type: 'error',
          text: 'Resolution not confirmed; pending creation retained.',
        });
      }
    } finally {
      if (createBusyRef.current === task) {
        createBusyRef.current = null;
        if (ownerScopeRef.current === ownerScope) setActionLoading(false);
      }
    }
  }

  async function handleRsvp(id: string, response: 'GOING' | 'MAYBE' | 'DECLINED') {
    if (!accessToken) return;
    setRsvpPending(id);
    setMessage(null);
    try {
      await ApiClient.rsvpCalendarEvent(accessToken, id, response);
      if (requestScopeRef.current !== requestScope) return;
      await loadEvents();
      if (requestScopeRef.current !== requestScope) return;
      setMessage({ type: 'success', text: 'RSVP saved' });
    } catch (error: unknown) {
      if (requestScopeRef.current !== requestScope) return;
      setMessage({
        type: 'error',
        text: error instanceof Error ? error.message : 'RSVP could not be saved',
      });
    } finally {
      if (requestScopeRef.current === requestScope) setRsvpPending(null);
    }
  }

  async function searchMembers() {
    if (!accessToken) return;
    setActionLoading(true);
    try {
      const found = await ApiClient.calendarRequest(
        accessToken,
        `invitees?${new URLSearchParams({
          q: search,
          audienceScope: formData.audienceScope,
          ...(formData.audienceScope === EventAudienceScope.BRANCH
            ? { branchId: formData.branchId }
            : {}),
        })}`,
      );
      if (requestScopeRef.current !== requestScope) return;
      setCandidates(found);
    } catch (error: unknown) {
      if (requestScopeRef.current === requestScope) {
        setMessage({
          type: 'error',
          text: error instanceof Error ? error.message : 'Member search failed',
        });
      }
    } finally {
      if (requestScopeRef.current === requestScope) setActionLoading(false);
    }
  }

  async function manage(cancel = false) {
    if (
      requestScopeRef.current !== requestScope ||
      !accessToken ||
      !editing ||
      manageBusyRef.current ||
      blockedEdits.has(editing.id)
    ) {
      return;
    }
    let payload: Record<string, unknown>;
    try {
      if (cancel) {
        if (cancelReason.trim().length < 5 || cancelReason.trim().length > 1000) {
          throw new Error('Cancellation reason must contain 5–1000 characters');
        }
        payload = { version: editing.version, reason: cancelReason.trim() };
      } else {
        if (
          !editTitle.trim() ||
          editTitle.trim().length > 255 ||
          (editOrdinary &&
            (editDescription.trim().length > 10000 || editLocation.trim().length > 255))
        ) {
          throw new Error('Title 1–255; details up to 10000; venue up to 255 characters');
        }
        payload = {
          version: editing.version,
          title: editTitle.trim(),
          ...(editOrdinary
            ? { description: editDescription.trim(), location: editLocation.trim() }
            : {}),
          ...(editCanReschedule && editTimeChanged
            ? { startsAt: nepalWallTimeToUtc(editStart) }
            : {}),
        };
      }
    } catch (error: unknown) {
      setMessage({
        type: 'error',
        text: error instanceof Error ? error.message : 'Invalid event details',
      });
      return;
    }
    const operation = {};
    manageBusyRef.current = operation;
    eventListSequence.current++;
    setActionLoading(true);
    setMessage(null);
    try {
      await ApiClient.calendarRequest(
        accessToken,
        `events/${editing.id}${cancel ? '/cancel' : ''}`,
        cancel ? 'POST' : 'PATCH',
        payload,
      );
      if (requestScopeRef.current !== requestScope) return;
      setEditing(null);
      await loadEvents();
    } catch {
      if (requestScopeRef.current === requestScope) {
        setBlockedEdits((old) => new Set(old).add(editing.id));
        setMessage({
          type: 'error',
          text: 'Change unconfirmed; reload before editing again.',
        });
      }
    } finally {
      if (manageBusyRef.current === operation) manageBusyRef.current = null;
      if (requestScopeRef.current === requestScope) setActionLoading(false);
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Community"
        title="Kinship Observances Calendar"
        description="Bikram Sambat (BS 2000–2090) and Tithi observances, gatherings, and reminders."
        actions={
          <>
            <Button
              variant="outline"
              size="sm"
              disabled={actionLoading}
              onClick={() => void loadEvents()}
            >
              <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
              Reload events
            </Button>
            <Button
              variant="primary"
              size="sm"
              disabled={sessionLoading || !accessToken || !user}
              onClick={() => setShowCreateModal(true)}
            >
              <Plus className="h-4 w-4" aria-hidden="true" />
              Create Event
            </Button>
          </>
        }
      />

      <RecurringReminders events={events} />

      {message && (
        <Alert variant={message.type === 'success' ? 'success' : 'error'}>{message.text}</Alert>
      )}

      {accessToken && <CalendarPeriod token={accessToken} />}
      {accessToken && (
        <details className="rounded-xl border border-slate-200 bg-white p-4">
          <summary className="cursor-pointer text-sm font-semibold text-slate-900">
            Browse all calendar events
          </summary>
          <div className="mt-4">
            <CalendarBrowse token={accessToken} />
          </div>
        </details>
      )}
      <p className="text-xs text-slate-600">
        The management list shows up to 100 events. Use Browse all calendar events to reach earlier
        records.
      </p>

      {loading ? (
        <div className="py-12 text-center text-sm text-slate-500">Loading events...</div>
      ) : events.length === 0 ? (
        <EmptyState
          title="No events found"
          description="Use Create Event above to schedule a new calendar event."
        />
      ) : (
        <div className="grid grid-cols-1 gap-5 md:grid-cols-2 lg:grid-cols-3">
          {events.map((ev) => (
            <Card key={ev.id} className="hover:border-maroon-300 transition-colors">
              <CardContent>
                <article aria-label={ev.title} className="space-y-4">
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <Badge variant="saffron">{formatEnumLabel(ev.eventType)}</Badge>
                    <Badge variant="neutral">{formatEnumLabel(ev.audienceScope)}</Badge>
                  </div>

                  <div>
                    <h3 className="text-base font-bold text-slate-900">{ev.title}</h3>
                    {ev.description && (
                      <p className="mt-1 line-clamp-2 text-xs text-slate-600">{ev.description}</p>
                    )}
                  </div>

                  <div className="space-y-1 rounded-lg border border-slate-100 bg-slate-50 p-3 text-xs">
                    {ev.startsAt && (
                      <div>
                        <span className="text-slate-500">{label('time')}: </span>
                        <span>{formatNepalInstant(ev.startsAt)}</span>
                      </div>
                    )}
                    {ev.solarDate ? (
                      <div>
                        <span className="text-slate-500">Date (BS): </span>
                        <span className="font-semibold text-slate-800">{ev.solarDate}</span>
                      </div>
                    ) : (
                      <div>
                        <span className="text-slate-500">Date type: </span>
                        <span className="font-semibold text-maroon-700">
                          {ev.startsAt ? label('ad') : 'Tithi Only'}
                        </span>
                      </div>
                    )}
                    {ev.tithiYearBs && (
                      <div>
                        <span className="text-slate-500">Tithi: </span>
                        <span className="font-semibold text-slate-800">
                          {formatBsDate(ev.tithiYearBs, ev.tithiMonthBs)} (
                          {formatEnumLabel(ev.tithiPaksha)} {ev.tithiNumber})
                        </span>
                      </div>
                    )}
                    {ev.location && (
                      <div>
                        <span className="text-slate-500">Location: </span>
                        <span className="text-slate-700">{ev.location}</span>
                      </div>
                    )}
                  </div>

                  {ev.lifecycleState === 'CANCELLED' && (
                    <Badge variant="danger">
                      <span role="status">{label('cancelled')}</span>
                    </Badge>
                  )}

                  {ev.rsvpCounts && (
                    <p className="text-xs text-slate-600">
                      {label('attendance')}: {ev.rsvpCounts.going} Going · {ev.rsvpCounts.maybe}{' '}
                      Maybe · {ev.rsvpCounts.declined} Declined
                      {ev.rsvpCounts.awaiting !== undefined &&
                        ` · ${ev.rsvpCounts.awaiting} awaiting reply`}
                    </p>
                  )}

                  {ev.canManage && ev.lifecycleState !== 'CANCELLED' && (
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={actionLoading || blockedEdits.has(ev.id)}
                      onClick={async () => {
                        setEditing(ev);
                        setEditDescription(ev.description ?? '');
                        setEditLocation(ev.location ?? '');
                        setEditTitle(ev.title);
                        setEditStart(
                          ev.startsAt
                            ? formatNepalInstant(ev.startsAt).slice(0, 16).replace(' ', 'T')
                            : '',
                        );
                        setEditTimeChanged(false);
                        setCancelReason('');
                        setHistory([]);
                        try {
                          if (accessToken) {
                            const revisions = await ApiClient.calendarRequest(
                              accessToken,
                              `events/${ev.id}/history`,
                            );
                            if (requestScopeRef.current === requestScope) setHistory(revisions);
                          }
                        } catch (error: unknown) {
                          if (requestScopeRef.current === requestScope) {
                            setMessage({
                              type: 'error',
                              text:
                                error instanceof Error ? error.message : 'Unable to load history',
                            });
                          }
                        }
                      }}
                    >
                      {label('edit')}
                    </Button>
                  )}

                  <div className="flex flex-wrap gap-2" aria-label="Attendance response">
                    {(['GOING', 'MAYBE', 'DECLINED'] as const).map((response) => (
                      <Button
                        key={response}
                        size="sm"
                        variant={ev.myRsvp === response ? 'primary' : 'secondary'}
                        aria-pressed={ev.myRsvp === response}
                        disabled={rsvpPending !== null || ev.lifecycleState === 'CANCELLED'}
                        onClick={() => void handleRsvp(ev.id, response)}
                      >
                        {response === 'GOING' ? 'Going' : response === 'MAYBE' ? 'Maybe' : 'Decline'}
                      </Button>
                    ))}
                  </div>
                </article>
              </CardContent>
            </Card>
          ))}
        </div>
      )}

      {editing && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div
            role="dialog"
            aria-modal="true"
            aria-label={label('edit')}
            className="max-h-[90vh] w-full max-w-lg space-y-4 overflow-y-auto rounded-xl bg-white p-6 shadow-xl"
          >
            <h2 className="text-lg font-semibold text-slate-900">{label('edit')}</h2>
            <Field label="Title" htmlFor="edit-event-title">
              <Input
                id="edit-event-title"
                aria-label="Event title"
                disabled={actionLoading}
                value={editTitle}
                onChange={(e) => setEditTitle(e.target.value)}
              />
            </Field>
            {editOrdinary && (
              <>
                <Field label="Details" htmlFor="edit-event-details">
                  <Textarea
                    id="edit-event-details"
                    aria-label="Event details"
                    disabled={actionLoading}
                    value={editDescription}
                    onChange={(e) => setEditDescription(e.target.value)}
                  />
                </Field>
                <Field label="Venue" htmlFor="edit-event-venue">
                  <Input
                    id="edit-event-venue"
                    aria-label="Event venue"
                    disabled={actionLoading}
                    value={editLocation}
                    onChange={(e) => setEditLocation(e.target.value)}
                  />
                </Field>
              </>
            )}
            {editCanReschedule && (
              <Field label="Start (Nepal UTC+05:45)" htmlFor="edit-event-start">
                <Input
                  id="edit-event-start"
                  aria-label="Event start · Nepal UTC+05:45"
                  type="datetime-local"
                  value={editStart}
                  disabled={actionLoading}
                  onChange={(e) => {
                    setEditStart(e.target.value);
                    setEditTimeChanged(true);
                  }}
                />
              </Field>
            )}
            <Button
              size="sm"
              variant="primary"
              disabled={actionLoading || blockedEdits.has(editing.id)}
              onClick={() => void manage()}
            >
              {label('save')}
            </Button>

            <div className="space-y-2 border-t border-slate-200 pt-4">
              <Field label={label('reason')} htmlFor="cancel-event-reason">
                <Input
                  id="cancel-event-reason"
                  aria-label={label('reason')}
                  value={cancelReason}
                  onChange={(e) => setCancelReason(e.target.value)}
                />
              </Field>
              <Button
                size="sm"
                variant="danger"
                disabled={
                  actionLoading || blockedEdits.has(editing.id) || cancelReason.trim().length < 5
                }
                onClick={() => void manage(true)}
              >
                {label('cancel')}
              </Button>
            </div>

            <p className="text-xs text-slate-600">
              Revisions: {history.map((r) => r.version).join(', ')}
            </p>
            {history
              .filter((r) => r.audienceEvidence)
              .map((r) => (
                <p key={r.version} className="text-xs text-slate-600">
                  Revision {r.version}: {formatEnumLabel(r.audienceEvidence!.basis.selection.type)} ·{' '}
                  {r.audienceEvidence!.basis.recipients.length} recipient accounts
                </p>
              ))}
            <div className="flex flex-wrap gap-2">
              {blockedEdits.has(editing.id) && (
                <Button
                  size="sm"
                  variant="outline"
                  disabled={actionLoading}
                  onClick={async () => {
                    setEditing(null);
                    await loadEvents();
                  }}
                >
                  Close and reload events
                </Button>
              )}
              <Button
                size="sm"
                variant="ghost"
                disabled={actionLoading}
                onClick={() => setEditing(null)}
              >
                {label('close')}
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Create Modal */}
      {showCreateModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <form
            onSubmit={handleCreate}
            aria-label="Create event"
            role="dialog"
            aria-modal="true"
            className="max-h-[90vh] w-full max-w-lg space-y-4 overflow-y-auto rounded-2xl border border-slate-200 bg-white p-6 shadow-xl"
          >
            <fieldset disabled={actionLoading || !!pendingCreate} className="space-y-4">
              <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                <h3 className="text-lg font-bold text-slate-900">New calendar event</h3>
                <button
                  type="button"
                  aria-label="Close"
                  onClick={() => setShowCreateModal(false)}
                  className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
                >
                  <X className="h-5 w-5" aria-hidden="true" />
                </button>
              </div>

              <Field label="Title" htmlFor="create-event-title" required>
                <Input
                  id="create-event-title"
                  required
                  value={formData.title}
                  onChange={(e) => setFormData({ ...formData, title: e.target.value })}
                  placeholder="e.g. Kul Puja BS 2083"
                />
              </Field>

              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                <Field label="Event Type" htmlFor="create-event-type" required>
                  <Select
                    id="create-event-type"
                    aria-label="Event type"
                    value={formData.eventType}
                    onChange={(e) => setFormData({ ...formData, eventType: e.target.value })}
                  >
                    <option value="KUL_PUJA">Kul Puja</option>
                    <option value="SHRADDHA">Shraddha</option>
                    <option value="GENERAL_EVENT">Gathering</option>
                  </Select>
                </Field>

                <Field label="Audience Scope" htmlFor="create-event-scope" required>
                  <Select
                    id="create-event-scope"
                    value={formData.audienceScope}
                    onChange={(e) =>
                      setFormData({
                        ...formData,
                        audienceScope: e.target.value as EventAudienceScope,
                      })
                    }
                  >
                    <option value={EventAudienceScope.COMMUNITY}>Community</option>
                    <option value={EventAudienceScope.BRANCH}>Branch</option>
                    <option value={EventAudienceScope.FAMILY}>Family</option>
                    <option value={EventAudienceScope.PUBLIC}>Public</option>
                    <option value={EventAudienceScope.PRIVATE}>Private</option>
                  </Select>
                </Field>
              </div>

              {formData.audienceScope === EventAudienceScope.BRANCH && (
                <Field label="Branch" htmlFor="create-event-branch" required>
                  <Select
                    id="create-event-branch"
                    required
                    value={formData.branchId}
                    onChange={(e) => setFormData({ ...formData, branchId: e.target.value })}
                  >
                    <option value="">Select branch</option>
                    {branches.map((b) => (
                      <option key={b.id} value={b.id}>
                        {b.nameEnglish || b.nameNepali}
                      </option>
                    ))}
                  </Select>
                </Field>
              )}

              <Field label={label('dateMode')} htmlFor="create-event-datemode">
                <Select
                  id="create-event-datemode"
                  aria-label={label('dateMode')}
                  value={dateMode}
                  onChange={(e) => setDateMode(e.target.value as 'BS' | 'AD')}
                >
                  <option value="BS">{label('bs')}</option>
                  <option value="AD">{label('ad')}</option>
                </Select>
              </Field>

              {dateMode === 'AD' && (
                <div className="space-y-2">
                  <Field
                    label={`${label('time')} · Nepal UTC+05:45`}
                    htmlFor="create-event-starts-at"
                    required
                  >
                    <Input
                      id="create-event-starts-at"
                      aria-label={`${label('time')} · Nepal UTC+05:45`}
                      type="datetime-local"
                      required
                      value={startsAt}
                      onChange={(e) => setStartsAt(e.target.value)}
                    />
                  </Field>
                  <label className="flex items-center gap-2 text-sm text-slate-700">
                    <input
                      type="checkbox"
                      checked={reminder}
                      onChange={(e) => setReminder(e.target.checked)}
                    />
                    <span>{label('oneHour')}</span>
                  </label>
                  <p className="text-xs text-slate-500">{label('schedulingNote')}</p>
                </div>
              )}

              <div hidden={dateMode !== 'BS'}>
                <Field
                  label="Solar Date (BS, optional for Tithi events)"
                  htmlFor="create-event-solar-bs"
                >
                  <Input
                    id="create-event-solar-bs"
                    value={formData.solarDate}
                    onChange={(e) => setFormData({ ...formData, solarDate: e.target.value })}
                    placeholder="2083-08-15 (leave blank for Tithi only)"
                  />
                </Field>
              </div>

              <div
                style={{ display: dateMode === 'BS' ? 'grid' : 'none' }}
                className="grid grid-cols-2 gap-2 rounded-lg border border-slate-100 bg-slate-50 p-3 text-xs sm:grid-cols-4"
              >
                <Field label="Year (BS)" htmlFor="tithi-year-bs">
                  <Input
                    id="tithi-year-bs"
                    type="number"
                    min={2000}
                    max={2090}
                    value={formData.tithiYearBs}
                    onChange={(e) =>
                      setFormData({ ...formData, tithiYearBs: Number(e.target.value) })
                    }
                    className="p-2 text-xs"
                  />
                </Field>
                <Field label="Month (1–12)" htmlFor="tithi-month-bs">
                  <Select
                    id="tithi-month-bs"
                    value={formData.tithiMonthBs}
                    onChange={(e) =>
                      setFormData({ ...formData, tithiMonthBs: Number(e.target.value) })
                    }
                    className="p-2 text-xs"
                  >
                    {Array.from({ length: 12 }, (_, i) => (
                      <option key={i + 1} value={i + 1}>
                        {i + 1} · {formatBsMonth(i + 1)}
                      </option>
                    ))}
                  </Select>
                </Field>
                <Field label="Paksha" htmlFor="tithi-paksha">
                  <Select
                    id="tithi-paksha"
                    value={formData.tithiPaksha}
                    onChange={(e) => setFormData({ ...formData, tithiPaksha: e.target.value })}
                    className="p-2 text-xs"
                  >
                    <option value="SHUKLA">Shukla</option>
                    <option value="KRISHNA">Krishna</option>
                  </Select>
                </Field>
                <Field label="Tithi (1–15)" htmlFor="tithi-number">
                  <Input
                    id="tithi-number"
                    type="number"
                    min={1}
                    max={15}
                    value={formData.tithiNumber}
                    onChange={(e) =>
                      setFormData({ ...formData, tithiNumber: Number(e.target.value) })
                    }
                    className="p-2 text-xs"
                  />
                </Field>
              </div>

              {accessToken && (
                <GenealogyAudience
                  token={accessToken}
                  branches={branches}
                  onChange={(value, enabled) => {
                    setSelection(value);
                    setDerivedEnabled(enabled);
                    setDerivedPreview(null);
                  }}
                />
              )}

              {!derivedEnabled && (
                <fieldset className="space-y-2 rounded-lg border border-slate-200 p-3">
                  <legend className="px-1 text-sm font-medium text-slate-800">
                    {label('invitees')}
                  </legend>
                  <Field label={label('search')} htmlFor="calendar-invitee-search">
                    <Input
                      id="calendar-invitee-search"
                      aria-label={label('search')}
                      value={search}
                      onChange={(e) => setSearch(e.target.value)}
                    />
                  </Field>
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={actionLoading || search.trim().length < 2}
                    onClick={() => void searchMembers()}
                  >
                    {label('search')}
                  </Button>
                  <div className="space-y-1">
                    {candidates.map((member) => (
                      <label key={member.userId} className="flex items-center gap-2 text-sm">
                        <input
                          type="checkbox"
                          checked={invitees.includes(member.userId)}
                          onChange={(e) => {
                            setInvitees((ids) =>
                              e.target.checked
                                ? [...ids, member.userId]
                                : ids.filter((id) => id !== member.userId),
                            );
                            setPreviewKey(null);
                          }}
                        />
                        <span>{member.name}</span>
                      </label>
                    ))}
                  </div>
                  <p role="status" className="text-xs text-slate-600">
                    {label('count')}: {invitees.length}
                  </p>
                </fieldset>
              )}

              {derivedPreview && (
                <section
                  aria-label="Genealogy recipient preview"
                  className="space-y-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
                >
                  <p role="status" className="font-medium">
                    Recipient accounts: {derivedPreview.recipientCount}
                  </p>
                  <p className="text-xs text-slate-600">
                    Expires: {new Date(derivedPreview.expiresAt).toLocaleString()}
                  </p>
                  <Button size="sm" variant="outline" onClick={() => setDerivedPreview(null)}>
                    Preview again
                  </Button>
                  {derivedPreview.recipients.map((r) => (
                    <p key={r.userId} className="text-xs text-slate-700">
                      {r.name}
                    </p>
                  ))}
                </section>
              )}
            </fieldset>

            {pendingCreate && (
              <Alert variant="warning">
                Recover the pending creation before starting another event.
              </Alert>
            )}

            <div className="flex flex-wrap justify-end gap-2 border-t border-slate-100 pt-3">
              {pendingCreate && (
                <Button
                  size="sm"
                  variant="outline"
                  disabled={actionLoading}
                  onClick={() => void resolvePendingCreate()}
                >
                  Recover or close pending creation
                </Button>
              )}
              <Button
                size="sm"
                variant="ghost"
                onClick={() => setShowCreateModal(false)}
                disabled={actionLoading}
              >
                Cancel
              </Button>
              <Button
                size="sm"
                variant="primary"
                type="submit"
                disabled={
                  actionLoading ||
                  !!(pendingCreate && !pendingCreate.payload) ||
                  (!pendingCreate &&
                    derivedEnabled &&
                    (!selection || derivedPreview?.recipientCount === 0))
                }
              >
                {pendingCreate
                  ? 'Retry creation'
                  : derivedEnabled
                  ? derivedPreview
                    ? label('confirm')
                    : label('preview')
                  : invitees.length
                  ? previewKey ===
                    JSON.stringify({
                      ids: invitees,
                      scope: formData.audienceScope,
                      branch: formData.branchId,
                    })
                    ? label('confirm')
                    : label('preview')
                  : 'Save'}
              </Button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
