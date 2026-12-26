import { apiDocsEnabled } from '../src/platform/config/api-docs';

describe('the API description at /api/docs', () => {
  it('is not shown by a deployed server', () => {
    expect(apiDocsEnabled('production', {})).toBe(false);
    expect(apiDocsEnabled('staging', {})).toBe(false);
  });
  it('is shown to developers and tests, or when switched on', () => {
    expect(apiDocsEnabled('development', {})).toBe(true);
    expect(apiDocsEnabled('test', {})).toBe(true);
    expect(apiDocsEnabled('production', { API_DOCS_ENABLED: 'true' })).toBe(true);
  });
});
