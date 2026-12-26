import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { CurrentUser, AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { Controller, Post, Get, Body, Query, Param, Header, UseGuards } from '@nestjs/common';
import { ApiTags, ApiOperation } from '@nestjs/swagger';
import { CulturalRulesService } from './cultural-rules.service';
import { GenealogyService, viewerOf } from '../genealogy';
import { KinshipLookupDto, KinshipResultDto, DomainRuleSetDto, ProposeRuleDto, ReviewRuleDto, ApproveRuleDto } from '@kashyap/contracts';

@ApiTags('Cultural & Kinship Rules')
@Controller('cultural')
@UseGuards(JwtAuthGuard)
export class CulturalRulesController {
  constructor(
    private readonly culturalRulesService: CulturalRulesService,
    private readonly genealogy: GenealogyService,
  ) {}

  /**
   * The ids of two people whose pages the caller may open, by the same rule as those pages. A hidden
   * person, one known by name only and an unknown id all answer with the same 404.
   */
  private async openPeople(user: AuthenticatedUser, first: string, second: string): Promise<[string, string]> {
    const viewer = (await this.genealogy.withCircles(viewerOf(user)))!;
    const a = await this.genealogy.getOpenPerson(first, viewer);
    const b = await this.genealogy.getOpenPerson(second, viewer);
    return [a.id, b.id];
  }

  @Post('rule-proposals')
  @Header('Cache-Control', 'private, no-store')
  async propose(@CurrentUser() actor: AuthenticatedUser, @Body() dto: ProposeRuleDto) {
    return this.culturalRulesService.proposeRule(dto, actor);
  }

  @Get('rule-proposals')
  @Header('Cache-Control', 'private, no-store')
  async proposals(@CurrentUser() actor: AuthenticatedUser, @Query('before') before?: string) {
    return this.culturalRulesService.listProposals(actor, before);
  }

  @Get('rule-proposals/:id')
  @Header('Cache-Control', 'private, no-store')
  async proposal(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.culturalRulesService.getProposal(id, actor);
  }

  @Get('rule-proposals/:id/history')
  @Header('Cache-Control', 'private, no-store')
  async history(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.culturalRulesService.proposalHistory(id, actor);
  }

  @Post('rule-proposals/review')
  @Header('Cache-Control', 'private, no-store')
  async review(@CurrentUser() actor: AuthenticatedUser, @Body() dto: ReviewRuleDto) {
    return this.culturalRulesService.reviewRule(dto, actor);
  }

  @Post('rule-proposals/decide')
  @Header('Cache-Control', 'private, no-store')
  async decide(@CurrentUser() actor: AuthenticatedUser, @Body() dto: ApproveRuleDto) {
    return this.culturalRulesService.approveRule(dto, actor);
  }

  @Post('kinship/lookup')
  @ApiOperation({ summary: 'Calculate Nata/Saino relationship term between two persons' })
  async calculateKinship(@CurrentUser() user: AuthenticatedUser, @Body() dto: KinshipLookupDto): Promise<KinshipResultDto> {
    const [fromPersonId, toPersonId] = await this.openPeople(user, dto?.fromPersonId, dto?.toPersonId);
    return this.culturalRulesService.calculateKinship({ fromPersonId, toPersonId });
  }

  @Get('marriage/eligibility')
  @ApiOperation({ summary: 'Check same-Gotra marriage eligibility guidance (HG-002)' })
  async checkMarriageEligibility(
    @Query('gotra1') gotra1: string | undefined,
    @Query('gotra2') gotra2: string | undefined,
  ) {
    return this.culturalRulesService.checkMarriageEligibility(gotra1, gotra2);
  }

  @Post('jutho/calculate')
  @ApiOperation({ summary: 'Calculate Jutho ritual impurity days (HG-003)' })
  async calculateJutho(@CurrentUser() user: AuthenticatedUser, @Body() dto: { deceasedPersonId: string; observerPersonId: string }) {
    const [deceasedPersonId, observerPersonId] = await this.openPeople(user, dto?.deceasedPersonId, dto?.observerPersonId);
    return this.culturalRulesService.calculateJutho({ deceasedPersonId, observerPersonId });
  }

  @Post('tithi/calculate')
  @ApiOperation({ summary: 'Calculate Tithi and Shraddha date (HG-004)' })
  async calculateTithi(@Body() dto: { yearBs: number; monthBs: number; tithiNumber: number; paksha: string }) {
    return this.culturalRulesService.calculateTithi(dto);
  }

  @Get('rulesets')
  @ApiOperation({ summary: 'List all domain rulesets with status and authority signatures' })
  async listRuleSets(): Promise<DomainRuleSetDto[]> {
    return this.culturalRulesService.listRuleSets();
  }

  @Get('articles')
  @ApiOperation({ summary: 'List published cultural articles (HG-005)' })
  async listArticles(@CurrentUser() user: AuthenticatedUser) {
    return this.culturalRulesService.listPublishedArticles(user.id);
  }
}
