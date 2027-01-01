import { Global, Logger, Module } from '@nestjs/common';
import { APP_CONFIG, loadAppConfig } from './app-config';

/** Provides the validated AppConfig to every module via @Inject(APP_CONFIG). */
@Global()
@Module({
  providers: [{ provide: APP_CONFIG, useFactory: () => {
    const config = loadAppConfig();
    if (config.deployed && !config.realProduction) new Logger('SecurityConfig').warn('REAL_PRODUCTION is off: pilot security policy; enable it with verified database TLS before real families');
    return config;
  } }],
  exports: [APP_CONFIG],
})
export class AppConfigModule {}
