'use client';

import { useEffect, useRef, useState } from 'react';
import { GenealogyAudienceSelection, PersonSearchItemDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { Alert, Button, Field, Input, Select } from '../../components/ui';
import { plainError } from '../../lib/plain-error';

export function GenealogyAudience({
  token,
  branches,
  onChange,
}: {
  token: string;
  branches: Array<{ id: string; nameNepali: string; nameEnglish: string }>;
  onChange: (selection: GenealogyAudienceSelection | undefined, enabled: boolean) => void;
}) {
  const [mode, setMode] = useState('EXPLICIT');
  const [branch, setBranch] = useState('');
  const [generation, setGeneration] = useState('');
  const [q, setQ] = useState('');
  const [roots, setRoots] = useState<PersonSearchItemDto[]>([]);
  const [root, setRoot] = useState<PersonSearchItemDto | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const epoch = useRef(0);

  useEffect(() => {
    epoch.current++;
    setRoots([]);
    setRoot(null);
    setMode('EXPLICIT');
    setBusy(false);
    onChange(undefined, false);
    return () => {
      epoch.current++;
    };
  }, [token]);

  function change(
    nextMode = mode,
    nextBranch = branch,
    nextGeneration = generation,
    nextRoot = root,
  ) {
    epoch.current++;
    setError('');
    setBusy(false);
    setMode(nextMode);
    setBranch(nextBranch);
    setGeneration(nextGeneration);
    setRoot(nextRoot);
    const selection: GenealogyAudienceSelection | undefined =
      nextMode === 'BRANCH' && nextBranch
        ? { type: 'BRANCH', branchId: nextBranch }
        : nextMode === 'GENERATION' && nextBranch && /^[1-9][0-9]?$|^100$/.test(nextGeneration)
        ? { type: 'GENERATION', branchId: nextBranch, generation: Number(nextGeneration) }
        : nextMode === 'DESCENDANTS' && nextRoot
        ? { type: 'DESCENDANTS', ancestorPersonId: nextRoot.id }
        : undefined;
    onChange(selection, nextMode !== 'EXPLICIT');
  }

  async function search() {
    const attempt = ++epoch.current;
    setBusy(true);
    setError('');
    setRoots([]);
    try {
      const result = await ApiClient.searchPersons({ query: q, page: 1, limit: 20 }, token);
      if (attempt === epoch.current) setRoots(result.items);
    } catch (e: unknown) {
      if (attempt === epoch.current) setError(plainError(e, 'Search failed'));
    } finally {
      if (attempt === epoch.current) setBusy(false);
    }
  }

  return (
    <fieldset className="space-y-3 rounded-lg border border-slate-200 p-3">
      <legend className="px-1 text-sm font-medium text-slate-900">Invitee selection</legend>
      <Field label="Selection method" htmlFor="audience-method">
        <Select
          id="audience-method"
          aria-label="Invitee selection method"
          value={mode}
          onChange={(e) => {
            change(e.target.value);
            setRoots([]);
            setQ('');
          }}
        >
          <option value="EXPLICIT">Choose individuals</option>
          <option value="BRANCH">Branch</option>
          <option value="GENERATION">Generation in branch</option>
          <option value="DESCENDANTS">Descendants of an ancestor</option>
        </Select>
      </Field>
      {['BRANCH', 'GENERATION'].includes(mode) && (
        <Field label="Invitation branch" htmlFor="audience-branch">
          <Select
            id="audience-branch"
            aria-label="Invitation branch"
            value={branch}
            onChange={(e) => change(mode, e.target.value)}
          >
            <option value="">Select branch</option>
            {branches.map((b) => (
              <option key={b.id} value={b.id}>
                {b.nameNepali} / {b.nameEnglish}
              </option>
            ))}
          </Select>
        </Field>
      )}
      {mode === 'GENERATION' && (
        <Field label="Generation" htmlFor="audience-generation">
          <Input
            id="audience-generation"
            aria-label="Invitation generation"
            type="number"
            min="1"
            max="100"
            value={generation}
            onChange={(e) => change(mode, branch, e.target.value)}
          />
        </Field>
      )}
      {mode === 'DESCENDANTS' && (
        <div className="space-y-2">
          <Field label="Find ancestor" htmlFor="audience-ancestor">
            <Input
              id="audience-ancestor"
              aria-label="Find invitation ancestor"
              value={q}
              onChange={(e) => {
                change(mode, branch, generation, null);
                setQ(e.target.value);
                setRoots([]);
              }}
            />
          </Field>
          <Button
            size="sm"
            variant="outline"
            disabled={busy || q.trim().length < 2}
            onClick={() => void search()}
          >
            Search ancestor
          </Button>
          <div className="space-y-1">
            {roots.map((p) => (
              <button
                className="block min-h-[44px] w-full break-words rounded border border-slate-200 px-3 py-2 text-left text-sm hover:bg-slate-50 sm:min-h-0 sm:py-1.5 sm:text-xs"
                type="button"
                key={p.id}
                aria-pressed={root?.id === p.id}
                onClick={() => change(mode, branch, generation, p)}
              >
                <span lang="ne">{p.primaryNameNepali}</span> / {p.primaryNameEnglish} ·{' '}
                {p.generation}
              </button>
            ))}
          </div>
          {root && (
            <p className="text-xs text-slate-700">
              Selected ancestor: <span lang="ne">{root.primaryNameNepali}</span> /{' '}
              {root.primaryNameEnglish}
            </p>
          )}
        </div>
      )}
      {error && <Alert variant="error">{error}</Alert>}
      {mode !== 'EXPLICIT' && (
        <p className="text-xs text-slate-600">
          Preview includes eligible verified accounts. Descendant selection excludes the ancestor
          and paths through private or protected records.
        </p>
      )}
      <p className="text-xs text-slate-600">
        Authority-defined relationship groups are unavailable. Event visibility can be broader than
        its invitation list.
      </p>
    </fieldset>
  );
}
