import { placeVersionSql } from '../../common/family/place-summary';
import { DatabaseService } from '../../database/database.service';
import { envOn } from '../../platform/config/env-read';
import { severalFamiliesEnabled } from '../../platform/config/app-config';
import { Controller, Get, Inject, Optional, Req, Res, UseGuards } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { Request, Response } from 'express';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { ApplicationSettingsService } from '../application-settings';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { CapabilityCohortService } from './capability-cohort.service';
import { AuthenticatedUser } from '../auth';
import { capabilities, capabilitiesEtag, ifNoneMatchSatisfied } from './capabilities';

@ApiTags('Capabilities')
@Controller('capabilities')
@UseGuards(JwtAuthGuard)
export class CapabilitiesController {
  constructor(
    @Inject(APP_CONFIG) private readonly config: AppConfig,
    @Optional() private readonly settings?: ApplicationSettingsService,
    @Optional() private readonly cohorts?: CapabilityCohortService,
    @Optional() private readonly db?: DatabaseService,
  ) {}

  @Get()
  @ApiOperation({ summary: 'Feature capabilities, minimum app version and calendar dataset version' })
  async get(@Req() req: Request, @Res() res: Response): Promise<void> {

    // The ETag hashes the resolved payload, so it changes exactly when this user's effective result changes
    // (membership or rollout edits that matter) and carries no cohort names or other users.
    const user = (req as Request & { user?: AuthenticatedUser }).user;
    const [bsApproved, reels] = await Promise.all([
      this.settings ? this.settings.bsConversionApproved() : false,
      this.cohorts && user ? this.cohorts.communityReelsFor(user.id) : true,
    ]);
    const base = capabilities(process.env, this.config.minAppVersion, bsApproved, reels, this.config.publicHelpEmail ?? null);
    const places = severalFamiliesEnabled(this.config) && user && this.db
      ? (await this.db.query<{familyId:string;placeVersion:string}>(`SELECT f.id AS "familyId",${placeVersionSql()} AS "placeVersion"
          FROM families f JOIN family_memberships m ON m.family_id=f.id
          WHERE m.account_id=$1 AND m.status='ACTIVE' AND f.status='ACTIVE' ORDER BY f.id`,[user.id])).rows : undefined;
    const payload = severalFamiliesEnabled(this.config) ? {...base, severalFamilies: true, ...(envOn('FAMILY_COMMON_ANCESTOR_ENABLED') ? {familyCommonAncestor: true} : {}), ...(places ? {places} : {})} : base;
    const etag = capabilitiesEtag(payload);
    res.setHeader('ETag', etag);
    res.setHeader('Cache-Control', 'private, no-cache');
    if (ifNoneMatchSatisfied(req.headers['if-none-match'], etag)) {
      res.status(304).end();
      return;
    }
    res.status(200).json(payload);
  }
}
