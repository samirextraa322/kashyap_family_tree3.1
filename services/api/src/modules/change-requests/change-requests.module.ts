import { Module, forwardRef } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { GenealogyModule } from '../genealogy/genealogy.module';
import { ChangeRequestsService } from './change-requests.service';
import { ChangeRequestsController } from './change-requests.controller';
import { DiffService } from './diff.service';
import { FamilyAddService } from './family-add.service';
import { WaitingAdditionsService } from './waiting-additions.service';
import { FamilySendingService } from './family-sending.service';
import { ChangeReviewQueueService } from './change-review-queue.service';
import { MediaStorageModule } from '../../media/media-storage.module';

@Module({
  imports: [DatabaseModule, MediaStorageModule, forwardRef(() => GenealogyModule)],
  controllers: [ChangeRequestsController],
  providers: [ChangeRequestsService, DiffService, FamilyAddService, WaitingAdditionsService, FamilySendingService, ChangeReviewQueueService],
  exports: [ChangeRequestsService, DiffService, FamilyAddService],
})
export class ChangeRequestsModule {}
