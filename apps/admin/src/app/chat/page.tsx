'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { MessageSquare, Plus, RefreshCw, ShieldAlert } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { PrivateGroupCreator, GroupManager } from './group-controls';
import { chatManagement, chatReceipts, chatOutboxLabels } from '../../lib/chat-labels';
import { BrowserChatOutbox, QueuedChatMessage, readQueuedChatMessages, subscribeChatOutbox } from '../../lib/chat-outbox';
import { ChatReports } from './report-controls';
import { canModerateChatReports } from '../../lib/family-admin';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  Dialog,
  EmptyState,
  Field,
  FilePicker,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Tabs,
  Textarea,
  type TabItem,
} from '../../components/ui';
import { apiFetch, latestToken, renewSession } from '../../lib/session';
import { useAsk } from '../../components/confirm';
import {
  afterLeaveConversation,
  markMessageRemoved,
  mergeConversation,
  type ChatConversationItem,
} from './chat-list-state';

type Conversation = ChatConversationItem;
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

type ChatTab = 'conversations' | 'reports';

export default function ChatPage() {
  const ask = useAsk();
  const { accessToken, user, isLoading, reconnecting, familyAccess, isFamilyOnlyAdmin } = useAuth();
  const [activeTab, setActiveTab] = useState<ChatTab>('conversations');
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const conversationsRef = useRef<Conversation[]>([]);
  conversationsRef.current = conversations;
  const [selected, setSelected] = useState<Conversation | null>(null);
  const [messages, setMessages] = useState<Message[]>([]);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [text, setText] = useState('');
  const [query, setQuery] = useState('');
  const [people, setPeople] = useState<Array<{ id: string; primaryNameNepali?: string; primaryNameEnglish?: string }>>([]);
  const [managing, setManaging] = useState(false);
  const [newGroupOpen, setNewGroupOpen] = useState(false);
  const [attachment, setAttachment] = useState<{ mimeType: string; dataBase64: string } | undefined>();
  const [attachmentName, setAttachmentName] = useState('');
  const composeContext = useRef('');
  composeContext.current = `${user?.id}:${selected?.id}`;
  const [readingFile, setReadingFile] = useState(false);

  // Guards against late responses when switching conversations or leaving the page.
  const mountedRef = useRef(true);
  const listSeqRef = useRef(0);
  const threadSeqRef = useRef(0);
  const selectedIdRef = useRef<string | null>(null);
  selectedIdRef.current = selected?.id ?? null;

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      listSeqRef.current += 1;
      threadSeqRef.current += 1;
    };
  }, []);

  useEffect(() => {
    setAttachment(undefined);
    setAttachmentName('');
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

  const canModerateReports = canModerateChatReports(user?.roles ?? [], familyAccess);
  const canCreateBranchGroup = Boolean(
    user?.roles.some((r) => ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN'].includes(r)),
  );

  useEffect(() => {
    if (activeTab === 'reports' && !canModerateReports) {
      setActiveTab('conversations');
    }
  }, [activeTab, canModerateReports]);

  useEffect(() => {
    listSeqRef.current += 1;
    threadSeqRef.current += 1;
    setSelected(null);
    setMessages([]);
    setText('');
    conversationsRef.current = [];
    setConversations([]);
    setReporting(null);
    setReason('');
    setNotice('');
    setAttachment(undefined);
    setAttachmentName('');
    setBusy(false);
  }, [user?.id]);

  useEffect(() => {
    if (!reconnecting || accessToken || !user || isLoading) return;
    let stopped = false;
    const reload = () => {
      void readQueuedChatMessages(user.id, API)
        .then((rows) => {
          if (!stopped) setPending(rows);
        })
        .catch(() => {
          if (!stopped) setError(chatOutboxLabels.storage);
        });
    };
    const unsubscribe = subscribeChatOutbox(reload);
    reload();
    return () => {
      stopped = true;
      unsubscribe();
      setPending([]);
    };
  }, [reconnecting, accessToken, user?.id, isLoading]);

  useEffect(() => {
    if (!user || !accessToken || isLoading) return;
    let stopped = false;
    let queue: BrowserChatOutbox;
    try {
      queue = new BrowserChatOutbox({
        owner: user.id,
        api: API,
        getToken: () => latestToken(),
        refresh: () => renewSession(),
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
      const response = await apiFetch(`${API}${path.startsWith('/chat') ? path : `/chat${path}`}`, {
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
    const seq = ++listSeqRef.current;
    try {
      const data = await call('/conversations');
      if (mountedRef.current && listSeqRef.current === seq) {
        conversationsRef.current = data;
        setConversations(data);
      }
    } catch (e) {
      if (mountedRef.current && listSeqRef.current === seq) {
        setError((e as Error).message);
      }
    }
  }, [call, accessToken, isLoading]);

  useEffect(() => {
    void load();
    return () => {
      listSeqRef.current += 1;
    };
  }, [load, reconnecting]);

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
        const current = conversationsRef.current.find((item) => item.id === selected!.id);
        if (current && current.unreadCount > 0) {
          const next = conversationsRef.current.map((item) =>
            item.id === selected!.id ? { ...item, unreadCount: 0 } : item,
          );
          conversationsRef.current = next;
          setConversations(next);
        }
      }
    };
    document.addEventListener('visibilitychange', acknowledgeRead);
    function connect() {
      const ws = new WebSocket(`${SOCKET_ORIGIN.replace(/^http/, 'ws')}/chat/socket`);
      socket.current = ws;
      ws.onopen = () => ws.send(JSON.stringify({ type: 'auth', token: latestToken() ?? accessToken }));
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
          void renewSession().then((token) => {
            if (token && !stopped) timer = setTimeout(connect, Math.min(30000, 1000 * 2 ** attempt++));
          });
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
    // `reconnecting`: a socket that gave up during an outage starts again when it is over.
  }, [selected?.id, accessToken, isLoading, reconnecting]);

  function upsertConversation(next: unknown): Conversation | null {
    const merged = mergeConversation(conversationsRef.current, next);
    if (!merged.applied || !merged.item) return null;
    conversationsRef.current = merged.conversations;
    setConversations(merged.conversations);
    return merged.item;
  }

  async function action(
    work: () => Promise<boolean | void>,
    isCurrent: () => boolean = () => mountedRef.current,
    options?: { reloadOnError?: boolean },
  ) {
    setBusy(true);
    setError('');
    try {
      const needsReload = await work();
      if (needsReload === true && isCurrent()) await load();
    } catch (e) {
      if (isCurrent()) {
        setError((e as Error).message);
        if (options?.reloadOnError !== false) await load();
      }
    } finally {
      if (isCurrent()) setBusy(false);
    }
  }

  async function open(c: Conversation) {
    const seq = ++threadSeqRef.current;
    const isCurrent = () => mountedRef.current && threadSeqRef.current === seq;
    setReporting(null);
    setReason('');
    setAttachment(undefined);
    setAttachmentName('');
    await action(async () => {
      let nextConversation: Conversation = { ...c };
      if (!c.isParticipant) {
        await call(`/conversations/${c.id}/join`, 'POST');
        nextConversation = { ...c, isParticipant: true };
      }
      if (!isCurrent()) return;
      const stored = upsertConversation(nextConversation);
      const active = stored ?? nextConversation;
      setSelected(active);
      setMessages([]);
      const loadedMessages = await call(`/conversations/${c.id}/messages`);
      if (!isCurrent()) return;
      setMessages(loadedMessages);
      return stored === null;
    }, isCurrent);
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
      const response = await apiFetch(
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
    }, () => mountedRef.current, { reloadOnError: false });
  }

  async function queuedAction(row: QueuedChatMessage, discard: boolean) {
    if (discard && (await ask({ title: chatOutboxLabels.discardNote, confirmLabel: 'Discard', danger: true })) === null) return;
    try {
      await outbox.current?.change(row.id, discard);
      void outbox.current?.pump().catch(() => setError(chatOutboxLabels.storage));
    } catch {
      setError(chatOutboxLabels.storage);
    }
  }

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading messages">
        <Skeleton className="h-9 w-48" />
        <Skeleton className="h-[540px] w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (reconnecting && user && !accessToken) {
    return (
      <PageContainer>
        <PageHeader
          eyebrow="Community"
          title="Messages"
          description="Direct messages, family branch groups, private groups, and message reports."
        />
        {error && <Alert variant="error">{error}</Alert>}
        {pending.length > 0 && (
          <Card>
            <CardContent className="p-4">
              <section aria-label="Queued messages" className="space-y-2">
                <h2 className="text-xs font-semibold uppercase tracking-wide text-amber-900">
                  {chatOutboxLabels.title}
                </h2>
                {pending.map((row) => (
                  <div
                    key={row.id}
                    data-queued-id={row.id}
                    className="space-y-1.5 rounded-xl bg-[#F8F1E1] p-2.5 text-xs"
                  >
                    <p className="break-words text-slate-900">{row.content}</p>
                    <p className="text-amber-900">
                      {row.state === 'failed' ? chatOutboxLabels.failed : chatOutboxLabels.queued}
                    </p>
                  </div>
                ))}
              </section>
            </CardContent>
          </Card>
        )}
        <Skeleton className="h-[320px] w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">Sign in for messaging.</Alert>
      </PageContainer>
    );
  }

  const tabs: TabItem<ChatTab>[] = [
    {
      id: 'conversations',
      label: 'Conversations',
      count: conversations.length,
      icon: MessageSquare,
    },
    ...(canModerateReports
      ? [{ id: 'reports' as const, label: 'Reports', icon: ShieldAlert }]
      : []),
  ];

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Community"
        title="Messages"
        description="Direct messages, family branch groups, private groups, and message reports."
        actions={
          <>
            <Button variant="outline" size="sm" onClick={() => void load()}>
              <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
              Refresh
            </Button>
            <Button variant="primary" size="sm" onClick={() => setNewGroupOpen(true)}>
              <Plus className="h-4 w-4" aria-hidden="true" />
              New group
            </Button>
          </>
        }
      />

      {notice && <Alert variant="success">{notice}</Alert>}
      {error && <Alert variant="error">{error}</Alert>}

      <Tabs
        items={tabs}
        value={activeTab}
        onChange={setActiveTab}
        ariaLabel="Messages sections"
      />

      {activeTab === 'reports' && canModerateReports && (
        <div role="tabpanel" id="panel-reports" aria-labelledby="tab-reports">
          <ChatReports
            key={user?.id}
            call={call}
            roles={user?.roles || []}
            allowFamilyAdmin={isFamilyOnlyAdmin}
            download={async (id) => {
              const response = await apiFetch(`${API}/chat/reports/${id}/attachment`, {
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
        </div>
      )}

      {activeTab === 'conversations' && (
        <div
          role="tabpanel"
          id="panel-conversations"
          aria-labelledby="tab-conversations"
          className="grid gap-4 lg:grid-cols-[320px_minmax(0,1fr)]"
        >
          {/* Left conversation list */}
          <Card className="flex flex-col overflow-hidden lg:h-[calc(100vh-260px)] lg:min-h-[520px]">
            <CardContent className="flex min-h-0 flex-1 flex-col space-y-4 p-4">
              {pending.length > 0 && (
                <section aria-label="Queued messages" className="space-y-2">
                  <h2 className="text-xs font-semibold uppercase tracking-wide text-amber-900">
                    {chatOutboxLabels.title}
                  </h2>
                  {pending.map((row) => (
                    <div
                      key={row.id}
                      data-queued-id={row.id}
                      className="space-y-1.5 rounded-xl bg-[#F8F1E1] p-2.5 text-xs"
                    >
                      <p className="break-words text-slate-900">{row.content}</p>
                      <p className="text-amber-900">
                        {row.state === 'failed' ? chatOutboxLabels.failed : chatOutboxLabels.queued}
                      </p>
                      <div className="flex flex-wrap gap-2">
                        <Button
                          size="sm"
                          variant="outline"
                          onClick={() => void queuedAction(row, false)}
                        >
                          {chatOutboxLabels.retry}
                        </Button>
                        <Button
                          size="sm"
                          variant="danger"
                          onClick={() => void queuedAction(row, true)}
                        >
                          {chatOutboxLabels.discard}
                        </Button>
                      </div>
                    </div>
                  ))}
                </section>
              )}

              <div className="min-h-0 flex-1 space-y-2 overflow-y-auto">
                {conversations.length === 0 ? (
                  <EmptyState
                    icon={MessageSquare}
                    title="No conversations yet"
                    description="Start a direct chat by searching for a person below, or create a new group."
                  />
                ) : (
                  conversations.map((c) => (
                    <button
                      key={c.id}
                      type="button"
                      aria-pressed={selected?.id === c.id}
                      onClick={() => void open(c)}
                      className={`block w-full rounded-xl p-3 text-left text-sm transition ${
                        selected?.id === c.id
                          ? 'bg-[#F9ECED] ring-1 ring-inset ring-[#E7C2C8]'
                          : 'bg-white hover:bg-[#FAF8F5]'
                      }`}
                    >
                      <div className="flex items-start justify-between gap-2">
                        <span className="min-w-0 break-words font-medium text-slate-900">{c.title}</span>
                        {c.unreadCount > 0 && (
                          <Badge variant="maroon">{c.unreadCount}</Badge>
                        )}
                      </div>
                      <span className="mt-0.5 block text-xs text-slate-500">
                        {formatEnumLabel(c.type)}
                        {c.isParticipant ? '' : ' · Join'}
                      </span>
                    </button>
                  ))
                )}
              </div>

              <form
                onSubmit={(e) => {
                  e.preventDefault();
                  void action(async () => {
                    const result = await ApiClient.searchPersons({ query }, accessToken);
                    setPeople(result.items);
                  }, () => mountedRef.current, { reloadOnError: false });
                }}
                className="space-y-2 border-t border-[#EDE3CF] pt-3"
              >
                <Field label="Start direct message" htmlFor="chat-find-person">
                  <div className="flex gap-2">
                    <Input
                      id="chat-find-person"
                      required
                      placeholder="Search person..."
                      value={query}
                      onChange={(e) => setQuery(e.target.value)}
                    />
                    <Button size="sm" variant="outline" type="submit" disabled={busy}>
                      Find
                    </Button>
                  </div>
                </Field>
              </form>

              {people.length > 0 && (
                <div className="max-h-36 space-y-1.5 overflow-y-auto">
                  {people.map((p) => (
                    <Button
                      key={p.id}
                      size="sm"
                      variant="outline"
                      disabled={busy}
                      className="h-auto w-full justify-start text-left"
                      onClick={() => {
                        const seq = ++threadSeqRef.current;
                        const isCurrent = () => mountedRef.current && threadSeqRef.current === seq;
                        void action(async () => {
                          const c = await call('/conversations', 'POST', {
                            type: 'DIRECT',
                            personId: p.id,
                          });
                          if (!isCurrent()) return;
                          const stored = upsertConversation(c);
                          setSelected(stored ?? c);
                          setMessages([]);
                          const loadedMessages = await call(`/conversations/${c.id}/messages`);
                          if (!isCurrent()) return;
                          setMessages(loadedMessages);
                          setPeople([]);
                          return stored === null;
                        }, isCurrent);
                      }}
                    >
                      <span lang="ne" className="min-w-0 break-words">
                        {p.primaryNameNepali || p.primaryNameEnglish}
                      </span>{' '}
                      <span className="shrink-0">· Message</span>
                    </Button>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>

          {/* Right thread + pinned composer */}
          <Card className="flex flex-col overflow-hidden lg:h-[calc(100vh-260px)] lg:min-h-[520px]">
            {selected ? (
              <>
                <header className="flex shrink-0 flex-wrap items-center justify-between gap-2 border-b border-[#EDE3CF] px-4 py-3.5 sm:px-5">
                  <div className="flex min-w-0 flex-wrap items-center gap-2">
                    <h2 className="min-w-0 break-words text-base font-semibold text-slate-900">{selected.title}</h2>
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
                          const leftId = selected.id;
                          const leftType = selected.type;
                          await call(`/conversations/${leftId}/leave`, 'POST');
                          setSelected(null);
                          setMessages([]);
                          const next = afterLeaveConversation(
                            conversationsRef.current,
                            leftId,
                            leftType,
                          );
                          if (next.needsReload) return true;
                          conversationsRef.current = next.conversations;
                          setConversations(next.conversations);
                          return false;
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
                        onClick={async () => {
                          if ((await ask({ title: 'Block direct messages from this person?', confirmLabel: 'Block', danger: true })) !== null) {
                            void action(async () => {
                              const blockedId = selected.id;
                              await call(`/conversations/${blockedId}/block`, 'POST');
                              setSelected(null);
                              setMessages([]);
                              const next = conversationsRef.current.filter(
                                (item) => item.id !== blockedId,
                              );
                              conversationsRef.current = next;
                              setConversations(next);
                            });
                          }
                        }}
                      >
                        Block
                      </Button>
                    )}
                  </div>
                </header>

                <div className="min-h-0 flex-1 overflow-y-auto px-4 py-4 sm:px-5">
                  {messages.length >= 100 && (
                    <div className="mb-3 text-center">
                      <Button
                        size="sm"
                        variant="outline"
                        onClick={() => {
                          const conversationId = selected.id;
                          const seq = threadSeqRef.current;
                          const beforeSeq = messages[0].sequence;
                          const isCurrent = () =>
                            mountedRef.current &&
                            threadSeqRef.current === seq &&
                            selectedIdRef.current === conversationId;
                          void action(async () => {
                            const older = await call(
                              `/conversations/${conversationId}/messages?before=${beforeSeq}`,
                            );
                            if (!isCurrent()) return;
                            setMessages((previous) => [...older, ...previous]);
                          }, isCurrent, { reloadOnError: false });
                        }}
                      >
                        Load earlier messages
                      </Button>
                    </div>
                  )}

                  {messages.length === 0 ? (
                    <EmptyState
                      title="No messages yet"
                      description="Send the first message below to start the conversation."
                    />
                  ) : (
                    <ol aria-label="Message history" className="space-y-3">
                      {messages.map((m) => (
                        <li
                          key={m.id}
                          className={`rounded-xl p-3 text-sm ${
                            m.senderUserId === user?.id
                              ? 'ml-6 bg-gold-100/70 sm:ml-12'
                              : 'mr-6 bg-slate-100 sm:mr-12'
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
                                className="inline-flex min-h-[44px] items-center font-medium text-red-700 hover:underline sm:min-h-0"
                                onClick={() => {
                                  const conversationId = selected.id;
                                  const messageId = m.id;
                                  const seq = threadSeqRef.current;
                                  const isCurrent = () =>
                                    mountedRef.current &&
                                    threadSeqRef.current === seq &&
                                    selectedIdRef.current === conversationId;
                                  void action(async () => {
                                    await call(
                                      `/conversations/${conversationId}/messages/${messageId}`,
                                      'DELETE',
                                    );
                                    if (!isCurrent()) return;
                                    setMessages((prev) => markMessageRemoved(prev, messageId));
                                  }, isCurrent);
                                }}
                              >
                                Remove message
                              </button>
                            </div>
                          )}
                          {!m.isDeleted && m.senderUserId !== user?.id && (
                            <button
                              type="button"
                              disabled={busy}
                              className="mt-2 inline-flex min-h-[44px] items-center text-xs font-medium text-slate-600 hover:text-red-700 hover:underline sm:min-h-0"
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
                  )}

                  {typing && (
                    <p aria-live="polite" className="mt-2 text-xs text-slate-600">
                      Someone is typing...
                    </p>
                  )}
                </div>

                {/* Anchored composer at bottom */}
                <div className="shrink-0 space-y-2 border-t border-[#EDE3CF] bg-[#FAF8F5] px-4 py-3 sm:px-5">
                  <FilePicker
                    id="chat-attachment"
                    accept="image/png,image/jpeg,image/webp,application/pdf"
                    disabled={busy}
                    label="Attach file"
                    helperText="PNG, JPEG, WebP, or PDF up to 5 MB"
                    fileName={attachmentName}
                    onChange={(e) => void chooseFile(e.target.files?.[0])}
                    onClear={() => {
                      setAttachment(undefined);
                      setAttachmentName('');
                    }}
                  />
                  <form
                    onSubmit={(e) => {
                      e.preventDefault();
                      void send();
                    }}
                    className="flex flex-col gap-2 sm:flex-row sm:items-end"
                  >
                    <div className="grow">
                      <label htmlFor="chat-message-input" className="sr-only">
                        Your message
                      </label>
                      <Textarea
                        id="chat-message-input"
                        placeholder="Write a message..."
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
                        className="min-h-[60px] bg-white"
                      />
                    </div>
                    <Button
                      variant="primary"
                      type="submit"
                      disabled={busy || readingFile || (!text.trim() && !attachment)}
                    >
                      Send
                    </Button>
                  </form>
                </div>
              </>
            ) : (
              <div className="flex flex-1 items-center justify-center p-8">
                <EmptyState
                  icon={MessageSquare}
                  title="Select a conversation"
                  description="Choose a chat from the list or start a new direct or group conversation."
                />
              </div>
            )}
          </Card>
        </div>
      )}

      {/* New Group Dialog */}
      <Dialog
        open={newGroupOpen}
        onClose={() => setNewGroupOpen(false)}
        title="New group"
        description="Start a private group conversation or create a family branch group."
        variant="dialog"
        size="md"
        isDirty={Boolean(groupTitle.trim())}
      >
        <div className="space-y-6">
          <PrivateGroupCreator
            token={accessToken}
            call={call}
            onCreated={async (c) => {
              setNewGroupOpen(false);
              await open(c);
            }}
          />

          {canCreateBranchGroup && (
            <form
              onSubmit={(e) => {
                e.preventDefault();
                const seq = ++threadSeqRef.current;
                const isCurrent = () => mountedRef.current && threadSeqRef.current === seq;
                void action(async () => {
                  const c = await call('/conversations', 'POST', {
                    type: 'FAMILY_BRANCH',
                    branchId: branch,
                    title: groupTitle,
                  });
                  if (!isCurrent()) return;
                  setNewGroupOpen(false);
                  setGroupTitle('');
                  const stored = upsertConversation(c);
                  setSelected(stored ?? c);
                  setMessages([]);
                  const loadedMessages = await call(`/conversations/${c.id}/messages`);
                  if (!isCurrent()) return;
                  setMessages(loadedMessages);
                  return stored === null;
                }, isCurrent);
              }}
              className="space-y-3 border-t border-[#EDE3CF] pt-4"
            >
              <h3 className="text-sm font-semibold text-slate-900">Create branch group</h3>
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
        </div>
      </Dialog>

      {/* Report Message Dialog */}
      <Dialog
        open={Boolean(reporting && selected)}
        onClose={() => setReporting(null)}
        title="Report message"
        description="This message and reason will be shared with a moderator."
        variant="dialog"
        size="sm"
        isDirty={Boolean(reason.trim())}
      >
        {reporting && selected && (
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
            <div className="flex justify-end gap-2">
              <Button size="sm" variant="outline" onClick={() => setReporting(null)}>
                Cancel
              </Button>
              <Button size="sm" variant="primary" type="submit" disabled={busy}>
                Submit report
              </Button>
            </div>
          </form>
        )}
      </Dialog>

      {managing && selected && (
        <GroupManager
          id={selected.id}
          token={accessToken}
          call={call}
          onClose={() => setManaging(false)}
          onChanged={(info) => {
            if (!info || !info.id || !conversationsRef.current.some((item) => item.id === info.id)) {
              void load();
              return;
            }
            setSelected((current) =>
              current && current.id === info.id ? { ...current, title: info.title } : current,
            );
            const next = conversationsRef.current.map((item) =>
              item.id === info.id ? { ...item, title: info.title } : item,
            );
            conversationsRef.current = next;
            setConversations(next);
          }}
        />
      )}
    </PageContainer>
  );
}
