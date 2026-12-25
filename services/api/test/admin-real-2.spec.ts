import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { highestRole } from '../src/modules/auth';
import { AuditService } from '../src/modules/audit/audit.service';
import { settingCatalog } from '../src/modules/application-settings/application-settings.catalog';
import { computeImportedGenerations } from '../src/modules/genealogy-import/import-generations';
import { parseImportPayload } from '../src/modules/genealogy-import/import-validation';
import { DuplicateRepository } from '../src/database/repositories/duplicate.repository';
import {
  buildImportPayload,
  buildPreviewFromPayload,
  CSV_HEADERS,
  formatImportTitle,
  parseFamilyCsv,
} from '../../../apps/admin/src/app/imports/csv';

describe('ADMIN-REAL-2 unit regressions', () => {
  it('picks the most-privileged role even when REGISTERED_USER is first', () => {
    expect(highestRole([Role.REGISTERED_USER, Role.SUPER_ADMIN])).toBe(Role.SUPER_ADMIN);
    expect(highestRole([Role.REGISTERED_USER, Role.BRANCH_VERIFIER, Role.BRANCH_ADMIN])).toBe(Role.BRANCH_ADMIN);
    expect(highestRole([Role.REGISTERED_USER])).toBe(Role.REGISTERED_USER);
    expect(highestRole([])).toBe(Role.REGISTERED_USER);
  });

  it('audit listing resolves actorName and highest actorRole without exposing raw old_value', async () => {
    const db: any = { query: jest.fn().mockResolvedValue({ rows: [] }) };
    const service = new AuditService(db);
    await service.listAuditLogs({ id: 'u1', roles: [Role.SUPER_ADMIN], roleAssignments: [] } as any, { action: 'LOGIN' });
    const sql: string = db.query.mock.calls[0][0];
    expect(sql).toContain('AS "actorName"');
    expect(sql).toContain('AS "actorRole"');
    expect(sql).toContain('array_position');
    expect(sql).toContain('l.action=$1');
    expect(sql).not.toContain('old_value');
  });

  it('Settings catalog uses plain English with no D-04, GA sampling, or raw array codes', () => {
    for (const [key, def] of Object.entries(settingCatalog)) {
      const text = `${def.labelEnglish} ${def.descriptionEnglish}`;
      expect({ key, hasD04: text.includes('D-04') }).toEqual({ key, hasD04: false });
      expect({ key, hasGa: /\bGA\b/.test(text) }).toEqual({ key, hasGa: false });
      expect({ key, hasRawArray: text.includes('["*"]') }).toEqual({ key, hasRawArray: false });
    }
  });

  it('imported families assign married-in spouse the spouse generation and unknown standalone gets null', () => {
    const csv = [
      CSV_HEADERS.join(','),
      '1,काल्पनिक बाजे,Founder Father,Male,Passed away,1960,,,2,',
      '2,काल्पनिक बजे,Founder Mother,Female,Passed away,1965,,,1,',
      '3,काल्पनिक छोरा,Son Gen2,Male,Living,1990,1,2,4,',
      '4,काल्पनिक बुहारी,Married In Gen2,Female,Living,1995,,,3,',
      '5,काल्पनिक नाति,Grandson Gen3,Male,Living,2020,3,4,6,',
      '6,काल्पनिक नातिनी बुहारी,Married In Gen3,Female,Living,2022,,,5,',
      '7,काल्पनिक एक्लो,Standalone Unknown,Unknown,Living,,,,,',
    ].join('\n');

    const parsed = parseFamilyCsv(csv);
    expect(parsed.problems.filter((p) => p.kind === 'error')).toEqual([]);
    const byRow = new Map(parsed.rows.map((r) => [r.rowNumber, r]));
    expect(byRow.get(1)?.generation).toBe(1);
    expect(byRow.get(2)?.generation).toBe(1);
    expect(byRow.get(3)?.generation).toBe(2);
    expect(byRow.get(4)?.generation).toBe(2); // married-in spouse, NOT 1
    expect(byRow.get(5)?.generation).toBe(3);
    expect(byRow.get(6)?.generation).toBe(3); // married-in spouse, NOT 1
    expect(byRow.get(7)?.generation).toBeNull(); // unknown, NOT 1

    // Recorded parents are never changed
    expect(byRow.get(4)?.fatherRow).toBeUndefined();
    expect(byRow.get(4)?.motherRow).toBeUndefined();
    expect(byRow.get(6)?.fatherRow).toBeUndefined();

    // Preview and server payload agree, and server accepts null generation
    const payload = buildImportPayload(parsed, {
      datasetKey: 'MADE-UP_BIG_FAMILY',
      branchId: randomUUID(),
      sourceDescription: 'Fictional married-in spouse generation fixture',
      livingConsentConfirmed: true,
    });
    const validated = parseImportPayload(payload);
    const serverGens = computeImportedGenerations(validated);
    expect(serverGens.get('R-4')).toBe(2);
    expect(serverGens.get('R-6')).toBe(3);
    expect(serverGens.get('R-7')).toBeNull();

    // Even if an old staged payload had generation: 1 on married-in spouses, preview & server fix it
    const oldPayload = {
      ...validated,
      persons: validated.persons.map((p) =>
        p.sourceId === 'R-4' || p.sourceId === 'R-6' ? { ...p, generation: 1 } : p,
      ),
    };
    const preview = buildPreviewFromPayload(oldPayload);
    const fam3 = preview.families.find((f) => f.parents.some((p) => p.rowNumber === 5));
    expect(fam3?.generation).toBe(3);
    expect(computeImportedGenerations(oldPayload).get('R-4')).toBe(2);
    expect(computeImportedGenerations(oldPayload).get('R-6')).toBe(3);
  });

  it('formats import titles without ugly codes', () => {
    expect(formatImportTitle('MADE-UP_BIG_FAMILY')).toBe('Made-up big family');
    expect(formatImportTitle('FAMILY_IMPORT')).toBe('Family import');
    expect(formatImportTitle('')).toBe('Family import');
  });

  it('duplicate repository orders weak matches after strong ones', async () => {
    const db: any = {
      query: jest.fn()
        .mockResolvedValueOnce({ rows: [{ total: '0' }] })
        .mockResolvedValueOnce({ rows: [] }),
    };
    const repo = new DuplicateRepository(db);
    await repo.listCandidates({ page: 1, limit: 15 });
    const sql: string = db.query.mock.calls[1][0];
    expect(sql).toContain('confidence_score < 0.70');
    expect(sql).toContain('nameSimilarity');
    expect(sql).toContain('ORDER BY');
  });
});
