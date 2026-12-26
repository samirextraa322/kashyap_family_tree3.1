'use client';

import React, { useEffect, useRef, useState } from 'react';
import { User } from 'lucide-react';
import { ApiClient } from '../lib/api-client';
import { Alert, Button, Card, CardContent, CardHeader, CardTitle, Field, FilePicker, Input } from './ui';

type Crop = { left: number; top: number; width: number; height: number };
const full: Crop = { left: 0, top: 0, width: 10000, height: 10000 };

export function ProfilePhoto({
  token,
  owner,
  initialAsset,
}: {
  token: string;
  owner: string;
  initialAsset?: string;
}) {
  const [asset, setAsset] = useState(initialAsset);
  const [selected, setSelected] = useState<{
    mimeType: string;
    dataBase64: string;
    image: HTMLImageElement;
  } | null>(null);
  const [crop, setCrop] = useState<Crop>(full);
  const [status, setStatus] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [imageUrl, setImageUrl] = useState('');
  const [revision, setRevision] = useState(0);
  const current = useRef(owner);
  const selection = useRef(0);
  const canvas = useRef<HTMLCanvasElement>(null);
  current.current = owner;

  useEffect(() => {
    setAsset(initialAsset);
    setSelected(null);
    setCrop(full);
    setStatus('');
    setError('');
    setBusy(false);
    selection.current++;
  }, [owner, initialAsset]);

  useEffect(() => {
    current.current = owner;
    return () => {
      current.current = '';
      selection.current++;
    };
  }, [owner]);

  useEffect(() => {
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let url = '';
    setImageUrl('');
    if (!asset || !token) return;
    const mine = owner;
    async function check() {
      try {
        const result = await ApiClient.profilePhoto(`/media/${asset}/processing`, token);
        if (cancelled || current.current !== mine) return;
        setStatus(result.status);
        if (result.status === 'READY') {
          const blob = await ApiClient.profileImage(asset!, token);
          if (cancelled || current.current !== mine) return;
          url = URL.createObjectURL(blob);
          setImageUrl(url);
        } else if (result.status === 'PENDING') {
          timer = setTimeout(check, 3000);
        }
      } catch {
        if (!cancelled) setError('Photo unavailable; retry.');
      }
    }
    void check();
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
      if (url) URL.revokeObjectURL(url);
    };
  }, [asset, token, owner, revision]);

  useEffect(() => {
    const context = canvas.current?.getContext('2d');
    if (!selected || !context || !canvas.current) return;
    const image = selected.image;
    const w = Math.max(1, Math.floor((image.naturalWidth * crop.width) / 10000));
    const h = Math.max(1, Math.floor((image.naturalHeight * crop.height) / 10000));
    const scale = Math.min(256 / w, 256 / h, 1);
    canvas.current.width = Math.max(1, Math.round(w * scale));
    canvas.current.height = Math.max(1, Math.round(h * scale));
    context.drawImage(
      image,
      Math.floor((image.naturalWidth * crop.left) / 10000),
      Math.floor((image.naturalHeight * crop.top) / 10000),
      w,
      h,
      0,
      0,
      canvas.current.width,
      canvas.current.height,
    );
  }, [selected, crop]);

  async function choose(file?: File) {
    const sequence = ++selection.current;
    const mine = owner;
    setError('');
    setSelected(null);
    if (!file) return;
    if (
      !['image/jpeg', 'image/png', 'image/webp'].includes(file.type) ||
      file.size > 10 * 1024 * 1024
    ) {
      setError('Choose JPEG, PNG or WebP up to 10 MB');
      return;
    }
    setBusy(true);
    try {
      const data = await new Promise<string>((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result));
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const image = await new Promise<HTMLImageElement>((resolve, reject) => {
        const value = new Image();
        value.onload = () => resolve(value);
        value.onerror = reject;
        value.src = data;
      });
      if (current.current !== mine || sequence !== selection.current) return;
      if (
        image.naturalWidth > 8192 ||
        image.naturalHeight > 8192 ||
        image.naturalWidth * image.naturalHeight > 20000000
      ) {
        throw new Error('Image dimensions exceed the limit');
      }
      setSelected({ mimeType: file.type, dataBase64: data.split(',')[1], image });
      setCrop(full);
    } catch (e: unknown) {
      if (current.current === mine && sequence === selection.current) {
        setError(e instanceof Error ? e.message : 'Invalid image');
      }
    } finally {
      if (current.current === mine && sequence === selection.current) setBusy(false);
    }
  }

  async function upload() {
    if (!selected || busy) return;
    const mine = owner;
    setBusy(true);
    setError('');
    try {
      const result = await ApiClient.profilePhoto('/photo', token, 'POST', {
        mimeType: selected.mimeType,
        dataBase64: selected.dataBase64,
        crop,
      });
      if (current.current !== mine) return;
      setAsset(result.assetId);
      setSelected(null);
      setStatus('PENDING');
    } catch (e: unknown) {
      if (current.current === mine) setError(e instanceof Error ? e.message : 'Upload failed');
    } finally {
      if (current.current === mine) setBusy(false);
    }
  }

  async function remove() {
    const mine = owner;
    setBusy(true);
    try {
      const result = await ApiClient.profilePhoto('/photo', token, 'DELETE');
      if (current.current !== mine) return;
      setAsset(undefined);
      setStatus(result.retainedForEvidence ? 'Retained as evidence' : '');
    } catch (e: unknown) {
      if (current.current === mine) setError(e instanceof Error ? e.message : 'Removal failed');
    } finally {
      if (current.current === mine) setBusy(false);
    }
  }

  async function retry() {
    if (!asset) return;
    try {
      await ApiClient.profilePhoto(`/media/${asset}/retry`, token, 'POST');
      if (current.current === owner) {
        setError('');
        setStatus('PENDING');
        setRevision((value) => value + 1);
      }
    } catch (e: unknown) {
      if (current.current === owner) setError(e instanceof Error ? e.message : 'Retry failed');
    }
  }

  const statusText =
    status === 'PENDING'
      ? 'Processing photo'
      : status === 'FAILED'
      ? 'Processing failed'
      : status === 'READY'
      ? 'Photo ready'
      : status;

  return (
    <Card>
      <CardHeader>
        <CardTitle>Profile photo</CardTitle>
      </CardHeader>
      <CardContent>
        <section className="space-y-4" aria-label="Profile photo">
          {imageUrl ? (
            <img
              src={imageUrl}
              alt="My profile photo"
              className="h-24 w-24 rounded-full object-cover ring-2 ring-slate-200"
            />
          ) : (
            <div
              className="flex h-24 w-24 items-center justify-center rounded-full bg-slate-100 text-slate-500"
              aria-label="Photo placeholder"
            >
              <User className="h-10 w-10" aria-hidden="true" />
            </div>
          )}

          {statusText && (
            <p className="text-sm text-slate-700" role="status">
              {statusText}
            </p>
          )}
          {error && <Alert variant="error">{error}</Alert>}

          <FilePicker
            id="profile-photo-input"
            ariaLabel="Choose profile photo"
            accept="image/jpeg,image/png,image/webp"
            disabled={busy}
            label="Choose photo"
            helperText="JPEG, PNG, or WebP up to 10 MB"
            onChange={(e) => void choose(e.target.files?.[0])}
            onClear={() => {
              setSelected(null);
              selection.current++;
            }}
          />

          {selected && (
            <div className="space-y-3 rounded-lg border border-slate-200 bg-slate-50 p-4">
              <canvas ref={canvas} aria-label="Photo crop preview" className="rounded border bg-white" />
              <p className="text-xs text-slate-600">Select crop area in percent</p>
              <div className="grid grid-cols-2 gap-3 sm:flex sm:flex-wrap">
                {(['left', 'top', 'width', 'height'] as const).map((field) => (
                  <Field
                    key={field}
                    htmlFor={`crop-${field}`}
                    label={
                      { left: 'Left', top: 'Top', width: 'Width', height: 'Height' }[field]
                    }
                  >
                    <Input
                      id={`crop-${field}`}
                      aria-label={`Crop ${field} percent`}
                      type="number"
                      step="1"
                      min={field === 'width' || field === 'height' ? 1 : 0}
                      max="100"
                      value={crop[field] / 100}
                      disabled={busy}
                      onChange={(e) => {
                        const value = Math.round(Number(e.target.value) * 100);
                        if (!Number.isFinite(value)) return;
                        setCrop((previous) => {
                          const next = {
                            ...previous,
                            [field]: Math.max(
                              field === 'width' || field === 'height' ? 100 : 0,
                              Math.min(10000, value),
                            ),
                          };
                          next.width = Math.min(next.width, 10000 - next.left);
                          next.height = Math.min(next.height, 10000 - next.top);
                          return next;
                        });
                      }}
                      className="w-full sm:w-20"
                    />
                  </Field>
                ))}
              </div>
              <div className="flex flex-wrap gap-2">
                <Button
                  size="sm"
                  variant="primary"
                  disabled={busy || crop.width < 1 || crop.height < 1}
                  onClick={() => void upload()}
                >
                  Save cropped photo
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy}
                  onClick={() => {
                    setSelected(null);
                    selection.current++;
                  }}
                >
                  Cancel
                </Button>
              </div>
            </div>
          )}

          <div className="flex flex-wrap gap-2">
            {(status === 'FAILED' || status === 'NOT_SCHEDULED' || (error && asset)) && (
              <Button size="sm" variant="outline" onClick={() => void retry()} disabled={busy}>
                Retry processing
              </Button>
            )}
            {asset && (
              <Button size="sm" variant="danger" onClick={() => void remove()} disabled={busy}>
                Remove photo
              </Button>
            )}
          </div>
        </section>
      </CardContent>
    </Card>
  );
}
