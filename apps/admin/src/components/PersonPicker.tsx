'use client';

import React, { useEffect, useState } from 'react';
import type { PersonSearchItemDto } from '@kashyap/contracts';
import { ApiClient } from '../lib/api-client';
import { formatGeneration } from '../lib/format';
import { Button, Field, Input } from './ui';

/** Find one family record by name. */
export function PersonPicker({ id, label, token, value, onChange }: {
  id: string;
  label: string;
  token: string;
  value: PersonSearchItemDto | null;
  onChange: (person: PersonSearchItemDto | null) => void;
}) {
  const [text, setText] = useState('');
  const [found, setFound] = useState<PersonSearchItemDto[] | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    setFailed(false);
    if (value || text.trim().length < 2) {
      setFound(null);
      return;
    }
    let current = true;
    const timer = setTimeout(() => {
      ApiClient.searchPersons({ query: text.trim(), limit: 8 }, token)
        .then((result) => current && setFound(result.items))
        .catch(() => current && setFailed(true));
    }, 300);
    return () => {
      current = false;
      clearTimeout(timer);
    };
  }, [text, token, value]);

  const describe = (person: PersonSearchItemDto) =>
    [
      person.primaryNameNepali,
      person.primaryNameEnglish,
      person.branchName,
      person.generation ? formatGeneration(person.generation) : '',
    ].filter(Boolean).join(' · ');

  if (value) {
    return (
      <div className="space-y-1">
        <p className="text-sm font-medium text-slate-700">{label}</p>
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm">
          <span className="min-w-0 break-words">{describe(value)}</span>
          <Button size="sm" onClick={() => onChange(null)}>Change</Button>
        </div>
      </div>
    );
  }
  return (
    <div className="space-y-2">
      <Field label={label} htmlFor={id} hint="Type at least two letters of the name">
        <Input id={id} value={text} onChange={(e) => setText(e.target.value)} autoComplete="off" />
      </Field>
      {failed && <p role="alert" className="text-xs text-red-700">Search did not work. Try again.</p>}
      {found && found.length === 0 && <p className="text-xs text-slate-600">No one found with that name.</p>}
      {found && found.length > 0 && (
        <ul className="divide-y divide-slate-100 rounded-lg border border-slate-200">
          {found.map((person) => (
            <li key={person.id}>
              <button
                type="button"
                className="block min-h-[44px] w-full break-words px-3 py-2 text-left text-sm hover:bg-slate-50"
                onClick={() => {
                  onChange(person);
                  setText('');
                }}
              >
                {describe(person)}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
