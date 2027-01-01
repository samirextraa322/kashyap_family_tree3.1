'use client';

import { Fragment, useCallback, useEffect, useState } from 'react';
import { Activity, ChevronDown } from 'lucide-react';
import { AuditDeliveryPanel } from '../../components/audit-delivery-panel';
import { mayOpen } from '../../lib/nav-roles';
import { useAuth } from '../../context/auth-context';
import { formatDateTimeNepal, formatEnumLabel, formatPlainLabel } from '../../lib/format';
import {
  Badge,
  Button,
  Card,
  CardContent,
  EmptyState,
  ErrorState,
  Field,
  IdWithCopy,
  Input,
  PageContainer,
  PageHeader,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeaderCell,
  TableRow,
  TableWrapper,
  Alert,
} from '../../components/ui';
import { apiFetch } from '../../lib/session';
import { plainError } from '../../lib/plain-error';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

interface AuditRow {
  id: string;
  createdAt: string;
  action: string;
  entityType: string;
  entityId: string;
  actorId?: string | null;
  actorName?: string | null;
  actorRole?: string | null;
  currentRecordHash: string;
  metadata?: Record<string, unknown>;
}

interface IntegrityResult {
  status: string;
  verifiedRecords: number;
  legacyRecords: number;
  failure?: { reason: string };
}

const BREAKS: Record<string, string> = {
  DIGEST_MISMATCH: 'a saved record was changed after it was written',
  PREDECESSOR_MISMATCH: 'a record is missing or out of order',
};

export default function AuditPage() {
  const { accessToken, isLoading, user } = useAuth();
  const [items, setItems] = useState<AuditRow[]>([]);
  const [next, setNext] = useState<string | null>(null);
  const [error, setError] = useState<{ text: string; cursor?: string } | null>(null);
  const [checkError, setCheckError] = useState('');
  const [busy, setBusy] = useState(false);
  const [expandedId, setExpandedId] = useState<string | null>(null);
  const [integrity, setIntegrity] = useState<IntegrityResult | null>(null);
  const [action, setAction] = useState('');
  const [entity, setEntity] = useState('');
  const [from, setFrom] = useState('');
  const [to, setTo] = useState('');

  const load = useCallback(
    async (cursor?: string) => {
      if (isLoading || !accessToken || !mayOpen('/audit', user?.roles ?? [])) return;
      setBusy(true);
      setError(null);
      // A new search never leaves the rows of the last one standing under it.
      if (!cursor) {
        setItems([]);
        setNext(null);
      }
      try {
        const q = new URLSearchParams({
          // The server matches the exact action name; the list shows it in ordinary words.
          ...(action.trim() ? { action: action.trim().toLowerCase() === 'person brought back' ? 'GENEALOGY_RESTORE_PERSON' : action.trim().replace(/\s+/g, '_').toUpperCase() } : {}),
          ...(entity ? { entityId: entity } : {}),
          ...(from ? { from: new Date(from).toISOString() } : {}),
          ...(to ? { to: new Date(to).toISOString() } : {}),
          ...(cursor ? { cursor } : {}),
        });
        const r = await apiFetch(`${API}/audit?${q}`, {
          headers: { Authorization: `Bearer ${accessToken}` },
        });
        const data = await r.json().catch(() => null);
        if (!r.ok) {
          throw new Error(
            (data && typeof data === 'object' && typeof (data as { message?: unknown }).message === 'string'
              ? (data as { message: string }).message
              : null) || 'Audit history is unavailable right now. Please try again.',
          );
        }
        if (!data || typeof data !== 'object' || !Array.isArray((data as { items?: unknown }).items)) {
          throw new Error('The server sent an unexpected answer. Please try again in a moment.');
        }
        const rows = (data as { items: AuditRow[]; nextCursor?: string | null }).items;
        const nextCursor =
          typeof (data as { nextCursor?: unknown }).nextCursor === 'string'
            ? (data as { nextCursor: string }).nextCursor
            : null;
        setItems((prev) => (cursor ? [...prev, ...rows] : rows));
        setNext(nextCursor);
      } catch (e) {
        setError({ text: plainError(e), cursor });
      } finally {
        setBusy(false);
      }
    },
    [accessToken, isLoading, action, entity, from, to],
  );

  async function verify() {
    if (!accessToken || isLoading) return;
    setBusy(true);
    setCheckError('');
    setIntegrity(null);
    try {
      const r = await apiFetch(`${API}/audit/integrity`, {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      const data = await r.json().catch(() => null);
      if (!r.ok) {
        throw new Error(
          (data && typeof data === 'object' && typeof (data as { message?: unknown }).message === 'string'
            ? (data as { message: string }).message
            : null) || 'Verification is unavailable right now. Please try again.',
        );
      }
      if (!data || typeof data !== 'object' || typeof (data as { status?: unknown }).status !== 'string') {
        throw new Error('The server sent an unexpected verification answer. Please try again.');
      }
      setIntegrity(data as IntegrityResult);
    } catch (e) {
      setCheckError(plainError(e));
    } finally {
      setBusy(false);
    }
  }

  useEffect(() => {
    void load();
  }, [accessToken, isLoading]); // eslint-disable-line react-hooks/exhaustive-deps

  if (user && !mayOpen('/audit', user.roles)) {
    return (
      <PageContainer width="reading">
        <PageHeader title="Audit history" />
        <Alert variant="info">Only a Super Admin or Central Admin can see the audit history.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Operations"
        title="Audit history"
        description="Saved audit metadata. Restricted evidence and message bodies are excluded from this view."
      />

      {error && !error.cursor && (
        <ErrorState title="Could not load audit history" message={error.text} onRetry={() => void load()} />
      )}

      <AuditDeliveryPanel key={`${user?.id}:${user?.roles.join(',')}`} />

      <Card>
        <CardContent className="space-y-3">
          <div className="flex flex-wrap items-center gap-3">
            <Button
              size="sm"
              variant="outline"
              disabled={busy || isLoading || !accessToken}
              onClick={() => void verify()}
            >
              Verify audit integrity
            </Button>
            {integrity && (
              <p role="status" className="text-sm text-slate-800">
                <Badge variant={integrity.status === 'VERIFIED' ? 'success' : 'warning'}>
                  {formatEnumLabel(integrity.status)}
                </Badge>{' '}
                · {integrity.verifiedRecords} verified records · {integrity.legacyRecords}{' '}
                historical records unverified
                {integrity.failure ? ` · ${BREAKS[integrity.failure.reason] ?? 'the check found a problem'}` : ''}
              </p>
            )}
          </div>
          {checkError && <Alert variant="error">The check could not be done. {checkError}</Alert>}
          <p className="text-xs text-slate-600">
            Verification checks the stored chain. Older hashes are preserved and reported
            separately. External backups are required to detect privileged database replacement.
          </p>
        </CardContent>
      </Card>

      <Card>
        <CardContent>
          <form
            className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-5 lg:items-end"
            onSubmit={(e) => {
              e.preventDefault();
              void load();
            }}
          >
            <Field label="Action" htmlFor="audit-action">
              <Input
                id="audit-action"
                placeholder="e.g. Account suspend"
                value={action}
                onChange={(e) => setAction(e.target.value)}
              />
            </Field>
            <Field label="Record ID" htmlFor="audit-entity">
              <Input
                id="audit-entity"
                placeholder="Exact record ID"
                value={entity}
                onChange={(e) => setEntity(e.target.value)}
              />
            </Field>
            <Field label="From" htmlFor="audit-from">
              <Input
                id="audit-from"
                type="datetime-local"
                value={from}
                onChange={(e) => setFrom(e.target.value)}
              />
            </Field>
            <Field label="To" htmlFor="audit-to">
              <Input
                id="audit-to"
                type="datetime-local"
                value={to}
                onChange={(e) => setTo(e.target.value)}
              />
            </Field>
            <Button variant="primary" size="md" type="submit" disabled={busy}>
              Search audit history
            </Button>
          </form>
        </CardContent>
      </Card>

      {busy && items.length === 0 ? (
        <Card>
          <CardContent className="space-y-3" aria-label="Loading audit history">
            <Skeleton className="h-10 w-full" />
            <Skeleton className="h-12 w-full" />
            <Skeleton className="h-12 w-full" />
          </CardContent>
        </Card>
      ) : items.length === 0 ? (
        error ? null : <EmptyState
          icon={Activity}
          title="No audit records match these filters"
          description="Try clearing the action, record ID, or date filters to see recorded events."
        />
      ) : (
        <>
          {/* Mobile cards under 768px */}
          <div className="space-y-3 md:hidden" aria-label="Persisted audit records">
            {items.map((row) => {
              const expanded = expandedId === row.id;
              return (
                <Card key={row.id}>
                  <CardContent className="space-y-3 p-4 text-sm">
                    <div className="space-y-1">
                      <p className="break-words font-semibold text-slate-900">
                        {formatPlainLabel(row.action)}
                      </p>
                      <p className="text-xs text-slate-600">{formatDateTimeNepal(row.createdAt)}</p>
                    </div>
                    <dl className="grid grid-cols-1 gap-2 border-t border-slate-100 pt-2.5 text-xs">
                      <div>
                        <dt className="text-slate-500">Actor</dt>
                        <dd className="mt-0.5 break-words font-medium text-slate-900">
                          {row.actorName || (row.actorId ? 'Administrator' : 'System')} ·{' '}
                          <span className="font-normal text-slate-600">
                            {row.actorRole ? formatEnumLabel(row.actorRole) : 'System'}
                          </span>
                        </dd>
                      </div>
                      <div>
                        <dt className="text-slate-500">Record</dt>
                        <dd className="mt-0.5 flex flex-wrap items-center gap-2">
                          <span className="font-medium text-slate-800">
                            {formatEnumLabel(row.entityType)}
                          </span>
                          <IdWithCopy id={row.entityId} label="ID" />
                        </dd>
                      </div>
                    </dl>
                    <button
                      type="button"
                      aria-expanded={expanded}
                      onClick={() => setExpandedId(expanded ? null : row.id)}
                      className="inline-flex min-h-[44px] w-full items-center justify-center gap-1 rounded-full bg-[#F3F0EB] px-4 py-2 text-xs font-semibold text-[#1F1A17] hover:bg-[#E9E3DA]"
                    >
                      <span>{expanded ? 'Hide details' : 'Show details'}</span>
                      <ChevronDown
                        className={`h-3.5 w-3.5 transition-transform motion-reduce:transition-none ${
                          expanded ? 'rotate-180' : ''
                        }`}
                        aria-hidden="true"
                      />
                    </button>
                    {expanded && (
                      <div className="space-y-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs">
                        <div className="flex flex-wrap items-center gap-2">
                          <span className="text-slate-600">Event:</span>
                          <IdWithCopy id={row.id} label="Event ID" />
                        </div>
                        <div className="flex flex-wrap items-center gap-2">
                          <span className="text-slate-600">Verification code:</span>
                          <IdWithCopy id={row.currentRecordHash} label="Code" />
                        </div>
                        {row.metadata && (
                          <pre className="mt-2 max-h-48 max-w-full overflow-auto break-words text-[11px] text-slate-700">
                            {JSON.stringify(row.metadata, null, 2)}
                          </pre>
                        )}
                      </div>
                    )}
                  </CardContent>
                </Card>
              );
            })}
          </div>

          <TableWrapper className="hidden md:block">
            <Table>
              <caption className="sr-only">Persisted audit records</caption>
              <TableHead>
                <TableRow>
                  <TableHeaderCell>Time</TableHeaderCell>
                  <TableHeaderCell>Action</TableHeaderCell>
                  <TableHeaderCell>Actor</TableHeaderCell>
                  <TableHeaderCell>Record</TableHeaderCell>
                  <TableHeaderCell className="text-right">Details</TableHeaderCell>
                </TableRow>
              </TableHead>
              <TableBody>
                {items.map((row) => {
                  const expanded = expandedId === row.id;
                  return (
                    <Fragment key={row.id}>
                      <TableRow>
                        <TableCell className="whitespace-nowrap text-xs text-slate-700">
                          {formatDateTimeNepal(row.createdAt)}
                        </TableCell>
                        <TableCell className="text-sm">
                          <p className="font-medium text-slate-900">{formatPlainLabel(row.action)}</p>
                        </TableCell>
                        <TableCell className="text-xs text-slate-700">
                          <p className="font-medium text-slate-900">
                            {row.actorName || (row.actorId ? 'Administrator' : 'System')}
                          </p>
                          <p className="text-slate-500">
                            {row.actorRole ? formatEnumLabel(row.actorRole) : 'System'}
                          </p>
                        </TableCell>
                        <TableCell className="max-w-[20rem] break-all text-xs">
                          <p className="font-medium text-slate-800">
                            {formatEnumLabel(row.entityType)}
                          </p>
                          <IdWithCopy id={row.entityId} label="ID" />
                        </TableCell>
                        <TableCell className="text-right">
                          <button
                            type="button"
                            aria-expanded={expanded}
                            onClick={() => setExpandedId(expanded ? null : row.id)}
                            className="inline-flex min-h-[34px] items-center gap-1 rounded-full bg-[#F3F0EB] px-3.5 py-1 text-xs font-semibold text-[#1F1A17] hover:bg-[#E9E3DA]"
                          >
                            <span>{expanded ? 'Hide details' : 'Show details'}</span>
                            <ChevronDown
                              className={`h-3.5 w-3.5 transition-transform motion-reduce:transition-none ${
                                expanded ? 'rotate-180' : ''
                              }`}
                              aria-hidden="true"
                            />
                          </button>
                        </TableCell>
                      </TableRow>
                      {expanded && (
                        <TableRow className="bg-[#FAF8F5] hover:bg-[#FAF8F5]">
                          <TableCell colSpan={5} className="space-y-2 py-3 text-left text-xs">
                            <div className="flex flex-wrap items-center gap-x-6 gap-y-2">
                              <div className="flex flex-wrap items-center gap-2">
                                <span className="text-slate-600">Event:</span>
                                <IdWithCopy id={row.id} label="Event ID" />
                              </div>
                              <div className="flex flex-wrap items-center gap-2">
                                <span className="text-slate-600">Verification code:</span>
                                <IdWithCopy id={row.currentRecordHash} label="Code" />
                              </div>
                            </div>
                            {row.metadata && (
                              <pre className="mt-2 max-h-48 overflow-auto rounded-lg bg-white p-3 text-[11px] text-slate-700">
                                {JSON.stringify(row.metadata, null, 2)}
                              </pre>
                            )}
                          </TableCell>
                        </TableRow>
                      )}
                    </Fragment>
                  );
                })}
              </TableBody>
            </Table>
          </TableWrapper>
        </>
      )}

      {/* Said beside the button that was pressed, not at the top of a long page. */}
      {error?.cursor && (
        <ErrorState
          title="Older records could not be loaded"
          message={error.text}
          onRetry={() => void load(error.cursor)}
        />
      )}

      {next && (
        <Button variant="outline" disabled={busy} onClick={() => void load(next)}>
          Load older records
        </Button>
      )}
    </PageContainer>
  );
}
