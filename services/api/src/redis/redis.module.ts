import { Module, Global } from '@nestjs/common';
import { RedisService } from './redis.service';

@Global()
@Module({
  providers: [RedisService],
  exports: [RedisService],
})
export class RedisModule {}

export { RedisService } from './redis.service';
export { GuessThrottlerStorage } from './guess-throttler.storage';
