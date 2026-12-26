'use client';

import Link from 'next/link';
import { FormEvent, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { BookOpen, Plus, RefreshCw } from 'lucide-react';
import { RuleType } from '@kashyap/contracts';
import { useAuth } from '../../../context/auth-context';
import { ApiClient } from '../../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel } from '../../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  IdWithCopy,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../../components/ui';

type Proposal = {
  id: string;
  ruleType: RuleType;
  pathCode: string;
  nepaliTerm: string;
  englishTerm: string;
  descriptionNepali?: string;
  proposedByUserId: string;
  rationale: string;
  status: 'PROPOSED' | 'REVIEWED' | 'APPROVED' | 'REJECTED';
  reviewerUserId?: string;
  reviewerNotes?: string;
  seniorAuthorityUserId?: string;
  authorityComments?: string;
  createdAt: string;
  reviewedAt?: string;
  approvedAt?: string;
};
type ProposalPage = { items: Proposal[]; nextBefore: string | null };
type DecisionEvent = {
  sequence: string;
  action: string;
  actorId: string;
  fromStatus: string | null;
  toStatus: string;
  reason: string;
  createdAt: string;
};

const uuid = (v: unknown): v is string =>
  typeof v === 'string' &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const statuses = ['PROPOSED', 'REVIEWED', 'APPROVED', 'REJECTED'];
const bounded = (v: unknown, max: number): v is string =>
  typeof v === 'string' && v.length > 0 && v.length <= max;
const timestamp = (v: unknown) =>
  typeof v === 'string' && v.length <= 40 && Number.isFinite(Date.parse(v));

function proposalValid(value: unknown): value is Proposal {
  if (!value || typeof value !== 'object') return false;
  const p = value as Proposal;
  return (
    uuid(p.id) &&
    Object.values(RuleType).includes(p.ruleType) &&
    statuses.includes(p.status) &&
    bounded(p.pathCode, 200) &&
    bounded(p.nepaliTerm, 500) &&
    bounded(p.englishTerm, 500) &&
    bounded(p.rationale, 4000) &&
    uuid(p.proposedByUserId) &&
    timestamp(p.createdAt) &&
    (p.descriptionNepali === undefined || bounded(p.descriptionNepali, 4000)) &&
    (p.reviewerUserId === undefined || uuid(p.reviewerUserId)) &&
    (p.seniorAuthorityUserId === undefined || uuid(p.seniorAuthorityUserId)) &&
    (p.reviewerNotes === undefined || bounded(p.reviewerNotes, 4000)) &&
    (p.authorityComments === undefined || bounded(p.authorityComments, 4000)) &&
    (p.reviewedAt === undefined || timestamp(p.reviewedAt)) &&
    (p.approvedAt === undefined || timestamp(p.approvedAt))
  );
}
function pageValid(value: unknown): value is ProposalPage {
  if (!value || typeof value !== 'object') return false;
  const p = value as ProposalPage;
  return (
    Array.isArray(p.items) &&
    p.items.length <= 100 &&
    p.items.every(proposalValid) &&
    new Set(p.items.map((item) => item.id)).size === p.items.length &&
    (p.nextBefore === null || uuid(p.nextBefore))
  );
}
function historyValid(value: unknown): value is DecisionEvent[] {
  return (
    Array.isArray(value) &&
    value.length <= 10 &&
    value.every(
      (event) =>
        event &&
        typeof event === 'object' &&
        typeof event.sequence === 'string' &&
        /^[1-9][0-9]{0,19}$/.test(event.sequence) &&
        ['PROPOSED', 'REVIEWED', 'DECIDED'].includes(event.action) &&
        uuid(event.actorId) &&
        (event.fromStatus === null || statuses.includes(event.fromStatus)) &&
        statuses.includes(event.toStatus) &&
        bounded(event.reason, 4000) &&
        timestamp(event.createdAt),
    ) &&
    new Set(value.map((event) => event.sequence)).size === value.length
  );
}

const empty = {
  ruleType: RuleType.NATA_SAINO,
  pathCode: '',
  nepaliTerm: '',
  englishTerm: '',
  descriptionNepali: '',
  rationale: '',
};
const unavailable =
  'Action unconfirmed. Reload current proposals and check before another action.';

export default function RuleProposalsPage() {
  const { accessToken, user, isLoading } = useAuth();
  const scope = JSON.stringify([accessToken, user, isLoading]);
  const currentScope = useRef(scope);
  currentScope.current = scope;
  const version = useRef(0);
  const operation = useRef<object | null>(null);
  const [loadedScope, setLoadedScope] = useState('');
  const [catalog, setCatalog] = useState<ProposalPage>({ items: [], nextBefore: null });
  const [selected, setSelected] = useState<Proposal | null>(null);
  const [history, setHistory] = useState<DecisionEvent[]>([]);
  const [createOpen, setCreateOpen] = useState(false);
  const [form, setForm] = useState(empty);
  const [notes, setNotes] = useState('');
  const [busy, setBusy] = useState(false);
  const [unconfirmed, setUnconfirmed] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const authenticated = !!accessToken && !!user?.id && !isLoading;
  const current = () => currentScope.current === scope && authenticated;
  const valid = (stamp: number, work: object) =>
    current() && version.current === stamp && operation.current === work;

  useLayoutEffect(() => {
    currentScope.current = scope;
    version.current++;
    operation.current = null;
    setLoadedScope('');
    setCatalog({ items: [], nextBefore: null });
    setSelected(null);
    setHistory([]);
    setCreateOpen(false);
    setForm(empty);
    setNotes('');
    setBusy(false);
    setUnconfirmed(false);
    setError('');
    setMessage('');
    return () => {
      currentScope.current = '';
      version.current++;
      operation.current = null;
    };
  }, [scope]);

  function clearPrivate() {
    setLoadedScope('');
    setCatalog({ items: [], nextBefore: null });
    setSelected(null);
    setHistory([]);
    setNotes('');
  }

  async function read(id?: string, before?: string) {
    if (!current() || operation.current || !accessToken) return;
    const work = {};
    operation.current = work;
    const stamp = ++version.current;
    setBusy(true);
    setError('');
    setMessage('');
    setSelected(null);
    setHistory([]);
    setNotes('');
    clearPrivate();
    try {
      const [page, result] = await Promise.all([
        ApiClient.culturalRuleProposals<ProposalPage>(
          before ? `?before=${encodeURIComponent(before)}` : '',
          accessToken,
        ),
        id
          ? Promise.all([
              ApiClient.culturalRuleProposals<Proposal>(`/${encodeURIComponent(id)}`, accessToken),
              ApiClient.culturalRuleProposals<DecisionEvent[]>(
                `/${encodeURIComponent(id)}/history`,
                accessToken,
              ),
            ])
          : Promise.resolve(null),
      ]);
      if (!valid(stamp, work)) return;
      if (
        !pageValid(page) ||
        (result && (!proposalValid(result[0]) || result[0].id !== id || !historyValid(result[1])))
      ) {
        throw new Error('Invalid private response');
      }
      setCatalog(page);
      setLoadedScope(scope);
      setSelected(result?.[0] ?? null);
      setHistory(result?.[1] ?? []);
      setUnconfirmed(false);
    } catch {
      if (valid(stamp, work)) {
        clearPrivate();
        setUnconfirmed(true);
        setError(unavailable);
      }
    } finally {
      if (valid(stamp, work)) {
        operation.current = null;
        setBusy(false);
      }
    }
  }

  useEffect(() => {
    if (authenticated) void read();
  }, [scope]); // eslint-disable-line react-hooks/exhaustive-deps

  async function mutate(kind: 'PROPOSE' | 'ENDORSE' | 'DECLINE' | 'APPROVE' | 'REJECT') {
    if (
      !current() ||
      !accessToken ||
      !user?.id ||
      operation.current ||
      unconfirmed ||
      loadedScope !== scope
    ) {
      return;
    }
    const detail = selected;
    const note = notes.trim();
    if (kind !== 'PROPOSE' && (!detail || !note || note.length > 4000)) return;
    if (
      (kind === 'ENDORSE' || kind === 'DECLINE') &&
      (detail?.status !== 'PROPOSED' || detail.proposedByUserId === user.id)
    ) {
      return;
    }
    if (
      (kind === 'APPROVE' || kind === 'REJECT') &&
      (detail?.status !== 'REVIEWED' ||
        [detail.proposedByUserId, detail.reviewerUserId].includes(user.id))
    ) {
      return;
    }
    const draft = { ...form };
    if (
      kind === 'PROPOSE' &&
      (!draft.pathCode.trim() ||
        !draft.nepaliTerm.trim() ||
        !draft.englishTerm.trim() ||
        !draft.rationale.trim())
    ) {
      return;
    }
    const work = {};
    operation.current = work;
    const stamp = ++version.current;
    setBusy(true);
    setError('');
    setMessage('');
    setSelected(null);
    setHistory([]);
    try {
      const result =
        kind === 'PROPOSE'
          ? await ApiClient.culturalRuleProposals<Proposal>('', accessToken, 'POST', {
              ruleType: draft.ruleType,
              pathCode: draft.pathCode.trim(),
              nepaliTerm: draft.nepaliTerm.trim(),
              englishTerm: draft.englishTerm.trim(),
              ...(draft.descriptionNepali.trim()
                ? { descriptionNepali: draft.descriptionNepali.trim() }
                : {}),
              proposedByUserId: user.id,
              rationale: draft.rationale.trim(),
            })
          : await ApiClient.culturalRuleProposals<Proposal>(
              kind === 'ENDORSE' || kind === 'DECLINE' ? '/review' : '/decide',
              accessToken,
              'POST',
              kind === 'ENDORSE' || kind === 'DECLINE'
                ? {
                    ruleId: detail!.id,
                    reviewerUserId: user.id,
                    reviewerNotes: note,
                    isEndorsed: kind === 'ENDORSE',
                  }
                : {
                    ruleId: detail!.id,
                    seniorAuthorityUserId: user.id,
                    authorityComments: note,
                    decision: kind === 'APPROVE' ? 'APPROVED' : 'REJECTED',
                  },
            );
      if (!valid(stamp, work)) return;
      if (!proposalValid(result) || (kind !== 'PROPOSE' && result.id !== detail!.id)) {
        throw new Error('Unconfirmed result');
      }
      const [page, fresh, events] = await Promise.all([
        ApiClient.culturalRuleProposals<ProposalPage>('', accessToken),
        ApiClient.culturalRuleProposals<Proposal>(
          `/${encodeURIComponent(result.id)}`,
          accessToken,
        ),
        ApiClient.culturalRuleProposals<DecisionEvent[]>(
          `/${encodeURIComponent(result.id)}/history`,
          accessToken,
        ),
      ]);
      if (!valid(stamp, work)) return;
      if (
        !pageValid(page) ||
        !proposalValid(fresh) ||
        fresh.id !== result.id ||
        !historyValid(events)
      ) {
        throw new Error('Invalid private response');
      }
      setCatalog(page);
      setLoadedScope(scope);
      setSelected(fresh);
      setHistory(events);
      setNotes('');
      if (kind === 'PROPOSE') {
        setForm(empty);
        setCreateOpen(false);
      }
      setMessage('Proposal record reloaded. Rules have not been activated.');
    } catch {
      if (valid(stamp, work)) {
        clearPrivate();
        setUnconfirmed(true);
        setError(unavailable);
      }
    } finally {
      if (valid(stamp, work)) {
        operation.current = null;
        setBusy(false);
      }
    }
  }

  function propose(event: FormEvent) {
    event.preventDefault();
    void mutate('PROPOSE');
  }

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading rule proposals">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-40 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!authenticated) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login" className="font-medium underline">
            Sign in
          </Link>{' '}
          to view cultural rule proposals.
        </Alert>
      </PageContainer>
    );
  }

  const ready = loadedScope === scope && !busy && !unconfirmed;
  const detail = loadedScope === scope ? selected : null;
  const canRequestReview =
    ready && detail?.status === 'PROPOSED' && detail.proposedByUserId !== user!.id;
  const canRequestDecision =
    ready &&
    detail?.status === 'REVIEWED' &&
    ![detail.proposedByUserId, detail.reviewerUserId].includes(user!.id);

  const field = (
    key: 'pathCode' | 'nepaliTerm' | 'englishTerm' | 'descriptionNepali' | 'rationale',
    fieldLabel: string,
    maximum: number,
    required = true,
    nepali = false,
  ) => (
    <Field key={key} label={fieldLabel} htmlFor={`proposal-${key}`} required={required}>
      <Textarea
        id={`proposal-${key}`}
        lang={nepali ? 'ne' : undefined}
        rows={key === 'rationale' || key === 'descriptionNepali' ? 3 : 1}
        disabled={!ready}
        maxLength={maximum}
        required={required}
        value={form[key]}
        onChange={(event) => {
          if (current()) setForm({ ...form, [key]: event.target.value });
        }}
      />
    </Field>
  );

  const isCreateDirty = Boolean(
    form.pathCode.trim() || form.nepaliTerm.trim() || form.englishTerm.trim() || form.rationale.trim(),
  );

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Culture"
        title="Cultural rule proposals"
        description="Private proposal and decision records only. Approval does not activate rules or change approval gates."
        actions={
          <>
            <Link
              href="/cultural"
              className="inline-flex min-h-[44px] items-center rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 sm:min-h-[34px] sm:text-xs"
            >
              Back to culture
            </Link>
            <Button size="sm" variant="outline" disabled={busy} onClick={() => void read()}>
              <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
              Reload
            </Button>
            <Button size="sm" variant="primary" disabled={!ready} onClick={() => setCreateOpen(true)}>
              <Plus className="h-4 w-4" aria-hidden="true" />
              New proposal
            </Button>
          </>
        }
      />

      <Alert variant="info">
        Review and final decisions require a current explicit cultural authority assignment and a
        fresh authenticator-verified session. Super Admin alone grants no cultural authority.{' '}
        <Link href="/mfa" className="font-medium underline">
          Authenticator verification
        </Link>
        .
      </Alert>

      {error && (
        <ErrorState
          title="Could not confirm proposal action"
          message={error}
          onRetry={() => void read()}
        />
      )}
      {message && <Alert variant="success">{message}</Alert>}

      {busy && loadedScope !== scope ? (
        <div className="space-y-3" aria-label="Loading proposals">
          <Skeleton className="h-20 w-full rounded-xl" />
          <Skeleton className="h-20 w-full rounded-xl" />
        </div>
      ) : loadedScope === scope && catalog.items.length === 0 ? (
        <EmptyState
          icon={BookOpen}
          title="No accessible proposals"
          description="Proposed cultural rules and decision records available to your account will appear here."
        />
      ) : (
        <div className="space-y-3">
          {loadedScope === scope &&
            catalog.items.map((proposal) => (
              <Card key={proposal.id}>
                <CardContent>
                  <article className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                    <div className="min-w-0 space-y-1">
                      <div className="flex flex-wrap items-center gap-2">
                        <h2 className="break-words font-semibold text-slate-900">
                          <span lang="ne">{proposal.nepaliTerm}</span> · {proposal.englishTerm}
                        </h2>
                        <Badge variant={proposal.status === 'APPROVED' ? 'success' : 'neutral'}>
                          {formatEnumLabel(proposal.status)}
                        </Badge>
                      </div>
                      <p className="break-all text-xs text-slate-600">
                        {formatEnumLabel(proposal.ruleType)} · {proposal.pathCode} ·{' '}
                        {formatDateTimeNepal(proposal.createdAt)}
                      </p>
                    </div>
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={busy}
                      onClick={() => void read(proposal.id)}
                      className="shrink-0"
                    >
                      Details and history
                    </Button>
                  </article>
                </CardContent>
              </Card>
            ))}
          {loadedScope === scope && catalog.nextBefore && (
            <Button
              size="sm"
              variant="outline"
              disabled={busy}
              onClick={() => void read(undefined, catalog.nextBefore!)}
            >
              Older proposals
            </Button>
          )}
        </div>
      )}

      {/* New Proposal Side Panel */}
      <Dialog
        open={createOpen}
        onClose={() => setCreateOpen(false)}
        title="New rule proposal"
        description="Proposed by your current signed-in account. Approval does not activate rules."
        variant="drawer"
        size="lg"
        isDirty={isCreateDirty}
      >
        <form aria-label="New rule proposal" onSubmit={propose} className="space-y-4">
          <Field label="Rule type" htmlFor="proposal-rule-type">
            <Select
              id="proposal-rule-type"
              disabled={!ready}
              value={form.ruleType}
              onChange={(event) => {
                if (
                  current() &&
                  Object.values(RuleType).includes(event.target.value as RuleType)
                ) {
                  setForm({ ...form, ruleType: event.target.value as RuleType });
                }
              }}
            >
              {Object.values(RuleType).map((type) => (
                <option key={type} value={type}>
                  {formatEnumLabel(type)}
                </option>
              ))}
            </Select>
          </Field>
          {field('pathCode', 'Path code', 200)}
          {field('nepaliTerm', 'Nepali term', 500, true, true)}
          {field('englishTerm', 'English term', 500)}
          {field('descriptionNepali', 'Nepali description', 4000, false, true)}
          {field('rationale', 'Rationale and source', 4000)}
          <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
            <Button variant="outline" size="sm" onClick={() => setCreateOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" size="sm" type="submit" disabled={!ready}>
              Record proposal
            </Button>
          </div>
        </form>
      </Dialog>

      {/* Proposal Details Side Panel */}
      <Dialog
        open={Boolean(detail)}
        onClose={() => setSelected(null)}
        title={detail ? `${detail.nepaliTerm} · ${detail.englishTerm}` : 'Proposal details'}
        description={detail ? `${formatEnumLabel(detail.ruleType)} · ${detail.pathCode}` : undefined}
        variant="drawer"
        size="lg"
        isDirty={Boolean(notes.trim())}
      >
        {detail && (
          <section aria-label="Selected rule proposal" className="space-y-4 text-sm">
            <div className="flex flex-wrap items-center gap-2">
              <Badge variant={detail.status === 'APPROVED' ? 'success' : 'neutral'}>
                {formatEnumLabel(detail.status)}
              </Badge>
              <IdWithCopy id={detail.id} label="Proposal ID" />
            </div>
            {detail.descriptionNepali && (
              <p lang="ne" className="whitespace-pre-wrap break-words text-slate-800">
                {detail.descriptionNepali}
              </p>
            )}
            <div className="rounded-lg bg-slate-50 p-3">
              <p className="text-xs font-medium text-slate-500">Rationale and source</p>
              <p className="mt-1 whitespace-pre-wrap break-words text-slate-800">
                {detail.rationale}
              </p>
            </div>
            <div className="flex flex-col gap-1 text-xs text-slate-500">
              <span>Submitted {formatDateTimeNepal(detail.createdAt)}</span>
              <IdWithCopy id={detail.proposedByUserId} label="Proposer" />
              {detail.reviewerUserId && (
                <IdWithCopy id={detail.reviewerUserId} label="Reviewer" />
              )}
              {detail.seniorAuthorityUserId && (
                <IdWithCopy id={detail.seniorAuthorityUserId} label="Final authority" />
              )}
            </div>
            {detail.reviewerNotes && (
              <p className="whitespace-pre-wrap break-words text-xs text-slate-600">
                Review note ({formatDateTimeNepal(detail.reviewedAt)}): {detail.reviewerNotes}
              </p>
            )}
            {detail.authorityComments && (
              <p className="whitespace-pre-wrap break-words text-xs text-slate-600">
                Final decision ({formatDateTimeNepal(detail.approvedAt)}):{' '}
                {detail.authorityComments}
              </p>
            )}

            <section
              aria-label="Proposal decision history"
              className="space-y-2 border-t border-slate-200 pt-4"
            >
              <h3 className="text-sm font-semibold text-slate-900">Decision history</h3>
              {history.map((event) => (
                <p key={event.sequence} className="whitespace-pre-wrap break-words text-xs text-slate-700">
                  #{event.sequence} · {formatEnumLabel(event.action)} ·{' '}
                  {event.fromStatus ? formatEnumLabel(event.fromStatus) : 'New'} →{' '}
                  {formatEnumLabel(event.toStatus)} · {formatDateTimeNepal(event.createdAt)} ·{' '}
                  {event.reason}
                </p>
              ))}
            </section>

            {(canRequestReview || canRequestDecision) && (
              <div className="space-y-3 border-t border-slate-200 pt-4">
                <p className="text-xs text-slate-600">
                  These requests succeed only after server checks of assigned duty and session.
                </p>
                <Field label="Decision notes" htmlFor="proposal-decision-notes">
                  <Textarea
                    id="proposal-decision-notes"
                    maxLength={4000}
                    value={notes}
                    onChange={(event) => {
                      if (current()) setNotes(event.target.value);
                    }}
                  />
                </Field>
                <div className="flex flex-wrap gap-2">
                  {canRequestReview && (
                    <>
                      <Button
                        size="sm"
                        variant="primary"
                        disabled={!notes.trim() || busy}
                        onClick={() => void mutate('ENDORSE')}
                      >
                        Request review endorsement
                      </Button>
                      <Button
                        size="sm"
                        variant="danger"
                        disabled={!notes.trim() || busy}
                        onClick={() => void mutate('DECLINE')}
                      >
                        Request review rejection
                      </Button>
                    </>
                  )}
                  {canRequestDecision && (
                    <>
                      <Button
                        size="sm"
                        variant="primary"
                        disabled={!notes.trim() || busy}
                        onClick={() => void mutate('APPROVE')}
                      >
                        Request final approval
                      </Button>
                      <Button
                        size="sm"
                        variant="danger"
                        disabled={!notes.trim() || busy}
                        onClick={() => void mutate('REJECT')}
                      >
                        Request final rejection
                      </Button>
                    </>
                  )}
                </div>
              </div>
            )}
          </section>
        )}
      </Dialog>
    </PageContainer>
  );
}
