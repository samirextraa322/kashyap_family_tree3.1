'use client';

import React, { useState, useEffect, useCallback, useRef } from 'react';
import Link from 'next/link';
import { Download, Plus, Search, Users, X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { toCsv } from '../../lib/csv';
import { formatEnumLabel, formatGeneration } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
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
import {
  PersonSearchItemDto,
  Gender,
  LivingStatus,
  PrivacyVisibility,
} from '@kashyap/contracts';
import { canArchivePeople } from '../../lib/family-admin';
import { plainError } from '../../lib/plain-error';


export default function PeoplePage() {
  const { accessToken, user, isLoading: sessionLoading } = useAuth();
  const token = accessToken;

  const canRestore = canArchivePeople(user?.roles ?? []);
  const [includeArchived, setIncludeArchived] = useState(false);
  const [query, setQuery] = useState('');
  const [branchId, setBranchId] = useState('');
  const [generation, setGeneration] = useState<string>('');
  const [livingStatus, setLivingStatus] = useState<string>('');
  const [gender] = useState<string>('');
  const [page, setPage] = useState(1);
  const [limit] = useState(15);

  const [items, setItems] = useState<PersonSearchItemDto[]>([]);
  const [total, setTotal] = useState(0);
  const [branches, setBranches] = useState<
    Array<{ id: string; nameNepali: string; nameEnglish: string; code: string }>
  >([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [showAddModal, setShowAddModal] = useState(false);
  const [addForm, setAddForm] = useState({
    firstNameNepali: '',
    lastNameNepali: '',
    firstNameEnglish: '',
    lastNameEnglish: '',
    gender: Gender.MALE,
    livingStatus: LivingStatus.LIVING,
    branchId: '',
    generation: 4,
    birthDateBs: '',
    justificationReason: '',
    privacyVisibility: '' as PrivacyVisibility | '',
    allowDuplicateOverride: false,
  });
  const [duplicateWarnings, setDuplicateWarnings] = useState<
    Array<{ person?: PersonSearchItemDto; score?: number }>
  >([]);
  const [, setEvaluatingDuplicates] = useState(false);
  const [creatingPerson, setCreatingPerson] = useState(false);
  const [modalError, setModalError] = useState<string | null>(null);
  const [exportError, setExportError] = useState<string | null>(null);

  const [exporting, setExporting] = useState(false);

  // Guards against late search or duplicate-check responses overwriting newer results.
  const mountedRef = useRef(true);
  const listSeqRef = useRef(0);
  const evalSeqRef = useRef(0);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      listSeqRef.current += 1;
      evalSeqRef.current += 1;
    };
  }, []);

  useEffect(() => {
    let active = true;
    ApiClient.listBranches()
      .then((b) => {
        if (!active) return;
        setBranches(b);
        if (b.length > 0 && !addForm.branchId) {
          setAddForm((prev) => ({ ...prev, branchId: b[0].id }));
        }
      })
      .catch((err) => {
        if (active) console.error('Failed to load branches', err);
      });
    return () => {
      active = false;
    };
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const fetchPersons = useCallback(async () => {
    if (sessionLoading || !token) return;
    const seq = ++listSeqRef.current;
    const isCurrent = () => mountedRef.current && listSeqRef.current === seq;
    setLoading(true);
    setError(null);
    try {
      const res = await ApiClient.searchPersons(
        {
          query: query.trim() || undefined,
          includeArchived: canRestore && includeArchived,
          branchId: branchId || undefined,
          generation: generation ? parseInt(generation, 10) : undefined,
          livingStatus: (livingStatus as LivingStatus) || undefined,
          gender: (gender as Gender) || undefined,
          page,
          limit,
        },
        token || undefined,
      );
      if (!isCurrent()) return;
      if (!res || !Array.isArray(res.items)) {
        setItems([]);
        setTotal(0);
        setError('The server sent an unexpected answer. Please try again.');
        return;
      }
      setItems(res.items);
      setTotal(typeof res.total === 'number' ? res.total : res.items.length);
    } catch (err: unknown) {
      if (!isCurrent()) return;
      setError(plainError(err, 'Unable to load people directory'));
    } finally {
      if (isCurrent()) setLoading(false);
    }
  }, [query, branchId, generation, livingStatus, gender, page, limit, token, sessionLoading, canRestore, includeArchived]);

  useEffect(() => {
    void fetchPersons();
    return () => {
      listSeqRef.current += 1;
    };
  }, [fetchPersons]);

  useEffect(() => {
    evalSeqRef.current += 1;
    if (!showAddModal || (!addForm.firstNameNepali && !addForm.firstNameEnglish)) {
      setDuplicateWarnings([]);
      setEvaluatingDuplicates(false);
      return;
    }

    let active = true;
    const seq = evalSeqRef.current;
    const timer = setTimeout(async () => {
      if (!token || !active) return;
      setEvaluatingDuplicates(true);
      try {
        const matches = await ApiClient.evaluateDuplicates(
          {
            names: [
              {
                language: 'ne',
                firstName: addForm.firstNameNepali,
                lastName: addForm.lastNameNepali,
                fullName: `${addForm.firstNameNepali} ${addForm.lastNameNepali}`.trim(),
                isPrimary: true,
              },
              ...(addForm.firstNameEnglish
                ? [
                    {
                      language: 'en' as const,
                      firstName: addForm.firstNameEnglish,
                      lastName: addForm.lastNameEnglish,
                      fullName: `${addForm.firstNameEnglish} ${addForm.lastNameEnglish}`.trim(),
                      isPrimary: false,
                    },
                  ]
                : []),
            ],
            branchId: addForm.branchId || undefined,
            gender: addForm.gender,
            generation: addForm.generation,
          },
          token,
        );
        if (!active || !mountedRef.current || evalSeqRef.current !== seq) return;
        setDuplicateWarnings(matches);
      } catch {
        // Silently ignore evaluation errors
      } finally {
        if (active && mountedRef.current && evalSeqRef.current === seq) {
          setEvaluatingDuplicates(false);
        }
      }
    }, 400);

    return () => {
      active = false;
      evalSeqRef.current += 1;
      clearTimeout(timer);
    };
  }, [
    showAddModal,
    addForm.firstNameNepali,
    addForm.lastNameNepali,
    addForm.firstNameEnglish,
    addForm.lastNameEnglish,
    addForm.branchId,
    addForm.gender,
    addForm.generation,
    token,
  ]);

  const resetAddForm = () => {
    setAddForm({
      firstNameNepali: '',
      lastNameNepali: '',
      firstNameEnglish: '',
      lastNameEnglish: '',
      gender: Gender.MALE,
      livingStatus: LivingStatus.LIVING,
      branchId: branches[0]?.id || '',
      generation: 4,
      birthDateBs: '',
      justificationReason: '',
      privacyVisibility: '' as PrivacyVisibility | '',
      allowDuplicateOverride: false,
    });
    setModalError(null);
    setDuplicateWarnings([]);
  };

  const isAddFormDirty = Boolean(
    addForm.firstNameNepali.trim() ||
      addForm.firstNameEnglish.trim() ||
      addForm.birthDateBs.trim() ||
      addForm.justificationReason.trim(),
  );

  const handleCreatePerson = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token) return;
    if (!addForm.justificationReason.trim()) {
      setModalError('Reason for adding this record is required.');
      return;
    }
    setCreatingPerson(true);
    setModalError(null);

    try {
      await ApiClient.createPerson(
        {
          names: [
            {
              language: 'ne',
              firstName: addForm.firstNameNepali,
              lastName: addForm.lastNameNepali,
              fullName: `${addForm.firstNameNepali} ${addForm.lastNameNepali}`.trim(),
              isPrimary: true,
            },
            ...(addForm.firstNameEnglish
              ? [
                  {
                    language: 'en' as const,
                    firstName: addForm.firstNameEnglish,
                    lastName: addForm.lastNameEnglish,
                    fullName: `${addForm.firstNameEnglish} ${addForm.lastNameEnglish}`.trim(),
                    isPrimary: false,
                  },
                ]
              : []),
          ],
          gender: addForm.gender,
          livingStatus: addForm.livingStatus,
          branchId: addForm.branchId,
          generation: addForm.generation,
          birthDateBs: addForm.birthDateBs || undefined,
          justificationReason: addForm.justificationReason.trim(),
          allowDuplicateOverride: addForm.allowDuplicateOverride,
          // Left out unless chosen, so the server's own private-by-default settings apply.
          ...(addForm.privacyVisibility
            ? {
                dobVisibility: addForm.privacyVisibility,
                phoneVisibility: addForm.privacyVisibility,
                addressVisibility: addForm.privacyVisibility,
              }
            : {}),
        },
        token,
      );
      setShowAddModal(false);
      resetAddForm();
      void fetchPersons();
    } catch (err: unknown) {
      setModalError(plainError(err, 'Failed to create person'));
    } finally {
      setCreatingPerson(false);
    }
  };

  const handleExport = async (format: 'json' | 'csv') => {
    if (!token) return;
    setExporting(true);
    setExportError(null);
    try {
      const res = await ApiClient.exportGenealogy(
        {
          branchId: branchId || undefined,
          format,
        },
        token,
      );

      const content =
        format === 'json'
          ? JSON.stringify(res, null, 2)
          : toCsv([
              ['Record ID', 'Name (Nepali)', 'Name (English)', 'Branch', 'Generation', 'Living status'],
              ...(res.persons || []).map((p) => [
                p.id,
                p.primaryNameNepali,
                p.primaryNameEnglish,
                branches.find((b) => b.id === p.branchId)?.nameEnglish ?? '',
                p.generation,
                formatEnumLabel(p.livingStatus),
              ]),
            ]);
      const mime = format === 'json' ? 'application/json' : 'text/csv;charset=utf-8;';
      const blob = new Blob([content], { type: mime });
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.setAttribute('download', `genealogy_export_${Date.now()}.${format}`);
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch (err: unknown) {
      setExportError(plainError(err, 'Export failed'));
    } finally {
      setExporting(false);
    }
  };

  const clearFilters = () => {
    setQuery('');
    setBranchId('');
    setGeneration('');
    setLivingStatus('');
    setPage(1);
  };

  // People come with the Nepali branch name only; the portal is in English.
  const branchLabel = (person: { branchId?: string; branchName?: string }) =>
    branches.find((b) => b.id === person.branchId)?.nameEnglish || person.branchName || 'Unavailable';

  const activeFilters: Array<{ key: string; label: string; onRemove: () => void }> = [];
  if (query.trim()) {
    activeFilters.push({
      key: 'query',
      label: `Search: ${query.trim()}`,
      onRemove: () => {
        setQuery('');
        setPage(1);
      },
    });
  }
  if (branchId) {
    const branch = branches.find((b) => b.id === branchId);
    activeFilters.push({
      key: 'branch',
      label: `Branch: ${branch?.nameEnglish || branch?.nameNepali || branchId}`,
      onRemove: () => {
        setBranchId('');
        setPage(1);
      },
    });
  }
  if (generation) {
    activeFilters.push({
      key: 'generation',
      label: formatGeneration(parseInt(generation, 10)),
      onRemove: () => {
        setGeneration('');
        setPage(1);
      },
    });
  }
  if (livingStatus) {
    activeFilters.push({
      key: 'livingStatus',
      label: `Status: ${formatEnumLabel(livingStatus)}`,
      onRemove: () => {
        setLivingStatus('');
        setPage(1);
      },
    });
  }

  const totalPages = Math.ceil(total / limit) || 1;

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="People directory"
        description="Search, add, and manage genealogy records across branches and generations."
        actions={
          <>
            <div className="inline-flex overflow-hidden rounded-full bg-white shadow-warm">
              <button
                type="button"
                onClick={() => void handleExport('json')}
                disabled={exporting}
                className="inline-flex min-h-[44px] items-center gap-1.5 border-r border-[#EDE3CF] px-3.5 py-2 text-xs font-medium text-[#3D352E] hover:bg-[#FAF8F5] disabled:opacity-50 sm:min-h-[34px]"
              >
                <Download className="h-3.5 w-3.5" aria-hidden="true" />
                <span>Export JSON</span>
              </button>
              <button
                type="button"
                onClick={() => void handleExport('csv')}
                disabled={exporting}
                className="inline-flex min-h-[44px] items-center gap-1.5 px-3.5 py-2 text-xs font-medium text-[#3D352E] hover:bg-[#FAF8F5] disabled:opacity-50 sm:min-h-[34px]"
              >
                <span>Export CSV</span>
              </button>
            </div>
            <Button variant="primary" size="sm" onClick={() => setShowAddModal(true)}>
              <Plus className="h-4 w-4" aria-hidden="true" />
              Add person
            </Button>
          </>
        }
      />

      {exportError && (
        <Alert variant="error" title="Export failed">
          {exportError}
        </Alert>
      )}

      {/* Search & Filters */}
      <Card>
        <CardContent className="space-y-4">
          <div className="relative">
            <label htmlFor="people-search" className="mb-1.5 block text-sm font-medium text-slate-700">
              Search people
            </label>
            <div className="relative">
              <Search
                className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400"
                aria-hidden="true"
              />
              <Input
                id="people-search"
                type="search"
                placeholder="Search by name or location (Nepali or English)..."
                value={query}
                onChange={(e) => {
                  setQuery(e.target.value);
                  setPage(1);
                }}
                className="pl-10"
              />
            </div>
          </div>

          {canRestore && <label className="flex min-h-[44px] items-center gap-2 text-sm">
            <input type="checkbox" checked={includeArchived} onChange={e => { setIncludeArchived(e.target.checked); setPage(1); }} />
            Include archived people
          </label>}
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
            <Field label="Branch" htmlFor="people-branch">
              <Select
                id="people-branch"
                value={branchId}
                onChange={(e) => {
                  setBranchId(e.target.value);
                  setPage(1);
                }}
              >
                <option value="">All branches</option>
                {branches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.nameEnglish ? `${b.nameEnglish} (${b.nameNepali})` : b.nameNepali}
                  </option>
                ))}
              </Select>
            </Field>

            <Field label="Generation" htmlFor="people-generation">
              <Input
                id="people-generation"
                type="number"
                placeholder="e.g. 4"
                value={generation}
                onChange={(e) => {
                  setGeneration(e.target.value);
                  setPage(1);
                }}
              />
            </Field>

            <Field label="Living status" htmlFor="people-status">
              <Select
                id="people-status"
                value={livingStatus}
                onChange={(e) => {
                  setLivingStatus(e.target.value);
                  setPage(1);
                }}
              >
                <option value="">All statuses</option>
                <option value={LivingStatus.LIVING}>Living</option>
                <option value={LivingStatus.DECEASED}>Deceased</option>
              </Select>
            </Field>
          </div>

          {activeFilters.length > 0 && (
            <div className="flex flex-wrap items-center gap-2 border-t border-slate-100 pt-3">
              <span className="text-xs font-medium text-slate-500">Active filters:</span>
              {activeFilters.map((filter) => (
                <button
                  key={filter.key}
                  type="button"
                  onClick={filter.onRemove}
                  aria-label={`Remove filter ${filter.label}`}
                  className="inline-flex min-h-[44px] items-center gap-1 rounded-full bg-maroon-50 px-3 py-1 text-xs font-medium text-maroon-800 ring-1 ring-inset ring-maroon-200 hover:bg-maroon-100 sm:min-h-[32px] sm:px-2.5"
                >
                  <span className="break-words">{filter.label}</span>
                  <X className="h-3 w-3 shrink-0" aria-hidden="true" />
                </button>
              ))}
              <button
                type="button"
                onClick={clearFilters}
                className="ml-1 inline-flex min-h-[44px] items-center text-xs font-semibold text-slate-600 underline hover:text-slate-900 sm:min-h-0"
              >
                Clear filters
              </button>
            </div>
          )}
        </CardContent>
      </Card>

      {error && (
        <ErrorState
          title="Could not load people directory"
          message={error}
          onRetry={() => void fetchPersons()}
        />
      )}

      {loading ? (
        <Card>
          <CardContent className="space-y-3" aria-label="Loading people">
            <Skeleton className="h-10 w-full" />
            <Skeleton className="h-12 w-full" />
            <Skeleton className="h-12 w-full" />
            <Skeleton className="h-12 w-full" />
          </CardContent>
        </Card>
      ) : items.length === 0 ? (
        <EmptyState
          icon={Users}
          title={activeFilters.length > 0 ? 'No matching people found' : 'No people recorded yet'}
          description={
            activeFilters.length > 0
              ? 'Try widening your search or clearing the active filters to see more records.'
              : 'Add the first person record or import a verified genealogy batch to start building the directory.'
          }
          action={
            activeFilters.length > 0 ? (
              <Button variant="outline" size="sm" onClick={clearFilters}>
                Clear filters
              </Button>
            ) : undefined
          }
        />
      ) : (
        <div className="space-y-3">
          {/* Mobile cards under 640px */}
          <div className="space-y-3 sm:hidden">
            {items.map((person) => (
              <Card key={person.id}>
                <CardContent className="space-y-3 p-4">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <Link
                        href={`/people/${person.id}`}
                        lang="ne"
                        className="block break-words text-base font-semibold text-maroon-800 hover:underline"
                      >
                        {person.primaryNameNepali}
                      </Link>
                      {person.primaryNameEnglish && (
                        <p className="break-words text-xs text-slate-600">{person.primaryNameEnglish}</p>
                      )}
                    </div>
                    <Badge
                      variant={person.livingStatus === LivingStatus.LIVING ? 'success' : 'neutral'}
                    >
                      {person.isArchived ? 'Archived' : formatEnumLabel(person.livingStatus)}
                    </Badge>
                  </div>
                  <div className="flex flex-wrap gap-x-4 gap-y-1 text-xs text-slate-600">
                    <span>Branch: {branchLabel(person)}</span>
                    <span>
                      {person.generation ? formatGeneration(person.generation) : 'Generation unavailable'}
                    </span>
                    <span>{formatEnumLabel(person.gender)}</span>
                  </div>
                  <div className="flex gap-2 border-t border-slate-100 pt-3">
                    <Link
                      href={`/people/${person.id}`}
                      className="inline-flex min-h-[44px] flex-1 items-center justify-center rounded-lg bg-slate-100 px-3 text-xs font-medium text-slate-800 hover:bg-slate-200"
                    >
                      Open profile
                    </Link>
                    <Link
                      href={`/tree?focus=${person.id}`}
                      className="inline-flex min-h-[44px] flex-1 items-center justify-center rounded-lg bg-maroon-50 px-3 text-xs font-medium text-maroon-800 hover:bg-maroon-100"
                    >
                      View tree
                    </Link>
                  </div>
                </CardContent>
              </Card>
            ))}
          </div>

          {/* Desktop / tablet table */}
          <TableWrapper className="hidden sm:block">
            <Table>
              <caption className="px-5 py-2.5 text-left text-xs font-medium text-[#6B5F54]">
                People directory
              </caption>
              <TableHead>
                <TableRow>
                  <TableHeaderCell>Full name</TableHeaderCell>
                  <TableHeaderCell>Branch</TableHeaderCell>
                  <TableHeaderCell>Generation</TableHeaderCell>
                  <TableHeaderCell>Gender</TableHeaderCell>
                  <TableHeaderCell>Status</TableHeaderCell>
                  <TableHeaderCell className="text-right">Actions</TableHeaderCell>
                </TableRow>
              </TableHead>
              <TableBody>
                {items.map((person) => (
                  <TableRow key={person.id}>
                    <TableCell>
                      <Link
                        href={`/people/${person.id}`}
                        className="group block focus-visible:outline focus-visible:outline-2 focus-visible:outline-maroon-600"
                      >
                        <div
                          lang="ne"
                          className="font-semibold text-slate-900 group-hover:text-maroon-800 group-hover:underline"
                        >
                          {person.primaryNameNepali}
                        </div>
                        {person.primaryNameEnglish && (
                          <div className="text-xs text-slate-500">{person.primaryNameEnglish}</div>
                        )}
                      </Link>
                    </TableCell>
                    <TableCell className="text-slate-700">
                      {branchLabel(person)}
                    </TableCell>
                    <TableCell className="text-slate-700">
                      {person.generation ? formatGeneration(person.generation) : 'Unavailable'}
                    </TableCell>
                    <TableCell>
                      <Badge variant="neutral">{formatEnumLabel(person.gender)}</Badge>
                    </TableCell>
                    <TableCell>
                      <Badge
                        variant={person.livingStatus === LivingStatus.LIVING ? 'success' : 'neutral'}
                      >
                        {person.isArchived ? 'Archived' : formatEnumLabel(person.livingStatus)}
                      </Badge>
                    </TableCell>
                    <TableCell className="space-x-2 whitespace-nowrap text-right">
                      <Link
                        href={`/people/${person.id}`}
                        className="inline-flex min-h-[34px] items-center rounded-full bg-[#F3F0EB] px-3 py-1 text-xs font-medium text-[#3D352E] hover:bg-[#E9E3DA]"
                      >
                        Profile
                      </Link>
                      <Link
                        href={`/tree?focus=${person.id}`}
                        className="inline-flex min-h-[34px] items-center rounded-full bg-[#F9ECED] px-3 py-1 text-xs font-medium text-[#8A1224] hover:bg-[#F3DFE2]"
                      >
                        Tree
                      </Link>
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </TableWrapper>

          <div className="flex flex-wrap items-center justify-between gap-2 rounded-[20px] bg-white px-4 py-3 text-xs text-[#574D44] shadow-warm">
            <div>
              Showing <strong>{total === 0 ? 0 : (page - 1) * limit + 1}</strong>–
              <strong>{Math.min(page * limit, total)}</strong> of <strong>{total}</strong>
            </div>
            <div className="flex items-center gap-2">
              <Button
                size="sm"
                variant="outline"
                onClick={() => setPage((p) => Math.max(1, p - 1))}
                disabled={page <= 1}
              >
                Previous
              </Button>
              <span className="font-semibold">
                {page} / {totalPages}
              </span>
              <Button
                size="sm"
                variant="outline"
                onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                disabled={page >= totalPages}
              >
                Next
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Add Person Side Panel */}
      <Dialog
        open={showAddModal}
        onClose={() => {
          setShowAddModal(false);
          resetAddForm();
        }}
        title="Register new person"
        description="Add a new family record with bilingual names and a documented reason."
        variant="drawer"
        size="lg"
        isDirty={isAddFormDirty}
      >
        {modalError && (
          <Alert variant="error" className="mb-4">
            {modalError}
          </Alert>
        )}

        {duplicateWarnings.length > 0 && (
          <div className="mb-4 space-y-2 rounded-xl border border-amber-300 bg-amber-50 p-4">
            <p className="text-xs font-bold text-amber-900">Potential duplicates detected:</p>
            <div className="max-h-36 space-y-2 overflow-y-auto">
              {duplicateWarnings.map((m, idx) => (
                <div
                  key={idx}
                  className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-amber-200 bg-white p-2.5 text-xs"
                >
                  <div className="min-w-0 break-words">
                    <span lang="ne" className="font-bold text-slate-800">
                      {m.person?.primaryNameNepali}
                    </span>{' '}
                    <span className="text-slate-500">
                      ({m.person?.primaryNameEnglish || 'No English name'})
                    </span>
                    <div className="text-[11px] text-slate-600">
                      Branch: {m.person ? branchLabel(m.person) : 'Unavailable'} ·{' '}
                      {m.person?.generation
                        ? formatGeneration(m.person.generation)
                        : 'Generation unavailable'}
                    </div>
                  </div>
                  <Badge variant="warning">{(m.score || 0) >= 0.85 ? 'Strong match' : 'Possible match'}</Badge>
                </div>
              ))}
            </div>
            <label className="mt-2 flex min-h-[44px] cursor-pointer items-center gap-2 border-t border-amber-200 pt-2 text-xs font-semibold text-amber-950 sm:min-h-0">
              <input
                type="checkbox"
                checked={addForm.allowDuplicateOverride}
                onChange={(e) =>
                  setAddForm({ ...addForm, allowDuplicateOverride: e.target.checked })
                }
                className="h-4 w-4 rounded text-maroon-700 focus:ring-maroon-600"
              />
              <span>I confirm this is a different person (allow duplicate override)</span>
            </label>
          </div>
        )}

        <form id="add-person-form" onSubmit={handleCreatePerson} className="space-y-4">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="First name in Nepali" htmlFor="add-first-ne" required>
              <Input
                id="add-first-ne"
                lang="ne"
                required
                value={addForm.firstNameNepali}
                onChange={(e) => setAddForm({ ...addForm, firstNameNepali: e.target.value })}
              />
            </Field>
            <Field label="Last name in Nepali" htmlFor="add-last-ne">
              <Input
                id="add-last-ne"
                lang="ne"
                value={addForm.lastNameNepali}
                onChange={(e) => setAddForm({ ...addForm, lastNameNepali: e.target.value })}
              />
            </Field>
            <Field label="First name in English" htmlFor="add-first-en">
              <Input
                id="add-first-en"
                placeholder="e.g. Ram Prasad"
                value={addForm.firstNameEnglish}
                onChange={(e) => setAddForm({ ...addForm, firstNameEnglish: e.target.value })}
              />
            </Field>
            <Field label="Last name in English" htmlFor="add-last-en">
              <Input
                id="add-last-en"
                value={addForm.lastNameEnglish}
                onChange={(e) => setAddForm({ ...addForm, lastNameEnglish: e.target.value })}
              />
            </Field>
            <Field label="Gender" htmlFor="add-gender" required>
              <Select
                id="add-gender"
                value={addForm.gender}
                onChange={(e) => setAddForm({ ...addForm, gender: e.target.value as Gender })}
              >
                <option value={Gender.MALE}>Male</option>
                <option value={Gender.FEMALE}>Female</option>
                <option value={Gender.OTHER}>Other</option>
              </Select>
            </Field>
            <Field label="Branch" htmlFor="add-branch" required>
              <Select
                id="add-branch"
                required
                value={addForm.branchId}
                onChange={(e) => setAddForm({ ...addForm, branchId: e.target.value })}
              >
                {branches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.nameEnglish ? `${b.nameEnglish} (${b.nameNepali})` : b.nameNepali}
                  </option>
                ))}
              </Select>
            </Field>
            <Field label="Generation" htmlFor="add-gen" required>
              <Input
                id="add-gen"
                type="number"
                required
                value={addForm.generation}
                onChange={(e) =>
                  setAddForm({ ...addForm, generation: parseInt(e.target.value, 10) || 1 })
                }
              />
            </Field>
            <Field label="Date of birth (BS)" htmlFor="add-dob-bs">
              <Input
                id="add-dob-bs"
                placeholder="YYYY-MM-DD (e.g. 2045-04-12)"
                value={addForm.birthDateBs}
                onChange={(e) => setAddForm({ ...addForm, birthDateBs: e.target.value })}
              />
            </Field>
          </div>

          <Field
            label="Who can see this"
            htmlFor="add-visibility"
            hint="Applies to birth date, phone and address."
          >
            <Select
              id="add-visibility"
              value={addForm.privacyVisibility}
              onChange={(e) =>
                setAddForm({ ...addForm, privacyVisibility: e.target.value as PrivacyVisibility | '' })
              }
            >
              <option value="">
                Standard (recommended): phone and address close family only, birth date verified members
              </option>
              <option value={PrivacyVisibility.IMMEDIATE_FAMILY}>Close family only</option>
              <option value={PrivacyVisibility.PRIVATE}>Private</option>
              <option value={PrivacyVisibility.VERIFIED_COMMUNITY}>All verified members</option>
            </Select>
          </Field>

          <Field
            label="Why are you adding this person?"
            htmlFor="add-justification"
            hint="Record the source or reason for adding this person."
            required
          >
            <Textarea
              id="add-justification"
              required
              rows={3}
              placeholder="Enter the administrative source or reason for adding this record..."
              value={addForm.justificationReason}
              onChange={(e) => setAddForm({ ...addForm, justificationReason: e.target.value })}
            />
          </Field>

          <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
            <Button
              variant="outline"
              onClick={() => {
                setShowAddModal(false);
                resetAddForm();
              }}
            >
              Cancel
            </Button>
            <Button variant="primary" type="submit" disabled={creatingPerson}>
              {creatingPerson ? 'Saving...' : 'Save person'}
            </Button>
          </div>
        </form>
      </Dialog>
    </PageContainer>
  );
}
