/**
 * GUARD-70: read-only "is this server ready for real families?" list for the current environment.
 * Starts no server, opens no connection and prints no value. Exit code 0 only when everything is ready.
 *   pnpm --filter @kashyap/api check:real-family
 *   node dist/platform/config/check-real-family.command.js   (built server)
 * It reads the process environment only, not .env files.
 */
import { envOn } from './env-read';
import { ConfigValidationError, loadAppConfig } from './app-config';
import { REAL_FAMILY_SETTINGS } from './real-family';

export function realFamilyReport(env: NodeJS.ProcessEnv): { ready: boolean; lines: string[] } {
  const missing: string[] = [];
  if (!envOn('REAL_PRODUCTION', env)) missing.push('REAL_PRODUCTION must be true, otherwise the server does not insist on this list');
  if (env.NODE_ENV !== 'production') missing.push('NODE_ENV must be production');
  try {
    // Judge everything else as a production server would, so the whole list shows at once.
    loadAppConfig({ ...env, NODE_ENV: 'production', REAL_PRODUCTION: 'true' });
  } catch (error) {
    if (!(error instanceof ConfigValidationError)) throw error;
    missing.push(...error.problems);
  }
  const ready = REAL_FAMILY_SETTINGS.filter(name => !missing.some(line => new RegExp(`\\b${name}\\b`).test(line)));
  return {
    ready: missing.length === 0,
    lines: [...ready.map(name => `ready    ${name}`), ...missing.map(line => `missing  ${line}`),
      missing.length ? `NOT READY: ${missing.length} to fix` : 'READY'],
  };
}

if (require.main === module) {
  try {
    const report = realFamilyReport(process.env);
    console.log(report.lines.join('\n'));
    process.exitCode = report.ready ? 0 : 1;
  } catch {
    console.error('REAL_FAMILY_CHECK_FAILED');
    process.exitCode = 2;
  }
}
