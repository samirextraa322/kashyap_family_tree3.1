import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import * as request from 'supertest';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

const PNG =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

/** EASY-EVENTS H and I: whose names the guest list shows, and answers given for an earlier time. Made-up family only. */
describe('Guest list names follow the person page', () => {
  let f: FamilyFixture;
  let host: Member, child: Member, closeOnly: Member, onlyMe: Member, stranger: Member, farClose: Member;
  let eventId: string;
  let storage: string;
  const oldStorage = process.env.STORAGE_PATH;
  const as = new Map<string, { Authorization: string }>();
  const http = () => request(f.app.getHttpServer());

  beforeAll(async () => {
    storage = fs.mkdtempSync(path.join(os.tmpdir(), 'kft-roster-'));
    process.env.STORAGE_PATH = storage;
    f = await familyFixture('calendar_roster_names');
    host = await f.member('Hari Host');
    child = await f.member('Chandra Child');
    closeOnly = await f.member('Kamal Close', { visibility: 'IMMEDIATE_FAMILY' });
    onlyMe = await f.member('Purna Private', { visibility: 'PRIVATE' });
    stranger = await f.member('Sam Stranger');
    farClose = await f.member('Farid Faraway', { visibility: 'IMMEDIATE_FAMILY' });
    for (const m of [child, closeOnly, onlyMe]) await f.parent(host.personId, m.personId);
    for (const m of [host, child, closeOnly, onlyMe, stranger, farClose]) as.set(m.userId, { Authorization: `Bearer ${await f.token(m.userId)}` });
    eventId = (await http().post('/calendar/events').set(as.get(host.userId)!).send({
      title: 'Made-up gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 6 * 86400000).toISOString(), reminderOffsets: [],
      invitedUserIds: [child.userId],
    }).expect(201)).body.id;
    for (const m of [closeOnly, onlyMe, stranger, farClose]) {
      await f.db.query('INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id) VALUES($1,$2,$3)', [eventId, m.userId, m.personId]);
    }
    // Photos for one relative the organizer may see and two people they may not.
    for (const m of [child, onlyMe, stranger]) {
      await f.moduleRef.get(ProfileService).uploadPhoto(m.userId, 'image/png', PNG);
    }
    while (await f.moduleRef.get(ImageDerivativesService).processPending()) { /* until none waits */ }
  }, 60000);
  afterAll(async () => {
    await f?.close();
    process.env.STORAGE_PATH = oldStorage;
    fs.rmSync(storage, { recursive: true, force: true });
  });

  type Row = { personId: string; displayName: string; photoVersion?: string | null; proxyByName?: string | null; answeredForOldTime?: boolean };
  const roster = async (): Promise<Row[]> =>
    (await http().get(`/calendar/events/${eventId}/roster`).set(as.get(host.userId)!).expect(200)).body.people;

  it('names the organizer\'s close relatives, as the person page does, and nobody it would hide', async () => {
    const people = await roster();
    const name = (m: Member) => people.find((p) => p.personId === m.personId)!.displayName;
    expect(name(child)).toBe('Chandra Child');
    expect(name(closeOnly)).toBe('Kamal Close');
    expect(name(onlyMe)).toBe('Member');
    expect(name(stranger)).toBe('Member');
    expect(name(farClose)).toBe('Member');
    for (const m of [onlyMe, stranger, farClose]) {
      const page = await http().get(`/genealogy/people/${m.personId}`).set(as.get(host.userId)!);
      expect(page.status).not.toBe(200);
    }
    expect(JSON.stringify(people)).not.toMatch(/Purna|Stranger|Faraway/);
  });

  it('shows a face only where the person page would, and never a hidden name as "answered by"', async () => {
    await f.db.query('UPDATE event_invitations SET proxy_by=$3 WHERE event_id=$1 AND invited_user_id=$2', [eventId, closeOnly.userId, onlyMe.userId]);
    const people = await roster();
    const row = (m: Member) => people.find((p) => p.personId === m.personId)!;
    expect(row(child).photoVersion).toEqual(expect.any(String));
    expect(row(onlyMe).photoVersion).toBeFalsy();
    expect(row(stranger).photoVersion).toBeFalsy();
    expect(row(closeOnly).proxyByName).toBe('Member');
    expect(JSON.stringify(people)).not.toContain('Purna');
  });

  it('marks an answer given before the time was changed, and clears it when answered again', async () => {
    const reply = () => http().post(`/calendar/events/${eventId}/rsvp`).set(as.get(child.userId)!).send({ response: 'GOING' }).expect(201);
    const marked = async () => (await roster()).find((p) => p.personId === child.personId)!.answeredForOldTime ?? false;
    const edit = async (body: object) => {
      const { version } = (await http().get(`/calendar/events/${eventId}`).set(as.get(host.userId)!).expect(200)).body;
      await http().patch(`/calendar/events/${eventId}`).set(as.get(host.userId)!).send({ version, ...body }).expect(200);
    };
    await reply();
    await edit({ title: 'Made-up lunch' });
    expect(await marked()).toBe(false);
    await edit({ startsAt: new Date(Date.now() + 7 * 86400000).toISOString() });
    expect(await marked()).toBe(true);
    await reply();
    expect(await marked()).toBe(false);
  });
});
