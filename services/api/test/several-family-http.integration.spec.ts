import * as request from 'supertest';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';

describe('R3 ordinary HTTP query budget and disabled compatibility', () => {
  let f: FamilyFixture;
  beforeAll(async () => { f = await familyFixture('several_http'); },180000);
  afterAll(async () => { await f?.close(); });
  it('T15: same ordinary response with switch off/on and no additional database statement', async () => {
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
      // SPEED-59 reads the family places inside the one sign-in statement.
      expect(enabled-baseline).toBe(0);
      process.stdout.write(`Several-family HTTP statements: disabled=${baseline}, enabled=${enabled}, delta=${enabled-baseline}\n`);
    } finally {
      config.severalFamilies.enabled = false;
      spy.mockRestore();
    }
  });
  it('T01/speed: 5,000 people keep the same search/count response and disabled query budget', async () => {
    const me = await f.member('Fictional Large Reader', {visibility:'PUBLIC'});
    await f.db.query(`INSERT INTO family_memberships(account_id,family_id,person_id)
      SELECT $1,family_id,id FROM persons WHERE id=$2`,[me.userId,me.personId]);
    await f.db.query(`WITH made AS (
      INSERT INTO persons(gender,living_status,branch_id,family_id,generation,profile_visibility,birth_date_ad)
      SELECT 'FEMALE','LIVING',p.branch_id,p.family_id,4,'PUBLIC','1980-01-01' FROM persons p CROSS JOIN generate_series(1,4999) n WHERE p.id=$1 RETURNING id
    ) INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      SELECT id,'en','Fictional','Large','Fictional Large ' || row_number() OVER (),true FROM made`,[me.personId]);
    await f.db.query(`INSERT INTO parent_links(parent_id,child_id,confidence,family_id)
      SELECT $1,p.id,'VERIFIED',p.family_id FROM persons p JOIN person_names n ON n.person_id=p.id
      WHERE n.full_name LIKE 'Fictional Large %' AND p.id<>$1`,[me.personId]);
    const token = await f.token(me.userId);
    const config = f.app.get<AppConfig>(APP_CONFIG);
    const get = () => request(f.app.getHttpServer()).get('/genealogy/search?query=Fictional Large&pageSize=20').set('Authorization',`Bearer ${token}`);
    const samples: number[][] = [[],[]];
    let disabled = '', enabled = '';
    try {
      for (let round=0;round<7;round++) for (const flag of round%2 ? [1,0] : [0,1]) {
        config.severalFamilies.enabled = Boolean(flag);
        const start = performance.now(); const answer = await get(); const elapsed = performance.now()-start;
        expect(answer.status).toBe(200);
        expect(answer.body.total).toBe(5000);
        if (flag) enabled=answer.text; else disabled=answer.text;
        if (round>0) samples[flag].push(elapsed);
      }
      expect(enabled).toBe(disabled);
      const median = (values:number[]) => [...values].sort((a,b)=>a-b)[Math.floor(values.length/2)];
      process.stdout.write(`5,000-person HTTP search median ms: disabled=${median(samples[0]).toFixed(1)}, enabled=${median(samples[1]).toFixed(1)}\n`);
    } finally {config.severalFamilies.enabled=false;}
  },180000);

});
