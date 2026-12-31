import { loadAppConfig, severalFamiliesEnabled } from '../src/platform/config/app-config';

describe('SEVERAL missing configuration defaults off', () => {
  it('accepts absent and partial configuration without enabling the rollout', () => {
    expect(severalFamiliesEnabled(undefined)).toBe(false);
    expect(severalFamiliesEnabled({})).toBe(false);
    expect(severalFamiliesEnabled({ severalFamilies: { enabled: false } })).toBe(false);
    expect(severalFamiliesEnabled({ severalFamilies: { enabled: true } })).toBe(false);
    expect(severalFamiliesEnabled({ severalFamilies: { enabled: true, backfillsReady: true } })).toBe(true);
    expect(severalFamiliesEnabled(loadAppConfig({FAMILY_SEVERAL_ENABLED: 'true'}))).toBe(false);
  });
});
