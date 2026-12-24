import { CulturalContentService } from './cultural-content.service';
import { CulturalContentController } from './cultural-content.controller';
import { Module } from '@nestjs/common';
import { CulturalPicturesService } from './cultural-pictures.service';
import { CulturalQuestionsService } from './cultural-questions.service';
import { ProfileModule } from '../profile/profile.module';
import { DatabaseModule } from '../../database/database.module';
import { CulturalRulesService } from './cultural-rules.service';
import { CulturalRulesController } from './cultural-rules.controller';

@Module({
  imports: [DatabaseModule, ProfileModule],
  controllers: [CulturalRulesController,CulturalContentController],
  providers: [CulturalRulesService,CulturalContentService,CulturalPicturesService,CulturalQuestionsService],
  exports: [CulturalRulesService],
})
export class CulturalRulesModule {}
