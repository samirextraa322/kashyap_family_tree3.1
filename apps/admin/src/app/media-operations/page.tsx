'use client';

import { useEffect, useRef, useState } from 'react';
import { HardDrive } from 'lucide-react';
import { mayOpen } from '../../lib/nav-roles';
import { useAuth } from '../../context/auth-context';
import { formatDateTimeNepal, formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  EmptyState,
  ErrorState,
  Field,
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
  Textarea,
} from '../../components/ui';
import { apiFetch } from '../../lib/session';
import { useAsk } from '../../components/confirm';
import { plainError } from '../../lib/plain-error';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

interface InventoryRun {
  id: string;
  status: string;
  phase: string;
  created_at: string;
}

interface InventoryItem {
  id: string | number;
  finding: string;
  asset_id?: string | null;
  item_key: string;
  bucket: string;
  migration_status?: string | null;
  cleanup_status?: string | null;
  upload_state?: string | null;
  expected_type?: string | null;
  expected_bytes?: number | null;
  expected_checksum?: string | null;
  cleanup_error?: string | null;
  migration_error?: string | null;
}

interface InventoryReport {
  run: InventoryRun;
  summary: Array<{ finding: string; count: number }>;
  items: InventoryItem[];
  next?: string | null;
}

export default function MediaOperations() {
  const ask = useAsk();
  const { user, accessToken, isLoading } = useAuth();
  const [runs, setRuns] = useState<InventoryRun[]>([]);
  const [report, setReport] = useState<InventoryReport | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [selected, setSelected] = useState<string[]>([]);
  const [notice, setNotice] = useState('');
  const [after, setAfter] = useState('0');
  const [reason, setReason] = useState('');
  const generation = useRef(0);
  const current = useRef(user?.id);
  current.current = user?.id;

  async function request(path = '', method = 'GET', data?: unknown) {
    const response = await apiFetch(`${API}/media-operations/inventories${path}`, {
      method,
      headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
      cache: 'no-store',
      ...(data ? { body: JSON.stringify(data) } : {}),
    });
    const result = await response.json();
    if (!response.ok) throw new Error(result.message || 'Operation unavailable');
    return result;
  }

  const canOpen = Boolean(!isLoading && accessToken && user && mayOpen('/media-operations', user.roles));

  useEffect(() => {
    const mine = ++generation.current;
    setReport(null);
    setSelected([]);
    setReason('');
    setNotice('');
    setError('');
    setBusy(false);
    if (!canOpen) {
      setRuns([]);
      return;
    }
    void request()
      .then((value) => {
        if (mine === generation.current) setRuns(value);
      })
      .catch((e) => {
        if (mine === generation.current) setError(plainError(e));
      });
    return () => {
      generation.current++;
    };
  }, [accessToken, user?.id, canOpen]);

  async function operate(work: () => Promise<any>, runId?: string, cursor = '0') {
    if (busy) return;
    const mine = generation.current;
    const owner = user?.id;
    setBusy(true);
    setError('');
    setNotice('');
    let done = false;
    try {
      const result = await work();
      done = true;
      if (mine !== generation.current || current.current !== owner) return;
      const id = runId || result?.id;
      if (id) {
        const value = await request(`/${id}?after=${cursor}`);
        if (mine !== generation.current) return;
        setReport(value);
        setAfter(cursor);
        setSelected([]);
        setReason('');
      }
      const list = await request();
      if (mine !== generation.current) return;
      setRuns(list);
      if (result?.scheduled !== undefined) {
        setNotice(
          `Scheduled: ${result.scheduled}${
            result.skipped !== undefined ? `; skipped: ${result.skipped}` : ''
          }`,
        );
      }
    } catch (e: unknown) {
      if (mine === generation.current) {
        setError(done ? 'Your request went through. The latest report could not be read. Open it again to see it.' : plainError(e, 'Operation unavailable'));
      }
    } finally {
      if (mine === generation.current) setBusy(false);
    }
  }

  const recoveryIds =
    report?.items
      .filter(
        (item) =>
          selected.includes(String(item.id)) &&
          ['IMAGE_JOB_MISSING', 'DELETION_QUEUE_MISSING'].includes(item.finding),
      )
      .map((item) => String(item.id)) || [];
  const migrationIds =
    report?.items
      .filter(
        (item) =>
          selected.includes(String(item.id)) && item.finding === 'LEGACY_MIGRATION_REVIEW',
      )
      .map((item) => String(item.id)) || [];
  const orphanIds =
    report?.items
      .filter(
        (item) =>
          selected.includes(String(item.id)) &&
          ['ABANDONED_UPLOAD_REVIEW', 'CLEANUP_FENCED'].includes(item.finding),
      )
      .map((item) => String(item.id)) || [];

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading media operations">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-32 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!user || !accessToken) {
    return (
      <PageContainer width="reading">
        <PageHeader eyebrow="Operations" title="Media operations" />
        <Alert variant="info">Sign in to continue.</Alert>
      </PageContainer>
    );
  }
  if (!mayOpen('/media-operations', user.roles)) {
    return (
      <PageContainer width="reading">
        <PageHeader eyebrow="Operations" title="Media operations" />
        <Alert variant="info">Only a Super Admin can check photo and file storage.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Operations"
        title="Media operations"
        description="Check private storage and resume interrupted inventories. Findings describe observations at scan time."
        actions={
          <Button
            variant="primary"
            size="sm"
            disabled={busy || runs.some((r) => r.status === 'RUNNING')}
            onClick={() => void operate(() => request('', 'POST', {}))}
          >
            Start inventory
          </Button>
        }
      />

      <Alert variant="info">
        Only expired journaled uploads can be approved for cleanup after review. Untracked objects
        remain for reconciliation; legal holds cannot be released here. Reviewed legacy migration
        copies verified bytes to private storage and retains local source files.
      </Alert>

      {error && (
        <ErrorState
          title="Media operation failed"
          message={error}
          onRetry={() => void operate(() => request())}
        />
      )}
      {notice && <Alert variant="success">{notice}</Alert>}

      {runs.length === 0 && !busy && !error ? (
        <EmptyState
          icon={HardDrive}
          title="No storage inventories yet"
          description="Start an inventory to check private storage health and surface items needing review."
        />
      ) : (
        <ul className="space-y-2">
          {runs.map((run) => (
            <li key={run.id}>
              <button
                type="button"
                disabled={busy}
                onClick={() => void operate(() => request(`/${run.id}`), run.id)}
                className="flex min-h-[44px] w-full flex-wrap items-center justify-between gap-2 rounded-[20px] bg-white px-4 py-3 text-left text-sm shadow-warm transition-colors hover:bg-[#FAF8F5] disabled:opacity-50"
              >
                <span className="min-w-0 break-words font-medium text-slate-900">
                  {formatEnumLabel(run.status)} · {formatEnumLabel(run.phase)} ·{' '}
                  {formatDateTimeNepal(run.created_at)}
                </span>
                <Badge variant={run.status === 'COMPLETE' ? 'success' : 'neutral'}>
                  {formatEnumLabel(run.status)}
                </Badge>
              </button>
            </li>
          ))}
        </ul>
      )}

      {report && (
        <div className="space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <h2 className="text-lg font-semibold text-slate-900">
              {formatEnumLabel(report.run.status)} · {formatEnumLabel(report.run.phase)}
            </h2>
            {report.run.status === 'RUNNING' && (
              <div className="flex flex-wrap gap-2">
                <Button
                  size="sm"
                  variant="primary"
                  disabled={busy}
                  onClick={() =>
                    void operate(() => request(`/${report.run.id}/advance`, 'POST', {}), report.run.id)
                  }
                >
                  Scan next batch
                </Button>
                <Button
                  size="sm"
                  variant="danger"
                  disabled={busy}
                  onClick={async () => {
                    const answer = await ask({
                      title: 'Cancel this inventory?',
                      message: 'The scan will stop after the current step. Findings already saved will stay.',
                      confirmLabel: 'Yes, cancel',
                      danger: true,
                    });
                    if (answer === null) return;
                    void operate(() => request(`/${report.run.id}/cancel`, 'POST', {}), report.run.id);
                  }}
                >
                  Cancel inventory
                </Button>
              </div>
            )}
          </div>

          <div className="flex flex-wrap gap-2">
            {report.summary.map((entry) => (
              <Badge key={entry.finding} variant="neutral">
                {formatEnumLabel(entry.finding)}: {entry.count}
              </Badge>
            ))}
          </div>

          {/* Mobile cards under 768px */}
          <div className="space-y-3 md:hidden" aria-label="Inventory findings">
            {report.items.map((item) => {
              const selectable =
                report.run.status === 'COMPLETE' &&
                [
                  'IMAGE_JOB_MISSING',
                  'DELETION_QUEUE_MISSING',
                  'ABANDONED_UPLOAD_REVIEW',
                  'CLEANUP_FENCED',
                  'LEGACY_MIGRATION_REVIEW',
                ].includes(item.finding) &&
                !['PENDING', 'PROCESSED'].includes(item.cleanup_status || '') &&
                !['PENDING', 'PROCESSED'].includes(item.migration_status || '');
              const checked = selected.includes(String(item.id));
              return (
                <Card key={item.id}>
                  <CardContent className="space-y-2.5 p-4 text-xs">
                    <div className="flex items-start justify-between gap-2">
                      {selectable ? (
                        <label className="flex min-h-[44px] flex-1 cursor-pointer items-center gap-2.5 text-sm font-semibold text-slate-900">
                          <input
                            type="checkbox"
                            aria-label={`Select finding ${item.id}`}
                            checked={checked}
                            disabled={busy || (!checked && selected.length >= 20)}
                            onChange={(e) =>
                              setSelected((previous) =>
                                e.target.checked
                                  ? [...previous, String(item.id)]
                                  : previous.filter((id) => id !== String(item.id)),
                              )
                            }
                            className="h-4 w-4 shrink-0"
                          />
                          <span className="min-w-0 break-words">{formatEnumLabel(item.finding)}</span>
                        </label>
                      ) : (
                        <p className="min-w-0 break-words text-sm font-semibold text-slate-900">
                          {formatEnumLabel(item.finding)}
                        </p>
                      )}
                    </div>
                    <dl className="grid grid-cols-1 gap-1.5 border-t border-[#EDE3CF] pt-2">
                      <div>
                        <dt className="text-[#6B5F54]">File reference</dt>
                        <dd className="break-all font-mono text-[#2B2520]">
                          {item.asset_id || item.item_key.slice(0, 12)}
                        </dd>
                      </div>
                      <div>
                        <dt className="text-[#6B5F54]">Storage area</dt>
                        <dd className="break-words text-[#2B2520]">{item.bucket}</dd>
                      </div>
                      <div>
                        <dt className="text-[#6B5F54]">Status</dt>
                        <dd className="space-y-1 break-words text-[#2B2520]">
                          <p>
                            {formatEnumLabel(
                              item.migration_status || item.cleanup_status || item.upload_state,
                            )}
                          </p>
                          {item.expected_type && (
                            <p className="text-[#574D44]">
                              Expected file: {item.expected_type} · {item.expected_bytes} bytes
                            </p>
                          )}
                          {item.expected_checksum && (
                            <p className="break-all font-mono text-[#574D44]">
                              Check code: {item.expected_checksum}
                            </p>
                          )}
                          {item.cleanup_error && <p className="text-[#8A1224]">{item.cleanup_error}</p>}
                          {item.migration_error && (
                            <p className="text-[#8A1224]">{item.migration_error}</p>
                          )}
                        </dd>
                      </div>
                    </dl>
                  </CardContent>
                </Card>
              );
            })}
          </div>

          <TableWrapper className="hidden md:block">
            <Table>
              <caption className="px-4 py-2 text-left text-xs font-medium text-slate-600">
                Inventory findings
              </caption>
              <TableHead>
                <TableRow>
                  <TableHeaderCell>Select</TableHeaderCell>
                  <TableHeaderCell>Finding</TableHeaderCell>
                  <TableHeaderCell>File reference</TableHeaderCell>
                  <TableHeaderCell>Storage area</TableHeaderCell>
                  <TableHeaderCell>Status</TableHeaderCell>
                </TableRow>
              </TableHead>
              <TableBody>
                {report.items.map((item) => (
                  <TableRow key={item.id}>
                    <TableCell>
                      {report.run.status === 'COMPLETE' &&
                        [
                          'IMAGE_JOB_MISSING',
                          'DELETION_QUEUE_MISSING',
                          'ABANDONED_UPLOAD_REVIEW',
                          'CLEANUP_FENCED',
                          'LEGACY_MIGRATION_REVIEW',
                        ].includes(item.finding) &&
                        !['PENDING', 'PROCESSED'].includes(item.cleanup_status || '') &&
                        !['PENDING', 'PROCESSED'].includes(item.migration_status || '') && (
                          <input
                            type="checkbox"
                            aria-label={`Select finding ${item.id}`}
                            checked={selected.includes(String(item.id))}
                            disabled={
                              busy || (!selected.includes(String(item.id)) && selected.length >= 20)
                            }
                            onChange={(e) =>
                              setSelected((previous) =>
                                e.target.checked
                                  ? [...previous, String(item.id)]
                                  : previous.filter((id) => id !== String(item.id)),
                              )
                            }
                          />
                        )}
                    </TableCell>
                    <TableCell className="text-xs font-medium">
                      {formatEnumLabel(item.finding)}
                    </TableCell>
                    <TableCell className="font-mono text-xs">
                      {item.asset_id || item.item_key.slice(0, 12)}
                    </TableCell>
                    <TableCell className="text-xs">{item.bucket}</TableCell>
                    <TableCell className="text-xs">
                      {formatEnumLabel(
                        item.migration_status || item.cleanup_status || item.upload_state,
                      )}
                      {item.expected_type && (
                        <p className="text-[#574D44]">
                          Expected file: {item.expected_type} · {item.expected_bytes} bytes
                        </p>
                      )}
                      {item.expected_checksum && (
                        <p className="break-all font-mono text-[#574D44]">
                          Check code: {item.expected_checksum}
                        </p>
                      )}
                      {item.cleanup_error && <p className="text-red-700">{item.cleanup_error}</p>}
                      {item.migration_error && (
                        <p className="text-red-700">{item.migration_error}</p>
                      )}
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </TableWrapper>

          <div className="flex flex-wrap gap-2">
            {after !== '0' && (
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() => void operate(() => request(`/${report.run.id}`), report.run.id)}
              >
                First page
              </Button>
            )}
            {report.next && (
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() =>
                  void operate(
                    () => request(`/${report.run.id}?after=${report.next}`),
                    report.run.id,
                    report.next!,
                  )
                }
              >
                Next findings
              </Button>
            )}
          </div>

          {recoveryIds.length > 0 && (
            <Button
              size="sm"
              variant="primary"
              disabled={busy}
              onClick={async () => {
                if (
                  (await ask({ title: 'Schedule these jobs?', message: 'Schedule selected image/deletion jobs? Current permissions and legal holds will be checked.', confirmLabel: 'Schedule' })) !== null
                ) {
                  void operate(
                    () =>
                      request(`/${report.run.id}/recover`, 'POST', { itemIds: recoveryIds }),
                    report.run.id,
                    after,
                  );
                }
              }}
            >
              Schedule selected recovery
            </Button>
          )}

          {(orphanIds.length > 0 || migrationIds.length > 0) && (
            <Card>
              <CardContent className="space-y-3">
                <Field label="Review reason" htmlFor="media-review-reason">
                  <Textarea
                    id="media-review-reason"
                    aria-label="Review reason"
                    maxLength={1000}
                    disabled={busy}
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                  />
                </Field>
                <div className="flex flex-wrap gap-2">
                  {migrationIds.length > 0 && (
                    <Button
                      size="sm"
                      variant="primary"
                      disabled={busy || reason.trim().length < 5}
                      onClick={async () => {
                        if (
                          (await ask({ title: 'Copy old files?', message: `Copy ${migrationIds.length} verified legacy assets to private storage? Original local files will be retained.`, confirmLabel: 'Copy files' })) !== null
                        ) {
                          void operate(
                            () =>
                              request(`/${report.run.id}/legacy-migration`, 'POST', {
                                itemIds: migrationIds,
                                reason,
                              }),
                            report.run.id,
                            after,
                          );
                        }
                      }}
                    >
                      Approve legacy migration
                    </Button>
                  )}
                  {orphanIds.length > 0 && (
                    <Button
                      size="sm"
                      variant="danger"
                      disabled={busy || reason.trim().length < 5}
                      onClick={async () => {
                        if (
                          (await ask({ title: 'Delete for good?', message: `Approve permanent deletion of ${orphanIds.length} selected expired uploads? References, checksums and legal holds will be rechecked.`, confirmLabel: 'Delete uploads', danger: true })) !== null
                        ) {
                          void operate(
                            () =>
                              request(`/${report.run.id}/orphan-cleanup`, 'POST', {
                                itemIds: orphanIds,
                                reason,
                              }),
                            report.run.id,
                            after,
                          );
                        }
                      }}
                    >
                      Approve orphan cleanup
                    </Button>
                  )}
                </div>
              </CardContent>
            </Card>
          )}
        </div>
      )}
    </PageContainer>
  );
}
