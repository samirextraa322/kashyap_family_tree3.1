'use client';

import React, { useEffect, useState } from 'react';
import { useAuth } from '../../context/auth-context';
import { useAsk } from '../../components/confirm';
import { ApiClient } from '../../lib/api-client';
import { apiFetch } from '../../lib/session';
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  FilePicker,
  Input,
  PageContainer,
  PageHeader,
} from '../../components/ui';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

export default function FamilySettings() {
  const { accessToken, familyAdmin, familyAccess } = useAuth();
  const ask = useAsk();
  const [name, setName] = useState('');
  const [picture, setPicture] = useState<string | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [isError, setIsError] = useState(false);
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
    }).catch(() => {
      if (!controller.signal.aborted) {
        setIsError(true);
        setMessage('The family picture is unavailable. Please try again.');
      }
    });
    return () => { controller.abort(); if (objectUrl) URL.revokeObjectURL(objectUrl); };
  }, [id, accessToken]);
  useEffect(() => {
    if (!file) { setPreview(null); return; }
    const url = URL.createObjectURL(file); setPreview(url);
    return () => URL.revokeObjectURL(url);
  }, [file]);

  if (!id) {
    return (
      <PageContainer width="reading">
        <PageHeader eyebrow="Family records" title="Family settings" />
        <Alert variant="info">Only this family’s owner or admins can change its settings.</Alert>
      </PageContainer>
    );
  }

  async function save(kind: 'name' | 'picture' | 'remove') {
    if (!accessToken || busy) return;
    if (kind === 'remove') {
      const answer = await ask({
        title: 'Remove the family picture?',
        message: 'The current picture will be removed from this family. You can upload another picture later.',
        confirmLabel: 'Yes, remove',
        danger: true,
      });
      if (answer === null) return;
    }
    setBusy(true); setMessage(''); setIsError(false);
    try {
      if (kind === 'name') {
        if (!name.trim() || name.trim().length > 60) {
          setIsError(true);
          setMessage('Enter a family name of up to 60 characters.');
          return;
        }
        await ApiClient.json(`/families/${id}`, accessToken, 'PATCH', {nameEnglish:name.trim()});
      } else if (kind === 'remove') {
        await ApiClient.json(`/families/${id}/picture`, accessToken, 'DELETE');
        setPicture(null); setFile(null);
      } else if (file) {
        const dataBase64 = await new Promise<string>((resolve,reject) => {
          const reader = new FileReader(); reader.onload = () => resolve(String(reader.result).split(',')[1]); reader.onerror = reject; reader.readAsDataURL(file);
        });
        const result = await ApiClient.json<{url:string}>(`/families/${id}/picture`, accessToken, 'POST', {mimeType:file.type,dataBase64});
        // The picture is saved by now: failing to read its preview is not a failed save.
        const blob = await apiFetch(new URL(result.url, API).href, {headers:{Authorization:`Bearer ${accessToken}`},cache:'no-store'})
          .then(response => response.ok ? response.blob() : null).catch(() => null);
        if (blob) { const url = URL.createObjectURL(blob); setPicture(old => { if (old) URL.revokeObjectURL(old); return url; }); }
        else { setPicture(null); setMessage('Picture saved. The preview is still being prepared. Reload to try again.'); }
        setFile(null);
      }
      setMessage(current => current || 'Saved.');
    } catch {
      setIsError(true);
      setMessage('That could not be saved. Check your access and try again.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Family records"
        title="Family settings"
        description="Update this family’s name and private picture."
      />

      {message && (
        <Alert variant={isError ? 'error' : 'success'} role="status">
          {message}
        </Alert>
      )}

      <Card>
        <CardHeader>
          <CardTitle>Family name</CardTitle>
        </CardHeader>
        <CardContent>
          <form onSubmit={event => { event.preventDefault(); void save('name'); }} className="space-y-4">
            <Field label="Family name" htmlFor="family-settings-name" hint="Up to 60 characters.">
              <Input
                id="family-settings-name"
                value={name}
                maxLength={60}
                disabled={busy}
                onChange={event => setName(event.target.value)}
              />
            </Field>
            <Button variant="primary" size="sm" disabled={busy} type="submit">
              Save name
            </Button>
          </form>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Family picture</CardTitle>
        </CardHeader>
        <CardContent>
          <section className="space-y-4" aria-label="Family picture">
            <div className="flex items-center gap-4">
              {preview || picture ? (
                <img
                  src={preview || picture || ''}
                  alt="Family picture preview"
                  className="h-28 w-28 rounded-[20px] object-cover shadow-warm"
                />
              ) : (
                <div
                  aria-label="Family picture placeholder"
                  className="flex h-28 w-28 items-center justify-center rounded-[20px] bg-[#F3F0EB] text-3xl font-semibold text-[#6B5F54]"
                >
                  {name.trim().slice(0, 1) || 'F'}
                </div>
              )}
            </div>
            <FilePicker
              id="family-settings-picture"
              accept="image/jpeg,image/png,image/webp"
              disabled={busy}
              label="Choose family picture"
              helperText="JPEG, PNG, or WebP up to 10 MiB."
              fileName={file?.name}
              fileSize={file?.size}
              onChange={event => {
                const next = event.target.files?.[0];
                if (!next) return;
                if (!['image/jpeg','image/png','image/webp'].includes(next.type) || !next.size || next.size > 10 * 1024 * 1024) {
                  setFile(null);
                  setIsError(true);
                  setMessage('Choose a JPEG, PNG or WebP picture of up to 10 MiB.');
                  event.target.value = '';
                  return;
                }
                setIsError(false);
                setMessage('');
                setFile(next);
              }}
              onClear={file ? () => setFile(null) : undefined}
            />
            <div className="flex flex-wrap gap-3">
              <Button variant="primary" size="sm" disabled={busy || !file} onClick={() => void save('picture')}>
                {picture ? 'Replace picture' : 'Set picture'}
              </Button>
              <Button variant="danger" size="sm" disabled={busy || !picture} onClick={() => void save('remove')}>
                Remove picture
              </Button>
            </div>
          </section>
        </CardContent>
      </Card>
    </PageContainer>
  );
}
