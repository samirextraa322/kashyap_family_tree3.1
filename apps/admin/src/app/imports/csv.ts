import type {
  GenealogyImportParent,
  GenealogyImportPayload,
  GenealogyImportPerson,
  GenealogyImportUnion,
} from '@kashyap/contracts';

export const MAX_CSV_ROWS = 2000;
export const SERVER_MAX_PERSONS_PER_BATCH = 200;
export const SERVER_MAX_LINKS_PER_BATCH = 400;
export const TEMPLATE_FILENAME = 'family-import-template.csv';

export const CSV_HEADERS = [
  'Row number',
  'Name in Nepali',
  'Name in English',
  'Gender',
  'Living or passed away',
  'Birth year (BS)',
  "Father's row",
  "Mother's row",
  "Husband/wife's row",
  'Notes',
] as const;

export type CsvColumnKey =
  | 'rowNumber'
  | 'nameNepali'
  | 'nameEnglish'
  | 'gender'
  | 'livingStatus'
  | 'birthYearBs'
  | 'fatherRow'
  | 'motherRow'
  | 'spouseRow'
  | 'notes';

const HEADER_ALIASES: Record<CsvColumnKey, string[]> = {
  rowNumber: ['row number', 'row', 'row no', 'row #', 'sn', 's.n.', 'id'],
  nameNepali: ['name in nepali', 'nepali name', 'name (nepali)', 'name ne', 'full name nepali'],
  nameEnglish: ['name in english', 'english name', 'name (english)', 'name en', 'full name english'],
  gender: ['gender', 'sex'],
  livingStatus: [
    'living or passed away',
    'living status',
    'living or deceased',
    'status',
    'alive or passed away',
  ],
  birthYearBs: [
    'birth year (bs)',
    'birth year bs',
    'birth year',
    'bs birth year',
    'born (bs)',
  ],
  fatherRow: ["father's row", 'fathers row', 'father row', 'father'],
  motherRow: ["mother's row", 'mothers row', 'mother row', 'mother'],
  spouseRow: [
    "husband/wife's row",
    'husband/wifes row',
    'husband or wife row',
    'spouse row',
    "spouse's row",
    'partner row',
    'spouse',
  ],
  notes: ['notes', 'note', 'remarks', 'comment', 'comments'],
};

const EXAMPLE_MARKER = '[EXAMPLE - skipped automatically]';

export interface SpreadsheetPersonRow {
  rowNumber: number;
  lineNumber: number;
  nameNepali: string;
  nameEnglish?: string;
  gender: 'MALE' | 'FEMALE' | 'OTHER' | 'UNKNOWN';
  livingStatus: 'LIVING' | 'DECEASED' | 'UNKNOWN';
  birthYearBs?: number;
  fatherRow?: number;
  motherRow?: number;
  spouseRow?: number;
  notes?: string;
  generation: number;
  sourceId: string;
}

export interface SpreadsheetProblem {
  rowNumber: number | null;
  lineNumber?: number;
  name?: string;
  message: string;
  kind: 'error' | 'warning';
}

export interface CouplePair {
  partnerA: number;
  partnerB: number;
}

export interface FamilyGroupPreview {
  key: string;
  generation: number;
  parents: SpreadsheetPersonRow[];
  children: SpreadsheetPersonRow[];
}

export interface ParsedFamilySpreadsheet {
  rows: SpreadsheetPersonRow[];
  problems: SpreadsheetProblem[];
  skippedExamples: number;
  skippedBlankRows: number;
  peopleCount: number;
  coupleCount: number;
  generationCount: number;
  couples: CouplePair[];
  families: FamilyGroupPreview[];
  extrasCount: {
    birthYears: number;
    couples: number;
    notes: number;
  };
  duplicateNamesInSheet: number[];
}

export function normalizeDigits(value: string): string {
  return value.replace(/[०-९]/g, (ch) => String(ch.charCodeAt(0) - 0x0966));
}

function cleanHeader(raw: string): string {
  return raw
    .replace(/^\uFEFF/, '')
    .replace(/[’‘]/g, "'")
    .trim()
    .toLowerCase()
    .replace(/\s+/g, ' ');
}

function stripControlChars(value: string): string {
  return value.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '');
}

/**
 * Escapes a value for safe CSV export. Prefixes cells starting with spreadsheet
 * formula characters (=, +, -, @, tab, CR) with a leading apostrophe so Excel
 * and Google Sheets never run them as formulas.
 */
export function csvEscapeCell(value: string | number | null | undefined): string {
  const raw = value === null || value === undefined ? '' : String(value);
  const trimmedStart = raw.replace(/^ +/, '');
  const needsFormulaGuard =
    raw.length > 0 &&
    (/^[=+\-@\t\r]/.test(raw) || /^[=+\-@]/.test(trimmedStart));
  const safe = needsFormulaGuard ? `'${raw}` : raw;
  if (/[",\r\n]/.test(safe)) {
    return `"${safe.replace(/"/g, '""')}"`;
  }
  return safe;
}

export function buildTemplateCsv(): string {
  const examples: string[][] = [
    [
      '1',
      'उदाहरण पिता नमूना',
      'Example Father Sample',
      'Male',
      'Passed away',
      '1990',
      '',
      '',
      '2',
      `${EXAMPLE_MARKER} Fictional row — delete or leave as is`,
    ],
    [
      '2',
      'उदाहरण माता नमूना',
      'Example Mother Sample',
      'Female',
      'Living',
      '1995',
      '',
      '',
      '1',
      `${EXAMPLE_MARKER} Fictional row — delete or leave as is`,
    ],
    [
      '3',
      'उदाहरण सन्तान नमूना',
      'Example Child Sample',
      'Female',
      'Living',
      '',
      '1',
      '2',
      '',
      `${EXAMPLE_MARKER} Birth year is optional; leave blank if unknown`,
    ],
  ];
  const lines = [CSV_HEADERS.map(csvEscapeCell).join(',')];
  for (const row of examples) {
    lines.push(row.map(csvEscapeCell).join(','));
  }
  return `\uFEFF${lines.join('\r\n')}\r\n`;
}

/**
 * RFC 4180 CSV parser supporting UTF-8 BOM, CRLF/LF/CR, quoted fields,
 * escaped quotes (""), commas inside quotes, and line breaks inside quotes.
 */
export function parseCsvRows(input: string): { rows: string[][]; error?: string } {
  const text = input.startsWith('\uFEFF') ? input.slice(1) : input;
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let inQuotes = false;

  for (let i = 0; i < text.length; i++) {
    const ch = text[i];

    if (inQuotes) {
      if (ch === '"') {
        if (text[i + 1] === '"') {
          field += '"';
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field += ch;
      }
      continue;
    }

    if (ch === '"') {
      if (field.length > 0) {
        return {
          rows: [],
          error: `Line ${rows.length + 1}: Unexpected quote mark inside a cell. Save the file as standard CSV and try again.`,
        };
      }
      inQuotes = true;
      continue;
    }

    if (ch === ',') {
      row.push(field);
      field = '';
      continue;
    }

    if (ch === '\r') {
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
      if (text[i + 1] === '\n') i++;
      continue;
    }

    if (ch === '\n') {
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
      continue;
    }

    field += ch;
  }

  if (inQuotes) {
    return {
      rows: [],
      error: 'A quoted cell in this CSV file was not closed. Check for a missing quote mark (") and save again.',
    };
  }

  if (field.length > 0 || row.length > 0) {
    row.push(field);
    rows.push(row);
  }

  return { rows };
}

function isBlankRow(cells: string[]): boolean {
  return cells.every((c) => c.trim() === '');
}

function isExampleRow(cells: Record<CsvColumnKey, string>): boolean {
  const notes = cells.notes.toLowerCase();
  const rowRaw = cells.rowNumber.trim().toLowerCase();
  if (notes.includes('[example') || notes.includes('example row - will be skipped')) {
    return true;
  }
  if (rowRaw.startsWith('ex-') || rowRaw.startsWith('example')) {
    return true;
  }
  if (
    cells.nameNepali.trim().startsWith('उदाहरण ') &&
    cells.nameEnglish.trim().toLowerCase().startsWith('example ')
  ) {
    return true;
  }
  return false;
}

function parsePositiveInt(raw: string): number | null {
  const normalized = normalizeDigits(raw).trim();
  if (!normalized) return null;
  if (!/^\d{1,7}$/.test(normalized)) return null;
  const n = Number(normalized);
  return Number.isSafeInteger(n) && n >= 1 ? n : null;
}

function parseGender(
  raw: string,
): { value: SpreadsheetPersonRow['gender']; invalid: boolean } {
  const v = raw.trim().toLowerCase();
  if (!v || v === 'unknown' || v === 'थाहा छैन') return { value: 'UNKNOWN', invalid: false };
  if (v === 'male' || v === 'm' || v === 'पुरुष') return { value: 'MALE', invalid: false };
  if (v === 'female' || v === 'f' || v === 'महिला') return { value: 'FEMALE', invalid: false };
  if (v === 'other' || v === 'o' || v === 'अन्य') return { value: 'OTHER', invalid: false };
  return { value: 'UNKNOWN', invalid: true };
}

function parseLivingStatus(
  raw: string,
): { value: SpreadsheetPersonRow['livingStatus']; invalid: boolean } {
  const v = raw.trim().toLowerCase();
  if (!v || v === 'unknown' || v === 'थाहा छैन') return { value: 'UNKNOWN', invalid: false };
  if (v === 'living' || v === 'alive' || v === 'जीवित') return { value: 'LIVING', invalid: false };
  if (
    v === 'passed away' ||
    v === 'deceased' ||
    v === 'dead' ||
    v === 'passed' ||
    v === 'late' ||
    v === 'दिवंगत' ||
    v === 'स्वर्गीय'
  ) {
    return { value: 'DECEASED', invalid: false };
  }
  return { value: 'UNKNOWN', invalid: true };
}

function rowLabel(rowNumber: number | null, name?: string): string {
  const prefix = rowNumber !== null ? `Row ${rowNumber}` : 'Row';
  const cleanName = name?.trim();
  return cleanName ? `${prefix}, ${cleanName}` : prefix;
}

function normalizeNameForCheck(value: string): string {
  return value.normalize('NFKC').replace(/\s+/g, ' ').trim().toLowerCase();
}

function emptyParsed(message: string): ParsedFamilySpreadsheet {
  return {
    rows: [],
    problems: [{ rowNumber: null, message, kind: 'error' }],
    skippedExamples: 0,
    skippedBlankRows: 0,
    peopleCount: 0,
    coupleCount: 0,
    generationCount: 0,
    couples: [],
    families: [],
    extrasCount: { birthYears: 0, couples: 0, notes: 0 },
    duplicateNamesInSheet: [],
  };
}

function mapHeaders(headerRow: string[]): {
  columnIndex: Partial<Record<CsvColumnKey, number>>;
  missing: string[];
} {
  const columnIndex: Partial<Record<CsvColumnKey, number>> = {};
  headerRow.forEach((raw, idx) => {
    const cleaned = cleanHeader(raw);
    if (!cleaned) return;
    for (const key of Object.keys(HEADER_ALIASES) as CsvColumnKey[]) {
      if (columnIndex[key] === undefined && HEADER_ALIASES[key].includes(cleaned)) {
        columnIndex[key] = idx;
      }
    }
  });
  const missing: string[] = [];
  if (columnIndex.rowNumber === undefined) missing.push('Row number');
  if (columnIndex.nameNepali === undefined) missing.push('Name in Nepali');
  return { columnIndex, missing };
}

function buildCouplesAndFamilies(rows: SpreadsheetPersonRow[]): {
  couples: CouplePair[];
  families: FamilyGroupPreview[];
} {
  const byRow = new Map<number, SpreadsheetPersonRow>();
  for (const r of rows) byRow.set(r.rowNumber, r);

  const coupleKeys = new Set<string>();
  const couples: CouplePair[] = [];
  const addCouple = (a: number, b: number) => {
    if (a === b || !byRow.has(a) || !byRow.has(b)) return;
    const lo = Math.min(a, b);
    const hi = Math.max(a, b);
    const key = `${lo}:${hi}`;
    if (!coupleKeys.has(key)) {
      coupleKeys.add(key);
      couples.push({ partnerA: lo, partnerB: hi });
    }
  };

  const familyMap = new Map<string, FamilyGroupPreview>();
  const ensureFamily = (key: string, parentRows: SpreadsheetPersonRow[]) => {
    const existing = familyMap.get(key);
    if (existing) return existing;
    const gen = parentRows.reduce((m, p) => Math.min(m, p.generation), Infinity);
    const group: FamilyGroupPreview = {
      key,
      generation: Number.isFinite(gen) ? gen : 1,
      parents: parentRows,
      children: [],
    };
    familyMap.set(key, group);
    return group;
  };

  const parentedRows = new Set<number>();
  for (const r of rows) {
    if (r.spouseRow !== undefined) addCouple(r.rowNumber, r.spouseRow);
    const pIds = [r.fatherRow, r.motherRow].filter(
      (id): id is number => id !== undefined && byRow.has(id),
    );
    const uniqueParentIds = Array.from(new Set(pIds)).sort((a, b) => a - b);
    if (uniqueParentIds.length === 2) {
      addCouple(uniqueParentIds[0], uniqueParentIds[1]);
    }
    if (uniqueParentIds.length > 0) {
      parentedRows.add(r.rowNumber);
      const key = `p:${uniqueParentIds.join('+')}`;
      const parents = uniqueParentIds.map((id) => byRow.get(id)!);
      ensureFamily(key, parents).children.push(r);
    }
  }

  // Also include childless couples so every couple appears in the family preview.
  for (const c of couples) {
    const pairKey = `p:${c.partnerA}+${c.partnerB}`;
    if (!familyMap.has(pairKey)) {
      ensureFamily(pairKey, [byRow.get(c.partnerA)!, byRow.get(c.partnerB)!]);
    }
  }

  // Include standalone roots who have neither parents nor children nor a spouse shown above.
  const shownAsParentOrPartner = new Set<number>();
  familyMap.forEach((g) => {
    for (const p of g.parents) shownAsParentOrPartner.add(p.rowNumber);
  });
  const unlinked = rows.filter(
    (r) => !parentedRows.has(r.rowNumber) && !shownAsParentOrPartner.has(r.rowNumber),
  );
  if (unlinked.length > 0) {
    familyMap.set('standalone', {
      key: 'standalone',
      generation: 1,
      parents: [],
      children: unlinked,
    });
  }

  const families = Array.from(familyMap.values()).sort((a, b) => {
    if (a.key === 'standalone') return 1;
    if (b.key === 'standalone') return -1;
    if (a.generation !== b.generation) return a.generation - b.generation;
    return (a.parents[0]?.rowNumber ?? 0) - (b.parents[0]?.rowNumber ?? 0);
  });

  return { couples, families };
}

function computeGenerations(
  rows: SpreadsheetPersonRow[],
  problems: SpreadsheetProblem[],
): number {
  const byRow = new Map<number, SpreadsheetPersonRow>();
  for (const r of rows) byRow.set(r.rowNumber, r);

  const depth = new Map<number, number>();
  const visiting = new Set<number>();
  const cycleReported = new Set<number>();

  const resolve = (rowNumber: number): number => {
    const cached = depth.get(rowNumber);
    if (cached !== undefined) return cached;
    if (visiting.has(rowNumber)) {
      if (!cycleReported.has(rowNumber)) {
        cycleReported.add(rowNumber);
        const person = byRow.get(rowNumber);
        problems.push({
          rowNumber,
          lineNumber: person?.lineNumber,
          name: person?.nameNepali || person?.nameEnglish,
          kind: 'error',
          message: `${rowLabel(rowNumber, person?.nameNepali || person?.nameEnglish)}: creates a family loop (a person cannot be their own ancestor).`,
        });
      }
      return 1;
    }
    visiting.add(rowNumber);
    const person = byRow.get(rowNumber);
    let maxParent = 0;
    if (person) {
      for (const pRow of [person.fatherRow, person.motherRow]) {
        if (pRow !== undefined && byRow.has(pRow)) {
          const parentDepth = resolve(pRow);
          if (parentDepth > maxParent) maxParent = parentDepth;
        }
      }
    }
    visiting.delete(rowNumber);
    const result = Math.min(maxParent + 1, 100);
    depth.set(rowNumber, result);
    if (maxParent + 1 > 100 && person) {
      problems.push({
        rowNumber,
        lineNumber: person.lineNumber,
        name: person.nameNepali || person.nameEnglish,
        kind: 'error',
        message: `${rowLabel(rowNumber, person.nameNepali)}: family tree is deeper than 100 levels. Check parent row numbers.`,
      });
    }
    return result;
  };

  let maxGen = 0;
  for (const r of rows) {
    r.generation = resolve(r.rowNumber);
    if (r.generation > maxGen) maxGen = r.generation;
  }
  return maxGen;
}

export function parseFamilyCsv(rawText: string): ParsedFamilySpreadsheet {
  if (!rawText || !rawText.trim()) {
    return emptyParsed('The file is empty. Download the template and fill in your family rows.');
  }

  const csv = parseCsvRows(rawText);
  if (csv.error) return emptyParsed(csv.error);

  const nonEmptyLines = csv.rows
    .map((cells, idx) => ({ cells, lineNumber: idx + 1 }))
    .filter(({ cells }) => !isBlankRow(cells));
  const skippedBlankRows = csv.rows.length - nonEmptyLines.length;

  if (nonEmptyLines.length === 0) {
    return emptyParsed('No header row found. Download the template and keep the first row.');
  }

  const { columnIndex, missing } = mapHeaders(nonEmptyLines[0].cells);
  if (missing.length > 0) {
    return emptyParsed(
      `Missing required column${missing.length === 1 ? '' : 's'}: ${missing.join(', ')}. Keep the template headings in the first row.`,
    );
  }

  const dataLines = nonEmptyLines.slice(1);
  if (dataLines.length > MAX_CSV_ROWS) {
    return emptyParsed(
      `This file has ${dataLines.length.toLocaleString()} rows. The maximum is ${MAX_CSV_ROWS.toLocaleString()} rows per file. Split the spreadsheet into smaller files and try again.`,
    );
  }

  const problems: SpreadsheetProblem[] = [];
  const rows: SpreadsheetPersonRow[] = [];
  const seenRowNumbers = new Set<number>();
  let skippedExamples = 0;

  const cell = (cells: string[], key: CsvColumnKey): string => {
    const idx = columnIndex[key];
    return idx === undefined ? '' : stripControlChars(cells[idx] ?? '');
  };

  for (const { cells, lineNumber } of dataLines) {
    const values: Record<CsvColumnKey, string> = {
      rowNumber: cell(cells, 'rowNumber'),
      nameNepali: cell(cells, 'nameNepali'),
      nameEnglish: cell(cells, 'nameEnglish'),
      gender: cell(cells, 'gender'),
      livingStatus: cell(cells, 'livingStatus'),
      birthYearBs: cell(cells, 'birthYearBs'),
      fatherRow: cell(cells, 'fatherRow'),
      motherRow: cell(cells, 'motherRow'),
      spouseRow: cell(cells, 'spouseRow'),
      notes: cell(cells, 'notes'),
    };

    if (isExampleRow(values)) {
      skippedExamples++;
      continue;
    }

    const displayName = values.nameNepali.trim() || values.nameEnglish.trim();
    const rowNumber = parsePositiveInt(values.rowNumber);
    if (rowNumber === null) {
      problems.push({
        rowNumber: null,
        lineNumber,
        name: displayName || undefined,
        kind: 'error',
        message: `Spreadsheet line ${lineNumber}${displayName ? ` (${displayName})` : ''}: row number must be a positive whole number.`,
      });
      continue;
    }

    if (seenRowNumbers.has(rowNumber)) {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName || undefined,
        kind: 'error',
        message: `${rowLabel(rowNumber, displayName)}: this row number is used more than once. Give each person a unique row number.`,
      });
      continue;
    }
    seenRowNumbers.add(rowNumber);

    const nameNepali = values.nameNepali.trim();
    if (!nameNepali) {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName || undefined,
        kind: 'error',
        message: `${rowLabel(rowNumber, values.nameEnglish)}: Name in Nepali is missing.`,
      });
    } else if (nameNepali.length > 255) {
      problems.push({
        rowNumber,
        lineNumber,
        name: nameNepali.slice(0, 40),
        kind: 'error',
        message: `${rowLabel(rowNumber)}: Name in Nepali is longer than 255 characters.`,
      });
    }

    const nameEnglish = values.nameEnglish.trim() || undefined;
    if (nameEnglish && nameEnglish.length > 255) {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName,
        kind: 'error',
        message: `${rowLabel(rowNumber, displayName)}: Name in English is longer than 255 characters.`,
      });
    }

    const gender = parseGender(values.gender);
    if (gender.invalid) {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName,
        kind: 'error',
        message: `${rowLabel(rowNumber, displayName)}: Gender "${values.gender.trim()}" was not recognised. Use Male, Female, Other, or leave blank.`,
      });
    }

    const living = parseLivingStatus(values.livingStatus);
    if (living.invalid) {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName,
        kind: 'error',
        message: `${rowLabel(rowNumber, displayName)}: Living status "${values.livingStatus.trim()}" was not recognised. Use Living, Passed away, or leave blank.`,
      });
    }

    let birthYearBs: number | undefined;
    const rawBirth = values.birthYearBs.trim();
    if (rawBirth) {
      const parsedYear = parsePositiveInt(rawBirth);
      if (parsedYear === null || parsedYear < 1500 || parsedYear > 2200) {
        problems.push({
          rowNumber,
          lineNumber,
          name: displayName,
          kind: 'error',
          message: `${rowLabel(rowNumber, displayName)}: Birth year (BS) "${rawBirth}" must be a year between 1500 and 2200, or leave blank.`,
        });
      } else {
        birthYearBs = parsedYear;
      }
    }

    const parseRef = (raw: string, label: string): number | undefined => {
      const trimmed = raw.trim();
      if (!trimmed) return undefined;
      const ref = parsePositiveInt(trimmed);
      if (ref === null) {
        problems.push({
          rowNumber,
          lineNumber,
          name: displayName,
          kind: 'error',
          message: `${rowLabel(rowNumber, displayName)}: ${label} "${trimmed}" must be a row number, or leave blank.`,
        });
        return undefined;
      }
      if (ref === rowNumber) {
        problems.push({
          rowNumber,
          lineNumber,
          name: displayName,
          kind: 'error',
          message: `${rowLabel(rowNumber, displayName)}: ${label} cannot point to their own row.`,
        });
        return undefined;
      }
      return ref;
    };

    const fatherRow = parseRef(values.fatherRow, "father's row");
    const motherRow = parseRef(values.motherRow, "mother's row");
    const spouseRow = parseRef(values.spouseRow, "husband/wife's row");

    if (fatherRow !== undefined && motherRow !== undefined && fatherRow === motherRow) {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName,
        kind: 'error',
        message: `${rowLabel(rowNumber, displayName)}: father's row and mother's row cannot be the same row (${fatherRow}).`,
      });
    }

    const notesRaw = values.notes.replace(/\r\n/g, ' ').replace(/[\r\n]/g, ' ').trim();
    const notes = notesRaw ? notesRaw.slice(0, 1000) : undefined;

    rows.push({
      rowNumber,
      lineNumber,
      nameNepali: nameNepali || '(Missing name)',
      ...(nameEnglish ? { nameEnglish } : {}),
      gender: gender.value,
      livingStatus: living.value,
      ...(birthYearBs !== undefined ? { birthYearBs } : {}),
      ...(fatherRow !== undefined ? { fatherRow } : {}),
      ...(motherRow !== undefined ? { motherRow } : {}),
      ...(spouseRow !== undefined ? { spouseRow } : {}),
      ...(notes ? { notes } : {}),
      generation: 1,
      sourceId: `R-${rowNumber}`,
    });
  }

  if (rows.length === 0 && problems.length === 0) {
    return {
      ...emptyParsed(
        skippedExamples > 0
          ? 'Only the example rows were found. Add your family members under the header row and upload again.'
          : 'No people were found in this file. Add rows below the header and try again.',
      ),
      skippedExamples,
      skippedBlankRows,
    };
  }

  const rowSet = new Set(rows.map((r) => r.rowNumber));
  for (const r of rows) {
    if (r.fatherRow !== undefined && !rowSet.has(r.fatherRow)) {
      problems.push({
        rowNumber: r.rowNumber,
        lineNumber: r.lineNumber,
        name: r.nameNepali,
        kind: 'error',
        message: `${rowLabel(r.rowNumber, r.nameNepali)}: their father's row ${r.fatherRow} does not exist.`,
      });
    }
    if (r.motherRow !== undefined && !rowSet.has(r.motherRow)) {
      problems.push({
        rowNumber: r.rowNumber,
        lineNumber: r.lineNumber,
        name: r.nameNepali,
        kind: 'error',
        message: `${rowLabel(r.rowNumber, r.nameNepali)}: their mother's row ${r.motherRow} does not exist.`,
      });
    }
    if (r.spouseRow !== undefined && !rowSet.has(r.spouseRow)) {
      problems.push({
        rowNumber: r.rowNumber,
        lineNumber: r.lineNumber,
        name: r.nameNepali,
        kind: 'error',
        message: `${rowLabel(r.rowNumber, r.nameNepali)}: their husband/wife's row ${r.spouseRow} does not exist.`,
      });
    }
  }

  const nameSeen = new Map<string, number>();
  const duplicateNamesInSheet: number[] = [];
  for (const r of rows) {
    const key = normalizeNameForCheck(r.nameNepali);
    if (!key || r.nameNepali === '(Missing name)') continue;
    const prev = nameSeen.get(key);
    if (prev !== undefined) {
      duplicateNamesInSheet.push(r.rowNumber);
      problems.push({
        rowNumber: r.rowNumber,
        lineNumber: r.lineNumber,
        name: r.nameNepali,
        kind: 'warning',
        message: `${rowLabel(r.rowNumber, r.nameNepali)}: same Nepali name as Row ${prev}. If they are different people, keep both; the server will flag them for review.`,
      });
    } else {
      nameSeen.set(key, r.rowNumber);
    }
  }

  const generationCount = computeGenerations(rows, problems);
  const { couples, families } = buildCouplesAndFamilies(rows);

  const extrasCount = {
    birthYears: rows.filter((r) => r.birthYearBs !== undefined).length,
    couples: couples.length,
    notes: rows.filter((r) => r.notes !== undefined).length,
  };

  return {
    rows,
    problems,
    skippedExamples,
    skippedBlankRows,
    peopleCount: rows.length,
    coupleCount: couples.length,
    generationCount,
    couples,
    families,
    extrasCount,
    duplicateNamesInSheet,
  };
}

export interface BuildPayloadOptions {
  datasetKey: string;
  branchId: string;
  sourceDescription: string;
  livingConsentConfirmed: boolean;
  includeExtrasAsReviewOnly?: boolean;
  skipRows?: Set<number>;
}

export function sanitizeDatasetKey(raw: string): string {
  const cleaned = raw
    .trim()
    .toUpperCase()
    .replace(/[^A-Z0-9_.:-]+/g, '_')
    .replace(/^[^A-Z0-9]+/, '')
    .slice(0, 70);
  return cleaned || `FAMILY_${Date.now()}`;
}

export function buildImportPayload(
  parsed: ParsedFamilySpreadsheet,
  opts: BuildPayloadOptions,
): GenealogyImportPayload {
  const skip = opts.skipRows ?? new Set<number>();
  const kept = parsed.rows.filter((r) => !skip.has(r.rowNumber));
  const keptSet = new Set(kept.map((r) => r.rowNumber));

  const persons: GenealogyImportPerson[] = kept.map((r) => {
    const consent =
      r.livingStatus === 'DECEASED'
        ? 'NOT_REQUIRED'
        : opts.livingConsentConfirmed
          ? 'GRANTED'
          : 'PENDING';
    const person: GenealogyImportPerson = {
      sourceId: r.sourceId,
      nameNepali: r.nameNepali,
      ...(r.nameEnglish ? { nameEnglish: r.nameEnglish } : {}),
      gender: r.gender,
      livingStatus: r.livingStatus,
      generation: r.generation,
      sourceRef: 'SHEET-1',
      consent,
      verification: 'VERIFIED',
      visibility: 'PRIVATE',
    };
    if (opts.includeExtrasAsReviewOnly) {
      if (r.birthYearBs !== undefined) {
        person.birth = { value: String(r.birthYearBs), calendar: 'BS', precision: 'YEAR' };
      }
      if (r.notes) {
        person.sourceMetadata = { lineageNotes: r.notes };
      }
    }
    return person;
  });

  const parentLinks: GenealogyImportParent[] = [];
  for (const r of kept) {
    if (r.fatherRow !== undefined && keptSet.has(r.fatherRow)) {
      parentLinks.push({
        sourceId: `PL-${r.rowNumber}-F`,
        parentSourceId: `R-${r.fatherRow}`,
        childSourceId: r.sourceId,
        type: 'BIOLOGICAL',
        sourceRef: 'SHEET-1',
        verification: 'VERIFIED',
      });
    }
    if (r.motherRow !== undefined && keptSet.has(r.motherRow)) {
      parentLinks.push({
        sourceId: `PL-${r.rowNumber}-M`,
        parentSourceId: `R-${r.motherRow}`,
        childSourceId: r.sourceId,
        type: 'BIOLOGICAL',
        sourceRef: 'SHEET-1',
        verification: 'VERIFIED',
      });
    }
  }

  const payload: GenealogyImportPayload = {
    schemaVersion: 1,
    datasetKey: sanitizeDatasetKey(opts.datasetKey),
    branchId: opts.branchId,
    sourceDescription: opts.sourceDescription.trim().slice(0, 1000),
    persons,
    parentLinks,
  };

  if (opts.includeExtrasAsReviewOnly && parsed.couples.length > 0) {
    const unions: GenealogyImportUnion[] = parsed.couples
      .filter((c) => keptSet.has(c.partnerA) && keptSet.has(c.partnerB))
      .slice(0, 200)
      .map((c) => ({
        sourceId: `U-${c.partnerA}-${c.partnerB}`,
        partner1SourceId: `R-${c.partnerA}`,
        partner2SourceId: `R-${c.partnerB}`,
        unionType: 'MARRIAGE',
        status: 'CURRENT',
        sourceRef: 'SHEET-1',
        visibility: 'PRIVATE',
      }));
    if (unions.length > 0) payload.unions = unions;
  }

  return payload;
}

export interface SplitBatchResult {
  batches: Array<{
    partNumber: number;
    totalParts: number;
    payload: GenealogyImportPayload;
    rowNumbers: number[];
    crossBatchParents: Array<{ childRow: number; parentRow: number; role: 'father' | 'mother' }>;
  }>;
}

/**
 * Splits a parsed spreadsheet (up to 2,000 rows) into server-sized batches
 * of at most 200 people and 400 parent links in generation order (parents first).
 * Reports any parent link that crosses a batch boundary so nothing is silently dropped.
 */
export function splitIntoServerBatches(
  parsed: ParsedFamilySpreadsheet,
  opts: BuildPayloadOptions,
): SplitBatchResult {
  const skip = opts.skipRows ?? new Set<number>();
  const ordered = parsed.rows
    .filter((r) => !skip.has(r.rowNumber))
    .slice()
    .sort((a, b) => a.generation - b.generation || a.rowNumber - b.rowNumber);

  const chunks: SpreadsheetPersonRow[][] = [];
  for (let i = 0; i < ordered.length; i += SERVER_MAX_PERSONS_PER_BATCH) {
    chunks.push(ordered.slice(i, i + SERVER_MAX_PERSONS_PER_BATCH));
  }

  const totalParts = Math.max(1, chunks.length);
  const batches = chunks.map((chunk, idx) => {
    const partNumber = idx + 1;
    const chunkRowSet = new Set(chunk.map((r) => r.rowNumber));
    const subset: ParsedFamilySpreadsheet = {
      ...parsed,
      rows: chunk,
      couples: parsed.couples.filter((c) => chunkRowSet.has(c.partnerA) && chunkRowSet.has(c.partnerB)),
    };
    const crossBatchParents: Array<{
      childRow: number;
      parentRow: number;
      role: 'father' | 'mother';
    }> = [];
    for (const r of chunk) {
      if (r.fatherRow !== undefined && !skip.has(r.fatherRow) && !chunkRowSet.has(r.fatherRow)) {
        crossBatchParents.push({ childRow: r.rowNumber, parentRow: r.fatherRow, role: 'father' });
      }
      if (r.motherRow !== undefined && !skip.has(r.motherRow) && !chunkRowSet.has(r.motherRow)) {
        crossBatchParents.push({ childRow: r.rowNumber, parentRow: r.motherRow, role: 'mother' });
      }
    }
    const baseKey = sanitizeDatasetKey(opts.datasetKey);
    const datasetKey = totalParts === 1 ? baseKey : `${baseKey.slice(0, 62)}_P${partNumber}`;
    return {
      partNumber,
      totalParts,
      payload: buildImportPayload(subset, { ...opts, datasetKey, skipRows: new Set() }),
      rowNumbers: chunk.map((r) => r.rowNumber),
      crossBatchParents,
    };
  });

  return { batches };
}

/**
 * Exports rows (including BS birth years, spouse links, and notes) as a safe CSV
 * with BOM and formula-injection escaping so nothing is lost when sending
 * promotable people + parent links to the server.
 */
export function buildKeptDetailsCsv(parsed: ParsedFamilySpreadsheet): string {
  const lines = [CSV_HEADERS.map(csvEscapeCell).join(',')];
  for (const r of parsed.rows) {
    const genderLabel =
      r.gender === 'MALE'
        ? 'Male'
        : r.gender === 'FEMALE'
          ? 'Female'
          : r.gender === 'OTHER'
            ? 'Other'
            : '';
    const livingLabel =
      r.livingStatus === 'LIVING'
        ? 'Living'
        : r.livingStatus === 'DECEASED'
          ? 'Passed away'
          : '';
    lines.push(
      [
        r.rowNumber,
        r.nameNepali,
        r.nameEnglish ?? '',
        genderLabel,
        livingLabel,
        r.birthYearBs ?? '',
        r.fatherRow ?? '',
        r.motherRow ?? '',
        r.spouseRow ?? '',
        r.notes ?? '',
      ]
        .map(csvEscapeCell)
        .join(','),
    );
  }
  return `\uFEFF${lines.join('\r\n')}\r\n`;
}

export function formatSummaryLine(people: number, couples: number, generations: number): string {
  const p = `${people.toLocaleString()} ${people === 1 ? 'person' : 'people'}`;
  const c = `${couples.toLocaleString()} ${couples === 1 ? 'couple' : 'couples'}`;
  const g = `${generations.toLocaleString()} ${generations === 1 ? 'generation' : 'generations'}`;
  return `${p}, ${c}, ${g}`;
}

/**
 * Builds the human-readable family preview and counts from an already-staged
 * server payload so reviewers see parents and children instead of raw JSON.
 */
export function buildPreviewFromPayload(payload: GenealogyImportPayload): {
  peopleCount: number;
  coupleCount: number;
  generationCount: number;
  families: FamilyGroupPreview[];
} {
  const idToRow = new Map<string, number>();
  payload.persons.forEach((p, idx) => {
    const match = /^R-(\d+)$/.exec(p.sourceId);
    idToRow.set(p.sourceId, match ? Number(match[1]) : idx + 1);
  });

  const rows: SpreadsheetPersonRow[] = payload.persons.map((p, idx) => {
    const rowNumber = idToRow.get(p.sourceId) ?? idx + 1;
    const birthYearBs =
      p.birth?.calendar === 'BS' && /^\d{4}$/.test(p.birth.value)
        ? Number(p.birth.value)
        : undefined;
    const gender: SpreadsheetPersonRow['gender'] =
      p.gender === 'MALE' || p.gender === 'FEMALE' || p.gender === 'OTHER'
        ? p.gender
        : 'UNKNOWN';
    const livingStatus: SpreadsheetPersonRow['livingStatus'] =
      p.livingStatus === 'LIVING' || p.livingStatus === 'DECEASED'
        ? p.livingStatus
        : 'UNKNOWN';
    return {
      rowNumber,
      lineNumber: idx + 1,
      nameNepali: p.nameNepali,
      ...(p.nameEnglish ? { nameEnglish: p.nameEnglish } : {}),
      gender,
      livingStatus,
      ...(birthYearBs !== undefined ? { birthYearBs } : {}),
      ...(p.sourceMetadata?.lineageNotes ? { notes: p.sourceMetadata.lineageNotes } : {}),
      generation: p.generation,
      sourceId: p.sourceId,
    };
  });

  const byRow = new Map<number, SpreadsheetPersonRow>();
  for (const r of rows) byRow.set(r.rowNumber, r);

  for (const link of payload.parentLinks) {
    const parentRow = idToRow.get(link.parentSourceId);
    const childRow = idToRow.get(link.childSourceId);
    if (parentRow === undefined || childRow === undefined) continue;
    const child = byRow.get(childRow);
    const parent = byRow.get(parentRow);
    if (!child || !parent) continue;
    if (parent.gender === 'FEMALE' && child.motherRow === undefined) {
      child.motherRow = parentRow;
    } else if (child.fatherRow === undefined) {
      child.fatherRow = parentRow;
    } else if (child.motherRow === undefined) {
      child.motherRow = parentRow;
    }
  }

  for (const union of payload.unions ?? []) {
    const a = idToRow.get(union.partner1SourceId);
    const b = idToRow.get(union.partner2SourceId);
    if (a !== undefined && b !== undefined) {
      const rowA = byRow.get(a);
      if (rowA && rowA.spouseRow === undefined) rowA.spouseRow = b;
    }
  }

  const { couples, families } = buildCouplesAndFamilies(rows);
  const generationCount = rows.reduce((m, r) => Math.max(m, r.generation), 0);
  return {
    peopleCount: rows.length,
    coupleCount: couples.length,
    generationCount,
    families,
  };
}
