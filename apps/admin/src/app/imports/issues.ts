import type {
  GenealogyImportIssue,
  GenealogyImportPayload,
  GenealogyImportRollbackBlockers,
} from '@kashyap/contracts';

const ISSUE_SENTENCES: Record<string, string> = {
  PARENT_CYCLE: 'creates a family loop — a person cannot be their own ancestor.',
  COMBINED_TARGET_PARENT_CYCLE:
    'creates a family loop with people already in the family tree.',
  SELF_PARENT: 'cannot be listed as their own parent.',
  DANGLING_PERSON_REFERENCE: 'points to a parent row that does not exist in this batch.',
  CONSENT_REVIEW_REQUIRED:
    'needs confirmation that this living person agreed to be added.',
  VERIFICATION_REQUIRED: 'needs to be verified before adding to the family tree.',
  RELATIONSHIP_VERIFICATION_REQUIRED: 'has a parent-child link that needs verification.',
  PRIVACY_REVIEW_REQUIRED: 'must stay private when added.',
  TARGET_NAME_DUPLICATE_CANDIDATE:
    'someone with this same name is already in this branch. The server cannot merge automatically or show both records here, so this row is blocked.',
  SOURCE_NAME_DUPLICATE_CANDIDATE:
    'another row in this spreadsheet has the same Nepali name.',
  TARGET_INELIGIBLE: 'the linked person in the tree is archived or in another branch.',
  TARGET_NOT_FOUND: 'the linked person could not be found in the family tree.',
  DUPLICATE_SOURCE_ID: 'this row number appears more than once.',
  DUPLICATE_PARENT_PAIR: 'the same parent-child link appears twice.',
  DUPLICATE_TARGET_MAPPING: 'two rows point to the same existing person.',
  UNSUPPORTED_GENDER: 'has an unrecognised gender value.',
  UNSUPPORTED_LIVING_STATUS: 'has an unrecognised living status value.',
  DEATH_STATUS_CONFLICT: 'has a death date while marked as living.',
  DATE_AUTHORITY_REVIEW_REQUIRED:
    'BS or approximate dates are held for manual review and are not added automatically yet.',
  INVALID_AD_DATE: 'has an invalid calendar date.',
  DEATH_BEFORE_BIRTH: 'has a death date earlier than the birth date.',
  UNION_SOURCE_REVIEW_REQUIRED:
    'couple links are held for manual review — they are not added automatically yet.',
  PERSON_SOURCE_METADATA_REVIEW_REQUIRED:
    'notes are held for manual review — they are not added automatically yet.',
  CROSS_BATCH_SOURCE_ID_RECONCILIATION_REQUIRED:
    'this row number was already used in another batch for this branch.',
  CROSS_BATCH_TARGET_MAPPING_RECONCILIATION_REQUIRED:
    'this existing person is already included in another batch.',
  PEER_SOURCE_ERASED_RECONCILIATION_REQUIRED:
    'an earlier related batch was erased, so this batch must be checked manually.',
  PEER_BATCH_VALIDATION_LIMIT_REACHED:
    'there are too many related batches to check together automatically.',
  TARGET_GRAPH_VALIDATION_LIMIT_REACHED:
    'the connected family tree is too large to check for loops automatically.',
};

function rowFromSourceId(sourceId: string): string | null {
  const personMatch = /^R-(\d+)$/.exec(sourceId);
  if (personMatch) return `Row ${personMatch[1]}`;
  const linkMatch = /^PL-(\d+)-(F|M)$/.exec(sourceId);
  if (linkMatch) {
    const role = linkMatch[2] === 'F' ? "father's link" : "mother's link";
    return `Row ${linkMatch[1]} (${role})`;
  }
  return null;
}

export function describeIssue(
  issue: GenealogyImportIssue,
  payload?: GenealogyImportPayload,
): string {
  const person = payload?.persons.find((p) => p.sourceId === issue.sourceId);
  const link = payload?.parentLinks.find((l) => l.sourceId === issue.sourceId);
  const child = link
    ? payload?.persons.find((p) => p.sourceId === link.childSourceId)
    : undefined;
  const rowLabel = rowFromSourceId(issue.sourceId);
  const name = person?.nameNepali || child?.nameNepali;

  let subject = rowLabel ?? issue.sourceId;
  if (name) {
    subject = rowLabel ? `${rowLabel}, ${name}` : name;
  }

  if (issue.code === 'DANGLING_PERSON_REFERENCE' && link) {
    const parentRow = rowFromSourceId(link.parentSourceId) ?? link.parentSourceId;
    const childLabel = rowLabel ?? link.childSourceId;
    const childName = child?.nameNepali ? `, ${child.nameNepali}` : '';
    return `${childLabel}${childName}: linked parent ${parentRow} does not exist in this batch.`;
  }

  const sentence =
    ISSUE_SENTENCES[issue.code] ?? 'needs to be checked before this import can continue.';
  if (issue.entity === 'BATCH') {
    return `This spreadsheet ${sentence}`;
  }
  return `${subject}: ${sentence}`;
}

export function describeRollbackBlockers(
  blockers?: Record<string, number> | GenealogyImportRollbackBlockers,
): string[] {
  if (!blockers) return [];
  const items: string[] = [];
  const n = (key: keyof GenealogyImportRollbackBlockers) => Number(blockers[key] ?? 0);
  const plural = (count: number, one: string, many: string) =>
    `${count} ${count === 1 ? one : many}`;

  if (n('claimedPersons') > 0) {
    items.push(`${plural(n('claimedPersons'), 'person has', 'people have')} already been claimed by a member account.`);
  }
  if (n('profileClaims') > 0) {
    items.push(`${plural(n('profileClaims'), 'profile claim mentions', 'profile claims mention')} someone from this import.`);
  }
  if (n('linkInvitations') > 0) {
    items.push(`${plural(n('linkInvitations'), 'family invitation points', 'family invitations point')} to someone from this import.`);
  }
  if (n('linkRequests') > 0) {
    items.push(`${plural(n('linkRequests'), 'pending link request involves', 'pending link requests involve')} someone from this import.`);
  }
  if (n('laterEdges') > 0) {
    items.push(`${plural(n('laterEdges'), 'new family link was', 'new family links were')} added after this import.`);
  }
  if (n('eventReferences') > 0) {
    items.push(`${plural(n('eventReferences'), 'event or ceremony includes', 'events or ceremonies include')} someone from this import.`);
  }
  if (n('follows') > 0) {
    items.push(`${plural(n('follows'), 'member is', 'members are')} following someone from this import.`);
  }
  return items;
}

export function isSwitchOffError(status: number | undefined, message: string): boolean {
  return status === 403 && message.toLowerCase().includes('import promotion is not available');
}

export function plainImportError(err: unknown, fallback = 'That did not work. Please try again.'): string {
  if (!(err instanceof Error)) return fallback;
  const msg = err.message.trim();
  if (!msg) return fallback;
  if (msg.includes('A different person must approve')) {
    return 'A different Super Admin must approve this import. The person who sent it cannot approve their own batch.';
  }
  if (msg.includes('Data steward authority for this branch required')) {
    return 'Only a Branch Admin assigned to this branch can send this import for approval.';
  }
  if (msg.includes('Import promotion is not available')) {
    return 'Adding imported families to the live tree is currently turned off. You can still upload and check spreadsheets.';
  }
  if (msg.includes('rollback window for this batch has closed')) {
    return 'The 30-day undo period for this import has ended, so it can no longer be undone.';
  }
  if (msg.includes('Batch validation is stale or failed')) {
    return 'The check results are out of date or still have problems. Run a fresh check first.';
  }
  if (msg.includes('Batch has already been promoted')) {
    return 'This batch has already been added to the family tree.';
  }
  if (msg.includes('Later data depends on this batch')) {
    return 'This import cannot be undone because later family records depend on it.';
  }
  return msg;
}
