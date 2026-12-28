import type {DatabaseService} from '../../src/database/database.service';
import type {TwoFamilyFixture} from './two-family-fixture';
/** Test-only, transactional write ledger covering every public business table.
 * Row triggers record INSERT/UPDATE/DELETE, including child and outbox/job writes.
 * Rolled-back application writes roll back their ledger entries as well.
 * The ledger also sees autonomous journal connections; it is not a mocked repository.
 */
export async function preparePrivacyState(db:DatabaseService):Promise<void> {
 await db.query(`CREATE TABLE privacy_test_mutations(table_name text PRIMARY KEY, mutations bigint NOT NULL);
   CREATE FUNCTION privacy_record_mutation() RETURNS trigger LANGUAGE plpgsql AS $privacy$
   BEGIN
     INSERT INTO privacy_test_mutations(table_name,mutations) VALUES(TG_TABLE_NAME,1)
       ON CONFLICT(table_name) DO UPDATE SET mutations=privacy_test_mutations.mutations+1;
     RETURN NULL;
   END $privacy$;
   DO $privacy$ DECLARE target record; BEGIN
     FOR target IN SELECT tablename FROM pg_tables WHERE schemaname='public'
       AND tablename NOT IN ('privacy_test_mutations','user_sessions','analytics_events') ORDER BY tablename LOOP
       EXECUTE format('CREATE TRIGGER privacy_test_mutation AFTER INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION privacy_record_mutation()',target.tablename);
     END LOOP;
   END $privacy$;`);
}
/** No row data is returned or logged. Sessions minted by the harness and ordinary request analytics are excluded. */
export async function privacyState(f:TwoFamilyFixture):Promise<Record<string,string>> {
 return Object.fromEntries((await f.db.query<{table_name:string;mutations:string}>('SELECT table_name,mutations::text FROM privacy_test_mutations ORDER BY table_name')).rows.map(row=>[row.table_name,row.mutations]));
}
