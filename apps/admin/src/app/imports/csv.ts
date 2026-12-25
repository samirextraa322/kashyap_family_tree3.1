import type {
  GenealogyImportParent,
  GenealogyImportPayload,
  GenealogyImportPerson,
  GenealogyImportUnion,
} from '@kashyap/contracts';

export const MAX_CSV_ROWS = 2000;
export const SERVER_MAX_PERSONS_PER_BATCH = 2000;
export const SERVER_MAX_LINKS_PER_BATCH = 4000;
export const SERVER_MAX_UNIONS_PER_BATCH = 2000;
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
  | 'deathYearBs'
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
    'birth date (bs)',
    'birth date bs',
    'birth year',
    'bs birth year',
    'born (bs)',
  ],
  deathYearBs: [
    'death year (bs)',
    'death year bs',
    'death date (bs)',
    'death date bs',
    'death year',
    'bs death year',
    'died (bs)',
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
  birthDateBs?: string;
  deathYearBs?: number;
  deathDateBs?: string;
  fatherRow?: number;
  motherRow?: number;
  spouseRow?: number;
  notes?: string;
  generation: number | null;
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
  generation: number | null;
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
    const known = parentRows
      .map((p) => p.generation)
      .filter((g): g is number => typeof g === 'number');
    const group: FamilyGroupPreview = {
      key,
      generation: known.length > 0 ? Math.max(...known) : null,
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
      generation: null,
      parents: [],
      children: unlinked,
    });
  }

  const families = Array.from(familyMap.values()).sort((a, b) => {
    if (a.key === 'standalone') return 1;
    if (b.key === 'standalone') return -1;
    const ag = a.generation ?? 9999;
    const bg = b.generation ?? 9999;
    if (ag !== bg) return ag - bg;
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

  const parentsOf = (r: SpreadsheetPersonRow) =>
    [r.fatherRow, r.motherRow].filter((p): p is number => p !== undefined && byRow.has(p));

  const childrenByRow = new Map<number, number[]>();
  const spousesByRow = new Map<number, number[]>();
  const coParentsByRow = new Map<number, number[]>();
  const push = (map: Map<number, number[]>, key: number, val: number) => {
    const list = map.get(key);
    if (list) {
      if (!list.includes(val)) list.push(val);
    } else {
      map.set(key, [val]);
    }
  };

  for (const r of rows) {
    const pIds = parentsOf(r);
    for (const p of pIds) push(childrenByRow, p, r.rowNumber);
    if (pIds.length > 1) {
      for (const a of pIds) {
        for (const b of pIds) {
          if (a !== b) push(coParentsByRow, a, b);
        }
      }
    }
    if (r.spouseRow !== undefined && r.spouseRow !== r.rowNumber && byRow.has(r.spouseRow)) {
      push(spousesByRow, r.rowNumber, r.spouseRow);
      push(spousesByRow, r.spouseRow, r.rowNumber);
    }
  }

  // Detect cycles on parent links so reviewers still get a plain error message.
  const state = new Map<number, 1 | 2>();
  const cycleReported = new Set<number>();
  const dfs = (rowNumber: number) => {
    const s = state.get(rowNumber);
    if (s === 2) return;
    if (s === 1) {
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
      return;
    }
    state.set(rowNumber, 1);
    const person = byRow.get(rowNumber);
    if (person) {
      for (const p of parentsOf(person)) dfs(p);
    }
    state.set(rowNumber, 2);
  };
  for (const r of rows) dfs(r.rowNumber);

  // Founding ancestors: no parents, have children, and no explicit spouse/co-parent has parents.
  const hasParents = (rowNumber: number) => {
    const p = byRow.get(rowNumber);
    return p ? parentsOf(p).length > 0 : false;
  };
  const gen = new Map<number, number>();
  for (const r of rows) {
    if (hasParents(r.rowNumber) || !(childrenByRow.get(r.rowNumber)?.length)) continue;
    const partners = [
      ...(spousesByRow.get(r.rowNumber) ?? []),
      ...(coParentsByRow.get(r.rowNumber) ?? []),
    ];
    if (!partners.some((p) => hasParents(p))) {
      gen.set(r.rowNumber, 1);
    }
  }

  // Propagate parent -> child and spouse -> married-in spouse generations until stable.
  const sortedRows = rows.map((r) => r.rowNumber).sort((a, b) => a - b);
  for (let round = 0; round < 100; round++) {
    let changed = false;
    for (const rowNumber of sortedRows) {
      const person = byRow.get(rowNumber)!;
      if (hasParents(rowNumber)) {
        const parentGens = parentsOf(person)
          .map((p) => gen.get(p))
          .filter((g): g is number => g !== undefined);
        if (parentGens.length > 0) {
          const rawNext = Math.max(...parentGens) + 1;
          if (rawNext > 100 && round === 0) {
            problems.push({
              rowNumber,
              lineNumber: person.lineNumber,
              name: person.nameNepali,
              kind: 'error',
              message: `${rowLabel(rowNumber, person.nameNepali)}: family tree is deeper than 100 levels. Check parent row numbers.`,
            });
          }
          const next = Math.min(rawNext, 100);
          if (gen.get(rowNumber) !== next) {
            gen.set(rowNumber, next);
            changed = true;
          }
        }
      } else {
        const spouseGens = (spousesByRow.get(rowNumber) ?? [])
          .slice()
          .sort((a, b) => a - b)
          .map((s) => gen.get(s))
          .filter((g): g is number => g !== undefined);
        if (spouseGens.length > 0 && gen.get(rowNumber) === undefined) {
          gen.set(rowNumber, spouseGens[0]);
          changed = true;
        }
      }
    }
    if (!changed) break;
  }

  let maxGen = 0;
  for (const r of rows) {
    const resolved = gen.get(r.rowNumber) ?? null;
    r.generation = resolved;
    if (resolved !== null && resolved > maxGen) maxGen = resolved;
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
      deathYearBs: cell(cells, 'deathYearBs'),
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

    const parseBsDateOrYear = (
      raw: string,
      label: string,
    ): { year?: number; exact?: string } => {
      const normalized = normalizeDigits(raw).trim();
      if (!normalized) return {};
      const fullMatch = /^(\d{4})-(\d{2})-(\d{2})$/.exec(normalized);
      if (fullMatch) {
        const y = Number(fullMatch[1]);
        const m = Number(fullMatch[2]);
        const d = Number(fullMatch[3]);
        if (y < 1500 || y > 2200 || m < 1 || m > 12 || d < 1 || d > 32) {
          problems.push({
            rowNumber,
            lineNumber,
            name: displayName,
            kind: 'error',
            message: `${rowLabel(rowNumber, displayName)}: ${label} "${normalized}" is not a valid Bikram Sambat date (YYYY-MM-DD).`,
          });
          return {};
        }
        return { year: y, exact: normalized };
      }
      const parsedYear = parsePositiveInt(normalized);
      if (parsedYear === null || parsedYear < 1500 || parsedYear > 2200) {
        problems.push({
          rowNumber,
          lineNumber,
          name: displayName,
          kind: 'error',
          message: `${rowLabel(rowNumber, displayName)}: ${label} "${raw.trim()}" must be a BS year (1500–2200) or full BS date (YYYY-MM-DD), or leave blank.`,
        });
        return {};
      }
      return { year: parsedYear };
    };

    const parsedBirth = parseBsDateOrYear(values.birthYearBs, 'Birth year/date (BS)');
    const birthYearBs = parsedBirth.year;
    const birthDateBs = parsedBirth.exact;
    const parsedDeath = parseBsDateOrYear(values.deathYearBs, 'Death year/date (BS)');
    const deathYearBs = parsedDeath.year;
    const deathDateBs = parsedDeath.exact;

    if (birthYearBs !== undefined && deathYearBs !== undefined) {
      const invalidOrder =
        birthDateBs && deathDateBs
          ? deathDateBs < birthDateBs
          : deathYearBs < birthYearBs;
      if (invalidOrder) {
        problems.push({
          rowNumber,
          lineNumber,
          name: displayName,
          kind: 'error',
          message: `${rowLabel(rowNumber, displayName)}: death date cannot be earlier than birth date.`,
        });
      }
    }
    if ((deathYearBs !== undefined || deathDateBs !== undefined) && living.value === 'LIVING') {
      problems.push({
        rowNumber,
        lineNumber,
        name: displayName,
        kind: 'error',
        message: `${rowLabel(rowNumber, displayName)}: has a death date while marked as Living.`,
      });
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
      ...(birthDateBs !== undefined ? { birthDateBs } : {}),
      ...(deathYearBs !== undefined ? { deathYearBs } : {}),
      ...(deathDateBs !== undefined ? { deathDateBs } : {}),
      ...(fatherRow !== undefined ? { fatherRow } : {}),
      ...(motherRow !== undefined ? { motherRow } : {}),
      ...(spouseRow !== undefined ? { spouseRow } : {}),
      ...(notes ? { notes } : {}),
      generation: null,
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
    birthYears: rows.filter((r) => r.birthYearBs !== undefined || r.birthDateBs !== undefined).length,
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

/**
 * Builds ONE batch payload (up to 2,000 people, 4,000 parent links, 2,000 spouse links).
 * Includes BS birth/death dates verbatim (never converted), explicit spouse links,
 * and reviewer notes (kept with the batch, never published on the person).
 */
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
    if (r.birthDateBs) {
      person.birth = { value: r.birthDateBs, calendar: 'BS', precision: 'EXACT' };
    } else if (r.birthYearBs !== undefined) {
      person.birth = { value: String(r.birthYearBs), calendar: 'BS', precision: 'YEAR' };
    }
    if (r.deathDateBs) {
      person.death = { value: r.deathDateBs, calendar: 'BS', precision: 'EXACT' };
    } else if (r.deathYearBs !== undefined) {
      person.death = { value: String(r.deathYearBs), calendar: 'BS', precision: 'YEAR' };
    }
    if (r.notes) {
      person.sourceMetadata = { lineageNotes: r.notes };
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

  // Only explicit spouse rows become ordinary spouse links (never inferred from sharing a child).
  const unionKeys = new Set<string>();
  const unions: GenealogyImportUnion[] = [];
  for (const r of kept) {
    if (r.spouseRow === undefined || !keptSet.has(r.spouseRow) || r.spouseRow === r.rowNumber) continue;
    const lo = Math.min(r.rowNumber, r.spouseRow);
    const hi = Math.max(r.rowNumber, r.spouseRow);
    const key = `${lo}:${hi}`;
    if (unionKeys.has(key)) continue;
    unionKeys.add(key);
    if (unions.length < SERVER_MAX_UNIONS_PER_BATCH) {
      unions.push({
        sourceId: `U-${lo}-${hi}`,
        partner1SourceId: `R-${lo}`,
        partner2SourceId: `R-${hi}`,
        unionType: 'MARRIAGE',
        status: 'CURRENT',
        sourceRef: 'SHEET-1',
        visibility: 'PRIVATE',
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
    ...(unions.length > 0 ? { unions } : {}),
  };

  return payload;
}

export function formatImportTitle(datasetKey?: string | null): string {
  const raw = (datasetKey ?? '').trim();
  if (!raw) return 'Family import';
  const cleaned = raw.replace(/[_]+/g, ' ').replace(/\s+/g, ' ').trim().toLowerCase();
  if (!cleaned) return 'Family import';
  return cleaned.charAt(0).toUpperCase() + cleaned.slice(1);
}

export function formatSummaryLine(people: number, couples: number, generations: number): string {
  const p = `${people.toLocaleString()} ${people === 1 ? 'person' : 'people'}`;
  const c = `${couples.toLocaleString()} ${couples === 1 ? 'couple' : 'couples'}`;
  const g =
    generations > 0
      ? `${generations.toLocaleString()} ${generations === 1 ? 'generation' : 'generations'}`
      : 'generation not known';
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
    const birthDateBs =
      p.birth?.calendar === 'BS' && p.birth.precision === 'EXACT' ? p.birth.value : undefined;
    const birthYearBs =
      p.birth?.calendar === 'BS' && /^\d{4}/.test(p.birth.value)
        ? Number(p.birth.value.slice(0, 4))
        : undefined;
    const deathDateBs =
      p.death?.calendar === 'BS' && p.death.precision === 'EXACT' ? p.death.value : undefined;
    const deathYearBs =
      p.death?.calendar === 'BS' && /^\d{4}/.test(p.death.value)
        ? Number(p.death.value.slice(0, 4))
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
      ...(birthDateBs !== undefined ? { birthDateBs } : {}),
      ...(deathYearBs !== undefined ? { deathYearBs } : {}),
      ...(deathDateBs !== undefined ? { deathDateBs } : {}),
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

  // What is shown is what was approved and will be saved, so nothing is worked out again here.
  const { couples, families } = buildCouplesAndFamilies(rows);
  const generationCount = rows.reduce((m, r) => (r.generation !== null ? Math.max(m, r.generation) : m), 0);
  return {
    peopleCount: rows.length,
    coupleCount: couples.length,
    generationCount,
    families,
  };
}
