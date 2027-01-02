import { APP_CONFIG, AppConfig } from '../../src/platform/config/app-config';
import { syncFamilyAdminRoles } from '../../src/database/repositories/families';
import { startedFamilies, StartedFamilies } from './started-families';

/**
 * Made-up families for joining under a shared ancestor (docs/22): several families and the common ancestor switch
 * on, as after a real release. `off()` and `on()` move only the common ancestor switch.
 */
export async function grandFamilies(dbName: string) {
  const before = { ancestor: process.env.FAMILY_COMMON_ANCESTOR_ENABLED };
  process.env.FAMILY_COMMON_ANCESTOR_ENABLED = 'true';
  const t: StartedFamilies = await startedFamilies(dbName);
  const config = t.f.app.get<AppConfig>(APP_CONFIG);
  const several = (on: boolean) => { config.severalFamilies.enabled = on; config.severalFamilies.backfillsReady = on; };
  several(true);

  const family = async (name: string) => {
    several(false);
    try { return await t.start(name); } finally { several(true); }
  };
  const admin = async (of: Awaited<ReturnType<typeof family>>, name: string, role = 'ADMIN') => {
    const who = await t.member(of.branch, name);
    await t.db.query('UPDATE family_memberships SET role = $3 WHERE account_id = $1 AND family_id = $2', [who.userId, of.family, role]);
    await syncFamilyAdminRoles(t.db, who.userId, of.family);
    return who;
  };
  return {
    ...t, family, admin, several,
    async close() {
      several(false);
      await t.close();
      if (before.ancestor === undefined) delete process.env.FAMILY_COMMON_ANCESTOR_ENABLED;
      else process.env.FAMILY_COMMON_ANCESTOR_ENABLED = before.ancestor;
    },
  };
}
export type GrandFamilies = Awaited<ReturnType<typeof grandFamilies>>;
export type GrandFamily = Awaited<ReturnType<GrandFamilies['family']>>;
