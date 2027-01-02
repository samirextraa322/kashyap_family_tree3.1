'use client';

import { FormEvent, useEffect, useMemo, useRef, useState } from 'react';
import Link from 'next/link';
import { Pencil, Settings } from 'lucide-react';
import { ApplicationSettingDto, ApplicationSettingHistoryDto } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal, formatPlainLabel, isUuid } from '../../lib/format';
import { isFamilyReach, reachChange, reachExample, reachLabel, reachValues } from './family-reach';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../components/ui';
import { isRefusal, plainError } from '../../lib/plain-error';

function formatSettingValue(setting: ApplicationSettingDto, branchNames: Map<string, string>): string {
  if (setting.type === 'BOOLEAN') {
    return setting.value ? 'On' : 'Off';
  }
  if (setting.type === 'STRING_ARRAY') {
    const arr = Array.isArray(setting.value) ? setting.value : [];
    if (arr.length === 0) return 'Off everywhere';
    if (arr.includes('*')) return 'All branches';
    return arr.map((id) => branchNames.get(id) ?? 'Selected branch').join(', ');
  }
  if (isFamilyReach(setting)) return reachLabel(setting, setting.value);
  const num = Number(setting.value);
  const keyLower = `${setting.key} ${setting.labelEnglish}`.toLowerCase();
  if (Number.isFinite(num)) {
    if (setting.type === 'NUMBER') return String(num);
    if (keyLower.includes('people') || keyLower.includes('person') || keyLower.includes('recipient') || keyLower.includes('member') || keyLower.includes('invitee')) {
      return `${num} ${num === 1 ? 'person' : 'people'}`;
    }
    if (keyLower.includes('day')) {
      return `${num} ${num === 1 ? 'day' : 'days'}`;
    }
    if (keyLower.includes('hour')) {
      return `${num} ${num === 1 ? 'hour' : 'hours'}`;
    }
    if (keyLower.includes('minute')) {
      return `${num} ${num === 1 ? 'minute' : 'minutes'}`;
    }
    return String(num);
  }
  return String(setting.value);
}

function formatSingleValue(setting: ApplicationSettingDto, val: unknown, branchNames: Map<string, string>): string {
  if (isFamilyReach(setting)) return reachLabel(setting, val);
  if (val === null || val === undefined) return 'Initial default';
  if (setting.type === 'BOOLEAN') return val === true || val === 'true' ? 'On' : 'Off';
  if (setting.type === 'STRING_ARRAY') {
    const arr = Array.isArray(val) ? val : [];
    if (arr.length === 0) return 'Off everywhere';
    if (arr.includes('*')) return 'All branches';
    return arr.map((id) => branchNames.get(id) ?? 'Selected branch').join(', ');
  }
  return String(val);
}

function getSettingTopic(setting: ApplicationSettingDto): string {
  const key = setting.key.toLowerCase();
  const label = setting.labelEnglish.toLowerCase();
  if (isFamilyReach(setting)) return 'Who sees whom in the family';
  if (key.includes('calendar') || key.includes('event') || key.includes('invite') || label.includes('invitation') || label.includes('audience')) {
    return 'Calendar and invitations';
  }
  if (key.includes('chat') || key.includes('message') || key.includes('group')) {
    return 'Messaging';
  }
  if (key.includes('community') || key.includes('post') || key.includes('moderat')) {
    return 'Community';
  }
  if (key.includes('claim') || key.includes('person') || key.includes('genealogy')) {
    return 'Family records';
  }
  if (key.includes('notif') || key.includes('push') || key.includes('sms')) {
    return 'Notifications';
  }
  return 'General';
}

export default function SettingsPage() {
  const { accessToken, user, isLoading } = useAuth();
  // Answers belong to the account that asked, whichever of its tokens asked.
  const current = useRef(user?.id);
  current.current = user?.id;
  const signedIn = Boolean(accessToken);
  const epoch = useRef(0);
  const [settings, setSettings] = useState<ApplicationSettingDto[]>([]);
  const [branches, setBranches] = useState<Array<{ id: string; nameEnglish: string }>>([]);
  const [selected, setSelected] = useState<ApplicationSettingDto | null>(null);
  const [history, setHistory] = useState<ApplicationSettingHistoryDto | null>(null);
  const [value, setValue] = useState('');
  const [branchMode, setBranchMode] = useState<'none' | 'all' | 'some'>('none');
  const [selectedBranches, setSelectedBranches] = useState<string[]>([]);
  const [reason, setReason] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const permitted = !!user?.roles.some((r) => r === 'SUPER_ADMIN');
  const branchNames = useMemo(() => new Map(branches.map((b) => [b.id.toLowerCase(), b.nameEnglish])), [branches]);

  const loadCatalog = () => {
    if (!accessToken || !permitted) return;
    const request = ++epoch.current;
    const token = accessToken;
    const owner = user?.id;
    setBusy(true);
    setError('');
    ApiClient.applicationSettings<ApplicationSettingDto[]>('', token)
      .then((data) => {
        if (current.current === owner && epoch.current === request) setSettings(data);
      })
      .catch((e: unknown) => {
        if (current.current === owner && epoch.current === request) {
          setError(plainError(e, 'Unable to load settings'));
        }
      })
      .finally(() => {
        if (current.current === owner && epoch.current === request) setBusy(false);
      });
  };

  useEffect(() => {
    setSettings([]);
    setSelected(null);
    setHistory(null);
    setValue('');
    setReason('');
    setError('');
    setBusy(false);
    if (accessToken && permitted) {
      loadCatalog();
      ApiClient.listBranches()
        .then((list) => setBranches(list.map((b) => ({ id: b.id.toLowerCase(), nameEnglish: b.nameEnglish }))))
        .catch(() => setBranches([]));
    }
  }, [user?.id, signedIn, permitted]); // eslint-disable-line react-hooks/exhaustive-deps

  const groupedSettings = useMemo(() => {
    const groups = new Map<string, ApplicationSettingDto[]>();
    for (const s of settings) {
      const topic = getSettingTopic(s);
      const list = groups.get(topic) || [];
      list.push(s);
      groups.set(topic, list);
    }
    return Array.from(groups.entries());
  }, [settings]);

  async function choose(setting: ApplicationSettingDto) {
    if (!accessToken) return;
    const token = accessToken;
    const owner = user?.id;
    const request = ++epoch.current;
    setSelected(setting);
    if (setting.type === 'STRING_ARRAY') {
      const arr = Array.isArray(setting.value) ? setting.value : [];
      if (arr.includes('*')) {
        setBranchMode('all');
        setSelectedBranches([]);
      } else if (arr.length === 0) {
        setBranchMode('none');
        setSelectedBranches([]);
      } else {
        setBranchMode('some');
        setSelectedBranches(arr.map((id) => id.toLowerCase()));
      }
      setValue('');
    } else {
      setValue(String(setting.value));
    }
    setReason('');
    setHistory(null);
    setError('');
    setSaved(false);
    setBusy(true);
    try {
      const data = await ApiClient.applicationSettings<ApplicationSettingHistoryDto>(
        `/${setting.key}/history`,
        token,
      );
      if (current.current === owner && epoch.current === request) setHistory(data);
    } catch (e) {
      if (current.current === owner && epoch.current === request) setError(`The change history could not be loaded. ${plainError(e, '')}`.trim());
    } finally {
      if (current.current === owner && epoch.current === request) setBusy(false);
    }
  }

  async function save(e: FormEvent) {
    e.preventDefault();
    if (!accessToken || !selected) return;
    const token = accessToken;
    const owner = user?.id;
    const request = ++epoch.current;
    const setting = selected;
    setBusy(true);
    setError('');
    setSaved(false);
    setHistory(null);
    const parsedValue =
      setting.type === 'BOOLEAN'
        ? value === 'true'
        : setting.type === 'STRING_ARRAY'
          ? branchMode === 'all'
            ? ['*']
            : branchMode === 'none'
              ? []
              : selectedBranches
          : Number(value);
    const reread = () => Promise.all([
      ApiClient.applicationSettings<ApplicationSettingDto[]>('', token),
      ApiClient.applicationSettings<ApplicationSettingHistoryDto>(`/${setting.key}/history`, token),
    ]);
    const show = (catalog: ApplicationSettingDto[], h: ApplicationSettingHistoryDto) => {
      setSettings(catalog);
      setSelected(catalog.find((s) => s.key === setting.key)!);
      setHistory(h);
    };
    try {
      await ApiClient.applicationSettings<ApplicationSettingDto>(`/${setting.key}`, token, 'PATCH', {
        value: parsedValue,
        version: setting.version,
        reason,
      });
    } catch (err) {
      // Not saved, or not known: the panel stays with what was typed, beside the value the server has now.
      const status = (err as { status?: number }).status;
      let problem = !isRefusal(err)
        ? 'We did not get an answer, so we cannot tell whether it was saved.'
        : status === 409
          ? 'Not saved: someone else changed this setting first.'
          : `Not saved: ${plainError(err)}.`.replace(/\.\.$/, '.');
      try {
        const [catalog, h] = await reread();
        if (current.current !== owner || epoch.current !== request) return;
        show(catalog, h);
        problem += ' The current value is shown above: check it before saving again.';
      } catch {
        problem += ' Close this and open the page again to see the current value.';
      }
      if (current.current === owner && epoch.current === request) {
        setError(problem);
        setBusy(false);
      }
      return;
    }
    try {
      const [catalog, h] = await reread();
      if (current.current === owner && epoch.current === request) {
        show(catalog, h);
        setValue(String(catalog.find((s) => s.key === setting.key)!.value));
        setReason('');
        setSaved(true);
      }
    } catch {
      if (current.current === owner && epoch.current === request) {
        setReason('');
        setError('Saved, but the new value could not be loaded. Close this and open the page again.');
      }
    } finally {
      if (current.current === owner && epoch.current === request) setBusy(false);
    }
  }

  async function older() {
    if (!accessToken || !selected || !history?.nextBefore) return;
    const token = accessToken;
    const owner = user?.id;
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
      if (current.current === owner && epoch.current === request) {
        setHistory((old) => ({
          items: [...(old?.items ?? []), ...data.items],
          nextBefore: data.nextBefore,
        }));
      }
    } catch (e) {
      if (current.current === owner && epoch.current === request) setError(`Older history could not be loaded. ${plainError(e, '')}`.trim());
    } finally {
      if (current.current === owner && epoch.current === request) setBusy(false);
    }
  }

  const close = () => {
    setSelected(null);
    // What was said about one setting does not belong to the list.
    setError('');
  };

  if (isLoading) {
    return (
      <PageContainer width="reading" aria-label="Loading settings">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-40 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login" className="font-medium underline">
            Sign in
          </Link>{' '}
          to view application settings.
        </Alert>
      </PageContainer>
    );
  }
  if (!permitted) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">Only a Super Admin can see or change these settings.</Alert>
      </PageContainer>
    );
  }

  const nextArrayValue = branchMode === 'all' ? ['*'] : branchMode === 'none' ? [] : selectedBranches;
  const unchanged = selected
    ? selected.type === 'BOOLEAN'
      ? (value === 'true') === selected.value
      : selected.type === 'STRING_ARRAY'
        ? JSON.stringify([...nextArrayValue].sort()) ===
          JSON.stringify((Array.isArray(selected.value) ? [...selected.value] : []).map((s) => s.toLowerCase()).sort())
        : Number(value) === selected.value
    : true;

  const isDirty = Boolean(selected && (!unchanged || reason.trim()));

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Account"
        title="Application settings"
        description="Limits apply to new or replaced invitation lists. Existing rosters remain. Policy changes require a fresh genealogy preview."
      />

      {error && !selected && (
        <ErrorState title="Could not load settings" message={error} onRetry={loadCatalog} />
      )}

      {busy && settings.length === 0 ? (
        <div className="space-y-3" aria-label="Loading settings list">
          <Skeleton className="h-24 w-full rounded-xl" />
          <Skeleton className="h-24 w-full rounded-xl" />
        </div>
      ) : settings.length === 0 ? (
        <EmptyState
          icon={Settings}
          title="No configurable settings"
          description="Platform limits and switches returned by the API will appear here grouped by topic."
        />
      ) : (
        <div className="space-y-6">
          {groupedSettings.map(([topic, items]) => (
            <section key={topic} aria-label={topic} className="space-y-3">
              <h2 className="text-sm font-semibold uppercase tracking-wide text-slate-600">
                {topic}
              </h2>
              <div className="space-y-2.5">
                {items.map((s) => (
                  <Card key={s.key} className="transition-colors hover:border-maroon-300">
                    <CardContent className="flex flex-col gap-3 p-4 sm:flex-row sm:items-center sm:justify-between">
                      <div className="min-w-0 space-y-1">
                        <div className="flex flex-wrap items-center gap-2">
                          <h3 className="break-words text-sm font-semibold text-slate-900">
                            {s.labelEnglish}
                          </h3>
                        </div>
                        <p className="break-words text-xs text-slate-600">{s.descriptionEnglish}</p>
                      </div>
                      <div className="flex flex-wrap items-center gap-2.5 sm:shrink-0">
                        <Badge
                          variant={
                            s.type === 'BOOLEAN'
                              ? s.value
                                ? 'success'
                                : 'neutral'
                              : 'maroon'
                          }
                        >
                          {formatSettingValue(s, branchNames)}
                        </Badge>
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => void choose(s)}
                        >
                          <Pencil className="h-3.5 w-3.5" aria-hidden="true" />
                          <span>Edit</span>
                        </Button>
                      </div>
                    </CardContent>
                  </Card>
                ))}
              </div>
            </section>
          ))}
        </div>
      )}

      {/* Edit Setting Side Panel with history */}
      <Dialog
        open={Boolean(selected)}
        onClose={close}
        title={selected?.labelEnglish || 'Edit setting'}
        description={selected?.descriptionEnglish}
        variant="drawer"
        size="md"
        isDirty={isDirty}
      >
        {selected && (
          <div className="space-y-6">
            <form onSubmit={save} className="space-y-4">
              <div className="rounded-lg bg-slate-50 p-3 text-xs text-slate-600">
                Current value:{' '}
                <strong className="text-slate-900">{formatSettingValue(selected, branchNames)}</strong>
              </div>

              <Field label="New value" htmlFor="setting-new-value">
                {selected.type === 'BOOLEAN' ? (
                  <Select
                    id="setting-new-value"
                    value={value}
                    disabled={busy}
                    onChange={(e) => setValue(e.target.value)}
                  >
                    <option value="false">Off</option>
                    <option value="true">On</option>
                  </Select>
                ) : selected.type === 'STRING_ARRAY' ? (
                  <div className="space-y-3">
                    <Select
                      id="setting-new-value"
                      value={branchMode}
                      disabled={busy}
                      onChange={(e) => setBranchMode(e.target.value as 'none' | 'all' | 'some')}
                    >
                      <option value="none">Off everywhere</option>
                      <option value="all">All branches</option>
                      <option value="some">Choose branches</option>
                    </Select>
                    {branchMode === 'some' && (
                      <div className="space-y-1.5 rounded-xl bg-[#FAF8F5] p-3">
                        {branches.length === 0 ? (
                          <p className="text-xs text-slate-500">No branches available.</p>
                        ) : (
                          branches.map((branch) => {
                            const checked = selectedBranches.includes(branch.id);
                            return (
                              <label key={branch.id} className="flex min-h-[44px] items-center gap-2 text-sm text-slate-800 sm:min-h-0">
                                <input
                                  type="checkbox"
                                  checked={checked}
                                  disabled={busy}
                                  onChange={(e) =>
                                    setSelectedBranches((prev) =>
                                      e.target.checked
                                        ? [...prev, branch.id]
                                        : prev.filter((id) => id !== branch.id),
                                    )
                                  }
                                />
                                <span>{branch.nameEnglish}</span>
                              </label>
                            );
                          })
                        )}
                      </div>
                    )}
                  </div>
                ) : isFamilyReach(selected) ? (
                  <Select
                    id="setting-new-value"
                    value={value}
                    disabled={busy}
                    aria-describedby="setting-reach-example"
                    onChange={(e) => setValue(e.target.value)}
                  >
                    {reachValues(selected, settings).map((n) => (
                      <option key={n} value={String(n)}>
                        {reachLabel(selected, n)}
                      </option>
                    ))}
                  </Select>
                ) : (
                  <Input
                    id="setting-new-value"
                    type="number"
                    required
                    step={selected.type === 'NUMBER' ? '0.01' : '1'}
                    min={selected.minimum}
                    max={selected.maximum}
                    value={value}
                    disabled={busy}
                    onChange={(e) => setValue(e.target.value)}
                  />
                )}
              </Field>

              {isFamilyReach(selected) && (
                <div className="space-y-3">
                  <p id="setting-reach-example" className="text-sm text-slate-700">
                    {reachExample(selected, Number(value))}
                  </p>
                  {reachChange(selected, Number(value)) && (
                    <Alert variant="warning">
                      {reachChange(selected, Number(value))} It counts as soon as you save.
                    </Alert>
                  )}
                </div>
              )}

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

              <p className="text-xs text-slate-600">
                {formatSingleValue(selected, selected.value, branchNames)} →{' '}
                {formatSingleValue(selected, selected.type === 'STRING_ARRAY' ? nextArrayValue : value || null, branchNames)}
              </p>

              {error && <Alert variant="error">{error}</Alert>}
              {saved && <Alert variant="success">Saved. The change is in the history below.</Alert>}

              <div className="flex justify-end gap-2">
                <Button variant="outline" size="sm" onClick={close}>
                  Cancel
                </Button>
                <Button
                  variant="primary"
                  size="sm"
                  type="submit"
                  disabled={busy || unchanged || reason.trim().length < 10}
                >
                  Save change
                </Button>
              </div>
            </form>

            {history && (
              <section
                aria-label="Setting history"
                className="space-y-3 border-t border-[#EDE3CF] pt-5"
              >
                <h3 className="text-sm font-semibold text-slate-900">Change history</h3>
                {history.items.length === 0 ? (
                  <p className="text-xs text-slate-500">No changes recorded yet.</p>
                ) : (
                  history.items.map((r) => (
                    <div
                      key={r.version}
                      className="space-y-1 rounded-xl bg-[#FAF8F5] p-3 text-sm"
                    >
                      <p className="text-xs font-semibold text-slate-900">
                        {formatSingleValue(selected, r.oldValue, branchNames)} →{' '}
                        {formatSingleValue(selected, r.newValue, branchNames)}
                      </p>
                      <p className="whitespace-pre-wrap break-words text-xs text-slate-700">{r.reason}</p>
                      <p className="text-[11px] text-slate-500">
                        {r.actorId && !isUuid(r.actorId)
                          ? r.actorId
                          : r.actorId
                          ? 'Administrator'
                          : 'Initial system default'}{' '}
                        · {formatDateTimeNepal(r.changedAt)}
                      </p>
                    </div>
                  ))
                )}
                {history.nextBefore && (
                  <Button size="sm" variant="outline" disabled={busy} onClick={() => void older()}>
                    Older history
                  </Button>
                )}
              </section>
            )}
          </div>
        )}
      </Dialog>
    </PageContainer>
  );
}
