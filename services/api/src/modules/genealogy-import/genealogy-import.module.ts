import { Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { GenealogyImportController } from './genealogy-import.controller';
import { GenealogyImportService } from './genealogy-import.service';
import { GenealogyImportPromotionService } from './import-promotion.service';

@Module({
  imports: [DatabaseModule],
  providers: [GenealogyImportService, GenealogyImportPromotionService],
  controllers: [GenealogyImportController],
})
export class GenealogyImportModule {}
