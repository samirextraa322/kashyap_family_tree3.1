import type { CommunityPost } from './post-dialogs';

export interface PostListUpdateResult {
  applied: boolean;
  posts: CommunityPost[];
  otherCountInvalidated: boolean;
}

export interface CreatedPostResult {
  applied: boolean;
  posts: CommunityPost[];
  needsReload: boolean;
  otherCountInvalidated: boolean;
}

/**
 * Mirrors services/api/src/modules/community/community-feed-sql.ts:
 * - Feed (`queue === false`): non-deleted posts that are PUBLISHED, authored by the viewer, or moderated by the viewer.
 * - Moderation (`queue === true`): PENDING posts, or PUBLISHED posts with open reports (in moderated scope).
 * Returns `'reload'` when the payload does not contain enough information to decide safely.
 */
export function postBelongsInList(
  post: Partial<CommunityPost>,
  queue: boolean,
  viewerUserId?: string | null,
): boolean | 'reload' {
  const status = post.moderationStatus;
  if (typeof status !== 'string') return 'reload';
  if (status === 'DELETED') return false;

  if (queue) {
    if (status === 'PENDING') return true;
    if (status === 'REJECTED') return false;
    if (status === 'PUBLISHED') {
      if (typeof post.reportsCount !== 'number') return 'reload';
      if (Boolean(viewerUserId) && post.authorUserId === viewerUserId) return false;
      return post.reportsCount > 0;
    }
    return 'reload';
  }

  if (status === 'PUBLISHED') return true;
  const isAuthor =
    post.canEdit === true || (Boolean(viewerUserId) && post.authorUserId === viewerUserId);
  if (isAuthor || post.canViewRevisions === true) return true;
  if (post.canEdit === false && post.canViewRevisions === false) return false;
  return 'reload';
}

/**
 * Places a newly created post at the top of the Feed (matching created_at DESC).
 * For the Moderation queue, reloads so the server enforces branch/family moderation scope.
 */
export function mergeCreatedPost(
  prev: CommunityPost[],
  created: unknown,
  queue: boolean,
  viewerUserId?: string | null,
): CreatedPostResult {
  if (!created || typeof created !== 'object' || Array.isArray(created)) {
    return { applied: false, posts: prev, needsReload: true, otherCountInvalidated: false };
  }
  const candidate = created as Partial<CommunityPost> & { alreadyCreated?: boolean };
  if (
    typeof candidate.id !== 'string' ||
    !candidate.id ||
    typeof candidate.title !== 'string' ||
    typeof candidate.content !== 'string' ||
    typeof candidate.moderationStatus !== 'string'
  ) {
    return { applied: false, posts: prev, needsReload: true, otherCountInvalidated: false };
  }

  if (candidate.moderationStatus === 'DELETED') {
    return { applied: true, posts: prev.filter((item) => item.id !== candidate.id), needsReload: false, otherCountInvalidated: true };
  }

  if (queue) {
    if (candidate.moderationStatus === 'PENDING') {
      // Moderation queue scope is enforced per branch/family on the server.
      return { applied: false, posts: prev, needsReload: true, otherCountInvalidated: true };
    }
    return { applied: true, posts: prev, needsReload: false, otherCountInvalidated: true };
  }

  if (candidate.alreadyCreated === true && prev.some((item) => item.id === candidate.id)) {
    return { applied: true, posts: prev, needsReload: false, otherCountInvalidated: false };
  }

  const belongs = postBelongsInList(candidate, false, viewerUserId);
  if (belongs === 'reload') {
    return { applied: false, posts: prev, needsReload: true, otherCountInvalidated: false };
  }
  if (!belongs) {
    return { applied: true, posts: prev, needsReload: false, otherCountInvalidated: candidate.moderationStatus === 'PENDING' };
  }

  return {
    applied: true,
    posts: [candidate as CommunityPost, ...prev.filter((item) => item.id !== candidate.id)],
    needsReload: false,
    otherCountInvalidated: candidate.moderationStatus === 'PENDING',
  };
}

/**
 * Applies a server answer to a single post when the answer carries a real post patch.
 * Rejects `{ success: true }`, `{ version }`, `{ assetId, version }`, and `{ status: 'PENDING' }`
 * so the caller reloads the list instead of leaving stale fields or polluting the post object.
 */
export function applyPostPatch(
  prev: CommunityPost[],
  postId: string,
  answer: unknown,
  queue: boolean,
  viewerUserId?: string | null,
): PostListUpdateResult {
  if (!answer || typeof answer !== 'object' || Array.isArray(answer)) {
    return { applied: false, posts: prev, otherCountInvalidated: false };
  }
  const patch = answer as Partial<CommunityPost> & {
    changed?: boolean;
    reloaded?: boolean;
    unchanged?: boolean;
    reactionType?: string;
    authorUserId?: string;
  };
  if (patch.unchanged === true) {
    return { applied: true, posts: prev, otherCountInvalidated: false };
  }
  if (patch.changed === true || patch.reloaded === true) {
    return { applied: false, posts: prev, otherCountInvalidated: false };
  }

  // Reaction endpoint returns { likesCount, isLiked, reactionType }.
  if (
    typeof patch.likesCount === 'number' &&
    typeof patch.isLiked === 'boolean' &&
    typeof patch.moderationStatus !== 'string'
  ) {
    const idx = prev.findIndex((item) => item.id === postId);
    if (idx === -1) return { applied: false, posts: prev, otherCountInvalidated: false };
    const next = [...prev];
    next[idx] = { ...next[idx], likesCount: patch.likesCount, isLiked: patch.isLiked };
    return { applied: true, posts: next, otherCountInvalidated: false };
  }

  if (typeof patch.moderationStatus !== 'string') {
    return { applied: false, posts: prev, otherCountInvalidated: false };
  }

  const idx = prev.findIndex((item) => item.id === postId);
  const existing = idx === -1 ? undefined : prev[idx];
  const merged = existing ? { ...existing, ...patch } : (patch as CommunityPost);
  const stillHere = postBelongsInList(merged, queue, viewerUserId);
  if (stillHere === 'reload') {
    return { applied: false, posts: prev, otherCountInvalidated: false };
  }

  if (!stillHere) {
    return {
      applied: true,
      posts: prev.filter((item) => item.id !== postId),
      otherCountInvalidated: true,
    };
  }

  if (idx === -1) {
    return { applied: false, posts: prev, otherCountInvalidated: false };
  }

  const next = [...prev];
  next[idx] = merged;
  return {
    applied: true,
    posts: next,
    otherCountInvalidated: existing?.moderationStatus !== merged.moderationStatus,
  };
}

export function adjustPostCommentsCount(
  prev: CommunityPost[],
  postId: string,
  delta: number,
): CommunityPost[] {
  if (!delta) return prev;
  return prev.map((item) =>
    item.id === postId
      ? { ...item, commentsCount: Math.max(0, (item.commentsCount ?? 0) + delta) }
      : item,
  );
}
