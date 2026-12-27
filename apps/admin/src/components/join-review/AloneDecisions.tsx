'use client';
import React, { useEffect, useRef, useState } from 'react';
import type { AloneDecisionDto } from '@kashyap/contracts';
import { Undo2 } from 'lucide-react';
import { ApiClient } from '../../lib/api-client';
import { joinReviewError } from '../../lib/join-review';
import { useAsk } from '../confirm';
import { Alert, Button } from '../ui';

export function reviewTime(value: string): string {
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? 'Time unavailable' : date.toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' });
}
export function AloneDecisions({ token, familyId }: { token: string; familyId: string }) {
  const ask = useAsk();
  const live = useRef(true);
  useEffect(() => { live.current = true; return () => { live.current = false; }; }, []);
  const [items, setItems] = useState<AloneDecisionDto[] | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    let live = true;
    setItems(null); setError('');
    ApiClient.json<AloneDecisionDto[]>(`/claims/alone-decisions?familyId=${encodeURIComponent(familyId)}`, token)
      .then(data => { if (live) setItems(data); })
      .catch(() => { if (live) setError('We could not load these decisions. Please refresh.'); });
    return () => { live = false; };
  }, [token, familyId, revision]);
  async function undo(item: AloneDecisionDto) {
    const name = item.accountName || item.personName.en || 'This person';
    if (await ask({ title: `Undo the decision for ${name}?`, message: `${name} goes back to waiting and can no longer see the family.`, confirmLabel: 'Undo decision', danger: true }) === null || !live.current) return;
    setBusy(true); setError('');
    try {
      await ApiClient.json(`/claims/alone-decisions/${encodeURIComponent(item.id)}/undo`, token, 'POST', {});
      if (live.current) setRevision(value => value + 1);
    } catch (err) { if (live.current) setError(joinReviewError(err)); }
    finally { if (live.current) setBusy(false); }
  }
  return <section className="space-y-4 border-t border-[#E2D5BC] pt-6" aria-label="Decided by one admin">
    <div className="flex flex-wrap items-center justify-between gap-3"><h2 className="text-xl font-semibold">Decided by one admin</h2><Button variant="secondary" disabled={busy} onClick={() => setRevision(value => value + 1)}>Refresh decisions</Button></div>
    {error && <Alert variant="error">{error}</Alert>}
    {!items && !error && <p role="status">Loading decisions…</p>}
    {items?.length === 0 && <p className="text-sm text-[#574D44]">No decisions are available to undo.</p>}
    {items?.map(item => <div key={item.id} className="flex flex-col gap-3 border-b border-[#EDE3CF] py-4 sm:flex-row sm:items-center sm:justify-between">
      <div className="min-w-0 break-words"><h3 className="font-semibold">{item.accountName || item.personName.en || 'Name unavailable'}</h3><p className="text-sm text-[#574D44]">Decided by {item.decidedByName || 'Name unavailable'} · {reviewTime(item.decidedAt)}</p><p className="text-sm">Can be undone until {reviewTime(item.undoUntil)}</p></div>
      <Button variant="secondary" disabled={busy} onClick={() => void undo(item)}><Undo2 className="h-4 w-4" strokeWidth={1.65} aria-hidden="true"/>Undo</Button>
    </div>)}
  </section>;
}
