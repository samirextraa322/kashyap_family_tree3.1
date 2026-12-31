'use client';

import {
  Alert,
  Button,
  Dialog,
  Field,
  FilePicker,
  Input,
  Textarea,
} from '../../components/ui';
import { ApiClient } from '../../lib/api-client';
import { formatDateTimeNepal, formatEnumLabel } from '../../lib/format';

export interface Media {
  assetId: string;
  mimeType: string;
  fileName: string;
}
export interface Locality {
  district: string;
  municipality: string;
}
export interface Sharing {
  localityVisibility: string;
  contactVisibility: string;
  contactConsent: boolean;
}
/** A change waits for a check unless the server says it does not. */
export const changesAreReviewed = (post: CommunityPost) => post.changesAreReviewed !== false;

export interface CommunityPost {
  authorUserId?: string;
  authorName?: string;
  author?: { name?: string; displayName?: string; primaryNameEnglish?: string };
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
  /** Told to the author and to those who review the post. */
  audience?: 'RELATIVES' | 'EVERYONE';
  /** Told to the author: false when a change is shown at once. */
  changesAreReviewed?: boolean;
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
export interface Revision {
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
export interface Decision {
  version: number;
  decision: string;
  notes: string;
  createdAt: string;
  appeal?: { reason: string; status: string; createdAt: string; resolvedAt: string | null };
}
export interface DecisionPage {
  items: Decision[];
  nextBeforeVersion: number | null;
}
export interface Evidence {
  sequence: string;
  reason: string;
  status: string;
  reportedVersion?: number | null;
  submittedVersion?: number;
  reviewNotes?: string | null;
  createdAt: string;
  resolvedAt: string | null;
}
export interface CasePage {
  version: number;
  reports: { items: Evidence[]; nextBefore: string | null };
  escalations: { items: Evidence[]; nextBefore: string | null };
}

export function CommunitySharingDialog({
  post,
  accessToken,
  busy,
  error,
  district,
  municipality,
  shareLocality,
  shareContact,
  sharingReason,
  setDistrict,
  setMunicipality,
  setShareLocality,
  setShareContact,
  setSharingReason,
  onClose,
  onSuccess,
  runAction,
}: {
  post: CommunityPost | null;
  accessToken: string;
  busy: boolean;
  error: string;
  district: string;
  municipality: string;
  shareLocality: boolean;
  shareContact: boolean;
  sharingReason: string;
  setDistrict: (v: string) => void;
  setMunicipality: (v: string) => void;
  setShareLocality: (v: boolean) => void;
  setShareContact: (v: boolean) => void;
  setSharingReason: (v: string) => void;
  onClose: () => void;
  onSuccess: (result?: unknown) => boolean | void;
  runAction: (work: () => Promise<boolean | void>, options?: { reloadOnError?: boolean }) => Promise<void>;
}) {
  return (
    <Dialog
      open={Boolean(post)}
      onClose={onClose}
      title="Location and contact sharing"
      variant="dialog"
      size="md"
      isDirty={Boolean(sharingReason.trim())}
    >
      {post && (
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            void runAction(async () => {
              const result = await ApiClient.community(`/posts/${post.id}/sharing`, accessToken, 'PUT', {
                version: post.version,
                ...(changesAreReviewed(post) ? { reason: sharingReason } : {}),
                locality: district.trim() || municipality.trim() ? { district, municipality } : null,
                localityVisibility: shareLocality ? 'VERIFIED_COMMUNITY' : 'PRIVATE',
                contactVisibility: shareContact ? 'VERIFIED_COMMUNITY' : 'PRIVATE',
                contactConsent: shareContact,
              });
              return onSuccess(result);
            });
          }}
        >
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
          <label className="flex min-h-[44px] items-start gap-2 py-1 text-sm text-slate-700 sm:min-h-0 sm:py-0">
            <input
              type="checkbox"
              checked={shareLocality}
              onChange={(e) => setShareLocality(e.target.checked)}
              className="mt-1"
            />
            <span>Share approximate locality with verified post readers</span>
          </label>
          <label className="flex min-h-[44px] items-start gap-2 py-1 text-sm text-slate-700 sm:min-h-0 sm:py-0">
            <input
              type="checkbox"
              checked={shareContact}
              onChange={(e) => setShareContact(e.target.checked)}
              className="mt-1"
            />
            <span>I consent to share my verified phone with verified post readers</span>
          </label>
          <p className="text-xs text-slate-600">
            Location/contact sharing also requires the corresponding current profile address/contact
            setting to allow the verified community, an active account, and an established adult
            profile. Numbers are never copied into revision history.
            {changesAreReviewed(post) ? ' This change is checked before others see it.' : ''}
          </p>
          {changesAreReviewed(post) && <Field label="Sharing change reason" htmlFor="share-reason" required>
            <Textarea
              id="share-reason"
              aria-label="Sharing change reason"
              required
              minLength={5}
              maxLength={1000}
              value={sharingReason}
              onChange={(e) => setSharingReason(e.target.value)}
            />
          </Field>}
          <div className="flex flex-wrap justify-end gap-2">
            <Button variant="outline" size="sm" disabled={busy} onClick={onClose}>
              Cancel sharing changes
            </Button>
            <Button
              variant="primary"
              size="sm"
              type="submit"
              disabled={busy || (changesAreReviewed(post) && sharingReason.trim().length < 5)}
            >
              {changesAreReviewed(post) ? 'Save sharing for review' : 'Save sharing'}
            </Button>
          </div>
        </form>
      )}
    </Dialog>
  );
}

export function CommunityMediaDialog({
  post,
  accessToken,
  busy,
  error,
  image,
  imageReason,
  uploadBody,
  setImage,
  setImageReason,
  setUploadBody,
  onClose,
  onSuccess,
  runAction,
}: {
  post: CommunityPost | null;
  accessToken: string;
  busy: boolean;
  error: string;
  image: File | null;
  imageReason: string;
  uploadBody: Record<string, unknown> | null;
  setImage: (f: File | null) => void;
  setImageReason: (v: string) => void;
  setUploadBody: (b: Record<string, unknown> | null) => void;
  onClose: () => void;
  onSuccess: (result?: unknown) => boolean | void;
  runAction: (work: () => Promise<boolean | void>, options?: { reloadOnError?: boolean }) => Promise<void>;
}) {
  return (
    <Dialog
      open={Boolean(post)}
      onClose={onClose}
      title="Add community image"
      description={`PNG, JPEG or WebP, up to 5 MB. Feed downloads remove image metadata.${post && changesAreReviewed(post) ? ' This change is checked before others see it.' : ''}`}
      variant="dialog"
      size="md"
      isDirty={Boolean(image || imageReason.trim())}
    >
      {post && (
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            void runAction(async () => {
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
                  version: post.version,
                  ...(changesAreReviewed(post) ? { reason: imageReason } : {}),
                  clientUploadId: crypto.randomUUID(),
                  mimeType: image.type,
                  dataBase64,
                };
                setUploadBody(body);
              }
              const result = await ApiClient.community(`/posts/${post.id}/media`, accessToken, 'POST', body);
              return onSuccess(result);
            });
          }}
        >
          {error && <Alert variant="error">{error}</Alert>}
          <FilePicker
            id="community-image-file"
            ariaLabel="Community image file"
            accept="image/png,image/jpeg,image/webp"
            disabled={busy || !!uploadBody}
            label="Choose image"
            helperText="PNG, JPEG, or WebP up to 5 MB"
            fileName={image?.name}
            fileSize={image?.size}
            onChange={(e) => setImage(e.target.files?.[0] || null)}
            onClear={() => setImage(null)}
          />
          {changesAreReviewed(post) && <Field label="Image change reason" htmlFor="community-image-reason" required>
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
          </Field>}
          <div className="flex flex-wrap justify-end gap-2">
            <Button variant="outline" size="sm" disabled={busy} onClick={onClose}>
              Cancel image upload
            </Button>
            <Button
              variant="primary"
              size="sm"
              type="submit"
              disabled={busy || (!uploadBody && (!image || (changesAreReviewed(post) && imageReason.trim().length < 5)))}
            >
              {uploadBody ? 'Retry image upload' : changesAreReviewed(post) ? 'Submit image for review' : 'Add image'}
            </Button>
          </div>
        </form>
      )}
    </Dialog>
  );
}

export function CommunityEditDialog({
  post,
  accessToken,
  busy,
  editTitle,
  editContent,
  editReason,
  setEditTitle,
  setEditContent,
  setEditReason,
  onClose,
  onSuccess,
  runAction,
}: {
  post: CommunityPost | null;
  accessToken: string;
  busy: boolean;
  editTitle: string;
  editContent: string;
  editReason: string;
  setEditTitle: (v: string) => void;
  setEditContent: (v: string) => void;
  setEditReason: (v: string) => void;
  onClose: () => void;
  onSuccess: (result?: unknown) => boolean | void;
  runAction: (work: () => Promise<boolean | void>, options?: { reloadOnError?: boolean }) => Promise<void>;
}) {
  return (
    <Dialog
      open={Boolean(post)}
      onClose={onClose}
      title="Edit post"
      description={post && changesAreReviewed(post) ? 'This change is checked before others see it.' : undefined}
      variant="dialog"
      size="md"
      isDirty={Boolean(editReason.trim())}
    >
      {post && (
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            void runAction(async () => {
              const result = await ApiClient.community(`/posts/${post.id}`, accessToken, 'PUT', {
                title: editTitle,
                content: editContent,
                category: post.category,
                version: post.version,
                ...(changesAreReviewed(post) ? { reason: editReason } : {}),
              });
              return onSuccess(result);
            });
          }}
        >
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
          {changesAreReviewed(post) && <Field label="Edit reason" htmlFor="edit-post-reason" required>
            <Textarea
              id="edit-post-reason"
              required
              minLength={5}
              maxLength={1000}
              value={editReason}
              onChange={(e) => setEditReason(e.target.value)}
            />
          </Field>}
          <div className="flex flex-wrap justify-end gap-2">
            <Button variant="outline" size="sm" disabled={busy} onClick={onClose}>
              Cancel
            </Button>
            <Button
              variant="primary"
              size="sm"
              type="submit"
              disabled={busy || (changesAreReviewed(post) && editReason.trim().length < 5)}
            >
              {changesAreReviewed(post) ? 'Save for review' : 'Save'}
            </Button>
          </div>
        </form>
      )}
    </Dialog>
  );
}

export function CommunityHistoryDialog({
  post,
  revisions,
  historyPage,
  busy,
  accessToken,
  onClose,
  onSetRevisions,
  onSetPage,
  onDownload,
  runAction,
}: {
  post: CommunityPost | null;
  revisions: Revision[];
  historyPage: number;
  busy: boolean;
  accessToken: string;
  onClose: () => void;
  onSetRevisions: (r: Revision[]) => void;
  onSetPage: (p: number) => void;
  onDownload: (postId: string, m: Media) => void;
  runAction: (work: () => Promise<void>) => Promise<void>;
}) {
  return (
    <Dialog
      open={Boolean(post)}
      onClose={onClose}
      title="Revision history"
      description="Content versions are retained for review. Older edits before history was enabled are unavailable."
      variant="drawer"
      size="md"
    >
      {post && (
        <div className="space-y-3">
          {revisions.map((r) => (
            <section
              key={r.version}
              className="space-y-1.5 rounded-lg border border-slate-200 p-3 text-sm"
            >
              <h3 className="break-words font-semibold text-slate-900">
                Version {r.version} · {r.title}
              </h3>
              <p className="whitespace-pre-wrap break-words text-slate-800">{r.content}</p>
              <p className="text-xs text-slate-500">
                {formatEnumLabel(r.category)} · {formatDateTimeNepal(r.createdAt)}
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
                  onClick={() => onDownload(post.id, m)}
                >
                  Revision image
                </Button>
              ))}
            </section>
          ))}
          <div className="flex flex-wrap gap-2 pt-2">
            <Button
              size="sm"
              variant="outline"
              disabled={busy || historyPage === 1}
              onClick={() =>
                void runAction(async () => {
                  onSetRevisions(
                    await ApiClient.community<Revision[]>(
                      `/posts/${post.id}/revisions?page=${historyPage - 1}`,
                      accessToken,
                    ),
                  );
                  onSetPage(historyPage - 1);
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
                void runAction(async () => {
                  onSetRevisions(
                    await ApiClient.community<Revision[]>(
                      `/posts/${post.id}/revisions?page=${historyPage + 1}`,
                      accessToken,
                    ),
                  );
                  onSetPage(historyPage + 1);
                })
              }
            >
              Older versions
            </Button>
            <Button size="sm" variant="ghost" disabled={busy} onClick={onClose}>
              Close history
            </Button>
          </div>
        </div>
      )}
    </Dialog>
  );
}

export function CommunityDecisionDialog({
  post,
  decisionPage,
  busy,
  accessToken,
  onClose,
  onSetPage,
  runAction,
}: {
  post: CommunityPost | null;
  decisionPage: DecisionPage;
  busy: boolean;
  accessToken: string;
  onClose: () => void;
  onSetPage: (p: DecisionPage) => void;
  runAction: (work: () => Promise<void>) => Promise<void>;
}) {
  return (
    <Dialog
      open={Boolean(post)}
      onClose={onClose}
      title="Moderation history"
      variant="drawer"
      size="md"
    >
      {post && (
        <div className="space-y-3">
          {!decisionPage.items.length && (
            <p className="text-sm text-slate-600">No recorded decisions.</p>
          )}
          {decisionPage.items.map((d) => (
            <section
              key={d.version}
              className="space-y-1.5 rounded-lg border border-slate-200 p-3 text-sm"
            >
              <h3 className="font-semibold text-slate-900">
                Version {d.version} · {formatEnumLabel(d.decision)}
              </h3>
              <p className="whitespace-pre-wrap break-words text-slate-800">{d.notes}</p>
              <p className="text-xs text-slate-500">{formatDateTimeNepal(d.createdAt)}</p>
              {d.appeal && (
                <div className="border-t border-slate-100 pt-1 text-xs">
                  <p className="font-medium">Appeal: {formatEnumLabel(d.appeal.status)}</p>
                  <p className="whitespace-pre-wrap break-words">{d.appeal.reason}</p>
                  <p className="text-slate-500">
                    {formatDateTimeNepal(d.appeal.createdAt)}
                    {d.appeal.resolvedAt && ` · ${formatDateTimeNepal(d.appeal.resolvedAt)}`}
                  </p>
                </div>
              )}
            </section>
          ))}
          <div className="flex flex-wrap gap-2 pt-2">
            <Button
              size="sm"
              variant="outline"
              disabled={busy}
              onClick={() =>
                void runAction(async () =>
                  onSetPage(
                    await ApiClient.community<DecisionPage>(
                      `/posts/${post.id}/moderation-history`,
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
                void runAction(async () =>
                  onSetPage(
                    await ApiClient.community<DecisionPage>(
                      `/posts/${post.id}/moderation-history?beforeVersion=${decisionPage.nextBeforeVersion}`,
                      accessToken,
                    ),
                  ),
                )
              }
            >
              Older decisions
            </Button>
            <Button size="sm" variant="ghost" disabled={busy} onClick={onClose}>
              Close moderation history
            </Button>
          </div>
        </div>
      )}
    </Dialog>
  );
}

export function CommunityCaseDialog({
  post,
  casePage,
  caseCursor,
  busy,
  error,
  onClose,
  onLoadCase,
}: {
  post: CommunityPost | null;
  casePage: CasePage | null;
  caseCursor: { report: string; escalation: string };
  busy: boolean;
  error: string;
  onClose: () => void;
  onLoadCase: (p: CommunityPost, r?: string, e?: string) => void;
}) {
  return (
    <Dialog
      open={Boolean(post && casePage)}
      onClose={onClose}
      title="Report evidence"
      description="Reporter identities are private. Earlier reports may concern an older version; inspect revision and moderation history before deciding."
      variant="drawer"
      size="md"
    >
      {post && casePage && (
        <div className="space-y-4">
          {error && <Alert variant="error">{error}</Alert>}
          <p className="text-xs font-medium text-slate-600">
            Current post version: {casePage.version}
          </p>
          <div className="space-y-2">
            <h3 className="text-sm font-semibold text-slate-900">Reports</h3>
            {!casePage.reports.items.length && (
              <p className="text-sm text-slate-600">No recorded reports.</p>
            )}
            {casePage.reports.items.map((r) => (
              <section
                key={r.sequence}
                className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm"
              >
                <p className="text-xs font-medium">
                  {formatEnumLabel(r.status)} · Reported version:{' '}
                  {r.reportedVersion ?? 'Unavailable for historical report'}
                </p>
                <p className="whitespace-pre-wrap break-words">{r.reason}</p>
                <p className="text-xs text-slate-500">{formatDateTimeNepal(r.createdAt)}</p>
                {r.reviewNotes && <p className="text-xs">Resolution: {r.reviewNotes}</p>}
              </section>
            ))}
            <Button
              size="sm"
              variant="outline"
              disabled={busy || !casePage.reports.nextBefore}
              onClick={() => onLoadCase(post, casePage.reports.nextBefore!, caseCursor.escalation)}
            >
              Older reports
            </Button>
          </div>

          <div className="space-y-2">
            <h3 className="text-sm font-semibold text-slate-900">Central escalations</h3>
            {!casePage.escalations.items.length && (
              <p className="text-sm text-slate-600">No recorded escalations.</p>
            )}
            {casePage.escalations.items.map((r) => (
              <section
                key={r.sequence}
                className="space-y-1 rounded-lg border border-slate-200 p-3 text-sm"
              >
                <p className="text-xs font-medium">
                  {formatEnumLabel(r.status)} · Submitted version: {r.submittedVersion}
                </p>
                <p className="whitespace-pre-wrap break-words">{r.reason}</p>
                <p className="text-xs text-slate-500">{formatDateTimeNepal(r.createdAt)}</p>
              </section>
            ))}
          </div>

          <div className="flex flex-wrap gap-2 pt-2">
            <Button
              size="sm"
              variant="outline"
              disabled={busy || !casePage.escalations.nextBefore}
              onClick={() => onLoadCase(post, caseCursor.report, casePage.escalations.nextBefore!)}
            >
              Older escalations
            </Button>
            <Button size="sm" variant="outline" disabled={busy} onClick={() => onLoadCase(post)}>
              Latest evidence
            </Button>
            <Button size="sm" variant="ghost" disabled={busy} onClick={onClose}>
              Close report evidence
            </Button>
          </div>
        </div>
      )}
    </Dialog>
  );
}

export function CommunityReviewReportDialog({
  review,
  report,
  notes,
  busy,
  accessToken,
  setNotes,
  onClose,
  onResolved,
  runAction,
}: {
  review: CommunityPost | null;
  report: CommunityPost | null;
  notes: string;
  busy: boolean;
  accessToken: string;
  setNotes: (v: string) => void;
  onClose: () => void;
  onResolved?: (postId: string, result: unknown, kind: 'moderate' | 'flag') => boolean;
  runAction: (work: () => Promise<boolean | void>, options?: { reloadOnError?: boolean }) => Promise<void>;
}) {
  const target = review || report;
  return (
    <Dialog
      open={Boolean(target)}
      onClose={onClose}
      title={review ? 'Review community post' : 'Report community post'}
      description={target?.title}
      variant="dialog"
      size="md"
      isDirty={Boolean(notes.trim())}
    >
      {target && (
        <div className="space-y-4">
          <Field label="Reason / notes" htmlFor="review-report-notes" required>
            <Textarea
              id="review-report-notes"
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
              minLength={5}
              maxLength={1000}
            />
          </Field>
          <div className="flex flex-wrap justify-end gap-2">
            <Button size="sm" variant="outline" disabled={busy} onClick={onClose}>
              Cancel
            </Button>
            {review ? (
              (['PUBLISHED', 'REJECTED'] as const).map((decision) => (
                <Button
                  key={decision}
                  size="sm"
                  variant={decision === 'PUBLISHED' ? 'primary' : 'danger'}
                  disabled={busy || notes.trim().length < 5}
                  onClick={() =>
                    void runAction(async () => {
                      const result = await ApiClient.community(`/posts/${review.id}/moderate`, accessToken, 'POST', {
                        decision,
                        notes,
                        version: review.version,
                      });
                      onClose();
                      return onResolved ? !onResolved(review.id, result, 'moderate') : true;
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
                  void runAction(async () => {
                    const result = await ApiClient.community(`/posts/${report!.id}/flag`, accessToken, 'POST', {
                      reason: notes,
                    });
                    onClose();
                    return onResolved ? !onResolved(report!.id, result, 'flag') : true;
                  })
                }
              >
                Submit report
              </Button>
            )}
          </div>
        </div>
      )}
    </Dialog>
  );
}
