import { Module, Global } from '@nestjs/common';
import { RedisService } from './redis.service';
import { AccountRateLimiterService } from './account-rate-limiter.service';

@Global()
@Module({
  providers: [RedisService, AccountRateLimiterService],
  exports: [RedisService, AccountRateLimiterService],
})
export class RedisModule {}

export { RedisService } from './redis.service';
export { GuessThrottlerStorage } from './guess-throttler.storage';
export {
  AccountRateLimiterService,
  AccountRateLimitException,
  AccountRateLimitBucket,
  SocketLease,
} from './account-rate-limiter.service';
