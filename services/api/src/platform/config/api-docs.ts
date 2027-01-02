/**
 * The API description at /api/docs is read without signing in, so a server shows it only on a development
 * or test machine, or when API_DOCS_ENABLED=true is set on purpose.
 */
import { envOn } from './env-read';
export function apiDocsEnabled(nodeEnv: string, env: NodeJS.ProcessEnv = process.env): boolean {
  return nodeEnv === 'development' || nodeEnv === 'test' || envOn('API_DOCS_ENABLED', env);
}
