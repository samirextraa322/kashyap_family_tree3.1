'use client';

import { useState } from 'react';
import { Users } from 'lucide-react';
import { Badge, Button } from '../../components/ui';
import type { FamilyGroupPreview, SpreadsheetPersonRow } from './csv';

const INITIAL_FAMILY_LIMIT = 20;

function PersonChip({ person }: { person: SpreadsheetPersonRow }) {
  const status =
    person.livingStatus === 'DECEASED'
      ? 'Passed away'
      : person.livingStatus === 'LIVING'
        ? 'Living'
        : null;
  const birthLabel = person.birthDateBs
    ? `b. ${person.birthDateBs} BS`
    : person.birthYearBs
      ? `b. ${person.birthYearBs} BS`
      : null;
  const deathLabel = person.deathDateBs
    ? `d. ${person.deathDateBs} BS`
    : person.deathYearBs
      ? `d. ${person.deathYearBs} BS`
      : null;

  return (
    <div className="min-w-0">
      <div className="flex flex-wrap items-center gap-1.5">
        <span className="text-xs font-medium text-slate-500">Row {person.rowNumber}</span>
        <span className="break-words text-sm font-semibold text-slate-900">
          {person.nameNepali}
        </span>
        {person.nameEnglish && (
          <span className="break-words text-xs text-slate-600">({person.nameEnglish})</span>
        )}
        {birthLabel && <Badge variant="neutral">{birthLabel}</Badge>}
        {deathLabel && <Badge variant="neutral">{deathLabel}</Badge>}
        {status && (
          <Badge variant={person.livingStatus === 'DECEASED' ? 'neutral' : 'info'}>
            {status}
          </Badge>
        )}
      </div>
      {person.notes && (
        <p className="mt-0.5 break-words text-xs text-slate-500">
          <span className="font-medium text-slate-600">Reviewer note:</span> {person.notes}
        </p>
      )}
    </div>
  );
}

export function FamilyPreview({ families }: { families: FamilyGroupPreview[] }) {
  const [showAll, setShowAll] = useState(false);
  const visible = showAll ? families : families.slice(0, INITIAL_FAMILY_LIMIT);
  const hiddenCount = families.length - visible.length;

  if (families.length === 0) return null;

  return (
    <div className="space-y-3" aria-label="Family preview">
      {visible.map((family) => {
        const isStandalone = family.key === 'standalone';
        return (
          <div
            key={family.key}
            className="rounded-xl border border-slate-200 bg-white p-3.5 sm:p-4"
          >
            {isStandalone ? (
              <div className="mb-2 flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-slate-500">
                <Users className="h-3.5 w-3.5" aria-hidden="true" />
                Not linked to parents or a couple yet
              </div>
            ) : (
              <div className="space-y-1.5">
                <p className="text-[11px] font-semibold uppercase tracking-wide text-maroon-700">
                  {family.generation !== null
                    ? `Generation ${family.generation}`
                    : 'Generation not known'}{' '}
                  · {family.parents.length === 2 ? 'couple' : 'parent'}
                </p>
                <div className="flex flex-col gap-1.5 sm:flex-row sm:flex-wrap sm:items-center sm:gap-x-4">
                  {family.parents.map((p, idx) => (
                    <div key={p.rowNumber} className="flex items-start gap-2">
                      {idx > 0 && (
                        <span className="text-xs font-semibold text-slate-400" aria-hidden="true">
                          &amp;
                        </span>
                      )}
                      <PersonChip person={p} />
                    </div>
                  ))}
                </div>
              </div>
            )}

            {family.children.length > 0 && (
              <ul
                className={
                  isStandalone
                    ? 'space-y-2'
                    : 'mt-3 space-y-2 border-l-2 border-maroon-200 pl-3.5 sm:pl-4'
                }
              >
                {family.children.map((child) => (
                  <li key={child.rowNumber}>
                    <PersonChip person={child} />
                  </li>
                ))}
              </ul>
            )}
          </div>
        );
      })}

      {hiddenCount > 0 && (
        <Button type="button" variant="outline" size="sm" onClick={() => setShowAll(true)}>
          Show {hiddenCount} more {hiddenCount === 1 ? 'family' : 'families'}
        </Button>
      )}
    </div>
  );
}
