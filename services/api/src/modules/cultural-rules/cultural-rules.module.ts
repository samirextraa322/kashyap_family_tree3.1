import { CulturalContentService } from './cultural-content.service';
import { CulturalContentController } from './cultural-content.controller';
import { Module } from '@nestjs/common';
import { CulturalPicturesService } from './cultural-pictures.service';
import { CulturalQuestionsService } from './cultural-questions.service';
import { OurRootsController } from './our-roots.controller';
import { OurRootsService } from './our-roots.service';
import { GenealogyModule } from '../genealogy/genealogy.module';
import { ProfileModule } from '../profile/profile.module';
import { DatabaseModule } from '../../database/database.module';
import { CulturalRulesService } from './cultural-rules.service';
import { CulturalRulesController } from './cultural-rules.controller';

@Module({
  imports: [DatabaseModule, ProfileModule, GenealogyModule],
  controllers: [CulturalRulesController,CulturalContentController,OurRootsController],
  providers: [CulturalRulesService,CulturalContentService,CulturalPicturesService,CulturalQuestionsService,OurRootsService],
  exports: [CulturalRulesService],
})
export class CulturalRulesModule {}
