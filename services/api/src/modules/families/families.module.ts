import { Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { AuthModule } from '../auth/auth.module';
import { FamiliesController } from './families.controller';
import { FamilyConnectionsController } from './connections.controller';
import { FamilyConnectionsService } from './connections.service';
import { FamiliesService } from './families.service';

@Module({
  imports: [DatabaseModule, AuthModule],
  controllers: [FamiliesController, FamilyConnectionsController],
  providers: [FamiliesService, FamilyConnectionsService],
})
export class FamiliesModule {}
