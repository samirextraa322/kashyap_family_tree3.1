'use client';

import React, { useEffect, useState } from 'react';
import type { PersonSearchItemDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { englishPersonName } from '../../lib/family-branches';
import { formatGeneration } from '../../lib/format';
import { Button, Field, Input } from '../ui';

const DEVANAGARI_RE = /[\u0900-\u097F]/;

function cleanEnglishLabel(value: string | null | undefined): string {
  if (typeof value !== 'string') return '';
  const trimmed = value.trim();
  if (!trimmed || DEVANAGARI_RE.test(trimmed)) return '';
  return trimmed;
}

export interface PickedPerson {
  personId: string;
  nameEnglish: string;
  subtitle?: string;
}

/** English-only search picker for choosing a family member without showing Devanagari or phone numbers. */
export function EnglishPersonPicker({
  id,
  label,
  hint = 'Type at least two letters of the name',
  token,
  value,
  excludeIds = [],
  onChange,
}: {
  id: string;
  label: string;
  hint?: string;
  token: string;
  value: PickedPerson | null;
  excludeIds?: string[];
  onChange: (person: PickedPerson | null) => void;
}) {
  const [text, setText] = useState('');
  const [found, setFound] = useState<PersonSearchItemDto[] | null>(null);
  const [loading, setLoading] = useState(false);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    setFailed(false);
    if (value || text.trim().length < 2) {
      setFound(null);
      setLoading(false);
      return;
    }
    let current = true;
    setLoading(true);
    const timer = setTimeout(() => {
      ApiClient.searchPersons({ query: text.trim(), limit: 8 }, token)
        .then((result) => {
          if (!current) return;
          const items = Array.isArray(result?.items) ? result.items : [];
          setFound(items.filter((item) => !excludeIds.includes(item.id)));
          setLoading(false);
        })
        .catch(() => {
          if (!current) return;
          setFailed(true);
          setLoading(false);
        });
    }, 250);
    return () => {
      current = false;
      clearTimeout(timer);
    };
  }, [text, token, value, excludeIds.join(',')]); // eslint-disable-line react-hooks/exhaustive-deps

  const describe = (person: PersonSearchItemDto): PickedPerson => {
    const nameEnglish = englishPersonName(
      { nameEnglish: person.primaryNameEnglish, nameNepali: person.primaryNameNepali },
      'Family member',
    );
    const branchLabel = cleanEnglishLabel(person.branchName);
    const genLabel =
      typeof person.generation === 'number' && person.generation > 0
        ? formatGeneration(person.generation)
        : '';
    return {
      personId: person.id,
      nameEnglish,
      subtitle: [branchLabel, genLabel].filter(Boolean).join(' · '),
    };
  };

  if (value) {
    return (
      <div className="space-y-1.5">
        <p className="text-sm font-medium text-[#3D352E]">{label}</p>
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-[14px] bg-white px-4 py-3 text-sm shadow-warm">
          <div className="min-w-0">
            <p className="break-words font-semibold text-[#1F1A17]">{value.nameEnglish}</p>
            {value.subtitle && (
              <p className="break-words text-xs text-[#6B5F54]">{value.subtitle}</p>
            )}
          </div>
          <Button size="sm" variant="secondary" onClick={() => onChange(null)}>
            Change
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="space-y-2">
      <Field label={label} htmlFor={id} hint={hint}>
        <Input
          id={id}
          value={text}
          onChange={(e) => setText(e.target.value)}
          placeholder="Search by English name…"
          autoComplete="off"
        />
      </Field>
      {loading && <p className="text-xs text-[#6B5F54]">Searching…</p>}
      {failed && (
        <p role="alert" className="text-xs font-medium text-[#A8182D]">
          Search did not work. Please try again.
        </p>
      )}
      {found && found.length === 0 && (
        <p className="text-xs text-[#6B5F54]">No matching person found.</p>
      )}
      {found && found.length > 0 && (
        <ul className="divide-y divide-[#EDE3CF] overflow-hidden rounded-[14px] bg-white shadow-warm">
          {found.map((person) => {
            const info = describe(person);
            return (
              <li key={person.id}>
                <button
                  type="button"
                  className="flex min-h-[44px] w-full flex-col items-start px-4 py-2.5 text-left transition-colors hover:bg-[#FAF8F5]"
                  onClick={() => {
                    onChange(info);
                    setText('');
                  }}
                >
                  <span className="break-words text-sm font-medium text-[#1F1A17]">
                    {info.nameEnglish}
                  </span>
                  {info.subtitle && (
                    <span className="break-words text-xs text-[#6B5F54]">{info.subtitle}</span>
                  )}
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
