'use client';

import { FormEvent, useCallback, useEffect, useRef, useState } from 'react';
import { Megaphone, Plus, RefreshCw } from 'lucide-react';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { useAsk } from '../../components/confirm';
import { isRefusal, plainError } from '../../lib/plain-error';
import { formatDateTimeNepal, formatEnumLabel } from '../../lib/format';
import { branchDisplayLabel } from '../../lib/family-admin';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../components/ui';
import { apiFetch } from '../../lib/session';

const BASE = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
type Scope = 'ALL' | 'BRANCH' | 'GENERATION' | 'DEFINED';
type Notice = {
  id: string;
  title: string;
  body?: string;
  scope: Scope;
  branchId: string | null;
  generation: number | null;
  createdAt: string;
};
type Branch = { id: string; nameEnglish?: string; nameNepali?: string; code: string };
type EligibleMember = { id: string; label: string };
/** The server's list length: a full answer may have older notices behind it. */
const PAGE = 50;

export default function BroadcastsPage() {
  const { accessToken, isLoading, user } = useAuth();
  const [notices, setNotices] = useState<Notice[]>([]);
  const [selected, setSelected] = useState<Notice | null>(null);
  const [branches, setBranches] = useState<Branch[]>([]);
  const [branchIds, setBranchIds] = useState<string[]>([]);
  const [loadingList, setLoadingList] = useState(true);
  const [composeOpen, setComposeOpen] = useState(false);

  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [scope, setScope] = useState<Scope>('BRANCH');
  const [branchId, setBranchId] = useState('');
  const [generation, setGeneration] = useState('');
  const [memberQuery, setMemberQuery] = useState('');
  const [results, setResults] = useState<EligibleMember[]>([]);
  const [selectedMembers, setSelectedMembers] = useState<EligibleMember[]>([]);
  /** A count, with the choice of receivers it was counted for. */
  const [counted, setCounted] = useState<{ key: string; count: number } | null>(null);
  /** Sends that got no answer: the same text and receivers go again under the same number. */
  const [unanswered, setUnanswered] = useState<{ key: string; id: string }[]>([]);
  const [sending, setSending] = useState(false);
  const [more, setMore] = useState(false);
  const ask = useAsk();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [status, setStatus] = useState('');
  const globalAdmin = !!user?.roles.some((r) => r === Role.SUPER_ADMIN || r === Role.CENTRAL_ADMIN);
  const canSend = globalAdmin || !!user?.roles.includes(Role.BRANCH_ADMIN);

  const request = useCallback(
    async (path: string, method = 'GET', data?: unknown) => {
      const res = await apiFetch(`${BASE}${path}`, {
        method,
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        ...(data === undefined ? {} : { body: JSON.stringify(data) }),
      });
      const result = await res.json().catch((e: unknown) => {
        if (res.ok) throw e;
        return {};
      });
      if (!res.ok) {
        throw Object.assign(new Error(result.message || 'The server could not do that. Please try again.'), {
          status: res.status,
        });
      }
      return result;
    },
    [accessToken],
  );

  const refresh = useCallback(async () => {
    if (!accessToken || isLoading) return;
    setLoadingList(true);
    try {
      const [all, profile, options] = await Promise.all([
        request('/notifications/broadcasts'),
        request('/profile/me'),
        request('/genealogy/branches'),
      ]);
      setNotices(all);
      setMore(all.length === PAGE);
      setBranches(options);
      const permitted: string[] =
        profile.roleAssignments
          ?.filter(
            (r: { role: Role; branchId: string | null }) => r.role === Role.BRANCH_ADMIN && r.branchId,
          )
          .map((r: { branchId: string }) => r.branchId) || [];
      setBranchIds(permitted);
      setBranchId(
        (previous) =>
          previous ||
          (profile.roles?.some((role: Role) => role === Role.SUPER_ADMIN || role === Role.CENTRAL_ADMIN)
            ? ''
            : permitted[0] || ''),
      );
      setError('');
    } catch (e) {
      setError(plainError(e));
    } finally {
      setLoadingList(false);
    }
  }, [accessToken, isLoading, request]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const audience = () => ({
    scope,
    ...(scope === 'ALL' ? {} : { branchId: branchId || undefined }),
    ...(scope === 'GENERATION' ? { generation: Number(generation) } : {}),
    ...(scope === 'DEFINED' ? { targetUserIds: selectedMembers.map((item) => item.id) } : {}),
  });

  const receiversKey = JSON.stringify(audience());
  const receivers = useRef(receiversKey);
  receivers.current = receiversKey;
  const preview = counted?.key === receiversKey ? counted.count : null;
  const noticeKey = JSON.stringify({ ...audience(), title, body });
  const sameAsUnanswered = unanswered.find((item) => item.key === noticeKey);
  const changedSinceUnanswered = unanswered.length > 0 && !sameAsUnanswered;

  async function searchMembers() {
    const asked = receivers.current;
    const branch = branchId;
    setBusy(true);
    setError('');
    try {
      const qs = new URLSearchParams({ query: memberQuery, ...(branch ? { branchId: branch } : {}) });
      const found = await request(`/notifications/broadcasts/eligible-members?${qs}`);
      // Members found for a branch that is no longer chosen are not offered.
      if (receivers.current === asked) setResults(found);
    } catch (e) {
      if (receivers.current === asked) setError(plainError(e));
    } finally {
      setBusy(false);
    }
  }

  async function previewAudience() {
    const asked = receivers.current;
    setBusy(true);
    setError('');
    try {
      const result = await request('/notifications/broadcasts/preview', 'POST', audience());
      // A late answer for another choice of receivers is thrown away.
      if (receivers.current === asked) setCounted({ key: asked, count: result.recipientCount });
    } catch (e) {
      if (receivers.current === asked) setError(plainError(e));
    } finally {
      setBusy(false);
    }
  }

  async function send(e: FormEvent) {
    e.preventDefault();
    if (sending || !preview) return;
    if (changedSinceUnanswered) {
      const answer = await ask({
        title: 'Send a changed notice?',
        message:
          'We do not know whether your earlier notice went out. If it did, members will get both. Check the list of notices first.',
        confirmLabel: 'Send this one too',
      });
      if (answer === null) return;
    }
    const id = sameAsUnanswered?.id ?? crypto.randomUUID();
    const payload = { ...audience(), requestId: id, title, body };
    const key = noticeKey;
    setBusy(true);
    setSending(true);
    setError('');
    setStatus('');
    try {
      let result;
      try {
        result = await request('/notifications/broadcasts', 'POST', payload);
      } catch (e) {
        if (!isRefusal(e)) {
          setUnanswered((old) => [...old.filter((item) => item.key !== key), { key, id }]);
          setError(
            'We did not get an answer, so we cannot tell whether the notice went out. Your text is kept. Sending it again without changes will not send it twice.',
          );
        } else {
          setError(`Not sent: ${plainError(e)}`);
        }
        return;
      }
      setStatus(
        `Notice recorded for ${result.recipientCount} members${
          result.alreadySent ? ' (previous request)' : ''
        }. Delivery is queued.`,
      );
      setTitle('');
      setBody('');
      setCounted(null);
      setUnanswered([]);
      setSelectedMembers([]);
      setResults([]);
      setComposeOpen(false);
      setSending(false);
      await refresh();
    } finally {
      setSending(false);
      setBusy(false);
    }
  }

  async function loadOlder() {
    const last = notices[notices.length - 1];
    if (!last) return;
    setBusy(true);
    setError('');
    try {
      const older: Notice[] = await request(`/notifications/broadcasts?before=${last.id}`);
      setNotices((old) => [...old, ...older.filter((n) => !old.some((o) => o.id === n.id))]);
      setMore(older.length === PAGE);
    } catch (e) {
      setError(`Older notices could not be loaded. ${plainError(e)}`);
    } finally {
      setBusy(false);
    }
  }

  async function open(id: string) {
    setBusy(true);
    setError('');
    try {
      setSelected(await request(`/notifications/broadcasts/${id}`));
    } catch (e) {
      setError(plainError(e));
    } finally {
      setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading notices">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-48 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">Sign in to view official notices.</Alert>
      </PageContainer>
    );
  }

  const available = globalAdmin ? branches : branches.filter((b) => branchIds.includes(b.id));
  const isComposeDirty = Boolean(title.trim() || body.trim() || selectedMembers.length > 0);

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Community"
        title="Notices"
        description="Read sent and received notices, or send a notice to a verified audience."
        actions={
          <>
            <Button variant="outline" size="sm" onClick={() => void refresh()} disabled={busy}>
              <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
              Refresh
            </Button>
            {canSend && (
              <Button variant="primary" size="sm" onClick={() => setComposeOpen(true)}>
                <Plus className="h-4 w-4" aria-hidden="true" />
                Send a notice
              </Button>
            )}
          </>
        }
      />

      {error && (
        <ErrorState
          title="Notices request failed"
          message={error}
          onRetry={() => void refresh()}
        />
      )}
      {status && <Alert variant="success">{status}</Alert>}

      {loadingList ? (
        <div className="space-y-3" aria-label="Loading notice list">
          <Skeleton className="h-16 w-full rounded-xl" />
          <Skeleton className="h-16 w-full rounded-xl" />
          <Skeleton className="h-16 w-full rounded-xl" />
        </div>
      ) : notices.length === 0 ? (
        <EmptyState
          icon={Megaphone}
          title="No notices yet"
          description="Notices sent to your branches or membership will appear here."
        />
      ) : (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[minmax(0,380px)_minmax(0,1fr)]">
          <Card className="overflow-hidden">
            <CardHeader className="py-3">
              <CardTitle className="text-sm">
                Sent and received ({more ? `newest ${notices.length} shown` : notices.length})
              </CardTitle>
            </CardHeader>
            <ul aria-label="Official notices" className="divide-y divide-slate-100">
              {notices.map((n) => {
                const isSelected = selected?.id === n.id;
                return (
                  <li key={n.id}>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => void open(n.id)}
                      className={`block w-full px-4 py-3.5 text-left transition-colors ${
                        isSelected ? 'bg-maroon-50/80 ring-1 ring-inset ring-maroon-200' : 'hover:bg-slate-50'
                      }`}
                    >
                      <div className="flex flex-wrap items-start justify-between gap-2">
                        <span className="min-w-0 break-words text-sm font-semibold text-slate-900">{n.title}</span>
                        <Badge variant="neutral">{formatEnumLabel(n.scope)}</Badge>
                      </div>
                      <p className="mt-1 text-xs text-slate-500">
                        {formatDateTimeNepal(n.createdAt)}
                      </p>
                    </button>
                  </li>
                );
              })}
            </ul>
            {more && (
              <div className="border-t border-slate-100 p-3">
                <Button
                  variant="outline"
                  size="sm"
                  className="w-full sm:min-h-[44px]"
                  disabled={busy}
                  onClick={() => void loadOlder()}
                >
                  Load older notices
                </Button>
              </div>
            )}
          </Card>

          <div>
            {selected ? (
              <Card>
                <CardHeader>
                  <div className="flex flex-wrap items-center gap-2">
                    <CardTitle className="break-words">{selected.title}</CardTitle>
                    <Badge variant="maroon">{formatEnumLabel(selected.scope)}</Badge>
                  </div>
                  <p className="mt-1 text-xs text-slate-500">
                    {formatDateTimeNepal(selected.createdAt)}
                    {selected.generation ? ` · Generation ${selected.generation}` : ''}
                  </p>
                </CardHeader>
                <CardContent>
                  <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-slate-800">
                    {selected.body}
                  </p>
                </CardContent>
              </Card>
            ) : (
              <EmptyState
                icon={Megaphone}
                title="Select a notice to read"
                description="Choose a notice from the list to view its full message and audience scope."
              />
            )}
          </div>
        </div>
      )}

      {/* Compose Notice Side Panel */}
      <Dialog
        open={composeOpen}
        onClose={() => setComposeOpen(false)}
        title="Send a notice"
        description="Choose an audience, preview the eligible recipient count, and send."
        variant="drawer"
        size="lg"
        isDirty={isComposeDirty}
      >
        <form onSubmit={(e) => void send(e)} className="space-y-4">
          {error && <Alert variant="error">{error}</Alert>}
          {changedSinceUnanswered && !sending && (
            <Alert variant="warning">
              We do not know whether your earlier notice went out. This one is different, so sending it may give
              members both. Check the list of notices first.
            </Alert>
          )}
          {/* What is being sent cannot be changed until the server has answered. */}
          <fieldset disabled={sending} className="m-0 min-w-0 space-y-4 border-0 p-0">

          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Audience" htmlFor="notice-audience">
              <Select
                id="notice-audience"
                value={scope}
                onChange={(e) => {
                  setScope(e.target.value as Scope);
                  setResults([]);
                  setSelectedMembers([]);
                }}
              >
                {globalAdmin && <option value="ALL">All verified members</option>}
                <option value="BRANCH">Branch</option>
                <option value="GENERATION">Generation</option>
                <option value="DEFINED">Selected members</option>
              </Select>
            </Field>
            {scope !== 'ALL' && (
              <Field label="Branch" htmlFor="notice-branch">
                <Select
                  id="notice-branch"
                  value={branchId}
                  onChange={(e) => {
                    setBranchId(e.target.value);
                    setResults([]);
                    setSelectedMembers([]);
                  }}
                  required={!globalAdmin || scope === 'BRANCH'}
                >
                  {globalAdmin && (scope === 'GENERATION' || scope === 'DEFINED') && (
                    <option value="">All branches</option>
                  )}
                  {available.map((b) => (
                    <option key={b.id} value={b.id}>
                      {branchDisplayLabel(b)}
                    </option>
                  ))}
                </Select>
              </Field>
            )}
          </div>

          {scope === 'GENERATION' && (
            <Field label="Generation" htmlFor="notice-generation" required>
              <Input
                id="notice-generation"
                type="number"
                min="1"
                max="100"
                required
                value={generation}
                onChange={(e) => {
                  setGeneration(e.target.value);
                }}
                className="w-32"
              />
            </Field>
          )}

          {scope === 'DEFINED' && (
            <fieldset className="space-y-3 rounded-xl bg-[#FAF8F5] p-4">
              <legend className="px-1 text-sm font-semibold text-slate-900">
                Choose verified members
              </legend>
              <p className="text-xs text-slate-600">
                Search by the final 3–4 digits of a phone number. Full numbers and private person
                details are not displayed.
              </p>
              <div className="flex flex-wrap items-end gap-2">
                <Field label="Phone ending" htmlFor="notice-phone-ending">
                  <Input
                    id="notice-phone-ending"
                    inputMode="numeric"
                    pattern="[0-9]{3,4}"
                    maxLength={4}
                    value={memberQuery}
                    onChange={(e) => setMemberQuery(e.target.value)}
                    className="w-32 font-mono"
                  />
                </Field>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy || !/^\d{3,4}$/.test(memberQuery) || (!globalAdmin && !branchId)}
                  onClick={() => void searchMembers()}
                >
                  Find members
                </Button>
              </div>
              <ul aria-label="Matching members" className="space-y-1 text-sm">
                {results.map((item) => (
                  <li key={item.id}>
                    <button
                      type="button"
                      disabled={
                        busy ||
                        selectedMembers.some((entry) => entry.id === item.id) ||
                        selectedMembers.length >= 100
                      }
                      onClick={() => {
                        setSelectedMembers((old) => [...old, item]);
                      }}
                      className="inline-flex min-h-[44px] items-center break-words text-left text-maroon-700 underline disabled:opacity-50 sm:min-h-0"
                    >
                      Add {item.label}
                    </button>
                  </li>
                ))}
              </ul>
              <ul aria-label="Selected members" className="space-y-1 text-sm">
                {selectedMembers.map((item) => (
                  <li key={item.id} className="flex flex-wrap items-center gap-2">
                    <span className="min-w-0 break-words">
                      {item.label}
                    </span>
                    <button
                      type="button"
                      disabled={busy}
                      className="inline-flex min-h-[44px] items-center text-xs font-medium text-red-700 underline sm:min-h-0"
                      onClick={() => {
                        setSelectedMembers((old) => old.filter((entry) => entry.id !== item.id));
                      }}
                    >
                      Remove
                    </button>
                  </li>
                ))}
              </ul>
            </fieldset>
          )}

          <Field label="Title" htmlFor="notice-title" required>
            <Input
              id="notice-title"
              required
              maxLength={180}
              value={title}
              onChange={(e) => {
                setTitle(e.target.value);
              }}
            />
          </Field>
          <Field label="Notice" htmlFor="notice-body" required>
            <Textarea
              id="notice-body"
              required
              maxLength={4000}
              value={body}
              onChange={(e) => {
                setBody(e.target.value);
              }}
              className="min-h-32"
            />
          </Field>

          <div className="rounded-xl bg-[#FAF8F5] p-3">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="text-sm text-slate-700">
                {preview !== null ? (
                  <span role="status" className="font-semibold text-slate-900">
                    {preview} currently eligible recipients
                  </span>
                ) : (
                  <span>Preview recipients before sending.</span>
                )}
              </div>
              <Button
                size="sm"
                variant="outline"
                disabled={
                  busy ||
                  (scope === 'DEFINED' && !selectedMembers.length) ||
                  (scope === 'BRANCH' && !branchId)
                }
                onClick={() => void previewAudience()}
              >
                Preview recipients
              </Button>
            </div>
            <p className="mt-1.5 text-xs text-slate-500">
              Recipient eligibility is checked again when sending and when a member reads a notice.
            </p>
          </div>

          </fieldset>

          <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
            <Button size="sm" variant="outline" onClick={() => setComposeOpen(false)}>
              Cancel
            </Button>
            <Button
              size="sm"
              variant="primary"
              type="submit"
              disabled={busy || preview === null || preview === 0}
            >
              Send notice
            </Button>
          </div>
        </form>
      </Dialog>
    </PageContainer>
  );
}
