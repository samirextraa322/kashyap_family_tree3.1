'use client';

import React, { useState, useEffect, useCallback } from 'react';
import { useParams, useRouter } from 'next/navigation';
import Link from 'next/link';
import { X } from 'lucide-react';
import { useAuth } from '../../../context/auth-context';
import { ApiClient } from '../../../lib/api-client';
import { formatEnumLabel } from '../../../lib/format';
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
  Select,
  Skeleton,
  Textarea,
} from '../../../components/ui';
import { PersonInvitationPanel } from '../../../components/person-invitation-panel';
import {
  PersonDetailDto,
  PersonSearchItemDto,
  Gender,
  LivingStatus,
  ParentType,
  SpouseStatus,
  Role,
} from '@kashyap/contracts';

const DEFAULT_LAST_NAME_NE = 'अधिकारी';

export default function PersonProfilePage() {
  const params = useParams();
  const router = useRouter();
  const id = params.id as string;
  const { accessToken, user } = useAuth();
  const token = accessToken;

  const [person, setPerson] = useState<PersonDetailDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [showEditModal, setShowEditModal] = useState(false);
  const [editForm, setEditForm] = useState({
    firstNameNepali: '',
    lastNameNepali: '',
    firstNameEnglish: '',
    lastNameEnglish: '',
    gender: Gender.MALE,
    livingStatus: LivingStatus.LIVING,
    birthDateBs: '',
    deathDateBs: '',
    birthPlace: '',
    moolGhar: '',
    justificationReason: '',
  });
  const [savingEdit, setSavingEdit] = useState(false);
  const [editError, setEditError] = useState<string | null>(null);

  const [showParentModal, setShowParentModal] = useState(false);
  const [parentSearchQuery, setParentSearchQuery] = useState('');
  const [parentSearchResults, setParentSearchResults] = useState<PersonSearchItemDto[]>([]);
  const [selectedParentId, setSelectedParentId] = useState('');
  const [parentType] = useState<ParentType>(ParentType.BIOLOGICAL);

  const [showSpouseModal, setShowSpouseModal] = useState(false);
  const [spouseSearchQuery, setSpouseSearchQuery] = useState('');
  const [spouseSearchResults, setSpouseSearchResults] = useState<PersonSearchItemDto[]>([]);
  const [selectedSpouseId, setSelectedSpouseId] = useState('');
  const [spouseMarriageDateBs, setSpouseMarriageDateBs] = useState('');

  const [showChildModal, setShowChildModal] = useState(false);
  const [childSearchQuery, setChildSearchQuery] = useState('');
  const [childSearchResults, setChildSearchResults] = useState<PersonSearchItemDto[]>([]);
  const [selectedChildId, setSelectedChildId] = useState('');

  const [showArchiveModal, setShowArchiveModal] = useState(false);
  const [archiveReason, setArchiveReason] = useState('');
  const [archiving, setArchiving] = useState(false);

  const fetchPerson = useCallback(async () => {
    if (!id) return;
    setLoading(true);
    setError(null);
    try {
      const data = await ApiClient.getPerson(id, token || undefined);
      setPerson(data);

      const neName = data.names.find((n) => n.language === 'ne');
      const enName = data.names.find((n) => n.language === 'en');

      setEditForm({
        firstNameNepali: neName?.firstName || data.primaryNameNepali,
        lastNameNepali: neName?.lastName || DEFAULT_LAST_NAME_NE,
        firstNameEnglish: enName?.firstName || data.primaryNameEnglish || '',
        lastNameEnglish: enName?.lastName || 'Adhikari',
        gender: data.gender,
        livingStatus: data.livingStatus,
        birthDateBs: data.birthDateBs || '',
        deathDateBs: data.deathDateBs || '',
        birthPlace: data.birthPlace || '',
        moolGhar: data.moolGhar || '',
        justificationReason: '',
      });
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Unable to load person details');
    } finally {
      setLoading(false);
    }
  }, [id, token]);

  useEffect(() => {
    void fetchPerson();
  }, [fetchPerson]);

  const handleSaveEdit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token || !person) return;
    if (!editForm.justificationReason.trim()) {
      setEditError('Justification reason is required.');
      return;
    }

    setSavingEdit(true);
    setEditError(null);
    try {
      await ApiClient.updatePerson(
        person.id,
        {
          names: [
            {
              language: 'ne',
              firstName: editForm.firstNameNepali,
              lastName: editForm.lastNameNepali,
              fullName: `${editForm.firstNameNepali} ${editForm.lastNameNepali}`.trim(),
              isPrimary: true,
            },
            ...(editForm.firstNameEnglish
              ? [
                  {
                    language: 'en' as const,
                    firstName: editForm.firstNameEnglish,
                    lastName: editForm.lastNameEnglish,
                    fullName: `${editForm.firstNameEnglish} ${editForm.lastNameEnglish}`.trim(),
                    isPrimary: false,
                  },
                ]
              : []),
          ],
          gender: editForm.gender,
          livingStatus: editForm.livingStatus,
          birthDateBs: editForm.birthDateBs || undefined,
          deathDateBs: editForm.deathDateBs || undefined,
          birthPlace: editForm.birthPlace || undefined,
          moolGhar: editForm.moolGhar || undefined,
          justificationReason: editForm.justificationReason.trim(),
          version: person.version || 1,
        },
        token,
      );
      setShowEditModal(false);
      void fetchPerson();
    } catch (err: unknown) {
      setEditError(err instanceof Error ? err.message : 'Failed to update person');
    } finally {
      setSavingEdit(false);
    }
  };

  const handleArchive = async () => {
    if (!token || !person || !archiveReason.trim()) return;
    setArchiving(true);
    try {
      await ApiClient.archivePerson(person.id, { reason: archiveReason.trim() }, token);
      router.push('/people');
    } catch (err: unknown) {
      alert(`Archive failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
      setArchiving(false);
    }
  };

  const searchCandidateParents = async (q: string) => {
    setParentSearchQuery(q);
    if (q.trim().length >= 2) {
      const res = await ApiClient.searchPersons({ query: q.trim(), limit: 5 }, token || undefined);
      setParentSearchResults(res.items.filter((p) => p.id !== id));
    }
  };

  const handleAddParent = async () => {
    if (!token || !selectedParentId) return;
    try {
      await ApiClient.addParentLink(id, selectedParentId, parentType, token);
      setShowParentModal(false);
      setSelectedParentId('');
      void fetchPerson();
    } catch (err: unknown) {
      alert(`Parent link failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    }
  };

  const handleRemoveParent = async (parentId: string) => {
    if (!token || !confirm('Are you sure you want to remove this parent relationship?')) return;
    try {
      await ApiClient.removeParentLink(id, parentId, token);
      void fetchPerson();
    } catch (err: unknown) {
      alert(`Remove parent failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    }
  };

  const searchCandidateSpouses = async (q: string) => {
    setSpouseSearchQuery(q);
    if (q.trim().length >= 2) {
      const res = await ApiClient.searchPersons({ query: q.trim(), limit: 5 }, token || undefined);
      setSpouseSearchResults(res.items.filter((p) => p.id !== id));
    }
  };

  const handleAddSpouse = async () => {
    if (!token || !selectedSpouseId) return;
    try {
      await ApiClient.addSpouseLink(
        id,
        selectedSpouseId,
        SpouseStatus.CURRENT,
        spouseMarriageDateBs || undefined,
        token,
      );
      setShowSpouseModal(false);
      setSelectedSpouseId('');
      void fetchPerson();
    } catch (err: unknown) {
      alert(`Spouse link failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    }
  };

  const handleRemoveSpouse = async (spouseId: string) => {
    if (!token || !confirm('Are you sure you want to remove this spouse relationship?')) return;
    try {
      await ApiClient.removeSpouseLink(id, spouseId, token);
      void fetchPerson();
    } catch (err: unknown) {
      alert(`Remove spouse failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    }
  };

  const searchCandidateChildren = async (q: string) => {
    setChildSearchQuery(q);
    if (q.trim().length >= 2) {
      const res = await ApiClient.searchPersons({ query: q.trim(), limit: 5 }, token || undefined);
      setChildSearchResults(res.items.filter((p) => p.id !== id));
    }
  };

  const handleAddChild = async () => {
    if (!token || !selectedChildId) return;
    try {
      await ApiClient.addParentLink(selectedChildId, id, ParentType.BIOLOGICAL, token);
      setShowChildModal(false);
      setSelectedChildId('');
      void fetchPerson();
    } catch (err: unknown) {
      alert(`Child link failed: ${err instanceof Error ? err.message : 'Unknown error'}`);
    }
  };

  if (loading) {
    return (
      <div className="space-y-4">
        <Skeleton className="h-9 w-64" />
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-3">
          <Skeleton className="h-64 w-full rounded-xl" />
          <Skeleton className="h-64 w-full rounded-xl" />
          <Skeleton className="h-64 w-full rounded-xl" />
        </div>
      </div>
    );
  }

  if (error || !person) {
    return (
      <Alert variant="error" title="Error">
        <p>{error || 'Person not found.'}</p>
        <Link href="/people" className="mt-3 inline-block text-xs font-semibold underline">
          Back to People Directory
        </Link>
      </Alert>
    );
  }

  return (
    <div className="space-y-6">
      <div className="flex flex-col justify-between gap-4 border-b border-slate-200 pb-5 sm:flex-row sm:items-center">
        <div>
          <div className="mb-1 flex items-center gap-2 text-xs text-slate-500">
            <Link href="/people" className="hover:underline">
              People Directory
            </Link>
            <span>/</span>
            <span lang="ne">{person.primaryNameNepali}</span>
          </div>
          <div className="flex flex-wrap items-center gap-3">
            <h1 lang="ne" className="text-2xl font-bold text-slate-900">
              {person.primaryNameNepali}
            </h1>
            {person.primaryNameEnglish && (
              <span className="text-base text-slate-500">({person.primaryNameEnglish})</span>
            )}
            <Badge variant={person.livingStatus === LivingStatus.LIVING ? 'success' : 'neutral'}>
              {formatEnumLabel(person.livingStatus)}
            </Badge>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <Link
            href={`/tree?focus=${person.id}`}
            className="inline-flex items-center rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
          >
            View Tree
          </Link>
          <Button variant="primary" size="sm" onClick={() => setShowEditModal(true)}>
            Edit
          </Button>
          <Button variant="danger" size="sm" onClick={() => setShowArchiveModal(true)}>
            Archive
          </Button>
        </div>
      </div>

      {token &&
        user &&
        person.id === id &&
        person.branchId &&
        !person.isClaimed &&
        !person.isArchived &&
        person.livingStatus === LivingStatus.LIVING &&
        user.roles.some(
          (role) =>
            role === Role.SUPER_ADMIN ||
            role === Role.BRANCH_ADMIN ||
            role === Role.BRANCH_VERIFIER,
        ) && (
          <PersonInvitationPanel key={`${user.id}:${id}:${token}`} personId={id} accessToken={token} />
        )}

      <div className="grid grid-cols-1 gap-6 lg:grid-cols-3">
        <Card>
          <CardHeader>
            <CardTitle>Personal Info</CardTitle>
          </CardHeader>
          <CardContent>
            <dl className="grid grid-cols-2 gap-4 text-xs">
              <div>
                <dt className="text-slate-500">Canonical ID</dt>
                <dd className="mt-0.5 truncate font-mono text-[11px] text-slate-800">{person.id}</dd>
              </div>
              <div>
                <dt className="text-slate-500">Branch</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">{person.branchName || '—'}</dd>
              </div>
              <div>
                <dt className="text-slate-500">Generation</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">
                  {person.generation ? `Generation ${person.generation}` : 'Unknown'}
                </dd>
              </div>
              <div>
                <dt className="text-slate-500">Gender</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">
                  {formatEnumLabel(person.gender)}
                </dd>
              </div>
              <div>
                <dt className="text-slate-500">Date of birth (BS)</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">
                  {person.birthDateBs || 'Not recorded'}
                </dd>
              </div>
              <div>
                <dt className="text-slate-500">Date of death (BS)</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">{person.deathDateBs || '—'}</dd>
              </div>
              <div>
                <dt className="text-slate-500">Birthplace</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">{person.birthPlace || '—'}</dd>
              </div>
              <div>
                <dt className="text-slate-500">Ancestral home</dt>
                <dd className="mt-0.5 font-semibold text-slate-800">{person.moolGhar || '—'}</dd>
              </div>
              <div>
                <dt className="text-slate-500">Version</dt>
                <dd className="mt-0.5 font-mono text-slate-800">v{person.version || 1}</dd>
              </div>
            </dl>
          </CardContent>
        </Card>

        <Card>
          <CardContent className="space-y-6">
            <div>
              <div className="mb-3 flex items-center justify-between border-b border-slate-100 pb-2">
                <h2 className="text-base font-semibold text-slate-900">Parents</h2>
                <button
                  type="button"
                  onClick={() => setShowParentModal(true)}
                  className="text-xs font-semibold text-maroon-700 hover:underline"
                >
                  + Add parent
                </button>
              </div>
              {person.parents.length === 0 ? (
                <p className="text-xs text-slate-500">No parents linked.</p>
              ) : (
                <div className="space-y-2">
                  {person.parents.map((p) => (
                    <div
                      key={p.id}
                      className="flex items-center justify-between rounded-lg border border-slate-100 bg-slate-50 p-3 text-xs"
                    >
                      <div>
                        <Link
                          href={`/people/${p.personId}`}
                          lang="ne"
                          className="font-bold text-slate-900 hover:underline"
                        >
                          {p.person?.primaryNameNepali || p.personId}
                        </Link>
                        <div className="text-[11px] text-slate-500">
                          {p.person?.gender === Gender.MALE ? 'Father' : 'Mother'} ·{' '}
                          {formatEnumLabel(p.parentType)}
                        </div>
                      </div>
                      <button
                        type="button"
                        onClick={() => void handleRemoveParent(p.personId)}
                        className="px-2 py-1 font-semibold text-red-700 hover:underline"
                      >
                        Remove
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </div>

            <div>
              <div className="mb-3 flex items-center justify-between border-b border-slate-100 pb-2">
                <h2 className="text-base font-semibold text-slate-900">Spouses</h2>
                <button
                  type="button"
                  onClick={() => setShowSpouseModal(true)}
                  className="text-xs font-semibold text-maroon-700 hover:underline"
                >
                  + Add spouse
                </button>
              </div>
              {person.spouses.length === 0 ? (
                <p className="text-xs text-slate-500">No spouses linked.</p>
              ) : (
                <div className="space-y-2">
                  {person.spouses.map((s) => (
                    <div
                      key={s.id}
                      className="flex items-center justify-between rounded-lg border border-slate-100 bg-slate-50 p-3 text-xs"
                    >
                      <div>
                        <Link
                          href={`/people/${s.spousePersonId}`}
                          lang="ne"
                          className="font-bold text-slate-900 hover:underline"
                        >
                          {s.person?.primaryNameNepali || s.spousePersonId}
                        </Link>
                        <div className="text-[11px] text-slate-500">
                          Marriage date: {s.marriageDateBs || 'Unknown'} · {formatEnumLabel(s.status)}
                        </div>
                      </div>
                      <button
                        type="button"
                        onClick={() => void handleRemoveSpouse(s.spousePersonId)}
                        className="px-2 py-1 font-semibold text-red-700 hover:underline"
                      >
                        Remove
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </CardContent>
        </Card>

        <Card>
          <CardHeader className="flex items-center justify-between">
            <CardTitle>Children ({person.children.length})</CardTitle>
            <button
              type="button"
              onClick={() => setShowChildModal(true)}
              className="text-xs font-semibold text-maroon-700 hover:underline"
            >
              + Add child
            </button>
          </CardHeader>
          <CardContent>
            {person.children.length === 0 ? (
              <p className="text-xs text-slate-500">No children linked.</p>
            ) : (
              <div className="max-h-96 space-y-2 overflow-y-auto">
                {person.children.map((c) => (
                  <div
                    key={c.id}
                    className="flex items-center justify-between rounded-lg border border-slate-100 bg-slate-50 p-3 text-xs"
                  >
                    <div>
                      <Link
                        href={`/people/${c.personId}`}
                        lang="ne"
                        className="font-bold text-slate-900 hover:underline"
                      >
                        {c.person?.primaryNameNepali || c.personId}
                      </Link>
                      <div className="text-[11px] text-slate-500">
                        {c.person?.gender === Gender.MALE ? 'Son' : 'Daughter'} ·{' '}
                        {formatEnumLabel(c.person?.livingStatus)}
                      </div>
                    </div>
                    <Link
                      href={`/people/${c.personId}`}
                      className="font-semibold text-maroon-700 hover:underline"
                    >
                      Details
                    </Link>
                  </div>
                ))}
              </div>
            )}
          </CardContent>
        </Card>
      </div>

      {/* Edit Person Modal */}
      {showEditModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-slate-900/50 p-4">
          <div
            role="dialog"
            aria-modal="true"
            aria-label="Edit Person Details"
            className="my-8 max-h-[90vh] w-full max-w-2xl overflow-y-auto rounded-2xl border border-slate-200 bg-white p-6 shadow-xl"
          >
            <div className="mb-4 flex items-center justify-between border-b border-slate-100 pb-3">
              <h3 className="text-lg font-bold text-slate-900">Edit Person Details</h3>
              <button
                type="button"
                aria-label="Close"
                onClick={() => setShowEditModal(false)}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
              >
                <X className="h-5 w-5" aria-hidden="true" />
              </button>
            </div>

            {editError && (
              <Alert variant="error" className="mb-4">
                {editError}
              </Alert>
            )}

            <form onSubmit={handleSaveEdit} className="space-y-4">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <Field label="First name in Nepali" htmlFor="edit-first-ne" required>
                  <Input
                    id="edit-first-ne"
                    lang="ne"
                    required
                    value={editForm.firstNameNepali}
                    onChange={(e) => setEditForm({ ...editForm, firstNameNepali: e.target.value })}
                  />
                </Field>
                <Field label="Last name in Nepali" htmlFor="edit-last-ne" required>
                  <Input
                    id="edit-last-ne"
                    lang="ne"
                    required
                    value={editForm.lastNameNepali}
                    onChange={(e) => setEditForm({ ...editForm, lastNameNepali: e.target.value })}
                  />
                </Field>
                <Field label="First name in English" htmlFor="edit-first-en">
                  <Input
                    id="edit-first-en"
                    value={editForm.firstNameEnglish}
                    onChange={(e) => setEditForm({ ...editForm, firstNameEnglish: e.target.value })}
                  />
                </Field>
                <Field label="Last name in English" htmlFor="edit-last-en">
                  <Input
                    id="edit-last-en"
                    value={editForm.lastNameEnglish}
                    onChange={(e) => setEditForm({ ...editForm, lastNameEnglish: e.target.value })}
                  />
                </Field>
                <Field label="Living Status" htmlFor="edit-living" required>
                  <Select
                    id="edit-living"
                    value={editForm.livingStatus}
                    onChange={(e) =>
                      setEditForm({ ...editForm, livingStatus: e.target.value as LivingStatus })
                    }
                  >
                    <option value={LivingStatus.LIVING}>Living</option>
                    <option value={LivingStatus.DECEASED}>Deceased</option>
                  </Select>
                </Field>
                <Field label="Date of birth (BS)" htmlFor="edit-dob-bs">
                  <Input
                    id="edit-dob-bs"
                    placeholder="YYYY-MM-DD"
                    value={editForm.birthDateBs}
                    onChange={(e) => setEditForm({ ...editForm, birthDateBs: e.target.value })}
                  />
                </Field>
                <Field label="Date of death (BS)" htmlFor="edit-dod-bs">
                  <Input
                    id="edit-dod-bs"
                    placeholder="YYYY-MM-DD"
                    value={editForm.deathDateBs}
                    onChange={(e) => setEditForm({ ...editForm, deathDateBs: e.target.value })}
                  />
                </Field>
                <Field label="Birthplace" htmlFor="edit-birthplace">
                  <Input
                    id="edit-birthplace"
                    value={editForm.birthPlace}
                    onChange={(e) => setEditForm({ ...editForm, birthPlace: e.target.value })}
                  />
                </Field>
                <Field label="Ancestral home (Mool ghar)" htmlFor="edit-mool-ghar">
                  <Input
                    id="edit-mool-ghar"
                    value={editForm.moolGhar}
                    onChange={(e) => setEditForm({ ...editForm, moolGhar: e.target.value })}
                  />
                </Field>
              </div>

              <div className="border-t border-slate-100 pt-3">
                <Field label="Justification Reason" htmlFor="edit-justification" required>
                  <Textarea
                    id="edit-justification"
                    required
                    rows={3}
                    placeholder="Describe the evidence or reason for this change..."
                    value={editForm.justificationReason}
                    onChange={(e) =>
                      setEditForm({ ...editForm, justificationReason: e.target.value })
                    }
                  />
                </Field>
              </div>

              <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
                <Button variant="outline" onClick={() => setShowEditModal(false)}>
                  Cancel
                </Button>
                <Button variant="primary" type="submit" disabled={savingEdit}>
                  {savingEdit ? 'Saving...' : 'Save changes'}
                </Button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Parent Modal */}
      {showParentModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-6 shadow-xl">
            <h3 className="mb-3 text-base font-bold text-slate-900">Add parent</h3>
            <Input
              type="text"
              placeholder="Search parent by name..."
              value={parentSearchQuery}
              onChange={(e) => void searchCandidateParents(e.target.value)}
              className="mb-3"
            />
            <div className="mb-4 max-h-48 space-y-2 overflow-y-auto">
              {parentSearchResults.map((p) => (
                <label
                  key={p.id}
                  className={`block cursor-pointer rounded-lg border p-2 text-xs ${
                    selectedParentId === p.id
                      ? 'border-maroon-600 bg-maroon-50'
                      : 'border-slate-200'
                  }`}
                >
                  <input
                    type="radio"
                    name="parent"
                    value={p.id}
                    checked={selectedParentId === p.id}
                    onChange={() => setSelectedParentId(p.id)}
                    className="mr-2"
                  />
                  <span lang="ne" className="font-bold">
                    {p.primaryNameNepali}
                  </span>{' '}
                  ({p.primaryNameEnglish || 'N/A'})
                </label>
              ))}
            </div>
            <div className="flex justify-end gap-2">
              <Button size="sm" variant="outline" onClick={() => setShowParentModal(false)}>
                Cancel
              </Button>
              <Button
                size="sm"
                variant="primary"
                onClick={() => void handleAddParent()}
                disabled={!selectedParentId}
              >
                Add
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Spouse Modal */}
      {showSpouseModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-6 shadow-xl">
            <h3 className="mb-3 text-base font-bold text-slate-900">Add spouse</h3>
            <Input
              type="text"
              placeholder="Search spouse by name..."
              value={spouseSearchQuery}
              onChange={(e) => void searchCandidateSpouses(e.target.value)}
              className="mb-3"
            />
            <div className="mb-3 max-h-40 space-y-2 overflow-y-auto">
              {spouseSearchResults.map((s) => (
                <label
                  key={s.id}
                  className={`block cursor-pointer rounded-lg border p-2 text-xs ${
                    selectedSpouseId === s.id
                      ? 'border-maroon-600 bg-maroon-50'
                      : 'border-slate-200'
                  }`}
                >
                  <input
                    type="radio"
                    name="spouse"
                    value={s.id}
                    checked={selectedSpouseId === s.id}
                    onChange={() => setSelectedSpouseId(s.id)}
                    className="mr-2"
                  />
                  <span lang="ne" className="font-bold">
                    {s.primaryNameNepali}
                  </span>
                </label>
              ))}
            </div>
            <Input
              type="text"
              placeholder="Marriage date BS (YYYY-MM-DD)"
              value={spouseMarriageDateBs}
              onChange={(e) => setSpouseMarriageDateBs(e.target.value)}
              className="mb-4"
            />
            <div className="flex justify-end gap-2">
              <Button size="sm" variant="outline" onClick={() => setShowSpouseModal(false)}>
                Cancel
              </Button>
              <Button
                size="sm"
                variant="primary"
                onClick={() => void handleAddSpouse()}
                disabled={!selectedSpouseId}
              >
                Add
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Child Modal */}
      {showChildModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-6 shadow-xl">
            <h3 className="mb-3 text-base font-bold text-slate-900">Add child</h3>
            <Input
              type="text"
              placeholder="Search child by name..."
              value={childSearchQuery}
              onChange={(e) => void searchCandidateChildren(e.target.value)}
              className="mb-3"
            />
            <div className="mb-4 max-h-48 space-y-2 overflow-y-auto">
              {childSearchResults.map((c) => (
                <label
                  key={c.id}
                  className={`block cursor-pointer rounded-lg border p-2 text-xs ${
                    selectedChildId === c.id
                      ? 'border-maroon-600 bg-maroon-50'
                      : 'border-slate-200'
                  }`}
                >
                  <input
                    type="radio"
                    name="child"
                    value={c.id}
                    checked={selectedChildId === c.id}
                    onChange={() => setSelectedChildId(c.id)}
                    className="mr-2"
                  />
                  <span lang="ne" className="font-bold">
                    {c.primaryNameNepali}
                  </span>{' '}
                  ({c.primaryNameEnglish || 'N/A'})
                </label>
              ))}
            </div>
            <div className="flex justify-end gap-2">
              <Button size="sm" variant="outline" onClick={() => setShowChildModal(false)}>
                Cancel
              </Button>
              <Button
                size="sm"
                variant="primary"
                onClick={() => void handleAddChild()}
                disabled={!selectedChildId}
              >
                Add
              </Button>
            </div>
          </div>
        </div>
      )}

      {/* Archive Modal */}
      {showArchiveModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-6 shadow-xl">
            <h3 className="mb-2 text-base font-bold text-red-900">Archive Record</h3>
            <p className="mb-4 text-xs text-slate-600">
              Archived records are removed from active search and directory views. A reason is
              required.
            </p>
            <Textarea
              required
              rows={3}
              placeholder="Reason for archiving..."
              value={archiveReason}
              onChange={(e) => setArchiveReason(e.target.value)}
              className="mb-4 text-xs"
            />
            <div className="flex justify-end gap-2">
              <Button size="sm" variant="outline" onClick={() => setShowArchiveModal(false)}>
                Cancel
              </Button>
              <Button
                size="sm"
                variant="danger"
                onClick={() => void handleArchive()}
                disabled={archiving || !archiveReason.trim()}
              >
                {archiving ? 'Archiving...' : 'Archive'}
              </Button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
