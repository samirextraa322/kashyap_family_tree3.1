/**
 * The API description at /api/docs is read without signing in, so a server shows it only on a development
 * or test machine, or when API_DOCS_ENABLED=true is set on purpose.
 */
export function apiDocsEnabled(nodeEnv: string, env: NodeJS.ProcessEnv = process.env): boolean {
  return nodeEnv === 'development' || nodeEnv === 'test' || env.API_DOCS_ENABLED === 'true';
}
