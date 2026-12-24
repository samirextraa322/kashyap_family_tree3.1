'use client';

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { BookOpen, Plus } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal } from '../../lib/format';
import {
  Alert, Badge, Button, Card, CardContent, EmptyState, ErrorState, PageContainer, PageHeader, Skeleton, Tabs,
  type TabItem,
} from '../../components/ui';
import { ADMIN_ROLES, categoryLabel, WRITER_ROLES } from './stories';
import { WeeklyQuestions } from './questions';

interface Row {
  id: string;
  state: string;
  title_nepali: string;
  title_english: string | null;
  category: string;
  published_revision: number | null;
  published_title_nepali: string | null;
  published_at: string | null;
}
type Tab = 'drafts' | 'waiting' | 'published' | 'questions';

const EMPTY: Record<Exclude<Tab, 'questions'>, { title: string; description: string }> = {
  drafts: { title: 'No drafts', description: 'Stories being written appear here.' },
  waiting: { title: 'Nothing is waiting for a check', description: 'When a writer sends a story, it appears here for someone else to check.' },
  published: { title: 'No published stories yet', description: 'Checked stories appear here and in the app.' },
};

const linkButton =
  'inline-flex min-h-[44px] items-center gap-1.5 rounded-lg border px-3.5 py-2 text-sm font-medium sm:min-h-[34px] sm:text-xs';

export default function CulturalPage() {
  const { accessToken, user, isLoading } = useAuth();
  const roles = (user?.roles ?? []) as string[];
  const writer = roles.some((r) => WRITER_ROLES.includes(r));
  const admin = roles.some((r) => ADMIN_ROLES.includes(r));
  const [tab, setTab] = useState<Tab>('drafts');
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<Row[] | null>(null);
  const [nextPage, setNextPage] = useState<number | null>(null);
  const [error, setError] = useState('');

  const load = useCallback(() => {
    if (!accessToken || tab === 'questions') return () => {};
    let current = true;
    setRows(null);
    setError('');
    ApiClient.cultural<{ items?: Row[]; nextPage?: number | null }>(`/documents?tab=${tab}&page=${page}`, accessToken)
      .then((result) => {
        if (!current) return;
        setRows(result.items ?? []);
        setNextPage(result.nextPage ?? null);
      })
      .catch((e: Error) => current && setError(e.message));
    return () => {
      current = false;
    };
  }, [accessToken, tab, page]);
  useEffect(load, [load]);

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading culture stories">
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
            Sign in to view culture stories.
          </Link>
        </Alert>
      </PageContainer>
    );
  }

  const tabs: TabItem<Tab>[] = [
    { id: 'drafts', label: 'Drafts' },
    { id: 'waiting', label: 'Waiting for check' },
    { id: 'published', label: 'Published' },
    ...(admin ? [{ id: 'questions' as const, label: 'Weekly questions' }] : []),
  ];

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Community"
        title="Culture stories"
        description="One person writes a story and a different person checks it. Checking it publishes it."
        actions={
          <>
            <Link href="/cultural/rule-proposals" className={`${linkButton} border-slate-300 bg-white text-slate-700 hover:bg-slate-50`}>
              Rule proposals
            </Link>
            {writer && (
              <Link href="/cultural/new" className={`${linkButton} border-maroon-700 bg-maroon-700 text-white hover:bg-maroon-800`}>
                <Plus className="h-4 w-4" aria-hidden="true" />
                New story
              </Link>
            )}
          </>
        }
      />

      <Tabs
        items={tabs}
        value={tab}
        onChange={(next) => {
          setTab(next);
          setPage(0);
          setRows(null);
        }}
        ariaLabel="Culture story lists"
      />

      <div role="tabpanel" id={`panel-${tab}`} aria-labelledby={`tab-${tab}`} className="space-y-3">
        {tab === 'questions' ? (
          <WeeklyQuestions token={accessToken} />
        ) : error ? (
          <ErrorState title="Could not load stories" message={error} onRetry={load} />
        ) : rows === null ? (
          <Skeleton className="h-28 w-full rounded-xl" />
        ) : rows.length === 0 ? (
          <EmptyState icon={BookOpen} title={EMPTY[tab].title} description={EMPTY[tab].description} />
        ) : (
          <>
            {rows.map((row) => (
              <Card key={row.id}>
                <CardContent>
                  <Link href={`/cultural/${row.id}`} className="block min-h-[44px] space-y-1.5">
                    <span className="flex flex-wrap items-center justify-between gap-2">
                      <span lang="ne" className="min-w-0 break-words text-base font-semibold text-slate-900">
                        {tab === 'published' ? row.published_title_nepali : row.title_nepali}
                      </span>
                      {tab === 'published' ? (
                        <Badge variant="success">Published</Badge>
                      ) : (
                        <Badge variant="neutral">
                          {row.state === 'DRAFT' ? 'Draft' : row.state === 'REVIEW' || row.state === 'APPROVED' ? 'Waiting for check' : 'Taken down'}
                        </Badge>
                      )}
                    </span>
                    <span className="block text-xs text-slate-600">
                      {categoryLabel(row.category)}
                      {tab === 'published' && row.published_at ? ` · ${formatDateTimeNepal(row.published_at)}` : ''}
                      {tab !== 'published' && row.published_revision ? ' · An earlier version is published' : ''}
                      {tab === 'published' && row.state !== 'PUBLISHED' ? ' · A newer change is not checked yet' : ''}
                    </span>
                  </Link>
                </CardContent>
              </Card>
            ))}
            {(page > 0 || nextPage !== null) && (
              <div className="flex justify-between gap-2">
                <Button size="sm" disabled={page === 0} onClick={() => setPage(page - 1)}>
                  Newer
                </Button>
                <Button size="sm" disabled={nextPage === null} onClick={() => setPage(page + 1)}>
                  Older
                </Button>
              </div>
            )}
          </>
        )}
      </div>
    </PageContainer>
  );
}
