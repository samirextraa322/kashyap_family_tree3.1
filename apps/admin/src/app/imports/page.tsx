'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import {
  GenealogyImportBatch,
  GenealogyImportDetail,
  GenealogyImportRun,
  Role,
} from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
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
  Skeleton,
  Textarea,
} from '../../components/ui';

type Page = { items: GenealogyImportBatch[]; nextAfter: string | null };
type Runs = { items: GenealogyImportRun[]; nextBefore: number | null };

const issueCodes: Record<string, string> = {
  PARENT_CYCLE: 'Parent cycle',
  SELF_PARENT: 'Self-parent',
  DANGLING_PERSON_REFERENCE: 'Person reference missing',
  CONSENT_REVIEW_REQUIRED: 'Consent review required',
  VERIFICATION_REQUIRED: 'Verification required',
  TARGET_NAME_DUPLICATE_CANDIDATE: 'Matching target name needs review',
  SOURCE_NAME_DUPLICATE_CANDIDATE: 'Matching source name',
  TARGET_INELIGIBLE: 'Target ineligible',
  TARGET_NOT_FOUND: 'Target missing',
};

export default function ImportsPage() {
  const { accessToken, user, isLoading } = useAuth();
  const tokenRef = useRef(accessToken);
  const epoch = useRef(0);
  tokenRef.current = accessToken;
  const permitted = !!user?.roles.includes(Role.SUPER_ADMIN);
  const valid = (token: string, e: number) => tokenRef.current === token && epoch.current === e;
  const [catalog, setCatalog] = useState<Page>({ items: [], nextAfter: null });
  const [detail, setDetail] = useState<GenealogyImportDetail | null>(null);
  const [runs, setRuns] = useState<Runs>({ items: [], nextBefore: null });
  const [source, setSource] = useState('');
  const [reason, setReason] = useState('');
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const requestKey = useRef<string | null>(null);

  useEffect(() => {
    const e = ++epoch.current;
    setCatalog({ items: [], nextAfter: null });
    setDetail(null);
    setRuns({ items: [], nextBefore: null });
    setSource('');
    setReason('');
    setConfirmed(false);
    setBusy(false);
    setError('');
    requestKey.current = null;
    if (!accessToken || !permitted) return;
    const token = accessToken;
    setBusy(true);
    ApiClient.genealogyImports<Page>('', token)
      .then((c) => {
        if (valid(token, e)) setCatalog(c);
      })
      .catch((x: unknown) => {
        if (valid(token, e)) setError(x instanceof Error ? x.message : 'Unable to load imports');
      })
      .finally(() => {
        if (valid(token, e)) setBusy(false);
      });
  }, [accessToken, permitted]);

  async function select(id: string) {
    if (!accessToken) return;
    const token = accessToken;
    const e = ++epoch.current;
    setDetail(null);
    setRuns({ items: [], nextBefore: null });
    setReason('');
    setConfirmed(false);
    requestKey.current = null;
    setError('');
    setBusy(true);
    try {
      const [d, r] = await Promise.all([
        ApiClient.genealogyImports<GenealogyImportDetail>(`/${id}`, token),
        ApiClient.genealogyImports<Runs>(`/${id}/runs`, token),
      ]);
      if (valid(token, e)) {
        setDetail(d);
        setRuns(r);
      }
    } catch (x: unknown) {
      if (valid(token, e)) {
        setError(x instanceof Error ? x.message : 'Unable to load batch');
        try {
          const r = await ApiClient.genealogyImports<Runs>(`/${id}/runs`, token);
          if (valid(token, e)) setRuns(r);
        } catch {}
      }
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function stage(event: FormEvent) {
    event.preventDefault();
    if (!accessToken) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setDetail(null);
    setRuns({ items: [], nextBefore: null });
    try {
      if (new TextEncoder().encode(source).length > 1048576) {
        throw new Error('Source exceeds 1 MiB.');
      }
      const b = await ApiClient.genealogyImports<GenealogyImportBatch>(
        '',
        token,
        'POST',
        JSON.parse(source),
      );
      const [c, d] = await Promise.all([
        ApiClient.genealogyImports<Page>('', token),
        ApiClient.genealogyImports<GenealogyImportDetail>(`/${b.id}`, token),
      ]);
      if (valid(token, e)) {
        setCatalog(c);
        setDetail(d);
        setSource('');
        setReason('');
        requestKey.current = null;
        setRuns({ items: d.runs, nextBefore: d.runs.length === 50 ? d.runs[49].sequence : null });
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(x instanceof Error ? x.message : 'Staging failed');
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function validate(event: FormEvent) {
    event.preventDefault();
    if (!detail || !accessToken) return;
    const token = accessToken;
    const e = ++epoch.current;
    setError('');
    setBusy(true);
    requestKey.current ??= crypto.randomUUID();
    try {
      await ApiClient.genealogyImports<GenealogyImportRun>(`/${detail.id}/dry-runs`, token, 'POST', {
        sourceHash: detail.sourceHash,
        requestKey: requestKey.current,
        reason,
      });
      const r = await ApiClient.genealogyImports<Runs>(`/${detail.id}/runs`, token);
      if (valid(token, e)) {
        setRuns(r);
        setReason('');
        requestKey.current = null;
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(x instanceof Error ? x.message : 'Validation failed');
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function erase() {
    if (!detail || !accessToken || !confirmed) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    try {
      await ApiClient.genealogyImports(`/${detail.id}/erase-payload`, token, 'POST', {
        sourceHash: detail.sourceHash,
        reason,
      });
      if (valid(token, e)) {
        setDetail(null);
        setSource('');
        setReason('');
        setConfirmed(false);
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(x instanceof Error ? x.message : 'Erasure failed');
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function more() {
    if (!accessToken || !catalog.nextAfter) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    try {
      const c = await ApiClient.genealogyImports<Page>(`?after=${catalog.nextAfter}`, token);
      if (valid(token, e)) {
        setCatalog((old) => ({ items: [...old.items, ...c.items], nextAfter: c.nextAfter }));
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(x instanceof Error ? x.message : 'Request failed');
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function older() {
    if (!detail || !accessToken || !runs.nextBefore) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    try {
      const r = await ApiClient.genealogyImports<Runs>(
        `/${detail.id}/runs?before=${runs.nextBefore}`,
        token,
      );
      if (valid(token, e)) {
        setRuns((old) => ({ items: [...old.items, ...r.items], nextBefore: r.nextBefore }));
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(x instanceof Error ? x.message : 'Request failed');
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-4xl space-y-4">
        <Skeleton className="h-8 w-64" />
        <Skeleton className="h-40 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return (
      <Alert variant="info">
        <Link href="/login?next=/imports" className="font-medium underline">
          Sign in
        </Link>{' '}
        to review genealogy imports.
      </Alert>
    );
  }
  if (!permitted) {
    return <Alert variant="warning">Super Admin authority required.</Alert>;
  }

  return (
    <section className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="Genealogy import review"
        description="Stage source records for validation and reconciliation. The live genealogy remains unchanged."
      />

      <Alert variant="info">
        Preserve source spelling and calendars. Exclude private contacts, addresses, and identity
        documents.
      </Alert>

      <Card>
        <CardHeader>
          <CardTitle>Stage source JSON</CardTitle>
        </CardHeader>
        <CardContent>
          <form onSubmit={stage} className="space-y-4">
            <Field label="Source JSON" htmlFor="source-json" required>
              <Textarea
                id="source-json"
                required
                disabled={busy}
                value={source}
                maxLength={1048576}
                onChange={(e) => setSource(e.target.value)}
                rows={8}
                className="font-mono text-xs"
              />
            </Field>
            <details className="rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs text-slate-700">
              <summary className="cursor-pointer font-medium text-slate-900">Source format</summary>
              <p className="mt-2">
                schemaVersion: 1; datasetKey; branchId; sourceDescription; persons; parentLinks.
                Each Person: sourceId, nameNepali, optional nameEnglish, gender, livingStatus,
                generation, sourceRef, consent, verification, visibility. Each parent link:
                sourceId, parentSourceId, childSourceId, type, sourceRef, verification. Optional
                targetPersonId reconciles an existing Person. Optional birth/death: value, calendar,
                precision.
              </p>
              <p className="mt-1">
                This controlled JSON format requires approved mapping from the complete collection
                workbook.
              </p>
            </details>
            <Button variant="primary" type="submit" disabled={busy || !source.trim()}>
              Stage source
            </Button>
          </form>
        </CardContent>
      </Card>

      <div className="space-y-2">
        {catalog.items.map((b) => (
          <button
            key={b.id}
            type="button"
            disabled={busy}
            onClick={() => void select(b.id)}
            className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-slate-200 bg-white px-4 py-3 text-left text-sm transition hover:border-maroon-400 disabled:opacity-50"
          >
            <span className="font-semibold text-slate-900">{b.datasetKey}</span>
            <span className="flex flex-wrap items-center gap-2 text-xs text-slate-600">
              <Badge variant="neutral">{b.persons} Persons</Badge>
              <Badge variant="neutral">{b.parentLinks} Links</Badge>
              <span>{b.createdAt}</span>
            </span>
          </button>
        ))}
      </div>

      {catalog.nextAfter && (
        <Button disabled={busy} onClick={() => void more()}>
          More batches
        </Button>
      )}

      {detail && (
        <Card>
          <CardHeader>
            <CardTitle>{detail.datasetKey}</CardTitle>
          </CardHeader>
          <CardContent>
            <section aria-label="Staged source" className="space-y-4 text-sm">
              <p className="text-slate-700">{detail.sourceDescription}</p>
              <p className="break-all font-mono text-xs text-slate-600">
                Source hash: {detail.sourceHash}
              </p>
              <details className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                <summary className="cursor-pointer font-medium text-slate-900">
                  Review source
                </summary>
                <pre className="mt-2 overflow-auto text-xs">{JSON.stringify(detail.payload, null, 2)}</pre>
              </details>

              <form onSubmit={validate} className="space-y-3">
                <Field
                  label="Review reason"
                  htmlFor="import-reason"
                  required
                  hint="Minimum 10 characters."
                >
                  <Textarea
                    id="import-reason"
                    required
                    minLength={10}
                    maxLength={1000}
                    disabled={busy}
                    value={reason}
                    onChange={(e) => {
                      setReason(e.target.value);
                      requestKey.current = null;
                    }}
                  />
                </Field>
                <Button variant="primary" type="submit" disabled={busy || reason.trim().length < 10}>
                  Run validation and reconciliation
                </Button>
              </form>

              <div className="space-y-3 border-t border-slate-200 pt-4">
                <label className="flex items-start gap-2 text-sm text-slate-700">
                  <input
                    type="checkbox"
                    disabled={busy}
                    checked={confirmed}
                    onChange={(e) => setConfirmed(e.target.checked)}
                    className="mt-1 rounded border-slate-300 text-maroon-700 focus:ring-maroon-600"
                  />
                  <span>Confirm permanent erasure of the source payload</span>
                </label>
                <Button
                  variant="danger"
                  disabled={busy || !confirmed || reason.trim().length < 10}
                  onClick={() => void erase()}
                >
                  Erase source payload
                </Button>
              </div>
            </section>
          </CardContent>
        </Card>
      )}

      <section aria-label="Import reports" className="space-y-3">
        <h2 className="text-base font-semibold text-slate-900">Validation history</h2>
        {runs.items.map((r) => (
          <Card key={r.id}>
            <CardContent className="space-y-2 text-sm">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <p className="font-semibold text-slate-900">
                  #{r.sequence} · {r.createdAt}
                </p>
                <Badge variant={r.report.validationPassed ? 'success' : 'warning'}>
                  {r.report.validationPassed
                    ? 'Preliminary checks passed'
                    : 'Exceptions need resolution'}
                </Badge>
              </div>
              <p className="text-slate-700">{r.reason}</p>
              <p className="text-xs text-slate-600">
                Persons: {r.report.persons}; Links: {r.report.parentLinks}; Mapped:{' '}
                {r.report.mappedTargets}; Unmapped: {r.report.unmappedPersons}
              </p>
              <p className="text-xs font-medium text-amber-800">Production promotion blocked.</p>
              {r.report.issues.length > 0 && (
                <ul className="list-disc space-y-1 pl-5 text-xs text-red-800">
                  {r.report.issues.map((i, n) => (
                    <li key={n}>
                      <span className="font-mono">{i.sourceId}</span>:{' '}
                      {issueCodes[i.code] || formatEnumLabel(i.code)}
                    </li>
                  ))}
                </ul>
              )}
              <details className="rounded-lg border border-slate-200 bg-slate-50 p-2.5 text-xs text-slate-700">
                <summary className="cursor-pointer font-medium text-slate-900">
                  Outstanding mandatory gates
                </summary>
                <ul className="mt-2 list-disc space-y-1 pl-5">
                  {r.report.gates.map((g) => (
                    <li key={g}>{g}</li>
                  ))}
                </ul>
              </details>
            </CardContent>
          </Card>
        ))}
        {detail && runs.nextBefore && (
          <Button disabled={busy} onClick={() => void older()}>
            Older reports
          </Button>
        )}
      </section>

      {busy && <Alert variant="info">Loading...</Alert>}
      {error && <Alert variant="error">{error}</Alert>}
    </section>
  );
}
