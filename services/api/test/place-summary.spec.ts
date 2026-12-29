import { readFileSync } from 'fs';
import { join } from 'path';
import { ownPlaceNameSql, placeAssignmentsSql, placeVersionSql } from '../src/common/family/place-summary';

describe('R14 caller-local place summaries',()=>{
 it('R14-M02 migration has no write invalidation or reaction storage',()=>{
  const migration=readFileSync(join(__dirname,'../../../database/migrations/173_family_picture_place_version.sql'),'utf8');
  expect(migration).not.toMatch(/family_cache|access_version|chat_message_reactions/);
  expect(migration).toContain('family_picture_purpose');
 });
 it('R14-T08 name and rights projections are family-local and deterministic',()=>{
  expect(ownPlaceNameSql('m','en')).toContain("language='en'");
  expect(ownPlaceNameSql('m','ne')).toContain("language='ne'");
  expect(ownPlaceNameSql()).toContain('ORDER BY is_primary DESC,id');
  expect(placeAssignmentsSql()).toContain('b.family_id=m.family_id');
  expect(placeAssignmentsSql()).toContain("NOT r.family_grant OR m.role IN ('OWNER','ADMIN')");
  expect(placeVersionSql()).not.toMatch(/UPDATE|INSERT|DELETE|FOR UPDATE/);
  expect(placeVersionSql()).toContain('q.account_id=$1 AND q.family_id=f.id');
 });
});
