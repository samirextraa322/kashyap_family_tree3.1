'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { ChevronDown, ChevronRight, GitBranch, Plus } from 'lucide-react';
import {
  BranchAdministrationDto,
  BranchAdministrationHistoryDto,
  BranchAdministrationPageDto,
  BranchGenerationDto,
  Role,
} from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, SessionRefreshError } from '../../lib/api-client';
import { formatDateTimeNepal, formatGeneration, isUuid } from '../../lib/format';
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
  const [moreOpen, setMoreOpen] = useState(false);

  const valid = (token: string, request: number) =>
    tokenRef.current === token && epoch.current === request;

  function clearSelection() {
    setBranch(null);
    setGeneration(null);
    setGenerations([]);
    setMode(null);
    setForm(empty);
    setHistory(null);
    setMoreOpen(false);
  }

  const loadCatalog = () => {
    if (!accessToken || !permitted) return;
    const request = ++epoch.current;
    const token = accessToken;
    setBusy(true);
    setError('');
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
  };

  useEffect(() => {
    clearSelection();
    setCatalog({ items: [], nextAfter: null });
    setBusy(false);
    setError('');
    if (accessToken && permitted) loadCatalog();
  }, [accessToken, permitted]); // eslint-disable-line react-hooks/exhaustive-deps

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
        setMoreOpen(false);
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
        setMoreOpen(false);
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
    // Code is required by the server when creating a new branch, so keep More details open then.
    setMoreOpen(next === 'BRANCH_CREATE');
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
          setError('Someone else updated this record just now. Please select it again and check before saving.');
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
      <PageContainer aria-label="Loading branches">
        <Skeleton className="h-9 w-64" />
        <Skeleton className="h-28 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login?next=/branches" className="font-medium underline">
            Sign in
          </Link>{' '}
          to see and update branches.
        </Alert>
      </PageContainer>
    );
  }
  if (!permitted) {
    return (
      <PageContainer width="reading">
        <Alert variant="warning">Only the main administrator (Super Admin) can change branches.</Alert>
      </PageContainer>
    );
  }

  const gen = mode?.startsWith('GENERATION');

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Branches and generations"
        description="Add or update family branches and the names used for each generation."
        actions={
          <Button variant="primary" size="sm" disabled={busy} onClick={() => create('BRANCH_CREATE')}>
            <Plus className="h-4 w-4" aria-hidden="true" />
            New branch
          </Button>
        }
      />

      <Alert variant="info">
        To move a person to another branch or change their family links, use{' '}
        <Link href="/change-requests" className="font-medium underline">
          Change requests
        </Link>
        .
      </Alert>

      {error && !mode && (
        <ErrorState title="Could not load branches" message={error} onRetry={loadCatalog} />
      )}

      {busy && catalog.items.length === 0 ? (
        <div className="space-y-3" aria-label="Loading branch list">
          <Skeleton className="h-16 w-full rounded-xl" />
          <Skeleton className="h-16 w-full rounded-xl" />
        </div>
      ) : catalog.items.length === 0 ? (
        <EmptyState
          icon={GitBranch}
          title="No branches yet"
          description="Add your first family branch to organize people and generation names."
        />
      ) : (
        <Card className="overflow-hidden">
          <CardHeader className="py-3">
            <CardTitle className="text-sm">Family branches ({catalog.items.length})</CardTitle>
            <p className="mt-0.5 text-xs text-slate-600">Select a branch to edit its details or see its generations.</p>
          </CardHeader>
          <ul className="divide-y divide-slate-100">
            {catalog.items.map((b) => {
              const selected = branch?.id === b.id;
              return (
                <li key={b.id}>
                  <button
                    type="button"
                    disabled={busy}
                    aria-pressed={selected}
                    onClick={() => void chooseBranch(b)}
                    className={`flex min-h-[56px] w-full flex-wrap items-center justify-between gap-3 px-4 py-3.5 text-left text-sm transition focus-visible:outline focus-visible:outline-2 focus-visible:outline-inset focus-visible:outline-maroon-600 disabled:opacity-50 sm:px-5 ${
                      selected
                        ? 'bg-maroon-50/70 ring-1 ring-inset ring-maroon-200'
                        : 'bg-white hover:bg-slate-50'
                    }`}
                  >
                    <div className="min-w-0 flex-1 space-y-0.5">
                      <p className="break-words">
                        <span lang="ne" className="font-semibold text-slate-900">
                          {b.nameNepali}
                        </span>{' '}
                        <span className="text-slate-600">({b.nameEnglish})</span>
                      </p>
                      {(b.moolGhar || b.kuldevata) && (
                        <p className="break-words text-xs text-slate-600">
                          {[
                            b.moolGhar ? `Ancestral home: ${b.moolGhar}` : null,
                            b.kuldevata ? `Family deity: ${b.kuldevata}` : null,
                          ]
                            .filter(Boolean)
                            .join(' · ')}
                        </p>
                      )}
                    </div>
                    <span className="flex shrink-0 items-center gap-2">
                      <Badge variant="neutral">{b.code}</Badge>
                      <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden="true" />
                    </span>
                  </button>
                </li>
              );
            })}
          </ul>
        </Card>
      )}

      {catalog.nextAfter && (
        <Button disabled={busy} variant="outline" size="sm" onClick={() => void moreBranches()}>
          Show more branches
        </Button>
      )}

      {branch && (
        <Card>
          <CardHeader className="flex flex-wrap items-center justify-between gap-3">
            <div className="min-w-0">
              <CardTitle className="break-words">
                <span lang="ne">{branch.nameNepali}</span>{' '}
                {branch.nameEnglish && (
                  <span className="font-normal text-slate-600">({branch.nameEnglish})</span>
                )}
              </CardTitle>
              <p className="mt-0.5 text-xs text-slate-600">Generation names for this branch</p>
            </div>
            <Button size="sm" variant="outline" disabled={busy} onClick={() => create('GENERATION_CREATE')}>
              <Plus className="h-3.5 w-3.5" aria-hidden="true" />
              Add generation label
            </Button>
          </CardHeader>
          <CardContent>
            <section aria-label="Generations for this branch" className="space-y-2">
              {generations.map((g) => (
                <button
                  key={g.generation}
                  type="button"
                  disabled={busy}
                  onClick={() => void chooseGeneration(g)}
                  className="flex min-h-[48px] w-full flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 px-3.5 py-2.5 text-left text-sm transition hover:border-maroon-300 hover:bg-maroon-50/40 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-maroon-600 disabled:opacity-50"
                >
                  <span className="min-w-0 break-words">
                    <span className="font-semibold text-slate-900">
                      {formatGeneration(g.generation)}:
                    </span>{' '}
                    <span lang="ne" className="text-slate-900">
                      {g.nameNepali}
                    </span>{' '}
                    <span className="text-slate-600">({g.nameEnglish})</span>
                  </span>
                  <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" aria-hidden="true" />
                </button>
              ))}
              {!generations.length && (
                <p className="text-sm text-slate-600">No generation names added yet.</p>
              )}
            </section>
          </CardContent>
        </Card>
      )}

      <Dialog
        open={Boolean(mode)}
        onClose={() => setMode(null)}
        title={
          mode === 'BRANCH_CREATE'
            ? 'New branch'
            : mode === 'GENERATION_CREATE'
            ? 'Add generation label'
            : gen
            ? 'Edit generation name'
            : 'Edit branch details'
        }
        variant="drawer"
        size="md"
        isDirty={Boolean(form.reason.trim())}
      >
        {mode && (
          <div className="space-y-6">
            {error && <Alert variant="error">{error}</Alert>}
            <form onSubmit={save} className="space-y-4">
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

              {/* More details: ancestral home, family deity, description, and branch code */}
              <div className="rounded-xl border border-slate-200 bg-slate-50/70">
                <button
                  type="button"
                  aria-expanded={moreOpen}
                  aria-controls="branch-more-details"
                  onClick={() => setMoreOpen((open) => !open)}
                  className="flex min-h-[44px] w-full items-center justify-between gap-2 px-4 py-2.5 text-left text-sm font-semibold text-slate-800 hover:bg-slate-100/70 focus-visible:outline focus-visible:outline-2 focus-visible:outline-inset focus-visible:outline-maroon-600"
                >
                  <span>
                    More details
                    {mode !== 'BRANCH_CREATE' && (
                      <span className="ml-1.5 text-xs font-normal text-slate-500">(optional)</span>
                    )}
                  </span>
                  {moreOpen ? (
                    <ChevronDown className="h-4 w-4 shrink-0 text-slate-500" aria-hidden="true" />
                  ) : (
                    <ChevronRight className="h-4 w-4 shrink-0 text-slate-500" aria-hidden="true" />
                  )}
                </button>
                {moreOpen && (
                  <div
                    id="branch-more-details"
                    className="space-y-4 border-t border-slate-200 bg-white p-4"
                  >
                    {mode === 'BRANCH_CREATE' && (
                      <Field
                        label="Branch code"
                        htmlFor="branch-code"
                        required
                        hint="Needed to create a branch. Use capital letters, numbers, - or _ (for example: KASKI)."
                      >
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
                    {mode === 'BRANCH_EDIT' && branch && (
                      <div className="text-sm">
                        <p className="font-medium text-slate-700">Branch code</p>
                        <p className="mt-1">
                          <Badge variant="neutral">{branch.code}</Badge>
                        </p>
                      </div>
                    )}
                    {!gen && (
                      <>
                        <Field
                          label="Ancestral home (Mool ghar)"
                          htmlFor="mool-ghar"
                          hint="Optional."
                        >
                          <Input
                            id="mool-ghar"
                            maxLength={200}
                            disabled={busy}
                            value={form.moolGhar}
                            onChange={(e) => setForm({ ...form, moolGhar: e.target.value })}
                          />
                        </Field>
                        <Field
                          label="Family deity (Kuldevata)"
                          htmlFor="kuldevata"
                          hint="Optional."
                        >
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
                    <Field
                      label="Notes or description"
                      htmlFor="branch-description"
                      hint="Optional."
                    >
                      <Textarea
                        id="branch-description"
                        maxLength={3000}
                        disabled={busy}
                        value={form.description}
                        onChange={(e) => setForm({ ...form, description: e.target.value })}
                      />
                    </Field>
                  </div>
                )}
              </div>

              <Field
                label="Change reason"
                htmlFor="change-reason"
                required
                hint="Write at least 10 characters explaining why you are saving this."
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
              <div className="flex flex-wrap justify-end gap-2">
                <Button variant="outline" size="sm" onClick={() => setMode(null)}>
                  Cancel
                </Button>
                <Button
                  variant="primary"
                  size="sm"
                  type="submit"
                  disabled={busy || form.reason.trim().length < 10}
                >
                  Save changes
                </Button>
              </div>
            </form>

            {history && (
              <section
                aria-label="Past changes"
                className="space-y-3 border-t border-slate-200 pt-5"
              >
                <h3 className="text-sm font-semibold text-slate-900">Past changes</h3>
                {history.items.length === 0 ? (
                  <p className="text-xs text-slate-600">No changes recorded yet.</p>
                ) : (
                  history.items.map((r) => (
                    <div
                      key={r.version}
                      className="space-y-1 rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs"
                    >
                      <p className="font-medium text-slate-900">
                        {formatDateTimeNepal(r.changedAt)}
                      </p>
                      <p className="break-words text-slate-800">{r.reason}</p>
                      <p className="text-slate-600">
                        {r.actorId && !isUuid(r.actorId)
                          ? r.actorId
                          : r.actorId
                          ? 'Administrator'
                          : 'First entry'}
                      </p>
                      <p className="break-words text-slate-600">
                        Before: <span lang="ne">{r.oldValue?.nameNepali || 'None'}</span> /{' '}
                        {r.oldValue?.nameEnglish || 'None'}
                      </p>
                      <p className="break-words text-slate-800">
                        After: <span lang="ne">{r.newValue.nameNepali}</span> /{' '}
                        {r.newValue.nameEnglish}
                      </p>
                    </div>
                  ))
                )}
                {history.nextBefore && (
                  <Button size="sm" variant="outline" disabled={busy} onClick={() => void older()}>
                    Show older changes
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
