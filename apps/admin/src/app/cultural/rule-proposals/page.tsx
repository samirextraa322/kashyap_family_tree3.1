'use client';

import Link from 'next/link';
import { FormEvent, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { RuleType } from '@kashyap/contracts';
import { useAuth } from '../../../context/auth-context';
import { ApiClient } from '../../../lib/api-client';
import { formatEnumLabel } from '../../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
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
  }, [scope]);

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
      if (kind === 'PROPOSE') setForm(empty);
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
      <div className="max-w-4xl space-y-4">
        <Skeleton className="h-8 w-56" />
        <Skeleton className="h-40 w-full" />
      </div>
    );
  }
  if (!authenticated) {
    return (
      <Alert variant="info">
        <Link href="/login" className="font-medium underline">
          Sign in
        </Link>{' '}
        to view cultural rule proposals.
      </Alert>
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

  return (
    <section className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="Culture"
        title="Cultural rule proposals"
        description="Private proposal and decision records only. Approval does not activate rules or change approval gates."
        actions={
          <Link
            href="/cultural"
            className="inline-flex items-center rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
          >
            Back to culture and history
          </Link>
        }
      />

      <Alert variant="info">
        Review and final decisions require a current explicit cultural authority assignment and a
        fresh authenticator-verified session. Super Admin alone grants no cultural authority.{' '}
        <Link href="/mfa" className="font-medium underline">
          Authenticator verification
        </Link>{' '}
        · The server checks current authority on every request.
      </Alert>

      {error && <Alert variant="error">{error}</Alert>}
      {message && <Alert variant="success">{message}</Alert>}
      {busy && <Alert variant="info">Loading...</Alert>}

      <div>
        <Button size="sm" variant="outline" disabled={busy} onClick={() => void read()}>
          Reload current proposals
        </Button>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>New proposal</CardTitle>
        </CardHeader>
        <CardContent>
          <form aria-label="New rule proposal" onSubmit={propose} className="space-y-4">
            <p className="text-xs text-slate-600">Proposer: current signed-in account.</p>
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
            <Button variant="primary" type="submit" disabled={!ready}>
              Record proposal
            </Button>
          </form>
        </CardContent>
      </Card>

      <section aria-label="Private proposals" className="space-y-3">
        <h2 className="text-base font-semibold text-slate-900">Accessible proposals</h2>
        {loadedScope === scope && catalog.items.length === 0 && (
          <p className="text-sm text-slate-600">No accessible proposals.</p>
        )}
        {loadedScope === scope &&
          catalog.items.map((proposal) => (
            <Card key={proposal.id}>
              <CardContent className="space-y-2">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <h3 className="font-semibold text-slate-900">
                    <span lang="ne">{proposal.nepaliTerm}</span> · {proposal.englishTerm}
                  </h3>
                  <Badge variant={proposal.status === 'APPROVED' ? 'success' : 'neutral'}>
                    {formatEnumLabel(proposal.status)}
                  </Badge>
                </div>
                <p className="text-xs text-slate-600">
                  {formatEnumLabel(proposal.ruleType)} · {proposal.pathCode}
                </p>
                <Button size="sm" variant="outline" disabled={busy} onClick={() => void read(proposal.id)}>
                  Details and decision history
                </Button>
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
      </section>

      {detail && (
        <Card>
          <CardHeader>
            <CardTitle>Proposal details</CardTitle>
          </CardHeader>
          <CardContent>
            <section aria-label="Selected rule proposal" className="space-y-3 text-sm">
              <p className="font-mono text-xs text-slate-600">
                {detail.id} · {formatEnumLabel(detail.status)} · {formatEnumLabel(detail.ruleType)} ·{' '}
                {detail.pathCode}
              </p>
              <p className="font-semibold text-slate-900">
                <span lang="ne">{detail.nepaliTerm}</span> · {detail.englishTerm}
              </p>
              {detail.descriptionNepali && (
                <p lang="ne" className="whitespace-pre-wrap break-words text-slate-800">
                  {detail.descriptionNepali}
                </p>
              )}
              <p className="whitespace-pre-wrap break-words text-slate-700">{detail.rationale}</p>
              <p className="text-xs text-slate-500">
                Proposer: {detail.proposedByUserId} · {detail.createdAt}
              </p>
              {detail.reviewerUserId && (
                <p className="whitespace-pre-wrap break-words text-xs text-slate-600">
                  Reviewer: {detail.reviewerUserId} · {detail.reviewedAt} · {detail.reviewerNotes}
                </p>
              )}
              {detail.seniorAuthorityUserId && (
                <p className="whitespace-pre-wrap break-words text-xs text-slate-600">
                  Final decision actor: {detail.seniorAuthorityUserId} · {detail.approvedAt} ·{' '}
                  {detail.authorityComments}
                </p>
              )}
              <section
                aria-label="Proposal decision history"
                className="space-y-1 border-t border-slate-100 pt-3"
              >
                <h3 className="font-semibold text-slate-900">Decision history</h3>
                {history.map((event) => (
                  <p key={event.sequence} className="whitespace-pre-wrap break-words text-xs text-slate-700">
                    #{event.sequence} · {formatEnumLabel(event.action)} ·{' '}
                    {event.fromStatus ? formatEnumLabel(event.fromStatus) : '—'} →{' '}
                    {formatEnumLabel(event.toStatus)} · {event.actorId} · {event.createdAt} ·{' '}
                    {event.reason}
                  </p>
                ))}
              </section>
              {(canRequestReview || canRequestDecision) && (
                <div className="space-y-3 border-t border-slate-100 pt-3">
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
          </CardContent>
        </Card>
      )}
    </section>
  );
}
