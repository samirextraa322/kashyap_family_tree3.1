/** One review queue on the admin dashboard. */
export type AttentionKey =
  | 'claims'
  | 'changes'
  | 'duplicates'
  | 'disputes'
  | 'posts'
  | 'comments'
  | 'messages'
  | 'removals'
  | 'locations';

export interface AttentionDto {
  /** Only the queues this viewer's role may open. */
  items: { key: AttentionKey; count: number }[];
  generatedAt: string;
}
