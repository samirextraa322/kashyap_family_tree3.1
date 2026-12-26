/** One review queue on the admin dashboard. */
export type AttentionKey =
  | 'claims'
  | 'changes'
  | 'duplicates'
  | 'marriages'
  | 'disputes'
  | 'posts'
  | 'comments'
  | 'messages'
  | 'reports'
  | 'removals'
  | 'locations';

export interface AttentionDto {
  /** Only the queues this viewer's role may open. */
  items: { key: AttentionKey; count: number }[];
  generatedAt: string;
}

/** GET /admin/marriages/waiting: marriages on record that nobody has verified, oldest first. */
export interface WaitingMarriagesDto {
  /** All that wait; the list itself may be shorter. */
  total: number;
  items: {
    people: { id: string; name: string | null; generation: number | null }[];
    status: string;
    marriageDateBs: string | null;
    addedAt: string;
    /** Somebody disputes it, so it cannot be verified here. */
    disputed: boolean;
  }[];
}
