import { randomUUID } from 'crypto';
import { mkdtempSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { ProfileService } from '../src/modules/profile/profile.service';

const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
describe('R5 scoped profile photos', () => {
  let f: FamilyFixture, config: AppConfig, profile: ProfileService, storage: string;
  const oldStorage = process.env.STORAGE_PATH;
  let account: string, pa: string, pb: string, a: string, b: string;
  const scope = <T>(familyId: string, personId: string, work: () => Promise<T>) => runFamilyRequest(() => {
    setRequestPlace({ accountId:account, familyId, personId }); return work();
  });
  const photos = async () => (await f.db.query<{ id: string; avatar_asset_id: string | null }>(
    'SELECT id,avatar_asset_id FROM persons WHERE id=ANY($1::uuid[]) ORDER BY id',[[pa,pb]])).rows;
  beforeAll(async () => {
    storage = mkdtempSync(join(tmpdir(),'kft-photos-')); process.env.STORAGE_PATH = storage;
    f = await familyFixture('several_photos'); config = f.app.get(APP_CONFIG); profile = f.app.get(ProfileService);
    const first = await f.member('Fictional Alpha'); account = first.userId; pa = first.personId;
    a = (await f.db.query<{family_id:string}>('SELECT family_id FROM persons WHERE id=$1',[pa])).rows[0].family_id;
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,a,pa]);
    b = randomUUID();
    await f.db.query("INSERT INTO families(id,name_english) VALUES($1,'Fictional Beta')",[b]);
    pb = randomUUID();
    await f.db.transaction(async tx => {
      await tx.query("SET LOCAL kft.several_family_fixture='on'");
      await tx.query("INSERT INTO persons(id,family_id,gender,living_status,is_claimed,claimed_user_id) VALUES($1,$2,'UNKNOWN','LIVING',true,$3)",[pb,b,account]);
      await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,b,pb]);
    });
  },180000);
  afterAll(async () => {
    if (config) config.severalFamilies.enabled=false;
    await f?.close(); if (storage) rmSync(storage,{recursive:true,force:true});
    if (oldStorage === undefined) delete process.env.STORAGE_PATH; else process.env.STORAGE_PATH=oldStorage;
  });
  it('T01/T15: activation copies the current replacement once; scoped upload/removal never edits another family',async () => {
    config.severalFamilies.enabled=false;
    const old = await profile.uploadPhoto(account,'image/png',PNG);
    await profile.removePhoto(account);
    const current = await profile.uploadPhoto(account,'image/png',PNG);
    expect(current.assetId).not.toBe(old.assetId);
    config.severalFamilies.enabled=true;
    await readFamilyContext(f.db,account,{headers:{'x-family-id':a}});
    expect((await photos()).find(p=>p.id===pa)?.avatar_asset_id).toBe(current.assetId);
    expect((await photos()).find(p=>p.id===pb)?.avatar_asset_id).toBeNull();
    const beta = await scope(b,pb,()=>profile.uploadPhoto(account,'image/png',PNG));
    expect((await photos()).find(p=>p.id===pa)?.avatar_asset_id).toBe(current.assetId);
    expect((await photos()).find(p=>p.id===pb)?.avatar_asset_id).toBe(beta.assetId);
    await scope(a,pa,()=>profile.removePhoto(account));
    await readFamilyContext(f.db,account,{headers:{'x-family-id':a}});
    expect((await photos()).find(p=>p.id===pa)?.avatar_asset_id).toBeNull();
    expect((await photos()).find(p=>p.id===pb)?.avatar_asset_id).toBe(beta.assetId);
    expect((await f.db.query<{retention_status:string}>('SELECT retention_status FROM media_assets WHERE id=$1',[beta.assetId])).rows[0].retention_status).toBe('ACTIVE');
    await scope(b,pb,()=>profile.removePhoto(account));
    expect((await photos()).every(p=>p.avatar_asset_id===null)).toBe(true);
  });
  it('T01/T15: an account photo removed while off is never resurrected on first activation',async () => {
    config.severalFamilies.enabled=false;
    const member = await f.member('Fictional Removed');
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[member.userId,a,member.personId]);
    await profile.uploadPhoto(member.userId,'image/png',PNG);
    await profile.removePhoto(member.userId);
    config.severalFamilies.enabled=true;
    await readFamilyContext(f.db,member.userId,{headers:{'x-family-id':a}});
    expect((await f.db.query<{avatar_asset_id:string|null}>('SELECT avatar_asset_id FROM persons WHERE id=$1',[member.personId])).rows[0].avatar_asset_id).toBeNull();
  });
  it('T01: evidence-shaped assets cannot be copied at activation',async () => {
    const member = await f.member('Fictional Evidence');
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[member.userId,a,member.personId]);
    const asset = randomUUID();
    await f.db.query(`INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status)
      VALUES($1,$2,'fictional-evidence','private-profiles','evidence_fictional.png','image/png',1,'fictional',true,'CLEAN','LEGAL_HOLD')`,[asset,member.userId]);
    await f.db.query('UPDATE user_accounts SET avatar_asset_id=$1 WHERE id=$2',[asset,member.userId]);
    await readFamilyContext(f.db,member.userId,{headers:{'x-family-id':a}});
    expect((await f.db.query<{avatar_asset_id:string|null}>('SELECT avatar_asset_id FROM persons WHERE id=$1',[member.personId])).rows[0].avatar_asset_id).toBeNull();
  });
});
