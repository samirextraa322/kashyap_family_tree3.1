'use client';

import React, { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { Users } from 'lucide-react';
import { MemberDetailDto, MemberPageDto, MemberSummaryDto, Role } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { formatDateOnly } from '../../lib/format';
import { useAsk } from '../../components/confirm';
import { useReveal } from '../../components/useReveal';
import { isRefusal } from '../../lib/plain-error';
import { ROLE_LABELS, BRANCH_ROLES, roleLabel } from '../../lib/role-labels';
import {
  Alert, Badge, Button, Card, CardContent, CardHeader, CardTitle, EmptyState, ErrorState, Field,
  Input, PageContainer, PageHeader, Select, Skeleton,
} from '../../components/ui';

type Branch = { id: string; nameEnglish: string };

const STATUS = { ACTIVE: 'Active', SUSPENDED: 'Suspended', CLOSED: 'Closed' } as const;
const shownName = (member: MemberSummaryDto) => member.name || member.email || member.phone || 'Name not given';
const plainError = (error: unknown) =>
  error instanceof ApiError && error.status < 500 ? error.message : 'That did not work. Please try again.';

export default function MembersPage() {
  const { accessToken, user, hasRole, isLoading } = useAuth();
  const ask = useAsk();
  const allowed = hasRole(Role.SUPER_ADMIN);

  const [search, setSearch] = useState('');
  const [query, setQuery] = useState('');
  const [page, setPage] = useState(1);
  const [result, setResult] = useState<MemberPageDto | null>(null);
  const [loadError, setLoadError] = useState('');
  const [selected, setSelected] = useState<string | null>(null);
  const [member, setMember] = useState<MemberDetailDto | null>(null);
  const [branches, setBranches] = useState<Branch[]>([]);
  const [newRole, setNewRole] = useState<Role | ''>('');
  const [newBranch, setNewBranch] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);
  const detailsRef = useReveal(member?.id);
  const messageRef = useReveal(message?.text);

  // Guards against late responses when switching searches, pages, or selected members.
  const mountedRef = useRef(true);
  const listSeqRef = useRef(0);
  const detailSeqRef = useRef(0);
  const selectedRef = useRef<string | null>(null);
  selectedRef.current = selected;

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      listSeqRef.current += 1;
      detailSeqRef.current += 1;
    };
  }, []);

  const load = useCallback(async () => {
    if (!accessToken || !allowed) return;
    const seq = ++listSeqRef.current;
    const isCurrent = () => mountedRef.current && listSeqRef.current === seq;
    setLoadError('');
    try {
      const params = new URLSearchParams({ page: String(page), ...(query ? { q: query } : {}) });
      const data = await ApiClient.json<MemberPageDto>(`/admin/members?${params}`, accessToken);
      if (!isCurrent()) return;
      if (!data || !Array.isArray(data.items)) {
        setResult(null);
        setLoadError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setResult(data);
    } catch (error) {
      if (!isCurrent()) return;
      setResult(null);
      setLoadError(plainError(error));
    }
  }, [accessToken, allowed, page, query]);

  useEffect(() => {
    void load();
    return () => {
      listSeqRef.current += 1;
    };
  }, [load]);

  useEffect(() => {
    if (allowed) ApiClient.listBranches().then(setBranches).catch(() => setBranches([]));
  }, [allowed]);

  async function open(id: string) {
    if (!accessToken || busy) return;
    const seq = ++detailSeqRef.current;
    const isCurrent = () => mountedRef.current && detailSeqRef.current === seq;
    setSelected(id);
    setMember(null);
    setMessage(null);
    setNewRole('');
    setNewBranch('');
    try {
      const data = await ApiClient.json<MemberDetailDto>(`/admin/members/${id}`, accessToken);
      if (!isCurrent()) return;
      setMember(data);
    } catch (error) {
      if (!isCurrent()) return;
      setMessage({ type: 'error', text: plainError(error) });
    }
  }

  async function change(path: string, body: unknown, done: string) {
    if (!accessToken || !member) return;
    const targetId = member.id;
    const seq = detailSeqRef.current;
    const isCurrent = () =>
      mountedRef.current && detailSeqRef.current === seq && selectedRef.current === targetId;
    setBusy(true);
    setMessage(null);
    const reread = async () => {
      try {
        const updated = await ApiClient.json<MemberDetailDto>(`/admin/members/${targetId}`, accessToken);
        if (isCurrent()) setMember(updated);
        return true;
      } catch {
        return false;
      }
    };
    try {
      await ApiClient.json(path, accessToken, 'POST', body);
      const fresh = await reread();
      if (isCurrent()) {
        setMessage({ type: 'success', text: fresh ? done : `${done} The details below are old: open the account again.` });
      }
      await load();
    } catch (error) {
      if (isRefusal(error)) {
        if (isCurrent()) setMessage({ type: 'error', text: plainError(error) });
      } else {
        const fresh = await reread();
        if (isCurrent()) {
          setMessage({
            type: 'error',
            text: 'We did not get an answer, so we cannot tell whether this was done. '
              + (fresh ? 'Check the account below before pressing again.' : 'Open the account again before pressing again.'),
          });
        }
        await load();
      }
    } finally {
      if (mountedRef.current) setBusy(false);
    }
  }

  async function giveRole() {
    if (!member || !newRole) return;
    const branch = BRANCH_ROLES.includes(newRole) ? branches.find((b) => b.id === newBranch)?.nameEnglish : undefined;
    const answer = await ask({
      title: `Give ${roleLabel(newRole)}${branch ? ` for ${branch}` : ''} to ${shownName(member)}?`,
      message: `${newRole === Role.SUPER_ADMIN ? 'A Super Admin can see and change everything, including other people’s accounts. ' : ''}You can remove it again here. The app does not send them a message about this.`,
      confirmLabel: 'Give role',
    });
    if (answer === null) return;
    await change('/auth/roles/assign',
      { userId: member.id, role: newRole, ...(BRANCH_ROLES.includes(newRole) ? { branchId: newBranch } : {}) },
      'Role given.');
    setNewRole('');
  }

  async function removeRole(role: Role, branchId: string | null, branch: string | null) {
    if (!member) return;
    const answer = await ask({
      title: `Remove ${roleLabel(role)}${branch ? ` for ${branch}` : ''} from ${shownName(member)}?`,
      message: 'You can give it back here. The app does not send them a message about this.',
      confirmLabel: 'Remove role',
      danger: true,
    });
    if (answer === null) return;
    await change('/auth/roles/revoke', { userId: member.id, role, ...(branchId ? { branchId } : {}) }, 'Role removed.');
  }

  async function setSuspended(suspend: boolean) {
    if (!member) return;
    const reason = await ask({
      title: suspend ? `Suspend ${shownName(member)}?` : `Restore ${shownName(member)}?`,
      message: suspend
        ? 'They are signed out everywhere at once and cannot sign in until restored. Their family records stay. They may be shown the reason you write here.'
        : 'They will be able to sign in again.',
      confirmLabel: suspend ? 'Suspend account' : 'Restore account',
      danger: suspend,
      reason: { label: 'Reason', minLength: 5 },
    });
    if (reason === null) return;
    await change(`/admin/members/${member.id}/${suspend ? 'suspend' : 'restore'}`, { reason },
      suspend ? 'Account suspended and signed out everywhere.' : 'Account restored.');
  }

  if (isLoading) return <PageContainer><Skeleton className="h-64 w-full" /></PageContainer>;
  if (!allowed) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Members" />
        <Alert variant="info">Only a Super Admin can see the members list.</Alert>
      </PageContainer>
    );
  }

  const pages = result ? Math.max(1, Math.ceil(result.total / result.pageSize)) : 1;
  const own = member?.id === user?.id;

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Members"
        description="Everyone who has an account. Email and phone are partly hidden."
      />
      <form
        className="flex flex-wrap items-end gap-2"
        onSubmit={(event) => {
          event.preventDefault();
          setPage(1);
          setQuery(search.trim());
        }}
      >
        <Field label="Search by name, email or phone" htmlFor="member-search" className="min-w-0 flex-1 basis-60">
          <Input id="member-search" value={search} maxLength={100} onChange={(e) => setSearch(e.target.value)} />
        </Field>
        <Button type="submit" variant="primary">Search</Button>
      </form>

      {loadError && <ErrorState title="Members could not load" message={loadError} onRetry={() => void load()} />}

      {result && result.items.length === 0 ? (
        <EmptyState icon={Users} title="No accounts found" description="Try a shorter part of the name, email or phone." />
      ) : result ? (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-[360px_minmax(0,1fr)]">
          <Card className="overflow-hidden">
            <CardHeader className="py-3">
              <CardTitle className="text-sm">{result.total} accounts</CardTitle>
            </CardHeader>
            <div className="divide-y divide-slate-100">
              {result.items.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  disabled={busy}
                  aria-current={selected === item.id ? 'true' : undefined}
                  onClick={() => void open(item.id)}
                  className={`block w-full p-4 text-left disabled:cursor-not-allowed disabled:opacity-60 ${selected === item.id ? 'bg-maroon-50/80' : 'hover:bg-slate-50'}`}
                >
                  <span className="flex items-start justify-between gap-2">
                    <span className="min-w-0 break-words text-sm font-semibold text-slate-900">{shownName(item)}</span>
                    {item.status !== 'ACTIVE' && <Badge variant="danger">{STATUS[item.status]}</Badge>}
                  </span>
                  <span className="mt-1 block break-all text-xs text-slate-600">
                    {[item.email, item.phone].filter((value) => value && value !== shownName(item)).join(' · ')}
                  </span>
                  <span className="mt-1 block text-xs text-slate-500">
                    {item.roles.map((r) => roleLabel(r.role)).join(', ') || 'No role'}
                  </span>
                </button>
              ))}
            </div>
            {pages > 1 && (
              <div className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-200 p-3 text-xs">
                <Button size="sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</Button>
                <span>Page {page} of {pages}</span>
                <Button size="sm" disabled={page >= pages} onClick={() => setPage(page + 1)}>Next</Button>
              </div>
            )}
          </Card>

          <div ref={detailsRef} className="min-w-0 scroll-mt-20 space-y-3">
            {message && (
              <div ref={messageRef} className="scroll-mt-20">
                <Alert variant={message.type}>{message.text}</Alert>
              </div>
            )}
            {!member ? (
              <EmptyState icon={Users} title="Select an account" description="Choose a member to see details." />
            ) : (
              <Card>
                <CardHeader>
                  <CardTitle>{shownName(member)}</CardTitle>
                </CardHeader>
                <CardContent className="space-y-5 text-sm">
                  <dl className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                    <Fact label="Email or phone">{[member.email, member.phone].filter(Boolean).join(' · ') || 'None'}</Fact>
                    <Fact label="Status">
                      {STATUS[member.status]}
                      {member.suspensionReason ? `: ${member.suspensionReason}` : ''}
                    </Fact>
                    <Fact label="Family record">
                      {member.personId ? (
                        <Link className="underline" href={`/people/${member.personId}`}>
                          {member.personName || 'Open record'}
                        </Link>
                      ) : 'Not linked to anyone yet'}
                    </Fact>
                    <Fact label="Last seen">{member.lastSeenAt ? formatDateOnly(member.lastSeenAt) : 'Never'}</Fact>
                    <Fact label="Joined">{formatDateOnly(member.joinedAt)}</Fact>
                    <Fact label="Signed-in devices">{member.signedInDevices}</Fact>
                  </dl>

                  <section className="space-y-2">
                    <h3 className="font-semibold text-slate-900">Roles</h3>
                    <ul className="space-y-1">
                      {member.roles.map((r) => (
                        <li key={`${r.role}-${r.branchId}`} className="flex flex-wrap items-center justify-between gap-2">
                          <span>{roleLabel(r.role)}{r.branchName ? ` (${r.branchName})` : ''}</span>
                          {!own && ROLE_LABELS[r.role] && (
                            <Button size="sm" disabled={busy} onClick={() => void removeRole(r.role, r.branchId, r.branchName)}>
                              Remove
                            </Button>
                          )}
                        </li>
                      ))}
                    </ul>
                    {own ? (
                      <p className="text-slate-600">You cannot change your own roles or suspend yourself.</p>
                    ) : (
                      <div className="flex flex-wrap items-end gap-2">
                        <Field label="Add a role" htmlFor="member-role" className="w-full sm:w-auto">
                          <Select id="member-role" value={newRole} onChange={(e) => setNewRole(e.target.value as Role | '')}>
                            <option value="">Choose a role</option>
                            {Object.entries(ROLE_LABELS).map(([role, label]) => (
                              <option key={role} value={role}>{label}</option>
                            ))}
                          </Select>
                        </Field>
                        {newRole && BRANCH_ROLES.includes(newRole) && (
                          <Field label="For which branch" htmlFor="member-branch" className="w-full sm:w-auto">
                            <Select id="member-branch" value={newBranch} onChange={(e) => setNewBranch(e.target.value)}>
                              <option value="">Choose a branch</option>
                              {branches.map((b) => <option key={b.id} value={b.id}>{b.nameEnglish}</option>)}
                            </Select>
                          </Field>
                        )}
                        <Button
                          disabled={busy || !newRole || (BRANCH_ROLES.includes(newRole) && !newBranch)}
                          onClick={() => void giveRole()}
                        >
                          Give role
                        </Button>
                      </div>
                    )}
                  </section>

                  <section className="space-y-2">
                    <h3 className="font-semibold text-slate-900">If they cannot get in</h3>
                    <p className="text-slate-600">
                      Nobody here can see or set a password. Ask them to sign in with a code sent to their
                      email or phone; once in, they can set a new password.
                    </p>
                    {!own && member.status !== 'CLOSED' && (
                      <Button
                        variant={member.status === 'SUSPENDED' ? 'primary' : 'danger'}
                        disabled={busy}
                        onClick={() => void setSuspended(member.status !== 'SUSPENDED')}
                      >
                        {member.status === 'SUSPENDED' ? 'Restore account' : 'Suspend account'}
                      </Button>
                    )}
                  </section>
                </CardContent>
              </Card>
            )}
          </div>
        </div>
      ) : !loadError ? (
        <Skeleton className="h-80 w-full rounded-xl" />
      ) : null}
    </PageContainer>
  );
}

function Fact({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div>
      <dt className="text-xs font-medium text-slate-500">{label}</dt>
      <dd className="mt-0.5 break-words text-slate-900">{children}</dd>
    </div>
  );
}
