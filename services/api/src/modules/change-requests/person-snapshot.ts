import type { PoolClient } from 'pg';
import { isoDay } from '../genealogy';

/** How a person looked when a change to them was asked for, so a reviewer can compare. */
export async function personSnapshot(client: PoolClient, person: Record<string, unknown>): Promise<Record<string, unknown>> {
  const names = (await client.query<{ language: string; full_name: string }>(
    'SELECT language, full_name FROM person_names WHERE person_id = $1', [person.id],
  )).rows;
  const name = (language: string) => names.find((row) => row.language === language)?.full_name;
  return {
    id: person.id,
    primaryNameNepali: name('ne'),
    primaryNameEnglish: name('en'),
    gender: person.gender,
    livingStatus: person.living_status,
    branchId: person.branch_id,
    generation: person.generation,
    birthDateAd: isoDay(person.birth_date_ad as Parameters<typeof isoDay>[0]),
    birthDateBs: person.birth_date_bs,
    birthYearBs: person.birth_year_bs,
    deathDateBs: person.death_date_bs,
    deathYearBs: person.death_year_bs,
    birthPlace: person.birth_place,
    gotra: person.gotra,
    occupation: person.occupation,
    education: person.education,
    biography: person.biography,
    currentAddress: person.current_address,
    version: person.version,
  };
}
