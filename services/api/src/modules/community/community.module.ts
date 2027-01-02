import { OpenReportsController } from './open-reports.controller';
import { OpenReportsService } from './open-reports.service';
import { CommunityReelWorkerService } from './community-reel-worker.service';
import { ReelTranscoderService } from './reel-transcoder.service';
import { ProfileModule } from '../profile/profile.module';
import { CommunityMediaService } from './community-media.service';
import { CommunityReelService } from './community-reel.service';
import { GenealogyModule } from '../genealogy/genealogy.module';
import { Module } from '@nestjs/common';
import { CommunityService } from './community.service';
import { CommunityAnswersService } from './community-answers.service';
import { CommunityController } from './community.controller';

@Module({
  imports:[ProfileModule,GenealogyModule],
  controllers: [CommunityController,OpenReportsController],
  providers: [OpenReportsService,CommunityService,CommunityAnswersService,CommunityMediaService,CommunityReelService,ReelTranscoderService,CommunityReelWorkerService],
  exports: [CommunityService,CommunityReelWorkerService,ReelTranscoderService],
})
export class CommunityModule {}

export { postAnswerRowsSql } from './community-notice-eligibility';
export { communityFeedWhereSql } from './community-feed-sql';
