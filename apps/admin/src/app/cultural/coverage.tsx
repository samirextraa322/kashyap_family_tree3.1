'use client';

import { useCallback, useEffect, useState } from 'react';
import { ApiClient } from '../../lib/api-client';
import { Badge, Card, CardContent, ErrorState, Skeleton } from '../../components/ui';
import { FAMILY_TOPICS } from './stories';
import { plainError } from '../../lib/plain-error';

interface Group {
  name: string;
  people: number;
  topics: { topic: string; written: number; waiting: number }[];
}
interface Coverage {
  gotras: Group[];
  branches: Group[];
  peopleWithoutGotra: number;
}

const people = (n: number) => (n === 1 ? '1 person' : `${n} people`);

function Groups({ title, empty, groups }: { title: string; empty: string; groups: Group[] }) {
  return (
    <section className="space-y-2">
      <h2 className="text-base font-semibold text-slate-900">{title}</h2>
      {groups.length === 0 && <p className="text-sm text-slate-600">{empty}</p>}
      {groups.map((group, index) => (
        <Card key={`${group.name}-${index}`}>
          <CardContent className="space-y-3">
            <div className="flex flex-wrap items-baseline justify-between gap-2">
              <h3 className="min-w-0 break-words text-sm font-semibold text-slate-900">{group.name}</h3>
              <span className="text-xs text-slate-600">{people(group.people)}</span>
            </div>
            <ul className="grid gap-2 sm:grid-cols-2 lg:grid-cols-5">
              {group.topics.map(({ topic, written, waiting }) => (
                <li key={topic} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 px-3 py-2 text-sm lg:flex-col lg:items-start">
                  <span className="text-slate-700">{FAMILY_TOPICS[topic] ?? 'Other'}</span>
                  <span className="flex flex-wrap gap-1">
                    {written > 0 && <Badge variant="success">{written} written</Badge>}
                    {waiting > 0 && <Badge variant="warning">{waiting} to check</Badge>}
                    {written === 0 && waiting === 0 && <Badge variant="neutral">Empty</Badge>}
                  </span>
                </li>
              ))}
            </ul>
          </CardContent>
        </Card>
      ))}
    </section>
  );
}

/** Which topics of "Our roots" still have nothing written, for each gotra and each branch. */
export function FamilyTopics({ token }: { token: string }) {
  const [data, setData] = useState<Coverage | null>(null);
  const [error, setError] = useState('');
  const load = useCallback(() => {
    setError('');
    ApiClient.rootsCoverage<Coverage>(token).then(setData).catch((e: unknown) => setError(plainError(e)));
  }, [token]);
  useEffect(load, [load]);

  if (error) return <ErrorState title="Could not load the topics" message={error} onRetry={load} />;
  if (!data) return <Skeleton className="h-40 w-full rounded-xl" />;
  return (
    <div className="space-y-6">
      <p className="max-w-2xl text-sm text-slate-600">
        Family members write these texts in the app, on the page “Our roots”. Each text belongs to one gotra or one branch,
        and only those people read it. Texts to check are in “Waiting for check”.
      </p>
      <Groups title="By gotra" empty="No gotra is recorded and confirmed yet." groups={data.gotras} />
      {data.peopleWithoutGotra > 0 && (
        <p className="text-sm text-slate-600">
          {people(data.peopleWithoutGotra)} in the tree {data.peopleWithoutGotra === 1 ? 'has' : 'have'} no confirmed gotra.
        </p>
      )}
      <Groups title="By branch" empty="No branch has people yet." groups={data.branches} />
    </div>
  );
}
