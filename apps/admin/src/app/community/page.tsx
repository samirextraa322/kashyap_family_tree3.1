'use client';

import { FormEvent, useCallback, useEffect, useRef, useState } from 'react';
import { Home, Plus, RefreshCw, ShieldAlert } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { CommentCases } from './comment-cases';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel, isUuid } from '../../lib/format';
import { branchDisplayLabel } from '../../lib/family-admin';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Tabs,
  Textarea,
  type TabItem,
} from '../../components/ui';
import {
  CommunityCaseDialog,
  CommunityDecisionDialog,
  CommunityEditDialog,
  CommunityHistoryDialog,
  CommunityMediaDialog,
  CommunityReviewReportDialog,
  CommunitySharingDialog,
  type CasePage,
  changesAreReviewed,
  type CommunityPost,
  type DecisionPage,
  type Media,
  type Revision,
} from './post-dialogs';
import { useAsk } from '../../components/confirm';
import {
  adjustPostCommentsCount,
  applyPostPatch,
  mergeCreatedPost,
} from './community-list-state';

interface Comment {
  canRemove?: boolean;
  id: string;
  content: string;
  parentCommentId?: string;
  parentContent?: string | null;
}
interface CommentPage {
  items: Comment[];
  nextBefore: string | null;
}

type CommunityTab = 'feed' | 'moderation';

function getPostAuthor(post: CommunityPost): string | null {
  const candidates = [
    post.authorName,
    post.author?.displayName,
    post.author?.name,
    post.author?.primaryNameEnglish,
  ];
  for (const c of candidates) {
    if (c && c.trim() && !isUuid(c)) return c.trim();
  }
  return null;
}

export default function CommunityPage() {
  const ask = useAsk();
  const { accessToken, user, isLoading } = useAuth();
  const session = useRef(accessToken);
  session.current = accessToken;
  const [posts, setPosts] = useState<CommunityPost[]>([]);
  const postsRef = useRef<CommunityPost[]>([]);
  postsRef.current = posts;
  const loadSeqRef = useRef(0);
  const [loadingList, setLoadingList] = useState(true);
  const [branches, setBranches] = useState<
    Array<{ id: string; nameNepali?: string; nameEnglish?: string; name_nepali?: string; code?: string }>
  >([]);
  const [activeTab, setActiveTab] = useState<CommunityTab>('feed');
  const queue = activeTab === 'moderation';
  const [feedCount, setFeedCount] = useState<number | null>(null);
  const [modCount, setModCount] = useState<number | null>(null);

  const [createOpen, setCreateOpen] = useState(false);
  const [title, setTitle] = useState('');
  const [content, setContent] = useState('');
  const [category, setCategory] = useState('DISCUSSION');
  const [branch, setBranch] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [openCommentsId, setOpenCommentsId] = useState<string | null>(null);
  const [comments, setComments] = useState<Comment[]>([]);
  const [comment, setComment] = useState('');
  const [commentCursor, setCommentCursor] = useState<string | null>(null);
  const [replyTo, setReplyTo] = useState<Comment | null>(null);

  const [review, setReview] = useState<CommunityPost | null>(null);
  const [notes, setNotes] = useState('');
  const [report, setReport] = useState<CommunityPost | null>(null);
  const [editing, setEditing] = useState<CommunityPost | null>(null);
  const [editTitle, setEditTitle] = useState('');
  const [editContent, setEditContent] = useState('');
  const [editReason, setEditReason] = useState('');
  const [history, setHistory] = useState<CommunityPost | null>(null);
  const [revisions, setRevisions] = useState<Revision[]>([]);
  const [historyPage, setHistoryPage] = useState(1);
  const [decisionPost, setDecisionPost] = useState<CommunityPost | null>(null);
  const [decisionPage, setDecisionPage] = useState<DecisionPage>({
    items: [],
    nextBeforeVersion: null,
  });
  const [casePost, setCasePost] = useState<CommunityPost | null>(null);
  const [casePage, setCasePage] = useState<CasePage | null>(null);
  const [caseCursor, setCaseCursor] = useState({ report: '', escalation: '' });

  const [mediaPost, setMediaPost] = useState<CommunityPost | null>(null);
  const [image, setImage] = useState<File | null>(null);
  const [imageReason, setImageReason] = useState('');
  const [uploadBody, setUploadBody] = useState<Record<string, unknown> | null>(null);
  const [sharingPost, setSharingPost] = useState<CommunityPost | null>(null);
  const [district, setDistrict] = useState('');
  const [municipality, setMunicipality] = useState('');
  const [shareLocality, setShareLocality] = useState(false);
  const [shareContact, setShareContact] = useState(false);
  const [sharingReason, setSharingReason] = useState('');

  const canModerate = Boolean(
    user?.roles.some((r) =>
      ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN', 'COMMUNITY_MODERATOR'].includes(r),
    ),
  );

  async function loadCase(p: CommunityPost, reportCursor = '', escalation = '') {
    await action(async () => {
      setCasePage(
        await ApiClient.community<CasePage>(
          `/posts/${p.id}/reports?${new URLSearchParams({
            ...(reportCursor ? { before: reportCursor } : {}),
            ...(escalation ? { beforeEscalation: escalation } : {}),
          })}`,
          accessToken!,
        ),
      );
      setCaseCursor({ report: reportCursor, escalation });
      setCasePost(p);
    }, { reloadOnError: false });
  }

  async function downloadImage(postId: string, m: Media, variant = 'display') {
    await action(async () => {
      const token = accessToken!;
      const blob = await ApiClient.communityImage(postId, m.assetId, token, variant);
      if (session.current !== token) return;
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = variant === 'original' ? m.fileName : 'community-display.webp';
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    }, { reloadOnError: false });
  }

  const load = useCallback(async () => {
    if (!accessToken) return;
    const seq = ++loadSeqRef.current;
    setLoadingList(true);
    try {
      const result = await ApiClient.community<CommunityPost[]>(`/posts?queue=${queue}`, accessToken);
      if (loadSeqRef.current !== seq) return;
      postsRef.current = result;
      setPosts(result);
      if (queue) {
        setModCount(result.length);
      } else {
        setFeedCount(result.length);
      }
      setError('');
    } catch (e) {
      if (loadSeqRef.current !== seq) return;
      setError((e as Error).message);
    } finally {
      if (loadSeqRef.current === seq) {
        setLoadingList(false);
      }
    }
  }, [accessToken, queue]);

  useEffect(() => {
    void load();
  }, [load]);

  useEffect(() => {
    ApiClient.listBranches()
      .then(setBranches)
      .catch(() => setBranches([]));
  }, []);

  /**
   * Apply a server response to a single post in memory.
   * Returns false when the server answer has no usable post update and the list should reload.
   */
  function applyPostUpdate(postId: string, answer: unknown): boolean {
    const result = applyPostPatch(postsRef.current, postId, answer, queue, user?.id);
    if (!result.applied) return false;
    postsRef.current = result.posts;
    setPosts(result.posts);
    if (queue) {
      setModCount(result.posts.length);
      if (result.otherCountInvalidated) setFeedCount(null);
    } else {
      setFeedCount(result.posts.length);
      if (result.otherCountInvalidated) setModCount(null);
    }
    return true;
  }

  function removePostFromList(postId: string) {
    const next = postsRef.current.filter((item) => item.id !== postId);
    postsRef.current = next;
    setPosts(next);
    if (queue) {
      setModCount(next.length);
      setFeedCount(null);
    } else {
      setFeedCount(next.length);
      setModCount(null);
    }
    if (openCommentsId === postId) {
      setOpenCommentsId(null);
      setComments([]);
      setCommentCursor(null);
      setReplyTo(null);
    }
  }

  function updateCommentsCount(postId: string, delta: number) {
    const next = adjustPostCommentsCount(postsRef.current, postId, delta);
    postsRef.current = next;
    setPosts(next);
  }

  async function action(
    work: () => Promise<boolean | void>,
    options?: { reloadOnError?: boolean },
  ) {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const needsReload = await work();
      if (needsReload === true) {
        await load();
      }
    } catch (e) {
      setError((e as Error).message);
      if (options?.reloadOnError !== false) {
        await load();
      }
    } finally {
      setBusy(false);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!accessToken) return;
    await action(async () => {
      const created = await ApiClient.community<Partial<CommunityPost>>(
        '/posts',
        accessToken,
        'POST',
        {
          title,
          content,
          category,
          ...(branch ? { branchId: branch } : {}),
        },
      );
      setTitle('');
      setContent('');
      setCreateOpen(false);
      const status = created?.moderationStatus;
      if (status === 'PUBLISHED') {
        setNotice('Post published.');
      } else if (status === 'PENDING') {
        setNotice('Post submitted and waiting for review.');
      } else if (status) {
        setNotice(`Post saved with status: ${formatEnumLabel(status)}.`);
      } else {
        setNotice('Post saved.');
      }
      const merged = mergeCreatedPost(postsRef.current, created, queue, user?.id);
      if (merged.applied) {
        postsRef.current = merged.posts;
        setPosts(merged.posts);
        if (queue) {
          setModCount(merged.posts.length);
          if (merged.otherCountInvalidated) setFeedCount(null);
        } else {
          setFeedCount(merged.posts.length);
          if (merged.otherCountInvalidated) setModCount(null);
        }
      } else if (merged.otherCountInvalidated) {
        if (queue) setFeedCount(null);
        else setModCount(null);
      }
      return merged.needsReload;
    });
  }

  useEffect(() => {
    setOpenCommentsId(null);
    setComments([]);
    setCommentCursor(null);
    setReplyTo(null);
    setComment('');
  }, [accessToken]);

  async function showComments(p: CommunityPost, before?: string) {
    if (!accessToken) return;
    const token = accessToken;
    await action(async () => {
      const page = await ApiClient.community<CommentPage>(
        `/posts/${p.id}/comments/browse${before ? `?before=${encodeURIComponent(before)}` : ''}`,
        token,
      ).catch((e) => {
        if (session.current === token) {
          setComments([]);
          setCommentCursor(null);
          setReplyTo(null);
        }
        throw e;
      });
      if (session.current !== token) return;
      setComments((current) =>
        before
          ? [...current, ...page.items.filter((c) => !current.some((old) => old.id === c.id))]
          : page.items,
      );
      setCommentCursor(page.nextBefore);
      setOpenCommentsId(p.id);
      if (!before) {
        setReplyTo(null);
        setComment('');
      }
    }, { reloadOnError: false });
  }

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading community">
        <Skeleton className="h-9 w-56" />
        <Skeleton className="h-48 w-full rounded-xl" />
      </PageContainer>
    );
  }
  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">Sign in to view the community.</Alert>
      </PageContainer>
    );
  }

  const tabs: TabItem<CommunityTab>[] = [
    { id: 'feed', label: 'Feed', count: feedCount, icon: Home },
    ...(canModerate
      ? [{ id: 'moderation' as const, label: 'Moderation', count: modCount, icon: ShieldAlert }]
      : []),
  ];

  const isCreateDirty = Boolean(title.trim() || content.trim());

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Community"
        title="Community"
        description="Family news, discussions, and moderation."
        actions={
          <>
            <Button variant="outline" size="sm" onClick={() => void load()} disabled={busy}>
              <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
              Refresh
            </Button>
            <Button variant="primary" size="sm" onClick={() => setCreateOpen(true)}>
              <Plus className="h-4 w-4" aria-hidden="true" />
              New post
            </Button>
          </>
        }
      />

      {error && (
        <ErrorState
          title="Community request failed"
          message={error}
          onRetry={() => void load()}
        />
      )}
      {notice && <Alert variant="success">{notice}</Alert>}

      <Tabs
        items={tabs}
        value={activeTab}
        onChange={setActiveTab}
        ariaLabel="Community sections"
      />

      <div
        role="tabpanel"
        id={`panel-${activeTab}`}
        aria-labelledby={`tab-${activeTab}`}
        className="space-y-4"
      >
        {loadingList ? (
          <div className="space-y-4" aria-label="Loading posts">
            <Skeleton className="h-40 w-full rounded-xl" />
            <Skeleton className="h-40 w-full rounded-xl" />
          </div>
        ) : !posts.length ? (
          <EmptyState
            icon={Home}
            title={queue ? 'Moderation queue is clear' : 'No posts yet'}
            description={
              queue
                ? 'Posts waiting for review or flagged by members will appear here.'
                : 'Start a conversation or share a family update using New post.'
            }
          />
        ) : (
          posts.map((p) => {
            const author = getPostAuthor(p);
            return (
              <Card key={p.id}>
                <CardContent>
                  <article aria-label={p.title} className="space-y-3">
                    <div className="flex flex-wrap items-start justify-between gap-2">
                      <div className="min-w-0">
                        <h2 className="break-words text-lg font-semibold text-slate-900">{p.title}</h2>
                        <div className="mt-1 flex flex-wrap items-center gap-2 text-xs text-slate-500">
                          {author && (
                            <span className="font-medium text-slate-700">{author}</span>
                          )}
                          <span>{formatDateTimeNepal(p.createdAt)}</span>
                          <Badge variant="neutral">{formatEnumLabel(p.category)}</Badge>
                          {p.audience && (
                            <span>{p.audience === 'RELATIVES' ? 'For relatives only' : 'For everyone in the app'}</span>
                          )}
                        </div>
                      </div>
                      <Badge
                        variant={
                          p.moderationStatus === 'PUBLISHED'
                            ? 'success'
                            : p.moderationStatus === 'REJECTED'
                            ? 'danger'
                            : 'warning'
                        }
                      >
                        {formatEnumLabel(p.moderationStatus)}
                      </Badge>
                    </div>

                    <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-slate-800">
                      {p.content}
                    </p>

                    {p.moderationOutcome && (
                      <p className="rounded-lg bg-slate-50 px-3 py-2 text-xs text-slate-700">
                        Moderation: {formatEnumLabel(p.moderationOutcome.decision)} ·{' '}
                        {p.moderationOutcome.notes}
                      </p>
                    )}
                    {p.locality && (
                      <p className="text-xs text-slate-700">
                        Approximate locality: {p.locality.district} · {p.locality.municipality}
                      </p>
                    )}
                    {p.contactPhone && (
                      <p className="text-xs text-slate-700">Shared contact: {p.contactPhone}</p>
                    )}
                    {p.escalated && (
                      <p className="text-xs font-medium text-amber-800">
                        Escalated: awaiting independent central review.
                      </p>
                    )}
                    {p.appealReason && (
                      <p className="text-xs text-slate-700">Appeal: {p.appealReason}</p>
                    )}

                    <div className="flex flex-wrap gap-2 border-t border-slate-100 pt-3">
                      {p.canAppeal && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={async () => {
                            const reason = await ask({ title: 'Appeal this decision', confirmLabel: 'Send appeal', reason: { label: 'Why should it be looked at again?', minLength: 5 } });
                            if (reason !== null) {
                              void action(async () => {
                                const updated = await ApiClient.community(
                                  `/posts/${p.id}/appeal`,
                                  accessToken,
                                  'POST',
                                  { version: p.version, reason },
                                );
                                setNotice('Appeal submitted for independent review.');
                                if (!queue) setModCount(null);
                                return !applyPostUpdate(p.id, updated);
                              });
                            }
                          }}
                        >
                          Appeal
                        </Button>
                      )}
                      {p.moderationStatus === 'PUBLISHED' && (
                        <>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            aria-pressed={p.isLiked}
                            onClick={() =>
                              void action(async () => {
                                const updated = await ApiClient.community(
                                  `/posts/${p.id}/like`,
                                  accessToken,
                                  'PUT',
                                  { liked: !p.isLiked },
                                );
                                return !applyPostUpdate(p.id, updated);
                              })
                            }
                          >
                            Like · {p.likesCount}
                          </Button>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            onClick={() => void showComments(p)}
                          >
                            Comments · {p.commentsCount}
                          </Button>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            onClick={() => {
                              setReport(p);
                              setNotes('');
                            }}
                          >
                            Report
                          </Button>
                        </>
                      )}
                      {p.canModerate && (p.moderationStatus === 'PENDING' || (p.moderationStatus === 'PUBLISHED' && (p.reportsCount ?? 0) > 0)) && (
                        <Button
                          size="sm"
                          variant="primary"
                          disabled={busy}
                          onClick={() => {
                            setReview(p);
                            setNotes('');
                          }}
                        >
                          Review
                        </Button>
                      )}
                      {p.canViewReports && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => void loadCase(p)}
                        >
                          Report evidence
                        </Button>
                      )}
                      {p.canEscalate && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={async () => {
                            const reason = await ask({ title: 'Send to the central reviewers', confirmLabel: 'Send', reason: { label: 'Why does it need them?', minLength: 5 } });
                            if (reason !== null) {
                              void action(async () => {
                                const updated = await ApiClient.community(
                                  `/posts/${p.id}/escalate`,
                                  accessToken,
                                  'POST',
                                  { version: p.version, reason },
                                );
                                setNotice('Escalated for independent central review.');
                                return !applyPostUpdate(p.id, updated);
                              });
                            }
                          }}
                        >
                          Escalate to central
                        </Button>
                      )}
                      {p.canEdit && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => {
                            setEditing(p);
                            setEditTitle(p.title);
                            setEditContent(p.content);
                            setEditReason('');
                          }}
                        >
                          Edit
                        </Button>
                      )}
                      {p.canViewRevisions && (
                        <>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            onClick={() =>
                              void action(async () => {
                                setRevisions(
                                  await ApiClient.community<Revision[]>(
                                    `/posts/${p.id}/revisions`,
                                    accessToken,
                                  ),
                                );
                                setHistoryPage(1);
                                setHistory(p);
                              }, { reloadOnError: false })
                            }
                          >
                            Revision history
                          </Button>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            onClick={() =>
                              void action(async () => {
                                setDecisionPage(
                                  await ApiClient.community<DecisionPage>(
                                    `/posts/${p.id}/moderation-history`,
                                    accessToken,
                                  ),
                                );
                                setDecisionPost(p);
                              }, { reloadOnError: false })
                            }
                          >
                            Moderation history
                          </Button>
                        </>
                      )}
                      {p.media && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => void downloadImage(p.id, p.media!)}
                        >
                          Download image
                        </Button>
                      )}
                      {p.media && p.canViewRevisions && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => void downloadImage(p.id, p.media!, 'original')}
                        >
                          Original image
                        </Button>
                      )}
                      {p.media && p.canEdit && (
                        <>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            onClick={() =>
                              void action(async () => {
                                await ApiClient.community(
                                  `/posts/${p.id}/media/${p.media!.assetId}/retry`,
                                  accessToken,
                                  'POST',
                                );
                                setNotice('Image processing scheduled.');
                              })
                            }
                          >
                            Retry image processing
                          </Button>
                          <Button
                            size="sm"
                            variant="danger"
                            disabled={busy}
                            onClick={async () => {
                              const reason = await ask({ title: 'Remove this image?', confirmLabel: 'Remove image', danger: true, ...(changesAreReviewed(p) ? { reason: { label: 'Why remove it?', minLength: 5 } } : {}) });
                              if (reason !== null) {
                                void action(async () => {
                                  const updated = await ApiClient.community(
                                    `/posts/${p.id}/media`,
                                    accessToken,
                                    'DELETE',
                                    { version: p.version, ...(reason ? { reason } : {}) },
                                  );
                                  return !applyPostUpdate(p.id, updated);
                                });
                              }
                            }}
                          >
                            Remove image
                          </Button>
                        </>
                      )}
                      {!p.media && p.canEdit && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => {
                            setMediaPost(p);
                            setImage(null);
                            setImageReason('');
                            setUploadBody(null);
                          }}
                        >
                          Add image
                        </Button>
                      )}
                      {p.canEdit && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => {
                            setSharingPost(p);
                            setDistrict(p.locality?.district || '');
                            setMunicipality(p.locality?.municipality || '');
                            setShareLocality(
                              p.sharing?.localityVisibility === 'VERIFIED_COMMUNITY',
                            );
                            setShareContact(p.sharing?.contactConsent === true);
                            setSharingReason('');
                          }}
                        >
                          Location/contact sharing
                        </Button>
                      )}
                      {p.canDelete && (
                        <Button
                          size="sm"
                          variant="danger"
                          disabled={busy}
                          onClick={async () => {
                            if ((await ask({ title: 'Remove this post?', confirmLabel: 'Remove post', danger: true })) !== null) {
                              void action(async () => {
                                await ApiClient.community(`/posts/${p.id}`, accessToken, 'DELETE');
                                removePostFromList(p.id);
                              });
                            }
                          }}
                        >
                          Remove
                        </Button>
                      )}
                    </div>

                    {p.canViewReports && (
                      <CommentCases
                        key={`${accessToken}:${p.id}`}
                        token={accessToken}
                        postId={p.id}
                        onCommentChanged={(delta) => {
                          updateCommentsCount(p.id, delta);
                          if (openCommentsId === p.id) {
                            void showComments(p);
                          }
                        }}
                      />
                    )}

                    {openCommentsId === p.id && (
                      <div className="space-y-3 border-t border-slate-200 pt-3">
                        <ul className="space-y-2">
                          {comments.map((c) => (
                            <li
                              key={c.id}
                              className="space-y-1.5 whitespace-pre-wrap break-words border-b border-slate-100 pb-2 text-sm"
                            >
                              {c.parentCommentId && (
                                <p className="text-xs text-slate-500">
                                  Reply to: {c.parentContent ?? 'Parent comment unavailable'}
                                </p>
                              )}
                              <p>{c.content}</p>
                              <div className="flex flex-wrap gap-2">
                                <Button
                                  size="sm"
                                  variant="outline"
                                  disabled={busy}
                                  aria-label={`Reply to comment: ${c.content}`}
                                  onClick={() => setReplyTo(c)}
                                >
                                  Reply
                                </Button>
                                <Button
                                  size="sm"
                                  variant="outline"
                                  disabled={busy}
                                  aria-label={`Report comment: ${c.content}`}
                                  onClick={async () => {
                                    const cat = await ask({
                                      title: 'Report this comment', confirmLabel: 'Next',
                                      choice: { label: 'What is wrong with it?', options: [['OTHER', 'Something else'], ['ABUSE', 'Abuse'], ['PRIVACY', 'Privacy'], ['SPAM', 'Spam']] },
                                    });
                                    if (cat === null) return;
                                    const reason = await ask({ title: 'Report this comment', confirmLabel: 'Send report', reason: { label: 'What happened?', minLength: 5 } });
                                    if (reason !== null) {
                                      void action(async () => {
                                        await ApiClient.community(
                                          `/posts/${p.id}/comments/${c.id}/flag`,
                                          accessToken,
                                          'POST',
                                          { category: cat, reason },
                                        );
                                        setNotice(
                                          'Comment report submitted for independent review.',
                                        );
                                      });
                                    }
                                  }}
                                >
                                  Report comment
                                </Button>
                                {c.canRemove && (
                                  <Button
                                    size="sm"
                                    variant="danger"
                                    disabled={busy}
                                    aria-label={`Remove comment: ${c.content}`}
                                    onClick={async () => {
                                      const reason = await ask({ title: 'Remove this comment? Replies remain.', confirmLabel: 'Remove comment', danger: true, reason: { label: 'Why remove it?', minLength: 5 } });
                                      if (reason !== null) {
                                        void action(async () => {
                                          const removed = await ApiClient.community<{ unchanged?: boolean }>(
                                            `/posts/${p.id}/comments/${c.id}`,
                                            accessToken,
                                            'DELETE',
                                            { reason },
                                          );
                                          const page = await ApiClient.community<CommentPage>(
                                            `/posts/${p.id}/comments/browse`,
                                            accessToken,
                                          );
                                          if (session.current !== accessToken) return;
                                          setComments(page.items);
                                          setCommentCursor(page.nextBefore);
                                          setReplyTo(null);
                                          if (removed?.unchanged !== true) {
                                            updateCommentsCount(p.id, -1);
                                          }
                                          setNotice('Comment removed.');
                                        });
                                      }
                                    }}
                                  >
                                    Remove comment
                                  </Button>
                                )}
                              </div>
                            </li>
                          ))}
                        </ul>
                        <p className="text-xs text-slate-600">
                          Newest comments first · {comments.length} loaded
                        </p>
                        <div className="flex flex-wrap gap-2">
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy || !commentCursor}
                            onClick={() => void showComments(p, commentCursor!)}
                          >
                            Older comments
                          </Button>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={busy}
                            onClick={() => void showComments(p)}
                          >
                            Latest comments
                          </Button>
                        </div>
                        <form
                          className="space-y-2"
                          onSubmit={(e) => {
                            e.preventDefault();
                            void action(async () => {
                              const created = await ApiClient.community<{ alreadyCreated?: boolean }>(
                                `/posts/${p.id}/comments`,
                                accessToken,
                                'POST',
                                {
                                  content: comment,
                                  ...(replyTo ? { parentCommentId: replyTo.id } : {}),
                                },
                              );
                              setComment('');
                              setReplyTo(null);
                              const page = await ApiClient.community<CommentPage>(
                                `/posts/${p.id}/comments/browse`,
                                accessToken,
                              );
                              if (session.current !== accessToken) return;
                              setComments(page.items);
                              setCommentCursor(page.nextBefore);
                              if (created?.alreadyCreated !== true) {
                                updateCommentsCount(p.id, 1);
                              }
                            });
                          }}
                        >
                          {replyTo && (
                            <div
                              role="status"
                              className="flex flex-wrap items-center gap-2 text-xs text-slate-700"
                            >
                              <p>Replying to: {replyTo.content}</p>
                              <Button
                                size="sm"
                                variant="ghost"
                                disabled={busy}
                                onClick={() => setReplyTo(null)}
                              >
                                Cancel reply
                              </Button>
                            </div>
                          )}
                          <Field label="Your comment" htmlFor={`comment-${p.id}`}>
                            <Textarea
                              id={`comment-${p.id}`}
                              required
                              maxLength={2000}
                              value={comment}
                              onChange={(e) => setComment(e.target.value)}
                            />
                          </Field>
                          <Button size="sm" variant="primary" type="submit" disabled={busy}>
                            Send comment
                          </Button>
                        </form>
                      </div>
                    )}
                  </article>
                </CardContent>
              </Card>
            );
          })
        )}
      </div>

      {/* Create Post Side Panel */}
      <Dialog
        open={createOpen}
        onClose={() => setCreateOpen(false)}
        title="New post"
        description="Share family news or start a discussion with your chosen audience."
        variant="drawer"
        size="lg"
        isDirty={isCreateDirty}
      >
        <form onSubmit={submit} className="space-y-4" aria-label="Create community post">
          <Field label="Title" htmlFor="post-title" required>
            <Input
              id="post-title"
              required
              maxLength={180}
              value={title}
              onChange={(e) => setTitle(e.target.value)}
            />
          </Field>
          <Field label="Message" htmlFor="post-message" required>
            <Textarea
              id="post-message"
              required
              maxLength={10000}
              value={content}
              onChange={(e) => setContent(e.target.value)}
              rows={5}
            />
          </Field>
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Category" htmlFor="post-category">
              <Select
                id="post-category"
                value={category}
                onChange={(e) => setCategory(e.target.value)}
              >
                <option value="DISCUSSION">Discussion</option>
                <option value="ANNOUNCEMENT">Announcement</option>
                <option value="RITUAL">Tradition</option>
                <option value="MEMORY">Memory</option>
                <option value="ACHIEVEMENT">Achievement</option>
                <option value="MISSING_PERSON">Missing person</option>
                <option value="PROPERTY_ROOM">Property / room</option>
                <option value="ASSISTANCE">Assistance</option>
                <option value="COMMUNITY_PROGRAM">Community program</option>
              </Select>
            </Field>
            <Field label="Audience" htmlFor="post-audience">
              <Select
                id="post-audience"
                value={branch}
                onChange={(e) => setBranch(e.target.value)}
              >
                <option value="">Community</option>
                {branches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {branchDisplayLabel(b)}
                  </option>
                ))}
              </Select>
            </Field>
          </div>
          <div className="flex justify-end gap-2 border-t border-slate-100 pt-4">
            <Button variant="outline" size="sm" onClick={() => setCreateOpen(false)}>
              Cancel
            </Button>
            <Button variant="primary" size="sm" type="submit" disabled={busy}>
              Post
            </Button>
          </div>
        </form>
      </Dialog>

      <CommunitySharingDialog
        post={sharingPost}
        accessToken={accessToken}
        busy={busy}
        error={error}
        district={district}
        municipality={municipality}
        shareLocality={shareLocality}
        shareContact={shareContact}
        sharingReason={sharingReason}
        setDistrict={setDistrict}
        setMunicipality={setMunicipality}
        setShareLocality={setShareLocality}
        setShareContact={setShareContact}
        setSharingReason={setSharingReason}
        onClose={() => setSharingPost(null)}
        onSuccess={(result) => {
          const post = sharingPost;
          setNotice(post && !changesAreReviewed(post) ? 'Sharing changes saved.' : 'Sharing changes sent for review.');
          setSharingPost(null);
          if (!post) return true;
          if (!queue && changesAreReviewed(post)) setModCount(null);
          return !applyPostUpdate(post.id, result);
        }}
        runAction={action}
      />

      <CommunityMediaDialog
        post={mediaPost}
        accessToken={accessToken}
        busy={busy}
        error={error}
        image={image}
        imageReason={imageReason}
        uploadBody={uploadBody}
        setImage={setImage}
        setImageReason={setImageReason}
        setUploadBody={setUploadBody}
        onClose={() => setMediaPost(null)}
        onSuccess={(result) => {
          const post = mediaPost;
          setNotice(post && !changesAreReviewed(post) ? 'Image added.' : 'Image sent for review.');
          setMediaPost(null);
          if (!post) return true;
          if (!queue && changesAreReviewed(post)) setModCount(null);
          return !applyPostUpdate(post.id, result);
        }}
        runAction={action}
      />

      <CommunityEditDialog
        post={editing}
        accessToken={accessToken}
        busy={busy}
        editTitle={editTitle}
        editContent={editContent}
        editReason={editReason}
        setEditTitle={setEditTitle}
        setEditContent={setEditContent}
        setEditReason={setEditReason}
        onClose={() => setEditing(null)}
        onSuccess={(result) => {
          const post = editing;
          setNotice(post && !changesAreReviewed(post) ? 'Changes saved.' : 'Changes sent for review.');
          setEditing(null);
          if (!post) return true;
          return !applyPostUpdate(post.id, result);
        }}
        runAction={action}
      />

      <CommunityHistoryDialog
        post={history}
        revisions={revisions}
        historyPage={historyPage}
        busy={busy}
        accessToken={accessToken}
        onClose={() => setHistory(null)}
        onSetRevisions={setRevisions}
        onSetPage={setHistoryPage}
        onDownload={(postId, m) => void downloadImage(postId, m)}
        runAction={action}
      />

      <CommunityDecisionDialog
        post={decisionPost}
        decisionPage={decisionPage}
        busy={busy}
        accessToken={accessToken}
        onClose={() => setDecisionPost(null)}
        onSetPage={setDecisionPage}
        runAction={action}
      />

      <CommunityCaseDialog
        post={casePost}
        casePage={casePage}
        caseCursor={caseCursor}
        busy={busy}
        error={error}
        onClose={() => setCasePost(null)}
        onLoadCase={(p, r, e) => void loadCase(p, r, e)}
      />

      <CommunityReviewReportDialog
        review={review}
        report={report}
        notes={notes}
        busy={busy}
        accessToken={accessToken}
        setNotes={setNotes}
        onClose={() => {
          setReview(null);
          setReport(null);
        }}
        onResolved={(postId, result, kind) => {
          if (queue) setFeedCount(null);
          else setModCount(null);
          if (kind === 'moderate') return applyPostUpdate(postId, result);
          setNotice('Report submitted.');
          return false;
        }}
        runAction={action}
      />
    </PageContainer>
  );
}
