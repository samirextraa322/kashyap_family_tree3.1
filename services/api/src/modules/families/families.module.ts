import { FamilyPictureController } from './family-picture.controller';
import { ProfileModule } from '../profile/profile.module';
import { Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { AuthModule } from '../auth/auth.module';
import { FamilyBranchesController } from './branches.controller';
import { FamilyBranchesService } from './branches.service';
import { FamiliesController } from './families.controller';
import { FamilyConnectionsController } from './connections.controller';
import { FamilyConnectionsService } from './connections.service';
import { FamiliesService } from './families.service';

@Module({
  imports: [DatabaseModule, AuthModule, ProfileModule],
  controllers: [FamilyPictureController, FamiliesController, FamilyConnectionsController, FamilyBranchesController],
  providers: [FamiliesService, FamilyConnectionsService, FamilyBranchesService],
  exports: [FamilyBranchesService],
})
export class FamiliesModule {}
