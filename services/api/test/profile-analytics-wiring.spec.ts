// Match the production AppModule import graph, including families -> profile.
import { AppModule } from '../src/app.module';
import { Test } from '@nestjs/testing';
import { AnalyticsService } from '../src/modules/analytics';
import { ProfileService } from '../src/modules/profile';

describe('A-14 / F-2 profile analytics dependency', () => {
  it('injects the real analytics provider for recording and transactional opt-out deletion', async () => {
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    try {
      const profile = module.get(ProfileService);
      const injected = Reflect.get(profile, 'analytics') as AnalyticsService | undefined;
      expect(injected).toBe(module.get(AnalyticsService));
      expect(injected?.record).toBeInstanceOf(Function);
      expect(injected?.deleteAccountEvents).toBeInstanceOf(Function);
    } finally {
      await module.close();
    }
  });
});
