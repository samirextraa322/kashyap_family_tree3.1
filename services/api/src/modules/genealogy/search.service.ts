import { Injectable, Logger, Optional } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';
import { PersonRepository } from '../../database/repositories/person.repository';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';
import { PersonPhotoService } from './person-photo.service';
import { familyInviterPersonId } from './family-inviter';
import { FAMILY_SUGGESTIONS_MAX_DISTANCE } from './family-suggestions.service';
import { KinshipReadPort } from './privacy/kinship-read';
import { FamilyCirclesService } from './privacy/family-circles.service';
import { connectedCards } from './connected-view';
import { normalizeSearchQuery } from './search-normalization';
import { PersonSearchItemDto, PersonSearchQueryDto, PersonSearchResponseDto } from '@kashyap/contracts';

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
    const across = await this.acrossFamilies(filter, viewer);
    const result = await this.personRepo.searchPersons(filter, viewer, await this.familyScope(filter, viewer), [...across.keys()]);
    const familyOnly = new Set(result.familyOnlyIds);

    // Apply explicit search projection with privacy masking
    const projectedItems: PersonSearchItemDto[] = result.items.map((item) => {
      const card = across.get(item.id)?.card;
      if (card) {
        return {
          id: card.id, primaryNameNepali: card.primaryNameNepali, primaryNameEnglish: card.primaryNameEnglish,
          gender: card.gender, livingStatus: card.livingStatus, generation: card.generation, branchId: '', branchName: '',
          birthYearBs: card.birthYearBs, isClaimed: false, similarityScore: item.similarityScore, version: 0,
          fromConnectedFamily: true,
        };
      }
      const shown = this.privacyEngine.filterSearchItem(item, viewer);
      // Seen only because a relative invited the account: no birth or death year.
      if (familyOnly.has(item.id)) {
        delete shown.birthYearBs;
        delete shown.deathYearBs;
        shown.askOnly = true;
      }
      return shown;
    });
    // The screen chooses a language locally; count each possible displayed name on this page.
    if (viewer?.userId && viewer.isVerifiedMember) {
      const names = (item: PersonSearchItemDto) => [
        item.primaryNameNepali?.trim() || item.primaryNameEnglish?.trim(),
        item.primaryNameEnglish?.trim() || item.primaryNameNepali?.trim(),
      ];
      const counts = [new Map<string, number>(), new Map<string, number>()];
      for (const item of projectedItems) names(item).forEach((name, i) => {
        if (name) counts[i].set(name, (counts[i].get(name) ?? 0) + 1);
      });
      const repeated = projectedItems.filter(item => !item.nameOnly && !item.askOnly && !across.has(item.id) &&
        names(item).some((name, i) => name && (counts[i].get(name) ?? 0) > 1));
      if (repeated.length) {
        const parents = await this.personRepo.searchParents(repeated.map(item => item.id), viewer,
          result.hiddenIds ?? []);
        for (const item of repeated) {
          const parent = parents.find(row => row.child_id === item.id);
          if (parent) item.childOf = { nameNepali: parent.nameNepali, nameEnglish: parent.nameEnglish };
        }
      }
    }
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
   * People of connected families are found by a name of at least two letters and by nothing else: any other
   * filter would probe what their card does not show.
   */
  private async acrossFamilies(filter: PersonSearchQueryDto, viewer?: ViewerContext) {
    const otherFilters = filter.branchId || filter.livingStatus || filter.gender || filter.moolGhar ||
      (filter.generation !== undefined && filter.generation !== null) || filter.includeArchived;
    if (!this.db || otherFilters || !filter.query || [...normalizeSearchQuery(filter.query).replace(/[%_\\\s]/g, '')].length < 2) {
      return new Map<string, never>() as Awaited<ReturnType<typeof connectedCards>>;
    }
    return connectedCards(this.db, viewer?.userId);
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
