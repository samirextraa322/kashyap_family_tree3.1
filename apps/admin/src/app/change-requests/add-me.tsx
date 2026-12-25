'use client';

import React, { useEffect, useState } from 'react';
import type { ChangeRequestDetailDto, PersonSearchItemDto } from '@kashyap/contracts';
import { ApiClient, ApiError } from '../../lib/api-client';
import { useAsk } from '../../components/confirm';
import { PersonPicker } from '../../components/PersonPicker';
import { Alert, Button } from '../../components/ui';

/** A newcomer who could not find themself. The admin says where they belong. */
export function AddMePanel({ token, request, onDone }: {
  token: string;
  request: ChangeRequestDetailDto;
  onDone: () => void;
}) {
  const ask = useAsk();
  const changes = request.proposedChanges as Record<string, string | undefined>;
  const name = changes.primaryNameNepali || changes.primaryNameEnglish || 'This person';
  const birth = changes.birthDateBs ? `${changes.birthDateBs} BS` : changes.birthDateAd ? `${changes.birthDateAd} AD` : 'Not given';
  const [person, setPerson] = useState<PersonSearchItemDto | null>(null);
  const [relation, setRelation] = useState('CHILD');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [alike, setAlike] = useState(false);

  // The relative they named, or the place a relative was asked about, is chosen to start with.
  const named = changes.invitedPersonId || changes.relativePersonId;
  useEffect(() => {
    let current = true;
    if (!named) return;
    ApiClient.getPerson(named, token)
      .then((found) => current && setPerson(found as unknown as PersonSearchItemDto))
      .catch(() => {});
    return () => {
      current = false;
    };
  }, [named, token]);

  async function add(connect: boolean, differentPerson = false) {
    if (!person) return;
    const chosen = person.primaryNameNepali || person.primaryNameEnglish || 'this person';
    const words = { CHILD: 'child', SPOUSE: 'husband or wife', PARENT: 'parent' }[relation as 'CHILD'];
    const answer = await ask({
      title: connect ? `Is ${name} the same person as ${chosen}?` : `Add ${name} as the ${words} of ${chosen}?`,
      message: connect
        ? 'Their account is joined to this record and they can see their family.'
        : 'They are written into the family tree and can see their family.',
      confirmLabel: connect ? 'Yes, join them' : 'Yes, add them',
    });
    if (answer === null) return;
    setBusy(true);
    setError(null);
    try {
      await ApiClient.json(`/newcomers/${request.id}/add`, token, 'POST',
        connect ? { connectPersonId: person.id } : { relativePersonId: person.id, relation, differentPerson });
      onDone();
    } catch (err) {
      const known = err instanceof ApiError ? err : undefined;
      setAlike(known?.code === 'DUPLICATE_CANDIDATE_DETECTED');
      setError(known && known.status < 500 ? known.message : 'That did not save. Press Refresh and try again.');
    } finally {
      setBusy(false);
    }
  }

  const rows = [
    ['Name', name],
    ['Birth date', birth],
    ['Father', changes.fatherName || 'Not given'],
    ['Mother', changes.motherName || 'Not given'],
  ];
  return (
    <section aria-label="Add this person" className="space-y-4">
      <dl className="grid gap-2 rounded-xl border border-slate-200 p-4 text-sm sm:grid-cols-2">
        {rows.map(([label, value]) => (
          <div key={label}>
            <dt className="text-slate-600">{label}</dt>
            <dd className="break-words font-semibold text-slate-900">{value}</dd>
          </div>
        ))}
      </dl>
      {changes.linkRequestId || changes.invitationId ? (
        <Alert variant="info">They asked a relative, who has not answered. You can phone the relative, or add them yourself.</Alert>
      ) : null}
      {request.status === 'PENDING' && (
        <>
          <PersonPicker id="add-me-person" label="A relative in the tree, or their own record if it is already there"
            token={token} value={person} onChange={(next) => { setPerson(next); setAlike(false); setError(null); }} />
          <label className="block text-sm font-medium text-slate-700" htmlFor="add-me-relation">
            {name} is this person’s
          </label>
          <select id="add-me-relation" value={relation} onChange={(e) => setRelation(e.target.value)}
            className="min-h-[44px] w-full rounded-lg border border-slate-300 bg-white px-3 text-sm">
            <option value="CHILD">child</option>
            <option value="SPOUSE">husband or wife</option>
            <option value="PARENT">parent</option>
          </select>
          {error && <Alert variant="error">{error}</Alert>}
          <div className="flex flex-wrap gap-2">
            <Button variant="primary" size="sm" disabled={!person || busy} onClick={() => void add(false)}>
              Add them here
            </Button>
            {alike && (
              <Button size="sm" disabled={!person || busy} onClick={() => void add(false, true)}>
                This is a different person, add them
              </Button>
            )}
            <Button size="sm" disabled={!person || busy} onClick={() => void add(true)}>
              This record is them
            </Button>
          </div>
        </>
      )}
    </section>
  );
}
