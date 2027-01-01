import { loadAppConfig } from '../src/platform/config/app-config';

describe('CONFIG-90 startup settings review', () => {
  it('CONFIG-90-1 rejects scanner ports with numeric suffixes or outside the TCP range', () => {
    for (const CLAMAV_PORT of ['3310oops', '0', '65536', '-1', '3.5']) {
      expect(() => loadAppConfig({ NODE_ENV: 'test', CLAMAV_PORT })).toThrow(/CLAMAV_PORT/);
    }
  });

  it('CONFIG-90-2 rejects a push provider typo before delivery can silently take the gateway path', () => {
    expect(() => loadAppConfig({ NODE_ENV: 'test', PUSH_PROVIDER: 'FCM' })).toThrow(/PUSH_PROVIDER/);
  });

  it('preserves absent, empty and supported provider and scanner settings', () => {
    for (const PUSH_PROVIDER of [undefined, '', 'fcm', 'gateway']) {
      for (const CLAMAV_PORT of [undefined, '', '3310', '65535']) {
        expect(() => loadAppConfig({ NODE_ENV: 'test', PUSH_PROVIDER, CLAMAV_PORT })).not.toThrow();
      }
    }
  });

  it('reports both invalid setting names without echoing the supplied values', () => {
    const supplied = 'fictional-invalid-value';
    try {
      loadAppConfig({ NODE_ENV: 'test', CLAMAV_PORT: supplied, PUSH_PROVIDER: supplied });
      throw new Error('expected validation refusal');
    } catch (error) {
      expect(error).toBeInstanceOf(Error);
      const message = (error as Error).message;
      expect(message).toContain('CLAMAV_PORT');
      expect(message).toContain('PUSH_PROVIDER');
      expect(message).not.toContain(supplied);
    }
  });
});
