import { Injectable, Logger, Optional } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';
import { PersonRepository } from '../../database/repositories/person.repository';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';
import { PersonPhotoService } from './person-photo.service';
import { familyInviterPersonId } from './family-inviter';
import { FAMILY_SUGGESTIONS_MAX_DISTANCE } from './family-suggestions.service';
import { KinshipReadPort } from './privacy/kinship-read';
import { FamilyCirclesService } from './privacy/family-circles.service';
import { normalizeSearchQuery } from './search-normalization';
import { PersonSearchQueryDto, PersonSearchResponseDto } from '@kashyap/contracts';

@Injectable()
export class SearchService {
  private readonly logger = new Logger(SearchService.name);

  constructor(
    private readonly personRepo: PersonRepository,
    private readonly privacyEngine: PrivacyEngineService,
    @Optional() private readonly personPhotos?: PersonPhotoService,
    @Optional() private readonly db?: DatabaseService,
    @Optional() private readonly kinship?: KinshipReadPort,
    @Optional() private readonly familyCircles?: FamilyCirclesService,
  ) {}

  async searchPersons(filter: PersonSearchQueryDto, viewer?: ViewerContext): Promise<PersonSearchResponseDto> {
    if (this.familyCircles) viewer = await this.familyCircles.withCircles(viewer);
    const result = await this.personRepo.searchPersons(filter, viewer, await this.familyScope(filter, viewer));
    const familyOnly = new Set(result.familyOnlyIds);

    // Apply explicit search projection with privacy masking
    const projectedItems = result.items.map((item) => {
      const shown = this.privacyEngine.filterSearchItem(item, viewer);
      // Seen only because a relative invited the account: no birth or death year.
      if (familyOnly.has(item.id)) {
        delete shown.birthYearBs;
        delete shown.deathYearBs;
        shown.askOnly = true;
      }
      return shown;
    });
    await this.personPhotos?.addPhotoVersions(projectedItems, viewer);

    return {
      items: projectedItems,
      total: result.total,
      page: result.page,
      limit: result.limit,
      hasMore: (result.page - 1) * result.limit + projectedItems.length < result.total,
    };
  }

  /**
   * The inviter's family (6 hops), for a signed-in account that is not yet in the tree or a member who used a
   * relative's family code, and only when it searches for a name of at least two letters, so the family
   * cannot simply be listed.
   */
  private async familyScope(filter: PersonSearchQueryDto, viewer?: ViewerContext): Promise<string[] | undefined> {
    if (!this.db || !this.kinship || !viewer?.userId || !filter.query) return undefined;
    // A home-village filter could probe a value the result itself hides.
    if (filter.moolGhar) return undefined;
    if ([...normalizeSearchQuery(filter.query).replace(/[%_\\\s]/g, '')].length < 2) return undefined;
    const inviter = await familyInviterPersonId(this.db, viewer.userId, { codeWhenLinked: true });
    if (!inviter) return undefined;
    return [...(await this.kinship.distancesFrom(inviter, FAMILY_SUGGESTIONS_MAX_DISTANCE)).keys()];
  }
}
