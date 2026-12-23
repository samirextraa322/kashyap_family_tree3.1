'use client';

import Link from 'next/link';
import { FormEvent, useEffect, useRef, useState } from 'react';
import { BookOpen, Plus } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel, isUuid } from '../../lib/format';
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
  Skeleton,
  Tabs,
  Textarea,
  type TabItem,
} from '../../components/ui';

interface Revision {
  document_id: string;
  revision: number;
  state: string;
  title_nepali: string;
  title_english: string | null;
  content_nepali: string;
  content_english: string | null;
  category: string;
  keywords: string[];
  provenance: string;
  author_id: string;
  reviewer_id: string | null;
  approved_by: string | null;
  approved_at: string | null;
  published_at: string | null;
}
interface CulturalDocument extends Revision {
  id: string;
  slug: string;
  version: number;
  designated_approver_id: string | null;
}
interface Page<T> {
  items: T[];
  nextBefore: string | null;
}
interface EventRow {
  sequence: string;
  revision: number;
  action: string;
  actor_id: string;
  reason: string;
  created_at: string;
}

const empty = {
  slug: '',
  titleNepali: '',
  titleEnglish: '',
  contentNepali: '',
  contentEnglish: '',
  category: 'HISTORY',
  keywords: '',
  provenance: '',
};

type CultureTab = 'published' | 'workflow';

function displayActor(id?: string | null, fallback = 'Unassigned'): string {
  if (!id) return fallback;
  return isUuid(id) ? 'Assigned account' : id;
}

export default function CulturalPage() {
  const { accessToken, user, isLoading } = useAuth();
  const current = useRef(accessToken);
  current.current = accessToken;
  const [activeTab, setActiveTab] = useState<CultureTab>('published');
  const [documents, setDocuments] = useState<CulturalDocument[]>([]);
  const [published, setPublished] = useState<CulturalDocument[]>([]);
  const [query, setQuery] = useState('');
  const [draftOpen, setDraftOpen] = useState(false);
  const [form, setForm] = useState(empty);
  const [editing, setEditing] = useState<CulturalDocument | null>(null);
  const [reason, setReason] = useState('');
  const [approver, setApprover] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [loadingInitial, setLoadingInitial] = useState(true);
  const [history, setHistory] = useState<Page<Revision> | null>(null);
  const [events, setEvents] = useState<Page<EventRow> | null>(null);
  const [selected, setSelected] = useState<CulturalDocument | null>(null);

  const editor = !!user?.roles.some((r) =>
    ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'CULTURAL_HISTORIAN'].includes(r),
  );
  const admin = !!user?.roles.some((r) => ['SUPER_ADMIN', 'CENTRAL_ADMIN'].includes(r));

  async function load(token: string, q = '') {
    const [docs, articles] = await Promise.all([
      ApiClient.cultural<CulturalDocument[]>('/documents', token),
      ApiClient.cultural<CulturalDocument[]>(
        `/published${q ? `?q=${encodeURIComponent(q)}` : ''}`,
        token,
      ),
    ]);
    if (current.current !== token) return;
    setDocuments(docs);
    setPublished(articles);
  }

  useEffect(() => {
    setDocuments([]);
    setPublished([]);
    setForm(empty);
    setEditing(null);
    setDraftOpen(false);
    setHistory(null);
    setEvents(null);
    setSelected(null);
    setReason('');
    setApprover('');
    setError('');
    setBusy(false);
    if (accessToken) {
      setLoadingInitial(true);
      void load(accessToken)
        .catch((e) => {
          if (current.current === accessToken) setError(e.message);
        })
        .finally(() => {
          if (current.current === accessToken) setLoadingInitial(false);
        });
    } else {
      setLoadingInitial(false);
    }
  }, [accessToken]);

  async function action(work: (token: string) => Promise<void>) {
    if (!accessToken) return;
    const token = accessToken;
    setBusy(true);
    setError('');
    try {
      await work(token);
      if (current.current === token) await load(token, query);
    } catch (e) {
      if (current.current === token) setError((e as Error).message);
    } finally {
      if (current.current === token) setBusy(false);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    await action(async (token) => {
      const body = {
        titleNepali: form.titleNepali,
        contentNepali: form.contentNepali,
        category: form.category,
        keywords: form.keywords
          .split(',')
          .map((k) => k.trim())
          .filter(Boolean),
        provenance: form.provenance,
        ...(form.titleEnglish ? { titleEnglish: form.titleEnglish } : {}),
        ...(form.contentEnglish ? { contentEnglish: form.contentEnglish } : {}),
        ...(editing ? { version: editing.version, reason } : { slug: form.slug }),
      };
      await ApiClient.cultural(
        editing ? `/documents/${editing.id}/revisions` : '/documents',
        token,
        'POST',
        body,
      );
      if (current.current === token) {
        setForm(empty);
        setEditing(null);
        setDraftOpen(false);
        setHistory(null);
        setEvents(null);
        setActiveTab('workflow');
      }
    });
  }

  function edit(d: CulturalDocument) {
    setEditing(d);
    setForm({
      slug: d.slug,
      titleNepali: d.title_nepali,
      titleEnglish: d.title_english || '',
      contentNepali: d.content_nepali,
      contentEnglish: d.content_english || '',
      category: d.category,
      keywords: d.keywords.join(', '),
      provenance: d.provenance,
    });
    setDraftOpen(true);
  }

  async function inspect(d: CulturalDocument, before?: string, eventBefore?: string) {
    await action(async (token) => {
      const [h, e] = await Promise.all([
        ApiClient.cultural<Page<Revision>>(
          `/documents/${d.id}/history${before ? `?before=${before}` : ''}`,
          token,
        ),
        ApiClient.cultural<Page<EventRow>>(
          `/documents/${d.id}/events${eventBefore ? `?before=${eventBefore}` : ''}`,
          token,
        ),
      ]);
      if (current.current === token) {
        setSelected(d);
        setHistory(h);
        setEvents(e);
      }
    });
  }

  function transition(d: CulturalDocument, a: string) {
    void action(async (token) => {
      await ApiClient.cultural(`/documents/${d.id}/transition`, token, 'POST', {
        version: d.version,
        revision: d.revision,
        action: a,
        reason,
      });
      if (current.current === token) {
        setHistory(null);
        setEvents(null);
      }
    });
  }

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading culture and history">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-40 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login?next=/cultural" className="font-medium underline">
            Sign in to view cultural content.
          </Link>
        </Alert>
      </PageContainer>
    );
  }

  const tabs: TabItem<CultureTab>[] = [
    { id: 'published', label: 'Published', count: published.length, icon: BookOpen },
    { id: 'workflow', label: 'Drafts and review', count: documents.length },
  ];

  const field = (
    key: keyof typeof empty,
    fieldLabel: string,
    max: number,
    required = false,
    multiline = false,
    nepali = false,
  ) => (
    <Field key={key} label={fieldLabel} htmlFor={`cultural-${key}`} required={required}>
      {multiline ? (
        <Textarea
          id={`cultural-${key}`}
          lang={nepali ? 'ne' : undefined}
          rows={5}
          maxLength={max}
          required={required}
          value={form[key]}
          onChange={(e) => setForm({ ...form, [key]: e.target.value })}
        />
      ) : (
        <Input
          id={`cultural-${key}`}
          lang={nepali ? 'ne' : undefined}
          maxLength={max}
          required={required}
          readOnly={key === 'slug' && !!editing}
          value={form[key]}
          onChange={(e) => setForm({ ...form, [key]: e.target.value })}
        />
      )}
    </Field>
  );

  const isDraftDirty = Boolean(
    form.slug.trim() || form.titleNepali.trim() || form.contentNepali.trim() || form.provenance.trim(),
  );

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Community"
        title="Culture and history"
        description="Publication requires independent review and designated representative approval."
        actions={
          <>
            <Link
              href="/cultural/rule-proposals"
              className="inline-flex min-h-[44px] items-center rounded-lg border border-slate-300 bg-white px-3.5 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 sm:min-h-[34px] sm:text-xs"
            >
              Rule proposals
            </Link>
            {editor && (
              <Button
                variant="primary"
                size="sm"
                onClick={() => {
                  setEditing(null);
                  setForm(empty);
                  setDraftOpen(true);
                }}
              >
                <Plus className="h-4 w-4" aria-hidden="true" />
                New draft
              </Button>
            )}
          </>
        }
      />

      {error && !draftOpen && (
        <ErrorState
          title="Could not load cultural content"
          message={error}
          onRetry={() => void action((t) => load(t, query))}
        />
      )}

      <Tabs
        items={tabs}
        value={activeTab}
        onChange={setActiveTab}
        ariaLabel="Cultural content sections"
      />

      {activeTab === 'published' && (
        <div role="tabpanel" id="panel-published" aria-labelledby="tab-published" className="space-y-4">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void action((t) => load(t, query));
            }}
            className="flex flex-wrap items-end gap-2"
          >
            <div className="min-w-[220px] flex-1 max-w-md">
              <Field label="Search published content" htmlFor="cultural-search">
                <Input
                  id="cultural-search"
                  maxLength={120}
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                />
              </Field>
            </div>
            <Button size="sm" variant="outline" type="submit" disabled={busy}>
              Search
            </Button>
          </form>

          {loadingInitial ? (
            <div className="space-y-3" aria-label="Loading published articles">
              <Skeleton className="h-36 w-full rounded-xl" />
            </div>
          ) : published.length === 0 ? (
            <EmptyState
              icon={BookOpen}
              title="No published articles yet"
              description="Approved cultural and historical articles will appear here once published."
            />
          ) : (
            <div className="space-y-3">
              {published.map((a) => (
                <Card key={a.id}>
                  <CardContent>
                    <article className="space-y-2">
                      <h2 className="text-lg font-semibold text-slate-900">
                        <span lang="ne">{a.title_nepali}</span>{' '}
                        {a.title_english && <span className="text-slate-600">{a.title_english}</span>}
                      </h2>
                      <p lang="ne" className="whitespace-pre-wrap text-sm text-slate-800">
                        {a.content_nepali}
                      </p>
                      {a.content_english && (
                        <p className="whitespace-pre-wrap text-sm text-slate-700">
                          {a.content_english}
                        </p>
                      )}
                      <p className="text-xs text-slate-500">
                        <span className="font-mono">v{a.version}</span> ·{' '}
                        {formatDateTimeNepal(a.published_at)}
                      </p>
                      <p className="text-xs text-slate-600">Source: {a.provenance}</p>
                    </article>
                  </CardContent>
                </Card>
              ))}
            </div>
          )}
        </div>
      )}

      {activeTab === 'workflow' && (
        <div role="tabpanel" id="panel-workflow" aria-labelledby="tab-workflow" className="space-y-4">
          {documents.length > 0 && (
            <Card>
              <CardContent className="grid grid-cols-1 gap-4 md:grid-cols-2">
                <Field label="Decision or change reason" htmlFor="cultural-reason">
                  <Textarea
                    id="cultural-reason"
                    maxLength={2000}
                    rows={2}
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                  />
                </Field>
                {admin && (
                  <Field
                    label="Designated representative account ID"
                    htmlFor="cultural-approver"
                  >
                    <Input
                      id="cultural-approver"
                      value={approver}
                      onChange={(e) => setApprover(e.target.value)}
                      className="font-mono"
                    />
                  </Field>
                )}
              </CardContent>
            </Card>
          )}

          {documents.length === 0 ? (
            <EmptyState
              icon={BookOpen}
              title="No drafts or review items"
              description="Create a draft cultural document to begin review and approval."
            />
          ) : (
            <div className="space-y-3">
              {documents.map((d) => (
                <Card key={d.id}>
                  <CardContent>
                    <article className="space-y-3">
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <h2 className="text-base font-semibold text-slate-900">
                          <span lang="ne">{d.title_nepali}</span> ·{' '}
                          <span className="font-mono text-xs text-slate-500">{d.slug}</span>
                        </h2>
                        <Badge variant={d.state === 'PUBLISHED' ? 'success' : 'neutral'}>
                          {formatEnumLabel(d.state)}
                        </Badge>
                      </div>
                      <p className="text-xs text-slate-600">
                        Revision {d.revision} · Version {d.version} · Reviewer:{' '}
                        {displayActor(d.reviewer_id, 'Pending')} · Approver:{' '}
                        {displayActor(d.designated_approver_id, 'Unassigned')}
                      </p>
                      <div className="flex flex-wrap gap-2">
                        {editor &&
                          ['DRAFT', 'PUBLISHED', 'ARCHIVED', 'SUPERSEDED'].includes(d.state) && (
                            <Button size="sm" variant="outline" disabled={busy} onClick={() => edit(d)}>
                              Prepare revision
                            </Button>
                          )}
                        {admin && ['DRAFT', 'REVIEW'].includes(d.state) && (
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy || !reason.trim() || !approver.trim()}
                            onClick={() =>
                              void action(async (token) => {
                                await ApiClient.cultural(`/documents/${d.id}/approver`, token, 'POST', {
                                  version: d.version,
                                  approverId: approver,
                                  reason,
                                });
                              })
                            }
                          >
                            Assign approver
                          </Button>
                        )}
                        {editor && d.state === 'DRAFT' && (
                          <Button
                            size="sm"
                            variant="primary"
                            disabled={busy || !reason.trim()}
                            onClick={() => transition(d, 'SUBMIT')}
                          >
                            Submit for review
                          </Button>
                        )}
                        {editor &&
                          d.state === 'REVIEW' &&
                          !d.reviewer_id &&
                          d.author_id !== user?.id &&
                          d.designated_approver_id !== user?.id && (
                            <Button
                              size="sm"
                              variant="primary"
                              disabled={busy || !reason.trim()}
                              onClick={() => transition(d, 'REVIEW')}
                            >
                              Endorse review
                            </Button>
                          )}
                        {editor && ['REVIEW', 'APPROVED'].includes(d.state) && (
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy || !reason.trim()}
                            onClick={() => transition(d, 'RETURN')}
                          >
                            Return to draft
                          </Button>
                        )}
                        {d.state === 'REVIEW' &&
                          d.reviewer_id &&
                          d.designated_approver_id === user?.id && (
                            <Button
                              size="sm"
                              variant="primary"
                              disabled={busy || !reason.trim()}
                              onClick={() => transition(d, 'APPROVE')}
                            >
                              Approve as representative
                            </Button>
                          )}
                        {editor && d.state === 'APPROVED' && (
                          <Button
                            size="sm"
                            variant="primary"
                            disabled={busy || !reason.trim()}
                            onClick={() => transition(d, 'PUBLISH')}
                          >
                            Publish
                          </Button>
                        )}
                        {editor && d.state === 'PUBLISHED' && (
                          <Button
                            size="sm"
                            variant="danger"
                            disabled={busy || !reason.trim()}
                            onClick={() => transition(d, 'ARCHIVE')}
                          >
                            Archive
                          </Button>
                        )}
                        <Button size="sm" variant="outline" disabled={busy} onClick={() => void inspect(d)}>
                          History and evidence
                        </Button>
                      </div>
                    </article>
                  </CardContent>
                </Card>
              ))}
            </div>
          )}
        </div>
      )}

      {/* Create / Edit Draft Side Panel */}
      <Dialog
        open={draftOpen}
        onClose={() => {
          setDraftOpen(false);
          setEditing(null);
          setForm(empty);
        }}
        title={editing ? 'New revision' : 'New draft'}
        description="Save bilingual content and cite the source or evidence before submitting for review."
        variant="drawer"
        size="lg"
        isDirty={isDraftDirty}
      >
        <form onSubmit={submit} aria-label="Cultural draft" className="space-y-4">
          {error && <Alert variant="error">{error}</Alert>}
          {field('slug', 'URL slug', 120, true)}
          {field('titleNepali', 'Nepali title', 255, true, false, true)}
          {field('titleEnglish', 'English title', 255)}
          {field('contentNepali', 'Nepali content', 50000, true, true, true)}
          {field('contentEnglish', 'English content', 50000, false, true)}
          {field('category', 'Category', 50, true)}
          {field('keywords', 'Comma-separated keywords', 1600)}
          {field('provenance', 'Source and evidence', 4000, true, true)}
          {editing && (
            <Field label="Revision reason" htmlFor="cultural-rev-reason" required>
              <Textarea
                id="cultural-rev-reason"
                required
                value={reason}
                onChange={(e) => setReason(e.target.value)}
              />
            </Field>
          )}
          <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
            <Button
              variant="outline"
              size="sm"
              onClick={() => {
                setDraftOpen(false);
                setEditing(null);
                setForm(empty);
              }}
            >
              Cancel
            </Button>
            <Button variant="primary" size="sm" type="submit" disabled={busy}>
              Save draft
            </Button>
          </div>
        </form>
      </Dialog>

      {/* History & Evidence Side Panel */}
      <Dialog
        open={Boolean(selected && (history || events))}
        onClose={() => {
          setSelected(null);
          setHistory(null);
          setEvents(null);
        }}
        title={selected ? `History · ${selected.slug}` : 'History'}
        variant="drawer"
        size="lg"
      >
        {selected && (
          <div className="space-y-6">
            {history && (
              <section aria-label="Revision history" className="space-y-3">
                <h3 className="text-sm font-semibold text-slate-900">Revision history</h3>
                {history.items.map((r) => (
                  <article
                    key={r.revision}
                    className="space-y-1.5 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
                  >
                    <h4 className="font-semibold">
                      Revision {r.revision} · {formatEnumLabel(r.state)} ·{' '}
                      <span lang="ne">{r.title_nepali}</span>
                    </h4>
                    <p lang="ne" className="whitespace-pre-wrap">
                      {r.content_nepali}
                    </p>
                    {r.content_english && (
                      <p className="whitespace-pre-wrap text-slate-700">{r.content_english}</p>
                    )}
                    <p className="text-xs text-slate-500">
                      Author: {displayActor(r.author_id)} · Reviewer:{' '}
                      {displayActor(r.reviewer_id, 'Pending')} · Published:{' '}
                      {formatDateTimeNepal(r.published_at)}
                    </p>
                    <p className="text-xs text-slate-600">Source: {r.provenance}</p>
                  </article>
                ))}
                {history.nextBefore && (
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={busy}
                    onClick={() => void inspect(selected, history.nextBefore!)}
                  >
                    Older revisions
                  </Button>
                )}
              </section>
            )}

            {events && (
              <section aria-label="Content decisions" className="space-y-2 border-t border-slate-200 pt-4">
                <h3 className="text-sm font-semibold text-slate-900">Decision history</h3>
                {events.items.map((e) => (
                  <p key={e.sequence} className="text-xs text-slate-700">
                    #{e.sequence} · Revision {e.revision} · {formatEnumLabel(e.action)} ·{' '}
                    {e.reason} · {formatDateTimeNepal(e.created_at)}
                  </p>
                ))}
                {events.nextBefore && (
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={busy}
                    onClick={() => void inspect(selected, undefined, events.nextBefore!)}
                  >
                    Older decisions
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
