'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { ApplicationSettingDto, ApplicationSettingHistoryDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, SessionRefreshError } from '../../lib/api-client';
import {
  Alert,
  Badge,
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
  Textarea,
} from '../../components/ui';

export default function SettingsPage() {
  const { accessToken, user, isLoading } = useAuth();
  const current = useRef(accessToken);
  current.current = accessToken;
  const epoch = useRef(0);
  const [settings, setSettings] = useState<ApplicationSettingDto[]>([]);
  const [selected, setSelected] = useState<ApplicationSettingDto | null>(null);
  const [history, setHistory] = useState<ApplicationSettingHistoryDto | null>(null);
  const [value, setValue] = useState('');
  const [reason, setReason] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const permitted = !!user?.roles.some((r) => r === 'SUPER_ADMIN');

  useEffect(() => {
    const request = ++epoch.current;
    setSettings([]);
    setSelected(null);
    setHistory(null);
    setValue('');
    setReason('');
    setError('');
    setBusy(false);
    if (!accessToken || !permitted) return;
    const token = accessToken;
    setBusy(true);
    ApiClient.applicationSettings<ApplicationSettingDto[]>('', token)
      .then((data) => {
        if (current.current === token && epoch.current === request) setSettings(data);
      })
      .catch((e) => {
        if (current.current === token && epoch.current === request) setError(e.message);
      })
      .finally(() => {
        if (current.current === token && epoch.current === request) setBusy(false);
      });
  }, [accessToken, permitted]);

  async function choose(setting: ApplicationSettingDto) {
    if (!accessToken) return;
    const token = accessToken;
    const request = ++epoch.current;
    setSelected(setting);
    setValue(String(setting.value));
    setReason('');
    setHistory(null);
    setError('');
    setBusy(true);
    try {
      const data = await ApiClient.applicationSettings<ApplicationSettingHistoryDto>(
        `/${setting.key}/history`,
        token,
      );
      if (current.current === token && epoch.current === request) setHistory(data);
    } catch (e) {
      if (current.current === token && epoch.current === request) setError((e as Error).message);
    } finally {
      if (current.current === token && epoch.current === request) setBusy(false);
    }
  }

  async function save(e: FormEvent) {
    e.preventDefault();
    if (!accessToken || !selected) return;
    const token = accessToken;
    const request = ++epoch.current;
    const setting = selected;
    setBusy(true);
    setError('');
    setHistory(null);
    const parsedValue = setting.type === 'BOOLEAN' ? value === 'true' : Number(value);
    try {
      await ApiClient.applicationSettings<ApplicationSettingDto>(`/${setting.key}`, token, 'PATCH', {
        value: parsedValue,
        version: setting.version,
        reason,
      });
      const [catalog, h] = await Promise.all([
        ApiClient.applicationSettings<ApplicationSettingDto[]>('', token),
        ApiClient.applicationSettings<ApplicationSettingHistoryDto>(`/${setting.key}/history`, token),
      ]);
      if (current.current === token && epoch.current === request) {
        setSettings(catalog);
        const updated = catalog.find((s) => s.key === setting.key)!;
        setSelected(updated);
        setValue(String(updated.value));
        setReason('');
        setHistory(h);
      }
    } catch (err) {
      if (current.current === token && epoch.current === request) {
        setError((err as Error).message);
        setSelected(null);
        setReason('');
        setValue('');
        setSettings([]);
        try {
          const catalog = await ApiClient.applicationSettings<ApplicationSettingDto[]>('', token);
          if (current.current === token && epoch.current === request) setSettings(catalog);
        } catch {}
        if (err instanceof SessionRefreshError && err.status === 409) {
          setError('Setting changed; select it again and review before saving.');
        }
      }
    } finally {
      if (current.current === token && epoch.current === request) setBusy(false);
    }
  }

  async function older() {
    if (!accessToken || !selected || !history?.nextBefore) return;
    const token = accessToken;
    const request = ++epoch.current;
    const key = selected.key;
    const cursor = history.nextBefore;
    setBusy(true);
    setError('');
    try {
      const data = await ApiClient.applicationSettings<ApplicationSettingHistoryDto>(
        `/${key}/history?before=${cursor}`,
        token,
      );
      if (current.current === token && epoch.current === request) {
        setHistory((old) => ({
          items: [...(old?.items ?? []), ...data.items],
          nextBefore: data.nextBefore,
        }));
      }
    } catch (e) {
      if (current.current === token && epoch.current === request) setError((e as Error).message);
    } finally {
      if (current.current === token && epoch.current === request) setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-3xl space-y-4">
        <Skeleton className="h-8 w-56" />
        <Skeleton className="h-32 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return (
      <Alert variant="info">
        <Link href="/login" className="font-medium underline">
          Sign in
        </Link>{' '}
        to view application settings.
      </Alert>
    );
  }
  if (!permitted) {
    return <Alert variant="warning">Super Admin authority required.</Alert>;
  }

  const unchanged = selected
    ? selected.type === 'BOOLEAN'
      ? (value === 'true') === selected.value
      : Number(value) === selected.value
    : true;

  return (
    <section className="max-w-3xl space-y-6">
      <PageHeader
        eyebrow="Account"
        title="Application settings"
        description="Limits apply to new or replaced invitation lists. Existing rosters remain. Policy changes require a fresh genealogy preview."
      />

      <div className="space-y-2">
        {settings.map((s) => (
          <button
            key={s.key}
            type="button"
            disabled={busy}
            onClick={() => void choose(s)}
            className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-slate-200 bg-white px-4 py-3 text-left text-sm hover:border-maroon-400 disabled:opacity-50"
          >
            <span className="font-medium text-slate-900">{s.labelEnglish}</span>
            <span className="flex items-center gap-2">
              <Badge variant="neutral">{String(s.value)}</Badge>
              <Badge variant="maroon">v{s.version}</Badge>
            </span>
          </button>
        ))}
      </div>

      {selected && (
        <Card>
          <CardHeader>
            <CardTitle>{selected.labelEnglish}</CardTitle>
          </CardHeader>
          <CardContent>
            <form onSubmit={save} className="space-y-4">
              <p className="text-sm text-slate-600">{selected.descriptionEnglish}</p>
              <p className="text-xs text-slate-500">
                Current value: <strong>{String(selected.value)}</strong> · v{selected.version}
              </p>
              <Field label="New value" htmlFor="setting-new-value">
                {selected.type === 'BOOLEAN' ? (
                  <Select
                    id="setting-new-value"
                    value={value}
                    disabled={busy}
                    onChange={(e) => setValue(e.target.value)}
                  >
                    <option value="false">false</option>
                    <option value="true">true</option>
                  </Select>
                ) : (
                  <Input
                    id="setting-new-value"
                    type="number"
                    required
                    step="1"
                    min={selected.minimum}
                    max={selected.maximum}
                    value={value}
                    disabled={busy}
                    onChange={(e) => setValue(e.target.value)}
                  />
                )}
              </Field>
              <Field
                label="Change reason"
                htmlFor="setting-change-reason"
                required
                hint="Minimum 10 characters."
              >
                <Textarea
                  id="setting-change-reason"
                  required
                  minLength={10}
                  maxLength={1000}
                  value={reason}
                  disabled={busy}
                  onChange={(e) => setReason(e.target.value)}
                />
              </Field>
              <p className="font-mono text-xs text-slate-600">
                {String(selected.value)} → {value || '—'}
              </p>
              <Button
                variant="primary"
                type="submit"
                disabled={busy || unchanged || reason.trim().length < 10}
              >
                Save change
              </Button>
            </form>
          </CardContent>
        </Card>
      )}

      {error && <Alert variant="error">{error}</Alert>}

      {history && (
        <section aria-label="Setting history" className="space-y-3">
          <h2 className="text-base font-semibold text-slate-900">Change history</h2>
          {history.items.map((r) => (
            <Card key={r.version}>
              <CardContent className="space-y-1 text-sm">
                <p className="font-mono text-xs font-semibold text-slate-900">
                  v{r.version}: {r.oldValue === null ? '—' : String(r.oldValue)} →{' '}
                  {String(r.newValue)}
                </p>
                <p className="whitespace-pre-wrap text-slate-700">{r.reason}</p>
                <p className="text-xs text-slate-500">
                  {r.actorId || 'Initial system default'} ·{' '}
                  {new Date(r.changedAt).toLocaleString()}
                </p>
              </CardContent>
            </Card>
          ))}
          {history.nextBefore && (
            <Button size="sm" variant="outline" disabled={busy} onClick={() => void older()}>
              Older history
            </Button>
          )}
        </section>
      )}
    </section>
  );
}
