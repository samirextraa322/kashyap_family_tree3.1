import { GenealogyModule } from '../genealogy/genealogy.module';
import { MemberDisputesService } from './member-disputes.service';
import { MemberDisputesController } from './member-disputes.controller';
import { Module } from '@nestjs/common';
import { ClaimsController } from './claims.controller';
import { ClaimsService } from './claims.service';
import { PersonInvitationsService } from './person-invitations.service';
import { PersonInvitationsController } from './person-invitations.controller';
import { ProfileModule } from '../profile/profile.module';
import { AdminRelativeInvitationsController, RelativeInvitationsController } from './relative-invitations.controller';
import { RelativeInvitationsService } from './relative-invitations.service';
import { QrJoinController, QrJoinMemberController } from './qr-join.controller';
import { QrJoinService } from './qr-join.service';
import { QrJoinedService } from './qr-joined.service';
import { ClaimReviewQueueService } from './claim-review-queue.service';
import { AloneDecisionsService } from './alone-decisions.service';

@Module({
  imports: [GenealogyModule, ProfileModule],
  controllers: [ClaimsController, MemberDisputesController, PersonInvitationsController, RelativeInvitationsController, AdminRelativeInvitationsController, QrJoinController, QrJoinMemberController],
  providers: [ClaimsService, MemberDisputesService, PersonInvitationsService, RelativeInvitationsService, QrJoinService, QrJoinedService, ClaimReviewQueueService, AloneDecisionsService],
  exports: [ClaimsService],
})
export class ClaimsModule {}
