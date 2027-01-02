import { branchHidden } from './branch-wall';
import { normalizeSearchQuery, literalSearchPattern } from '../../modules/genealogy/search-normalization';
import { Injectable, Logger } from '@nestjs/common';
import { DatabaseService } from '../database.service';
import { familyOfBranchSql, FIRST_FAMILY_ID } from './families';
import { Gender, LivingStatus, PrivacyVisibility, PersonSearchQueryDto, PersonSearchResponseDto, PersonSearchItemDto } from '@kashyap/contracts';
import { PoolClient } from 'pg';
import { type PersonVisibilityViewer, appendPersonVisibilityConditions } from './person-visibility';
import { familyScopeCondition, nameMatchCondition } from './person-family-scope';
import { personNameKeyColumns } from './name-keys';

export interface PersonRecord {
  id: string;
  branch_id?: string;
  /** On a new person only where there is no branch to take it from. */
  family_id?: string;
  generation: number;
  gender: Gender;
  living_status: LivingStatus;
  birth_year_bs?: number;
  birth_date_bs?: string;
  birth_date_ad?: string;
  birth_place?: string;
  death_year_bs?: number;
  death_date_bs?: string;
  death_date_ad?: string;
  death_place?: string;
  gotra?: string | null;
  kuldevata?: string;
  mool_ghar?: string;
  current_address?: string;
  occupation?: string;
  education?: string;
  biography?: string;
  avatar_asset_id?: string;
  phone_visibility: PrivacyVisibility;
  address_visibility: PrivacyVisibility;
  dob_visibility: PrivacyVisibility;
  profile_visibility?: PrivacyVisibility;
  is_minor_protected: boolean;
  is_claimed: boolean;
  claimed_user_id?: string;
  is_archived: boolean;
  archive_reason?: string;
  version: number;
  created_at: string;
  updated_at: string;
  show_in_family_line?: boolean;
}

export interface PersonNameRecord {
  id: string;
  person_id: string;
  language: 'ne' | 'en';
  first_name: string;
  middle_name?: string;
  last_name: string;
  full_name: string;
  is_primary: boolean;
  created_at?: string;
}

@Injectable()
export class PersonRepository {
  private readonly logger = new Logger(PersonRepository.name);

  constructor(private readonly db: DatabaseService) {}

  private async executeQuery<T = any>(
    sql: string,
    params?: any[],
    client?: PoolClient,
  ): Promise<{ rows: T[]; rowCount?: number }> {
    if (client) {
      const res = await client.query(sql, params);
      return { rows: res.rows as T[], rowCount: res.rowCount ?? undefined };
    }
    const res = await this.db.query<T>(sql, params);
    return { rows: res.rows, rowCount: res.rowCount ?? undefined };
  }

  async findById(id: string, includeArchived: boolean = false, client?: PoolClient): Promise<PersonRecord | null> {
    const sql = includeArchived
      ? 'SELECT * FROM persons WHERE id = $1'
      : 'SELECT * FROM persons WHERE id = $1 AND is_archived = FALSE';
    const res = await this.executeQuery<PersonRecord>(sql, [id], client);
    return res.rows[0] || null;
  }

  /** Several people in one read, archived ones too: the same rows as findById(id, true) for each. */
  async findByIds(ids: string[]): Promise<PersonRecord[]> {
    return (await this.executeQuery<PersonRecord>('SELECT * FROM persons WHERE id = ANY($1::uuid[])', [ids])).rows;
  }

  /**
   * Resolves canonical Person ID traversing any historical duplicate merge chains (DUP-FR-008)
   */
  async resolveCanonicalPerson(
    id: string,
    client?: PoolClient,
  ): Promise<{ person: PersonRecord | null; canonicalId: string; wasRedirected: boolean }> {
    let currentId = id;
    let depth = 0;
    let wasRedirected = false;

    while (depth < 10) {
      const res = await this.executeQuery<PersonRecord>('SELECT * FROM persons WHERE id = $1', [currentId], client);
      const person = res.rows[0];
      if (!person) {
        return { person: null, canonicalId: currentId, wasRedirected };
      }

      if (person.is_archived && person.archive_reason?.startsWith('MERGED_INTO:')) {
        const nextId = person.archive_reason.replace('MERGED_INTO:', '').trim();
        if (nextId && nextId !== currentId) {
          currentId = nextId;
          wasRedirected = true;
          depth++;
          continue;
        }
      }

      return { person, canonicalId: currentId, wasRedirected };
    }

    return { person: null, canonicalId: currentId, wasRedirected };
  }

  async findNamesByPersonId(personId: string, client?: PoolClient): Promise<PersonNameRecord[]> {
    const res = await this.executeQuery<PersonNameRecord>(
      'SELECT * FROM person_names WHERE person_id = $1 ORDER BY is_primary DESC, created_at ASC',
      [personId],
      client,
    );
    return res.rows;
  }

  /** The names of several people in one read, each person's in the order of findNamesByPersonId. */
  async findNamesByPersonIds(personIds: string[]): Promise<PersonNameRecord[]> {
    return (await this.executeQuery<PersonNameRecord>(
      'SELECT * FROM person_names WHERE person_id = ANY($1::uuid[]) ORDER BY is_primary DESC, created_at ASC', [personIds])).rows;
  }

  async createPerson(
    data: Partial<PersonRecord>,
    names: Array<Omit<PersonNameRecord, 'id' | 'person_id'>>,
    client?: PoolClient,
  ): Promise<PersonRecord> {
    const run = async (txClient: PoolClient) => {
      const personRes = await txClient.query<PersonRecord>(
        `INSERT INTO persons (
          generation, gender, living_status, branch_id, birth_year_bs, birth_date_bs, birth_date_ad, birth_place,
          death_year_bs, death_date_bs, death_date_ad, death_place, gotra, kuldevata, mool_ghar, current_address,
          occupation, education, biography, phone_visibility, address_visibility, dob_visibility, profile_visibility, is_minor_protected,
          is_claimed, claimed_user_id, is_archived, archive_reason, version, family_id
        ) VALUES (
          $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, $19, $20, $21, $22, $23, $24,
          $25, $26, $27, $28, 1, COALESCE($29::uuid, ${familyOfBranchSql('$4')}, '${FIRST_FAMILY_ID}'::uuid)
        ) RETURNING *`,
        [
          data.generation || 1,
          data.gender || 'UNKNOWN',
          data.living_status || 'LIVING',
          data.branch_id || null,
          data.birth_year_bs || null,
          data.birth_date_bs || null,
          data.birth_date_ad || null,
          data.birth_place || null,
          data.death_year_bs || null,
          data.death_date_bs || null,
          data.death_date_ad || null,
          data.death_place || null,
          data.gotra?.trim() || null,
          data.kuldevata || null,
          data.mool_ghar || null,
          data.current_address || null,
          data.occupation || null,
          data.education || null,
          data.biography || null,
          data.phone_visibility || 'IMMEDIATE_FAMILY',
          data.address_visibility || 'IMMEDIATE_FAMILY',
          data.dob_visibility || 'VERIFIED_COMMUNITY',
          (data as any).profile_visibility || 'VERIFIED_COMMUNITY',
          data.is_minor_protected ?? false,
          data.is_claimed ?? false,
          data.claimed_user_id || null,
          data.is_archived ?? false,
          data.archive_reason || null,
          data.family_id || null,
        ],
      );

      const createdPerson = personRes.rows[0];

      for (const name of names) {
        const keys = personNameKeyColumns(name.full_name);
        await txClient.query(
          `INSERT INTO person_names (person_id, language, first_name, middle_name, last_name, full_name, is_primary, name_key, phonetic_key, name_key_version)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
          [
            createdPerson.id,
            name.language,
            name.first_name,
            name.middle_name || null,
            name.last_name,
            name.full_name,
            name.is_primary ?? true,
            keys.nameKey,
            keys.phoneticKey,
            keys.version,
          ],
        );
      }

      return createdPerson;
    };

    if (client) {
      return run(client);
    }
    return this.db.transaction(run);
  }

  async updatePerson(
    id: string,
    data: Partial<PersonRecord>,
    names?: Array<Omit<PersonNameRecord, 'id' | 'person_id'>>,
    expectedVersion?: number,
    client?: PoolClient,
  ): Promise<PersonRecord | null> {
    const run = async (txClient: PoolClient) => {
      // Check current version for stale-edit protection
      if (expectedVersion !== undefined) {
        const check = await txClient.query<PersonRecord>(
          'SELECT version FROM persons WHERE id = $1 FOR UPDATE',
          [id],
        );
        if (check.rows.length === 0 || check.rows[0].version !== expectedVersion) {
          return null; // Stale edit detected
        }
      }

      const updateFields: string[] = [];
      const values: any[] = [];
      let paramIdx = 1;

      const fieldMap: Record<string, any> = {
        branch_id: data.branch_id,
        generation: data.generation,
        gender: data.gender,
        living_status: data.living_status,
        birth_year_bs: data.birth_year_bs,
        birth_date_bs: data.birth_date_bs,
        birth_date_ad: data.birth_date_ad,
        birth_place: data.birth_place,
        death_year_bs: data.death_year_bs,
        death_date_bs: data.death_date_bs,
        death_date_ad: data.death_date_ad,
        death_place: data.death_place,
        gotra: data.gotra === undefined ? undefined : data.gotra?.trim() || null,
        kuldevata: data.kuldevata,
        mool_ghar: data.mool_ghar,
        current_address: data.current_address,
        occupation: data.occupation,
        education: data.education,
        biography: data.biography,
        phone_visibility: data.phone_visibility,
        address_visibility: data.address_visibility,
        dob_visibility: data.dob_visibility,
        profile_visibility: (data as any).profile_visibility,
        is_minor_protected: data.is_minor_protected,
        show_in_family_line: data.show_in_family_line,
        is_claimed: data.is_claimed,
        claimed_user_id: data.claimed_user_id,
        is_archived: data.is_archived,
        archive_reason: data.archive_reason,
      };

      for (const [col, val] of Object.entries(fieldMap)) {
        if (val !== undefined) {
          updateFields.push(`${col} = $${paramIdx++}`);
          values.push(val);
        }
      }

      // A gotra somebody changes by hand is no longer the old default waiting to be checked.
      // (In SET, the column name on the right still means the value before this update.)
      if (data.gotra !== undefined) {
        updateFields.push(`gotra_checked_at = CASE WHEN gotra IS DISTINCT FROM $${paramIdx} THEN CURRENT_TIMESTAMP ELSE gotra_checked_at END`);
        values.push(data.gotra?.trim() || null);
        paramIdx++;
      }

      updateFields.push(`version = version + 1`);
      updateFields.push(`updated_at = CURRENT_TIMESTAMP`);
      values.push(id);

      const sql = `UPDATE persons SET ${updateFields.join(', ')} WHERE id = $${paramIdx} RETURNING *`;
      const res = await txClient.query<PersonRecord>(sql, values);
      const updated = res.rows[0];

      if (names && names.length > 0) {
        // If updating primary names, preserve existing as non-primary or overwrite
        await txClient.query('DELETE FROM person_names WHERE person_id = $1', [id]);
        for (const name of names) {
          const keys = personNameKeyColumns(name.full_name);
          await txClient.query(
            `INSERT INTO person_names (person_id, language, first_name, middle_name, last_name, full_name, is_primary, name_key, phonetic_key, name_key_version)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
            [
              id,
              name.language,
              name.first_name,
              name.middle_name || null,
              name.last_name,
              name.full_name,
              name.is_primary ?? true,
              keys.nameKey,
              keys.phoneticKey,
              keys.version,
            ],
          );
        }
      }

      return updated;
    };

    if (client) {
      return run(client);
    }
    return this.db.transaction(run);
  }

  async archivePerson(id: string, reason: string, client?: PoolClient): Promise<PersonRecord | null> {
    const res = await this.executeQuery<PersonRecord>(
      `UPDATE persons 
       SET is_archived = TRUE, archive_reason = $1, version = version + 1, updated_at = CURRENT_TIMESTAMP 
       WHERE id = $2 
       RETURNING *`,
      [reason, id],
      client,
    );
    return res.rows[0] || null;
  }

  /**
   * One parent's name for children on a search page, only when the viewer could find that parent by
   * searching: the same conditions and the same hidden list. Somebody of a connected family is never
   * named here. Parent links have no status: a removed one is deleted.
   */
  async searchParents(ids: string[], viewer: PersonVisibilityViewer, hidden: string[]) {
    const params: unknown[] = [ids];
    const conditions = ["l.child_id = ANY($1::uuid[])", "p.gender IN ('MALE', 'FEMALE')"];
    appendPersonVisibilityConditions(viewer, params, conditions);
    if (hidden.length) conditions.push(`NOT (p.id = ANY($${params.push(hidden)}::uuid[]))`);
    return (await this.db.query<{ child_id: string; nameNepali: string; nameEnglish: string }>(`
      SELECT DISTINCT ON (l.child_id) l.child_id,
        COALESCE(ne.full_name, '') AS "nameNepali", COALESCE(en.full_name, '') AS "nameEnglish"
      FROM parent_links l JOIN persons p ON p.id = l.parent_id
      LEFT JOIN LATERAL (SELECT full_name FROM person_names n WHERE n.person_id=p.id AND language='ne'
        ORDER BY is_primary DESC, created_at, id LIMIT 1) ne ON TRUE
      LEFT JOIN LATERAL (SELECT full_name FROM person_names n WHERE n.person_id=p.id AND language='en'
        ORDER BY is_primary DESC, created_at, id LIMIT 1) en ON TRUE
      WHERE ${conditions.join(' AND ')} AND COALESCE(ne.full_name, en.full_name, '') <> ''
      ORDER BY l.child_id, CASE p.gender WHEN 'MALE' THEN 0 ELSE 1 END, l.created_at, l.id`, params)).rows;
  }

  /**
   * `familyScopeIds` also lists those Persons to an account outside the tree (see familyScopeCondition);
   * `familyOnlyIds` names the returned ones the viewer sees only for that reason.
   */
  async searchPersons(
    filter: PersonSearchQueryDto,
    viewer?: any,
    familyScopeIds?: string[],
    connectedIds?: string[],
  ): Promise<PersonSearchResponseDto & { familyOnlyIds?: string[]; hiddenIds?: string[] }> {
    const page = Math.max(1, filter.page || 1);
    const limit = Math.min(100, Math.max(1, filter.limit || 20));
    const offset = (page - 1) * limit;

    const conditions: string[] = [];
    const params: any[] = [];

    // Apply visibility predicate consistently for both count and items
    const q = filter.query === undefined || filter.query === null ? '' : normalizeSearchQuery(filter.query);
    const alsoVisible = familyScopeIds?.length && q ? familyScopeCondition(familyScopeIds, q, params) : undefined;
    // Returns what the viewer would see without the family scope, to mark rows seen only through it.
    // Someone known by name only must not be found by anything else about them.
    const aboutMore = filter.branchId || filter.livingStatus || filter.gender || filter.moolGhar?.trim();
    const nameOnlyMatch = () => aboutMore ? 'FALSE' : q ? nameMatchCondition(q, params) : 'TRUE';
    const usual = appendPersonVisibilityConditions(viewer, params, conditions, { includeArchived: filter.includeArchived, alsoVisible, nameOnlyMatch, connected: connectedIds });
    // COALESCE: an unclaimed row makes the "own record" test NULL, and NOT NULL would not mark it.
    const familyOnlySql = usual ? `NOT COALESCE(${usual}, FALSE)` : 'FALSE';
    // Before counting and paging: a total never includes somebody a private branch hides (branch-wall.ts).
    const behind = (await branchHidden(this.db, viewer?.userId)).persons;
    if (behind.length) conditions.push(`NOT (p.id = ANY($${params.push(behind)}::uuid[]))`);
    let paramIdx = params.length + 1;

    let searchScoreSql = '0.0 as similarity_score';

    if (q) {
      const wild = literalSearchPattern(q);
      params.push(wild);
      const wildParam = paramIdx++;
      params.push(q);
      const rawParam = paramIdx++;

      // Select indexed candidates once instead of evaluating fuzzy aliases for
      // every Person. The outer visibility/archive/filter predicates remain identical.
      conditions.push(`p.id IN (SELECT person_id FROM public.person_search_candidates($${rawParam},$${wildParam}))`);

      searchScoreSql = `COALESCE((SELECT MAX(similarity(lower(btrim(regexp_replace(normalize(pn.full_name, NFKC), '[[:space:]]+', ' ', 'g'))), $${rawParam})) FROM person_names pn WHERE pn.person_id = p.id), 0.0) as similarity_score`;
    }

    if (filter.branchId) {
      params.push(filter.branchId);
      conditions.push(`p.branch_id = $${paramIdx++}`);
    }

    if (filter.generation !== undefined && filter.generation !== null) {
      params.push(filter.generation);
      conditions.push(`p.generation = $${paramIdx++}`);
    }

    if (filter.livingStatus) {
      params.push(filter.livingStatus);
      conditions.push(`p.living_status = $${paramIdx++}`);
    }

    if (filter.gender) {
      params.push(filter.gender);
      conditions.push(`p.gender = $${paramIdx++}`);
    }

    if (filter.moolGhar && filter.moolGhar.trim()) {
      params.push(`%${filter.moolGhar.trim()}%`);
      conditions.push(`p.mool_ghar ILIKE $${paramIdx++}`);
    }

    const whereClause = conditions.join(' AND ');

    // Count query for deterministic pagination operating on identical WHERE condition
    const countSql = `
      SELECT COUNT(p.id) as total
      FROM persons p
      WHERE ${whereClause}
    `;
    const countRes = await this.db.query(countSql, params);
    const total = parseInt(countRes.rows[0]?.total || '0', 10);

    // Data query with deterministic ordering
    const queryParams = [...params, limit, offset];
    const dataSql = `
      SELECT
        p.id,
        p.gender,
        p.living_status,
        p.generation,
        p.branch_id,
        p.birth_year_bs,
        p.dob_visibility,
        p.death_year_bs,
        p.mool_ghar,
        p.is_claimed,
        p.is_archived,
        p.version,
        ${familyOnlySql} as family_only,
        COALESCE(ne.full_name, en.full_name, 'अज्ञात') as primary_name_nepali,
        COALESCE(en.full_name, ne.full_name, 'Unknown') as primary_name_english,
        b.name_nepali as branch_name,
        b.name_english as branch_name_english,
        ${searchScoreSql}
      FROM persons p
      -- A Person has one primary name overall in some records, so take each language's best name,
      -- not only a primary one; otherwise the English name is replaced by the Nepali one.
      LEFT JOIN LATERAL (SELECT full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'ne'
        ORDER BY n.is_primary DESC, n.created_at, n.id LIMIT 1) ne ON TRUE
      LEFT JOIN LATERAL (SELECT full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'en'
        ORDER BY n.is_primary DESC, n.created_at, n.id LIMIT 1) en ON TRUE
      LEFT JOIN branches b ON p.branch_id = b.id
      WHERE ${whereClause}
      ORDER BY p.generation ASC, COALESCE(ne.full_name, en.full_name) ASC, p.id ASC
      LIMIT $${paramIdx++} OFFSET $${paramIdx++}
    `;

    const dataRes = await this.db.query(dataSql, queryParams);

    const items: Array<PersonSearchItemDto & { dobVisibility?: string }> = dataRes.rows.map((r: any) => ({
      id: r.id,
      primaryNameNepali: r.primary_name_nepali,
      primaryNameEnglish: r.primary_name_english,
      gender: r.gender,
      livingStatus: r.living_status,
      generation: r.generation,
      branchId: r.branch_id || undefined,
      branchName: r.branch_name || undefined,
      branchNameEnglish: r.branch_name_english || undefined,
      birthYearBs: r.birth_year_bs ? Number(r.birth_year_bs) : undefined,
      dobVisibility: r.dob_visibility, // Read and dropped by the privacy engine.
      deathYearBs: r.death_year_bs ? Number(r.death_year_bs) : undefined,
      moolGhar: r.mool_ghar,
      isClaimed: r.is_claimed,
      isArchived: r.is_archived,
      similarityScore: r.similarity_score ? Number(r.similarity_score) : undefined,
      version: r.version || 1,
    }));

    return {
      hiddenIds: behind,
      familyOnlyIds: (dataRes.rows as Array<{ id: string; family_only: boolean }>)
        .filter((r) => r.family_only).map((r) => r.id),
      items,
      total,
      page,
      limit,
      hasMore: offset + items.length < total,
    };
  }

  async updateClaimStatus(personId: string, isClaimed: boolean, claimedUserId?: string, client?: PoolClient): Promise<void> {
    await this.executeQuery(
      'UPDATE persons SET is_claimed = $1, claimed_user_id = $2, version = version + 1, updated_at = CURRENT_TIMESTAMP WHERE id = $3',
      [isClaimed, claimedUserId || null, personId],
      client,
    );
  }
}
