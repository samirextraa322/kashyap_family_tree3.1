'use client';

import { FormEvent, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { ArrowRight, ChevronDown, ChevronRight, GitBranch, Plus } from 'lucide-react';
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
import { visibleBranchCode } from '../../lib/family-admin';
import { Monogram } from '../../components/Monogram';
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
import { plainError } from '../../lib/plain-error';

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
  const [notice, setNotice] = useState('');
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
    setNotice('');
    ApiClient.branchAdministration<BranchAdministrationPageDto>('', token)
      .then((data) => {
        if (!valid(token, request)) return;
        if (!data || !Array.isArray(data.items)) {
          setError('The server sent an unexpected branch list. Please try again.');
          return;
        }
        setCatalog({ items: data.items, nextAfter: data.nextAfter ?? null });
      })
      .catch((e: unknown) => {
        if (valid(token, request)) setError(plainError(e, 'Unable to load branches'));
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
    setNotice('');
    if (accessToken && permitted) loadCatalog();
  }, [accessToken, permitted]); // eslint-disable-line react-hooks/exhaustive-deps

  async function chooseBranch(item: BranchAdministrationDto) {
    if (!accessToken) return;
    const token = accessToken;
    const request = ++epoch.current;
    clearSelection();
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const [g, h] = await Promise.all([
        ApiClient.branchAdministration<BranchGenerationDto[]>(`/${item.id}/generations`, token),
        ApiClient.branchAdministration<BranchAdministrationHistoryDto>(`/${item.id}/history`, token),
      ]);
      if (valid(token, request)) {
        setBranch(item);
        setGenerations(Array.isArray(g) ? g : []);
        setHistory(
          h && Array.isArray(h.items)
            ? { items: h.items, nextBefore: h.nextBefore ?? null }
            : { items: [], nextBefore: null },
        );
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
      if (valid(token, request)) setError(plainError(e, 'Request failed'));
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
    setNotice('');
    try {
      const h = await ApiClient.branchAdministration<BranchAdministrationHistoryDto>(
        `/${branch.id}/generations/${item.generation}/history`,
        token,
      );
      if (valid(token, request)) {
        setGeneration(item);
        setHistory(
          h && Array.isArray(h.items)
            ? { items: h.items, nextBefore: h.nextBefore ?? null }
            : { items: [], nextBefore: null },
        );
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
      if (valid(token, request)) setError(plainError(e, 'Request failed'));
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
    setNotice('');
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
    setNotice('');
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
    // The write and the reading after it fail apart: a saved change is never reported as a failed one.
    let result: BranchAdministrationDto | BranchGenerationDto;
    try {
      result = await ApiClient.branchAdministration<BranchAdministrationDto | BranchGenerationDto>(
        path,
        token,
        createMode ? 'POST' : 'PATCH',
        body,
      );
    } catch (e: unknown) {
      if (valid(token, request)) {
        // What was typed stays in the form.
        setError(plainError(e, 'Request failed'));
        if (e instanceof SessionRefreshError && e.status === 409) {
          setError('Someone else updated this record just now. Please select it again and check before saving.');
          try {
            const c = await ApiClient.branchAdministration<BranchAdministrationPageDto>('', token);
            if (valid(token, request)) setCatalog(c);
          } catch {}
        }
        if (valid(token, request)) setBusy(false);
      }
      return;
    }
    if (!valid(token, request)) return;
    setForm((old) => ({ ...old, reason: '' }));
    setNotice('Saved.');
    if (gen) {
      const saved = result as BranchGenerationDto;
      setGeneration(saved);
      setGenerations((old) =>
        [...old.filter((g) => g.generation !== saved.generation), saved].sort((x, y) => x.generation - y.generation),
      );
      setMode('GENERATION_EDIT');
    } else {
      const saved = result as BranchAdministrationDto;
      setBranch(saved);
      setCatalog((old) => ({
        ...old,
        items: old.items.some((i) => i.id === saved.id)
          ? old.items.map((i) => (i.id === saved.id ? saved : i))
          : [saved, ...old.items],
      }));
      setMode('BRANCH_EDIT');
    }
    try {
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
        setCatalog(
          c && Array.isArray(c.items)
            ? { items: c.items, nextAfter: c.nextAfter ?? null }
            : { items: [], nextAfter: null },
        );
        setGenerations(Array.isArray(g) ? g : []);
        setHistory(
          h && Array.isArray(h.items)
            ? { items: h.items, nextBefore: h.nextBefore ?? null }
            : { items: [], nextBefore: null },
        );
      }
    } catch {
      if (valid(token, request)) setNotice('Saved. The lists could not be read again. Reload the page to see them.');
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
    setNotice('');
    try {
      const c = await ApiClient.branchAdministration<BranchAdministrationPageDto>(
        `?after=${catalog.nextAfter}`,
        token,
      );
      if (valid(token, request) && c && Array.isArray(c.items)) {
        setCatalog((old) => ({ items: [...old.items, ...c.items], nextAfter: c.nextAfter ?? null }));
      }
    } catch (e: unknown) {
      if (valid(token, request)) setError(plainError(e, 'Request failed'));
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
    setNotice('');
    const path = `/${branch.id}${generation ? `/generations/${generation.generation}` : ''}/history?before=${history.nextBefore}`;
    try {
      const h = await ApiClient.branchAdministration<BranchAdministrationHistoryDto>(path, token);
      if (valid(token, request) && h && Array.isArray(h.items)) {
        setHistory((old) => ({ items: [...(old?.items || []), ...h.items], nextBefore: h.nextBefore ?? null }));
      }
    } catch (e: unknown) {
      if (valid(token, request)) setError(plainError(e, 'Request failed'));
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

      {notice && !mode && <Alert variant="success">{notice}</Alert>}

      {busy && catalog.items.length === 0 ? (
        <div className="space-y-4 rounded-[24px] bg-[#F3F0EB] p-6" aria-label="Loading branch list">
          <p className="text-sm text-[#574D44]">Loading your family branches…</p>
          <Skeleton className="mx-auto h-20 w-full max-w-md rounded-[20px] bg-white/80" />
          <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
            <Skeleton className="h-44 w-full rounded-[20px] bg-white/80" />
            <Skeleton className="h-44 w-full rounded-[20px] bg-white/80" />
            <Skeleton className="h-44 w-full rounded-[20px] bg-white/80" />
          </div>
        </div>
      ) : catalog.items.length === 0 ? (
        <EmptyState
          icon={GitBranch}
          title="No branches yet."
          description="Add your first family branch to organize people and generation names."
        />
      ) : (
        <section
          aria-label={`Family branches (${catalog.items.length})`}
          className="rounded-[24px] bg-[#F3F0EB] p-5 sm:p-7"
        >
          {/* Quiet root header pill with thin gold connector line like p2 */}
          <div className="flex flex-col items-center text-center">
            <div className="inline-flex flex-col items-center rounded-[20px] bg-white px-7 py-4 shadow-warm ring-1 ring-[#E2D5BC]">
              <p className="text-[11px] font-semibold uppercase tracking-[0.1em] text-[#7A5A1E]">
                Family branch map
              </p>
              <p className="mt-1 text-base font-bold text-[#1F1A17]">
                {catalog.items.length}{' '}
                {catalog.items.length === 1 ? 'branch recorded' : 'branches recorded'}
              </p>
              <p className="mt-0.5 text-xs text-[#574D44]">
                Select any branch card below to edit its details or view its generation names.
              </p>
            </div>
            <div aria-hidden="true" className="hidden h-7 w-[1.5px] bg-[#C5A25D] sm:block" />
            <div
              aria-hidden="true"
              className="hidden h-[1.5px] w-2/3 max-w-2xl bg-[#C5A25D] sm:block"
            />
          </div>

          <ul className="mt-5 grid grid-cols-1 gap-4 sm:mt-4 sm:grid-cols-2 xl:grid-cols-3">
            {catalog.items.map((b) => {
              const selected = branch?.id === b.id;
              return (
                <li key={b.id} className="flex flex-col items-center">
                  <div
                    aria-hidden="true"
                    className="hidden h-4 w-[1.5px] bg-[#C5A25D] sm:block"
                  />
                  <button
                    type="button"
                    disabled={busy}
                    aria-pressed={selected}
                    onClick={() => void chooseBranch(b)}
                    className={`flex h-full w-full flex-col justify-between gap-4 rounded-[20px] p-5 text-left transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] disabled:opacity-50 ${
                      selected
                        ? 'bg-[#F9ECED] shadow-warm ring-2 ring-[#A8182D]/40'
                        : 'bg-white shadow-warm hover:bg-[#FAF8F5]'
                    }`}
                  >
                    <div className="space-y-4">
                      <div className="flex items-start gap-3">
                        <Monogram
                          name={b.nameEnglish || b.nameNepali}
                          seed={b.id}
                          size="md"
                        />
                        <div className="min-w-0 flex-1">
                          <p
                            lang="ne"
                            className="break-words text-base font-bold leading-snug text-[#1F1A17]"
                          >
                            {b.nameNepali}
                          </p>
                          <p className="break-words text-xs text-[#574D44]">{b.nameEnglish}</p>
                        </div>
                      </div>

                      {visibleBranchCode(b.code) && (
                        <div className="flex flex-wrap gap-2">
                          <Badge variant="neutral">{visibleBranchCode(b.code)}</Badge>
                        </div>
                      )}

                      {(b.moolGhar || b.kuldevata || b.description) && (
                        <div className="space-y-2">
                          {b.moolGhar && (
                            <div className="rounded-[14px] bg-[#FAF8F5] px-3.5 py-2.5">
                              <p className="text-[10px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                                Ancestral home
                              </p>
                              <p className="mt-0.5 break-words text-xs font-medium text-[#1F1A17]">
                                {b.moolGhar}
                              </p>
                            </div>
                          )}
                          {b.kuldevata && (
                            <div className="rounded-[14px] bg-[#FAF8F5] px-3.5 py-2.5">
                              <p className="text-[10px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                                Family deity
                              </p>
                              <p className="mt-0.5 break-words text-xs font-medium text-[#1F1A17]">
                                {b.kuldevata}
                              </p>
                            </div>
                          )}
                          {b.description && (
                            <p className="line-clamp-2 break-words text-xs leading-relaxed text-[#574D44]">
                              {b.description}
                            </p>
                          )}
                        </div>
                      )}
                    </div>

                    <span className="inline-flex items-center justify-between border-t border-[#EDE3CF] pt-3 text-xs font-semibold text-[#A8182D]">
                      <span>{selected ? 'Editing branch' : 'Manage branch'}</span>
                      <ArrowRight className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
                    </span>
                  </button>
                </li>
              );
            })}
          </ul>
        </section>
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
                  className="flex min-h-[50px] w-full flex-wrap items-center justify-between gap-2 rounded-[16px] bg-[#FAF8F5] px-4 py-3 text-left text-sm transition-colors hover:bg-[#F9ECED] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] disabled:opacity-50"
                >
                  <span className="min-w-0 break-words">
                    <span className="font-semibold text-[#1F1A17]">
                      {formatGeneration(g.generation)}:
                    </span>{' '}
                    <span lang="ne" className="text-[#1F1A17]">
                      {g.nameNepali}
                    </span>{' '}
                    <span className="text-[#574D44]">({g.nameEnglish})</span>
                  </span>
                  <ChevronRight className="h-4 w-4 shrink-0 text-[#6B5F54]" strokeWidth={1.65} aria-hidden="true" />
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
            {notice && <Alert variant="success">{notice}</Alert>}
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
                    {mode === 'BRANCH_EDIT' && branch && visibleBranchCode(branch.code) && (
                      <div className="text-sm">
                        <p className="font-medium text-slate-700">Branch code</p>
                        <p className="mt-1">
                          <Badge variant="neutral">{visibleBranchCode(branch.code)}</Badge>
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
                      className="space-y-1 rounded-[14px] bg-[#FAF8F5] p-3.5 text-xs"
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
