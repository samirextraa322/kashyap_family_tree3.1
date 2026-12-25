import { BadRequestException } from '@nestjs/common';
import { createHash } from 'crypto';
import {
  GenealogyImportBranch,
  GenealogyImportClaim,
  GenealogyImportEvidence,
  GenealogyImportIssue,
  GenealogyImportPayload,
  GenealogyImportPrivateContact,
  GenealogyImportResidence,
  GenealogyImportUnion,
} from '@kashyap/contracts';
import { bsToAdApproved, getCurrentBsDate } from '@kashyap/localization';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { isBsOnlyDate } from '../genealogy';
import { todayInNepal } from '../profile';
import { normalizeSearchQuery } from '../genealogy/search-normalization';

export const MAX_IMPORT_PERSONS = 2000;
export const MAX_IMPORT_PARENT_LINKS = 4000;
export const MAX_IMPORT_UNIONS = 2000;
export const MAX_IMPORT_PAYLOAD_BYTES = 8 * 1024 * 1024; // 8 MiB

const RECORD_MIN_YEAR = 1500;
const RECORD_MAX_YEAR = 2200;

export const UNION_CLAIM_FIELDS = [
  'startDate', 'startCalendar', 'startPrecision', 'endDate', 'endCalendar', 'endPrecision',
  'ceremonyPlace', 'registrationRef', 'consentLegalReview', 'proposedBy', 'reviewedBy', 'notes',
] as const;

/** Ordinary spouse links from the spreadsheet carry no ceremony, date, order or type claims. */
export function isOrdinarySpouseUnion(union: GenealogyImportUnion): boolean {
  return (
    union.unionType === 'MARRIAGE' &&
    union.status === 'CURRENT' &&
    union.visibility === 'PRIVATE' &&
    UNION_CLAIM_FIELDS.every((field) => union[field] === undefined)
  );
}

/** True when person sourceMetadata contains only lineageNotes (kept for reviewer, never published on person). */
export function hasOnlyLineageNotes(meta: Record<string, string> | undefined): boolean {
  if (!meta) return true;
  const keys = Object.keys(meta);
  return keys.length === 1 && keys[0] === 'lineageNotes';
}

function isValidIsoAdDate(value: string): boolean {
  return /^\d{4}-\d{2}-\d{2}$/.test(value) && Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value;
}

/** Comparable AD day ONLY for life-date ordering/future checks. Never stored or returned. */
function adDayForCheck(d: { value: string; calendar: string; precision: string } | undefined): string | null {
  if (!d) return null;
  if (d.calendar === 'AD' && d.precision === 'EXACT' && isValidIsoAdDate(d.value)) return d.value;
  if (d.calendar === 'BS' && d.precision === 'EXACT' && /^\d{4}-\d{2}-\d{2}$/.test(d.value)) {
    const [y, m, day] = d.value.split('-').map(Number);
    const converted = bsToAdApproved(y, m, day);
    return converted ? todayInNepal(converted) : null;
  }
  return null;
}

function isValidBsYear(value: string): boolean {
  if (!/^\d{4}$/.test(value)) return false;
  const year = Number(value);
  return year >= RECORD_MIN_YEAR && year <= RECORD_MAX_YEAR;
}

/** True when a birth/death date value is valid and directly promotable (AD exact, BS exact, or BS year). */
export function isSupportedLifeDate(d: { value: string; calendar: string; precision: string }): boolean {
  return (
    (d.calendar === 'AD' && d.precision === 'EXACT') ||
    (d.calendar === 'BS' && (d.precision === 'YEAR' || d.precision === 'EXACT'))
  );
}

// Source spelling is retained. Normalization is exclusively for duplicate candidates.
function sourceText(value: unknown, label: string, max: number, min = 1): string {
  if (typeof value !== 'string' || value.trim().length < min || value.length > max || /[\u0000-\u001f\u007f]/u.test(value)) {
    throw new BadRequestException(`Invalid ${label}`);
  }
  return value;
}
function id(value: unknown): string {
  const s = sourceText(value, 'source identifier', 80);
  if (!/^[A-Za-z0-9][A-Za-z0-9_.:-]{0,79}$/.test(s)) throw new BadRequestException('Invalid source identifier');
  return s;
}
function date(value: unknown): { value: string; calendar: string; precision: string } {
  allowedFields(value, ['value', 'calendar', 'precision']);
  const rec = value as Record<string, unknown>;
  return {
    value: sourceText(rec.value, 'original date', 80),
    calendar: sourceText(rec.calendar, 'calendar', 20),
    precision: sourceText(rec.precision, 'date precision', 20),
  };
}
function evidenceSources(value: unknown): GenealogyImportEvidence[] {
  if (!Array.isArray(value) || value.length > 200) throw new BadRequestException('Stage up to 200 evidence sources');
  const required = ['sourceType', 'description', 'recordedDate', 'reliability', 'permission', 'accessClass', 'recordedBy', 'reviewStatus'];
  const optional = ['custodian', 'sourceDate', 'language', 'repository', 'fileReference', 'url', 'relatedBranchId', 'reviewedBy', 'notes'];
  return value.map((raw) => {
    allowedFields(raw, ['sourceId', ...required, ...optional]);
    const source = raw as Record<string, unknown>;
    const fields = Object.fromEntries(
      [...required, ...optional.filter((field) => source[field] !== undefined)].map((field) => [
        field,
        sourceText(source[field], `evidence ${field}`, field === 'url' ? 2048 : ['description', 'notes', 'repository', 'fileReference'].includes(field) ? 1000 : 255),
      ]),
    );
    return { sourceId: id(source.sourceId), ...fields } as GenealogyImportEvidence;
  });
}
function claims(value: unknown): GenealogyImportClaim[] {
  if (!Array.isArray(value) || value.length > 200) throw new BadRequestException('Stage up to 200 claims');
  const required = ['entityType', 'fieldOrRelationship', 'riskLevel', 'visibility', 'status'];
  const optional = ['claimA', 'claimB', 'assignedAuthority', 'decision', 'decisionDate', 'appealStatus', 'auditNotes'];
  const references = ['claimASourceRef', 'claimBSourceRef', 'decisionEvidenceRef'];
  return value.map((raw) => {
    allowedFields(raw, ['sourceId', 'entitySourceId', ...required, ...optional, ...references]);
    const record = raw as Record<string, unknown>;
    const fields = Object.fromEntries(
      [...required, ...optional.filter((field) => record[field] !== undefined)].map((field) => [
        field,
        sourceText(record[field], `claim ${field}`, ['claimA', 'claimB', 'decision', 'auditNotes'].includes(field) ? 1000 : 255),
      ]),
    );
    const refs = Object.fromEntries(references.filter((field) => record[field] !== undefined).map((field) => [field, id(record[field])]));
    return { sourceId: id(record.sourceId), entitySourceId: id(record.entitySourceId), ...fields, ...refs } as GenealogyImportClaim;
  });
}
function unions(value: unknown): GenealogyImportUnion[] {
  if (!Array.isArray(value) || value.length > MAX_IMPORT_UNIONS) {
    throw new BadRequestException(`Stage up to ${MAX_IMPORT_UNIONS} unions`);
  }
  const required = ['unionType', 'status', 'visibility'];
  const optional = [...UNION_CLAIM_FIELDS];
  return value.map((raw) => {
    allowedFields(raw, ['sourceId', 'partner1SourceId', 'partner2SourceId', 'sourceRef', ...required, ...optional]);
    const record = raw as Record<string, unknown>;
    const fields = Object.fromEntries(
      [...required, ...optional.filter((field) => record[field] !== undefined)].map((field) => [
        field,
        sourceText(record[field], `union ${field}`, field === 'notes' ? 1000 : 255),
      ]),
    );
    return {
      sourceId: id(record.sourceId),
      partner1SourceId: id(record.partner1SourceId),
      partner2SourceId: id(record.partner2SourceId),
      sourceRef: id(record.sourceRef),
      ...fields,
    } as GenealogyImportUnion;
  });
}
function branches(value: unknown): GenealogyImportBranch[] {
  if (!Array.isArray(value) || value.length > 200) throw new BadRequestException('Stage up to 200 branches');
  const required = ['nameNepali', 'status'];
  const optional = ['nameEnglish', 'historicalOrigin', 'district', 'municipality', 'ward', 'authorityRole', 'approvedBy', 'approvalDate'];
  const references = ['parentSourceId', 'authorityPersonSourceId', 'sourceRef'];
  return value.map((raw) => {
    allowedFields(raw, ['sourceId', ...required, ...optional, ...references]);
    const record = raw as Record<string, unknown>;
    const fields = Object.fromEntries(
      [...required, ...optional.filter((field) => record[field] !== undefined)].map((field) => [
        field,
        sourceText(record[field], `branch ${field}`, field === 'historicalOrigin' ? 1000 : 255),
      ]),
    );
    const refs = Object.fromEntries(references.filter((field) => record[field] !== undefined).map((field) => [field, id(record[field])]));
    return { sourceId: id(record.sourceId), ...fields, ...refs } as GenealogyImportBranch;
  });
}
function residences(value: unknown): GenealogyImportResidence[] {
  if (!Array.isArray(value) || value.length > 400) throw new BadRequestException('Stage up to 400 residences');
  const required = ['residenceType', 'country', 'current', 'visibility'];
  const optional = ['province', 'district', 'municipality', 'ward', 'locality', 'exactAddress', 'latitude', 'longitude', 'startDate', 'endDate'];
  return value.map((raw) => {
    allowedFields(raw, ['sourceId', 'personSourceId', 'sourceRef', ...required, ...optional]);
    const record = raw as Record<string, unknown>;
    const fields = Object.fromEntries(
      [...required, ...optional.filter((field) => record[field] !== undefined)].map((field) => [
        field,
        sourceText(record[field], `residence ${field}`, field === 'exactAddress' ? 1000 : 255),
      ]),
    );
    return { sourceId: id(record.sourceId), personSourceId: id(record.personSourceId), sourceRef: id(record.sourceRef), ...fields } as GenealogyImportResidence;
  });
}
function privateContacts(value: unknown): GenealogyImportPrivateContact[] {
  if (!Array.isArray(value) || value.length > 400) throw new BadRequestException('Stage up to 400 private contacts');
  const required = ['contactType', 'contactValue', 'primary', 'verified', 'consentStatus', 'accessClass'];
  const optional = ['verificationDate', 'consentDate', 'retentionReviewDate', 'notes'];
  return value.map((raw) => {
    allowedFields(raw, ['sourceId', 'personSourceId', ...required, ...optional]);
    const record = raw as Record<string, unknown>;
    const fields = Object.fromEntries(
      [...required, ...optional.filter((field) => record[field] !== undefined)].map((field) => [
        field,
        sourceText(record[field], `private contact ${field}`, field === 'notes' ? 1000 : 255),
      ]),
    );
    return { sourceId: id(record.sourceId), personSourceId: id(record.personSourceId), ...fields } as GenealogyImportPrivateContact;
  });
}
function sourceMetadata(value: unknown): Record<string, string> {
  const fields = ['branchSourceId', 'birthPlace', 'currentDistrict', 'currentMunicipality', 'currentWard', 'country', 'occupation', 'education', 'gotra', 'lineageNotes', 'profilePhotoRef', 'consentDate', 'createdBy', 'createdDate', 'lastUpdated', 'dataSteward', 'restrictionReason'];
  allowedFields(value, fields);
  const rec = value as Record<string, unknown>;
  if (!Object.keys(rec).length) throw new BadRequestException('Person source metadata must not be empty');
  return Object.fromEntries(
    fields.filter((field) => rec[field] !== undefined).map((field) => [
      field,
      sourceText(rec[field], `person source ${field}`, ['lineageNotes', 'restrictionReason', 'profilePhotoRef'].includes(field) ? 1000 : 255),
    ]),
  );
}
function sourceNames(value: unknown): Record<string, string> {
  const fields = ['givenNepali', 'middleNepali', 'familyNepali', 'givenEnglish', 'middleEnglish', 'familyEnglish', 'knownAs'];
  allowedFields(value, fields);
  const rec = value as Record<string, unknown>;
  if (!Object.keys(rec).length) throw new BadRequestException('Source name components must not be empty');
  return Object.fromEntries(fields.filter((field) => rec[field] !== undefined).map((field) => [field, sourceText(rec[field], `source name ${field}`, 255)]));
}
function relationshipDetails(value: unknown): Record<string, string> {
  const fields = ['parentRole', 'legalStatus', 'startDate', 'startCalendar', 'endDate', 'endCalendar', 'certainty', 'relationshipStatus', 'visibility', 'proposedBy', 'reviewedBy', 'reviewDate', 'notes'];
  allowedFields(value, fields);
  const rec = value as Record<string, unknown>;
  if (!Object.keys(rec).length) throw new BadRequestException('Relationship source details must not be empty');
  return Object.fromEntries(fields.filter((field) => rec[field] !== undefined).map((field) => [field, sourceText(rec[field], `relationship source ${field}`, field === 'notes' ? 1000 : 100)]));
}

export function parseImportPayload(body: unknown): GenealogyImportPayload {
  allowedFields(body, ['schemaVersion', 'datasetKey', 'branchId', 'sourceDescription', 'persons', 'parentLinks', 'evidenceSources', 'unions', 'claims', 'branches', 'residences', 'privateContacts']);
  const input = body as Record<string, unknown>;
  if (input.schemaVersion !== 1) throw new BadRequestException('Supported import schemaVersion is 1');
  if (
    !Array.isArray(input.persons) ||
    input.persons.length < 1 ||
    input.persons.length > MAX_IMPORT_PERSONS ||
    !Array.isArray(input.parentLinks) ||
    input.parentLinks.length > MAX_IMPORT_PARENT_LINKS
  ) {
    throw new BadRequestException(`Stage 1–${MAX_IMPORT_PERSONS} persons and up to ${MAX_IMPORT_PARENT_LINKS} parent links per batch`);
  }
  const payload: GenealogyImportPayload = {
    schemaVersion: 1,
    datasetKey: id(input.datasetKey),
    branchId: uuid(input.branchId, 'branch'),
    sourceDescription: sourceText(input.sourceDescription, 'source description', 1000, 10),
    persons: input.persons.map((raw) => {
      allowedFields(raw, ['sourceId', 'nameNepali', 'nameEnglish', 'gender', 'livingStatus', 'generation', 'sourceRef', 'consent', 'verification', 'visibility', 'targetPersonId', 'birth', 'death', 'sourceNames', 'sourceMetadata']);
      const p = raw as Record<string, unknown>;
      if (p.generation !== null && (!Number.isInteger(p.generation) || (p.generation as number) < 1 || (p.generation as number) > 100)) {
        throw new BadRequestException('Generation must be between 1 and 100 or null');
      }
      return {
        sourceId: id(p.sourceId),
        nameNepali: sourceText(p.nameNepali, 'Nepali source name', 255),
        ...(p.nameEnglish === undefined ? {} : { nameEnglish: sourceText(p.nameEnglish, 'English source name', 255) }),
        generation: p.generation === null ? null : (p.generation as number),
        gender: sourceText(p.gender, 'gender', 20),
        livingStatus: sourceText(p.livingStatus, 'living status', 20),
        sourceRef: id(p.sourceRef),
        consent: sourceText(p.consent, 'consent', 30),
        verification: sourceText(p.verification, 'verification', 30),
        visibility: sourceText(p.visibility, 'visibility', 30),
        ...(p.targetPersonId === undefined ? {} : { targetPersonId: uuid(p.targetPersonId, 'target Person') }),
        ...(p.sourceMetadata === undefined ? {} : { sourceMetadata: sourceMetadata(p.sourceMetadata) }),
        ...(p.sourceNames === undefined ? {} : { sourceNames: sourceNames(p.sourceNames) }),
        ...(p.birth === undefined ? {} : { birth: date(p.birth) }),
        ...(p.death === undefined ? {} : { death: date(p.death) }),
      };
    }),
    parentLinks: input.parentLinks.map((raw) => {
      allowedFields(raw, ['sourceId', 'parentSourceId', 'childSourceId', 'type', 'sourceRef', 'verification', 'sourceDetails']);
      const e = raw as Record<string, unknown>;
      return {
        sourceId: id(e.sourceId),
        parentSourceId: id(e.parentSourceId),
        childSourceId: id(e.childSourceId),
        type: sourceText(e.type, 'parent type', 30),
        sourceRef: id(e.sourceRef),
        verification: sourceText(e.verification, 'verification', 30),
        ...(e.sourceDetails === undefined ? {} : { sourceDetails: relationshipDetails(e.sourceDetails) }),
      };
    }),
  };
  if (input.privateContacts !== undefined) payload.privateContacts = privateContacts(input.privateContacts);
  if (input.branches !== undefined) payload.branches = branches(input.branches);
  if (input.residences !== undefined) payload.residences = residences(input.residences);
  if (input.claims !== undefined) payload.claims = claims(input.claims);
  if (input.unions !== undefined) payload.unions = unions(input.unions);
  if (input.evidenceSources !== undefined) payload.evidenceSources = evidenceSources(input.evidenceSources);
  if (Buffer.byteLength(JSON.stringify(payload), 'utf8') > MAX_IMPORT_PAYLOAD_BYTES) {
    throw new BadRequestException('Staged payload exceeds 8 MiB');
  }
  return payload;
}

// Sorting object keys makes retries independent of JSON key order. Array order remains source order.
function canonical(value: unknown): string {
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (value && typeof value === 'object') {
    const rec = value as Record<string, unknown>;
    return '{' + Object.keys(rec).sort().map((k) => JSON.stringify(k) + ':' + canonical(rec[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

export function importHash(payload: GenealogyImportPayload): string {
  return createHash('sha256').update(canonical(payload)).digest('hex');
}

function hasDirectedCycle(nodes: Set<string>, adj: Map<string, string[]>): boolean {
  // Iterative three-color DFS: O(V + E), no recursion depth limit.
  const state = new Map<string, 1 | 2>(); // 1 = visiting, 2 = done
  for (const start of nodes) {
    if (state.has(start)) continue;
    const stack: Array<{ id: string; idx: number }> = [{ id: start, idx: 0 }];
    state.set(start, 1);
    while (stack.length > 0) {
      const top = stack[stack.length - 1];
      const nextList = adj.get(top.id);
      if (!nextList || top.idx >= nextList.length) {
        state.set(top.id, 2);
        stack.pop();
        continue;
      }
      const next = nextList[top.idx++];
      const s = state.get(next);
      if (s === 1) return true;
      if (!s) {
        state.set(next, 1);
        stack.push({ id: next, idx: 0 });
      }
    }
  }
  return false;
}

export function validateImport(payload: GenealogyImportPayload, today: string = todayInNepal()): GenealogyImportIssue[] {
  const issues: GenealogyImportIssue[] = [];
  const personIds = new Set<string>();
  const edgeIds = new Set<string>();
  const targets = new Set<string>();
  const names = new Set<string>();
  const edges = new Set<string>();
  const adj = new Map<string, string[]>();
  const currentBsYear = getCurrentBsDate()?.year ?? Number(today.slice(0, 4)) + 57;

  const issue = (entity: GenealogyImportIssue['entity'], sourceId: string, code: string) =>
    issues.push({ entity, sourceId, code });

  if (payload.evidenceSources !== undefined) {
    const sources = new Set<string>();
    for (const source of payload.evidenceSources) {
      if (sources.has(source.sourceId)) issue('SOURCE', source.sourceId, 'DUPLICATE_SOURCE_ID');
      sources.add(source.sourceId);
      // Source permission/review strings are untrusted evidence, never application approval.
      issue('SOURCE', source.sourceId, 'SOURCE_EVIDENCE_REVIEW_REQUIRED');
    }
    for (const person of payload.persons) if (!sources.has(person.sourceRef)) issue('PERSON', person.sourceId, 'DANGLING_EVIDENCE_REFERENCE');
    for (const link of payload.parentLinks) if (!sources.has(link.sourceRef)) issue('PARENT_LINK', link.sourceId, 'DANGLING_EVIDENCE_REFERENCE');
  }

  for (const p of payload.persons) {
    const add = (code: string) => issue('PERSON', p.sourceId, code);
    if (personIds.has(p.sourceId)) add('DUPLICATE_SOURCE_ID');
    personIds.add(p.sourceId);
    if (!['MALE', 'FEMALE', 'OTHER', 'UNKNOWN'].includes(p.gender)) add('UNSUPPORTED_GENDER');
    if (!['LIVING', 'DECEASED', 'UNKNOWN'].includes(p.livingStatus)) add('UNSUPPORTED_LIVING_STATUS');
    if (p.visibility !== 'PRIVATE') add('PRIVACY_REVIEW_REQUIRED');
    if (p.verification !== 'VERIFIED') add('VERIFICATION_REQUIRED');
    if (p.sourceNames) add('SOURCE_NAME_COMPONENTS_REVIEW_REQUIRED');
    if (p.sourceMetadata && !hasOnlyLineageNotes(p.sourceMetadata as Record<string, string>)) {
      add('PERSON_SOURCE_METADATA_REVIEW_REQUIRED');
    }
    if (p.consent !== 'GRANTED' && !(p.livingStatus === 'DECEASED' && p.consent === 'NOT_REQUIRED')) {
      add('CONSENT_REVIEW_REQUIRED');
    }
    if (p.death && p.livingStatus !== 'DECEASED') add('DEATH_STATUS_CONFLICT');

    for (const [kind, d] of [['BIRTH', p.birth], ['DEATH', p.death]] as const) {
      if (!d) continue;
      if (!['AD', 'BS', 'TITHI', 'UNKNOWN'].includes(d.calendar) || !['EXACT', 'MONTH', 'YEAR', 'APPROXIMATE', 'UNKNOWN'].includes(d.precision)) {
        add('UNSUPPORTED_DATE_METADATA');
        continue;
      }
      if (d.calendar === 'AD' && d.precision === 'EXACT') {
        if (!isValidIsoAdDate(d.value)) add('INVALID_AD_DATE');
        else if (d.value > today) add(kind === 'BIRTH' ? 'BIRTH_DATE_IN_FUTURE' : 'DEATH_DATE_IN_FUTURE');
      } else if (d.calendar === 'BS' && d.precision === 'YEAR') {
        if (!isValidBsYear(d.value)) add('INVALID_BS_DATE');
        else if (Number(d.value) > currentBsYear) add(kind === 'BIRTH' ? 'BIRTH_DATE_IN_FUTURE' : 'DEATH_DATE_IN_FUTURE');
      } else if (d.calendar === 'BS' && d.precision === 'EXACT') {
        let validShape = true;
        try {
          isBsOnlyDate(d.value, null, kind === 'BIRTH' ? 'birthDateBs' : 'deathDateBs');
        } catch {
          validShape = false;
        }
        if (!validShape) add('INVALID_BS_DATE');
        else {
          const checkDay = adDayForCheck(d);
          if (checkDay) {
            if (checkDay > today) add(kind === 'BIRTH' ? 'BIRTH_DATE_IN_FUTURE' : 'DEATH_DATE_IN_FUTURE');
          } else if (Number(d.value.slice(0, 4)) > currentBsYear) {
            add(kind === 'BIRTH' ? 'BIRTH_DATE_IN_FUTURE' : 'DEATH_DATE_IN_FUTURE');
          }
        }
      } else {
        add('DATE_AUTHORITY_REVIEW_REQUIRED');
      }
    }

    if (p.birth && p.death) {
      if (p.birth.calendar === 'AD' && p.death.calendar === 'AD' && p.birth.precision === 'EXACT' && p.death.precision === 'EXACT') {
        if (p.death.value < p.birth.value) add('DEATH_BEFORE_BIRTH');
      } else if (p.birth.calendar === 'BS' && p.death.calendar === 'BS') {
        if (p.birth.precision === 'EXACT' && p.death.precision === 'EXACT' && /^\d{4}-\d{2}-\d{2}$/.test(p.birth.value) && /^\d{4}-\d{2}-\d{2}$/.test(p.death.value)) {
          if (p.death.value < p.birth.value) add('DEATH_BEFORE_BIRTH');
        } else if (isValidBsYear(p.birth.value.slice(0, 4)) && isValidBsYear(p.death.value.slice(0, 4))) {
          if (Number(p.death.value.slice(0, 4)) < Number(p.birth.value.slice(0, 4))) add('DEATH_BEFORE_BIRTH');
        }
      } else {
        const bDay = adDayForCheck(p.birth);
        const dDay = adDayForCheck(p.death);
        if (bDay && dDay && dDay < bDay) add('DEATH_BEFORE_BIRTH');
      }
    }

    if (p.targetPersonId) {
      const tid = p.targetPersonId.toLowerCase();
      if (targets.has(tid)) add('DUPLICATE_TARGET_MAPPING');
      targets.add(tid);
    }
    const name = normalizeSearchQuery(p.nameNepali);
    if (names.has(name)) add('SOURCE_NAME_DUPLICATE_CANDIDATE');
    names.add(name);
  }

  for (const e of payload.parentLinks) {
    const add = (code: string) => issue('PARENT_LINK', e.sourceId, code);
    if (edgeIds.has(e.sourceId)) add('DUPLICATE_SOURCE_ID');
    edgeIds.add(e.sourceId);
    if (!personIds.has(e.parentSourceId) || !personIds.has(e.childSourceId)) add('DANGLING_PERSON_REFERENCE');
    if (e.parentSourceId === e.childSourceId) add('SELF_PARENT');
    if (!['BIOLOGICAL', 'ADOPTIVE'].includes(e.type)) add('UNSUPPORTED_PARENT_TYPE');
    if (e.verification !== 'VERIFIED') add('RELATIONSHIP_VERIFICATION_REQUIRED');
    if (e.sourceDetails) add('RELATIONSHIP_SOURCE_DETAILS_REVIEW_REQUIRED');
    const key = `${e.parentSourceId}\0${e.childSourceId}`;
    if (edges.has(key)) add('DUPLICATE_PARENT_PAIR');
    edges.add(key);
    const list = adj.get(e.parentSourceId);
    if (list) list.push(e.childSourceId);
    else adj.set(e.parentSourceId, [e.childSourceId]);
  }

  const unionIds = new Set<string>();
  const unionPairs = new Set<string>();
  const currentSpouseByPerson = new Map<string, string>();
  const evidenceIds = payload.evidenceSources === undefined ? null : new Set(payload.evidenceSources.map((s) => s.sourceId));
  for (const union of payload.unions || []) {
    const add = (code: string) => issue('UNION', union.sourceId, code);
    if (unionIds.has(union.sourceId)) add('DUPLICATE_SOURCE_ID');
    unionIds.add(union.sourceId);
    if (!personIds.has(union.partner1SourceId) || !personIds.has(union.partner2SourceId)) add('DANGLING_PERSON_REFERENCE');
    if (union.partner1SourceId === union.partner2SourceId) add('SELF_UNION');
    if (evidenceIds && !evidenceIds.has(union.sourceRef)) add('DANGLING_EVIDENCE_REFERENCE');

    if (!isOrdinarySpouseUnion(union)) {
      // Historical unions, ceremony details, order claims or type claims require explicit reconciliation.
      add('UNION_SOURCE_REVIEW_REQUIRED');
      continue;
    }

    const lo = union.partner1SourceId < union.partner2SourceId ? union.partner1SourceId : union.partner2SourceId;
    const hi = union.partner1SourceId < union.partner2SourceId ? union.partner2SourceId : union.partner1SourceId;
    const pairKey = `${lo}\0${hi}`;
    if (unionPairs.has(pairKey)) {
      add('DUPLICATE_UNION_PAIR');
    } else {
      unionPairs.add(pairKey);
      if (edges.has(`${union.partner1SourceId}\0${union.partner2SourceId}`) || edges.has(`${union.partner2SourceId}\0${union.partner1SourceId}`)) {
        add('SPOUSE_IS_PARENT_CHILD');
      }
      if (union.partner1SourceId !== union.partner2SourceId) {
        for (const [person, other] of [[union.partner1SourceId, union.partner2SourceId], [union.partner2SourceId, union.partner1SourceId]] as const) {
          const existing = currentSpouseByPerson.get(person);
          if (existing && existing !== other) {
            add('MULTIPLE_CURRENT_SPOUSES');
          } else {
            currentSpouseByPerson.set(person, other);
          }
        }
      }
    }
  }

  const branchIds = new Set<string>();
  const residenceIds = new Set<string>();
  const branchParents = new Map<string, string[]>();
  for (const branch of payload.branches || []) {
    const add = (code: string) => issue('BRANCH', branch.sourceId, code);
    if (branchIds.has(branch.sourceId)) add('DUPLICATE_SOURCE_ID');
    branchIds.add(branch.sourceId);
    if (branch.authorityPersonSourceId && !personIds.has(branch.authorityPersonSourceId)) add('DANGLING_PERSON_REFERENCE');
    if (branch.sourceRef && evidenceIds && !evidenceIds.has(branch.sourceRef)) add('DANGLING_EVIDENCE_REFERENCE');
    if (branch.parentSourceId === branch.sourceId) add('SELF_BRANCH_PARENT');
    if (branch.parentSourceId) {
      const list = branchParents.get(branch.sourceId);
      if (list) list.push(branch.parentSourceId);
      else branchParents.set(branch.sourceId, [branch.parentSourceId]);
    }
    add('BRANCH_SOURCE_REVIEW_REQUIRED');
  }
  for (const branch of payload.branches || []) {
    if (branch.parentSourceId && !branchIds.has(branch.parentSourceId)) issue('BRANCH', branch.sourceId, 'DANGLING_BRANCH_REFERENCE');
  }
  if (hasDirectedCycle(branchIds, branchParents)) issue('BATCH', payload.datasetKey, 'BRANCH_CYCLE');
  if (payload.branches !== undefined) {
    for (const person of payload.persons) {
      if (person.sourceMetadata?.branchSourceId && !branchIds.has(person.sourceMetadata.branchSourceId)) {
        issue('PERSON', person.sourceId, 'DANGLING_BRANCH_REFERENCE');
      }
    }
    for (const source of payload.evidenceSources || []) {
      if (source.relatedBranchId && !branchIds.has(source.relatedBranchId)) {
        issue('SOURCE', source.sourceId, 'DANGLING_BRANCH_REFERENCE');
      }
    }
  }

  for (const residence of payload.residences || []) {
    const add = (code: string) => issue('RESIDENCE', residence.sourceId, code);
    if (residenceIds.has(residence.sourceId)) add('DUPLICATE_SOURCE_ID');
    residenceIds.add(residence.sourceId);
    if (!personIds.has(residence.personSourceId)) add('DANGLING_PERSON_REFERENCE');
    if (evidenceIds && !evidenceIds.has(residence.sourceRef)) add('DANGLING_EVIDENCE_REFERENCE');
    add('RESIDENCE_SOURCE_REVIEW_REQUIRED');
  }
  const contactIds = new Set<string>();
  for (const contact of payload.privateContacts || []) {
    const add = (code: string) => issue('PRIVATE_CONTACT', contact.sourceId, code);
    if (contactIds.has(contact.sourceId)) add('DUPLICATE_SOURCE_ID');
    contactIds.add(contact.sourceId);
    if (!personIds.has(contact.personSourceId)) add('DANGLING_PERSON_REFERENCE');
    add('PRIVATE_CONTACT_SOURCE_REVIEW_REQUIRED');
  }
  const claimIds = new Set<string>();
  const entityIds = new Map<string, Set<string>>([
    ['PERSON', personIds],
    ['PARENT_LINK', edgeIds],
    ['UNION', unionIds],
    ['BRANCH', branchIds],
    ['RESIDENCE', residenceIds],
    ['PRIVATE_CONTACT', contactIds],
  ]);
  if (evidenceIds) entityIds.set('SOURCE', evidenceIds);
  for (const claim of payload.claims || []) {
    const add = (code: string) => issue('CLAIM', claim.sourceId, code);
    if (claimIds.has(claim.sourceId)) add('DUPLICATE_SOURCE_ID');
    claimIds.add(claim.sourceId);
    const ids = entityIds.get(claim.entityType);
    if (ids) {
      if (!ids.has(claim.entitySourceId)) add('DANGLING_ENTITY_REFERENCE');
    } else {
      add('CLAIM_ENTITY_MAPPING_REVIEW_REQUIRED');
    }
    if (evidenceIds && [claim.claimASourceRef, claim.claimBSourceRef, claim.decisionEvidenceRef].some((ref) => ref && !evidenceIds.has(ref))) {
      add('DANGLING_EVIDENCE_REFERENCE');
    }
    add('CLAIM_SOURCE_REVIEW_REQUIRED');
  }

  if (hasDirectedCycle(personIds, adj)) issue('BATCH', payload.datasetKey, 'PARENT_CYCLE');
  return issues;
}
