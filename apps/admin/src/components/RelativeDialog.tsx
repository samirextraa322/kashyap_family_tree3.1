'use client';

import React, { useState } from 'react';
import {
  Gender, LivingStatus, ParentType, PersonDetailDto, PersonSearchItemDto, SpouseStatus,
} from '@kashyap/contracts';
import { ApiClient } from '../lib/api-client';
import { Alert, Button, Dialog, Field, Input, Select, Textarea } from './ui';
import { PersonPicker } from './PersonPicker';

export type RelativeKind = 'parent' | 'spouse' | 'child';

const blank = {
  firstNe: '', lastNe: 'अधिकारी', firstEn: '', lastEn: 'Adhikari', gender: '' as Gender | '',
  livingStatus: LivingStatus.LIVING, generation: '', reason: '', addAnyway: false,
};

/** Link an existing record, or add a new person and link them in one step. */
export function RelativeDialog({ kind, person, token, onClose, onDone }: {
  kind: RelativeKind;
  person: PersonDetailDto;
  token: string;
  onClose: () => void;
  onDone: () => void;
}) {
  const [adding, setAdding] = useState(false);
  const [picked, setPicked] = useState<PersonSearchItemDto | null>(null);
  const [parentType, setParentType] = useState(ParentType.BIOLOGICAL);
  const [status, setStatus] = useState(SpouseStatus.CURRENT);
  const [marriageDate, setMarriageDate] = useState('');
  const usualGeneration = person.generation
    ? Math.max(1, person.generation + (kind === 'parent' ? -1 : kind === 'child' ? 1 : 0))
    : '';
  const [form, setForm] = useState({ ...blank, generation: String(usualGeneration) });
  // A person who was created but could not be linked yet; trying again must not create a second one.
  const [createdId, setCreatedId] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const set = (change: Partial<typeof blank>) => setForm((value) => ({ ...value, ...change }));

  async function link(otherId: string) {
    if (kind === 'parent') await ApiClient.addParentLink(person.id, otherId, parentType, token);
    else if (kind === 'child') await ApiClient.addParentLink(otherId, person.id, parentType, token);
    else await ApiClient.addSpouseLink(person.id, otherId, status, marriageDate || undefined, token);
  }

  async function save() {
    setError('');
    if (adding && !createdId) {
      if (!form.firstNe.trim() || !form.lastNe.trim()) return setError('Enter the name in Nepali.');
      if (!form.gender) return setError('Choose a gender.');
      if (!person.branchId) return setError('This record has no branch yet, so a new relative cannot be added from here.');
      if (!(Number(form.generation) >= 1)) return setError('Enter the generation number.');
      if (form.reason.trim().length < 10) return setError('Say why you are adding this person (at least 10 characters).');
    }
    if (!adding && !picked) return setError('Choose a person first.');
    setBusy(true);
    try {
      if (!adding) await link(picked!.id);
      else if (createdId) await link(createdId);
      else {
        const name = (language: 'ne' | 'en', firstName: string, lastName: string) => ({
          language, firstName, lastName, fullName: `${firstName} ${lastName}`.trim(), isPrimary: language === 'ne',
        });
        const created = await ApiClient.createPerson({
          names: [
            name('ne', form.firstNe.trim(), form.lastNe.trim()),
            ...(form.firstEn.trim() ? [name('en', form.firstEn.trim(), form.lastEn.trim())] : []),
          ],
          gender: form.gender as Gender,
          livingStatus: form.livingStatus,
          branchId: person.branchId!,
          generation: Number(form.generation),
          justificationReason: form.reason.trim(),
          allowDuplicateOverride: form.addAnyway,
          // A child or spouse is linked in the same save; a parent is linked just after.
          ...(kind === 'child' ? { parentPersonIds: [{ personId: person.id, parentType }] } : {}),
          ...(kind === 'spouse'
            ? { spousePersonIds: [{ personId: person.id, status, marriageDateBs: marriageDate || undefined }] }
            : {}),
        }, token);
        if (kind === 'parent') {
          setCreatedId(created.id);
          await link(created.id);
        }
      }
      onDone();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'That did not work. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <Dialog
      open
      onClose={onClose}
      title={`Add ${kind}`}
      variant="dialog"
      size="md"
      isDirty={Boolean(picked || form.firstNe.trim() || form.firstEn.trim() || form.reason.trim())}
      footer={
        <>
          <Button size="sm" variant="outline" onClick={onClose}>Cancel</Button>
          <Button size="sm" variant="primary" disabled={busy || (!adding && !picked)} onClick={() => void save()}>
            {busy ? 'Saving...' : createdId ? 'Try linking again' : `Add ${kind}`}
          </Button>
        </>
      }
    >
      <div className="space-y-4">
        {error && <Alert variant="error">{error}</Alert>}
        {createdId && (
          <Alert variant="info">The new person was saved but is not linked yet.</Alert>
        )}
        <div className="flex flex-wrap gap-2" role="group" aria-label="How to add">
          <Button size="sm" variant={adding ? 'outline' : 'primary'} aria-pressed={!adding} onClick={() => setAdding(false)}>
            Already in the records
          </Button>
          <Button size="sm" variant={adding ? 'primary' : 'outline'} aria-pressed={adding} onClick={() => setAdding(true)}>
            Someone new
          </Button>
        </div>

        {!adding && (
          <PersonPicker id="relative-search" label={`Search for the ${kind} by name`} token={token}
            value={picked} onChange={(value) => setPicked(value?.id === person.id ? null : value)} />
        )}

        {adding && !createdId && (
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <Field label="First name in Nepali" htmlFor="relative-first-ne" required>
              <Input id="relative-first-ne" lang="ne" value={form.firstNe} onChange={(e) => set({ firstNe: e.target.value })} />
            </Field>
            <Field label="Last name in Nepali" htmlFor="relative-last-ne" required>
              <Input id="relative-last-ne" lang="ne" value={form.lastNe} onChange={(e) => set({ lastNe: e.target.value })} />
            </Field>
            <Field label="First name in English" htmlFor="relative-first-en">
              <Input id="relative-first-en" value={form.firstEn} onChange={(e) => set({ firstEn: e.target.value })} />
            </Field>
            <Field label="Last name in English" htmlFor="relative-last-en">
              <Input id="relative-last-en" value={form.lastEn} onChange={(e) => set({ lastEn: e.target.value })} />
            </Field>
            <Field label="Gender" htmlFor="relative-gender" required>
              <Select id="relative-gender" value={form.gender} onChange={(e) => set({ gender: e.target.value as Gender })}>
                <option value="">Choose</option>
                <option value={Gender.MALE}>Male</option>
                <option value={Gender.FEMALE}>Female</option>
                <option value={Gender.OTHER}>Other</option>
              </Select>
            </Field>
            <Field label="Living status" htmlFor="relative-living">
              <Select id="relative-living" value={form.livingStatus}
                onChange={(e) => set({ livingStatus: e.target.value as LivingStatus })}>
                <option value={LivingStatus.LIVING}>Living</option>
                <option value={LivingStatus.DECEASED}>Deceased</option>
              </Select>
            </Field>
            <Field label="Generation number" htmlFor="relative-generation" required>
              <Input id="relative-generation" type="number" min={1} value={form.generation}
                onChange={(e) => set({ generation: e.target.value })} />
            </Field>
          </div>
        )}

        {kind !== 'spouse' && (
          <Field label="Kind of parent link" htmlFor="relative-parent-type">
            <Select id="relative-parent-type" value={parentType} onChange={(e) => setParentType(e.target.value as ParentType)}>
              <option value={ParentType.BIOLOGICAL}>Biological (by birth)</option>
              <option value={ParentType.ADOPTIVE}>Adoptive</option>
            </Select>
          </Field>
        )}
        {kind === 'spouse' && (
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <Field label="Marriage now" htmlFor="relative-status">
              <Select id="relative-status" value={status} onChange={(e) => setStatus(e.target.value as SpouseStatus)}>
                <option value={SpouseStatus.CURRENT}>Current</option>
                <option value={SpouseStatus.DIVORCED}>Former (divorced)</option>
                <option value={SpouseStatus.SEPARATED}>Former (separated)</option>
                <option value={SpouseStatus.WIDOWED}>Widowed</option>
              </Select>
            </Field>
            <Field label="Marriage date (BS)" htmlFor="relative-marriage-date">
              <Input id="relative-marriage-date" placeholder="YYYY-MM-DD" value={marriageDate}
                onChange={(e) => setMarriageDate(e.target.value)} />
            </Field>
          </div>
        )}

        {adding && !createdId && (
          <>
            <Field label="Why are you adding this person?" htmlFor="relative-reason" required>
              <Textarea id="relative-reason" rows={2} value={form.reason} onChange={(e) => set({ reason: e.target.value })} />
            </Field>
            <label className="flex items-start gap-2 text-sm text-slate-700">
              <input type="checkbox" className="mt-1" checked={form.addAnyway}
                onChange={(e) => set({ addAnyway: e.target.checked })} />
              <span>Add even if someone with a similar name is already recorded</span>
            </label>
          </>
        )}
      </div>
    </Dialog>
  );
}
