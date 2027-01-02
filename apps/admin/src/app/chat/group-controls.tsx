'use client';

import { plainError } from '../../lib/plain-error';
import { useEffect, useState } from 'react';
import { chatManagement as labels } from '../../lib/chat-labels';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import { Alert, Button, Field, Input, Textarea } from '../../components/ui';
import { useAsk } from '../../components/confirm';

type Call = (path: string, method?: string, body?: unknown) => Promise<any>;

function name(person: { primaryNameNepali?: string; primaryNameEnglish?: string }) {
  return person.primaryNameNepali || person.primaryNameEnglish || 'Member';
}

export function PrivateGroupCreator({
  token,
  call,
  onCreated,
}: {
  token: string;
  call: Call;
  onCreated: (group: any) => Promise<void>;
}) {
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [query, setQuery] = useState('');
  const [people, setPeople] = useState<Array<{ id: string; primaryNameNepali?: string; primaryNameEnglish?: string }>>([]);
  const [selected, setSelected] = useState<Array<{ id: string; primaryNameNepali?: string; primaryNameEnglish?: string }>>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  async function search() {
    setBusy(true);
    setError('');
    try {
      setPeople((await ApiClient.searchPersons({ query }, token)).items);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function create() {
    setBusy(true);
    setError('');
    try {
      const group = await call('/conversations', 'POST', {
        type: 'GROUP',
        title,
        description,
        memberPersonIds: selected.map((p) => p.id),
      });
      await onCreated(group);
      setTitle('');
      setDescription('');
      setSelected([]);
      setPeople([]);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <fieldset className="space-y-2.5 border-t border-[#EDE3CF] pt-3">
      <legend className="text-sm font-semibold text-slate-900">{labels.create}</legend>
      {error && <Alert variant="error">{error}</Alert>}
      <Field label={labels.privateTitle} htmlFor="private-group-title">
        <Input
          id="private-group-title"
          value={title}
          maxLength={150}
          onChange={(e) => setTitle(e.target.value)}
        />
      </Field>
      <Field label={labels.description} htmlFor="private-group-desc">
        <Textarea
          id="private-group-desc"
          value={description}
          maxLength={1000}
          onChange={(e) => setDescription(e.target.value)}
          rows={2}
        />
      </Field>
      <Field label={labels.search} htmlFor="private-group-search">
        <Input
          id="private-group-search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
      </Field>
      <Button
        size="sm"
        variant="outline"
        disabled={busy || query.trim().length < 2}
        onClick={() => void search()}
      >
        {labels.searchButton}
      </Button>
      <div className="space-y-1">
        {people.map((p) => (
          <label key={p.id} className="flex min-h-[44px] items-center gap-2 text-sm text-slate-800 sm:min-h-0 sm:text-xs">
            <input
              type="checkbox"
              checked={selected.some((s) => s.id === p.id)}
              disabled={busy || (selected.length >= 49 && !selected.some((s) => s.id === p.id))}
              onChange={(e) =>
                setSelected(
                  e.target.checked ? [...selected, p] : selected.filter((s) => s.id !== p.id),
                )
              }
            />
            <span lang="ne" className="min-w-0 break-words">{name(p)}</span>
          </label>
        ))}
      </div>
      <p className="text-xs text-slate-600">
        {labels.selected}: {selected.map(name).join(', ')} ({selected.length}/49)
      </p>
      <Button
        size="sm"
        variant="primary"
        disabled={busy || !title.trim() || !selected.length}
        onClick={() => void create()}
      >
        {labels.create}
      </Button>
      <p className="text-xs text-slate-500">{labels.historyNote}</p>
    </fieldset>
  );
}

export function GroupManager({
  id,
  token,
  call,
  onClose,
  onChanged,
}: {
  id: string;
  token: string;
  call: Call;
  onClose: () => void;
  onChanged: (info: any) => void;
}) {
  const [info, setInfo] = useState<any>(null);
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [query, setQuery] = useState('');
  const [people, setPeople] = useState<Array<{ id: string; primaryNameNepali?: string; primaryNameEnglish?: string }>>([]);
  const [error, setError] = useState('');
  const ask = useAsk();
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let active = true;
    call(`/conversations/${id}`)
      .then((next) => {
        if (active) {
          setInfo(next);
          setTitle(next.title);
          setDescription(next.description);
        }
      })
      .catch((e) => {
        if (active) setError(plainError(e));
      });
    return () => {
      active = false;
    };
  }, [id, call]);

  /** `keepTyped` leaves the title and description boxes as the person left them. */
  async function refresh(keepTyped = false) {
    const next = await call(`/conversations/${id}`);
    setInfo(next);
    if (!keepTyped) {
      setTitle(next.title);
      setDescription(next.description);
    }
    onChanged(next);
  }

  async function action(work?: () => Promise<any>) {
    setBusy(true);
    setError('');
    let done = false;
    try {
      if (work) {
        await work();
        done = true;
      }
      await refresh();
    } catch (e) {
      setError(done ? 'Saved. The group could not be read again. Press refresh to see it.' : (e as Error).message);
      if (!done) {
        try {
          await refresh(Boolean(work));
        } catch {
          setInfo(null);
        }
      }
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
      <div
        role="dialog"
        aria-modal="true"
        aria-label={labels.info}
        className="max-h-[90vh] max-h-[90dvh] w-full max-w-2xl space-y-4 overflow-auto rounded-xl bg-white p-4 shadow-xl sm:p-6"
      >
        <h2 className="text-lg font-semibold text-slate-900">{labels.info}</h2>
        {error && <Alert variant="error">{error}</Alert>}
        <Button size="sm" variant="outline" disabled={busy} onClick={() => void action()}>
          {labels.refresh}
        </Button>
        {info && (
          <>
            <p className="text-sm text-slate-700">
              {info.title} · {formatEnumLabel(info.myRole)} · {info.memberCount} members
            </p>
            <p className="text-sm text-slate-600">{info.description}</p>
            {info.canManage && (
              <div className="space-y-3 border-t border-slate-100 pt-3">
                <Field label={labels.title} htmlFor="group-manager-title">
                  <Input
                    id="group-manager-title"
                    aria-label={labels.title}
                    value={title}
                    maxLength={150}
                    onChange={(e) => setTitle(e.target.value)}
                  />
                </Field>
                <Field label={labels.description} htmlFor="group-manager-desc">
                  <Textarea
                    id="group-manager-desc"
                    aria-label={labels.description}
                    value={description}
                    maxLength={1000}
                    onChange={(e) => setDescription(e.target.value)}
                  />
                </Field>
                <Button
                  size="sm"
                  variant="primary"
                  disabled={busy || !title.trim()}
                  onClick={() =>
                    void action(() =>
                      call(`/conversations/${id}`, 'PATCH', {
                        version: info.version,
                        title,
                        description,
                      }),
                    )
                  }
                >
                  {labels.save}
                </Button>
                <Field label={labels.search} htmlFor="group-manager-search">
                  <Input
                    id="group-manager-search"
                    value={query}
                    onChange={(e) => setQuery(e.target.value)}
                  />
                </Field>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy || query.trim().length < 2}
                  onClick={async () => {
                    setBusy(true);
                    setError('');
                    try {
                      setPeople((await ApiClient.searchPersons({ query }, token)).items);
                    } catch (e) {
                      setError((e as Error).message);
                    } finally {
                      setBusy(false);
                    }
                  }}
                >
                  {labels.searchButton}
                </Button>
                <div className="flex flex-wrap gap-2">
                  {people.map((p) => (
                    <Button
                      key={p.id}
                      size="sm"
                      variant="outline"
                      disabled={busy}
                      className="h-auto max-w-full break-words text-left"
                      onClick={() =>
                        void action(() =>
                          call(`/conversations/${id}/members`, 'POST', {
                            version: info.version,
                            personId: p.id,
                          }),
                        )
                      }
                    >
                      <span className="min-w-0 break-words">
                        {labels.add}: <span lang="ne">{name(p)}</span>
                      </span>
                    </Button>
                  ))}
                </div>
              </div>
            )}
            <ul aria-label="Group members" className="space-y-2">
              {info.members.map((m: { userId: string; name: string; role: string }) => (
                <li
                  key={m.userId}
                  data-user-id={m.userId}
                  className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-[#FAF8F5] p-3 text-sm"
                >
                  <span className="min-w-0 break-words">
                    {m.name} · {formatEnumLabel(m.role)}
                  </span>
                  <div className="flex flex-wrap gap-2">
                    {info.isOwner && m.role !== 'OWNER' && (
                      <>
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() =>
                            void action(() =>
                              call(`/conversations/${id}/members/${m.userId}`, 'PATCH', {
                                version: info.version,
                                role: m.role === 'ADMIN' ? 'MEMBER' : 'ADMIN',
                              }),
                            )
                          }
                        >
                          {m.role === 'ADMIN' ? labels.demote : labels.promote}
                        </Button>
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={async () => {
                            if ((await ask({ title: labels.transfer, confirmLabel: labels.transfer })) !== null) {
                              void action(() =>
                                call(`/conversations/${id}/owner`, 'POST', {
                                  version: info.version,
                                  userId: m.userId,
                                }),
                              );
                            }
                          }}
                        >
                          {labels.transfer}
                        </Button>
                      </>
                    )}
                    {info.canManage && m.role !== 'OWNER' && (info.isOwner || m.role === 'MEMBER') && (
                      <Button
                        size="sm"
                        variant="danger"
                        disabled={busy}
                        onClick={async () => {
                          if ((await ask({ title: labels.remove, confirmLabel: labels.remove, danger: true })) !== null) {
                            void action(() =>
                              call(`/conversations/${id}/members/${m.userId}`, 'DELETE', {
                                version: info.version,
                              }),
                            );
                          }
                        }}
                      >
                        {labels.remove}
                      </Button>
                    )}
                  </div>
                </li>
              ))}
            </ul>
            <p className="text-xs text-slate-500">{labels.historyNote}</p>
            <p className="text-xs text-slate-500">{labels.transferNote}</p>
          </>
        )}
        <Button size="sm" variant="outline" onClick={onClose}>
          {labels.close}
        </Button>
      </div>
    </div>
  );
}
