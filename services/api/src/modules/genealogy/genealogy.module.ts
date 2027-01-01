import { randomInt } from 'crypto';
import { Module } from '@nestjs/common';
import { ProfileModule } from '../profile/profile.module';
import { FamiliesModule } from '../families/families.module';
import { GenealogyController } from './genealogy.controller';
import { GenealogyService, GENEALOGY_TEST_FIXTURE_MODE } from './genealogy.service';
import { FamilyCodesController } from './family-codes.controller';
import { FamilyCodesService } from './family-codes.service';
import { GuardiansController } from './guardians.controller';
import { GuardianService } from './guardian.service';
import { SearchService } from './search.service';
import { DuplicateService } from './duplicate.service';
import { MemberDuplicateReportService } from './member-duplicate-report.service';
import { FamilySuggestionsService } from './family-suggestions.service';
import { FamilySuggestionsIpThrottleGuard } from './family-suggestions-throttle.guard';
import { LinkRequestsController } from './link-requests.controller';
import { LINK_SAMPLE_RNG, LinkExpiryPollerService, LinkService } from './link.service';
import { LinkSamplesController } from './link-samples.controller';
import { LinkSampleEscalationPollerService, LinkSampleReviewService } from './link-sample-review.service';
import { PrivacyEngineService } from './privacy/privacy-engine.service';
import { KinshipReadPort, LiveKinshipReadService } from './privacy/kinship-read';
import { KinshipPathService } from './kinship-path.service';
import { PersonPhotoService } from './person-photo.service';
import { MemorialController } from './memorial.controller';
import { MemorialService } from './memorial.service';
import { MarriagesController } from './marriages.controller';
import { MarriagesService } from './marriages.service';
import { GotraCheckController } from './gotra-check.controller';
import { GotraCheckService } from './gotra-check.service';
import { NotJoinedController, NotJoinedService } from './not-joined';
import { MissingDetailsController, MissingDetailsService } from './missing-details';
import { FamilyCirclesService } from './privacy/family-circles.service';

@Module({
  imports: [ProfileModule, FamiliesModule],
  controllers: [GenealogyController, GuardiansController, LinkRequestsController, LinkSamplesController, MemorialController, FamilyCodesController, MarriagesController, GotraCheckController, NotJoinedController, MissingDetailsController],
  providers: [
    GenealogyService,
    MemorialService,
    MarriagesService, GotraCheckService, NotJoinedService, MissingDetailsService,
    FamilyCodesService,
    GuardianService,
    SearchService,
    DuplicateService,
    MemberDuplicateReportService,
    FamilySuggestionsService,
    FamilySuggestionsIpThrottleGuard,
    LinkService,
    LinkExpiryPollerService,
    LinkSampleReviewService,
    LinkSampleEscalationPollerService,
    PrivacyEngineService,
    LiveKinshipReadService,
    { provide: KinshipReadPort, useExisting: LiveKinshipReadService },
    FamilyCirclesService,
    KinshipPathService,
    PersonPhotoService,
    {
      provide: GENEALOGY_TEST_FIXTURE_MODE,
      useValue: false,
    },
    {
      provide: LINK_SAMPLE_RNG,
      useValue: () => randomInt(0, 1_000_000) / 1_000_000,
    },
  ],
  exports: [
    GenealogyService,
    SearchService,
    DuplicateService,
    FamilySuggestionsService,
    LinkService,
    LinkExpiryPollerService,
    LinkSampleReviewService,
    LinkSampleEscalationPollerService,
    PrivacyEngineService,
    KinshipReadPort,
    FamilyCirclesService,
    PersonPhotoService,
  ],
})
export class GenealogyModule {}
