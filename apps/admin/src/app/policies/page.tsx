'use client';

import { useLayoutEffect, useRef, useState } from 'react';
import { FileCheck2 } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { policyLabels as l } from '../../lib/policy-labels';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel } from '../../lib/format';
import {
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../../components/ui';

type Policy = {
  id: string;
  kind: string;
  version: number;
  titleNe: string;
  titleEn: string;
  bodyNe: string;
  bodyEn: string;
  contentHash: string;
  acceptedAt: string | null;
};

export default function PoliciesPage() {
  const { accessToken, user, isLoading } = useAuth();
  // The account, not its token: a renewed sign-in must not take the ticks away.
  const scope = JSON.stringify([user?.id, Boolean(accessToken), isLoading]);
  const scopeRef = useRef(scope);
  scopeRef.current = scope;
  const [loaded, setLoaded] = useState('');
  const [documents, setDocuments] = useState<Policy[]>([]);
  const [checked, setChecked] = useState<Record<string, boolean>>({});
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const operation = useRef<object | null>(null);

  async function load() {
    if (!accessToken || isLoading || scopeRef.current !== scope) return;
    const marker = {};
    operation.current = marker;
    setBusy(true);
    setDocuments([]);
    setChecked({});
    setMessage('');
    try {
      const result = await ApiClient.policyRequest(accessToken);
      if (scopeRef.current === scope && operation.current === marker) {
        setDocuments(result.documents);
        setLoaded(scope);
      }
    } catch {
      if (scopeRef.current === scope) setMessage(l.unavailable);
    } finally {
      if (operation.current === marker) {
        operation.current = null;
        setBusy(false);
      }
    }
  }

  useLayoutEffect(() => {
    scopeRef.current = scope;
    operation.current = null;
    setDocuments([]);
    setChecked({});
    setLoaded('');
    setBusy(false);
    setMessage('');
    void load();
    return () => {
      scopeRef.current = '';
      operation.current = null;
    };
  }, [scope]);

  async function accept(d: Policy) {
    if (scopeRef.current !== scope || !accessToken || operation.current || !checked[d.id] || d.acceptedAt) {
      return;
    }
    const marker = {};
    operation.current = marker;
    setBusy(true);
    setMessage('');
    try {
      await ApiClient.policyRequest(accessToken, {
        documentId: d.id,
        contentHash: d.contentHash,
        accepted: true,
      });
      if (scopeRef.current === scope) {
        operation.current = null;
        await load();
      }
    } catch {
      if (scopeRef.current === scope) setMessage(l.unconfirmed);
    } finally {
      if (operation.current === marker) {
        operation.current = null;
        setBusy(false);
      }
    }
  }

  const visible = loaded === scope && !isLoading && !!accessToken;

  return (
    <PageContainer width="reading" aria-label="Policy acknowledgements">
      <PageHeader
        eyebrow="Operations"
        title={l.title}
        description="Review approved policies and confirm acknowledgement for your account."
        actions={
          <Button
            size="sm"
            variant="outline"
            disabled={busy || isLoading || !accessToken}
            onClick={() => void load()}
          >
            {l.reload}
          </Button>
        }
      />

      {message && (
        <ErrorState
          title="Policy action not confirmed"
          message={message}
          onRetry={() => void load()}
        />
      )}

      {busy && !visible && (
        <div className="space-y-3" aria-label="Loading policies">
          <Skeleton className="h-40 w-full rounded-xl" />
        </div>
      )}

      {visible && documents.length === 0 && (
        <EmptyState
          icon={FileCheck2}
          title={l.noApprovedPolicy}
          description="Approved policy documents requiring your acknowledgement will appear here."
        />
      )}

      {visible &&
        documents.map((d) => (
          <Card key={d.id}>
            <CardHeader className="flex flex-wrap items-center justify-between gap-2">
              <CardTitle>
                <span lang="ne">{d.titleNe}</span> / {d.titleEn} · v{d.version}
              </CardTitle>
              <Badge variant={d.acceptedAt ? 'success' : 'warning'}>
                {d.acceptedAt ? l.acknowledged : formatEnumLabel(d.kind)}
              </Badge>
            </CardHeader>
            <CardContent>
              <article className="space-y-4 text-sm" aria-label={`${d.kind} ${d.version}`}>
                <p lang="ne" className="whitespace-pre-wrap text-slate-800">
                  {d.bodyNe}
                </p>
                <p lang="en" className="whitespace-pre-wrap text-slate-700">
                  {d.bodyEn}
                </p>
                {d.acceptedAt ? (
                  <p className="text-xs font-medium text-green-800">
                    {l.acknowledged}: {formatDateTimeNepal(d.acceptedAt)}
                  </p>
                ) : (
                  <div className="space-y-3 border-t border-slate-100 pt-3">
                    <label className="flex min-h-[44px] items-start gap-2 py-1 text-sm text-slate-700 sm:min-h-0 sm:py-0">
                      <input
                        type="checkbox"
                        disabled={busy}
                        checked={!!checked[d.id]}
                        onChange={(e) => {
                          if (scopeRef.current !== scope || operation.current) return;
                          const selected = e.target.checked;
                          setChecked((old) => ({ ...old, [d.id]: selected }));
                        }}
                        className="mt-1"
                      />
                      <span>{l.select}</span>
                    </label>
                    <Button
                      size="sm"
                      variant="primary"
                      disabled={busy || !checked[d.id]}
                      onClick={() => void accept(d)}
                    >
                      {l.confirm}
                    </Button>
                  </div>
                )}
              </article>
            </CardContent>
          </Card>
        ))}
    </PageContainer>
  );
}
