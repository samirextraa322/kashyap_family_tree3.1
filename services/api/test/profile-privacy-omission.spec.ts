import { ProfileService } from '../src/modules/profile/profile.service';

describe('Profile privacy updates preserve omitted scopes', () => {
  const userId = '00000000-0000-4000-8000-000000000071';
  const personId = '00000000-0000-4000-8000-000000000072';
  const ordinarySave = { profileVisibility: 'PUBLIC', contactVisibility: 'PRIVATE', addressVisibility: 'PRIVATE' } as const;
  function fixture(linked = true) {
    const user: { person_id: string | null; privacy_settings: Record<string, string> } = {
      person_id: linked ? personId : null, privacy_settings: {
        profileVisibility: 'PRIVATE', contactVisibility: 'PRIVATE', addressVisibility: 'PRIVATE', dobVisibility: 'PRIVATE',
      },
    };
    const person = { profile_visibility: 'PRIVATE', phone_visibility: 'PRIVATE', address_visibility: 'PRIVATE', dob_visibility: 'PRIVATE' };
    const query = jest.fn(async (sql: string, _values?: any[]) => {
      if (sql.startsWith('SELECT person_id, privacy_settings')) return { rows: [user] };
      if (sql.startsWith('SELECT profile_visibility')) return { rows: [person] };
      if (sql.includes('UPDATE user_accounts')) return { rows: [{ person_id: user.person_id }] };
      return { rows: [] };
    });
    const tx = { query };
    const db = { transaction: jest.fn((run: any) => run(tx)) };
    const audit = { recordAuditIntent: jest.fn().mockResolvedValue(undefined) };
    const service = new ProfileService(db as any, {} as any, {} as any, {} as any, audit as any, {} as any);
    return { service, query, tx, db, audit, user, person };
  }
  it('does not widen private DOB when normal Flutter/admin saves omit that field', async () => {
    const f = fixture();
    await f.service.updatePrivacySettings(userId, ordinarySave);
    const personWrite = f.query.mock.calls.find(([sql]) => sql.includes('UPDATE persons'));
    expect(personWrite?.[1]).toEqual(['PRIVATE', 'PRIVATE', 'PUBLIC', 'PRIVATE', personId, false]);
    const accountWrite = f.query.mock.calls.find(([sql]) => sql.includes('UPDATE user_accounts'));
    expect(JSON.parse(accountWrite?.[1]?.[0])).toEqual({ ...ordinarySave, dobVisibility: 'PRIVATE' });
    expect(f.query.mock.calls[0]).toEqual([expect.stringContaining('FOR UPDATE'), [userId]]);
  });
  it('retains authoritative Person DOB even if legacy account JSON has a wider scope', async () => {
    const f = fixture();
    f.user.privacy_settings.dobVisibility = 'PUBLIC';
    await f.service.updatePrivacySettings(userId, ordinarySave);
    expect(f.query.mock.calls.find(([sql]) => sql.includes('UPDATE persons'))?.[1]?.[3]).toBe('PRIVATE');
    expect(f.audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({
      oldValue: expect.objectContaining({ dobVisibility: 'PRIVATE' }), newValue: expect.objectContaining({ dobVisibility: 'PRIVATE' }),
    }), f.tx);
  });
  it('preserves all omitted grouped scopes in a partial update', async () => {
    const f = fixture();
    const result = await f.service.updatePrivacySettings(userId, { contactVisibility: 'IMMEDIATE_FAMILY' } as any);
    expect(result).toEqual({ profileVisibility: 'PRIVATE', contactVisibility: 'IMMEDIATE_FAMILY', addressVisibility: 'PRIVATE', dobVisibility: 'PRIVATE', analyticsOptOut: false, showInFamilyLine: false });
    expect(f.query.mock.calls.find(([sql]) => sql.startsWith('SELECT profile_visibility'))).toEqual([
      expect.stringContaining('FOR UPDATE'), [personId],
    ]);
  });
  it('does not widen a private account contact scope when another linked scope changes', async () => {
    const f = fixture();
    f.person.phone_visibility = 'PUBLIC';
    await f.service.updatePrivacySettings(userId, { profileVisibility: 'IMMEDIATE_FAMILY' } as any);
    const accountWrite = f.query.mock.calls.find(([sql]) => sql.includes('UPDATE user_accounts'));
    expect(JSON.parse(accountWrite?.[1]?.[0]).contactVisibility).toBe('PRIVATE');
    const personWrite = f.query.mock.calls.find(([sql]) => sql.includes('UPDATE persons'));
    expect(personWrite?.[1]?.[0]).toBe('PUBLIC');
  });
  it('preserves omitted DOB for an unlinked account and honors an explicit valid change', async () => {
    const f = fixture(false);
    await f.service.updatePrivacySettings(userId, ordinarySave);
    expect(JSON.parse(f.query.mock.calls.find(([sql]) => sql.includes('UPDATE user_accounts'))?.[1]?.[0]).dobVisibility).toBe('PRIVATE');
    expect(f.query.mock.calls.some(([sql]) => sql.includes('UPDATE persons'))).toBe(false);
    const linked = fixture();
    await linked.service.updatePrivacySettings(userId, { ...ordinarySave, dobVisibility: 'IMMEDIATE_FAMILY' });
    expect(linked.query.mock.calls.find(([sql]) => sql.includes('UPDATE persons'))?.[1]?.[3]).toBe('IMMEDIATE_FAMILY');
  });
  it('shows a name in the family line only when the person chose it, and keeps the choice when it is not sent', async () => {
    const f = fixture();
    expect(await f.service.updatePrivacySettings(userId, { showInFamilyLine: true } as never)).toMatchObject({ showInFamilyLine: true });
    expect(f.query.mock.calls.find(([sql]) => sql.includes('UPDATE persons'))?.[1]?.[5]).toBe(true);
    expect(f.audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({ newValue: expect.objectContaining({ showInFamilyLine: true }) }), f.tx);
    const kept = fixture();
    Object.assign(kept.person, { show_in_family_line: true });
    expect(await kept.service.updatePrivacySettings(userId, ordinarySave)).toMatchObject({ showInFamilyLine: true });
    await expect(f.service.updatePrivacySettings(userId, { showInFamilyLine: 'yes' } as never)).rejects.toMatchObject({ status: 400 });
    // Someone who is not in the tree has no name to show there.
    await expect(fixture(false).service.updatePrivacySettings(userId, { showInFamilyLine: true } as never)).rejects.toMatchObject({ status: 400 });
  });
  it.each([null, [], { ...ordinarySave, dobVisibility: 'EVERYONE' }, { ...ordinarySave, dobVisibility: null },
    { ...ordinarySave, contactVisibility: '' }, { ...ordinarySave, personId: 'other' }])('rejects malformed scopes before writing: %p', async body => {
    const f = fixture();
    await expect(f.service.updatePrivacySettings(userId, body as any)).rejects.toMatchObject({ status: 400 });
    expect(f.db.transaction).not.toHaveBeenCalled();
    expect(f.query).not.toHaveBeenCalled();
  });
  it('uses the caller transaction and does not acknowledge an audit failure', async () => {
    const f = fixture();
    f.audit.recordAuditIntent.mockRejectedValueOnce(new Error('Fictional audit outage'));
    await expect(f.service.updatePrivacySettings(userId, ordinarySave, f.tx)).rejects.toThrow('Fictional audit outage');
    expect(f.db.transaction).not.toHaveBeenCalled();
  });
  it('returns authoritative person scopes in profile reads', async () => {
    const db = { query: jest.fn().mockResolvedValue({ rows: [] }) };
    const personRepo = { findById: jest.fn().mockResolvedValue({ id: personId, profile_visibility: 'IMMEDIATE_FAMILY',
        phone_visibility: 'PRIVATE', address_visibility: 'PRIVATE', dob_visibility: 'PRIVATE' }),
      findNamesByPersonId: jest.fn().mockResolvedValue([]) };
    const userRepo = { findById: jest.fn().mockResolvedValue({ id: userId, person_id: personId, privacy_settings: {
      profileVisibility: 'PUBLIC', contactVisibility: 'PUBLIC', addressVisibility: 'PUBLIC', dobVisibility: 'PUBLIC',
    } }) };
    const service = new ProfileService(db as any, personRepo as any, {} as any, userRepo as any, {} as any, {} as any);
    const profile = await service.getMe(userId);
    expect(profile.privacy).toEqual({
      profileVisibility: 'IMMEDIATE_FAMILY', contactVisibility: 'PRIVATE', addressVisibility: 'PRIVATE', dobVisibility: 'PRIVATE', analyticsOptOut: false, showInFamilyLine: false,
    });
    expect(Reflect.get(profile.privacySettings, 'dobVisibility')).toBe('PRIVATE');
  });
  it('uses the English name even when only the Nepali one is marked primary', async () => {
    const db = { query: jest.fn().mockResolvedValue({ rows: [] }) };
    const personRepo = { findById: jest.fn().mockResolvedValue({ id: personId }),
      findNamesByPersonId: jest.fn().mockResolvedValue([
        { language: 'ne', full_name: 'काल्पनिक अधिकारी', is_primary: true },
        { language: 'en', full_name: 'Fictional Adhikari', is_primary: false },
      ]) };
    const userRepo = { findById: jest.fn().mockResolvedValue({ id: userId, person_id: personId }) };
    const service = new ProfileService(db as any, personRepo as any, {} as any, userRepo as any, {} as any, {} as any);
    expect((await service.getMe(userId)).person).toMatchObject({
      primaryNameNepali: 'काल्पनिक अधिकारी', primaryNameEnglish: 'Fictional Adhikari',
    });
  });
  it('defaults missing unlinked settings to private on reads and partial writes', async () => {
    const f = fixture(false);
    const db = { query: jest.fn().mockResolvedValue({ rows: [] }), transaction: f.db.transaction };
    const userRepo = { findById: jest.fn().mockResolvedValue({ id: userId }) };
    const service = new ProfileService(db as any, {} as any, {} as any, userRepo as any, f.audit as any, {} as any);
    const privateDefaults = {
      profileVisibility: 'PRIVATE', contactVisibility: 'PRIVATE', addressVisibility: 'PRIVATE', dobVisibility: 'PRIVATE', analyticsOptOut: false,
    };
    expect((await service.getMe(userId)).privacy).toEqual(privateDefaults);
    f.user.privacy_settings = {};
    expect(await service.updatePrivacySettings(userId, { contactVisibility: 'IMMEDIATE_FAMILY' } as any)).toEqual({
      ...privateDefaults, contactVisibility: 'IMMEDIATE_FAMILY',
    });
  });

  it('F-2: reads, updates, and validates analyticsOptOut without altering visibility scopes', async () => {
    const f = fixture(false);
    const analytics = { deleteAccountEvents: jest.fn().mockResolvedValue(2) };
    const service = new ProfileService(
      f.db as any,
      {} as any,
      {} as any,
      { findById: jest.fn().mockResolvedValue({ id: userId, person_id: null, privacy_settings: f.user.privacy_settings, analytics_opt_out: false }) } as any,
      f.audit as any,
      {} as any,
      undefined,
      undefined,
      undefined,
      undefined,
      undefined,
      undefined,
      undefined,
      analytics as any,
    );

    const optedOut = await service.updatePrivacySettings(userId, { analyticsOptOut: true } as any);
    expect(optedOut).toMatchObject({ profileVisibility: 'PRIVATE', analyticsOptOut: true });
    expect(analytics.deleteAccountEvents).toHaveBeenCalledWith(userId, f.tx);
    expect(f.audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({
      oldValue: expect.objectContaining({ analyticsOptOut: false }),
      newValue: expect.objectContaining({ analyticsOptOut: true }),
    }), f.tx);

    await expect(service.updatePrivacySettings(userId, { analyticsOptOut: 'yes' } as any)).rejects.toMatchObject({ status: 400 });
    await expect(service.updatePrivacySettings(userId, { analyticsOptOut: null } as any)).rejects.toMatchObject({ status: 400 });
  });

});
