'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  Input,
  PageHeader,
  Select,
  Skeleton,
} from '../../components/ui';

export default function ExactLookupPage() {
  const { accessToken, user, isLoading } = useAuth();
  const current = useRef(accessToken);
  current.current = accessToken;
  const epoch = useRef(0);
  const [type, setType] = useState('PERSON');
  const [id, setId] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [record, setRecord] = useState<Awaited<ReturnType<typeof ApiClient.exactLookup>> | null>(
    null,
  );

  useEffect(() => {
    epoch.current++;
    setRecord(null);
    setError('');
    setId('');
    setBusy(false);
  }, [accessToken]);

  const permitted = !!user?.roles.some((r) =>
    ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN', 'BRANCH_VERIFIER'].includes(r),
  );
  const global = !!user?.roles.some((r) => ['SUPER_ADMIN', 'CENTRAL_ADMIN'].includes(r));

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!accessToken) return;
    const token = accessToken;
    const request = ++epoch.current;
    setBusy(true);
    setRecord(null);
    setError('');
    try {
      const data = await ApiClient.exactLookup(type, id.trim(), token);
      if (current.current === token && request === epoch.current) setRecord(data);
    } catch (err: unknown) {
      if (current.current === token && request === epoch.current) {
        setError(err instanceof Error ? err.message : 'Lookup failed');
      }
    } finally {
      if (current.current === token && request === epoch.current) setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-3xl space-y-4">
        <Skeleton className="h-8 w-56" />
        <Skeleton className="h-36 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return (
      <Alert variant="info">
        <Link href="/login?next=/lookup" className="font-medium underline">
          Sign in to use administrative lookup.
        </Link>
      </Alert>
    );
  }
  if (!permitted) {
    return <Alert variant="warning">Administrative authority required.</Alert>;
  }

  const rows = record
    ? record.type === 'USER'
      ? [
          ['Status', record.result.isActive ? 'Active' : 'Inactive', false],
          ['Suspension', record.result.isSuspended ? 'Suspended' : 'Not suspended', false],
          ['Phone verification', record.result.isPhoneVerified ? 'Verified' : 'Unverified', false],
          ['Person ID', record.result.personId, false],
          [
            'Roles',
            (record.result.roles as Array<{ role: string; branchId: string | null }>)
              .map((r) => formatEnumLabel(r.role) + (r.branchId ? ` · ${r.branchId}` : ''))
              .join('; '),
            false,
          ],
        ]
      : record.type === 'PERSON'
      ? [
          ['Name in Nepali', record.result.primaryNameNepali, true],
          ['Name in English', record.result.primaryNameEnglish, false],
          ['Branch', record.result.branchName, false],
          ['Generation', record.result.generation, false],
          ['Living status', formatEnumLabel(String(record.result.livingStatus || '')), false],
        ]
      : [
          ['Request status', formatEnumLabel(String(record.result.status || '')), false],
          ['Person ID', record.result.targetPersonId, false],
          ['Requester ID', record.result.claimantUserId || record.result.requesterUserId, false],
          [
            'Description / reason',
            record.result.relationshipDescription || record.result.reason,
            false,
          ],
          ['Version', record.result.version, false],
        ]
    : [];

  return (
    <section className="max-w-3xl space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="Exact ID lookup"
        description="Find records within your current authority by exact UUID."
      />

      <Card>
        <CardContent>
          <form onSubmit={submit} className="space-y-4">
            <Field label="Record type" htmlFor="lookup-type">
              <Select
                id="lookup-type"
                disabled={busy}
                value={type}
                onChange={(e) => {
                  setType(e.target.value);
                  setRecord(null);
                  setError('');
                }}
              >
                <option value="PERSON">Person</option>
                {global && <option value="USER">User account</option>}
                <option value="CLAIM">Claim request</option>
                <option value="CHANGE_REQUEST">Change request</option>
              </Select>
            </Field>
            <Field label="Record ID" htmlFor="lookup-id" required>
              <Input
                id="lookup-id"
                required
                disabled={busy}
                value={id}
                onChange={(e) => {
                  setId(e.target.value);
                  setRecord(null);
                }}
                maxLength={36}
                pattern="[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}"
                className="font-mono"
              />
            </Field>
            <Button variant="primary" type="submit" disabled={busy}>
              {busy ? 'Searching...' : 'Find exact ID'}
            </Button>
          </form>
        </CardContent>
      </Card>

      {error && <Alert variant="error">{error}</Alert>}

      {record && (
        <Card>
          <CardHeader>
            <CardTitle>
              {formatEnumLabel(record.type)} · <span className="font-mono text-sm">{record.id}</span>
            </CardTitle>
          </CardHeader>
          <CardContent>
            <section aria-label="Exact lookup result" className="space-y-4">
              {record.type === 'PERSON' && (
                <Link
                  href={`/people/${encodeURIComponent(String(record.result.id || record.id))}`}
                  className="inline-block text-sm font-medium text-maroon-700 underline"
                >
                  Open person
                </Link>
              )}
              <dl className="space-y-3 text-sm">
                {rows.map(([label, value, isNepali]) => (
                  <div key={String(label)}>
                    <dt className="font-semibold text-slate-700">{String(label)}</dt>
                    <dd
                      lang={isNepali ? 'ne' : undefined}
                      className="whitespace-pre-wrap break-words text-slate-900"
                    >
                      {String(value ?? '—')}
                    </dd>
                  </div>
                ))}
              </dl>
              {record.type === 'CLAIM' && (
                <Link href="/claims" className="inline-block text-sm font-medium text-maroon-700 underline">
                  Open claim reviews
                </Link>
              )}
              {record.type === 'CHANGE_REQUEST' && (
                <Link
                  href="/change-requests"
                  className="inline-block text-sm font-medium text-maroon-700 underline"
                >
                  Open change reviews
                </Link>
              )}
            </section>
          </CardContent>
        </Card>
      )}
    </section>
  );
}
