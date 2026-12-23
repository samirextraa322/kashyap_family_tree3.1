'use client';

import { FormEvent, useCallback, useEffect, useRef, useState } from 'react';
import { RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { CommentCases } from './comment-cases';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  Field,
  Input,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../components/ui';

interface Media {
  assetId: string;
  mimeType: string;
  fileName: string;
}
interface Locality {
  district: string;
  municipality: string;
}
interface Sharing {
  localityVisibility: string;
  contactVisibility: string;
  contactConsent: boolean;
}
interface Post {
  canViewReports?: boolean;
  canEscalate?: boolean;
  escalated?: boolean;
  locality?: Locality;
  contactPhone?: string;
  sharing?: Sharing;
  media?: Media;
  id: string;
  title: string;
  content: string;
  category: string;
  moderationStatus: string;
  version: number;
  createdAt: string;
  likesCount: number;
  isLiked: boolean;
  commentsCount: number;
  canModerate: boolean;
  canDelete: boolean;
  canAppeal: boolean;
  moderationOutcome?: { decision: string; notes: string };
  appealReason?: string;
  canEdit: boolean;
  canViewRevisions: boolean;
  reportsCount?: number;
}
interface Revision {
  locality?: Locality;
  localityVisibility?: string;
  contactVisibility?: string;
  media?: Media[];
  version: number;
  title: string;
  content: string;
  category: string;
  reason: string;
  createdAt: string;
}
interface Decision {
  version: number;
  decision: string;
  notes: string;
  createdAt: string;
  appeal?: { reason: string; status: string; createdAt: string; resolvedAt: string | null };
}
interface DecisionPage {
  items: Decision[];
  nextBeforeVersion: number | null;
}
interface Evidence {
  sequence: string;
  reason: string;
  status: string;
  reportedVersion?: number | null;
  submittedVersion?: number;
  reviewNotes?: string | null;
  createdAt: string;
  resolvedAt: string | null;
}
interface CasePage {
  version: number;
  reports: { items: Evidence[]; nextBefore: string | null };
  escalations: { items: Evidence[]; nextBefore: string | null };
}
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

export default function CommunityPage() {
  const { accessToken, user, isLoading } = useAuth();
  const session = useRef(accessToken);
  session.current = accessToken;
  const [posts, setPosts] = useState<Post[]>([]);
  const [branches, setBranches] = useState<
    Array<{ id: string; nameNepali?: string; nameEnglish?: string; name_nepali?: string; code?: string }>
  >([]);
  const [queue, setQueue] = useState(false);
  const [title, setTitle] = useState('');
  const [content, setContent] = useState('');
  const [category, setCategory] = useState('DISCUSSION');
  const [branch, setBranch] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [open, setOpen] = useState<string | null>(null);
  const [comments, setComments] = useState<Comment[]>([]);
  const [comment, setComment] = useState('');
  const [commentCursor, setCommentCursor] = useState<string | null>(null);
  const [replyTo, setReplyTo] = useState<Comment | null>(null);
  const [review, setReview] = useState<Post | null>(null);
  const [notes, setNotes] = useState('');
  const [report, setReport] = useState<Post | null>(null);
  const [editing, setEditing] = useState<Post | null>(null);
  const [editTitle, setEditTitle] = useState('');
  const [editContent, setEditContent] = useState('');
  const [editReason, setEditReason] = useState('');
  const [history, setHistory] = useState<Post | null>(null);
  const [revisions, setRevisions] = useState<Revision[]>([]);
  const [historyPage, setHistoryPage] = useState(1);
  const [decisionPost, setDecisionPost] = useState<Post | null>(null);
  const [decisionPage, setDecisionPage] = useState<DecisionPage>({
    items: [],
    nextBeforeVersion: null,
  });
  const [casePost, setCasePost] = useState<Post | null>(null);
  const [casePage, setCasePage] = useState<CasePage | null>(null);
  const [caseCursor, setCaseCursor] = useState({ report: '', escalation: '' });

  async function loadCase(p: Post, reportCursor = '', escalation = '') {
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
    });
  }

  const [mediaPost, setMediaPost] = useState<Post | null>(null);
  const [image, setImage] = useState<File | null>(null);
  const [imageReason, setImageReason] = useState('');
  const [uploadBody, setUploadBody] = useState<Record<string, unknown> | null>(null);
  const [sharingPost, setSharingPost] = useState<Post | null>(null);
  const [district, setDistrict] = useState('');
  const [municipality, setMunicipality] = useState('');
  const [shareLocality, setShareLocality] = useState(false);
  const [shareContact, setShareContact] = useState(false);
  const [sharingReason, setSharingReason] = useState('');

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
    });
  }

  const load = useCallback(async () => {
    if (!accessToken) return;
    try {
      setPosts(await ApiClient.community<Post[]>(`/posts?queue=${queue}`, accessToken));
      setError('');
    } catch (e) {
      setError((e as Error).message);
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

  async function action(work: () => Promise<void>) {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      await work();
      await load();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!accessToken) return;
    await action(async () => {
      await ApiClient.community('/posts', accessToken, 'POST', {
        title,
        content,
        category,
        ...(branch ? { branchId: branch } : {}),
      });
      setTitle('');
      setContent('');
      setNotice('Submitted for independent moderation.');
    });
  }

  useEffect(() => {
    setOpen(null);
    setComments([]);
    setCommentCursor(null);
    setReplyTo(null);
    setComment('');
  }, [accessToken]);

  async function showComments(p: Post, before?: string) {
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
        before ? [...current, ...page.items.filter((c) => !current.some((old) => old.id === c.id))] : page.items,
      );
      setCommentCursor(page.nextBefore);
      setOpen(p.id);
      if (!before) {
        setReplyTo(null);
        setComment('');
      }
    });
  }

  if (isLoading) {
    return (
      <div className="max-w-4xl space-y-4">
        <Skeleton className="h-8 w-56" />
        <Skeleton className="h-48 w-full" />
      </div>
    );
  }
  if (!accessToken) {
    return <Alert variant="info">Sign in to view the community.</Alert>;
  }

  return (
    <section className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="Community"
        title="Community"
        description="Family news, discussions, and independent moderation."
      />

      {error && <Alert variant="error">{error}</Alert>}
      {notice && <Alert variant="success">{notice}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>Create community post</CardTitle>
        </CardHeader>
        <CardContent>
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
                rows={4}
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
                      {b.nameEnglish || b.name_nepali || b.nameNepali || b.code}
                    </option>
                  ))}
                </Select>
              </Field>
            </div>
            <Button variant="primary" type="submit" disabled={busy}>
              Submit for review
            </Button>
          </form>
        </CardContent>
      </Card>

      <div className="flex flex-wrap gap-2">
        <Button
          size="sm"
          variant={!queue ? 'primary' : 'outline'}
          onClick={() => setQueue(false)}
          aria-pressed={!queue}
        >
          Feed
        </Button>
        {user?.roles.some((r) =>
          ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'BRANCH_ADMIN', 'COMMUNITY_MODERATOR'].includes(r),
        ) && (
          <Button
            size="sm"
            variant={queue ? 'primary' : 'outline'}
            onClick={() => setQueue(true)}
            aria-pressed={queue}
          >
            Moderation queue
          </Button>
        )}
        <Button size="sm" variant="outline" onClick={() => void load()}>
          <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
          Refresh
        </Button>
      </div>

      {!posts.length && (
        <EmptyState
          title="No posts yet"
          description="Submitted and published posts will appear here."
        />
      )}

      {posts.map((p) => (
        <Card key={p.id}>
          <CardContent>
            <article aria-label={p.title} className="space-y-3">
              <div className="flex flex-wrap items-start justify-between gap-2">
                <h2 className="text-lg font-semibold text-slate-900">{p.title}</h2>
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
              <p className="whitespace-pre-wrap break-words text-sm text-slate-800">{p.content}</p>
              <p className="text-xs text-slate-500">
                {new Date(p.createdAt).toLocaleString()} · {formatEnumLabel(p.category)}
              </p>
              {p.moderationOutcome && (
                <p className="text-xs text-slate-700">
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
              {p.appealReason && <p className="text-xs text-slate-700">Appeal: {p.appealReason}</p>}

              <div className="flex flex-wrap gap-2 pt-1">
                {p.canAppeal && (
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={busy}
                    onClick={() => {
                      const reason = window.prompt('Appeal reason (at least 5 characters)');
                      if (reason) {
                        void action(async () => {
                          await ApiClient.community(`/posts/${p.id}/appeal`, accessToken, 'POST', {
                            version: p.version,
                            reason,
                          });
                          setNotice('Appeal submitted for independent review.');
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
                          await ApiClient.community(`/posts/${p.id}/like`, accessToken, 'PUT', {
                            liked: !p.isLiked,
                          });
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
                {p.canModerate && p.moderationStatus === 'PENDING' && (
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
                    onClick={() => {
                      const reason = window.prompt('Escalation reason (at least 5 characters)');
                      if (reason) {
                        void action(async () => {
                          await ApiClient.community(
                            `/posts/${p.id}/escalate`,
                            accessToken,
                            'POST',
                            { version: p.version, reason },
                          );
                          setNotice('Escalated for independent central review.');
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
                        })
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
                        })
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
                      onClick={() => {
                        const reason = window.prompt('Image removal reason (at least 5 characters)');
                        if (reason) {
                          void action(async () => {
                            await ApiClient.community(`/posts/${p.id}/media`, accessToken, 'DELETE', {
                              version: p.version,
                              reason,
                            });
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
                      setShareLocality(p.sharing?.localityVisibility === 'VERIFIED_COMMUNITY');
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
                    onClick={() => {
                      if (window.confirm('Remove this post?')) {
                        void action(async () => {
                          await ApiClient.community(`/posts/${p.id}`, accessToken, 'DELETE');
                        });
                      }
                    }}
                  >
                    Remove
                  </Button>
                )}
              </div>

              {p.canViewReports && (
                <CommentCases key={`${accessToken}:${p.id}`} token={accessToken} postId={p.id} />
              )}

              {open === p.id && (
                <div className="space-y-3 border-t border-slate-200 pt-3">
                  <ul className="space-y-2">
                    {comments.map((c) => (
                      <li
                        key={c.id}
                        className="space-y-1.5 border-b border-slate-100 pb-2 text-sm whitespace-pre-wrap"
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
                            onClick={() => {
                              const cat = window.prompt(
                                'Report category: ABUSE, PRIVACY, SPAM or OTHER',
                                'OTHER',
                              );
                              if (!cat) return;
                              const reason = window.prompt(
                                'Comment report reason (at least 5 characters)',
                              );
                              if (reason) {
                                void action(async () => {
                                  await ApiClient.community(
                                    `/posts/${p.id}/comments/${c.id}/flag`,
                                    accessToken,
                                    'POST',
                                    { category: cat, reason },
                                  );
                                  setNotice('Comment report submitted for independent review.');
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
                              onClick={() => {
                                const reason = window.prompt(
                                  'Comment removal reason (at least 5 characters). The comment is removed from the conversation; replies remain.',
                                );
                                if (reason) {
                                  void action(async () => {
                                    await ApiClient.community(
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
                        await ApiClient.community(`/posts/${p.id}/comments`, accessToken, 'POST', {
                          content: comment,
                          ...(replyTo ? { parentCommentId: replyTo.id } : {}),
                        });
                        setComment('');
                        setReplyTo(null);
                        const page = await ApiClient.community<CommentPage>(
                          `/posts/${p.id}/comments/browse`,
                          accessToken,
                        );
                        if (session.current !== accessToken) return;
                        setComments(page.items);
                        setCommentCursor(page.nextBefore);
                      });
                    }}
                  >
                    {replyTo && (
                      <div role="status" className="flex flex-wrap items-center gap-2 text-xs text-slate-700">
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
      ))}

      {sharingPost && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Community location and contact sharing"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <form
            className="max-h-[90vh] w-full max-w-lg space-y-3 overflow-y-auto rounded-xl bg-white p-6 shadow-xl"
            onSubmit={(e) => {
              e.preventDefault();
              void action(async () => {
                await ApiClient.community(`/posts/${sharingPost.id}/sharing`, accessToken, 'PUT', {
                  version: sharingPost.version,
                  reason: sharingReason,
                  locality: district.trim() || municipality.trim() ? { district, municipality } : null,
                  localityVisibility: shareLocality ? 'VERIFIED_COMMUNITY' : 'PRIVATE',
                  contactVisibility: shareContact ? 'VERIFIED_COMMUNITY' : 'PRIVATE',
                  contactConsent: shareContact,
                });
                setSharingPost(null);
                setNotice('Sharing changes submitted for independent review.');
              });
            }}
          >
            <h2 className="text-lg font-semibold text-slate-900">Location/contact sharing</h2>
            {error && <Alert variant="error">{error}</Alert>}
            <p className="text-xs text-slate-600">
              Use district and municipality names only. Do not enter a street address, house number,
              or coordinates. Private locality is visible only to you and scoped moderators.
            </p>
            <Field label="District" htmlFor="share-district">
              <Input
                id="share-district"
                aria-label="Community district"
                maxLength={80}
                value={district}
                onChange={(e) => setDistrict(e.target.value)}
              />
            </Field>
            <Field label="Municipality" htmlFor="share-municipality">
              <Input
                id="share-municipality"
                aria-label="Community municipality"
                maxLength={80}
                value={municipality}
                onChange={(e) => setMunicipality(e.target.value)}
              />
            </Field>
            <label className="flex items-start gap-2 text-sm text-slate-700">
              <input
                type="checkbox"
                checked={shareLocality}
                onChange={(e) => setShareLocality(e.target.checked)}
                className="mt-1"
              />
              <span>Share approximate locality with verified post readers</span>
            </label>
            <label className="flex items-start gap-2 text-sm text-slate-700">
              <input
                type="checkbox"
                checked={shareContact}
                onChange={(e) => setShareContact(e.target.checked)}
                className="mt-1"
              />
              <span>I consent to share my verified phone with verified post readers</span>
            </label>
            <p className="text-xs text-slate-600">
              Location/contact sharing also requires the corresponding current profile
              address/contact setting to allow the verified community, an active account, and an
              established adult profile. Numbers are never copied into revision history. Changes
              require independent review.
            </p>
            <Field label="Sharing change reason" htmlFor="share-reason" required>
              <Textarea
                id="share-reason"
                aria-label="Sharing change reason"
                required
                minLength={5}
                maxLength={1000}
                value={sharingReason}
                onChange={(e) => setSharingReason(e.target.value)}
              />
            </Field>
            <div className="flex flex-wrap gap-2">
              <Button
                variant="primary"
                size="sm"
                type="submit"
                disabled={busy || sharingReason.trim().length < 5}
              >
                Save sharing for review
              </Button>
              <Button
                variant="outline"
                size="sm"
                disabled={busy}
                onClick={() => setSharingPost(null)}
              >
                Cancel sharing changes
              </Button>
            </div>
          </form>
        </div>
      )}

      {mediaPost && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Add community image"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <form
            className="w-full max-w-lg space-y-3 rounded-xl bg-white p-6 shadow-xl"
            onSubmit={(e) => {
              e.preventDefault();
              void action(async () => {
                let body = uploadBody;
                if (!body) {
                  if (
                    !image ||
                    image.size > 5 * 1024 * 1024 ||
                    !['image/png', 'image/jpeg', 'image/webp'].includes(image.type)
                  ) {
                    throw new Error('Choose PNG, JPEG or WebP up to 5 MB');
                  }
                  const dataBase64 = await new Promise<string>((resolve, reject) => {
                    const reader = new FileReader();
                    reader.onload = () => resolve(String(reader.result).split(',')[1]);
                    reader.onerror = () => reject(new Error('Unable to read image'));
                    reader.readAsDataURL(image);
                  });
                  body = {
                    version: mediaPost.version,
                    reason: imageReason,
                    clientUploadId: crypto.randomUUID(),
                    mimeType: image.type,
                    dataBase64,
                  };
                  setUploadBody(body);
                }
                await ApiClient.community(`/posts/${mediaPost.id}/media`, accessToken, 'POST', body);
                setMediaPost(null);
                setNotice('Image submitted for independent review.');
              });
            }}
          >
            <h2 className="text-lg font-semibold text-slate-900">Add community image</h2>
            {error && <Alert variant="error">{error}</Alert>}
            <p className="text-xs text-slate-600">
              PNG, JPEG or WebP, up to 5 MB. Image changes require independent review. Feed
              downloads remove image metadata.
            </p>
            <Field label="Image" htmlFor="community-image-file">
              <input
                id="community-image-file"
                aria-label="Community image file"
                type="file"
                accept="image/png,image/jpeg,image/webp"
                disabled={busy || !!uploadBody}
                onChange={(e) => setImage(e.target.files?.[0] || null)}
                className="block text-sm"
              />
            </Field>
            <Field label="Image change reason" htmlFor="community-image-reason" required>
              <Textarea
                id="community-image-reason"
                aria-label="Image change reason"
                required
                minLength={5}
                maxLength={1000}
                disabled={busy || !!uploadBody}
                value={imageReason}
                onChange={(e) => setImageReason(e.target.value)}
              />
            </Field>
            <div className="flex flex-wrap gap-2">
              <Button
                variant="primary"
                size="sm"
                type="submit"
                disabled={busy || (!uploadBody && (!image || imageReason.trim().length < 5))}
              >
                {uploadBody ? 'Retry image upload' : 'Submit image for review'}
              </Button>
              <Button
                variant="outline"
                size="sm"
                disabled={busy}
                onClick={() => setMediaPost(null)}
              >
                Cancel image upload
              </Button>
            </div>
          </form>
        </div>
      )}

      {editing && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Edit community post"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <form
            className="w-full max-w-lg space-y-3 rounded-xl bg-white p-6 shadow-xl"
            onSubmit={(e) => {
              e.preventDefault();
              void action(async () => {
                await ApiClient.community(`/posts/${editing.id}`, accessToken, 'PUT', {
                  title: editTitle,
                  content: editContent,
                  category: editing.category,
                  version: editing.version,
                  reason: editReason,
                });
                setEditing(null);
                setNotice('Changes submitted for independent moderation.');
              });
            }}
          >
            <h2 className="text-lg font-semibold text-slate-900">Edit post</h2>
            <p className="text-xs text-slate-600">
              Changes require independent review before publication.
            </p>
            <Field label="Title" htmlFor="edit-post-title" required>
              <Input
                id="edit-post-title"
                required
                maxLength={180}
                value={editTitle}
                onChange={(e) => setEditTitle(e.target.value)}
              />
            </Field>
            <Field label="Message" htmlFor="edit-post-message" required>
              <Textarea
                id="edit-post-message"
                aria-label="Edit message"
                required
                maxLength={10000}
                value={editContent}
                onChange={(e) => setEditContent(e.target.value)}
              />
            </Field>
            <Field label="Edit reason" htmlFor="edit-post-reason" required>
              <Textarea
                id="edit-post-reason"
                required
                minLength={5}
                maxLength={1000}
                value={editReason}
                onChange={(e) => setEditReason(e.target.value)}
              />
            </Field>
            <div className="flex flex-wrap gap-2">
              <Button
                variant="primary"
                size="sm"
                type="submit"
                disabled={busy || editReason.trim().length < 5}
              >
                Save for review
              </Button>
              <Button variant="outline" size="sm" disabled={busy} onClick={() => setEditing(null)}>
                Cancel
              </Button>
            </div>
          </form>
        </div>
      )}

      {history && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Community revision history"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <div className="max-h-[85vh] w-full max-w-lg space-y-3 overflow-auto rounded-xl bg-white p-6 shadow-xl">
            <h2 className="text-lg font-semibold text-slate-900">Revision history</h2>
            <p className="text-xs text-slate-600">
              Content versions are retained for review. Older edits before history was enabled are
              unavailable.
            </p>
            {revisions.map((r) => (
              <section key={r.version} className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm">
                <h3 className="font-semibold text-slate-900">
                  Version {r.version} · {r.title}
                </h3>
                <p className="whitespace-pre-wrap break-words">{r.content}</p>
                <p className="text-xs text-slate-500">
                  {formatEnumLabel(r.category)} · {new Date(r.createdAt).toLocaleString()}
                </p>
                <p className="text-xs text-slate-700">Reason: {r.reason}</p>
                {r.locality && (
                  <p className="text-xs text-slate-700">
                    Locality: {r.locality.district} · {r.locality.municipality} ·{' '}
                    {formatEnumLabel(r.localityVisibility)}
                  </p>
                )}
                <p className="text-xs text-slate-700">
                  Contact sharing: {formatEnumLabel(r.contactVisibility)}
                </p>
                {r.media?.map((m) => (
                  <Button
                    key={m.assetId}
                    size="sm"
                    variant="outline"
                    disabled={busy}
                    onClick={() => void downloadImage(history.id, m)}
                  >
                    Revision image
                  </Button>
                ))}
              </section>
            ))}
            <div className="flex flex-wrap gap-2">
              <Button
                size="sm"
                variant="outline"
                disabled={busy || historyPage === 1}
                onClick={() =>
                  void action(async () => {
                    setRevisions(
                      await ApiClient.community<Revision[]>(
                        `/posts/${history.id}/revisions?page=${historyPage - 1}`,
                        accessToken,
                      ),
                    );
                    setHistoryPage(historyPage - 1);
                  })
                }
              >
                Newer versions
              </Button>
              <Button
                size="sm"
                variant="outline"
                disabled={busy || revisions.length < 50}
                onClick={() =>
                  void action(async () => {
                    setRevisions(
                      await ApiClient.community<Revision[]>(
                        `/posts/${history.id}/revisions?page=${historyPage + 1}`,
                        accessToken,
                      ),
                    );
                    setHistoryPage(historyPage + 1);
                  })
                }
              >
                Older versions
              </Button>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => setHistory(null)}>
                Close history
              </Button>
            </div>
          </div>
        </div>
      )}

      {decisionPost && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Community moderation history"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <div className="max-h-[85vh] w-full max-w-lg space-y-3 overflow-auto rounded-xl bg-white p-6 shadow-xl">
            <h2 className="text-lg font-semibold text-slate-900">Moderation history</h2>
            {!decisionPage.items.length && (
              <p className="text-sm text-slate-600">No recorded decisions.</p>
            )}
            {decisionPage.items.map((d) => (
              <section key={d.version} className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm">
                <h3 className="font-semibold text-slate-900">
                  Version {d.version} · {formatEnumLabel(d.decision)}
                </h3>
                <p className="whitespace-pre-wrap break-words">{d.notes}</p>
                <p className="text-xs text-slate-500">{new Date(d.createdAt).toLocaleString()}</p>
                {d.appeal && (
                  <div className="border-t border-slate-100 pt-1 text-xs">
                    <p className="font-medium">Appeal: {formatEnumLabel(d.appeal.status)}</p>
                    <p className="whitespace-pre-wrap break-words">{d.appeal.reason}</p>
                    <p className="text-slate-500">
                      {new Date(d.appeal.createdAt).toLocaleString()}
                      {d.appeal.resolvedAt && ` · ${new Date(d.appeal.resolvedAt).toLocaleString()}`}
                    </p>
                  </div>
                )}
              </section>
            ))}
            <div className="flex flex-wrap gap-2">
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() =>
                  void action(async () =>
                    setDecisionPage(
                      await ApiClient.community<DecisionPage>(
                        `/posts/${decisionPost.id}/moderation-history`,
                        accessToken,
                      ),
                    ),
                  )
                }
              >
                Latest decisions
              </Button>
              <Button
                size="sm"
                variant="outline"
                disabled={busy || decisionPage.nextBeforeVersion === null}
                onClick={() =>
                  void action(async () =>
                    setDecisionPage(
                      await ApiClient.community<DecisionPage>(
                        `/posts/${decisionPost.id}/moderation-history?beforeVersion=${decisionPage.nextBeforeVersion}`,
                        accessToken,
                      ),
                    ),
                  )
                }
              >
                Older decisions
              </Button>
              <Button
                size="sm"
                variant="ghost"
                disabled={busy}
                onClick={() => setDecisionPost(null)}
              >
                Close moderation history
              </Button>
            </div>
          </div>
        </div>
      )}

      {casePost && casePage && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Community report evidence"
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <div className="max-h-[85vh] w-full max-w-lg space-y-3 overflow-auto rounded-xl bg-white p-6 shadow-xl">
            <h2 className="text-lg font-semibold text-slate-900">Report evidence</h2>
            {error && <Alert variant="error">{error}</Alert>}
            <p className="text-xs text-slate-600">
              Current post version: {casePage.version}. Reporter identities are private. Earlier
              reports may concern an older content version; inspect revision and moderation history
              before deciding.
            </p>
            <h3 className="text-sm font-semibold text-slate-900">Reports</h3>
            {!casePage.reports.items.length && (
              <p className="text-sm text-slate-600">No recorded reports.</p>
            )}
            {casePage.reports.items.map((r) => (
              <section key={r.sequence} className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm">
                <p className="text-xs font-medium">
                  {formatEnumLabel(r.status)} · Reported version:{' '}
                  {r.reportedVersion ?? 'Unavailable for historical report'}
                </p>
                <p className="whitespace-pre-wrap break-words">{r.reason}</p>
                <p className="text-xs text-slate-500">{new Date(r.createdAt).toLocaleString()}</p>
                {r.reviewNotes && <p className="text-xs">Resolution: {r.reviewNotes}</p>}
              </section>
            ))}
            <Button
              size="sm"
              variant="outline"
              disabled={busy || !casePage.reports.nextBefore}
              onClick={() => void loadCase(casePost, casePage.reports.nextBefore!, caseCursor.escalation)}
            >
              Older reports
            </Button>
            <h3 className="text-sm font-semibold text-slate-900">Central escalations</h3>
            {!casePage.escalations.items.length && (
              <p className="text-sm text-slate-600">No recorded escalations.</p>
            )}
            {casePage.escalations.items.map((r) => (
              <section key={r.sequence} className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm">
                <p className="text-xs font-medium">
                  {formatEnumLabel(r.status)} · Submitted version: {r.submittedVersion}
                </p>
                <p className="whitespace-pre-wrap break-words">{r.reason}</p>
                <p className="text-xs text-slate-500">{new Date(r.createdAt).toLocaleString()}</p>
              </section>
            ))}
            <div className="flex flex-wrap gap-2">
              <Button
                size="sm"
                variant="outline"
                disabled={busy || !casePage.escalations.nextBefore}
                onClick={() => void loadCase(casePost, caseCursor.report, casePage.escalations.nextBefore!)}
              >
                Older escalations
              </Button>
              <Button size="sm" variant="outline" disabled={busy} onClick={() => void loadCase(casePost)}>
                Latest evidence
              </Button>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => setCasePost(null)}>
                Close report evidence
              </Button>
            </div>
          </div>
        </div>
      )}

      {(review || report) && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label={review ? 'Review community post' : 'Report community post'}
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
        >
          <div className="w-full max-w-lg space-y-4 rounded-xl bg-white p-6 shadow-xl">
            <h2 className="text-lg font-semibold text-slate-900">{(review || report)?.title}</h2>
            <Field label="Reason / notes" htmlFor="review-report-notes" required>
              <Textarea
                id="review-report-notes"
                value={notes}
                onChange={(e) => setNotes(e.target.value)}
                minLength={5}
                maxLength={1000}
              />
            </Field>
            <div className="flex flex-wrap gap-2">
              {review ? (
                (['PUBLISHED', 'REJECTED'] as const).map((decision) => (
                  <Button
                    key={decision}
                    size="sm"
                    variant={decision === 'PUBLISHED' ? 'primary' : 'danger'}
                    disabled={busy || notes.trim().length < 5}
                    onClick={() =>
                      void action(async () => {
                        await ApiClient.community(`/posts/${review.id}/moderate`, accessToken, 'POST', {
                          decision,
                          notes,
                          version: review.version,
                        });
                        setReview(null);
                      })
                    }
                  >
                    {decision === 'PUBLISHED' ? 'Publish' : 'Reject'}
                  </Button>
                ))
              ) : (
                <Button
                  size="sm"
                  variant="primary"
                  disabled={busy || notes.trim().length < 5}
                  onClick={() =>
                    void action(async () => {
                      await ApiClient.community(`/posts/${report!.id}/flag`, accessToken, 'POST', {
                        reason: notes,
                      });
                      setReport(null);
                    })
                  }
                >
                  Submit report
                </Button>
              )}
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() => {
                  setReview(null);
                  setReport(null);
                }}
              >
                Cancel
              </Button>
            </div>
          </div>
        </div>
      )}
    </section>
  );
}
