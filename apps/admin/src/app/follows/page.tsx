'use client';

import { useCallback, useEffect, useState } from 'react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  Field,
  Input,
  PageHeader,
  Select,
  Skeleton,
} from '../../components/ui';

interface Follow {
  id: string;
  targetType: string;
  personId: string | null;
  branchId: string | null;
  generation: number | null;
  relationshipGroup: string | null;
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
  const [people, setPeople] = useState<Person[]>([]);
  const [branches, setBranches] = useState<Branch[]>([]);
  const [query, setQuery] = useState('');
  const [branch, setBranch] = useState('');
  const [generation, setGeneration] = useState(3);
  const [group, setGroup] = useState('PARENTS');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const request = useCallback(
    async (path: string, method = 'GET', body?: unknown) => {
      const response = await fetch(`${base}/notifications/follows${path}`, {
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

  const refresh = useCallback(async () => {
    if (accessToken && !isLoading) {
      try {
        setFollows(await request(''));
        setError('');
      } catch (e) {
        setError((e as Error).message);
      }
    }
  }, [request, accessToken, isLoading]);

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
    try {
      await work();
      await refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-4xl space-y-4">
        <Skeleton className="h-8 w-48" />
        <Skeleton className="h-36 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return <Alert variant="info">Sign in to manage following.</Alert>;
  }

  return (
    <section className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="Community"
        title="Follow manager"
        description="Follow people, relatives, or branches to receive updates about approved genealogy changes."
      />

      {error && <Alert variant="error">{error}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>People</CardTitle>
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
            <div className="min-w-[200px] flex-1">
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
              className="flex items-center justify-between border-t border-slate-100 pt-2 text-sm"
            >
              <span lang="ne">{p.primaryNameNepali || p.primaryNameEnglish}</span>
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

      <div className="space-y-3">
        <h2 className="text-base font-semibold text-slate-900">Following</h2>
        {!follows.length && <EmptyState title="No active follows." />}
        <ul className="space-y-2">
          {follows.map((f) => (
            <li
              key={f.id}
              className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-slate-200 bg-white px-4 py-3 text-sm"
            >
              <span>
                {formatEnumLabel(f.targetType)} ·{' '}
                {f.relationshipGroup
                  ? formatEnumLabel(f.relationshipGroup)
                  : branches.find((b) => b.id === f.branchId)?.nameEnglish ||
                    branches.find((b) => b.id === f.branchId)?.nameNepali ||
                    f.personId ||
                    ''}
                {f.generation ? ` · Generation ${f.generation}` : ''}
              </span>
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() =>
                  void action(async () => {
                    await request(`/${f.id}`, 'DELETE');
                  })
                }
              >
                Unfollow
              </Button>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
