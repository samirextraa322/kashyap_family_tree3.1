'use client';

import React, { useEffect, useState } from 'react';
import type { ChangeRequestDetailDto, PersonSearchItemDto } from '@kashyap/contracts';
import { ApiClient, ApiError } from '../../lib/api-client';
import { useAsk } from '../../components/confirm';
import { PersonPicker } from '../../components/PersonPicker';
import { formatDateOnly } from '../../lib/format';
import { Alert, Button } from '../../components/ui';

/** A newcomer who could not find themself. The admin says where they belong. */
export function AddMePanel({ token, request, mainAdmin, onDone }: {
  token: string;
  request: ChangeRequestDetailDto;
  /** Only the main admin adds a first person or moves a place to a new account. The server checks it again. */
  mainAdmin: boolean;
  onDone: () => void;
}) {
  const ask = useAsk();
  const changes = request.proposedChanges as Record<string, string | undefined> & { usedBefore?: boolean };
  const name = changes.primaryNameNepali || changes.primaryNameEnglish || 'This person';
  const birth = changes.birthDateBs ? `${changes.birthDateBs} BS` : changes.birthDateAd ? `${changes.birthDateAd} AD` : 'Not given';
  const [person, setPerson] = useState<PersonSearchItemDto | null>(null);
  const [relation, setRelation] = useState('CHILD');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [alike, setAlike] = useState(false);
  const [taken, setTaken] = useState<{ canMove: boolean; lastSignInAt: string | null } | null>(null);
  const [empty, setEmpty] = useState(false);
  const [branches, setBranches] = useState<Array<{ id: string; nameNepali: string; nameEnglish: string }>>([]);
  const [branch, setBranch] = useState('');
  const pending = request.status === 'PENDING';

  useEffect(() => {
    let current = true;
    if (!mainAdmin || !pending) return;
    ApiClient.json<{ empty: boolean }>('/newcomers/empty-tree', token)
      .then(async (answer) => {
        const found = answer.empty ? await ApiClient.listBranches() : [];
        if (!current) return;
        setBranches(found);
        setBranch(found.length === 1 ? found[0].id : '');
        setEmpty(answer.empty);
      })
      .catch(() => {});
    return () => {
      current = false;
    };
  }, [mainAdmin, pending, token]);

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
    await send('add', connect ? { connectPersonId: person.id } : { relativePersonId: person.id, relation, differentPerson });
  }

  async function addFirst() {
    const answer = await ask({
      title: `Make ${name} the first person in the tree?`,
      message: 'They are written into the family tree with the name and birth date above, and their account is joined to it. Everyone else is added around them.',
      confirmLabel: 'Yes, add them',
    });
    if (answer !== null) await send('add-first', { branchId: branch });
  }

  async function move() {
    if (!person) return;
    const chosen = person.primaryNameNepali || person.primaryNameEnglish || 'this person';
    const reason = await ask({
      title: `Move ${chosen} to the new account?`,
      message: 'The old account loses its place in the family tree and can no longer see the family. It leaves the family’s chats, and what it posted for relatives is taken away. Speak to the person first: anyone can type a name.',
      confirmLabel: 'Yes, move it',
      reason: { label: 'How do you know it is the same person?', minLength: 5 },
      danger: true,
    });
    if (reason !== null) await send('move-join', { personId: person.id, reason });
  }

  async function send(step: 'add' | 'add-first' | 'move-join', body: Record<string, unknown>) {
    setBusy(true);
    setError(null);
    try {
      await ApiClient.json(`/newcomers/${request.id}/${step}`, token, 'POST', body);
      onDone();
    } catch (err) {
      const known = err instanceof ApiError ? err : undefined;
      setAlike(known?.code === 'DUPLICATE_CANDIDATE_DETECTED');
      if (known?.code === 'TREE_NOT_EMPTY') setEmpty(false);
      setTaken(known?.code === 'RECORD_HAS_ACCOUNT'
        ? { canMove: known.details?.canMove === true, lastSignInAt: (known.details?.lastSignInAt as string | null) ?? null }
        : null);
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
      {changes.usedBefore ? (
        <Alert variant="info">They say they used the app before, with another phone number or e-mail. Look for their own record first.</Alert>
      ) : null}
      {pending && empty && (
        <div className="space-y-3">
          <p className="text-sm text-slate-700">
            Nobody is in the family tree yet, so there is no relative to choose. You can make {name} the first person.
          </p>
          {branches.length === 0 ? (
            <Alert variant="info">Make a family branch first, under Branches. Then come back here.</Alert>
          ) : (
            <>
              <label className="block text-sm font-medium text-slate-700" htmlFor="add-me-branch">Family branch</label>
              <select id="add-me-branch" value={branch} onChange={(e) => setBranch(e.target.value)}
                className="min-h-[44px] w-full rounded-lg border border-slate-300 bg-white px-3 text-sm">
                <option value="">Choose a branch</option>
                {branches.map((b) => <option key={b.id} value={b.id}>{b.nameEnglish || b.nameNepali}</option>)}
              </select>
            </>
          )}
          {error && <Alert variant="error">{error}</Alert>}
          <Button variant="primary" size="sm" disabled={!branch || busy} onClick={() => void addFirst()}>
            Add as the first person
          </Button>
        </div>
      )}
      {pending && !empty && (
        <>
          <PersonPicker id="add-me-person" label="A relative in the tree, or their own record if it is already there"
            token={token} value={person} onChange={(next) => { setPerson(next); setAlike(false); setTaken(null); setError(null); }} />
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
          {taken?.canMove && (
            <div className="space-y-3 rounded-xl border border-slate-200 p-4 text-sm text-slate-700">
              <p>
                {taken.lastSignInAt ? `That account last signed in on ${formatDateOnly(taken.lastSignInAt)}. ` : ''}
                If this is the same person with a new phone number or e-mail, you can move their place to the new account. If somebody else uses the record, do not move it.
              </p>
              <Button variant="danger" size="sm" disabled={busy} onClick={() => void move()}>
                Same person: move to the new account
              </Button>
            </div>
          )}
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
