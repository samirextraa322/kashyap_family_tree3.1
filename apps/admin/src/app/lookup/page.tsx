'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { Search } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel, formatGeneration } from '../../lib/format';
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  Field,
  IdWithCopy,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
} from '../../components/ui';
import { plainError } from '../../lib/plain-error';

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
        setError(plainError(err, 'Lookup failed'));
      }
    } finally {
      if (current.current === token && request === epoch.current) setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <PageContainer width="reading" aria-label="Loading lookup">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-36 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login?next=/lookup" className="font-medium underline">
            Sign in to use administrative lookup.
          </Link>
        </Alert>
      </PageContainer>
    );
  }
  if (!permitted) {
    return (
      <PageContainer width="reading">
        <Alert variant="warning">Administrative authority required.</Alert>
      </PageContainer>
    );
  }

  const rows: Array<[string, React.ReactNode, boolean]> = record
    ? record.type === 'USER'
      ? [
          ['Status', record.result.isActive ? 'Active' : 'Inactive', false],
          ['Suspension', record.result.isSuspended ? 'Suspended' : 'Not suspended', false],
          ['Phone verification', record.result.isPhoneVerified ? 'Verified' : 'Unverified', false],
          [
            'Linked person',
            record.result.personId ? (
              <IdWithCopy id={String(record.result.personId)} label="Person ID" />
            ) : (
              'Not linked'
            ),
            false,
          ],
          [
            'Roles',
            (record.result.roles as Array<{ role: string; branchId: string | null }>)
              .map((r) => formatEnumLabel(r.role))
              .join('; ') || 'Member',
            false,
          ],
        ]
      : record.type === 'PERSON'
      ? [
          ['Name in Nepali', String(record.result.primaryNameNepali ?? 'Unavailable'), true],
          ['Name in English', String(record.result.primaryNameEnglish ?? 'Unavailable'), false],
          ['Branch', String(record.result.branchName ?? 'Unavailable'), false],
          [
            'Generation',
            typeof record.result.generation === 'number'
              ? formatGeneration(record.result.generation)
              : 'Not known',
            false,
          ],
          ['Living status', formatEnumLabel(String(record.result.livingStatus || '')), false],
        ]
      : [
          ['Request status', formatEnumLabel(String(record.result.status || '')), false],
          [
            'Person',
            record.result.targetPersonId ? (
              <IdWithCopy id={String(record.result.targetPersonId)} label="Person ID" />
            ) : (
              'Unavailable'
            ),
            false,
          ],
          [
            'Requester',
            record.result.claimantUserId || record.result.requesterUserId ? (
              <IdWithCopy
                id={String(record.result.claimantUserId || record.result.requesterUserId)}
                label="Account ID"
              />
            ) : (
              'Unavailable'
            ),
            false,
          ],
          [
            'Description / reason',
            String(record.result.relationshipDescription || record.result.reason || 'Unavailable'),
            false,
          ],
          ['Revision', String(record.result.version ?? 'Unavailable'), false],
        ]
    : [];

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Family records"
        title="ID lookup"
        description="Use this when you already have an exact record ID from a support message, audit entry, or review queue. For searching by name, use People instead."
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
            <Field
              label="Record ID"
              htmlFor="lookup-id"
              hint="Paste the full 36-character ID (UUID). Only records within your authority are returned."
              required
            >
              <Input
                id="lookup-id"
                required
                disabled={busy}
                placeholder="00000000-0000-4000-8000-000000000000"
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
              <Search className="h-4 w-4" aria-hidden="true" />
              <span>{busy ? 'Searching...' : 'Find exact ID'}</span>
            </Button>
          </form>
        </CardContent>
      </Card>

      {error && <Alert variant="error">{error}</Alert>}

      {!record && !error && !busy && (
        <EmptyState
          icon={Search}
          title="Enter a record ID to inspect"
          description="Matching details within your permissions will appear here with direct links to review queues or person profiles."
        />
      )}

      {record && (
        <section aria-label="Exact lookup result">
          <Card>
            <CardHeader className="space-y-1">
              <CardTitle>{formatEnumLabel(record.type)}</CardTitle>
              <IdWithCopy
                id={record.id}
                label={record.type === 'USER' ? 'Account ID' : 'ID'}
              />
            </CardHeader>
            <CardContent className="space-y-4">
              {record.type === 'PERSON' && (
                <Link
                  href={`/people/${encodeURIComponent(String(record.result.id || record.id))}`}
                  className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 underline sm:min-h-0"
                >
                  Open person profile
                </Link>
              )}
              <dl className="grid grid-cols-1 gap-4 text-sm sm:grid-cols-2">
                {rows.map(([label, value, isNepali]) => (
                  <div key={String(label)}>
                    <dt className="text-xs font-medium text-slate-500">{String(label)}</dt>
                    <dd
                      lang={isNepali ? 'ne' : undefined}
                      className="mt-0.5 whitespace-pre-wrap break-words font-medium text-slate-900"
                    >
                      {value ?? 'Unavailable'}
                    </dd>
                  </div>
                ))}
              </dl>
              {record.type === 'CLAIM' && (
                <Link href="/claims" className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 underline sm:min-h-0">
                  Open claim reviews
                </Link>
              )}
              {record.type === 'CHANGE_REQUEST' && (
                <Link
                  href="/change-requests"
                  className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 underline sm:min-h-0"
                >
                  Open change reviews
                </Link>
              )}
            </CardContent>
          </Card>
        </section>
      )}
    </PageContainer>
  );
}
