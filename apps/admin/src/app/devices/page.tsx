'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { Laptop, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { formatDateTimeNepal } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  Dialog,
  EmptyState,
  ErrorState,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../../components/ui';
import { apiFetch } from '../../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
type Device = {
  id: string;
  platform: string;
  label: string | null;
  createdAt: string;
  expiresAt: string;
  isCurrent: boolean;
};

export default function DevicesPage() {
  const { accessToken, isLoading } = useAuth();
  const [items, setItems] = useState<Device[]>([]);
  const [next, setNext] = useState<string | null>(null);
  const [selected, setSelected] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [loadedToken, setLoadedToken] = useState<string | null>(null);
  const generation = useRef(0);
  const controller = useRef<AbortController | null>(null);

  const load = useCallback(
    async (cursor?: string) => {
      if (!accessToken || isLoading) return;
      controller.current?.abort();
      const abort = new AbortController();
      controller.current = abort;
      const epoch = ++generation.current;
      setItems([]);
      setNext(null);
      setSelected(null);
      setBusy(true);
      setMessage('');
      try {
        const response = await apiFetch(
          `${API}/auth/sessions${cursor ? `?cursor=${encodeURIComponent(cursor)}` : ''}`,
          { headers: { Authorization: `Bearer ${accessToken}` }, cache: 'no-store', signal: abort.signal },
        );
        if (!response.ok) throw Error();
        const data = await response.json();
        if (!Array.isArray(data.items)) throw Error();
        if (epoch === generation.current) {
          setItems(data.items);
          setNext(data.nextCursor);
          setLoadedToken(accessToken);
        }
      } catch {
        if (epoch === generation.current && !abort.signal.aborted) {
          setMessage('Device list unavailable. Refresh to retry.');
        }
      } finally {
        if (epoch === generation.current) setBusy(false);
      }
    },
    [accessToken, isLoading],
  );

  useEffect(() => {
    setItems([]);
    setNext(null);
    setSelected(null);
    setMessage('');
    setBusy(false);
    void load();
    return () => {
      generation.current++;
      controller.current?.abort();
    };
  }, [accessToken, isLoading, load]);

  async function revoke() {
    if (!selected || !accessToken || busy) return;
    const epoch = ++generation.current;
    controller.current?.abort();
    const abort = new AbortController();
    controller.current = abort;
    setBusy(true);
    setMessage('');
    try {
      const response = await apiFetch(`${API}/auth/sessions/${selected}/revoke`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${accessToken}` },
        cache: 'no-store',
        signal: abort.signal,
      });
      if (!response.ok) throw Error();
      if (epoch === generation.current) await load();
    } catch {
      if (epoch === generation.current && !abort.signal.aborted) {
        setItems([]);
        setNext(null);
        setSelected(null);
        setMessage('Action unconfirmed. Refresh the list before retrying.');
      }
    } finally {
      if (epoch === generation.current) setBusy(false);
    }
  }

  return (
    <PageContainer width="reading">
      <section aria-label="My devices" className="space-y-6">
        <PageHeader
        eyebrow="Account"
        title="My devices"
        description="Review recorded sessions and sign out another device. Device labels are supplied by the client and do not prove device identity."
        actions={
          <Button
            size="sm"
            variant="outline"
            disabled={busy || !accessToken || isLoading}
            onClick={() => void load()}
          >
            <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
            Refresh devices
          </Button>
        }
      />

      {!accessToken && !isLoading && <Alert variant="error">Sign in required.</Alert>}
      {message && (
        <ErrorState
          title="Could not load devices"
          message={message}
          onRetry={() => void load()}
        />
      )}

      {busy && items.length === 0 && (
        <div className="space-y-3" aria-label="Loading devices">
          <Skeleton className="h-20 w-full rounded-xl" />
          <Skeleton className="h-20 w-full rounded-xl" />
        </div>
      )}

      {!busy && accessToken && !message && items.length === 0 && (
        <EmptyState
          icon={Laptop}
          title="No active sessions found"
          description="Signed-in browsers and devices for your account will appear here."
        />
      )}

      <div className="space-y-3">
        {(loadedToken === accessToken ? items : []).map((device) => (
          <Card key={device.id}>
            <CardContent>
              <article
                aria-label={`${device.platform} ${device.label || ''}`}
                className="flex flex-wrap items-start justify-between gap-3"
              >
                <div className="min-w-0 space-y-1 text-sm">
                  <h2 className="break-words font-semibold text-slate-900">
                    {device.platform} — {device.label || 'Device'}
                  </h2>
                  <p className="text-xs text-slate-600">
                    Created: {formatDateTimeNepal(device.createdAt)}
                  </p>
                  <p className="text-xs text-slate-600">
                    Expires: {formatDateTimeNepal(device.expiresAt)}
                  </p>
                </div>
                {device.isCurrent ? (
                  <Badge variant="success">This device</Badge>
                ) : (
                  <Button
                    size="sm"
                    variant="danger"
                    disabled={busy}
                    onClick={() => setSelected(device.id)}
                  >
                    Sign out device
                  </Button>
                )}
              </article>
            </CardContent>
          </Card>
        ))}
      </div>

      {next && loadedToken === accessToken && (
        <Button size="sm" variant="outline" disabled={busy} onClick={() => void load(next)}>
          Next devices
        </Button>
      )}

      <Dialog
        open={Boolean(selected && loadedToken === accessToken)}
        onClose={() => setSelected(null)}
        title="Sign out this device?"
        description="The selected other device will need to sign in again."
        variant="dialog"
        size="sm"
        footer={
          <>
            <Button size="sm" variant="outline" disabled={busy} onClick={() => setSelected(null)}>
              Cancel
            </Button>
            <Button size="sm" variant="danger" disabled={busy} onClick={() => void revoke()}>
              Confirm sign out
            </Button>
          </>
        }
      >
        <Alert variant="warning">
          This ends the selected session immediately and requires signing in again on that device.
        </Alert>
      </Dialog>
      </section>
    </PageContainer>
  );
}
