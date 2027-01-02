import { Global, Logger, Module } from '@nestjs/common';
import { APP_CONFIG, loadAppConfig } from './app-config';
import { reviewSettings, settingsSummary } from './settings-review';

/** CONFIG-97: what is on, and what needs a look. Names only; a fault in this report never stops a start. */
export function logSettings(env: NodeJS.ProcessEnv, logger: Pick<Logger, 'log' | 'warn'> = new Logger('Settings')): void {
  try {
    const found = reviewSettings(env);
    for (const { name, problem } of found) logger.warn(`SETTING_CHECK ${name}: ${problem}`);
    logger.log(settingsSummary(env, found));
  } catch { logger.warn('SETTING_CHECK_FAILED'); }
}

/** Provides the validated AppConfig to every module via @Inject(APP_CONFIG). */
@Global()
@Module({
  providers: [{ provide: APP_CONFIG, useFactory: () => {
    const config = loadAppConfig();
    if (config.deployed && !config.realProduction) new Logger('SecurityConfig').warn('REAL_PRODUCTION is off: pilot security policy; enable it with verified database TLS before real families');
    logSettings(process.env);
    return config;
  } }],
  exports: [APP_CONFIG],
})
export class AppConfigModule {}
