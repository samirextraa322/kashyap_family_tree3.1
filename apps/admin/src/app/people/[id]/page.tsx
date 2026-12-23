'use client';

import React, { useState, useEffect, useCallback, useRef } from 'react';
import { useParams, useRouter } from 'next/navigation';
import Link from 'next/link';
import { AlertTriangle, History, Mail, Network, Pencil, Trash2, User, Users } from 'lucide-react';
import { useAuth } from '../../../context/auth-context';
import { ApiClient } from '../../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel, formatGeneration } from '../../../lib/format';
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
  IdWithCopy,
  Input,
  PageContainer,
  Select,
  Skeleton,
  Tabs,
  Textarea,
  type TabItem,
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

type PersonTab = 'overview' | 'family' | 'invitation' | 'history';

export default function PersonProfilePage() {
  const params = useParams();
  const router = useRouter();
  const id = params.id as string;
  const { accessToken, user, isLoading: sessionLoading } = useAuth();
  const token = accessToken;
  // A background session refresh replaces the token. Read the newest one when needed, but do not reload:
  // that would throw away what the reviewer has open.
  const tokenRef = useRef(token);
  tokenRef.current = token;

  const [person, setPerson] = useState<PersonDetailDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [activeTab, setActiveTab] = useState<PersonTab>('overview');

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
    if (!id || sessionLoading) return;
    setLoading(true);
    setError(null);
    try {
      const data = await ApiClient.getPerson(id, tokenRef.current || undefined);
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
  }, [id, user?.id, sessionLoading]); // eslint-disable-line react-hooks/exhaustive-deps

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
    setActionError(null);
    try {
      await ApiClient.archivePerson(person.id, { reason: archiveReason.trim() }, token);
      router.push('/people');
    } catch (err: unknown) {
      setActionError(err instanceof Error ? err.message : 'Archive failed');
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
    setActionError(null);
    try {
      await ApiClient.addParentLink(id, selectedParentId, parentType, token);
      setShowParentModal(false);
      setSelectedParentId('');
      setParentSearchQuery('');
      setParentSearchResults([]);
      void fetchPerson();
    } catch (err: unknown) {
      setActionError(err instanceof Error ? err.message : 'Parent link failed');
    }
  };

  const handleRemoveParent = async (parentId: string) => {
    if (!token || !confirm('Are you sure you want to remove this parent relationship?')) return;
    setActionError(null);
    try {
      await ApiClient.removeParentLink(id, parentId, token);
      void fetchPerson();
    } catch (err: unknown) {
      setActionError(err instanceof Error ? err.message : 'Remove parent failed');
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
    setActionError(null);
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
      setSpouseSearchQuery('');
      setSpouseSearchResults([]);
      setSpouseMarriageDateBs('');
      void fetchPerson();
    } catch (err: unknown) {
      setActionError(err instanceof Error ? err.message : 'Spouse link failed');
    }
  };

  const handleRemoveSpouse = async (spouseId: string) => {
    if (!token || !confirm('Are you sure you want to remove this spouse relationship?')) return;
    setActionError(null);
    try {
      await ApiClient.removeSpouseLink(id, spouseId, token);
      void fetchPerson();
    } catch (err: unknown) {
      setActionError(err instanceof Error ? err.message : 'Remove spouse failed');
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
    setActionError(null);
    try {
      await ApiClient.addParentLink(selectedChildId, id, ParentType.BIOLOGICAL, token);
      setShowChildModal(false);
      setSelectedChildId('');
      setChildSearchQuery('');
      setChildSearchResults([]);
      void fetchPerson();
    } catch (err: unknown) {
      setActionError(err instanceof Error ? err.message : 'Child link failed');
    }
  };

  if (loading) {
    return (
      <PageContainer aria-label="Loading person profile">
        <Skeleton className="h-10 w-64" />
        <Skeleton className="h-10 w-96" />
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
          <Skeleton className="h-64 w-full rounded-xl" />
          <Skeleton className="h-64 w-full rounded-xl" />
        </div>
      </PageContainer>
    );
  }

  if (error || !person) {
    return (
      <PageContainer>
        <ErrorState
          title="Could not load person"
          message={error || 'Person not found.'}
          onRetry={() => void fetchPerson()}
        />
        <Link href="/people" className="inline-block text-sm font-semibold text-maroon-700 hover:underline">
          Back to people directory
        </Link>
      </PageContainer>
    );
  }

  const canInvite = Boolean(
    token &&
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
      ),
  );

  const tabItems: TabItem<PersonTab>[] = [
    { id: 'overview', label: 'Overview', icon: User },
    {
      id: 'family',
      label: 'Family',
      count: person.parents.length + person.spouses.length + person.children.length,
      icon: Users,
    },
    ...(canInvite ? [{ id: 'invitation' as const, label: 'Invitation', icon: Mail }] : []),
    { id: 'history', label: 'History', icon: History },
  ];

  const isEditDirty = Boolean(editForm.justificationReason.trim());

  const personRecord = person as PersonDetailDto & {
    createdAt?: string;
    updatedAt?: string;
  };

  return (
    <PageContainer>
      {/* Person Header */}
      <div className="flex flex-col justify-between gap-4 border-b border-slate-200 pb-5 sm:flex-row sm:items-start">
        <div className="min-w-0 space-y-2">
          <div className="flex flex-wrap items-center gap-2">
            <h1 lang="ne" className="text-2xl font-bold text-slate-900 sm:text-3xl">
              {person.primaryNameNepali}
            </h1>
            {person.primaryNameEnglish && (
              <span className="text-lg text-slate-600">{person.primaryNameEnglish}</span>
            )}
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <Badge variant={person.livingStatus === LivingStatus.LIVING ? 'success' : 'neutral'}>
              {formatEnumLabel(person.livingStatus)}
            </Badge>
            <Badge variant="maroon">
              {person.generation ? formatGeneration(person.generation) : 'Generation unavailable'}
            </Badge>
            {person.branchName && <Badge variant="neutral">{person.branchName}</Badge>}
            {person.isArchived && <Badge variant="danger">Archived</Badge>}
            {person.isClaimed && <Badge variant="info">Claimed by account</Badge>}
          </div>
          <IdWithCopy id={person.id} label="Record ID" />
        </div>

        <div className="flex shrink-0 flex-wrap items-center gap-2">
          <Link
            href={`/tree?focus=${person.id}`}
            className="inline-flex min-h-[44px] items-center gap-1.5 rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 sm:min-h-[38px]"
          >
            <Network className="h-4 w-4" aria-hidden="true" />
            <span>View tree</span>
          </Link>
          <Button variant="primary" size="sm" onClick={() => setShowEditModal(true)}>
            <Pencil className="h-3.5 w-3.5" aria-hidden="true" />
            <span>Edit</span>
          </Button>
        </div>
      </div>

      {actionError && (
        <Alert variant="error" title="Action failed">
          {actionError}
        </Alert>
      )}

      <Tabs
        items={tabItems}
        value={activeTab}
        onChange={setActiveTab}
        ariaLabel="Person record sections"
      />

      {activeTab === 'overview' && (
        <div role="tabpanel" id="panel-overview" aria-labelledby="tab-overview" className="space-y-6">
          <Card>
            <CardHeader>
              <CardTitle>Personal information</CardTitle>
            </CardHeader>
            <CardContent>
              <dl className="grid grid-cols-1 gap-5 text-sm sm:grid-cols-2 lg:grid-cols-3">
                <div>
                  <dt className="text-xs font-medium text-slate-500">Branch</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.branchName || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Generation</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.generation ? formatGeneration(person.generation) : 'Unknown'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Gender</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {formatEnumLabel(person.gender)}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Date of birth (BS)</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.birthDateBs || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Date of death (BS)</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.deathDateBs || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Birthplace</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.birthPlace || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Ancestral home</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.moolGhar || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Living status</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {formatEnumLabel(person.livingStatus)}
                  </dd>
                </div>
              </dl>
            </CardContent>
          </Card>

          <Card>
            <CardHeader className="flex flex-row items-center justify-between">
              <CardTitle>Family summary</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setActiveTab('family')}>
                Manage family links
              </Button>
            </CardHeader>
            <CardContent>
              <div className="grid grid-cols-1 gap-4 text-sm sm:grid-cols-3">
                <div className="rounded-lg border border-slate-100 bg-slate-50 p-4">
                  <p className="text-xs text-slate-500">Parents</p>
                  <p className="mt-1 text-2xl font-bold text-slate-900">{person.parents.length}</p>
                </div>
                <div className="rounded-lg border border-slate-100 bg-slate-50 p-4">
                  <p className="text-xs text-slate-500">Spouses</p>
                  <p className="mt-1 text-2xl font-bold text-slate-900">{person.spouses.length}</p>
                </div>
                <div className="rounded-lg border border-slate-100 bg-slate-50 p-4">
                  <p className="text-xs text-slate-500">Children</p>
                  <p className="mt-1 text-2xl font-bold text-slate-900">{person.children.length}</p>
                </div>
              </div>
            </CardContent>
          </Card>
        </div>
      )}

      {activeTab === 'family' && (
        <div
          role="tabpanel"
          id="panel-family"
          aria-labelledby="tab-family"
          className="grid grid-cols-1 gap-6 lg:grid-cols-3"
        >
          <Card>
            <CardHeader className="flex flex-row items-center justify-between gap-2">
              <CardTitle>Parents ({person.parents.length})</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setShowParentModal(true)}>
                Add parent
              </Button>
            </CardHeader>
            <CardContent>
              {person.parents.length === 0 ? (
                <EmptyState
                  title="No parents linked"
                  description="Link verified parent records to complete the upward lineage."
                />
              ) : (
                <div className="space-y-2">
                  {person.parents.map((p) => (
                    <div
                      key={p.id}
                      className="flex items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
                    >
                      <div className="min-w-0">
                        <Link
                          href={`/people/${p.personId}`}
                          lang="ne"
                          className="block truncate font-semibold text-maroon-800 hover:underline"
                        >
                          {p.person?.primaryNameNepali || 'Linked person'}
                        </Link>
                        <p className="text-xs text-slate-600">
                          {p.person?.gender === Gender.MALE ? 'Father' : 'Mother'} ·{' '}
                          {formatEnumLabel(p.parentType)}
                        </p>
                      </div>
                      <button
                        type="button"
                        onClick={() => void handleRemoveParent(p.personId)}
                        className="shrink-0 rounded px-2 py-1 text-xs font-semibold text-red-700 hover:bg-red-50"
                      >
                        Remove
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>

          <Card>
            <CardHeader className="flex flex-row items-center justify-between gap-2">
              <CardTitle>Spouses ({person.spouses.length})</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setShowSpouseModal(true)}>
                Add spouse
              </Button>
            </CardHeader>
            <CardContent>
              {person.spouses.length === 0 ? (
                <EmptyState
                  title="No spouses linked"
                  description="Link a spouse record and optional marriage date in BS."
                />
              ) : (
                <div className="space-y-2">
                  {person.spouses.map((s) => (
                    <div
                      key={s.id}
                      className="flex items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
                    >
                      <div className="min-w-0">
                        <Link
                          href={`/people/${s.spousePersonId}`}
                          lang="ne"
                          className="block truncate font-semibold text-maroon-800 hover:underline"
                        >
                          {s.person?.primaryNameNepali || 'Linked spouse'}
                        </Link>
                        <p className="text-xs text-slate-600">
                          Marriage date: {s.marriageDateBs || 'Unknown'} · {formatEnumLabel(s.status)}
                        </p>
                      </div>
                      <button
                        type="button"
                        onClick={() => void handleRemoveSpouse(s.spousePersonId)}
                        className="shrink-0 rounded px-2 py-1 text-xs font-semibold text-red-700 hover:bg-red-50"
                      >
                        Remove
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>

          <Card>
            <CardHeader className="flex flex-row items-center justify-between gap-2">
              <CardTitle>Children ({person.children.length})</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setShowChildModal(true)}>
                Add child
              </Button>
            </CardHeader>
            <CardContent>
              {person.children.length === 0 ? (
                <EmptyState
                  title="No children linked"
                  description="Link child records to extend the descending tree."
                />
              ) : (
                <div className="max-h-96 space-y-2 overflow-y-auto">
                  {person.children.map((c) => (
                    <div
                      key={c.id}
                      className="flex items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
                    >
                      <div className="min-w-0">
                        <Link
                          href={`/people/${c.personId}`}
                          lang="ne"
                          className="block truncate font-semibold text-maroon-800 hover:underline"
                        >
                          {c.person?.primaryNameNepali || 'Linked child'}
                        </Link>
                        <p className="text-xs text-slate-600">
                          {c.person?.gender === Gender.MALE ? 'Son' : 'Daughter'} ·{' '}
                          {formatEnumLabel(c.person?.livingStatus)}
                        </p>
                      </div>
                      <Link
                        href={`/people/${c.personId}`}
                        className="shrink-0 text-xs font-semibold text-maroon-700 hover:underline"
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
      )}

      {activeTab === 'invitation' && canInvite && token && user && (
        <div role="tabpanel" id="panel-invitation" aria-labelledby="tab-invitation">
          <PersonInvitationPanel key={`${user.id}:${id}:${token}`} personId={id} accessToken={token} />
        </div>
      )}

      {activeTab === 'history' && (
        <div role="tabpanel" id="panel-history" aria-labelledby="tab-history">
          <Card>
            <CardHeader>
              <CardTitle>Record history</CardTitle>
            </CardHeader>
            <CardContent className="space-y-4">
              <dl className="grid grid-cols-1 gap-4 text-sm sm:grid-cols-2">
                <div>
                  <dt className="text-xs font-medium text-slate-500">Current version</dt>
                  <dd className="mt-1 font-mono text-slate-900">v{person.version || 1}</dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Claim status</dt>
                  <dd className="mt-1 text-slate-900">
                    {person.isClaimed ? 'Claimed by a verified member account' : 'Not claimed'}
                  </dd>
                </div>
                {personRecord.createdAt && (
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Created</dt>
                    <dd className="mt-1 text-slate-900">
                      {formatDateTimeNepal(personRecord.createdAt)}
                    </dd>
                  </div>
                )}
                {personRecord.updatedAt && (
                  <div>
                    <dt className="text-xs font-medium text-slate-500">Last updated</dt>
                    <dd className="mt-1 text-slate-900">
                      {formatDateTimeNepal(personRecord.updatedAt)}
                    </dd>
                  </div>
                )}
              </dl>
              <div className="border-t border-slate-100 pt-4">
                <Link
                  href={`/audit`}
                  className="text-sm font-medium text-maroon-700 hover:underline"
                >
                  Open full audit history
                </Link>
              </div>
            </CardContent>
          </Card>
        </div>
      )}

      {/* Destructive actions grouped at the bottom */}
      <Card className="border-red-200 bg-red-50/40">
        <CardHeader className="border-red-100">
          <div className="flex items-center gap-2 text-red-900">
            <AlertTriangle className="h-4 w-4" aria-hidden="true" />
            <CardTitle className="text-red-900">Danger zone</CardTitle>
          </div>
        </CardHeader>
        <CardContent className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <p className="text-sm font-medium text-slate-900">Archive this person record</p>
            <p className="text-xs text-slate-600">
              Removes this record from active search and directory views. A written reason is required and audited.
            </p>
          </div>
          <Button variant="danger" size="sm" onClick={() => setShowArchiveModal(true)}>
            <Trash2 className="h-3.5 w-3.5" aria-hidden="true" />
            <span>Archive</span>
          </Button>
        </CardContent>
      </Card>

      {/* Edit Person Side Panel */}
      <Dialog
        open={showEditModal}
        onClose={() => setShowEditModal(false)}
        title="Edit person details"
        description="Updates are saved as a new version and require a documented reason."
        variant="drawer"
        size="lg"
        isDirty={isEditDirty}
      >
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
            <Field label="Living status" htmlFor="edit-living" required>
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
            <Field label="Justification reason" htmlFor="edit-justification" required>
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
      </Dialog>

      {/* Parent Dialog */}
      <Dialog
        open={showParentModal}
        onClose={() => setShowParentModal(false)}
        title="Add parent"
        variant="dialog"
        size="sm"
        isDirty={Boolean(parentSearchQuery.trim() || selectedParentId)}
        footer={
          <>
            <Button size="sm" variant="outline" onClick={() => setShowParentModal(false)}>
              Cancel
            </Button>
            <Button
              size="sm"
              variant="primary"
              onClick={() => void handleAddParent()}
              disabled={!selectedParentId}
            >
              Add parent
            </Button>
          </>
        }
      >
        <div className="space-y-3">
          <Field label="Search by name" htmlFor="parent-search">
            <Input
              id="parent-search"
              type="text"
              placeholder="Search parent by name..."
              value={parentSearchQuery}
              onChange={(e) => void searchCandidateParents(e.target.value)}
            />
          </Field>
          <div className="max-h-56 space-y-2 overflow-y-auto">
            {parentSearchResults.map((p) => (
              <label
                key={p.id}
                className={`block cursor-pointer rounded-lg border p-2.5 text-xs ${
                  selectedParentId === p.id
                    ? 'border-maroon-600 bg-maroon-50'
                    : 'border-slate-200 hover:bg-slate-50'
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
                {p.primaryNameEnglish ? `(${p.primaryNameEnglish})` : ''}
              </label>
            ))}
          </div>
        </div>
      </Dialog>

      {/* Spouse Dialog */}
      <Dialog
        open={showSpouseModal}
        onClose={() => setShowSpouseModal(false)}
        title="Add spouse"
        variant="dialog"
        size="sm"
        isDirty={Boolean(spouseSearchQuery.trim() || selectedSpouseId || spouseMarriageDateBs.trim())}
        footer={
          <>
            <Button size="sm" variant="outline" onClick={() => setShowSpouseModal(false)}>
              Cancel
            </Button>
            <Button
              size="sm"
              variant="primary"
              onClick={() => void handleAddSpouse()}
              disabled={!selectedSpouseId}
            >
              Add spouse
            </Button>
          </>
        }
      >
        <div className="space-y-3">
          <Field label="Search by name" htmlFor="spouse-search">
            <Input
              id="spouse-search"
              type="text"
              placeholder="Search spouse by name..."
              value={spouseSearchQuery}
              onChange={(e) => void searchCandidateSpouses(e.target.value)}
            />
          </Field>
          <div className="max-h-44 space-y-2 overflow-y-auto">
            {spouseSearchResults.map((s) => (
              <label
                key={s.id}
                className={`block cursor-pointer rounded-lg border p-2.5 text-xs ${
                  selectedSpouseId === s.id
                    ? 'border-maroon-600 bg-maroon-50'
                    : 'border-slate-200 hover:bg-slate-50'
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
          <Field label="Marriage date (BS)" htmlFor="spouse-marriage-bs">
            <Input
              id="spouse-marriage-bs"
              type="text"
              placeholder="YYYY-MM-DD"
              value={spouseMarriageDateBs}
              onChange={(e) => setSpouseMarriageDateBs(e.target.value)}
            />
          </Field>
        </div>
      </Dialog>

      {/* Child Dialog */}
      <Dialog
        open={showChildModal}
        onClose={() => setShowChildModal(false)}
        title="Add child"
        variant="dialog"
        size="sm"
        isDirty={Boolean(childSearchQuery.trim() || selectedChildId)}
        footer={
          <>
            <Button size="sm" variant="outline" onClick={() => setShowChildModal(false)}>
              Cancel
            </Button>
            <Button
              size="sm"
              variant="primary"
              onClick={() => void handleAddChild()}
              disabled={!selectedChildId}
            >
              Add child
            </Button>
          </>
        }
      >
        <div className="space-y-3">
          <Field label="Search by name" htmlFor="child-search">
            <Input
              id="child-search"
              type="text"
              placeholder="Search child by name..."
              value={childSearchQuery}
              onChange={(e) => void searchCandidateChildren(e.target.value)}
            />
          </Field>
          <div className="max-h-56 space-y-2 overflow-y-auto">
            {childSearchResults.map((c) => (
              <label
                key={c.id}
                className={`block cursor-pointer rounded-lg border p-2.5 text-xs ${
                  selectedChildId === c.id
                    ? 'border-maroon-600 bg-maroon-50'
                    : 'border-slate-200 hover:bg-slate-50'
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
                {c.primaryNameEnglish ? `(${c.primaryNameEnglish})` : ''}
              </label>
            ))}
          </div>
        </div>
      </Dialog>

      {/* Archive Dialog */}
      <Dialog
        open={showArchiveModal}
        onClose={() => setShowArchiveModal(false)}
        title="Archive record"
        description="Archived records are removed from active search and directory views. A reason is required."
        variant="dialog"
        size="sm"
        isDirty={Boolean(archiveReason.trim())}
        footer={
          <>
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
          </>
        }
      >
        <Field label="Reason for archiving" htmlFor="archive-reason" required>
          <Textarea
            id="archive-reason"
            required
            rows={3}
            placeholder="Explain why this record is being archived..."
            value={archiveReason}
            onChange={(e) => setArchiveReason(e.target.value)}
          />
        </Field>
      </Dialog>
    </PageContainer>
  );
}
