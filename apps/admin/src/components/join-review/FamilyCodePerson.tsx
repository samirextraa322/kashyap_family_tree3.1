'use client';
import React, { useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { ArrowLeft, Check, MessageSquare, UserRound, X } from 'lucide-react';
import type { FamilyCodeJoinRequestDto, FamilyCodeJoinAdminDecisionDto, FamilyCodeJoinChatDetailDto, FamilyCodeJoinRelation } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { approvalPlacement, joinReviewError, requestName, requestSays } from '../../lib/join-review';
import { EnglishPersonPicker, type PickedPerson } from '../family-branches/EnglishPersonPicker';
import { useAsk } from '../confirm';
import { Alert, Button, Field, Input, Select, Textarea } from '../ui';

export function FamilyCodePerson({ token, id }: { token: string; id: string }) {
  const ask = useAsk();
  const live = useRef(true);
  const [request, setRequest] = useState<FamilyCodeJoinRequestDto | null>(null);
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState<'other' | 'chat' | null>(null);
  const [placeKind, setPlaceKind] = useState('existing');
  const [person, setPerson] = useState<PickedPerson | null>(null);
  const [relation, setRelation] = useState<FamilyCodeJoinRelation>('CHILD');
  const [name, setName] = useState('');
  const [reason, setReason] = useState('');
  const [chat, setChat] = useState<FamilyCodeJoinChatDetailDto | null>(null);
  const [chatError, setChatError] = useState('');
  const [text, setText] = useState('');
  const [chatRevision, setChatRevision] = useState(0);
  const [uncertain, setUncertain] = useState(false);
  const [savedPlace, setSavedPlace] = useState<{ id: string; name: string } | null>(null);
  const savedPlacement = request?.firstApprovalPlacement;
  const savedPlaceId = savedPlacement?.decision === 'OTHER_PLACE' ? savedPlacement.existingPersonId || savedPlacement.relativePersonId : undefined;
  useEffect(() => {
    let current = true; setSavedPlace(null);
    if (savedPlaceId) ApiClient.getPerson(savedPlaceId, token).then(person => {
      if (current) setSavedPlace({ id: savedPlaceId, name: person.primaryNameEnglish || 'Name unavailable' });
    }).catch(() => { if (current) setSavedPlace({ id: savedPlaceId, name: 'Place unavailable' }); });
    return () => { current = false; };
  }, [savedPlaceId, token]);
  useEffect(() => { live.current = true; return () => { live.current = false; }; }, []);
  useEffect(() => {
    let current = true; setRequest(null); setError('');
    ApiClient.json<FamilyCodeJoinRequestDto>(`/family-code-join/admin/requests/${encodeURIComponent(id)}`, token)
      .then(value => { if (current) { setRequest(value); setUncertain(false); } })
      .catch(() => { if (current) setError('We could not load this request. It may no longer be available to you.'); });
    return () => { current = false; };
  }, [id, token, revision]);
  useEffect(() => {
    if (mode !== 'chat') return;
    let current = true; setChat(null); setChatError('');
    ApiClient.json<FamilyCodeJoinChatDetailDto>(`/family-code-join/admin/requests/${encodeURIComponent(id)}/chat`, token)
      .then(value => { if (current) setChat(value); }).catch(() => { if (current) setChatError('We could not load the conversation. Try again.'); });
    return () => { current = false; };
  }, [id, token, mode, chatRevision]);
  async function decide(body: FamilyCodeJoinAdminDecisionDto) {
    if (!request || busy || uncertain || request.status !== 'WAITING') return;
    const answer = await ask({ title: body.decision === 'DECLINE' ? `Say no to ${requestName(request)}?` : `Confirm this place for ${requestName(request)}?`, message: body.decision === 'DECLINE' ? 'They will not join the family through this request.' : 'Your answer will be saved. A child needs a second eligible person to confirm the same place.', confirmLabel: body.decision === 'DECLINE' ? 'No, do not add them' : 'Yes, confirm', danger: body.decision === 'DECLINE' });
    if (answer === null || !live.current) return;
    setBusy(true); setError(''); setNotice('');
    try {
      const result = await ApiClient.json<FamilyCodeJoinRequestDto>(`/family-code-join/admin/requests/${encodeURIComponent(id)}/decide`, token, 'POST', body);
      if (!live.current) return;
      setRequest(result); setMode(null);
      setNotice(result.reviewState === 'ONE_MORE_ADMIN_NEEDED' ? 'Your yes was saved. One more admin must also say yes.' : result.status === 'APPROVED' ? 'They have joined the family.' : 'Your answer was saved.');
    } catch (err) { if (live.current) { setError(joinReviewError(err)); setUncertain(true); } }
    finally { if (live.current) setBusy(false); }
  }
  async function send() {
    if (busy || !chat?.canWrite || !text.trim()) return;
    setBusy(true); setChatError('');
    try {
      await ApiClient.json(`/family-code-join/admin/requests/${encodeURIComponent(id)}/chat`, token, 'POST', { text: text.trim(), clientMessageId: crypto.randomUUID() });
      if (live.current) { setText(''); setChatRevision(value => value + 1); }
    } catch (err) { if (live.current) setChatError(joinReviewError(err)); }
    finally { if (live.current) setBusy(false); }
  }
  const waiting = request?.status === 'WAITING';
  const saved = request?.firstApprovalPlacement;
  const disabled = busy || uncertain || !waiting;
  const savedPlaceUnavailable = saved?.decision === 'OTHER_PLACE' && (!savedPlaceId || !savedPlace || savedPlace.id !== savedPlaceId || savedPlace.name === 'Place unavailable');
  const otherBody: FamilyCodeJoinAdminDecisionDto | null = !person ? null : placeKind === 'existing'
    ? { decision: 'OTHER_PLACE', existingPersonId: person.personId, reason: reason.trim() }
    : name.trim() ? { decision: 'OTHER_PLACE', relativePersonId: person.personId, relationToRelative: relation, proposedName: name.trim(), proposedNameLanguage: 'en', reason: reason.trim() } : null;
  return <div className="mx-auto max-w-3xl space-y-6">
    <div className="flex flex-wrap items-center justify-between gap-3"><Link href="/claims" className="inline-flex min-h-11 items-center gap-2 text-sm"><ArrowLeft className="h-4 w-4" strokeWidth={1.65} aria-hidden="true"/>Back to people waiting</Link><Button variant="secondary" disabled={busy} onClick={() => { setMode(null); setNotice(''); setRevision(value => value + 1); }}>Refresh request</Button></div>
    {error && <Alert variant="error">{error}</Alert>}{notice && <Alert variant="success">{notice}</Alert>}
    {!request && !error && <p role="status">Loading request…</p>}
    {request && <>
      <header className="space-y-2 border-b border-[#E2D5BC] pb-6"><p className="text-xs uppercase tracking-widest text-[#6B5F54]">{request.familyNameEnglish || 'Family'} · Request to join</p><h1 className="break-words text-3xl font-semibold">{requestName(request)}</h1><p className="text-sm text-[#574D44]">Used {request.issuerFirstName ? `${request.issuerFirstName}'s code` : 'a family code · code owner unavailable'}</p></header>
      <section className="space-y-3"><h2 className="text-lg font-semibold">What they say</h2><p className="break-words text-xl">“{requestSays(request)}”</p>{request.note && <p className="whitespace-pre-wrap break-words text-sm text-[#574D44]">{request.note}</p>}</section>
      <section className="space-y-4 bg-[#FAF8F5] p-5" aria-label="Proposed place"><h2 className="font-semibold">{saved ? 'Place saved with the first yes' : 'The place they asked for'}</h2>
        <div role="img" aria-label={`${requestName(request)}: ${requestSays(request)} Proposed, not yet a verified family link.`} className="flex min-w-0 flex-col items-center py-3">
          <span className="max-w-full break-words text-center text-sm">{saved?.decision === 'OTHER_PLACE' ? (savedPlace && savedPlace.id === savedPlaceId ? `${savedPlace.name}${saved.relativePersonId && saved.relationToRelative ? ` · ${saved.relationToRelative.toLowerCase()}` : ''}` : 'Loading the saved place…') : request.relativePersonName || request.targetPersonName || 'Place unavailable'}</span>
          <span className="h-10 border-l-2 border-dotted border-[#B69A63]" aria-hidden="true"/>
          <span className="flex max-w-full items-center gap-2 break-words bg-white px-4 py-3 text-sm"><UserRound className="h-5 w-5 shrink-0 text-[#A8182D]" strokeWidth={1.65} aria-hidden="true"/>{saved?.proposedName || requestName(request)}</span>
        </div><p className="text-xs text-[#6B5F54]">The dotted line is a proposed place, waiting for confirmation.</p>
      </section>
      {request.reviewState === 'ONE_MORE_ADMIN_NEEDED' ? <Alert variant="info">One more admin must also say yes. The next yes must keep the same place.</Alert> : waiting && <p className="text-sm text-[#574D44]">For anyone under 18: One more admin must also say yes.</p>}
      {!waiting && <Alert variant="info">This request is no longer waiting. Somebody already answered, or the request ended.</Alert>}
      <div className="flex flex-wrap gap-3 border-t border-[#E2D5BC] pt-5">
        <Button variant="primary" disabled={disabled || savedPlaceUnavailable} onClick={() => void decide(approvalPlacement(request))}><Check className="h-4 w-4" strokeWidth={1.65} aria-hidden="true"/>Yes</Button>
        <Button variant="secondary" disabled={disabled || !!saved} onClick={() => { setMode('other'); setPerson(null); }}>Another place</Button>
        <Button variant="secondary" disabled={disabled} onClick={() => setMode('chat')}><MessageSquare className="h-4 w-4" strokeWidth={1.65} aria-hidden="true"/>Write to them</Button>
        <Button variant="secondary" disabled={disabled} onClick={() => void decide({ decision: 'DECLINE' })}><X className="h-4 w-4" strokeWidth={1.65} aria-hidden="true"/>No</Button>
      </div>
      {savedPlaceUnavailable && <p className="text-sm text-[#574D44]">The saved place is not available to review yet. Refresh before saying yes.</p>}
      {saved && <p className="text-sm text-[#574D44]">To change the saved place, ask them to withdraw and send a new request.</p>}
      {mode === 'other' && <section className="space-y-4 border-t border-[#E2D5BC] pt-5"><h2 className="text-lg font-semibold">Choose another place</h2>
        <Field label="Place" htmlFor="place-kind"><Select id="place-kind" value={placeKind} onChange={event => { setPlaceKind(event.target.value); setPerson(null); }}><option value="existing">An existing person</option><option value="relative">Beside a relative</option></Select></Field>
        <EnglishPersonPicker id="other-place-person" label={placeKind === 'existing' ? 'Find the person' : 'Find the relative'} token={token} value={person} onChange={setPerson}/>
        {placeKind === 'relative' && <><Field label="Their name" htmlFor="new-name"><Input id="new-name" value={name} maxLength={200} onChange={event => setName(event.target.value)}/></Field><Field label="Their relationship to this relative" htmlFor="new-relation"><Select id="new-relation" value={relation} onChange={event => setRelation(event.target.value as FamilyCodeJoinRelation)}>{(['CHILD', 'PARENT', 'SIBLING', 'SPOUSE'] as const).map(value => <option key={value} value={value}>{value.toLowerCase()}</option>)}</Select></Field></>}
        <Field label="Why this place?" htmlFor="other-reason"><Textarea id="other-reason" value={reason} maxLength={2000} onChange={event => setReason(event.target.value)}/></Field>
        <Button variant="primary" disabled={disabled || !otherBody || !reason.trim()} onClick={() => { if (otherBody) void decide(otherBody); }}>Confirm this place</Button>
      </section>}
      {mode === 'chat' && <section className="space-y-4 border-t border-[#E2D5BC] pt-5"><h2 className="text-lg font-semibold">Write to them</h2>
        {chatError && <Alert variant="error">{chatError}<Button variant="secondary" onClick={() => setChatRevision(value => value + 1)}>Refresh conversation</Button></Alert>}
        {!chat && !chatError && <p role="status">Loading conversation…</p>}
        {chat?.messages.map(message => <div key={message.id} className="border-b border-[#EDE3CF] py-3"><p className="text-xs text-[#6B5F54]">{message.isMine ? 'You' : requestName(request)}</p><p className="whitespace-pre-wrap break-words text-sm">{message.text}</p></div>)}
        {chat && !chat.canWrite && <p>You cannot write in this conversation right now.</p>}
        {chat?.canWrite && <><Field label="Message" htmlFor="join-message"><Textarea id="join-message" maxLength={2000} value={text} onChange={event => setText(event.target.value)}/></Field><Button variant="primary" disabled={disabled || !text.trim()} onClick={() => void send()}>Send message</Button></>}
      </section>}
    </>}
  </div>;
}
