import { MiddlewareConsumer, Module, NestModule, RequestMethod } from '@nestjs/common';
import * as express from 'express';
import { DatabaseModule } from '../../database/database.module';
import { GenealogyImportController } from './genealogy-import.controller';
import { GenealogyImportService } from './genealogy-import.service';
import { GenealogyImportPromotionService } from './import-promotion.service';

@Module({
  imports: [DatabaseModule],
  providers: [GenealogyImportService, GenealogyImportPromotionService],
  controllers: [GenealogyImportController],
})
export class GenealogyImportModule implements NestModule {
  configure(consumer: MiddlewareConsumer): void {
    // Allow up to 8 MiB JSON payloads on the staging route only (supports 2,000-row single batches).
    consumer.apply(express.json({ limit: '8mb' })).forRoutes({
      path: 'admin/genealogy-imports',
      method: RequestMethod.POST,
    });
  }
}
