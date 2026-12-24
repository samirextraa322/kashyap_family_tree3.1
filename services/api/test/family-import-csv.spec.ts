import {
  buildImportPayload,
  buildKeptDetailsCsv,
  buildPreviewFromPayload,
  buildTemplateCsv,
  CSV_HEADERS,
  csvEscapeCell,
  formatSummaryLine,
  MAX_CSV_ROWS,
  normalizeDigits,
  parseCsvRows,
  parseFamilyCsv,
  splitIntoServerBatches,
} from '../../../apps/admin/src/app/imports/csv';
import {
  describeIssue,
  describeRollbackBlockers,
  isSwitchOffError,
  plainImportError,
} from '../../../apps/admin/src/app/imports/issues';
import {
  parseImportPayload,
  validateImport,
} from '../src/modules/genealogy-import/import-validation';
import { randomUUID } from 'crypto';

describe('FAMILY-IMPORT CSV reader, template, and payload builder', () => {
  it('generates a template CSV with UTF-8 BOM, expected headers, and example rows that are skipped', () => {
    const csv = buildTemplateCsv();
    expect(csv.startsWith('\uFEFF')).toBe(true);
    const parsedRows = parseCsvRows(csv);
    expect(parsedRows.error).toBeUndefined();
    expect(parsedRows.rows[0]).toEqual([...CSV_HEADERS]);
    expect(parsedRows.rows.length).toBe(4); // header + 3 example rows

    const parsed = parseFamilyCsv(csv);
    expect(parsed.rows).toHaveLength(0);
    expect(parsed.skippedExamples).toBe(3);
    expect(parsed.problems[0].message).toContain('Only the example rows were found');
  });

  it('parses BOM, CRLF, LF, lone CR, blank rows, quotes, commas, escaped quotes, and multiline cells', () => {
    const csv =
      '\uFEFF' +
      `${CSV_HEADERS.join(',')}\r\n` +
      '\r\n' +
      '1,"काल्पनिक, पिता","Fictional, ""Father""",Male,Passed away,1990,,,2,"Line one\nLine two"\r' +
      '   , , , , , , , , , \n' +
      '2,काल्पनिक माता,Fictional Mother,Female,Living,, , ,1,"Kept ""verbatim"" note"\r\n' +
      '3,काल्पनिक सीता,Fictional Sita,Female,Living,,1,2,,"Child\r\nwith CRLF note"\n';

    const parsed = parseFamilyCsv(csv);
    expect(parsed.problems.filter((p) => p.kind === 'error')).toEqual([]);
    expect(parsed.peopleCount).toBe(3);
    expect(parsed.coupleCount).toBe(1);
    expect(parsed.generationCount).toBe(2);
    expect(parsed.skippedBlankRows).toBeGreaterThanOrEqual(2);
    expect(parsed.rows[0].nameNepali).toBe('काल्पनिक, पिता');
    expect(parsed.rows[0].nameEnglish).toBe('Fictional, "Father"');
    expect(parsed.rows[0].notes).toBe('Line one Line two');
    expect(parsed.rows[1].birthYearBs).toBeUndefined(); // never guessed
    expect(parsed.rows[2].fatherRow).toBe(1);
    expect(parsed.rows[2].motherRow).toBe(2);
    expect(parsed.rows[2].generation).toBe(2);
  });

  it('returns a clear error for unclosed quotes', () => {
    const csv = `${CSV_HEADERS.join(',')}\n1,"Unclosed name,Test,Male,Living,,,,,\n`;
    const parsed = parseFamilyCsv(csv);
    expect(parsed.rows).toHaveLength(0);
    expect(parsed.problems[0].message).toContain('not closed');
  });

  it('converts Nepali digits in row numbers, BS years, and parent/spouse references', () => {
    expect(normalizeDigits('०१२३४५६७८९')).toBe('0123456789');
    const csv = [
      CSV_HEADERS.join(','),
      '१०,काल्पनिक बाजे,Fictional Elder,Male,Passed away,१९८५,,,११,',
      '११,काल्पनिक बजे,Fictional Spouse,Female,Living,,,,१०,',
      '१२,काल्पनिक छोरी,Fictional Daughter,Female,Living,२०२५,१०,११,,',
    ].join('\n');

    const parsed = parseFamilyCsv(csv);
    expect(parsed.problems.filter((p) => p.kind === 'error')).toEqual([]);
    expect(parsed.rows.map((r) => r.rowNumber)).toEqual([10, 11, 12]);
    expect(parsed.rows[0].birthYearBs).toBe(1985);
    expect(parsed.rows[2].birthYearBs).toBe(2025);
    expect(parsed.rows[2].fatherRow).toBe(10);
    expect(parsed.rows[2].motherRow).toBe(11);
    expect(parsed.coupleCount).toBe(1);
  });

  it('matches columns in any order by header', () => {
    const csv = [
      "Notes,Mother's row,Name in Nepali,Row number,Father's row,Birth year (BS)",
      'Note A,,काल्पनिक बुवा,1,,',
      'Note B,,काल्पनिक आमा,2,,',
      'Note C,2,काल्पनिक नानी,3,1,',
    ].join('\n');

    const parsed = parseFamilyCsv(csv);
    expect(parsed.problems.filter((p) => p.kind === 'error')).toEqual([]);
    expect(parsed.peopleCount).toBe(3);
    expect(parsed.rows[2].fatherRow).toBe(1);
    expect(parsed.rows[2].motherRow).toBe(2);
    expect(parsed.rows[2].generation).toBe(2);
    expect(parsed.rows[2].livingStatus).toBe('UNKNOWN');
    expect(parsed.rows[2].gender).toBe('UNKNOWN');
  });

  it('escapes spreadsheet formula characters (=, +, -, @, tab, CR) when writing CSV', () => {
    expect(csvEscapeCell('=SUM(A1:A2)')).toBe("'=SUM(A1:A2)");
    expect(csvEscapeCell('+9779800000000')).toBe("'+9779800000000");
    expect(csvEscapeCell('-10')).toBe("'-10");
    expect(csvEscapeCell('@cmd|calc')).toBe("'@cmd|calc");
    expect(csvEscapeCell('  =1+1')).toBe("'  =1+1");
    expect(csvEscapeCell('\t=1+1')).toBe("'\t=1+1");
    expect(csvEscapeCell('Safe, "value"')).toBe('"Safe, ""value"""');

    const parsed = parseFamilyCsv(
      `${CSV_HEADERS.join(',')}\n1,काल्पनिक एक,,Male,Living,2050,,,,"=HYPERLINK(""http://evil.test"")"\n`,
    );
    const exported = buildKeptDetailsCsv(parsed);
    expect(exported.startsWith('\uFEFF')).toBe(true);
    expect(exported).toContain(`"'=HYPERLINK(""http://evil.test"")"`);
  });

  it('reports missing parents, self-parenting, duplicate row numbers, and family loops in plain sentences', () => {
    const csv = [
      CSV_HEADERS.join(','),
      '14,Sita,Sita,Female,Living,,220,,,',
      '20,Hari,Hari,Male,Living,,20,,,',
      '20,Duplicate,Duplicate,Male,Living,,,,,',
      '30,Loop A,Loop A,Unknown,Living,,31,,,',
      '31,Loop B,Loop B,Unknown,Living,,30,,,',
    ].join('\n');

    const parsed = parseFamilyCsv(csv);
    const msgs = parsed.problems.map((p) => p.message);
    expect(msgs).toEqual(
      expect.arrayContaining([
        expect.stringContaining("Row 14, Sita: their father's row 220 does not exist."),
        expect.stringContaining("Row 20, Hari: father's row cannot point to their own row."),
        expect.stringContaining('Row 20, Duplicate: this row number is used more than once.'),
        expect.stringContaining('creates a family loop'),
      ]),
    );
  });

  it('accepts up to 2,000 rows and rejects 2,001 rows cleanly', () => {
    const makeCsv = (count: number) => {
      const lines = [CSV_HEADERS.join(',')];
      for (let i = 1; i <= count; i++) {
        const father = i > 10 ? Math.floor((i - 1) / 2) : '';
        lines.push(`${i},काल्पनिक सदस्य ${i},Member ${i},Unknown,Living,,${father},,,`);
      }
      return lines.join('\n');
    };

    const ok = parseFamilyCsv(makeCsv(MAX_CSV_ROWS));
    expect(ok.problems.filter((p) => p.kind === 'error')).toEqual([]);
    expect(ok.peopleCount).toBe(MAX_CSV_ROWS);

    const tooMany = parseFamilyCsv(makeCsv(MAX_CSV_ROWS + 1));
    expect(tooMany.rows).toHaveLength(0);
    expect(tooMany.problems[0].message).toContain('2,001');
    expect(tooMany.problems[0].message).toContain('2,000');

    const split = splitIntoServerBatches(ok, {
      datasetKey: 'BIG_FAMILY',
      branchId: randomUUID(),
      sourceDescription: 'Fictional 2,000-row split test',
      livingConsentConfirmed: true,
    });
    expect(split.batches).toHaveLength(10);
    expect(split.batches.every((b) => b.payload.persons.length === 200)).toBe(true);
    expect(split.batches.some((b) => b.crossBatchParents.length > 0)).toBe(true);
  });

  it('builds a payload accepted by the server validator with zero issues and never fabricates consent', () => {
    const branchId = randomUUID();
    const csv = [
      CSV_HEADERS.join(','),
      '1,काल्पनिक पिता,Fictional Father,Male,Passed away,1990,,,2,Old book note',
      '2,काल्पनिक माता,Fictional Mother,Female,Living,,,,1,',
      '3,काल्पनिक सन्तान,Fictional Child,Unknown,Living,,1,2,,',
    ].join('\n');

    const parsed = parseFamilyCsv(csv);
    expect(formatSummaryLine(parsed.peopleCount, parsed.coupleCount, parsed.generationCount)).toBe(
      '3 people, 1 couple, 2 generations',
    );
    expect(parsed.families.length).toBe(1);
    expect(parsed.families[0].parents).toHaveLength(2);
    expect(parsed.families[0].children).toHaveLength(1);

    const noConsent = buildImportPayload(parsed, {
      datasetKey: 'NO_CONSENT',
      branchId,
      sourceDescription: 'Fictional consent check fixture',
      livingConsentConfirmed: false,
    });
    expect(noConsent.persons[0].consent).toBe('NOT_REQUIRED'); // deceased
    expect(noConsent.persons[1].consent).toBe('PENDING'); // living without consent
    expect(validateImport(parseImportPayload(noConsent)).map((i) => i.code)).toContain(
      'CONSENT_REVIEW_REQUIRED',
    );

    const clean = buildImportPayload(parsed, {
      datasetKey: 'CLEAN_FAMILY',
      branchId,
      sourceDescription: 'Fictional clean import fixture',
      livingConsentConfirmed: true,
    });
    const serverParsed = parseImportPayload(clean);
    expect(validateImport(serverParsed)).toEqual([]);

    const preview = buildPreviewFromPayload(serverParsed);
    expect(preview.peopleCount).toBe(3);
    expect(preview.generationCount).toBe(2);
    expect(preview.families).toHaveLength(1);

    const withExtras = buildImportPayload(parsed, {
      datasetKey: 'WITH_EXTRAS',
      branchId,
      sourceDescription: 'Fictional review-only extras fixture',
      livingConsentConfirmed: true,
      includeExtrasAsReviewOnly: true,
    });
    expect(validateImport(parseImportPayload(withExtras)).map((i) => i.code)).toEqual(
      expect.arrayContaining([
        'DATE_AUTHORITY_REVIEW_REQUIRED',
        'PERSON_SOURCE_METADATA_REVIEW_REQUIRED',
        'UNION_SOURCE_REVIEW_REQUIRED',
      ]),
    );
  });

  it('translates server issues, switch-off errors, and rollback blockers into plain English', () => {
    const payload = parseImportPayload({
      schemaVersion: 1,
      datasetKey: 'ISSUE_TEXT',
      branchId: randomUUID(),
      sourceDescription: 'Fictional issue message fixture',
      persons: [
        {
          sourceId: 'R-14',
          nameNepali: 'काल्पनिक सीता',
          gender: 'FEMALE',
          livingStatus: 'LIVING',
          generation: 2,
          sourceRef: 'SHEET-1',
          consent: 'GRANTED',
          verification: 'VERIFIED',
          visibility: 'PRIVATE',
        },
      ],
      parentLinks: [
        {
          sourceId: 'PL-14-F',
          parentSourceId: 'R-220',
          childSourceId: 'R-14',
          type: 'BIOLOGICAL',
          sourceRef: 'SHEET-1',
          verification: 'VERIFIED',
        },
      ],
    });

    expect(
      describeIssue({ entity: 'PARENT_LINK', sourceId: 'PL-14-F', code: 'DANGLING_PERSON_REFERENCE' }, payload),
    ).toBe('Row 14 (father\'s link), काल्पनिक सीता: linked parent Row 220 does not exist in this batch.');
    expect(
      describeIssue({ entity: 'PERSON', sourceId: 'R-14', code: 'TARGET_NAME_DUPLICATE_CANDIDATE' }, payload),
    ).toContain('same name is already in this branch');

    expect(isSwitchOffError(403, 'Import promotion is not available')).toBe(true);
    expect(isSwitchOffError(403, 'Other error')).toBe(false);
    expect(plainImportError(new Error('A different person must approve this batch'))).toContain(
      'A different Super Admin must approve',
    );

    const blockerLines = describeRollbackBlockers({
      claimedPersons: 1,
      profileClaims: 2,
      linkInvitations: 0,
      linkRequests: 1,
      laterEdges: 3,
      eventReferences: 1,
      follows: 2,
    });
    expect(blockerLines).toHaveLength(6);
    expect(blockerLines.join(' ')).toContain('1 person has already been claimed');
    expect(blockerLines.join(' ')).toContain('3 new family links were added');
  });
});
