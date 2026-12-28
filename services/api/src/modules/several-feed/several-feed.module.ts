import { Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { AuthModule } from '../auth/auth.module';
import { SeveralFeedController, SeveralFeedSwitch } from './several-feed.controller';
import { SeveralFeedService } from './several-feed.service';
@Module({imports:[DatabaseModule,AuthModule],controllers:[SeveralFeedController],providers:[SeveralFeedService,SeveralFeedSwitch]})
export class SeveralFeedModule {}
