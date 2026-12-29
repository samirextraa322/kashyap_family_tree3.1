'use client';

import React, { useEffect, useState } from 'react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { apiFetch } from '../../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
export default function FamilySettings() {
  const { accessToken, familyAdmin, familyAccess } = useAuth();
  const [name, setName] = useState('');
  const [picture, setPicture] = useState<string | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const id = familyAccess.localRights?.owner || familyAccess.localRights?.admin ? familyAdmin?.familyId : undefined;
  useEffect(() => () => { if (picture) URL.revokeObjectURL(picture); }, [picture]);
  useEffect(() => { setName(familyAdmin?.name ?? ''); }, [familyAdmin?.name]);
  useEffect(() => {
    if (!id || !accessToken) return;
    const controller = new AbortController();
    let objectUrl: string | null = null;
    void ApiClient.json<{families: Array<{familyId:string;pictureUrl?:string|null}>}>('/families/mine', accessToken).then(async directory => {
      const url = directory.families.find(f => f.familyId === id)?.pictureUrl;
      if (!url) return;
      const response = await apiFetch(new URL(url, API).href, {headers:{Authorization:`Bearer ${accessToken}`}, cache:'no-store', signal:controller.signal});
      if (!response.ok) throw new Error();
      const blob = await response.blob();
      if (controller.signal.aborted) return;
      objectUrl = URL.createObjectURL(blob);
      setPicture(objectUrl);
    }).catch(() => { if (!controller.signal.aborted) setMessage('The family picture is unavailable. Please try again.'); });
    return () => { controller.abort(); if (objectUrl) URL.revokeObjectURL(objectUrl); };
  }, [id, accessToken]);
  useEffect(() => {
    if (!file) { setPreview(null); return; }
    const url = URL.createObjectURL(file); setPreview(url);
    return () => URL.revokeObjectURL(url);
  }, [file]);
  if (!id) return <main className="p-6">Only this family’s owner or admins can change its settings.</main>;
  async function save(kind: 'name' | 'picture' | 'remove') {
    if (!accessToken || busy) return;
    setBusy(true); setMessage('');
    try {
      if (kind === 'name') {
        if (!name.trim() || name.trim().length > 60) { setMessage('Enter a family name of up to 60 characters.'); return; }
        await ApiClient.json(`/families/${id}`, accessToken, 'PATCH', {nameEnglish:name.trim()});
      } else if (kind === 'remove') {
        await ApiClient.json(`/families/${id}/picture`, accessToken, 'DELETE');
        setPicture(null); setFile(null);
      } else if (file) {
        const dataBase64 = await new Promise<string>((resolve,reject) => {
          const reader = new FileReader(); reader.onload = () => resolve(String(reader.result).split(',')[1]); reader.onerror = reject; reader.readAsDataURL(file);
        });
        const result = await ApiClient.json<{url:string}>(`/families/${id}/picture`, accessToken, 'POST', {mimeType:file.type,dataBase64});
        const response = await apiFetch(new URL(result.url, API).href, {headers:{Authorization:`Bearer ${accessToken}`},cache:'no-store'});
        if (response.ok) { const url = URL.createObjectURL(await response.blob()); setPicture(old => { if (old) URL.revokeObjectURL(old); return url; }); }
        else { setPicture(null); setMessage('Picture saved. The preview is still being prepared. Reload to try again.'); }
        setFile(null);
      }
      setMessage(current => current || 'Saved.');
    } catch { setMessage('That could not be saved. Check your access and try again.'); }
    finally { setBusy(false); }
  }
  return <main className="mx-auto max-w-xl space-y-5 p-6">
    <h1 className="text-xl font-semibold">Family settings</h1>
    <form onSubmit={event => { event.preventDefault(); void save('name'); }} className="space-y-3">
      <label className="block">Family name<input className="block w-full rounded border p-2" value={name} maxLength={60} onChange={event => setName(event.target.value)} /></label>
      <button disabled={busy} type="submit">Save name</button>
    </form>
    <section className="space-y-3" aria-label="Family picture">
      {preview || picture ? <img src={preview || picture || ''} alt="Family picture preview" className="h-32 w-32 rounded object-cover" /> : <div aria-label="Family picture placeholder">{name.slice(0,1) || 'F'}</div>}
      <label className="block">Choose family picture<input type="file" accept="image/jpeg,image/png,image/webp" disabled={busy} onChange={event => {
        const next = event.target.files?.[0];
        if (!next) return;
        if (!['image/jpeg','image/png','image/webp'].includes(next.type) || !next.size || next.size > 10 * 1024 * 1024) { setFile(null); setMessage('Choose a JPEG, PNG or WebP picture of up to 10 MiB.'); event.target.value = ''; return; }
        setMessage(''); setFile(next);
      }} /></label>
      <button disabled={busy || !file} onClick={() => void save('picture')}>{picture ? 'Replace picture' : 'Set picture'}</button>
      <button disabled={busy || !picture} onClick={() => void save('remove')} className="ml-4">Remove picture</button>
    </section>
    <p role="status">{message}</p>
  </main>;
}
