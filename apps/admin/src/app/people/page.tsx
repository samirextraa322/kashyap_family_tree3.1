'use client';

import React, { useState, useEffect, useCallback } from 'react';
import Link from 'next/link';
import { Plus, X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  Field,
  Input,
  PageHeader,
  Select,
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

const DEFAULT_LAST_NAME_NE = 'अधिकारी';

export default function PeoplePage() {
  const { accessToken } = useAuth();
  const token = accessToken;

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
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [showAddModal, setShowAddModal] = useState(false);
  const [addForm, setAddForm] = useState({
    firstNameNepali: '',
    lastNameNepali: DEFAULT_LAST_NAME_NE,
    firstNameEnglish: '',
    lastNameEnglish: 'Adhikari',
    gender: Gender.MALE,
    livingStatus: LivingStatus.LIVING,
    branchId: '',
    generation: 4,
    birthDateBs: '',
    justificationReason: '',
    privacyVisibility: PrivacyVisibility.PUBLIC,
    allowDuplicateOverride: false,
  });
  const [duplicateWarnings, setDuplicateWarnings] = useState<
    Array<{ person?: PersonSearchItemDto; score?: number }>
  >([]);
  const [, setEvaluatingDuplicates] = useState(false);
  const [creatingPerson, setCreatingPerson] = useState(false);
  const [modalError, setModalError] = useState<string | null>(null);

  const [exporting, setExporting] = useState(false);

  useEffect(() => {
    ApiClient.listBranches()
      .then((b) => {
        setBranches(b);
        if (b.length > 0 && !addForm.branchId) {
          setAddForm((prev) => ({ ...prev, branchId: b[0].id }));
        }
      })
      .catch((err) => console.error('Failed to load branches', err));
  }, []);

  const fetchPersons = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await ApiClient.searchPersons(
        {
          query: query.trim() || undefined,
          branchId: branchId || undefined,
          generation: generation ? parseInt(generation, 10) : undefined,
          livingStatus: (livingStatus as LivingStatus) || undefined,
          gender: (gender as Gender) || undefined,
          page,
          limit,
        },
        token || undefined,
      );
      setItems(res.items);
      setTotal(res.total);
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Unable to load people directory');
    } finally {
      setLoading(false);
    }
  }, [query, branchId, generation, livingStatus, gender, page, limit, token]);

  useEffect(() => {
    void fetchPersons();
  }, [fetchPersons]);

  useEffect(() => {
    if (!showAddModal || (!addForm.firstNameNepali && !addForm.firstNameEnglish)) {
      setDuplicateWarnings([]);
      return;
    }

    const timer = setTimeout(async () => {
      if (!token) return;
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
        setDuplicateWarnings(matches);
      } catch {
        // Silently ignore evaluation errors
      } finally {
        setEvaluatingDuplicates(false);
      }
    }, 400);

    return () => clearTimeout(timer);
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

  const handleCreatePerson = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token) return;
    if (!addForm.justificationReason.trim()) {
      setModalError('Justification reason is required.');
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
          dobVisibility: addForm.privacyVisibility,
          phoneVisibility: addForm.privacyVisibility,
          addressVisibility: addForm.privacyVisibility,
        },
        token,
      );
      setShowAddModal(false);
      setAddForm({
        firstNameNepali: '',
        lastNameNepali: DEFAULT_LAST_NAME_NE,
        firstNameEnglish: '',
        lastNameEnglish: 'Adhikari',
        gender: Gender.MALE,
        livingStatus: LivingStatus.LIVING,
        branchId: branches[0]?.id || '',
        generation: 4,
        birthDateBs: '',
        justificationReason: '',
        privacyVisibility: PrivacyVisibility.PUBLIC,
        allowDuplicateOverride: false,
      });
      void fetchPersons();
    } catch (err: unknown) {
      setModalError(err instanceof Error ? err.message : 'Failed to create person');
    } finally {
      setCreatingPerson(false);
    }
  };

  const handleExport = async (format: 'json' | 'csv') => {
    if (!token) return;
    setExporting(true);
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
          : [
              'id,primaryNameNepali,primaryNameEnglish,branchId,generation,livingStatus',
              ...(res.persons || []).map(
                (p) =>
                  `"${p.id}","${p.primaryNameNepali || ''}","${p.primaryNameEnglish || ''}","${
                    p.branchId || ''
                  }","${p.generation || ''}","${p.livingStatus || ''}"`,
              ),
            ].join('\n');
      const mime = format === 'json' ? 'application/json' : 'text/csv;charset=utf-8;';
      const blob = new Blob([content], { type: mime });
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.setAttribute('download', `genealogy_export_${Date.now()}.${format}`);
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
    } catch (err: unknown) {
      alert(`Export failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    } finally {
      setExporting(false);
    }
  };

  const totalPages = Math.ceil(total / limit) || 1;

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Family records"
        title="People Directory"
        description="Search, register, and manage genealogy records across branches and generations."
        actions={
          <>
            <div className="inline-flex overflow-hidden rounded-lg border border-slate-300 bg-white">
              <button
                type="button"
                onClick={() => void handleExport('json')}
                disabled={exporting}
                className="border-r border-slate-200 px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-50"
              >
                Export JSON
              </button>
              <button
                type="button"
                onClick={() => void handleExport('csv')}
                disabled={exporting}
                className="px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-50"
              >
                Export CSV
              </button>
            </div>
            <Button variant="primary" size="sm" onClick={() => setShowAddModal(true)}>
              <Plus className="h-4 w-4" aria-hidden="true" />
              Add Person
            </Button>
          </>
        }
      />

      {/* Filter Bar */}
      <Card>
        <CardContent>
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-5">
            <div className="lg:col-span-2">
              <Field label="Bilingual Search" htmlFor="people-search">
                <Input
                  id="people-search"
                  type="text"
                  placeholder="Name or location (Nepali / English)..."
                  value={query}
                  onChange={(e) => {
                    setQuery(e.target.value);
                    setPage(1);
                  }}
                />
              </Field>
            </div>

            <Field label="Branch" htmlFor="people-branch">
              <Select
                id="people-branch"
                value={branchId}
                onChange={(e) => {
                  setBranchId(e.target.value);
                  setPage(1);
                }}
              >
                <option value="">All Branches</option>
                {branches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.nameNepali} ({b.nameEnglish})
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

            <Field label="Living Status" htmlFor="people-status">
              <Select
                id="people-status"
                value={livingStatus}
                onChange={(e) => {
                  setLivingStatus(e.target.value);
                  setPage(1);
                }}
              >
                <option value="">All</option>
                <option value={LivingStatus.LIVING}>Living</option>
                <option value={LivingStatus.DECEASED}>Deceased</option>
              </Select>
            </Field>
          </div>
        </CardContent>
      </Card>

      {error && <Alert variant="error">{error}</Alert>}

      {/* Directory Table */}
      <TableWrapper>
        <Table>
          <TableHead>
            <TableRow>
              <TableHeaderCell>Full Name</TableHeaderCell>
              <TableHeaderCell>Branch</TableHeaderCell>
              <TableHeaderCell>Gen</TableHeaderCell>
              <TableHeaderCell>Gender</TableHeaderCell>
              <TableHeaderCell>Status</TableHeaderCell>
              <TableHeaderCell className="text-right">Actions</TableHeaderCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {loading ? (
              <TableRow>
                <TableCell colSpan={6} className="py-8 text-center text-slate-500">
                  Loading...
                </TableCell>
              </TableRow>
            ) : items.length === 0 ? (
              <TableRow>
                <TableCell colSpan={6} className="py-8 text-center text-slate-500">
                  No persons found.
                </TableCell>
              </TableRow>
            ) : (
              items.map((person) => (
                <TableRow key={person.id}>
                  <TableCell>
                    <div lang="ne" className="font-semibold text-slate-900">
                      {person.primaryNameNepali}
                    </div>
                    {person.primaryNameEnglish && (
                      <div className="text-xs text-slate-500">{person.primaryNameEnglish}</div>
                    )}
                  </TableCell>
                  <TableCell className="text-slate-700">{person.branchName || '—'}</TableCell>
                  <TableCell className="font-mono text-slate-700">
                    {person.generation ? `G${person.generation}` : '—'}
                  </TableCell>
                  <TableCell>
                    <Badge variant="neutral">{formatEnumLabel(person.gender)}</Badge>
                  </TableCell>
                  <TableCell>
                    <Badge
                      variant={person.livingStatus === LivingStatus.LIVING ? 'success' : 'neutral'}
                    >
                      {formatEnumLabel(person.livingStatus)}
                    </Badge>
                  </TableCell>
                  <TableCell className="whitespace-nowrap text-right space-x-2">
                    <Link
                      href={`/people/${person.id}`}
                      className="inline-flex rounded-md bg-slate-100 px-2.5 py-1 text-xs font-medium text-slate-800 hover:bg-slate-200"
                    >
                      Profile
                    </Link>
                    <Link
                      href={`/tree?focus=${person.id}`}
                      className="inline-flex rounded-md bg-maroon-50 px-2.5 py-1 text-xs font-medium text-maroon-800 hover:bg-maroon-100"
                    >
                      Tree
                    </Link>
                  </TableCell>
                </TableRow>
              ))
            )}
          </TableBody>
        </Table>

        <div className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-200 bg-slate-50 px-4 py-3 text-xs text-slate-600">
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
              Prev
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
      </TableWrapper>

      {/* Add Person Modal */}
      {showAddModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-slate-900/50 p-4">
          <div
            role="dialog"
            aria-modal="true"
            aria-label="Register New Person"
            className="my-8 max-h-[90vh] w-full max-w-2xl overflow-y-auto rounded-2xl border border-slate-200 bg-white p-6 shadow-xl"
          >
            <div className="mb-4 flex items-center justify-between border-b border-slate-100 pb-3">
              <h3 className="text-lg font-bold text-slate-900">Register New Person</h3>
              <button
                type="button"
                aria-label="Close"
                onClick={() => setShowAddModal(false)}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
              >
                <X className="h-5 w-5" aria-hidden="true" />
              </button>
            </div>

            {modalError && (
              <Alert variant="error" className="mb-4">
                {modalError}
              </Alert>
            )}

            {duplicateWarnings.length > 0 && (
              <div className="mb-4 space-y-2 rounded-xl border border-amber-300 bg-amber-50 p-4">
                <p className="text-xs font-bold text-amber-900">Potential Duplicates Detected:</p>
                <div className="max-h-36 space-y-2 overflow-y-auto">
                  {duplicateWarnings.map((m, idx) => (
                    <div
                      key={idx}
                      className="flex items-center justify-between rounded-lg border border-amber-200 bg-white p-2.5 text-xs"
                    >
                      <div>
                        <span lang="ne" className="font-bold text-slate-800">
                          {m.person?.primaryNameNepali}
                        </span>{' '}
                        <span className="text-slate-500">
                          ({m.person?.primaryNameEnglish || 'N/A'})
                        </span>
                        <div className="text-[11px] text-slate-600">
                          Branch: {m.person?.branchName || '—'} · Gen: G{m.person?.generation || '?'}
                        </div>
                      </div>
                      <Badge variant="warning">{Math.round((m.score || 0) * 100)}% Match</Badge>
                    </div>
                  ))}
                </div>
                <label className="mt-2 flex cursor-pointer items-center gap-2 border-t border-amber-200 pt-2 text-xs font-semibold text-amber-950">
                  <input
                    type="checkbox"
                    checked={addForm.allowDuplicateOverride}
                    onChange={(e) =>
                      setAddForm({ ...addForm, allowDuplicateOverride: e.target.checked })
                    }
                    className="rounded text-maroon-700 focus:ring-maroon-600"
                  />
                  <span>I confirm this is a different person (Allow Duplicate Override)</span>
                </label>
              </div>
            )}

            <form onSubmit={handleCreatePerson} className="space-y-4">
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
                <Field label="Last name in Nepali" htmlFor="add-last-ne" required>
                  <Input
                    id="add-last-ne"
                    lang="ne"
                    required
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
                        {b.nameNepali} ({b.nameEnglish})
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

              <Field label="Justification Reason" htmlFor="add-justification" required>
                <Textarea
                  id="add-justification"
                  required
                  rows={2}
                  placeholder="Enter the administrative source or reason for adding this record..."
                  value={addForm.justificationReason}
                  onChange={(e) =>
                    setAddForm({ ...addForm, justificationReason: e.target.value })
                  }
                />
              </Field>

              <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
                <Button variant="outline" onClick={() => setShowAddModal(false)}>
                  Cancel
                </Button>
                <Button variant="primary" type="submit" disabled={creatingPerson}>
                  {creatingPerson ? 'Saving...' : 'Save Person'}
                </Button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
