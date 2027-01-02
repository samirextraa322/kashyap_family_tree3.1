'use client';

import React, { useState } from 'react';
import { ParentType, PersonDetailDto, PersonSearchItemDto, SpouseStatus } from '@kashyap/contracts';
import { ApiClient, ApiError } from '../lib/api-client';
import { isRefusal, plainError } from '../lib/plain-error';
import { Alert, Button, Dialog, Field, Select } from './ui';
import { PersonPicker } from './PersonPicker';

export function LinkCorrectionDialog({ person, otherId, kind, token, onClose }: {
  person: PersonDetailDto; otherId: string; kind: 'parent' | 'spouse'; token: string; onClose: () => void;
}) {
  const old = person.parents.find(p => p.personId === otherId);
  const spouse = person.spouses.find(s => s.spousePersonId === otherId);
  const name = person.primaryNameEnglish || person.primaryNameNepali;
  const otherName = (old?.person || spouse?.person)?.primaryNameEnglish || (old?.person || spouse?.person)?.primaryNameNepali || 'Name unavailable';
  const [mode, setMode] = useState('');
  const [picked, setPicked] = useState<PersonSearchItemDto | null>(null);
  const [parentType, setParentType] = useState(old?.parentType || ParentType.BIOLOGICAL);
  const [status, setStatus] = useState(SpouseStatus.SEPARATED);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [uncertain, setUncertain] = useState(false);
  const [done, setDone] = useState(false);
  const [started, setStarted] = useState(false);
  const replacement = mode === 'replace';
  const statusChange = mode === 'status';
  const newName = picked?.primaryNameEnglish || picked?.primaryNameNepali;
  const changedMeanwhile = 'Somebody else corrected this meanwhile. Please look again.';

  async function check() {
    setBusy(true);
    try {
      const current = await ApiClient.getPerson(person.id, token);
      const hasOld = kind === 'parent' ? current.parents.some(p => p.personId === otherId) : current.spouses.some(s => s.spousePersonId === otherId);
      const hasNew = Boolean(picked && current.parents.some(p => p.personId === picked.id));
      const finished = statusChange ? current.spouses.some(s => s.spousePersonId === otherId && s.status === status) : !hasOld && (!replacement || hasNew);
      // A replacement is both changes or neither, so anything in between is somebody else's work.
      const changed = replacement && !finished && (!hasOld || hasNew);
      setDone(finished || changed);
      setUncertain(false);
      setMessage(finished ? 'Checked: the requested change is recorded.' : changed ? changedMeanwhile : replacement
        ? `Checked: nothing was changed. ${otherName} is still linked as parent of ${name}. You may try again.`
        : `Checked: ${hasOld ? 'the link is still recorded. You may try again.' : 'the link is no longer recorded.'}`);
      if (statusChange && !hasOld) {
        setDone(true);
        setMessage('Checked: this spouse link is no longer available. Close and review the family links; this correction will not create it again.');
      }
    } catch {
      setMessage('We could not check the record. Check again before trying the change again.');
    } finally { setBusy(false); }
  }

  async function save() {
    if (busy || uncertain || done) return;
    setBusy(true);
    setStarted(true);
    try {
      if (replacement) await ApiClient.replaceParentLink(person.id, { oldParentId: otherId, newParentId: picked!.id, parentType, oldParentType: old?.parentType }, token);
      else if (statusChange) await ApiClient.addSpouseLink(person.id, otherId, status, undefined, token);
      else if (kind === 'parent') await ApiClient.removeParentLink(person.id, otherId, token);
      else await ApiClient.removeSpouseLink(person.id, otherId, token);
      setDone(true);
      setMessage(replacement ? `${newName} is now linked as parent of ${name}. The parent link to ${otherName} was removed.` : statusChange ? `The marriage of ${name} and ${otherName} is recorded as ${status === SpouseStatus.DIVORCED ? 'divorced' : 'separated'}.` : `The ${kind} link between ${name} and ${otherName} was removed.`);
    } catch (error) {
      if (error instanceof ApiError && error.code === 'PARENT_LINK_CHANGED') {
        setDone(true);
        setMessage(changedMeanwhile);
      } else if (replacement && error instanceof ApiError && error.status === 404) {
        // Also what an older server says, which cannot make this correction: nothing else is tried instead.
        setStarted(false);
        setMessage('The correction could not be made. Nothing was changed.');
      } else if (isRefusal(error)) {
        // Nothing was saved: another person or another correction can be chosen.
        setStarted(false);
        setMessage(`The change was refused. ${plainError(error)}`);
      } else {
        setUncertain(true);
        setMessage('The reply did not arrive. We do not yet know whether the change was saved. Check the record before continuing.');
      }
    } finally { setBusy(false); }
  }

  return <Dialog open onClose={() => { if (!busy) onClose(); }} title={`Correct the ${kind} link`} variant="dialog" size="md"
    footer={<><Button variant="outline" disabled={busy} onClick={onClose}>{done ? 'Done' : 'Close'}</Button>
      {uncertain ? <Button variant="primary" disabled={busy} onClick={() => void check()}>Check record</Button> : !done && <Button variant="primary" disabled={busy || !mode || (replacement && !picked)} onClick={() => void save()}>{busy ? 'Saving…' : 'Confirm change'}</Button>}</>}>
    <div className="space-y-4 break-words">
      <p>{name} and {otherName}: {kind === 'parent' ? `${old?.parentType === ParentType.ADOPTIVE ? 'adoptive' : 'biological'} parent link (${otherName} is the parent).` : 'spouse link.'}</p>
      {message && <Alert variant="info"><span role="status">{message}</span></Alert>}
      <fieldset disabled={busy || started} className="space-y-4">
        <Field label="What needs correcting?" htmlFor="link-correction-mode"><Select id="link-correction-mode" value={mode} onChange={e => setMode(e.target.value)}>
          <option value="">Choose a correction</option>
          {kind === 'parent' && <option value="replace">Replace the wrong parent</option>}
          {kind === 'spouse' && <option value="status">Record separation or divorce, keep the link</option>}
          <option value="remove">Remove an incorrect link</option>
        </Select></Field>
        {replacement && <>
          <PersonPicker id="correct-parent" label="Choose the correct parent first" token={token} value={picked} onChange={p => {
            const linked = Boolean(p && person.parents.some(other => other.personId === p.id));
            setPicked(p && p.id !== person.id && !linked ? p : null);
            setMessage(linked ? `${p!.primaryNameEnglish || p!.primaryNameNepali} is already linked as a parent of ${name}. If ${otherName} is wrong, choose "Remove an incorrect link".`
              : p?.id === person.id ? `${name} cannot be their own parent.` : '');
          }} />
          <Field label="Correct parent link" htmlFor="correct-parent-type"><Select id="correct-parent-type" value={parentType} onChange={e => setParentType(e.target.value as ParentType)}><option value={ParentType.BIOLOGICAL}>Biological (by birth)</option><option value={ParentType.ADOPTIVE}>Adoptive</option></Select></Field>
          <dl className="grid grid-cols-1 gap-3 sm:grid-cols-2"><div><dt>Wrong parent</dt><dd>{otherName}</dd></div><div><dt>Correct parent</dt><dd>{newName || 'Choose a person'}</dd></div></dl>
          <p>Both changes are made together. If one cannot be made, nothing changes.</p>
        </>}
        {statusChange && <Field label="Marriage now" htmlFor="correct-marriage-status"><Select id="correct-marriage-status" value={status} onChange={e => setStatus(e.target.value as SpouseStatus)}><option value={SpouseStatus.SEPARATED}>Separated</option><option value={SpouseStatus.DIVORCED}>Divorced</option></Select></Field>}
      </fieldset>
      {statusChange && <p>A marriage nobody has confirmed yet is confirmed by this, unless it is disputed.</p>}
      <ul className="list-disc space-y-1 pl-5">
        <li>Both people, their accounts and their posts stay.</li>
        <li>{kind === 'spouse' ? 'Children keep their links to both parents.' : 'The other parents and children stay linked.'}</li>
        <li>{statusChange ? 'This marriage no longer lets the two families see each other. Other confirmed links still can.' : 'Who can see whom may change.'}</li>
        {kind === 'parent' && <li>A guardian chosen because of this link may lose that role.</li>}
        <li>Nobody gets a message about it.</li>
      </ul>
    </div>
  </Dialog>;
}
