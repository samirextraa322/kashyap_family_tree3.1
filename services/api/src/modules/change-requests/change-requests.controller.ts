import { BranchReviewerGuard } from '../auth';
import {
  Controller,
  Post,
  Get,
  Header,
  NotFoundException,
  StreamableFile,
  Body,
  Param,
  Query,
  UseGuards,
} from '@nestjs/common';
import {
  SubmitChangeRequestDto,
  ChangeRequestDetailDto,
  ReviewChangeRequestDto,
  ResubmitChangeRequestDto,
  ChangeRequestStatus,
  ConfirmAdditionsResultDto,
  FamilyApprovalResultDto,
  FamilySendingResultDto,
  MyWaitingAdditionDto,
  Role,
} from '@kashyap/contracts';
import { ChangeRequestsService } from './change-requests.service';
import { FamilyAddService } from './family-add.service';
import { WaitingAdditionsService } from './waiting-additions.service';
import { FamilySendingService } from './family-sending.service';
import { ChangeReviewQueueService } from './change-review-queue.service';
import { CurrentUser, AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { Roles } from '../auth/decorators/roles.decorator';
import { MediaStorageService } from '../../media/media-storage.service';

@Controller('change-requests')
// An admin of a private branch passes the role check too; what they may decide is the service's to say.
@UseGuards(JwtAuthGuard, BranchReviewerGuard)
export class ChangeRequestsController {
  constructor(
    private readonly changeRequestsService: ChangeRequestsService,
    private readonly storage: MediaStorageService,
    private readonly familyAdd: FamilyAddService,
    private readonly waiting: WaitingAdditionsService,
    private readonly sending: FamilySendingService,
    private readonly reviewQueue: ChangeReviewQueueService,
  ) {}

  @Post()
  async submitRequest(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: SubmitChangeRequestDto,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.submitRequest(user.id, dto);
  }

  @Get()
  async listRequests(
    @CurrentUser() user: AuthenticatedUser,
    @Query('status') status?: ChangeRequestStatus,
    @Query('branchId') branchId?: string,
  ): Promise<ChangeRequestDetailDto[]> {
    return this.changeRequestsService.listRequests(user, { status, branchId });
  }

  /** A family owner's or admin's own list of requests waiting for an admin, for the app. */
  @Get('to-decide')
  @Header('Cache-Control', 'private, no-store')
  async toDecide(@CurrentUser() user: AuthenticatedUser, @Query('familyId') familyId?: unknown) {
    return this.reviewQueue.toDecide(user, familyId);
  }

  @Get('to-confirm')
  @Header('Cache-Control', 'private, no-store')
  async toConfirm(@CurrentUser() user: AuthenticatedUser) {
    return this.familyAdd.toConfirm(user.id);
  }

  /** The caller's own additions that are not in the tree yet. */
  @Get('my-waiting')
  @Header('Cache-Control', 'private, no-store')
  async myWaiting(@CurrentUser() user: AuthenticatedUser): Promise<MyWaitingAdditionDto[]> {
    return this.waiting.mine(user.id);
  }

  @Post('confirm-many')
  @Header('Cache-Control', 'private, no-store')
  async confirmMany(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown): Promise<ConfirmAdditionsResultDto> {
    return this.waiting.confirmMany(user.id, body);
  }

  /** "Add my close family": up to twelve additions in one sending, each checked like a single one. */
  @Post('family-sending')
  @Header('Cache-Control', 'private, no-store')
  async familySending(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown): Promise<FamilySendingResultDto> {
    return this.sending.send(user.id, body);
  }

  @Post('family-sending/approve')
  @Roles(Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER, Role.SUPER_ADMIN)
  async approveFamily(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown): Promise<FamilyApprovalResultDto> {
    return this.sending.approveAll(user, body);
  }

  @Post('my-birth-date')
  @Header('Cache-Control', 'private, no-store')
  async addMyBirthDate(@CurrentUser() user: AuthenticatedUser, @Body() body: Record<string, unknown>) {
    return this.familyAdd.addMyBirthDate(user.id, body);
  }

  @Post('my-gender')
  @Header('Cache-Control', 'private, no-store')
  async addMyGender(@CurrentUser() user: AuthenticatedUser, @Body() body: Record<string, unknown>) {
    return this.familyAdd.addMyGender(user.id, body);
  }

  @Post(':id/confirm')
  async confirm(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.familyAdd.confirm(id, user.id);
  }

  @Post(':id/ask-relatives')
  async askRelatives(
    @Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body?: Record<string, unknown>,
  ) {
    return this.familyAdd.askRelativesAbout(id, user.id, body);
  }

  @Post(':id/object')
  async object(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.familyAdd.object(id, user.id);
  }

  @Get(':id')
  @Header('Cache-Control', 'private, no-store')
  async getRequest(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.getRequestById(id, user);
  }

  @Get(':id/evidence')
  @Header('Cache-Control', 'private, no-store')
  @Roles(Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER, Role.SUPER_ADMIN)
  async listEvidence(@Param('id') id: string, @CurrentUser() actor: AuthenticatedUser) {
    const assets = await this.changeRequestsService.reviewEvidence(id, actor);
    return assets.map(asset => ({ id: asset.id, mimeType: asset.mime_type }));
  }

  @Get(':id/evidence/:assetId')
  @Header('Cache-Control', 'private, no-store')
  @Header('X-Content-Type-Options', 'nosniff')
  @Roles(Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER, Role.SUPER_ADMIN)
  async downloadEvidence(
    @Param('id') id: string,
    @Param('assetId') assetId: string,
    @CurrentUser() actor: AuthenticatedUser,
  ) {
    const [asset] = await this.changeRequestsService.reviewEvidence(id, actor, assetId);
    if (!asset) throw new NotFoundException('Request evidence is unavailable');
    return new StreamableFile(await this.storage.read(asset), {
      type: asset.mime_type,
      disposition: 'attachment',
    });
  }

  @Post(':id/correction-request')
  @Roles(Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER, Role.SUPER_ADMIN)
  async requestCorrection(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body('notes') notes: string,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.requestCorrection(id, user, notes);
  }

  @Post(':id/resubmit')
  async resubmit(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: ResubmitChangeRequestDto,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.resubmit(id, user.id, dto);
  }

  @Post(':id/withdraw')
  async withdraw(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.withdraw(id, user.id);
  }

  @Post(':id/escalate')
  @Roles(Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER, Role.SUPER_ADMIN)
  async escalate(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body('notes') notes: string,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.escalate(id, user, notes);
  }

  @Post(':id/review')
  @Roles(Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER, Role.SUPER_ADMIN)
  async reviewRequest(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: ReviewChangeRequestDto,
  ): Promise<ChangeRequestDetailDto> {
    return this.changeRequestsService.reviewRequest(id, user, dto);
  }
}
