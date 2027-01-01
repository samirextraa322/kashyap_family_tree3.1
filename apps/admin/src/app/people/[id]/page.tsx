'use client';

import { navigateInFamily } from '../../../lib/session';

import React, { useState, useEffect, useCallback, useRef } from 'react';
import { useParams, useRouter } from 'next/navigation';
import Link from 'next/link';
import { AlertTriangle, History, Mail, Network, Pencil, Trash2, User, Users } from 'lucide-react';
import { canEditFamilyRecords } from '../../../lib/family-admin';
import { useAuth } from '../../../context/auth-context';
import { ApiClient } from '../../../lib/api-client';
import { canArchivePeople } from '../../../lib/family-admin';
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
import { useAsk } from '../../../components/confirm';
import { LinkCorrectionDialog } from '../../../components/LinkCorrectionDialog';
import { RelativeDialog, type RelativeKind } from '../../../components/RelativeDialog';
import {
  PersonDetailDto,
  Gender,
  LivingStatus,
} from '@kashyap/contracts';
import { isRefusal, plainError } from '../../../lib/plain-error';


const genderWord = (gender: Gender | undefined, male: string, female: string, neutral: string) =>
  gender === Gender.MALE ? male : gender === Gender.FEMALE ? female : neutral;

type PersonTab = 'overview' | 'family' | 'invitation' | 'history';

const namesKey = (form: { firstNameNepali: string; lastNameNepali: string; firstNameEnglish: string; lastNameEnglish: string }) =>
  JSON.stringify([form.firstNameNepali, form.lastNameNepali, form.firstNameEnglish, form.lastNameEnglish]);

export default function PersonProfilePage() {
  const params = useParams();
  const router = useRouter();
  const id = params.id as string;
  const { accessToken, user, familyAccess, isLoading: sessionLoading } = useAuth();
  const canArchive = canArchivePeople(user?.roles ?? []);
  const token = accessToken;
  const hasToken = Boolean(accessToken);
  // A background session refresh replaces the token. Read the newest one when needed, but do not reload:
  // that would throw away what the reviewer has open.
  const tokenRef = useRef(token);
  tokenRef.current = token;

  const [person, setPerson] = useState<PersonDetailDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [activeTab, setActiveTab] = useState<PersonTab>('overview');

  useEffect(() => {
    if (typeof window === 'undefined') return;
    const requested = new URLSearchParams(window.location.search).get('tab');
    if (requested === 'overview' || requested === 'family' || requested === 'invitation' || requested === 'history') {
      setActiveTab(requested);
    }
  }, []);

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
    gotra: '',
    justificationReason: '',
  });
  /** The names as the form first showed them; unchanged names are not sent back. */
  const loadedNames = useRef('');
  const [editUncertain, setEditUncertain] = useState(false);
  const [savingEdit, setSavingEdit] = useState(false);
  const [editError, setEditError] = useState<string | null>(null);

  const [correction, setCorrection] = useState<{kind: 'parent' | 'spouse'; otherId: string} | null>(null);
  const [showRestore, setShowRestore] = useState(false);
  const [restoreReason, setRestoreReason] = useState('');
  const [restoreBusy, setRestoreBusy] = useState(false);
  const [restoreUncertain, setRestoreUncertain] = useState(false);
  const [restoreDone, setRestoreDone] = useState(false);
  const [restoreMessage, setRestoreMessage] = useState<string | null>(null);
  const [archiveUncertain, setArchiveUncertain] = useState(false);
  const [addingRelative, setAddingRelative] = useState<RelativeKind | null>(null);
  const [archiveError, setArchiveError] = useState<string | null>(null);
  const ask = useAsk();

  const [showArchiveModal, setShowArchiveModal] = useState(false);
  const [archiveReason, setArchiveReason] = useState('');
  const [archiving, setArchiving] = useState(false);

  // Guards against late responses when navigating between people or leaving the page.
  const mountedRef = useRef(true);
  const personSeqRef = useRef(0);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      personSeqRef.current += 1;
    };
  }, []);

  const fetchPerson = useCallback(async () => {
    if (!id || sessionLoading || !tokenRef.current) return;
    const seq = ++personSeqRef.current;
    const isCurrent = () => mountedRef.current && personSeqRef.current === seq;
    setLoading(true);
    setError(null);
    try {
      const data = await ApiClient.getPerson(id, tokenRef.current || undefined);
      if (!isCurrent()) return;
      setPerson(data);

      const neName = data.names.find((n) => n.language === 'ne');
      const enName = data.names.find((n) => n.language === 'en');

      const form = {
        firstNameNepali: neName?.firstName || data.primaryNameNepali,
        lastNameNepali: neName?.lastName || '',
        firstNameEnglish: enName?.firstName || '',
        lastNameEnglish: enName?.lastName || '',
        gender: data.gender,
        livingStatus: data.livingStatus,
        birthDateBs: data.birthDateBs || '',
        deathDateBs: data.deathDateBs || '',
        birthPlace: data.birthPlace || '',
        moolGhar: data.moolGhar || '',
        gotra: data.gotra || '',
        justificationReason: '',
      };
      loadedNames.current = namesKey(form);
      setEditForm(form);
    } catch (err: unknown) {
      if (!isCurrent()) return;
      setError(plainError(err, 'Unable to load person details'));
    } finally {
      if (isCurrent()) setLoading(false);
    }
  }, [id, user?.id, sessionLoading, hasToken]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    void fetchPerson();
    return () => {
      personSeqRef.current += 1;
    };
  }, [fetchPerson]);

  const handleSaveEdit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!token || !person || savingEdit || editUncertain) return;
    if (editForm.justificationReason.trim().length < 10) {
      setEditError('Say why you are making this change (at least 10 characters).');
      return;
    }

    setSavingEdit(true);
    setEditError(null);
    try {
      await ApiClient.updatePerson(
        person.id,
        {
          // Sending names replaces them all, so only send them when one was edited.
          names: namesKey(editForm) === loadedNames.current ? undefined : [
            {
              language: 'ne',
              firstName: editForm.firstNameNepali,
              middleName: person.names.find((n) => n.language === 'ne')?.middleName,
              lastName: editForm.lastNameNepali,
              fullName: [editForm.firstNameNepali, person.names.find((n) => n.language === 'ne')?.middleName, editForm.lastNameNepali].filter(Boolean).join(' '),
              isPrimary: true,
            },
            ...(editForm.firstNameEnglish
              ? [
                  {
                    language: 'en' as const,
                    firstName: editForm.firstNameEnglish,
                    middleName: person.names.find((n) => n.language === 'en')?.middleName,
                    lastName: editForm.lastNameEnglish,
                    fullName: [editForm.firstNameEnglish, person.names.find((n) => n.language === 'en')?.middleName, editForm.lastNameEnglish].filter(Boolean).join(' '),
                    isPrimary: false,
                  },
                ]
              : []),
          ],
          gender: editForm.gender,
          livingStatus: editForm.livingStatus,
          // A date is kept in BS, AD and year form; clearing the box clears all three.
          ...(editForm.birthDateBs
            ? { birthDateBs: editForm.birthDateBs }
            : person.birthDateBs
              ? { birthDateBs: null, birthDateAd: null, birthYearBs: null }
              : {}),
          ...(editForm.deathDateBs
            ? { deathDateBs: editForm.deathDateBs }
            : person.deathDateBs
              ? { deathDateBs: null, deathDateAd: null, deathYearBs: null }
              : {}),
          birthPlace: editForm.birthPlace || (person.birthPlace ? '' : undefined),
          moolGhar: editForm.moolGhar || (person.moolGhar ? '' : undefined),
          ...(editForm.gotra.trim() !== (person.gotra || '') ? { gotra: editForm.gotra.trim() || null } : {}),
          justificationReason: editForm.justificationReason.trim(),
          version: person.version || 1,
        },
        token,
      );
      setShowEditModal(false);
      void fetchPerson();
    } catch (err: unknown) {
      if (isRefusal(err)) setEditError(plainError(err, 'The change was refused'));
      else { setEditUncertain(true); setEditError('The reply did not arrive. Check the record before trying again. Your words are kept here.'); }
    } finally {
      setSavingEdit(false);
    }
  };

  /** After a save nobody could confirm, the page shows the record as it now is. */
  const closeEdit = () => {
    if (savingEdit) return;
    setShowEditModal(false);
    if (!editUncertain) return;
    setEditUncertain(false);
    setEditError(null);
    void fetchPerson();
  };

  const handleArchive = async () => {
    if (!token || !person || !archiveReason.trim()) return;
    if (archiveUncertain || archiving) return;
    setArchiving(true);
    setArchiveError(null);
    try {
      await ApiClient.archivePerson(person.id, { reason: archiveReason.trim() }, token);
      navigateInFamily('/people', router.push);
    } catch (err: unknown) {
      if (isRefusal(err)) setArchiveError(plainError(err, 'Archive refused'));
      else { setArchiveUncertain(true); setArchiveError('The reply did not arrive. Check the record before trying again.'); }
      setArchiving(false);
    }
  };

  const handleFamilyLine = async () => {
    if (!token || !person) return;
    const show = !person.showInFamilyLine;
    const reason = await ask({
      title: show ? 'Show this name in the family line?' : 'Stop showing this name in the family line?',
      message: show
        ? 'Distant blood relatives will see the name and generation, and nothing else. Agree this with the person or their close family first.'
        : 'Distant relatives will no longer see this person. Close family and relatives still do.',
      confirmLabel: show ? 'Show the name' : 'Stop showing it',
      reason: { label: 'Reason', minLength: 10 },
    });
    if (reason === null) return;
    setActionError(null);
    try {
      await ApiClient.updatePerson(
        person.id, { showInFamilyLine: show, justificationReason: reason, version: person.version || 1 }, token);
      void fetchPerson();
    } catch (err: unknown) {
      setActionError(plainError(err, 'Could not save this choice'));
    }
  };

  const handleRemoveLink = async (kind: 'parent' | 'spouse', otherId: string) => {
    if (!token || !person) return;
    setCorrection({ kind, otherId });
  };

  if (loading) {
    return (
      <PageContainer aria-label="Loading person profile">
        <Skeleton className="h-10 w-64" />
        <Skeleton className="h-10 w-96 max-w-full" />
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
        <Link href="/people" className="inline-flex min-h-[44px] items-center text-sm font-semibold text-maroon-700 hover:underline sm:min-h-0">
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
      canEditFamilyRecords(user.roles, familyAccess, person.branchId),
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
      <div className="flex flex-col justify-between gap-4 border-b border-[#EDE3CF] pb-5 sm:flex-row sm:items-start">
        <div className="min-w-0 space-y-2">
          <div className="flex flex-wrap items-center gap-2">
            <h1 lang="ne" className="break-words text-2xl font-bold text-slate-900 sm:text-3xl">
              {person.primaryNameNepali}
            </h1>
            {person.primaryNameEnglish && (
              <span className="break-words text-lg text-slate-600">{person.primaryNameEnglish}</span>
            )}
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <Badge variant={person.livingStatus === LivingStatus.LIVING ? 'success' : 'neutral'}>
              {formatEnumLabel(person.livingStatus)}
            </Badge>
            <Badge variant="maroon">
              {person.generation ? formatGeneration(person.generation) : 'Generation not known'}
            </Badge>
            {person.branchName && <Badge variant="neutral">{person.branchNameEnglish || person.branchName}</Badge>}
            {person.isArchived && <Badge variant="danger">Archived</Badge>}
            {person.isClaimed && <Badge variant="info">Claimed by account</Badge>}
          </div>
          <IdWithCopy id={person.id} label="Record ID" />
        </div>

        <div className="flex shrink-0 flex-wrap items-center gap-2">
          <Link
            href={`/tree?focus=${person.id}`}
            className="inline-flex min-h-[44px] items-center gap-1.5 rounded-full bg-[#F3F0EB] px-4 py-2 text-sm font-medium text-[#3D352E] hover:bg-[#E9E3DA] sm:min-h-[38px]"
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
                    {person.branchNameEnglish || person.branchName || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Generation</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.generation ? formatGeneration(person.generation) : 'Not known'}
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
                    {person.birthDateBs ? `${person.birthDateBs} BS · ${person.birthDateAd ? `${person.birthDateAd.slice(0, 10)} AD` : 'AD unavailable'}` : 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Date of death (BS)</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.deathDateBs ? `${person.deathDateBs} BS · ${person.deathDateAd ? `${person.deathDateAd.slice(0, 10)} AD` : 'AD unavailable'}` : 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Birthplace</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.birthPlace || 'Not recorded'}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs font-medium text-slate-500">Gotra</dt>
                  <dd className="mt-1 font-medium text-slate-900">
                    {person.gotra || 'Not recorded'}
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
            <CardHeader className="flex flex-wrap items-center justify-between gap-2">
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
            <CardHeader className="flex flex-wrap items-center justify-between gap-2">
              <CardTitle>Parents ({person.parents.length})</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setAddingRelative('parent')}>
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
                      className="flex items-center justify-between gap-2 rounded-xl bg-[#FAF8F5] p-3 text-sm"
                    >
                      <div className="min-w-0">
                        <Link
                          href={`/people/${p.personId}`}
                          lang="ne"
                          className="block break-words font-semibold text-maroon-800 hover:underline"
                        >
                          {p.person?.primaryNameNepali || 'Linked person'}
                        </Link>
                        <p className="text-xs text-slate-600">
                          {genderWord(p.person?.gender, 'Father', 'Mother', 'Parent')} ·{' '}
                          {formatEnumLabel(p.parentType)}
                        </p>
                      </div>
                      <button
                        type="button"
                        onClick={() => void handleRemoveLink('parent', p.personId)}
                        className="inline-flex min-h-[44px] shrink-0 items-center rounded px-2.5 py-1 text-xs font-semibold text-red-700 hover:bg-red-50 sm:min-h-0"
                      >
                        Correct link
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>

          <Card>
            <CardHeader className="flex flex-wrap items-center justify-between gap-2">
              <CardTitle>Spouses ({person.spouses.length})</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setAddingRelative('spouse')}>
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
                      className="flex items-center justify-between gap-2 rounded-xl bg-[#FAF8F5] p-3 text-sm"
                    >
                      <div className="min-w-0">
                        <Link
                          href={`/people/${s.spousePersonId}`}
                          lang="ne"
                          className="block break-words font-semibold text-maroon-800 hover:underline"
                        >
                          {s.person?.primaryNameNepali || 'Linked spouse'}
                        </Link>
                        <p className="text-xs text-slate-600">
                          Marriage date: {s.marriageDateBs ? `${s.marriageDateBs} BS · AD unavailable` : 'Not recorded'} · {formatEnumLabel(s.status)}
                        </p>
                      </div>
                      <button
                        type="button"
                        onClick={() => void handleRemoveLink('spouse', s.spousePersonId)}
                        className="inline-flex min-h-[44px] shrink-0 items-center rounded px-2.5 py-1 text-xs font-semibold text-red-700 hover:bg-red-50 sm:min-h-0"
                      >
                        Correct link
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>

          <Card>
            <CardHeader className="flex flex-wrap items-center justify-between gap-2">
              <CardTitle>Children ({person.children.length})</CardTitle>
              <Button variant="outline" size="sm" onClick={() => setAddingRelative('child')}>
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
                      className="flex items-center justify-between gap-2 rounded-xl bg-[#FAF8F5] p-3 text-sm"
                    >
                      <div className="min-w-0">
                        <Link
                          href={`/people/${c.personId}`}
                          lang="ne"
                          className="block break-words font-semibold text-maroon-800 hover:underline"
                        >
                          {c.person?.primaryNameNepali || 'Linked child'}
                        </Link>
                        <p className="text-xs text-slate-600">
                          {genderWord(c.person?.gender, 'Son', 'Daughter', 'Child')} ·{' '}
                          {formatEnumLabel(c.person?.livingStatus)}
                        </p>
                      </div>
                      <Link
                        href={`/people/${c.personId}`}
                        className="inline-flex min-h-[44px] shrink-0 items-center text-xs font-semibold text-maroon-700 hover:underline sm:min-h-0"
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
                  className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 hover:underline sm:min-h-0"
                >
                  Open full audit history
                </Link>
              </div>
            </CardContent>
          </Card>
        </div>
      )}

      {!person.isClaimed && person.livingStatus === LivingStatus.LIVING && person.showInFamilyLine !== undefined && (
        <Card>
          <CardContent className="flex flex-col gap-3 pt-6 sm:flex-row sm:items-center sm:justify-between">
            <div>
              <p className="text-sm font-medium text-slate-900">
                {person.showInFamilyLine ? 'The name is shown in the family line' : 'The name is not shown in the family line'}
              </p>
              <p className="text-xs text-slate-600">
                This person has no account, so you choose for them whether distant relatives see their name and generation.
              </p>
            </div>
            <Button className="shrink-0" onClick={() => void handleFamilyLine()}>
              {person.showInFamilyLine ? 'Stop showing it' : 'Show the name'}
            </Button>
          </CardContent>
        </Card>
      )}

      {correction && token && <LinkCorrectionDialog key={`${id}:${correction.otherId}`} person={person} token={token} {...correction} onClose={() => { setCorrection(null); void fetchPerson(); }} />}
      {!canArchive && <p className="text-sm text-slate-600">An entry made by mistake can be archived only by a central administrator or super administrator. Ask one of them to review {person.primaryNameEnglish || person.primaryNameNepali}.</p>}
      {/* Destructive actions grouped at the bottom */}
      {canArchive && !person.isArchived && (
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
      )}

      {canArchive && person.isArchived && <Card><CardContent className="space-y-3">
        <p>This person is archived.</p>
        <Button onClick={() => { setShowRestore(true); setRestoreDone(false); setRestoreMessage(null); }}>Bring back</Button>
      </CardContent></Card>}
      {canArchive && <Dialog open={showRestore} onClose={() => { if (!restoreBusy) { setShowRestore(false); if (restoreDone) void fetchPerson(); } }}
        title={`Bring back ${person.primaryNameEnglish || person.primaryNameNepali}?`}
        description="The person appears again in the tree, search and lists, with the family links they had. Their posts and account stay as they are. Nobody gets a message. A merged or erased person cannot be brought back."
        isDirty={Boolean(restoreReason.trim())}>
        {restoreMessage && <p role="status" className="mb-3 text-sm">{restoreMessage}</p>}
        <Field label="Reason for bringing back" htmlFor="restore-reason" required>
          <Textarea id="restore-reason" value={restoreReason} onChange={e => setRestoreReason(e.target.value)} disabled={restoreBusy || restoreDone} />
        </Field>
        <div className="mt-4 flex flex-wrap gap-2">
          <Button variant="outline" disabled={restoreBusy} onClick={() => { setShowRestore(false); if (restoreDone) void fetchPerson(); }}>{restoreDone ? 'Done' : 'Cancel'}</Button>
          {!restoreDone && <Button disabled={restoreBusy || (!restoreUncertain && !restoreReason.trim())} onClick={async () => {
            if (!token || restoreBusy) return;
            setRestoreBusy(true);
            try {
              if (restoreUncertain) {
                const current = await ApiClient.getPerson(id, token);
                if (!current.isArchived) { setRestoreDone(true); setRestoreMessage('Checked: this person is back.'); }
                else { setRestoreUncertain(false); setRestoreMessage('Checked: this person is still archived. You may try again.'); }
              } else {
                await ApiClient.restorePerson(id, { reason: restoreReason.trim() }, token);
                setRestoreDone(true); setRestoreMessage('This person is back.');
              }
            } catch (err: unknown) {
              if (restoreUncertain) setRestoreMessage('We could not read this record. Check again before trying another write.');
              else if (isRefusal(err)) setRestoreMessage(plainError(err, 'Bringing back was refused'));
              else { setRestoreUncertain(true); setRestoreMessage('The reply did not arrive. Check the record before trying again.'); }
            } finally { setRestoreBusy(false); }
          }}>{restoreBusy ? 'Please wait...' : restoreUncertain ? 'Check record' : 'Bring back'}</Button>}
        </div>
      </Dialog>}

      {/* Edit Person Side Panel */}
      <Dialog
        open={showEditModal}
        onClose={closeEdit}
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

        {editUncertain && <Button disabled={savingEdit} onClick={async () => {
          setSavingEdit(true);
          try {
            const current = await ApiClient.getPerson(id, token || undefined);
            if (current.version === person.version) {
              setEditUncertain(false);
              setEditError('Checked: the record has not changed. You may try saving again.');
            } else {
              setEditError('Checked: the record has changed. Your save may have arrived, or another administrator may have changed it. Close this form and reload the person to review the saved details before editing again. Your words remain here until you close.');
            }
          } catch { setEditError('We could not check the record. Check again before saving again. Your words are kept here.'); }
          finally { setSavingEdit(false); }
        }}>Check saved details</Button>}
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
            <Field label="Last name in Nepali" htmlFor="edit-last-ne">
              <Input
                id="edit-last-ne"
                lang="ne"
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
            <Field label="Gotra" htmlFor="edit-gotra" hint="Leave empty if nobody knows it.">
              <Input
                id="edit-gotra"
                value={editForm.gotra}
                maxLength={100}
                onChange={(e) => setEditForm({ ...editForm, gotra: e.target.value })}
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
            <Field label="Why are you making this change?" htmlFor="edit-justification" required>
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
            <Button variant="outline" onClick={closeEdit}>
              Cancel
            </Button>
            <Button variant="primary" type="submit" disabled={savingEdit || editUncertain}>
              {savingEdit ? 'Saving...' : 'Save changes'}
            </Button>
          </div>
        </form>
      </Dialog>

      {addingRelative && token && (
        <RelativeDialog
          kind={addingRelative}
          person={person}
          token={token}
          onClose={() => setAddingRelative(null)}
          onDone={() => {
            setAddingRelative(null);
            void fetchPerson();
          }}
        />
      )}

      {/* Archive Dialog */}
      {canArchive && (
        <Dialog
          open={showArchiveModal}
          onClose={() => { if (!archiving) setShowArchiveModal(false); }}
          title={`Archive ${person.primaryNameEnglish || person.primaryNameNepali}?`}
          description="The person no longer appears in the tree, search or lists. Their family links, posts and account stay. You can bring them back later: open People and tick Include archived people. Nobody gets a message."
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
                disabled={archiving || archiveUncertain || !archiveReason.trim()}
              >
                {archiving ? 'Archiving...' : 'Archive'}
              </Button>
            </>
          }
        >
          {archiveUncertain && <Button disabled={archiving} onClick={async () => {
            setArchiving(true);
            try {
              const current = await ApiClient.getPerson(id, token || undefined);
              if (current.isArchived) { setArchiveError('Checked: this person is archived.'); }
              else { setArchiveUncertain(false); setArchiveError('Checked: this person is not archived. You may try again.'); }
            } catch { setArchiveError('We could not read this record. It may be archived or unavailable to you. Ask a central administrator to check before trying again.'); }
            finally { setArchiving(false); }
          }}>Check record</Button>}
          {archiveError && (
            <Alert variant="error" className="mb-3">
              {archiveError}
            </Alert>
          )}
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
      )}
    </PageContainer>
  );
}
