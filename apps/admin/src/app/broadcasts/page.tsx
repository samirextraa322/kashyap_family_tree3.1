'use client';

import { FormEvent, useCallback, useEffect, useState } from 'react';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  Field,
  Input,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../components/ui';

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

export default function BroadcastsPage() {
  const { accessToken, isLoading, user } = useAuth();
  const [notices, setNotices] = useState<Notice[]>([]);
  const [selected, setSelected] = useState<Notice | null>(null);
  const [branches, setBranches] = useState<Branch[]>([]);
  const [branchIds, setBranchIds] = useState<string[]>([]);
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [scope, setScope] = useState<Scope>('BRANCH');
  const [branchId, setBranchId] = useState('');
  const [generation, setGeneration] = useState('');
  const [memberQuery, setMemberQuery] = useState('');
  const [results, setResults] = useState<EligibleMember[]>([]);
  const [selectedMembers, setSelectedMembers] = useState<EligibleMember[]>([]);
  const [preview, setPreview] = useState<number | null>(null);
  const [requestId, setRequestId] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [status, setStatus] = useState('');
  const globalAdmin = !!user?.roles.some((r) => r === Role.SUPER_ADMIN || r === Role.CENTRAL_ADMIN);
  const canSend = globalAdmin || !!user?.roles.includes(Role.BRANCH_ADMIN);

  const request = useCallback(
    async (path: string, method = 'GET', data?: unknown) => {
      const res = await fetch(`${BASE}${path}`, {
        method,
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        ...(data === undefined ? {} : { body: JSON.stringify(data) }),
      });
      const result = await res.json();
      if (!res.ok) throw new Error(result.message || `Request failed (${res.status})`);
      return result;
    },
    [accessToken],
  );

  const refresh = useCallback(async () => {
    if (!accessToken || isLoading) return;
    try {
      const [all, profile, options] = await Promise.all([
        request('/notifications/broadcasts'),
        request('/profile/me'),
        request('/genealogy/branches'),
      ]);
      setNotices(all);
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
      setError((e as Error).message);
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

  async function searchMembers() {
    setBusy(true);
    setError('');
    try {
      const qs = new URLSearchParams({ query: memberQuery, ...(branchId ? { branchId } : {}) });
      setResults(await request(`/notifications/broadcasts/eligible-members?${qs}`));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function previewAudience() {
    setBusy(true);
    setError('');
    try {
      const result = await request('/notifications/broadcasts/preview', 'POST', audience());
      setPreview(result.recipientCount);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function send(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      const id = requestId || crypto.randomUUID();
      setRequestId(id);
      const result = await request('/notifications/broadcasts', 'POST', {
        ...audience(),
        requestId: id,
        title,
        body,
      });
      setStatus(
        `Notice recorded for ${result.recipientCount} members${
          result.alreadySent ? ' (previous request)' : ''
        }. Delivery is queued.`,
      );
      setTitle('');
      setBody('');
      setPreview(null);
      setRequestId('');
      setSelectedMembers([]);
      setResults([]);
      await refresh();
    } catch (e) {
      setError((e as Error).message);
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
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-3xl space-y-4">
        <Skeleton className="h-8 w-56" />
        <Skeleton className="h-48 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return <Alert variant="info">Sign in to view official notices.</Alert>;
  }

  const available = globalAdmin ? branches : branches.filter((b) => branchIds.includes(b.id));

  return (
    <section className="max-w-3xl space-y-6">
      <PageHeader
        eyebrow="Community"
        title="Official notices"
        description="Send and review governed notices for verified member audiences."
      />

      {error && <Alert variant="error">{error}</Alert>}
      {status && <Alert variant="success">{status}</Alert>}

      {canSend && (
        <Card>
          <CardHeader>
            <CardTitle>Send a governed notice</CardTitle>
          </CardHeader>
          <CardContent>
            <form onSubmit={(e) => void send(e)} className="space-y-4">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <Field label="Audience" htmlFor="notice-audience">
                  <Select
                    id="notice-audience"
                    value={scope}
                    onChange={(e) => {
                      setScope(e.target.value as Scope);
                      setPreview(null);
                      setRequestId('');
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
                        setPreview(null);
                        setRequestId('');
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
                          {b.nameEnglish || b.nameNepali || b.code}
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
                      setPreview(null);
                      setRequestId('');
                    }}
                    className="w-32"
                  />
                </Field>
              )}

              {scope === 'DEFINED' && (
                <fieldset className="space-y-3 rounded-lg border border-slate-200 p-4">
                  <legend className="px-1 text-sm font-semibold text-slate-900">
                    Choose verified members
                  </legend>
                  <p className="text-xs text-slate-600">
                    Search by the final 3–4 digits of a phone number. Full numbers and private
                    person details are not displayed.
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
                            setPreview(null);
                            setRequestId('');
                          }}
                          className="text-maroon-700 underline disabled:opacity-50"
                        >
                          Add {item.label} ({item.id.slice(0, 8)})
                        </button>
                      </li>
                    ))}
                  </ul>
                  <ul aria-label="Selected members" className="space-y-1 text-sm">
                    {selectedMembers.map((item) => (
                      <li key={item.id} className="flex items-center gap-2">
                        <span>
                          {item.label} ({item.id.slice(0, 8)})
                        </span>
                        <button
                          type="button"
                          disabled={busy}
                          className="text-xs font-medium text-red-700 underline"
                          onClick={() => {
                            setSelectedMembers((old) => old.filter((entry) => entry.id !== item.id));
                            setPreview(null);
                            setRequestId('');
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
                    setPreview(null);
                    setRequestId('');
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
                    setPreview(null);
                    setRequestId('');
                  }}
                  className="min-h-32"
                />
              </Field>
              <div className="flex flex-wrap items-center gap-3">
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
                <Button
                  size="sm"
                  variant="primary"
                  type="submit"
                  disabled={busy || preview === null || preview === 0}
                >
                  Send notice
                </Button>
                {preview !== null && (
                  <span role="status" className="text-sm font-medium text-slate-700">
                    {preview} currently eligible recipients
                  </span>
                )}
              </div>
              <p className="text-xs text-slate-600">
                Recipient eligibility is checked again when sending and when a member reads a
                notice.
              </p>
            </form>
          </CardContent>
        </Card>
      )}

      <div className="space-y-3">
        <h2 className="text-base font-semibold text-slate-900">Received notices</h2>
        <ul aria-label="Official notices" className="space-y-2">
          {notices.map((n) => (
            <li key={n.id}>
              <button
                type="button"
                disabled={busy}
                onClick={() => void open(n.id)}
                className="w-full rounded-xl border border-slate-200 bg-white px-4 py-3 text-left text-sm font-medium text-slate-900 shadow-sm hover:border-maroon-400"
              >
                {n.title}{' '}
                <span className="font-normal text-slate-500">
                  · {new Date(n.createdAt).toLocaleString()}
                </span>
              </button>
            </li>
          ))}
        </ul>
        {notices.length === 0 && (
          <EmptyState title="No notices available for your current membership." />
        )}
      </div>

      {selected && (
        <Card>
          <CardHeader>
            <CardTitle>{selected.title}</CardTitle>
          </CardHeader>
          <CardContent>
            <p className="whitespace-pre-wrap text-sm text-slate-800">{selected.body}</p>
          </CardContent>
        </Card>
      )}
    </section>
  );
}
