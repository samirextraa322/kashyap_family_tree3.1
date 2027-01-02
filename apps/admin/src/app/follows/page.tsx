'use client';

import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';
import { HeartHandshake } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel, formatGeneration } from '../../lib/format';
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
} from '../../components/ui';
import { apiFetch } from '../../lib/session';

interface Follow {
  id: string;
  targetType: string;
  personId: string | null;
  branchId: string | null;
  generation: number | null;
  relationshipGroup: string | null;
  createdAt: string;
  /** Sent only when the reader may see the name; `personId` only when the page may be opened. */
  personName: { nepali: string; english: string } | null;
  /** False when no updates come from this follow now. */
  active: boolean;
}
interface Person {
  id: string;
  primaryNameNepali: string;
  primaryNameEnglish?: string;
}
interface Branch {
  id: string;
  nameNepali: string;
  nameEnglish?: string;
}
const base = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

export default function FollowsPage() {
  const { accessToken, isLoading } = useAuth();
  const [follows, setFollows] = useState<Follow[]>([]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  /** How far down the list has been read, so that reading it again keeps the same rows in sight. */
  const shown = useRef(0);
  shown.current = follows.length;
  const [loading, setLoading] = useState(true);
  const [people, setPeople] = useState<Person[]>([]);
  const [branches, setBranches] = useState<Branch[]>([]);
  const [query, setQuery] = useState('');
  const [branch, setBranch] = useState('');
  const [generation, setGeneration] = useState(3);
  const [group, setGroup] = useState('PARENTS');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  /** A change was made but the list after it could not be read. */
  const [unread, setUnread] = useState('');

  const request = useCallback(
    async (path: string, method = 'GET', body?: unknown) => {
      const response = await apiFetch(`${base}/notifications/follows${path}`, {
        method,
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || 'Follow request failed');
      return data;
    },
    [accessToken],
  );

  const readPage = useCallback(
    async (cursor: string | null): Promise<{ items: Follow[]; nextCursor: string | null }> => {
      const page = await request(`?limit=50${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`);
      if (!Array.isArray(page?.items)) throw new Error('The server sent an unexpected answer. Please try again.');
      return page;
    },
    [request],
  );

  const readList = useCallback(async () => {
    const wanted = shown.current;
    let page = await readPage(null);
    const items = [...page.items];
    while (page.nextCursor && items.length < wanted) {
      page = await readPage(page.nextCursor);
      items.push(...page.items);
    }
    setFollows(items);
    setNextCursor(page.nextCursor);
    setError('');
    setUnread('');
  }, [readPage]);

  const refresh = useCallback(async () => {
    if (accessToken && !isLoading) {
      setLoading(true);
      try {
        await readList();
      } catch (e) {
        setError((e as Error).message);
      } finally {
        setLoading(false);
      }
    }
  }, [readList, accessToken, isLoading]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  useEffect(() => {
    ApiClient.listBranches()
      .then(setBranches)
      .catch(() => {});
  }, []);

  async function action(work: () => Promise<void>) {
    setBusy(true);
    setError('');
    setUnread('');
    let done = false;
    try {
      await work();
      done = true;
      await readList();
    } catch (e) {
      if (done) setUnread('Saved. The list could not be read again. Reload the page to see it.');
      else setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function unfollow(id: string) {
    setBusy(true);
    setError('');
    setUnread('');
    try {
      await request(`/${id}`, 'DELETE');
      // The row that was ended goes at once; the rest of the list stays as it is.
      setFollows((now) => now.filter((f) => f.id !== id));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function loadMore() {
    setBusy(true);
    setError('');
    try {
      const page = await readPage(nextCursor);
      setFollows((now) => [...now, ...page.items]);
      setNextCursor(page.nextCursor);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const branchName = (id: string | null) => {
    const found = branches.find((b) => b.id === id);
    return found?.nameEnglish || found?.nameNepali || null;
  };

  /** What one follow is about. A name the server did not send is never guessed. */
  const target = (f: Follow) => {
    if (f.targetType === 'PERSON') {
      if (!f.personName) return 'A person you cannot see';
      const { english, nepali } = f.personName;
      const name = english && english !== 'Unknown' ? english : nepali;
      return f.personId ? (
        <Link href={`/people/${f.personId}`} className="inline-flex min-h-[44px] items-center font-medium underline">{name}</Link>
      ) : name;
    }
    if (f.relationshipGroup) return formatEnumLabel(f.relationshipGroup);
    if (f.targetType === 'IMMEDIATE_FAMILY') return 'Your parents, children and spouse';
    return branchName(f.branchId) ?? (f.active ? 'Selected record' : 'A branch you cannot see');
  };

  if (isLoading) {
    return (
      <PageContainer width="reading" aria-label="Loading following">
        <Skeleton className="h-9 w-48" />
        <Skeleton className="h-36 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">Sign in to manage following.</Alert>
      </PageContainer>
    );
  }

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Community"
        title="Following"
        description="Follow people, relatives, or branches to receive updates about approved genealogy changes."
      />

      {error && (
        <ErrorState
          title="Could not update follows"
          message={error}
          onRetry={() => void refresh()}
        />
      )}

      {unread && <Alert variant="warning">{unread}</Alert>}

      <div className="space-y-3">
        <h2 className="text-base font-semibold text-slate-900">Your active follows</h2>
        {loading ? (
          <Skeleton className="h-24 w-full rounded-xl" />
        ) : !follows.length ? (
          <EmptyState
            icon={HeartHandshake}
            title="You are not following anything yet"
            description="Choose a person, family group, or branch below to receive updates when approved records change."
          />
        ) : (
          <ul className="space-y-2">
            {follows.map((f) => (
              <li
                key={f.id}
                className="flex flex-wrap items-center justify-between gap-2 rounded-[20px] bg-white px-4 py-3 text-sm shadow-warm"
              >
                <span className="min-w-0 flex-1 break-words">
                  {formatEnumLabel(f.targetType)} · {target(f)}
                  {f.generation ? ` · ${formatGeneration(f.generation)}` : ''}
                  <span className="block text-xs text-slate-600">
                    Added {formatDateTimeNepal(f.createdAt)}
                    {f.active ? '' : ' · No updates come from this now'}
                  </span>
                </span>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy}
                  onClick={() => void unfollow(f.id)}
                >
                  Unfollow
                </Button>
              </li>
            ))}
          </ul>
        )}
        {!loading && nextCursor && (
          <Button size="sm" variant="outline" disabled={busy} onClick={() => void loadMore()}>
            Show older follows
          </Button>
        )}
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Follow people</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          <form
            className="flex flex-wrap items-end gap-2"
            onSubmit={(e) => {
              e.preventDefault();
              void action(async () => {
                setPeople((await ApiClient.searchPersons({ query }, accessToken)).items);
              });
            }}
          >
            <div className="w-full min-w-0 flex-1 sm:w-auto sm:min-w-[200px]">
              <Field label="Search people" htmlFor="follow-search-people">
                <Input
                  id="follow-search-people"
                  required
                  minLength={2}
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                />
              </Field>
            </div>
            <Button size="sm" variant="outline" type="submit" disabled={busy}>
              Search
            </Button>
          </form>
          {people.map((p) => (
            <div
              key={p.id}
              className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-100 pt-2 text-sm"
            >
              <span lang="ne" className="min-w-0 break-words">{p.primaryNameNepali || p.primaryNameEnglish}</span>
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() =>
                  void action(async () => {
                    await request('', 'POST', { targetType: 'PERSON', personId: p.id });
                  })
                }
              >
                Follow person
              </Button>
            </div>
          ))}
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>My family</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          <Button
            size="sm"
            variant="outline"
            disabled={busy}
            onClick={() =>
              void action(async () => {
                await request('', 'POST', { targetType: 'IMMEDIATE_FAMILY' });
              })
            }
          >
            Follow immediate family
          </Button>
          <div className="flex flex-wrap items-end gap-2">
            <Field label="Relationship group" htmlFor="follow-group">
              <Select
                id="follow-group"
                value={group}
                onChange={(e) => setGroup(e.target.value)}
              >
                {['PARENTS', 'CHILDREN', 'SPOUSES', 'SIBLINGS'].map((value) => (
                  <option key={value} value={value}>
                    {formatEnumLabel(value)}
                  </option>
                ))}
              </Select>
            </Field>
            <Button
              size="sm"
              variant="outline"
              disabled={busy}
              onClick={() =>
                void action(async () => {
                  await request('', 'POST', {
                    targetType: 'RELATIONSHIP_GROUP',
                    relationshipGroup: group,
                  });
                })
              }
            >
              Follow group
            </Button>
          </div>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Branch and generation</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          <Field label="Branch" htmlFor="follow-branch">
            <Select
              id="follow-branch"
              value={branch}
              onChange={(e) => setBranch(e.target.value)}
            >
              <option value="">Select your branch</option>
              {branches.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.nameEnglish || b.nameNepali}
                </option>
              ))}
            </Select>
          </Field>
          <Button
            size="sm"
            variant="outline"
            disabled={busy || !branch}
            onClick={() =>
              void action(async () => {
                await request('', 'POST', { targetType: 'BRANCH', branchId: branch });
              })
            }
          >
            Follow branch
          </Button>
          <div className="flex flex-wrap items-end gap-2">
            <Field label="Generation" htmlFor="follow-generation">
              <Input
                id="follow-generation"
                type="number"
                min={1}
                max={100}
                value={generation}
                onChange={(e) => setGeneration(Number(e.target.value))}
                className="w-28"
              />
            </Field>
            <Button
              size="sm"
              variant="outline"
              disabled={busy || !branch || generation < 1 || generation > 100}
              onClick={() =>
                void action(async () => {
                  await request('', 'POST', {
                    targetType: 'GENERATION',
                    branchId: branch,
                    generation,
                  });
                })
              }
            >
              Follow generation
            </Button>
          </div>
        </CardContent>
      </Card>
    </PageContainer>
  );
}
