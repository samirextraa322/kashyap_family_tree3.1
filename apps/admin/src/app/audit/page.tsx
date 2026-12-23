'use client';

import { useCallback, useEffect, useState } from 'react';
import { AuditDeliveryPanel } from '../../components/audit-delivery-panel';
import { useAuth } from '../../context/auth-context';
import { formatEnumLabel } from '../../lib/format';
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
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeaderCell,
  TableRow,
  TableWrapper,
} from '../../components/ui';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

interface AuditRow {
  id: string;
  createdAt: string;
  action: string;
  entityType: string;
  entityId: string;
  actorRole?: string | null;
  currentRecordHash: string;
}

interface IntegrityResult {
  status: string;
  verifiedRecords: number;
  legacyRecords: number;
  failure?: { reason: string };
}

export default function AuditPage() {
  const { accessToken, isLoading, user } = useAuth();
  const [items, setItems] = useState<AuditRow[]>([]);
  const [next, setNext] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [integrity, setIntegrity] = useState<IntegrityResult | null>(null);
  const [action, setAction] = useState('');
  const [entity, setEntity] = useState('');
  const [from, setFrom] = useState('');
  const [to, setTo] = useState('');

  const load = useCallback(
    async (cursor?: string) => {
      if (isLoading || !accessToken) return;
      setBusy(true);
      setError('');
      try {
        const q = new URLSearchParams({
          ...(action ? { action } : {}),
          ...(entity ? { entityId: entity } : {}),
          ...(from ? { from: new Date(from).toISOString() } : {}),
          ...(to ? { to: new Date(to).toISOString() } : {}),
          ...(cursor ? { cursor } : {}),
        });
        const r = await fetch(`${API}/audit?${q}`, {
          headers: { Authorization: `Bearer ${accessToken}` },
        });
        const data = await r.json();
        if (!r.ok) throw new Error(data.message || 'Audit unavailable');
        setItems((prev) => (cursor ? [...prev, ...data.items] : data.items));
        setNext(data.nextCursor);
      } catch (e) {
        setError((e as Error).message);
      } finally {
        setBusy(false);
      }
    },
    [accessToken, isLoading, action, entity, from, to],
  );

  async function verify() {
    if (!accessToken || isLoading) return;
    setBusy(true);
    setError('');
    try {
      const r = await fetch(`${API}/audit/integrity`, {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      const data = await r.json();
      if (!r.ok) throw new Error(data.message || 'Verification unavailable');
      setIntegrity(data);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  useEffect(() => {
    void load();
  }, [accessToken, isLoading]);

  return (
    <section className="space-y-6">
      <PageHeader
        eyebrow="Operations"
        title="Audit history"
        description="Saved audit metadata. Restricted evidence and message bodies are excluded from this view."
      />

      {error && <Alert variant="error">{error}</Alert>}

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
                <Badge variant={integrity.status === 'VALID' ? 'success' : 'warning'}>
                  {formatEnumLabel(integrity.status)}
                </Badge>{' '}
                · {integrity.verifiedRecords} verified records · {integrity.legacyRecords}{' '}
                historical records unverified
                {integrity.failure ? ` · ${integrity.failure.reason}` : ''}
              </p>
            )}
          </div>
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
                value={action}
                onChange={(e) => setAction(e.target.value)}
              />
            </Field>
            <Field label="Entity ID" htmlFor="audit-entity">
              <Input
                id="audit-entity"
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

      <TableWrapper>
        <Table>
          <caption className="sr-only">Persisted audit records</caption>
          <TableHead>
            <TableRow>
              {['Time', 'Action', 'Entity', 'Actor', 'Record hash'].map((h) => (
                <TableHeaderCell key={h}>{h}</TableHeaderCell>
              ))}
            </TableRow>
          </TableHead>
          <TableBody>
            {items.map((row) => (
              <TableRow key={row.id}>
                <TableCell className="whitespace-nowrap text-xs">
                  {new Date(row.createdAt).toLocaleString()}
                </TableCell>
                <TableCell className="text-xs font-medium">{row.action}</TableCell>
                <TableCell className="text-xs">
                  <span className="font-medium">{formatEnumLabel(row.entityType)}</span>
                  <br />
                  <span className="font-mono text-slate-500">{row.entityId}</span>
                </TableCell>
                <TableCell className="text-xs">
                  {row.actorRole ? formatEnumLabel(row.actorRole) : 'System'}
                </TableCell>
                <TableCell className="font-mono text-xs" title={row.currentRecordHash}>
                  {row.currentRecordHash.slice(0, 16)}…
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </TableWrapper>

      {!items.length && !busy && !error && (
        <EmptyState title="No records match these filters." />
      )}

      {next && (
        <Button variant="outline" disabled={busy} onClick={() => void load(next)}>
          Load older records
        </Button>
      )}
    </section>
  );
}
