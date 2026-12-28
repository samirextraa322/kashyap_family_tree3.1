import * as request from 'supertest';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';

describe('R3 ordinary HTTP query budget and disabled compatibility', () => {
  let f: FamilyFixture;
  beforeAll(async () => { f = await familyFixture('several_http'); },180000);
  afterAll(async () => { await f?.close(); });
  it('T15: same ordinary response with switch off/on and exactly one additional database statement', async () => {
    const me = await f.member('Fictional Reader');
    await f.db.query(`INSERT INTO family_memberships(account_id,family_id,person_id)
      SELECT $1,family_id,id FROM persons WHERE id=$2`,[me.userId,me.personId]);
    const token = await f.token(me.userId);
    const config = f.app.get<AppConfig>(APP_CONFIG);
    const spy = jest.spyOn(f.db,'query');
    const get = () => request(f.app.getHttpServer()).get('/genealogy/search?q=Fictional').set('Authorization',`Bearer ${token}`);
    try {
      config.severalFamilies.enabled = false;
      spy.mockClear();
      const before = await get();
      const baseline = spy.mock.calls.length;
      config.severalFamilies.enabled = true;
      spy.mockClear();
      const after = await get();
      const enabled = spy.mock.calls.length;
      expect(before.status).toBe(200);
      expect(after.status).toBe(200);
      expect(after.text).toBe(before.text);
      expect(enabled-baseline).toBe(1);
      process.stdout.write(`Several-family HTTP statements: disabled=${baseline}, enabled=${enabled}, delta=${enabled-baseline}\n`);
    } finally {
      config.severalFamilies.enabled = false;
      spy.mockRestore();
    }
  });
});
