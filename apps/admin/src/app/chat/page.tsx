'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { useAuth } from '../../context/auth-context';
import { PrivateGroupCreator, GroupManager } from './group-controls';
import { chatManagement, chatReceipts, chatOutboxLabels } from '../../lib/chat-labels';
import { BrowserChatOutbox, QueuedChatMessage } from '../../lib/chat-outbox';
import { ChatReports } from './report-controls';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import { Alert, Badge, Button, Card, CardContent, Field, Input, PageHeader, Select, Skeleton, Textarea } from '../../components/ui';

interface Conversation {
  id: string;
  title: string;
  type: string;
  isParticipant: boolean;
  unreadCount: number;
}
interface Message {
  attachment?: { id: string; mimeType: string; byteSize: number; fileName: string } | null;
  id: string;
  senderUserId: string;
  content: string;
  sequence: number;
  isDeleted: boolean;
  readByUserIds: string[];
  deliveredToUserIds: string[];
}
interface BranchOption {
  id: string;
  nameNepali: string;
  nameEnglish?: string;
}

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const SOCKET_ORIGIN = process.env.NEXT_PUBLIC_SOCKET_ORIGIN || API;

export default function ChatPage() {
  const { accessToken, user, isLoading, refreshSession } = useAuth();
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [selected, setSelected] = useState<Conversation | null>(null);
  const [messages, setMessages] = useState<Message[]>([]);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [text, setText] = useState('');
  const [query, setQuery] = useState('');
  const [people, setPeople] = useState<Array<{ id: string; primaryNameNepali?: string; primaryNameEnglish?: string }>>([]);
  const [managing, setManaging] = useState(false);
  const [attachment, setAttachment] = useState<{ mimeType: string; dataBase64: string } | undefined>();
  const [attachmentName, setAttachmentName] = useState('');
  const fileInput = useRef<HTMLInputElement | null>(null);
  const composeContext = useRef('');
  composeContext.current = `${user?.id}:${selected?.id}`;
  const [readingFile, setReadingFile] = useState(false);
  useEffect(() => {
    setAttachment(undefined);
    setAttachmentName('');
    if (fileInput.current) fileInput.current.value = '';
  }, [selected?.id, user?.id]);
  const [reporting, setReporting] = useState<string | null>(null);
  const [reason, setReason] = useState('');
  const [notice, setNotice] = useState('');
  const [branches, setBranches] = useState<BranchOption[]>([]);
  const [branch, setBranch] = useState('');
  const [groupTitle, setGroupTitle] = useState('');
  const [live, setLive] = useState(false);
  const [typing, setTyping] = useState(false);
  const socket = useRef<WebSocket | null>(null);
  const lastTyping = useRef(0);
  const outbox = useRef<BrowserChatOutbox | null>(null);
  const [pending, setPending] = useState<QueuedChatMessage[]>([]);
  const refreshRef = useRef(refreshSession);
  refreshRef.current = refreshSession;

  useEffect(() => {
    setSelected(null);
    setMessages([]);
    setText('');
    setConversations([]);
    setReporting(null);
    setReason('');
    setNotice('');
    setAttachment(undefined);
    setAttachmentName('');
  }, [user?.id]);

  useEffect(() => {
    if (!user || !accessToken || isLoading) return;
    let stopped = false;
    let queue: BrowserChatOutbox;
    try {
      queue = new BrowserChatOutbox({
        owner: user.id,
        api: API,
        getToken: () => localStorage.getItem('kashyap_admin_access_token'),
        refresh: () => refreshRef.current(),
      });
      outbox.current = queue;
    } catch {
      setError(chatOutboxLabels.storage);
      return;
    }
    async function reload() {
      try {
        const rows = await queue.list();
        if (!stopped) setPending(rows);
      } catch {
        if (!stopped) setError(chatOutboxLabels.storage);
      }
    }
    async function tick() {
      try {
        await queue.pump();
        await reload();
      } catch {
        if (!stopped) setError(chatOutboxLabels.storage);
      }
    }
    const unsubscribe = queue.subscribe(() => void reload());
    const timer = setInterval(() => void tick(), 2000);
    window.addEventListener('online', tick);
    document.addEventListener('visibilitychange', tick);
    void reload();
    void tick();
    return () => {
      stopped = true;
      queue.stop();
      unsubscribe();
      clearInterval(timer);
      window.removeEventListener('online', tick);
      document.removeEventListener('visibilitychange', tick);
      if (outbox.current === queue) outbox.current = null;
      setPending([]);
    };
  }, [user?.id, accessToken, isLoading]);

  const call = useCallback(
    async (path: string, method = 'GET', body?: unknown) => {
      const response = await fetch(`${API}/chat${path}`, {
        method,
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${accessToken}` },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || 'Chat request failed');
      return data;
    },
    [accessToken],
  );

  const load = useCallback(async () => {
    if (!accessToken || isLoading) return;
    try {
      setConversations(await call('/conversations'));
    } catch (e) {
      setError((e as Error).message);
    }
  }, [call, accessToken, isLoading]);

  useEffect(() => {
    void load();
  }, [load]);

  useEffect(() => {
    ApiClient.listBranches()
      .then(setBranches)
      .catch(() => {});
  }, []);

  useEffect(() => {
    if (!selected || !accessToken || isLoading) return;
    let stopped = false;
    let timer: ReturnType<typeof setTimeout>;
    let attempt = 0;
    let latestReceived = 0;
    const acknowledgeRead = () => {
      if (
        document.visibilityState === 'visible' &&
        socket.current?.readyState === WebSocket.OPEN &&
        latestReceived > 0
      ) {
        socket.current.send(JSON.stringify({ type: 'read', sequence: latestReceived }));
      }
    };
    document.addEventListener('visibilitychange', acknowledgeRead);
    function connect() {
      const ws = new WebSocket(`${SOCKET_ORIGIN.replace(/^http/, 'ws')}/chat/socket`);
      socket.current = ws;
      ws.onopen = () => ws.send(JSON.stringify({ type: 'auth', token: accessToken }));
      ws.onmessage = (event) => {
        const data = JSON.parse(event.data);
        if (data.type === 'authenticated') {
          ws.send(JSON.stringify({ type: 'subscribe', conversationId: selected!.id }));
        }
        if (data.type === 'snapshot' && data.conversationId === selected!.id) {
          setLive(true);
          attempt = 0;
          setMessages((previous) =>
            Array.from(
              new Map([...previous, ...data.messages].map((m: Message) => [m.id, m])).values(),
            ).sort((a, b) => a.sequence - b.sequence),
          );
          setTyping(data.typingUserIds.length > 0);
          if (data.messages.length) {
            ws.send(
              JSON.stringify({
                type: 'delivered',
                messageIds: data.messages.map((m: Message) => m.id),
              }),
            );
            latestReceived = data.messages.at(-1).sequence;
            acknowledgeRead();
          }
        }
      };
      ws.onclose = (event) => {
        setLive(false);
        if (stopped) return;
        if (event.code === 4401) {
          void refreshSession();
          return;
        }
        if (event.code === 4403) {
          setError('Conversation access has ended. Refresh the list or sign in again.');
          return;
        }
        timer = setTimeout(connect, Math.min(30000, 1000 * 2 ** attempt++));
      };
      ws.onerror = () => ws.close();
    }
    connect();
    return () => {
      stopped = true;
      document.removeEventListener('visibilitychange', acknowledgeRead);
      clearTimeout(timer);
      socket.current?.close();
      socket.current = null;
    };
  }, [selected?.id, accessToken, isLoading, refreshSession]);

  async function action(work: () => Promise<void>) {
    setBusy(true);
    setError('');
    try {
      await work();
      await load();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function open(c: Conversation) {
    setReporting(null);
    setReason('');
    setAttachment(undefined);
    setAttachmentName('');
    await action(async () => {
      if (!c.isParticipant) await call(`/conversations/${c.id}/join`, 'POST');
      setSelected({ ...c, isParticipant: true });
      setMessages(await call(`/conversations/${c.id}/messages`));
    });
  }

  async function send() {
    if (!selected || (!text.trim() && !attachment) || !outbox.current) return;
    setBusy(true);
    setError('');
    try {
      await outbox.current.enqueue(selected.id, text.trim() || 'Attachment', attachment);
      setText('');
      setAttachment(undefined);
      setAttachmentName('');
      if (fileInput.current) fileInput.current.value = '';
      void outbox.current.pump().catch(() => setError(chatOutboxLabels.storage));
    } catch {
      setError(chatOutboxLabels.storage);
    } finally {
      setBusy(false);
    }
  }

  async function chooseFile(file?: File) {
    const context = composeContext.current;
    setAttachment(undefined);
    setAttachmentName('');
    if (!file) return;
    setReadingFile(true);
    try {
      if (
        file.size > 5 * 1024 * 1024 ||
        !['image/png', 'image/jpeg', 'image/webp', 'application/pdf'].includes(file.type)
      ) {
        throw new Error('Choose PNG, JPEG, WebP or PDF up to 5 MB');
      }
      const value = await new Promise<string>((resolve, reject) => {
        const reader = new FileReader();
        reader.onerror = () => reject(new Error('Cannot read attachment'));
        reader.onload = () => resolve((reader.result as string).split(',')[1]);
        reader.readAsDataURL(file);
      });
      if (composeContext.current !== context) return;
      setAttachment({ mimeType: file.type, dataBase64: value });
      setAttachmentName(file.name);
      setError('');
    } catch (e) {
      if (composeContext.current === context) setError((e as Error).message);
    } finally {
      setReadingFile(false);
    }
  }

  async function download(m: Message) {
    if (!selected) return;
    const context = composeContext.current;
    await action(async () => {
      const response = await fetch(
        `${API}/chat/conversations/${selected.id}/messages/${m.id}/attachment`,
        { headers: { Authorization: `Bearer ${accessToken}` }, cache: 'no-store' },
      );
      if (!response.ok) throw new Error('Attachment unavailable');
      const blob = await response.blob();
      if (composeContext.current !== context) return;
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = m.attachment!.fileName;
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    });
  }

  async function queuedAction(row: QueuedChatMessage, discard: boolean) {
    if (discard && !confirm(chatOutboxLabels.discardNote)) return;
    try {
      await outbox.current?.change(row.id, discard);
      void outbox.current?.pump().catch(() => setError(chatOutboxLabels.storage));
    } catch {
      setError(chatOutboxLabels.storage);
    }
  }

  if (isLoading) {
    return (
      <div className="max-w-6xl space-y-4">
        <Skeleton className="h-8 w-48" />
        <Skeleton className="h-96 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return <Alert variant="info">Sign in for messaging.</Alert>;
  }

  return (
    <section className="max-w-6xl space-y-5">
      <PageHeader
        eyebrow="Community"
        title="Messages"
        description="Direct messages, family branch groups, private groups, and message reports."
      />

      {notice && <Alert variant="success">{notice}</Alert>}

      <ChatReports
        key={user?.id}
        call={call}
        roles={user?.roles || []}
        download={async (id) => {
          const response = await fetch(`${API}/chat/reports/${id}/attachment`, {
            headers: { Authorization: `Bearer ${accessToken}` },
            cache: 'no-store',
          });
          if (!response.ok) throw new Error('Reported attachment unavailable');
          const url = URL.createObjectURL(await response.blob());
          const link = document.createElement('a');
          link.href = url;
          link.download = 'reported-attachment';
          link.click();
          setTimeout(() => URL.revokeObjectURL(url), 1000);
        }}
      />

      {reporting && selected && (
        <Card>
          <CardContent>
            <form
              className="space-y-3"
              onSubmit={(e) => {
                e.preventDefault();
                void action(async () => {
                  await call(`/conversations/${selected.id}/messages/${reporting}/report`, 'POST', {
                    reason,
                  });
                  setReporting(null);
                  setReason('');
                  setNotice('Report submitted.');
                });
              }}
            >
              <Field label="Report reason" htmlFor="chat-report-reason" required>
                <Textarea
                  id="chat-report-reason"
                  required
                  maxLength={1000}
                  value={reason}
                  onChange={(e) => setReason(e.target.value)}
                />
              </Field>
              <p className="text-xs text-slate-600">
                This message and reason will be shared with a moderator.
              </p>
              <div className="flex flex-wrap gap-2">
                <Button size="sm" variant="primary" type="submit" disabled={busy}>
                  Submit report
                </Button>
                <Button size="sm" variant="outline" onClick={() => setReporting(null)}>
                  Cancel
                </Button>
              </div>
            </form>
          </CardContent>
        </Card>
      )}

      {error && <Alert variant="error">{error}</Alert>}

      <div className="grid gap-4 lg:grid-cols-[300px_1fr]">
        <Card>
          <CardContent className="space-y-4">
            {pending.length > 0 && (
              <section aria-label="Queued messages" className="space-y-2">
                <h2 className="text-sm font-semibold text-slate-900">{chatOutboxLabels.title}</h2>
                {pending.map((row) => (
                  <div
                    key={row.id}
                    data-queued-id={row.id}
                    className="space-y-1.5 rounded-lg border border-amber-200 bg-amber-50 p-2.5 text-xs"
                  >
                    <p className="break-words text-slate-900">{row.content}</p>
                    <p className="text-amber-900">
                      {row.state === 'failed' ? chatOutboxLabels.failed : chatOutboxLabels.queued}
                    </p>
                    <div className="flex flex-wrap gap-2">
                      <Button size="sm" variant="outline" onClick={() => void queuedAction(row, false)}>
                        {chatOutboxLabels.retry}
                      </Button>
                      <Button size="sm" variant="danger" onClick={() => void queuedAction(row, true)}>
                        {chatOutboxLabels.discard}
                      </Button>
                    </div>
                  </div>
                ))}
              </section>
            )}

            <PrivateGroupCreator
              token={accessToken}
              call={call}
              onCreated={async (c) => {
                await open(c);
              }}
            />

            <Button size="sm" variant="outline" className="w-full" onClick={() => void load()}>
              Refresh conversations
            </Button>

            <div className="space-y-2">
              {conversations.map((c) => (
                <button
                  key={c.id}
                  type="button"
                  aria-pressed={selected?.id === c.id}
                  onClick={() => void open(c)}
                  className={`block w-full rounded-lg border p-3 text-left text-sm transition ${
                    selected?.id === c.id
                      ? 'border-maroon-600 bg-maroon-50'
                      : 'border-slate-200 bg-white hover:bg-slate-50'
                  }`}
                >
                  <span className="font-medium text-slate-900">{c.title}</span>
                  <span className="mt-0.5 block text-xs text-slate-500">
                    {formatEnumLabel(c.type)} · {c.unreadCount} unread
                    {c.isParticipant ? '' : ' · Join'}
                  </span>
                </button>
              ))}
            </div>

            <form
              onSubmit={(e) => {
                e.preventDefault();
                void action(async () => {
                  const result = await ApiClient.searchPersons({ query }, accessToken);
                  setPeople(result.items);
                });
              }}
              className="space-y-2 border-t border-slate-200 pt-3"
            >
              <Field label="Find person" htmlFor="chat-find-person">
                <Input
                  id="chat-find-person"
                  required
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                />
              </Field>
              <Button size="sm" variant="outline" type="submit" disabled={busy}>
                Search people
              </Button>
            </form>

            {people.map((p) => (
              <Button
                key={p.id}
                size="sm"
                variant="outline"
                disabled={busy}
                className="w-full justify-start"
                onClick={() =>
                  void action(async () => {
                    const c = await call('/conversations', 'POST', { type: 'DIRECT', personId: p.id });
                    setSelected(c);
                    setMessages(await call(`/conversations/${c.id}/messages`));
                    setPeople([]);
                  })
                }
              >
                <span lang="ne">{p.primaryNameNepali || p.primaryNameEnglish}</span> · Message
              </Button>
            ))}

            {user?.roles.some((r) =>
              ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN'].includes(r),
            ) && (
              <form
                onSubmit={(e) => {
                  e.preventDefault();
                  void action(async () => {
                    const c = await call('/conversations', 'POST', {
                      type: 'FAMILY_BRANCH',
                      branchId: branch,
                      title: groupTitle,
                    });
                    setSelected(c);
                    setMessages(await call(`/conversations/${c.id}/messages`));
                  });
                }}
                className="space-y-2 border-t border-slate-200 pt-3"
              >
                <Field label="Branch" htmlFor="chat-branch-select">
                  <Select
                    id="chat-branch-select"
                    aria-label="Branch"
                    required
                    value={branch}
                    onChange={(e) => setBranch(e.target.value)}
                  >
                    <option value="">Select branch</option>
                    {branches.map((b) => (
                      <option key={b.id} value={b.id}>
                        {b.nameEnglish || b.nameNepali}
                      </option>
                    ))}
                  </Select>
                </Field>
                <Field label="Group title" htmlFor="chat-group-title">
                  <Input
                    id="chat-group-title"
                    required
                    maxLength={150}
                    value={groupTitle}
                    onChange={(e) => setGroupTitle(e.target.value)}
                  />
                </Field>
                <Button size="sm" variant="outline" type="submit" disabled={busy}>
                  Create branch group
                </Button>
              </form>
            )}
          </CardContent>
        </Card>

        <Card>
          <CardContent className="space-y-4">
            {selected ? (
              <>
                <header className="flex flex-wrap items-center justify-between gap-2 border-b border-slate-100 pb-3">
                  <div className="flex flex-wrap items-center gap-2">
                    <h2 className="text-base font-semibold text-slate-900">{selected.title}</h2>
                    <Badge variant={live ? 'success' : 'neutral'}>
                      <span role="status">{live ? 'Live' : 'Connecting...'}</span>
                    </Badge>
                  </div>
                  <div className="flex flex-wrap gap-2">
                    <Button
                      size="sm"
                      variant="outline"
                      onClick={() =>
                        void action(async () => {
                          await call(`/conversations/${selected.id}/leave`, 'POST');
                          setSelected(null);
                          setMessages([]);
                        })
                      }
                    >
                      Leave conversation
                    </Button>
                    {selected.type !== 'DIRECT' && (
                      <Button size="sm" variant="outline" onClick={() => setManaging(true)}>
                        {chatManagement.info}
                      </Button>
                    )}
                    {selected.type === 'DIRECT' && (
                      <Button
                        size="sm"
                        variant="danger"
                        onClick={() => {
                          if (confirm('Block direct messages from this person?')) {
                            void action(async () => {
                              await call(`/conversations/${selected.id}/block`, 'POST');
                              setSelected(null);
                            });
                          }
                        }}
                      >
                        Block
                      </Button>
                    )}
                  </div>
                </header>

                {messages.length >= 100 && (
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() =>
                      void action(async () => {
                        const older = await call(
                          `/conversations/${selected.id}/messages?before=${messages[0].sequence}`,
                        );
                        setMessages((previous) => [...older, ...previous]);
                      })
                    }
                  >
                    Load earlier messages
                  </Button>
                )}

                <ol aria-label="Message history" className="max-h-[55vh] min-h-64 space-y-3 overflow-y-auto">
                  {messages.map((m) => (
                    <li
                      key={m.id}
                      className={`rounded-xl p-3 text-sm ${
                        m.senderUserId === user?.id
                          ? 'ml-6 bg-gold-100/70 sm:ml-10'
                          : 'mr-6 bg-slate-100 sm:mr-10'
                      }`}
                    >
                      <p className="text-xs font-medium text-slate-600">
                        {m.senderUserId === user?.id ? 'You' : 'Member'}
                      </p>
                      <p className="mt-1 whitespace-pre-wrap break-words text-slate-900">
                        {m.isDeleted ? 'Message removed' : m.content}
                      </p>
                      {m.attachment && !m.isDeleted && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          className="mt-2"
                          onClick={() => void download(m)}
                        >
                          Download attachment · {Math.ceil(m.attachment.byteSize / 1024)} KB
                        </Button>
                      )}
                      {m.senderUserId === user?.id && !m.isDeleted && (
                        <div className="mt-2 flex flex-wrap items-center gap-3 text-xs text-slate-600">
                          <span>
                            {m.readByUserIds.some((id) => id !== user.id)
                              ? chatReceipts.read
                              : (m.deliveredToUserIds || []).some((id) => id !== user.id)
                              ? chatReceipts.delivered
                              : chatReceipts.sent}
                          </span>
                          <button
                            type="button"
                            className="font-medium text-red-700 hover:underline"
                            onClick={() =>
                              void action(async () => {
                                await call(
                                  `/conversations/${selected.id}/messages/${m.id}`,
                                  'DELETE',
                                );
                                setMessages(await call(`/conversations/${selected.id}/messages`));
                              })
                            }
                          >
                            Remove message
                          </button>
                        </div>
                      )}
                      {!m.isDeleted && m.senderUserId !== user?.id && (
                        <button
                          type="button"
                          disabled={busy}
                          className="mt-2 text-xs font-medium text-slate-600 hover:text-red-700 hover:underline"
                          onClick={() => {
                            setReporting(m.id);
                            setReason('');
                            setNotice('');
                          }}
                        >
                          Report message
                        </button>
                      )}
                    </li>
                  ))}
                </ol>

                {typing && (
                  <p aria-live="polite" className="text-xs text-slate-600">
                    Someone is typing...
                  </p>
                )}

                <div className="space-y-2 border-t border-slate-100 pt-3">
                  <Field label="Attachment (max 5 MB)" htmlFor="chat-attachment">
                    <input
                      id="chat-attachment"
                      ref={fileInput}
                      type="file"
                      accept="image/png,image/jpeg,image/webp,application/pdf"
                      disabled={busy}
                      onChange={(e) => void chooseFile(e.target.files?.[0])}
                      className="block text-xs"
                    />
                  </Field>
                  {attachmentName && (
                    <div className="flex flex-wrap items-center gap-2 text-xs text-slate-700">
                      <span>{attachmentName}</span>
                      <Button
                        size="sm"
                        variant="ghost"
                        onClick={() => {
                          setAttachment(undefined);
                          setAttachmentName('');
                          if (fileInput.current) fileInput.current.value = '';
                        }}
                      >
                        Clear attachment
                      </Button>
                    </div>
                  )}
                </div>

                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    void send();
                  }}
                  className="flex flex-col gap-3 sm:flex-row sm:items-end"
                >
                  <div className="grow">
                    <Field label="Your message" htmlFor="chat-message-input">
                      <Textarea
                        id="chat-message-input"
                        required={!attachment}
                        maxLength={4000}
                        value={text}
                        onChange={(e) => {
                          setText(e.target.value);
                          if (
                            socket.current?.readyState === WebSocket.OPEN &&
                            Date.now() - lastTyping.current > 1500
                          ) {
                            socket.current.send(JSON.stringify({ type: 'typing' }));
                            lastTyping.current = Date.now();
                          }
                        }}
                        rows={2}
                      />
                    </Field>
                  </div>
                  <Button
                    variant="primary"
                    type="submit"
                    disabled={busy || readingFile || (!text.trim() && !attachment)}
                  >
                    Send
                  </Button>
                </form>
              </>
            ) : (
              <p className="py-12 text-center text-sm text-slate-500">
                Select or create a conversation.
              </p>
            )}
          </CardContent>
        </Card>
      </div>

      {managing && selected && (
        <GroupManager
          id={selected.id}
          token={accessToken}
          call={call}
          onClose={() => setManaging(false)}
          onChanged={(info) => {
            setSelected((current) =>
              current && current.id === info.id ? { ...current, title: info.title } : current,
            );
            void load();
          }}
        />
      )}
    </section>
  );
}
