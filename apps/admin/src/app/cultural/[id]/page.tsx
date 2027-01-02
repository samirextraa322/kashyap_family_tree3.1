'use client';

import { familyStorageKey, navigateInFamily } from '../../../lib/session';

import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import type { PersonSearchItemDto } from '@kashyap/contracts';
import { useAuth } from '../../../context/auth-context';
import { ApiClient } from '../../../lib/api-client';
import { useAsk } from '../../../components/confirm';
import { PersonPicker } from '../../../components/PersonPicker';
import {
  Alert, Button, Card, CardContent, ErrorState, Field, FilePicker, Input, PageContainer, PageHeader, Select, Skeleton, Textarea,
} from '../../../components/ui';
import { CATEGORY_LABELS, categoryLabel, FAMILY_TOPICS, familyAudience, NEEDS_RELIED_ON, WRITER_ROLES } from '../stories';
import { PhonePreview, type PreviewStory } from '../preview';
import { plainError } from '../../../lib/plain-error';

interface Revision {
  revision: number;
  state: string;
  title_nepali: string;
  title_english: string | null;
  content_nepali: string;
  content_english: string | null;
  category: string;
  keywords: string[];
  provenance: string;
  told_by: string | null;
  relied_on: string | null;
  picture_asset_id: string | null;
  picture_description: string | null;
  picture_credit: string | null;
}
interface Detail {
  id: string;
  family: { topic: string; branch: string | null; gotra: string | null } | null;
  version: number;
  publishedRevision: number | null;
  revision: Revision;
  sentBackNote: string | null;
  chosenChecker: string | null;
  can: { edit: boolean; send: boolean; approve: boolean; sendBack: boolean; takeDown: boolean; chooseChecker: boolean };
  cannotApproveReason: string | null;
}
type Form = PreviewStory & { pictureAssetId: string };

const EMPTY: Form = {
  titleNepali: '', titleEnglish: '', contentNepali: '', contentEnglish: '', category: '', provenance: '', toldBy: '',
  pictureAssetId: '', pictureDescription: '', pictureCredit: '',
};
const MAX_PICTURE_BYTES = 5 * 1024 * 1024;

function toForm(r: Revision): Form {
  return {
    titleNepali: r.title_nepali,
    titleEnglish: r.title_english ?? '',
    contentNepali: r.content_nepali,
    contentEnglish: r.content_english ?? '',
    category: CATEGORY_LABELS[r.category] ? r.category : '',
    provenance: r.provenance,
    toldBy: r.told_by ?? '',
    pictureAssetId: r.picture_asset_id ?? '',
    pictureDescription: r.picture_description ?? '',
    pictureCredit: r.picture_credit ?? '',
  };
}

// The unsaved draft lives only in this browser tab, and only until it is saved.
const storage = {
  read(key: string): { version: number; form: Form } | null {
    try {
      return JSON.parse(window.sessionStorage.getItem(key) ?? 'null');
    } catch {
      return null;
    }
  },
  write(key: string, value: { version: number; form: Form }) {
    try {
      window.sessionStorage.setItem(key, JSON.stringify(value));
    } catch {
      /* A full or blocked store only loses the safety copy. */
    }
  },
  clear(key: string) {
    try {
      window.sessionStorage.removeItem(key);
    } catch {
      /* nothing to clear */
    }
  },
};

const readBase64 = (file: File) =>
  new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(',')[1] ?? '');
    reader.onerror = () => reject(new Error('The picture file could not be read'));
    reader.readAsDataURL(file);
  });

export default function StoryEditorPage() {
  const params = useParams<{ id: string }>();
  const id = params.id === 'new' ? null : params.id;
  const router = useRouter();
  const ask = useAsk();
  const { accessToken, user, isLoading } = useAuth();
  const writer = ((user?.roles ?? []) as string[]).some((r) => WRITER_ROLES.includes(r));
  const draftKey = familyStorageKey(`culture-draft:${user?.id ?? ''}:${id ?? 'new'}`);

  const [detail, setDetail] = useState<Detail | null>(null);
  const [form, setForm] = useState<Form>(EMPTY);
  const [saved, setSaved] = useState<Form>(EMPTY);
  const [restored, setRestored] = useState(false);
  const [file, setFile] = useState<{ file: File; url: string; uploadId: string } | null>(null);
  const [savedPicture, setSavedPicture] = useState<string | null>(null);
  const [preparing, setPreparing] = useState(false);
  const [reliedOn, setReliedOn] = useState('');
  const [checker, setChecker] = useState<PersonSearchItemDto | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const loaded = useRef('');
  /** What has been written on the server by the action under way: a failed read after it does not undo it. */
  const wrote = useRef('');

  const load = useCallback(async () => {
    if (!accessToken || !user) return;
    const next = id ? await ApiClient.cultural<Detail>(`/documents/${id}`, accessToken) : null;
    const server = next ? toForm(next.revision) : EMPTY;
    const kept = storage.read(draftKey);
    const usable = kept && kept.version === (next?.version ?? 0) && (!next || next.can.edit);
    if (kept && !usable) storage.clear(draftKey);
    setDetail(next);
    setSaved(server);
    setForm(usable ? kept.form : server);
    setRestored(!!usable);
    setFile(null);
  }, [accessToken, user, id, draftKey]);

  // A renewed sign-in token must not reload over what is being typed.
  useEffect(() => {
    const key = `${user?.id ?? ''}:${id ?? 'new'}`;
    if (!accessToken || !user || loaded.current === key) return;
    loaded.current = key;
    load().catch((e: unknown) => setError(plainError(e)));
  }, [accessToken, user, id, load]);

  const editable = id ? !!detail?.can.edit : writer;
  const dirty = !!file || JSON.stringify(form) !== JSON.stringify(saved);

  const update = (change: Partial<Form>) => {
    const next = { ...form, ...change };
    setForm(next);
    setMessage('');
    // Typing back to what is saved leaves nothing unsaved to keep.
    if (JSON.stringify(next) === JSON.stringify(saved)) storage.clear(draftKey);
    else storage.write(draftKey, { version: detail?.version ?? 0, form: next });
  };

  // The saved picture, fetched with the sign-in; it takes a few seconds to prepare after upload.
  const pictureKey = detail && form.pictureAssetId && form.pictureAssetId === detail.revision.picture_asset_id ? detail.revision.picture_asset_id : null;
  useEffect(() => {
    setSavedPicture(null);
    setPreparing(false);
    if (!pictureKey || !accessToken || !id) return;
    let current = true;
    let url = '';
    let timer: ReturnType<typeof setTimeout>;
    let tries = 0;
    const fetchPicture = () => {
      ApiClient.culturalPicture(id, accessToken)
        .then((blob) => {
          if (!current) return;
          if (!blob) {
            setPreparing(true);
            if (++tries < 10) timer = setTimeout(fetchPicture, 3000);
            return;
          }
          url = URL.createObjectURL(blob);
          setSavedPicture(url);
          setPreparing(false);
        })
        .catch(() => {});
    };
    fetchPicture();
    return () => {
      current = false;
      clearTimeout(timer);
      if (url) URL.revokeObjectURL(url);
    };
  }, [pictureKey, accessToken, id]);

  useEffect(() => () => {
    if (file) URL.revokeObjectURL(file.url);
  }, [file]);

  async function run(work: (token: string) => Promise<void>) {
    if (!accessToken) return;
    setBusy(true);
    setError('');
    setMessage('');
    wrote.current = '';
    try {
      await work(accessToken);
    } catch (e) {
      if (wrote.current) setMessage(`${wrote.current} The page could not be read again. Reload it before you go on.`);
      else setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const missing = () => {
    if (!form.titleNepali.trim()) return 'Write the title in Nepali';
    if (!form.contentNepali.trim()) return 'Write the story in Nepali';
    if (!form.category) return 'Choose a category';
    if (!form.provenance.trim()) return 'Write where this comes from (source)';
    if ((file || form.pictureAssetId) && !form.pictureDescription.trim()) return 'Describe the picture in a few words';
    if ((file || form.pictureAssetId) && !form.pictureCredit.trim()) return 'Write who took the picture, or who gave permission';
    return '';
  };

  /** Saves what is on the page and returns where the story now stands. */
  async function save(token: string): Promise<{ id: string; version: number }> {
    let pictureAssetId = form.pictureAssetId;
    if (file) {
      const uploaded = await ApiClient.cultural<{ assetId: string }>('/pictures', token, 'POST', {
        clientUploadId: file.uploadId,
        mimeType: file.file.type,
        dataBase64: await readBase64(file.file),
      });
      pictureAssetId = uploaded.assetId;
    }
    const body = {
      titleNepali: form.titleNepali,
      titleEnglish: form.titleEnglish,
      contentNepali: form.contentNepali,
      contentEnglish: form.contentEnglish,
      category: form.category,
      keywords: detail?.revision.keywords ?? [],
      provenance: form.provenance,
      toldBy: form.toldBy,
      ...(pictureAssetId
        ? { pictureAssetId, pictureDescription: form.pictureDescription, pictureCredit: form.pictureCredit }
        : {}),
      ...(detail ? { version: detail.version } : {}),
    };
    const result = await ApiClient.cultural<{ id: string; version: number }>(
      detail ? `/documents/${detail.id}/revisions` : '/documents', token, 'POST', body,
    );
    storage.clear(draftKey);
    wrote.current = 'Saved.';
    const kept = { ...form, pictureAssetId };
    setForm(kept);
    setSaved(kept);
    setFile(null);
    setRestored(false);
    setDetail((now) => now && { ...now, version: result.version });
    return result;
  }

  async function reload(storyId: string) {
    if (!id) navigateInFamily(`/cultural/${storyId}`, router.replace);
    else await load();
  }

  const saveDraft = () => {
    const problem = missing();
    if (problem) return setError(problem);
    void run(async (token) => {
      const result = await save(token);
      await reload(result.id);
      setMessage('Saved. Nobody else sees it in the app until it is checked.');
    });
  };

  const sendForCheck = () => {
    const problem = missing();
    if (problem) return setError(problem);
    void run(async (token) => {
      let story = detail ? { id: detail.id, version: detail.version } : null;
      let revision = detail?.revision.revision ?? 1;
      if (!story || dirty || detail?.revision.state !== 'DRAFT') {
        story = await save(token);
        wrote.current = 'Saved, but not sent for check.';
        const now = await ApiClient.cultural<Detail>(`/documents/${story.id}`, token);
        revision = now.revision.revision;
        story = { id: now.id, version: now.version };
      }
      try {
        await ApiClient.cultural(`/documents/${story.id}/transition`, token, 'POST', { version: story.version, revision, action: 'SUBMIT' });
      } catch (e) {
        // The text is saved by now, even though sending failed.
        wrote.current = '';
        await reload(story.id).catch(() => {});
        throw e;
      }
      wrote.current = 'Sent for check.';
      await reload(story.id);
    });
  };

  const move = (action: 'APPROVE' | 'RETURN' | 'ARCHIVE', extra: Record<string, string> = {}) =>
    void run(async (token) => {
      if (!detail) return;
      await ApiClient.cultural(`/documents/${detail.id}/transition`, token, 'POST', {
        version: detail.version,
        revision: action === 'ARCHIVE' ? detail.publishedRevision : detail.revision.revision,
        action,
        ...extra,
      });
      wrote.current = action === 'APPROVE' ? 'Published. Family members can read it now.' : action === 'RETURN' ? 'Sent back to the writer.' : 'Taken down. It is no longer in the app.';
      await load();
      setMessage(wrote.current);
    });

  const family = detail?.family ?? null;
  const approve = async () => {
    if (!detail) return;
    if (NEEDS_RELIED_ON.includes(detail.revision.category) && !reliedOn.trim()) {
      return setError('For a festival or ceremony, write what you relied on to check it');
    }
    const yes = await ask({ title: 'Approve and publish?', message: family ? `${familyAudience(family.gotra, family.branch)}. Only these people will read it.` : 'Family members will be able to read this story.', confirmLabel: 'Publish now' });
    if (yes !== null) move('APPROVE', reliedOn.trim() ? { reliedOn } : {});
  };
  const sendBack = async () => {
    const note = await ask({ title: 'Send back to the writer', confirmLabel: 'Send back', reason: { label: 'What should change?', minLength: 3 } });
    if (note !== null) move('RETURN', { reason: note });
  };
  const takeDown = async () => {
    const yes = await ask({ title: 'Take this story down?', message: 'It disappears from the app. The text is kept here.', confirmLabel: 'Take down', danger: true });
    if (yes !== null) move('ARCHIVE');
  };
  const chooseChecker = () =>
    void run(async (token) => {
      if (!detail || !checker) return;
      await ApiClient.cultural(`/documents/${detail.id}/approver`, token, 'POST', { version: detail.version, approverPersonId: checker.id });
      setChecker(null);
      wrote.current = 'They can now check this story from this portal.';
      await load();
      setMessage(wrote.current);
    });

  const pickFile = (picked: File | undefined) => {
    if (!picked) return;
    if (!['image/png', 'image/jpeg', 'image/webp'].includes(picked.type) || picked.size > MAX_PICTURE_BYTES) {
      return setError('Choose a PNG, JPEG or WebP picture up to 5 MB');
    }
    setError('');
    setFile({ file: picked, url: URL.createObjectURL(picked), uploadId: crypto.randomUUID() });
  };

  if (isLoading || (!!accessToken && !!id && !detail && !error)) {
    return (
      <PageContainer aria-label="Loading story">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-64 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login?next=/cultural" className="font-medium underline">Sign in to view culture stories.</Link>
        </Alert>
      </PageContainer>
    );
  }
  if (id && !detail) {
    return (
      <PageContainer width="reading">
        <ErrorState title="Could not open this story" message={error} onRetry={() => { setError(''); load().catch((e: unknown) => setError(plainError(e))); }} />
        <Link href="/cultural" className="inline-flex min-h-[44px] items-center text-sm font-medium underline sm:min-h-0">Back to all stories</Link>
      </PageContainer>
    );
  }

  const state = detail?.revision.state;
  const waiting = state === 'REVIEW' || state === 'APPROVED';
  const status = !detail ? 'Not saved yet'
    : waiting ? 'Waiting for check'
    : state === 'PUBLISHED' || state === 'FAMILY_PUBLISHED' ? 'Published'
    : state === 'DRAFT' ? (detail.publishedRevision ? 'Draft. An earlier version stays published until this one is checked.' : 'Draft')
    : 'Taken down';

  const text = (key: keyof Form, label: string, max: number, options: { required?: boolean; rows?: number; nepali?: boolean; hint?: string } = {}) => (
    <Field label={label} htmlFor={`story-${key}`} required={options.required} hint={options.hint}>
      {options.rows ? (
        <Textarea id={`story-${key}`} lang={options.nepali ? 'ne' : undefined} rows={options.rows} maxLength={max} disabled={!editable} value={form[key]} onChange={(e) => update({ [key]: e.target.value })} />
      ) : (
        <Input id={`story-${key}`} lang={options.nepali ? 'ne' : undefined} maxLength={max} disabled={!editable} value={form[key]} onChange={(e) => update({ [key]: e.target.value })} />
      )}
    </Field>
  );
  const pictureUrl = file?.url ?? savedPicture;
  const hasPicture = !!file || !!form.pictureAssetId;

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Culture stories"
        title={family ? FAMILY_TOPICS[family.topic] ?? 'Family text' : id ? 'Story' : 'New story'}
        description={status}
        actions={<Link href="/cultural" className="inline-flex min-h-[44px] items-center text-sm font-medium underline sm:min-h-[34px]">Back to all stories</Link>}
      />

      {detail?.sentBackNote && <Alert variant="warning">Sent back: {detail.sentBackNote}</Alert>}
      {waiting && detail?.cannotApproveReason && <Alert variant="info">{detail.cannotApproveReason}</Alert>}
      {restored && (
        <Alert variant="info">
          This is your unsaved text from this browser tab.{' '}
          <button type="button" className="inline-flex min-h-[44px] items-center font-medium underline sm:min-h-0" onClick={() => { storage.clear(draftKey); setForm(saved); setRestored(false); }}>
            Throw it away
          </button>
        </Alert>
      )}

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_320px]">
        <form aria-label="Story" className="min-w-0 space-y-4" onSubmit={(e) => e.preventDefault()}>
          {!id && !writer && <Alert variant="info">Only an admin or a culture historian can write stories.</Alert>}
          {family ? (
            <Card>
              <CardContent className="space-y-3">
                <p className="text-sm font-medium text-slate-900">{familyAudience(family.gotra, family.branch)}</p>
                <p className="whitespace-pre-wrap break-words text-base text-slate-900">{form.contentNepali}</p>
                <p className="text-sm text-slate-600">{form.toldBy ? `Told by: ${form.toldBy}` : 'The writer did not say who told this.'}</p>
                <p className="text-sm text-slate-600">
                  A family member wrote this in the app. Only they can change the words. Send it back with a note if something should change.
                </p>
              </CardContent>
            </Card>
          ) : (
          <>
          {text('titleNepali', 'Title in Nepali', 255, { required: true, nepali: true })}
          {text('titleEnglish', 'Title in English', 255, { hint: 'Optional' })}
          {text('contentNepali', 'Story in Nepali', 50000, { required: true, rows: 8, nepali: true })}
          {text('contentEnglish', 'Story in English', 50000, { rows: 6, hint: 'Optional' })}
          <Field label="Category" htmlFor="story-category" required>
            <Select id="story-category" disabled={!editable} value={form.category} onChange={(e) => update({ category: e.target.value })}>
              <option value="">{detail && !CATEGORY_LABELS[detail.revision.category] ? categoryLabel(detail.revision.category) : 'Choose one'}</option>
              {Object.entries(CATEGORY_LABELS).map(([value, label]) => (
                <option key={value} value={value}>{label.en}</option>
              ))}
            </Select>
          </Field>
          {text('provenance', 'Source', 4000, { required: true, rows: 3, hint: 'Where does this come from? A person, a book, a family record.' })}
          {text('toldBy', 'Told by', 200, { hint: 'Optional. Shown to readers.' })}

          <fieldset className="space-y-3 rounded-lg border border-slate-200 p-3">
            <legend className="px-1 text-sm font-semibold text-slate-900">Picture (optional)</legend>
            {editable && (
              <FilePicker
                key={file?.uploadId ?? 'none'}
                id="story-picture"
                ariaLabel="Picture file"
                accept="image/png,image/jpeg,image/webp"
                label={hasPicture ? 'Change picture' : 'Choose picture'}
                helperText="PNG, JPEG or WebP, up to 5 MB"
                fileName={file?.file.name ?? (form.pictureAssetId ? 'Picture added' : '')}
                fileSize={file?.file.size}
                onChange={(e) => pickFile(e.target.files?.[0])}
                onClear={hasPicture ? () => { setFile(null); update({ pictureAssetId: '', pictureDescription: '', pictureCredit: '' }); } : undefined}
              />
            )}
            {!editable && !hasPicture && <p className="text-sm text-slate-600">No picture.</p>}
            {preparing && <p role="status" className="text-xs text-slate-600">The picture is being prepared. It will show in the preview shortly.</p>}
            {hasPicture && (
              <>
                {text('pictureDescription', 'What is in the picture', 300, { required: true })}
                {text('pictureCredit', 'Who took it, or permission', 300, { required: true })}
              </>
            )}
          </fieldset>
          </>
          )}

          {error && <Alert variant="error">{error}</Alert>}
          {message && <Alert variant="success">{message}</Alert>}

          {editable && (
            <div className="flex flex-wrap gap-2">
              <Button disabled={busy || (!!detail && !dirty)} onClick={saveDraft}>Save draft</Button>
              <Button variant="primary" disabled={busy || (!!detail && !dirty && !detail.can.send)} onClick={sendForCheck}>Send for check</Button>
            </div>
          )}

          {detail && waiting && (
            <Card>
              <CardContent className="space-y-3">
                <h2 className="text-sm font-semibold text-slate-900">{family ? 'Check this text' : 'Check this story'}</h2>
                {family && (
                  <ul className="list-disc space-y-1 pl-5 text-sm text-slate-700">
                    <li>It is about this family’s own heritage, and somebody told it or knows it.</li>
                    <li>It has no rule about who may marry whom, and nothing about ritual impurity.</li>
                    <li>It does not put one caste or family above another.</li>
                    <li>It has no phone number, address or private matter of a living person.</li>
                  </ul>
                )}
                {detail.chosenChecker && <p className="text-sm text-slate-700">Chosen to check: {detail.chosenChecker}</p>}
                {detail.can.approve && (
                  <Field
                    label="What you relied on"
                    htmlFor="story-relied-on"
                    required={NEEDS_RELIED_ON.includes(detail.revision.category)}
                    hint={NEEDS_RELIED_ON.includes(detail.revision.category) ? 'Needed for a festival or ceremony' : 'Optional'}
                  >
                    <Textarea id="story-relied-on" maxLength={2000} rows={3} value={reliedOn} onChange={(e) => setReliedOn(e.target.value)} />
                  </Field>
                )}
                <div className="flex flex-wrap gap-2">
                  <Button variant="primary" disabled={busy || !detail.can.approve} onClick={() => void approve()}>Approve and publish</Button>
                  <Button disabled={busy || !detail.can.sendBack} onClick={() => void sendBack()}>Send back</Button>
                </div>
              </CardContent>
            </Card>
          )}

          {detail?.can.chooseChecker && (
            <Card>
              <CardContent className="space-y-3">
                <h2 className="text-sm font-semibold text-slate-900">Ask someone else to check (optional)</h2>
                <p className="text-sm text-slate-600">
                  Admins and culture historians can already check it.{detail.chosenChecker ? ` Chosen now: ${detail.chosenChecker}.` : ''}
                </p>
                <PersonPicker id="story-checker" label="Family member" token={accessToken} value={checker} onChange={setChecker} />
                {checker && <Button size="sm" disabled={busy} onClick={chooseChecker}>Ask this person</Button>}
              </CardContent>
            </Card>
          )}

          {detail?.revision.state === 'PUBLISHED' && detail.revision.relied_on && (
            <p className="text-sm text-slate-600">The checker relied on: {detail.revision.relied_on}</p>
          )}
          {detail?.can.takeDown && (
            <Button variant="danger" size="sm" disabled={busy} onClick={() => void takeDown()}>Take down</Button>
          )}
        </form>

        {!family && <PhonePreview story={form} pictureUrl={pictureUrl} />}
      </div>
    </PageContainer>
  );
}
