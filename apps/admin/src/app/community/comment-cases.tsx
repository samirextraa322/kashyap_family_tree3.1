'use client';

import { useState } from 'react';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import { Alert, Button } from '../../components/ui';
import { useAsk } from '../../components/confirm';

interface CommentCase {
  sequence: string;
  commentId: string;
  content: string;
  category: string;
  reason: string;
  status: string;
  reviewNotes?: string | null;
  removed?: boolean;
  removalKind?: string;
  moderationVersion?: number;
  canRestore?: boolean;
}

export function CommentCases({
  token,
  postId,
  onCommentChanged,
}: {
  token: string;
  postId: string;
  onCommentChanged?: (delta: number) => void;
}) {
  const ask = useAsk();
  const [page, setPage] = useState<{ items: CommentCase[]; nextBefore: string | null } | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  async function load(before?: string) {
    setBusy(true);
    setError('');
    try {
      setPage(
        await ApiClient.community(
          `/posts/${postId}/comment-reports${before ? `?before=${encodeURIComponent(before)}` : ''}`,
          token,
        ),
      );
    } catch (e) {
      setPage(null);
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function review(sequence: string, decision: string) {
    const notes = await ask({ title: 'Comment review', confirmLabel: 'Save review', reason: { label: 'Your notes', minLength: 5 } });
    if (notes === null) return;
    setBusy(true);
    setError('');
    try {
      await ApiClient.community(
        `/posts/${postId}/comment-reports/${sequence}/review`,
        token,
        'POST',
        { decision, notes },
      );
      if (decision === 'REMOVE') {
        onCommentChanged?.(-1);
      }
      await load();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function restore(c: CommentCase) {
    const reason = await ask({ title: 'Restore this comment?', confirmLabel: 'Restore comment', reason: { label: 'Why restore it?', minLength: 5 } });
    if (reason === null) return;
    setBusy(true);
    setError('');
    try {
      await ApiClient.community(`/posts/${postId}/comments/${c.commentId}/restore`, token, 'POST', {
        version: c.moderationVersion,
        reason,
      });
      onCommentChanged?.(1);
      await load();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <details className="rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm">
      <summary className="flex min-h-[44px] cursor-pointer items-center font-medium text-slate-900 sm:min-h-0">Comment report cases</summary>
      <div className="mt-3 space-y-3">
        <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
          Load latest comment cases
        </Button>
        {error && <Alert variant="error">{error}</Alert>}
        {page && (
          <>
            <ul className="space-y-2">
              {page.items.map((c) => (
                <li key={c.sequence} className="space-y-1.5 rounded-lg border border-slate-200 bg-white p-3">
                  <p className="break-words">{c.content}</p>
                  <p className="text-xs text-slate-600">
                    {formatEnumLabel(c.category)} · {c.reason}
                  </p>
                  <p className="text-xs text-slate-600">
                    {formatEnumLabel(c.status)} {c.reviewNotes ? `· ${c.reviewNotes}` : ''}
                  </p>
                  {c.removed && (
                    <p className="text-xs text-red-700">
                      Removal: {formatEnumLabel(c.removalKind)} · version {c.moderationVersion}
                    </p>
                  )}
                  <div className="flex flex-wrap gap-2">
                    {c.canRestore && (
                      <Button size="sm" variant="outline" disabled={busy} onClick={() => void restore(c)}>
                        Restore comment
                      </Button>
                    )}
                    {c.status === 'OPEN' && !c.removed && (
                      <>
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={busy}
                          onClick={() => void review(c.sequence, 'KEEP')}
                        >
                          Keep comment
                        </Button>
                        <Button
                          size="sm"
                          variant="danger"
                          disabled={busy}
                          onClick={() => void review(c.sequence, 'REMOVE')}
                        >
                          Remove reported comment
                        </Button>
                      </>
                    )}
                  </div>
                </li>
              ))}
            </ul>
            {!page.items.length && (
              <p className="text-xs text-slate-600">No eligible comment cases.</p>
            )}
            <Button
              size="sm"
              variant="outline"
              disabled={busy || !page.nextBefore}
              onClick={() => void load(page.nextBefore!)}
            >
              Older comment cases
            </Button>
          </>
        )}
      </div>
    </details>
  );
}
