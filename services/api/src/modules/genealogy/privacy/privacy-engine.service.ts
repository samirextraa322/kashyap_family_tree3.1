import { Injectable } from '@nestjs/common';
import {
  Role,
  PrivacyVisibility,
  PersonDetailDto,
  PersonSummaryDto,
  PersonSearchItemDto,
  LivingStatus,
  Gender,
  DuplicateDetectionSignals,
} from '@kashyap/contracts';
import {
  getCurrentBsDate as getCalBsDate,
  NPT_OFFSET_MS,
  isValidBsDate,
  isSupportedBsYear,
  BsDate,
} from '@kashyap/localization';
import { isLivingMinor, type MinorFacts } from '../../../common/privacy/known-minor';
import type { FamilyCircle, FamilyCircles } from './family-circles';

export interface RoleAssignment {
  role: Role;
  branchId?: string | null;
}

export interface ViewerContext {
  userId?: string;
  personId?: string;
  roles: Role[];
  roleAssignments?: RoleAssignment[];
  branchId?: string;
  branchIds?: string[];
  isVerifiedMember?: boolean;
  /**
   * TREE-CIRCLES: who this viewer sees through the family, filled per request by FamilyCirclesService.
   * Absent means nobody but themself and what is PUBLIC (fail closed).
   */
  circles?: FamilyCircles;
}

/** Exact age in whole years on today's date in Nepal, or null when the AD date is missing or invalid. */
function exactAdAge(raw: string | Date | null | undefined, now: Date): number | null {
  let y: number, m: number, d: number;
  if (raw instanceof Date) {
    if (isNaN(raw.getTime())) return null;
    y = raw.getFullYear(); m = raw.getMonth() + 1; d = raw.getDate();
  } else if (typeof raw === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(raw.trim())) {
    [y, m, d] = raw.trim().split('-').map(Number);
    const check = new Date(Date.UTC(y, m - 1, d));
    if (check.getUTCFullYear() !== y || check.getUTCMonth() !== m - 1 || check.getUTCDate() !== d) return null;
  } else {
    return null;
  }
  const today = new Date(now.getTime() + NPT_OFFSET_MS);
  const ty = today.getUTCFullYear(), tm = today.getUTCMonth() + 1, td = today.getUTCDate();
  if (y > ty || (y === ty && (m > tm || (m === tm && d > td)))) return null; // future DOB: not trusted
  let age = ty - y;
  if (tm < m || (tm === m && td < d)) age--;
  return age;
}

@Injectable()
export class PrivacyEngineService {
  /**
   * Computes the current Bikram Sambat (BS) date based on Nepal Standard Time (UTC+5:45).
   * Returns null if out of supported range (BS 2000..2090), preventing false approximations.
   */
  public getCurrentBsDate(now: Date = new Date()): BsDate | null {
    return getCalBsDate(now);
  }

  public getCurrentBsYear(now: Date = new Date()): number | null {
    const bs = this.getCurrentBsDate(now);
    return bs ? bs.year : null;
  }

  /** The circle in which the viewer sees this person, after the person's own choice. */
  public circleOf(viewer: ViewerContext | undefined, personId: string | undefined): FamilyCircle | undefined {
    if (!viewer?.personId || !personId) return undefined;
    return viewer.personId === personId ? 'CLOSE' : viewer.circles?.seen.get(personId);
  }

  /** Close family or relatives: whom a detail kept to "relatives" (or the older "verified community") is shown to. */
  public isNearRelative(viewer: ViewerContext | undefined, personId: string | undefined): boolean {
    const circle = this.circleOf(viewer, personId);
    return circle === 'CLOSE' || circle === 'RELATIVES';
  }

  /** Parents, children and current spouse: whom a detail kept to "immediate family" is shown to. */
  public isImmediateFamily(viewer: ViewerContext | undefined, personId: string | undefined): boolean {
    return Boolean(viewer?.personId && personId && (viewer.personId === personId || viewer.circles?.immediate.has(personId)));
  }

  /** Someone further along the family line: only their name and generation may leave the server. */
  public isNameOnly(viewer: ViewerContext | undefined, personId: string, branchId?: string): boolean {
    return this.circleOf(viewer, personId) === 'LINE' && !this.isAuthorizedAdmin(viewer, branchId);
  }

  /**
   * A birth year follows the person's date-of-birth choice for relatives. Close family, and anyone looking at
   * a PUBLIC page, see it as before.
   */
  public seesBirthYear(viewer: ViewerContext | undefined, personId: string, branchId: string | undefined, dobVisibility: string | null | undefined): boolean {
    const circle = this.circleOf(viewer, personId);
    if (this.isAuthorizedAdmin(viewer, branchId)) return true;
    if (circle === 'LINE') return false;
    return circle !== 'RELATIVES' || !['PRIVATE', 'IMMEDIATE_FAMILY'].includes(dobVisibility ?? '');
  }

  /**
   * Evaluates if viewer has full administrative access within this person's branch scope.
   * Strict authorization: Super/Central Admins have global access; Branch Admins/Verifiers
   * have access strictly within their assigned branchIds.
   * A user with mixed roles (e.g. admin of branch A, but member of branch B) receives
   * administrative authority ONLY within branch A.
   */
  public isAuthorizedAdmin(viewer?: ViewerContext, personBranchId?: string): boolean {
    if (!viewer || !viewer.roles || viewer.roles.length === 0) return false;
    if (viewer.roles.includes(Role.SUPER_ADMIN) || viewer.roles.includes(Role.CENTRAL_ADMIN)) {
      return true;
    }

    // Authoritative roleAssignments check
    if (viewer.roleAssignments !== undefined) {
      if (
        viewer.roleAssignments.some(
          (a) => a.role === Role.SUPER_ADMIN || a.role === Role.CENTRAL_ADMIN,
        )
      ) {
        return true;
      }
      if (!personBranchId) return false;
      return viewer.roleAssignments.some(
        (a) =>
          (a.role === Role.BRANCH_ADMIN || a.role === Role.BRANCH_VERIFIER) &&
          a.branchId === personBranchId,
      );
    }

    if (viewer.roles.includes(Role.BRANCH_ADMIN) || viewer.roles.includes(Role.BRANCH_VERIFIER)) {
      if (!personBranchId) return false;
      if (viewer.branchId && viewer.branchId === personBranchId) return true;
      if (viewer.branchIds && viewer.branchIds.includes(personBranchId)) return true;
      return false;
    }
    return false;
  }

  /**
   * Determines if a person record is a protected minor (< 18) or has unconfirmed/uncertain age (PRIV-FR-003, Policy Sec 6.1)
   * Implements approved age/calendar model:
   * - If exact birth_date_bs (YYYY-MM-DD) is available, calculates exact age to the current day.
   * - If only birth_year_bs is available, difference <= 18 is treated restrictively as minor/uncertain.
   * - A living person without an established birth year/date is treated with restrictive minor protection defaults.
   */
  public isMinorOrUncertainAge(person: {
    is_minor_protected?: boolean;
    isMinorProtected?: boolean;
    birth_year_bs?: number;
    birthYearBs?: number;
    birth_date_bs?: string;
    birthDateBs?: string;
    /** Exact AD date of birth (DATE column: a 'YYYY-MM-DD' string or a node-pg local-midnight Date). */
    birth_date_ad?: string | Date | null;
    birthDateAd?: string | Date | null;
    living_status?: LivingStatus;
    livingStatus?: LivingStatus;
  }, now: Date = new Date()): boolean {
    const isProtected = Boolean(person.is_minor_protected || person.isMinorProtected);
    if (isProtected) return true;

    const status = person.living_status || person.livingStatus || LivingStatus.LIVING;
    if (status === LivingStatus.DECEASED) return false;

    const birthDateStr = person.birth_date_bs || person.birthDateBs;
    const currentBs = this.getCurrentBsDate(now);

    // An exact AD date of birth decides when no exact BS date exists. Members who join through
    // mutual-consent linking have an AD DOB but no BS year while BS conversion is gated (D-04);
    // without this they were all treated as minors and blocked from chat.
    if (!(birthDateStr && typeof birthDateStr === 'string')) {
      const adAge = exactAdAge(person.birth_date_ad ?? person.birthDateAd, now);
      if (adAge !== null) return adAge < 18;
    }

    if (!currentBs) {
      // If current BS date cannot be resolved (unsupported range or invalid date),
      // treat living person restrictively as uncertain age / protected minor without throwing.
      return true;
    }

    if (birthDateStr && typeof birthDateStr === 'string') {
      const parts = birthDateStr.trim().split('-');
      if (parts.length === 3) {
        const bYear = parseInt(parts[0], 10);
        const bMonth = parseInt(parts[1], 10);
        const bDay = parseInt(parts[2], 10);
        if (!isNaN(bYear) && !isNaN(bMonth) && !isNaN(bDay)) {
          // If date is invalid or unsupported, treat restrictively as uncertain/minor
          if (!isValidBsDate(bYear, bMonth, bDay)) {
            return true;
          }
          let exactAge = currentBs.year - bYear;
          if (currentBs.month < bMonth || (currentBs.month === bMonth && currentBs.day < bDay)) {
            exactAge--;
          }
          return exactAge < 18;
        }
      }
    }

    const birthYear = person.birth_year_bs || person.birthYearBs;
    if (!birthYear) {
      // Living person with unknown birth year: apply restrictive minor protection default (Policy Sec 6.1)
      return true;
    }

    if (!isSupportedBsYear(birthYear)) {
      // Unsupported birth year: treat restrictively as uncertain
      return true;
    }

    const yearDiff = currentBs.year - birthYear;
    // When exact month/day is unknown, yearDiff <= 18 represents an uncertain boundary (could be 17)
    // Policy requires treating uncertain boundaries restrictively
    return yearDiff <= 18;
  }

  /**
   * Applies privacy filtering and explicit field projection to PersonDetailDto
   * Removes unconditional admin bypass so user-level PRIVATE fields and minor protections are respected.
   */
  public filterPersonDetail(
    detail: PersonDetailDto,
    viewer?: ViewerContext,
    opts?: { accountContactVisibility?: PrivacyVisibility | string | null },
  ): PersonDetailDto {
    return this.dropRedactedBsOnly(detail, this.projectPersonDetail(detail, viewer, opts));
  }

  /** CAL-08: a BS-only label must never outlive a redacted birth or death date. */
  private dropRedactedBsOnly(detail: PersonDetailDto, filtered: PersonDetailDto): PersonDetailDto {
    if (filtered.birthDateBs !== detail.birthDateBs) {
      filtered.birthDateBsOnly = undefined;
      filtered.birthDateLabel = undefined;
    }
    if (filtered.deathDateBs !== detail.deathDateBs) {
      filtered.deathDateBsOnly = undefined;
      filtered.deathDateLabel = undefined;
    }
    return filtered;
  }

  private static readonly PHONE_VISIBILITY_RANK: readonly string[] = [
    PrivacyVisibility.PRIVATE,
    PrivacyVisibility.IMMEDIATE_FAMILY,
    PrivacyVisibility.RELATIVES,
    PrivacyVisibility.VERIFIED_COMMUNITY,
    PrivacyVisibility.PUBLIC,
  ];

  private stricterPhoneVisibility(
    personVis?: PrivacyVisibility | string | null,
    accountVis?: PrivacyVisibility | string | null,
  ): PrivacyVisibility | null {
    const rank = (v?: PrivacyVisibility | string | null) =>
      typeof v === 'string' ? PrivacyEngineService.PHONE_VISIBILITY_RANK.indexOf(v) : -1;
    const pRank = rank(personVis);
    const aRank = rank(accountVis);
    if (pRank < 0 && aRank < 0) return null;
    if (pRank < 0) return PrivacyEngineService.PHONE_VISIBILITY_RANK[aRank] as PrivacyVisibility;
    if (aRank < 0) return PrivacyEngineService.PHONE_VISIBILITY_RANK[pRank] as PrivacyVisibility;
    return PrivacyEngineService.PHONE_VISIBILITY_RANK[Math.min(pRank, aRank)] as PrivacyVisibility;
  }

  private canSeeContactPhone(
    detail: PersonDetailDto,
    viewer: ViewerContext | undefined,
    opts: {
      isMinor: boolean;
      isDeceased: boolean;
      isAdmin: boolean;
      isSelf: boolean;
      isVerified: boolean;
      accountContactVisibility?: PrivacyVisibility | string | null;
    },
  ): boolean {
    if (typeof detail.contactPhone !== 'string' || detail.contactPhone.trim().length === 0) return false;
    if (!viewer?.userId) return false;
    if (detail.isArchived || opts.isDeceased || opts.isMinor) return false;
    const effective = this.stricterPhoneVisibility(detail.privacy?.phoneVisibility, opts.accountContactVisibility);
    if (!effective) return false;
    switch (effective) {
      case PrivacyVisibility.PRIVATE:
        return opts.isSelf;
      case PrivacyVisibility.IMMEDIATE_FAMILY:
        return opts.isSelf || this.isImmediateFamily(viewer, detail.id);
      case PrivacyVisibility.RELATIVES:
      case PrivacyVisibility.VERIFIED_COMMUNITY:
        return opts.isSelf || this.isNearRelative(viewer, detail.id) || opts.isAdmin;
      case PrivacyVisibility.PUBLIC:
        return opts.isSelf || this.isNearRelative(viewer, detail.id) || opts.isVerified || opts.isAdmin;
      default:
        return false;
    }
  }

  private projectPersonDetail(
    detail: PersonDetailDto,
    viewer?: ViewerContext,
    opts?: { accountContactVisibility?: PrivacyVisibility | string | null },
  ): PersonDetailDto {
    const isAdmin = this.isAuthorizedAdmin(viewer, detail.branchId);
    if (this.isNameOnly(viewer, detail.id, detail.branchId)) return this.nameOnlyDetail(detail, viewer);
    const isMinor = this.isMinorOrUncertainAge(detail);
    const isDeceased = detail.livingStatus === LivingStatus.DECEASED;
    const isVerified = Boolean(viewer?.isVerifiedMember || viewer?.roles.includes(Role.VERIFIED_MEMBER));
    const isSelf = Boolean(viewer?.userId && detail.claimedByUserId && viewer.userId === detail.claimedByUserId);

    // Explicit projection copy
    const filtered: PersonDetailDto = {
      id: detail.id,
      primaryNameNepali: detail.primaryNameNepali,
      primaryNameEnglish: detail.primaryNameEnglish,
      gender: detail.gender,
      livingStatus: detail.livingStatus,
      generation: detail.generation,
      branchId: detail.branchId,
      branchName: detail.branchName,
      branchNameEnglish: detail.branchNameEnglish,
      birthYearBs: detail.birthYearBs,
      birthYearAd: detail.birthYearAd,
      birthDateBs: detail.birthDateBs,
      birthDateAd: detail.birthDateAd,
      birthDateBsOnly: detail.birthDateBsOnly,
      birthDateLabel: detail.birthDateLabel,
      birthPlace: detail.birthPlace,
      deathYearBs: detail.deathYearBs,
      deathDateBs: detail.deathDateBs,
      deathDateAd: detail.deathDateAd,
      deathDateBsOnly: detail.deathDateBsOnly,
      deathDateLabel: detail.deathDateLabel,
      deathPlace: detail.deathPlace,
      gotra: detail.gotra,
      kuldevata: detail.kuldevata,
      moolGhar: detail.moolGhar,
      currentAddress: detail.currentAddress,
      biography: detail.biography,
      occupation: detail.occupation,
      education: detail.education,
      avatarUrl: detail.avatarUrl,
      isClaimed: detail.isClaimed,
      claimedByUserId: isAdmin || isSelf ? detail.claimedByUserId : undefined, // Protect user account ID
      isArchived: detail.isArchived,
      version: detail.version,
      isMinorProtected: isMinor,
      canonicalPersonId: detail.canonicalPersonId,
      showInFamilyLine: isAdmin && !detail.claimedByUserId ? detail.showInFamilyLine : undefined,
      privacy: { ...detail.privacy },
      names: (detail.names || []).map((n) => ({
        language: n.language,
        firstName: n.firstName,
        middleName: n.middleName,
        lastName: n.lastName,
        fullName: n.fullName,
        isPrimary: n.isPrimary,
      })),
      parents: (detail.parents || []).map((p) => ({
        id: p.id,
        personId: p.personId,
        parentType: p.parentType,
        person: this.filterPersonSummary(p.person, viewer),
      })),
      spouses: (detail.spouses || []).map((s) => ({
        id: s.id,
        spousePersonId: s.spousePersonId,
        status: s.status,
        marriageDateBs: isMinor || (!isAdmin && !isVerified) ? undefined : s.marriageDateBs,
        person: this.filterPersonSummary(s.person, viewer),
      })),
      children: (detail.children || []).map((c) => ({
        id: c.id,
        personId: c.personId,
        parentType: c.parentType,
        person: this.filterPersonSummary(c.person, viewer),
      })),
    };

    if (
      this.canSeeContactPhone(detail, viewer, {
        isMinor,
        isDeceased,
        isAdmin,
        isSelf,
        isVerified,
        accountContactVisibility: opts?.accountContactVisibility,
      })
    ) {
      filtered.contactPhone = detail.contactPhone!.trim();
    }

    if (isSelf) {
      return filtered;
    }

    // Minor / Uncertain Age Protection (PRIV-FR-003, Policy Sec 6.1):
    if (isMinor) {
      if (!isAdmin && !isSelf) {
        filtered.currentAddress = undefined;
        filtered.birthPlace = undefined;
        filtered.moolGhar = undefined;
        filtered.occupation = undefined;
        filtered.education = undefined;
        filtered.avatarUrl = undefined;
        // Show only birth year, redact exact dates
        if (filtered.birthDateBs) filtered.birthDateBs = filtered.birthYearBs ? `${filtered.birthYearBs} B.S.` : undefined;
        if (filtered.birthDateAd) filtered.birthDateAd = undefined;
      }
      // Apply field-level PRIVATE restrictions to minors/uncertain-age records as well (even for administrators):
      if (!isSelf) {
        if (detail.privacy?.addressVisibility === PrivacyVisibility.PRIVATE) {
          filtered.currentAddress = undefined;
        }
        if (detail.privacy?.dobVisibility === PrivacyVisibility.PRIVATE) {
          filtered.birthDateBs = filtered.birthYearBs ? `${filtered.birthYearBs} B.S.` : undefined;
          filtered.birthDateAd = undefined;
        }
      }
      return filtered;
    }

    if (!this.seesBirthYear(viewer, detail.id, detail.branchId, detail.privacy?.dobVisibility)) {
      filtered.birthYearBs = undefined;
      filtered.birthYearAd = undefined;
    }
    // A detail kept to relatives is OMITTED for anyone else (key absent), never null or "hidden". This also
    // covers a PUBLIC page opened by someone outside the family. Living and deceased adults alike.
    const forRelatives = (v?: PrivacyVisibility) => v === PrivacyVisibility.RELATIVES || v === PrivacyVisibility.VERIFIED_COMMUNITY;
    if (!isAdmin && !this.isNearRelative(viewer, detail.id)) {
      if (forRelatives(detail.privacy?.profileVisibility)) {
        filtered.biography = undefined;
        filtered.occupation = undefined;
        filtered.education = undefined;
        filtered.avatarUrl = undefined;
      }
      if (forRelatives(detail.privacy?.addressVisibility)) {
        filtered.currentAddress = undefined;
      }
      if (forRelatives(detail.privacy?.dobVisibility)) {
        filtered.birthDateBs = filtered.birthYearBs ? `${filtered.birthYearBs} B.S.` : undefined;
        filtered.birthDateAd = undefined;
      }
    }

    // Adult Living Person Visibility Rules (PRIV-FR-001, PRIV-FR-002):
    if (!isDeceased) {
      const isImmediateFamily = isSelf || this.isImmediateFamily(viewer, detail.id);
      const isClose = isSelf || this.circleOf(viewer, detail.id) === 'CLOSE';

      // Address visibility:
      // - PRIVATE: strictly isSelf
      // - IMMEDIATE_FAMILY: isSelf, isImmediateFamily, or authorized admin
      // - VERIFIED_COMMUNITY: verified member or authorized admin
      // - Unverified guest: ALWAYS redacted when IMMEDIATE_FAMILY, VERIFIED_COMMUNITY, or PRIVATE
      const addrVis = detail.privacy?.addressVisibility;
      if (
        addrVis === PrivacyVisibility.PRIVATE ||
        (addrVis === PrivacyVisibility.IMMEDIATE_FAMILY && !isSelf && !isImmediateFamily && !isAdmin) ||
        (addrVis === PrivacyVisibility.VERIFIED_COMMUNITY && !isVerified && !isAdmin) ||
        (!isVerified && !isAdmin)
      ) {
        filtered.currentAddress = undefined;
      }

      // DOB visibility:
      // - PRIVATE: strictly isSelf
      // - IMMEDIATE_FAMILY: isSelf, isImmediateFamily, or authorized admin
      // - VERIFIED_COMMUNITY: isSelf, verified member, or authorized admin
      // - Unverified guest: exact dates redacted, year only
      const dobVis = detail.privacy?.dobVisibility;
      if (
        dobVis === PrivacyVisibility.PRIVATE ||
        (dobVis === PrivacyVisibility.IMMEDIATE_FAMILY && !isSelf && !isImmediateFamily && !isAdmin) ||
        (dobVis === PrivacyVisibility.VERIFIED_COMMUNITY && !isVerified && !isAdmin) ||
        (!isVerified && !isAdmin)
      ) {
        filtered.birthDateBs = filtered.birthYearBs ? `${filtered.birthYearBs} B.S.` : undefined;
        filtered.birthDateAd = undefined;
      }

      // Profile visibility (separate from dobVisibility):
      const profVis = detail.privacy?.profileVisibility || PrivacyVisibility.PUBLIC;
      if (
        (profVis === PrivacyVisibility.PRIVATE && !isSelf && !isAdmin) ||
        (profVis === PrivacyVisibility.IMMEDIATE_FAMILY && !isClose && !isAdmin)
      ) {
        filtered.biography = undefined;
        filtered.occupation = undefined;
        filtered.education = undefined;
        filtered.avatarUrl = undefined;
        filtered.currentAddress = undefined;
        filtered.birthDateBs = filtered.birthYearBs ? `${filtered.birthYearBs} B.S.` : undefined;
        filtered.birthDateAd = undefined;
      }
    }

    return filtered;
  }

  private nameOnlyDetail(detail: PersonDetailDto, viewer?: ViewerContext): PersonDetailDto {
    return {
      ...this.filterPersonSummary(detail, viewer),
      names: (detail.names || []).map(({ language, firstName, middleName, lastName, fullName, isPrimary }) =>
        ({ language, firstName, middleName, lastName, fullName, isPrimary })),
      gotra: '',
      privacy: {
        phoneVisibility: PrivacyVisibility.PRIVATE, addressVisibility: PrivacyVisibility.PRIVATE, dobVisibility: PrivacyVisibility.PRIVATE,
      },
      parents: [], spouses: [], children: [],
    };
  }

  /**
   * Applies privacy filtering and explicit projection to PersonSummaryDto
   */
  public filterPersonSummary(summary: PersonSummaryDto & { dobVisibility?: string }, viewer?: ViewerContext): PersonSummaryDto {
    const isAdmin = this.isAuthorizedAdmin(viewer, summary.branchId);
    if (this.isNameOnly(viewer, summary.id, summary.branchId)) {
      return {
        id: summary.id, primaryNameNepali: summary.primaryNameNepali, primaryNameEnglish: summary.primaryNameEnglish,
        generation: summary.generation, gender: Gender.UNKNOWN, livingStatus: LivingStatus.UNKNOWN,
        branchId: '', branchName: '', isClaimed: false, nameOnly: true,
      };
    }
    const showsYear = this.seesBirthYear(viewer, summary.id, summary.branchId, summary.dobVisibility);
    const isMinor = this.isMinorOrUncertainAge(summary);
    const isSelf = Boolean(viewer?.userId && summary.claimedByUserId && viewer.userId === summary.claimedByUserId);

    return {
      id: summary.id,
      primaryNameNepali: summary.primaryNameNepali,
      primaryNameEnglish: summary.primaryNameEnglish,
      gender: summary.gender,
      livingStatus: summary.livingStatus,
      generation: summary.generation,
      branchId: summary.branchId,
      branchName: summary.branchName,
      birthYearBs: showsYear ? summary.birthYearBs : undefined,
      birthYearAd: showsYear ? summary.birthYearAd : undefined,
      deathYearBs: summary.deathYearBs,
      avatarUrl: isMinor && !isAdmin ? undefined : summary.avatarUrl,
      isClaimed: summary.isClaimed,
      claimedByUserId: isAdmin || isSelf ? summary.claimedByUserId : undefined,
      isArchived: summary.isArchived,
      version: summary.version,
      isMinorProtected: isMinor,
    };
  }

  /**
   * Applies privacy filtering and explicit projection to PersonSearchItemDto
   */
  public filterSearchItem(item: PersonSearchItemDto & { dobVisibility?: string }, viewer?: ViewerContext): PersonSearchItemDto {
    const isAdmin = this.isAuthorizedAdmin(viewer, item.branchId);
    if (this.isNameOnly(viewer, item.id, item.branchId)) {
      return {
        id: item.id, primaryNameNepali: item.primaryNameNepali, primaryNameEnglish: item.primaryNameEnglish,
        generation: item.generation, gender: Gender.UNKNOWN, livingStatus: LivingStatus.UNKNOWN,
        branchId: '', branchName: '', isClaimed: false, similarityScore: item.similarityScore, version: 0, nameOnly: true,
      };
    }
    const isMinor = this.isMinorOrUncertainAge(item);

    return {
      id: item.id,
      primaryNameNepali: item.primaryNameNepali,
      primaryNameEnglish: item.primaryNameEnglish,
      gender: item.gender,
      livingStatus: item.livingStatus,
      generation: item.generation,
      branchId: item.branchId,
      branchName: item.branchName,
      branchNameEnglish: item.branchNameEnglish,
      birthYearBs: this.seesBirthYear(viewer, item.id, item.branchId, item.dobVisibility) ? item.birthYearBs : undefined,
      deathYearBs: item.deathYearBs,
      moolGhar: isMinor && !isAdmin ? undefined : item.moolGhar,
      isClaimed: item.isClaimed,
      similarityScore: item.similarityScore,
      version: item.version,
    };
  }

  /**
   * Sanitizes duplicate detection signals to protect privacy of sensitive candidate details
   */
  public filterDuplicateSignals(signals: DuplicateDetectionSignals, _viewer?: ViewerContext): DuplicateDetectionSignals {
    return {
      nameSimilarity: signals.nameSimilarity,
      matchingNames: signals.matchingNames || [],
      birthYearDiff: signals.birthYearDiff,
      sameBranch: signals.sameBranch,
      sharedParentsCount: signals.sharedParentsCount,
      reasons: signals.reasons || [],
    };
  }

  /**
   * Evaluates if a record is visible to the given viewer context
   */
  public isRecordVisible(
    record: {
      is_archived?: boolean;
      isArchived?: boolean;
      branch_id?: string;
      branchId?: string;
      profile_visibility?: PrivacyVisibility;
      profileVisibility?: PrivacyVisibility;
      claimed_user_id?: string;
      claimedByUserId?: string;
      id?: string;
    } & MinorFacts,
    viewer?: ViewerContext,
  ): boolean {
    const isArchived = Boolean(record.is_archived || record.isArchived);
    const branchId = record.branch_id || record.branchId;
    if (isArchived) {
      return this.isAuthorizedAdmin(viewer, branchId);
    }

    if (this.isAuthorizedAdmin(viewer, branchId)) return true;
    const claimedUser = record.claimed_user_id || record.claimedByUserId;
    if (viewer?.userId && claimedUser && viewer.userId === claimedUser) return true;
    // The person's own choice, the under-18 rule and the family line rule are already in the circle.
    if (this.circleOf(viewer, record.id)) return true;

    const profileVis = record.profile_visibility || record.profileVisibility || PrivacyVisibility.PUBLIC;
    return profileVis === PrivacyVisibility.PUBLIC && !isLivingMinor(record);
  }
}
