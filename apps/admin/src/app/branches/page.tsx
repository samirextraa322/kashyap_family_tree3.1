'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import {
  BranchAdministrationDto,
  BranchAdministrationHistoryDto,
  BranchAdministrationPageDto,
  BranchGenerationDto,
  Role,
} from '@kashyap/contracts';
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
  EmptyState,
  Field,
  Input,
  PageHeader,
  Skeleton,
  Textarea,
} from '../../components/ui';

const empty = {
  code: '',
  nameNepali: '',
  nameEnglish: '',
  description: '',
  moolGhar: '',
  kuldevata: '',
  generation: '1',
  reason: '',
};
type Mode = 'BRANCH_CREATE' | 'BRANCH_EDIT' | 'GENERATION_CREATE' | 'GENERATION_EDIT';

export default function BranchesPage() {
  const { accessToken, user, isLoading } = useAuth();
  const tokenRef = useRef(accessToken);
  const epoch = useRef(0);
  tokenRef.current = accessToken;
  const permitted = !!user?.roles.includes(Role.SUPER_ADMIN);
  const [catalog, setCatalog] = useState<BranchAdministrationPageDto>({ items: [], nextAfter: null });
  const [branch, setBranch] = useState<BranchAdministrationDto | null>(null);
  const [generations, setGenerations] = useState<BranchGenerationDto[]>([]);
  const [generation, setGeneration] = useState<BranchGenerationDto | null>(null);
  const [mode, setMode] = useState<Mode | null>(null);
  const [form, setForm] = useState(empty);
  const [history, setHistory] = useState<BranchAdministrationHistoryDto | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const valid = (token: string, request: number) =>
    tokenRef.current === token && epoch.current === request;

  function clearSelection() {
    setBranch(null);
    setGeneration(null);
    setGenerations([]);
    setMode(null);
    setForm(empty);
    setHistory(null);
  }

  useEffect(() => {
    const request = ++epoch.current;
    clearSelection();
    setCatalog({ items: [], nextAfter: null });
    setBusy(false);
    setError('');
    if (!accessToken || !permitted) return;
    const token = accessToken;
    setBusy(true);
    ApiClient.branchAdministration<BranchAdministrationPageDto>('', token)
      .then((data) => {
        if (valid(token, request)) setCatalog(data);
      })
      .catch((e: unknown) => {
        if (valid(token, request)) setError(e instanceof Error ? e.message : 'Unable to load branches');
      })
      .finally(() => {
        if (valid(token, request)) setBusy(false);
      });
  }, [accessToken, permitted]);

  async function chooseBranch(item: BranchAdministrationDto) {
    if (!accessToken) return;
    const token = accessToken;
    const request = ++epoch.current;
    clearSelection();
    setBusy(true);
    setError('');
    try {
      const [g, h] = await Promise.all([
        ApiClient.branchAdministration<BranchGenerationDto[]>(`/${item.id}/generations`, token),
        ApiClient.branchAdministration<BranchAdministrationHistoryDto>(`/${item.id}/history`, token),
      ]);
      if (valid(token, request)) {
        setBranch(item);
        setGenerations(g);
        setHistory(h);
        setMode('BRANCH_EDIT');
        setForm({
          ...empty,
          ...item,
          description: item.description || '',
          moolGhar: item.moolGhar || '',
          kuldevata: item.kuldevata || '',
        });
      }
    } catch (e: unknown) {
      if (valid(token, request)) setError(e instanceof Error ? e.message : 'Request failed');
    } finally {
      if (valid(token, request)) setBusy(false);
    }
  }

  async function chooseGeneration(item: BranchGenerationDto) {
    if (!accessToken || !branch) return;
    const token = accessToken;
    const request = ++epoch.current;
    setGeneration(null);
    setMode(null);
    setHistory(null);
    setBusy(true);
    setError('');
    try {
      const h = await ApiClient.branchAdministration<BranchAdministrationHistoryDto>(
        `/${branch.id}/generations/${item.generation}/history`,
        token,
      );
      if (valid(token, request)) {
        setGeneration(item);
        setHistory(h);
        setMode('GENERATION_EDIT');
        setForm({
          ...empty,
          ...item,
          generation: String(item.generation),
          description: item.description || '',
        });
      }
    } catch (e: unknown) {
      if (valid(token, request)) setError(e instanceof Error ? e.message : 'Request failed');
    } finally {
      if (valid(token, request)) setBusy(false);
    }
  }

  function create(next: Mode) {
    ++epoch.current;
    setMode(next);
    setGeneration(null);
    setHistory(null);
    setForm(empty);
    setError('');
    if (next === 'BRANCH_CREATE') {
      setBranch(null);
      setGenerations([]);
    }
  }

  async function save(e: FormEvent) {
    e.preventDefault();
    if (!accessToken || !mode) return;
    const token = accessToken;
    const request = ++epoch.current;
    setBusy(true);
    setError('');
    const gen = mode.startsWith('GENERATION');
    const createMode = mode.endsWith('CREATE');
    const path = gen
      ? `/${branch!.id}/generations${createMode ? '' : `/${generation!.generation}`}`
      : createMode
      ? ''
      : `/${branch!.id}`;
    const body = {
      nameNepali: form.nameNepali,
      nameEnglish: form.nameEnglish,
      description: form.description || null,
      reason: form.reason,
      ...(gen
        ? createMode
          ? { generation: Number(form.generation) }
          : { version: generation!.version }
        : {
            moolGhar: form.moolGhar || null,
            kuldevata: form.kuldevata || null,
            ...(createMode ? { code: form.code } : { version: branch!.version }),
          }),
    };
    try {
      const result = await ApiClient.branchAdministration<BranchAdministrationDto | BranchGenerationDto>(
        path,
        token,
        createMode ? 'POST' : 'PATCH',
        body,
      );
      const branchId = gen ? branch!.id : (result as BranchAdministrationDto).id;
      const historyPath = gen
        ? `/${branchId}/generations/${(result as BranchGenerationDto).generation}/history`
        : `/${branchId}/history`;
      const [c, g, h] = await Promise.all([
        ApiClient.branchAdministration<BranchAdministrationPageDto>('', token),
        ApiClient.branchAdministration<BranchGenerationDto[]>(`/${branchId}/generations`, token),
        ApiClient.branchAdministration<BranchAdministrationHistoryDto>(historyPath, token),
      ]);
      if (valid(token, request)) {
        setCatalog(c);
        setGenerations(g);
        setHistory(h);
        setForm((old) => ({ ...old, reason: '' }));
        if (gen) {
          setGeneration(result as BranchGenerationDto);
          setMode('GENERATION_EDIT');
        } else {
          setBranch(result as BranchAdministrationDto);
          setMode('BRANCH_EDIT');
        }
      }
    } catch (e: unknown) {
      if (valid(token, request)) {
        clearSelection();
        setCatalog({ items: [], nextAfter: null });
        setError(e instanceof Error ? e.message : 'Request failed');
        if (e instanceof SessionRefreshError && e.status === 409) {
          setError('Record changed; select it again and review.');
        }
        try {
          const c = await ApiClient.branchAdministration<BranchAdministrationPageDto>('', token);
          if (valid(token, request)) setCatalog(c);
        } catch {}
      }
    } finally {
      if (valid(token, request)) setBusy(false);
    }
  }

  async function moreBranches() {
    if (!accessToken || !catalog.nextAfter) return;
    const token = accessToken;
    const request = ++epoch.current;
    setBusy(true);
    setError('');
    try {
      const c = await ApiClient.branchAdministration<BranchAdministrationPageDto>(
        `?after=${catalog.nextAfter}`,
        token,
      );
      if (valid(token, request)) {
        setCatalog((old) => ({ items: [...old.items, ...c.items], nextAfter: c.nextAfter }));
      }
    } catch (e: unknown) {
      if (valid(token, request)) setError(e instanceof Error ? e.message : 'Request failed');
    } finally {
      if (valid(token, request)) setBusy(false);
    }
  }

  async function older() {
    if (!accessToken || !branch || !history?.nextBefore) return;
    const token = accessToken;
    const request = ++epoch.current;
    setBusy(true);
    setError('');
    const path = `/${branch.id}${generation ? `/generations/${generation.generation}` : ''}/history?before=${history.nextBefore}`;
    try {
      const h = await ApiClient.branchAdministration<BranchAdministrationHistoryDto>(path, token);
      if (valid(token, request)) {
        setHistory((old) => ({ items: [...(old?.items || []), ...h.items], nextBefore: h.nextBefore }));
      }
    } catch (e: unknown) {
      if (valid(token, request)) setError(e instanceof Error ? e.message : 'Request failed');
    } finally {
      if (valid(token, request)) setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-4xl space-y-4">
        <Skeleton className="h-8 w-64" />
        <Skeleton className="h-24 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return (
      <Alert variant="info">
        <Link href="/login?next=/branches" className="font-medium underline">
          Sign in
        </Link>{' '}
        to manage branches and generations.
      </Alert>
    );
  }
  if (!permitted) {
    return <Alert variant="warning">Super Admin authority required.</Alert>;
  }

  const gen = mode?.startsWith('GENERATION');

  return (
    <section className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="Branch and generation administration"
        description="Manage branch details and generation labels."
        actions={
          <Button variant="primary" disabled={busy} onClick={() => create('BRANCH_CREATE')}>
            New branch
          </Button>
        }
      />

      <Alert variant="info">
        To transfer a person between branches or update relationships, use{' '}
        <Link href="/change-requests" className="font-medium underline">
          Review genealogy change requests
        </Link>
        .
      </Alert>

      {error && <Alert variant="error">{error}</Alert>}
      {busy && <Alert variant="info">Loading...</Alert>}

      <div className="space-y-2">
        {catalog.items.length === 0 && !busy && !error && (
          <EmptyState
            title="No branches configured"
            description="Create a branch to begin managing generation labels."
          />
        )}
        {catalog.items.map((b) => (
          <button
            key={b.id}
            type="button"
            disabled={busy}
            onClick={() => void chooseBranch(b)}
            className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-slate-200 bg-white px-4 py-3 text-left text-sm transition hover:border-maroon-400 disabled:opacity-50"
          >
            <span>
              <span lang="ne" className="font-semibold text-slate-900">
                {b.nameNepali}
              </span>{' '}
              <span className="text-slate-600">({b.nameEnglish})</span>
            </span>
            <span className="flex items-center gap-2">
              <Badge variant="neutral">{b.code}</Badge>
              <Badge variant="maroon">v{b.version}</Badge>
            </span>
          </button>
        ))}
      </div>

      {catalog.nextAfter && (
        <Button disabled={busy} onClick={() => void moreBranches()}>
          More branches
        </Button>
      )}

      {branch && (
        <Card>
          <CardHeader className="flex flex-wrap items-center justify-between gap-2">
            <CardTitle>{branch.code}: Generations</CardTitle>
            <Button size="sm" disabled={busy} onClick={() => create('GENERATION_CREATE')}>
              Add generation label
            </Button>
          </CardHeader>
          <CardContent>
            <section aria-label="Branch generations" className="space-y-2">
              {generations.map((g) => (
                <button
                  key={g.generation}
                  type="button"
                  disabled={busy}
                  onClick={() => void chooseGeneration(g)}
                  className="flex w-full flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-left text-sm hover:border-maroon-400 disabled:opacity-50"
                >
                  <span>
                    <span className="font-semibold">{g.generation}:</span>{' '}
                    <span lang="ne">{g.nameNepali}</span> ({g.nameEnglish})
                  </span>
                  <Badge variant="neutral">v{g.version}</Badge>
                </button>
              ))}
              {!generations.length && (
                <p className="text-sm text-slate-600">No generation labels configured.</p>
              )}
            </section>
          </CardContent>
        </Card>
      )}

      {mode && (
        <Card>
          <CardHeader>
            <CardTitle>{gen ? 'Generation label' : 'Branch details'}</CardTitle>
          </CardHeader>
          <CardContent>
            <form onSubmit={save} className="space-y-4">
              {mode === 'BRANCH_CREATE' && (
                <Field label="Branch code" htmlFor="branch-code" required>
                  <Input
                    id="branch-code"
                    required
                    maxLength={50}
                    pattern="[A-Z0-9][A-Z0-9_-]*"
                    disabled={busy}
                    value={form.code}
                    onChange={(e) => setForm({ ...form, code: e.target.value })}
                  />
                </Field>
              )}
              {mode === 'GENERATION_CREATE' && (
                <Field label="Generation number" htmlFor="generation-number" required>
                  <Input
                    id="generation-number"
                    type="number"
                    required
                    min={1}
                    max={100}
                    step={1}
                    disabled={busy}
                    value={form.generation}
                    onChange={(e) => setForm({ ...form, generation: e.target.value })}
                  />
                </Field>
              )}
              <Field label="Nepali name" htmlFor="name-nepali" required>
                <Input
                  id="name-nepali"
                  lang="ne"
                  required
                  maxLength={100}
                  disabled={busy}
                  value={form.nameNepali}
                  onChange={(e) => setForm({ ...form, nameNepali: e.target.value })}
                />
              </Field>
              <Field label="English name" htmlFor="name-english" required>
                <Input
                  id="name-english"
                  required
                  maxLength={100}
                  disabled={busy}
                  value={form.nameEnglish}
                  onChange={(e) => setForm({ ...form, nameEnglish: e.target.value })}
                />
              </Field>
              {!gen && (
                <>
                  <Field label="Ancestral home (Mool ghar)" htmlFor="mool-ghar">
                    <Input
                      id="mool-ghar"
                      maxLength={200}
                      disabled={busy}
                      value={form.moolGhar}
                      onChange={(e) => setForm({ ...form, moolGhar: e.target.value })}
                    />
                  </Field>
                  <Field label="Family deity (Kuldevata)" htmlFor="kuldevata">
                    <Input
                      id="kuldevata"
                      maxLength={200}
                      disabled={busy}
                      value={form.kuldevata}
                      onChange={(e) => setForm({ ...form, kuldevata: e.target.value })}
                    />
                  </Field>
                </>
              )}
              <Field label="Description" htmlFor="branch-description">
                <Textarea
                  id="branch-description"
                  maxLength={3000}
                  disabled={busy}
                  value={form.description}
                  onChange={(e) => setForm({ ...form, description: e.target.value })}
                />
              </Field>
              <Field
                label="Change reason"
                htmlFor="change-reason"
                required
                hint="Minimum 10 characters."
              >
                <Textarea
                  id="change-reason"
                  required
                  minLength={10}
                  maxLength={1000}
                  disabled={busy}
                  value={form.reason}
                  onChange={(e) => setForm({ ...form, reason: e.target.value })}
                />
              </Field>
              <Button variant="primary" type="submit" disabled={busy || form.reason.trim().length < 10}>
                Save metadata
              </Button>
            </form>
          </CardContent>
        </Card>
      )}

      {history && (
        <section aria-label="Branch administration history" className="space-y-3">
          <h2 className="text-base font-semibold text-slate-900">Change history</h2>
          {history.items.map((r) => (
            <Card key={r.version}>
              <CardContent className="space-y-1.5 text-sm">
                <p className="font-medium text-slate-900">
                  v{r.version} · {r.changedAt}
                </p>
                <p className="text-slate-700">{r.reason}</p>
                <p className="text-xs text-slate-500">
                  {r.actorId || 'Existing metadata snapshot'}
                </p>
                <p className="text-xs text-slate-600">
                  Previous name: <span lang="ne">{r.oldValue?.nameNepali || '—'}</span> /{' '}
                  {r.oldValue?.nameEnglish || '—'}
                </p>
                <p className="text-xs text-slate-800">
                  New name: <span lang="ne">{r.newValue.nameNepali}</span> / {r.newValue.nameEnglish}
                </p>
              </CardContent>
            </Card>
          ))}
          {history.nextBefore && (
            <Button disabled={busy} onClick={() => void older()}>
              Older history
            </Button>
          )}
        </section>
      )}
    </section>
  );
}
