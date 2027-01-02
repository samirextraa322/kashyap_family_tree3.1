import type { RequestSignin } from '../auth';
import { familyPictureUrl } from '../../common/family/family-picture';
import { selfPersonForUpdate } from '../../common/family/self-person';
import { profileAssetScopeSql } from '../../common/family/profile-asset-scope';
import { requestPlace } from '../../common/family/request-place';
import { assertNoFamilyLeftOwnerless } from '../../database/repositories/families';
import { applyDueFirstEmails, noWayBackSql } from '../../database/repositories/qr-first-email';
import { tellAccountKeepers } from '../../database/repositories/safety-notices';
import { livingMinorSql } from '../../common/privacy/known-minor';
import { EmailProvider } from '../auth/email/email-provider';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { getMediaHmacSecret } from '../../common/utils/media-hmac.config';
import { ImageDerivativesService } from '../../media/image-derivatives.service';
import { ImageProcessorService, validateImageCrop } from '../../media/image-processor.service';
import {
  Injectable,
  forwardRef,
  OnModuleInit,
  OnModuleDestroy,
  BadRequestException,
  NotFoundException,
  ForbiddenException,
  UnauthorizedException,
  ServiceUnavailableException,
  Logger,
  Inject,
  Optional,
  ConflictException,
} from '@nestjs/common';
import { APP_CONFIG, AppConfig, severalFamiliesEnabled } from '../../platform/config/app-config';
import { ApplicationSettingsService } from '../application-settings';
import { readPersonalProfile, validatePersonalProfile } from './profile-onboarding';
import { MINOR_LOCK_REASON, MINOR_MAX_SCOPE, MinorPrivacyField, Queryable, isMinor, loadAccountBirthDate, minorVisibilityLocked, scopeExceeds, selfReportedAdBirthDate, todayInNepal, turnedAdultSince } from './minor-policy';
import { DatabaseService } from '../../database/database.service';
import { PersonRecord, PersonRepository } from '../../database/repositories/person.repository';
import { BranchRepository } from '../../database/repositories/branch.repository';
import { UserRepository } from '../../database/repositories/user.repository';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { MalwareScannerService, ScanResultStatus } from './malware-scanner.service';
import { ISmsProvider, SMS_PROVIDER } from '../auth/sms/sms-provider.interface';
import {
  PrivacySettingsDto,
  VisibilityScope,
  NotificationPreferencesDto,
  DeleteAccountResponseDto,
  ErrorCode,
  Role,
  AnalyticsEventName,
} from '@kashyap/contracts';
import { AnalyticsService } from '../analytics';
import * as crypto from 'crypto';
import { MediaStorageService } from '../../media/media-storage.service';
import { attachedEvidenceAccess } from '../../media/evidence-access.policy';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';

const defaultAccountPrivacy = 'PRIVATE';

export interface MediaUploadResult {
  assetId: string;
  url: string;
  sha256: string;
  sizeBytes: number;
  mimeType: string;
  quarantineStatus: string;
  scanEvidence?: any;
}

export interface UserSessionDto {
  id: string;
  deviceName: string;
  ipAddress: string;
  userAgent: string;
  createdAt: string;
  lastActiveAt: string;
  isCurrent: boolean;
}

/** Doc 19 section 2: a deletion request waits this long before the worker completes it. */
export const ACCOUNT_DELETION_GRACE_DAYS = 30;

/** node-pg reads a DATE as local midnight; give back the same day. */
function civilDay(value: unknown): string | undefined {
  if (!(value instanceof Date)) return typeof value === 'string' ? value.slice(0, 10) : undefined;
  return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}`;
}

@Injectable()
export class ProfileService implements OnModuleInit, OnModuleDestroy {
  private deletionTimer?: NodeJS.Timeout;
  private deletionWork?: Promise<number>;
  async onModuleInit() {
    if (severalFamiliesEnabled(this.appConfig)) {
      await this.db.query('SELECT initialize_family_photo(id) FROM user_accounts WHERE NOT family_photo_initialized ORDER BY id');
    }
    if (process.env.NODE_ENV !== 'test' && runsBackgroundJobs()) {
      this.deletionTimer = setInterval(() => {
        if (!this.deletionWork) this.deletionWork = this.processMediaDeletionQueue().finally(() => { this.deletionWork = undefined; });
      }, 60000);
      this.deletionTimer.unref();
    }
  }
  async onModuleDestroy() { if (this.deletionTimer) clearInterval(this.deletionTimer); await this.deletionWork; }
  private readonly logger = new Logger(ProfileService.name);
  private readonly hmacSecret: string;

  constructor(
    private readonly db: DatabaseService,
    private readonly personRepo: PersonRepository,
    private readonly branchRepo: BranchRepository,
    private readonly userRepo: UserRepository,
    private readonly auditOutboxRepo: AuditOutboxRepository,
    private readonly malwareScanner: MalwareScannerService,
    @Optional() @Inject(SMS_PROVIDER) private readonly smsProvider?: ISmsProvider,
    @Optional() private readonly storage: MediaStorageService = new MediaStorageService(),
    @Optional() private readonly images?: ImageDerivativesService,
    @Optional() private readonly processor: ImageProcessorService = new ImageProcessorService(),
    @Optional() private readonly emailProvider?: EmailProvider,
    @Optional() @Inject(APP_CONFIG) private readonly appConfig?: AppConfig,
    @Optional() private readonly settings?: ApplicationSettingsService,
    // The families -> profile -> analytics -> profile barrel cycle needs a deferred token.
    @Optional() @Inject(forwardRef(() => AnalyticsService)) private readonly analytics?: AnalyticsService,
  ) {
    this.hmacSecret = getMediaHmacSecret();

  }

  async getMe(userId: string, client?: any, known?: RequestSignin) {
    const user = known && !client ? known.user && { ...known.user } : await this.userRepo.findById(userId, client);
    if (!user) throw new NotFoundException('User account not found');

    const place = severalFamiliesEnabled(this.appConfig) ? requestPlace() : undefined;
    if (place?.accountId === userId) {
      user.person_id = place.personId;
      user.avatar_asset_id = place.personId
        ? (await this.db.query<{ avatar_asset_id: string | null }>('SELECT avatar_asset_id FROM persons WHERE id=$1', [place.personId], client)).rows[0]?.avatar_asset_id
        : null;
    }

    // Outside a transaction the reads that do not depend on each other start together. Inside one
    // they share a connection, so they run one after another.
    const together = <T>(read: () => Promise<T>): Promise<T> | (() => Promise<T>) => (client ? read : read());
    const settle = async <T>(started: Promise<T> | (() => Promise<T>)): Promise<T> =>
      typeof started === 'function' ? started() : started;
    const readPerson = async () => {
      if (!user.person_id) return null;
      let [person, names] = client
        ? [await this.personRepo.findById(user.person_id, false, client), null]
        : await Promise.all([this.personRepo.findById(user.person_id, false),
          this.personRepo.findNamesByPersonId(user.person_id)]);
      if (!person) {
        person = (await this.personRepo.resolveCanonicalPerson(user.person_id, client)).person;
        names = null;
      }
      return person ? { person, names: names ?? await this.personRepo.findNamesByPersonId(person.id, client) } : null;
    };
    const rolesRead = together(() => known && !client ? Promise.resolve({ rows: [...known.roleRecords].sort((a, b) => (a.profile_order ?? 0) - (b.profile_order ?? 0)) }) : this.db.query('SELECT role, branch_id FROM user_roles WHERE user_id = $1', [userId], client).then(result => ({ rows: result.rows })));
    const personRead = together(readPerson);
    const prefRead = together(() => this.db.query('SELECT * FROM notification_preferences WHERE user_id = $1', [userId], client));
    const minorRead = together(() => this.minorState(userId, client));
    // Let every started read finish or fail before answering.
    if (!client) await Promise.all([rolesRead, personRead, prefRead, minorRead] as Promise<unknown>[]);
    const rolesRes = await settle(rolesRead);
    const roles: Role[] = place?.accountId === userId
      ? [...new Set([place.personId ? Role.VERIFIED_MEMBER : Role.REGISTERED_USER, ...(place.roleAssignments ?? []).map(r => r.role as Role)])]
      : rolesRes.rows.map((r: any) => r.role as Role);
    const roleAssignments = place?.accountId === userId
      ? (place.roleAssignments ?? []).map(r => ({role:r.role as Role,branchId:r.branchId ?? undefined,familyId:r.familyId ?? undefined}))
      : rolesRes.rows.map((r: any) => ({
      role: r.role as Role,
      branchId: r.branch_id || undefined,
    }));

    let personDetail: any = null;
    const accountProfile = typeof user.unlinked_profile === 'string'
      ? JSON.parse(user.unlinked_profile) : (user.unlinked_profile || {});
    const personalProfile = readPersonalProfile(accountProfile.personalProfile);
    let linkedPerson: PersonRecord | null = null;
    const linked = await settle(personRead);
    if (linked) {
      const { person } = linked;
        linkedPerson = person;
        const names = linked.names;
        // Names come primary first, so a language without a primary name still uses its own.
        const primaryNe = names.find((n) => n.language === 'ne')?.full_name || names[0]?.full_name;
        const primaryEn = names.find((n) => n.language === 'en')?.full_name || names[0]?.full_name;

        personDetail = {
          id: person.id,
          primaryNameNepali: primaryNe || 'अज्ञात',
          primaryNameEnglish: primaryEn || 'Unknown',
          gender: person.gender,
          generation: person.generation,
          livingStatus: person.living_status,
          branchId: person.branch_id,
          birthYearBs: person.birth_year_bs,
          birthDateBs: person.birth_date_bs,
          birthDateAd: civilDay(person.birth_date_ad),
          currentAddress: person.current_address,
          current_address: person.current_address,
          occupation: person.occupation,
          education: person.education,
          biography: person.biography,
        };
    }

    if (!personDetail) {
      const rawUnlinked = typeof user.unlinked_profile === 'string'
        ? JSON.parse(user.unlinked_profile)
        : (user.unlinked_profile || {});
      personDetail = {
        primaryNameNepali: personalProfile?.nameLanguage === 'ne' ? personalProfile.fullName : rawUnlinked.primaryNameNepali || '',
        primaryNameEnglish: personalProfile?.nameLanguage === 'en' ? personalProfile.fullName : rawUnlinked.primaryNameEnglish || '',
        currentAddress: rawUnlinked.currentAddress || rawUnlinked.current_address || '',
        current_address: rawUnlinked.currentAddress || rawUnlinked.current_address || '',
        occupation: rawUnlinked.occupation || '',
        education: rawUnlinked.education || '',
        biography: rawUnlinked.biography || '',
      };
    }

    const prefRes = await settle(prefRead);
    const rawPrefs = prefRes.rows[0] || {};
    const preferences: NotificationPreferencesDto = {
      pushEnabled: rawPrefs.push_enabled ?? true,
      smsEnabled: rawPrefs.sms_enabled ?? true,
      emailEnabled: rawPrefs.email_enabled ?? false,
      familyEventsEnabled: rawPrefs.family_events_enabled ?? true,
      juthoAlertsEnabled: rawPrefs.jutho_alerts_enabled ?? true,
      communityPostsEnabled: rawPrefs.community_posts_enabled ?? true,
    };

    const rawPrivacy = user.privacy_settings || {};
    const privacy: PrivacySettingsDto & { dobVisibility: string; analyticsOptOut: boolean } = {
      profileVisibility: linkedPerson?.profile_visibility ?? rawPrivacy.profileVisibility ?? defaultAccountPrivacy,
      contactVisibility: linkedPerson?.phone_visibility ?? rawPrivacy.contactVisibility ?? defaultAccountPrivacy,
      addressVisibility: linkedPerson?.address_visibility ?? rawPrivacy.addressVisibility ?? defaultAccountPrivacy,
      dobVisibility: linkedPerson?.dob_visibility ?? rawPrivacy.dobVisibility ?? defaultAccountPrivacy,
      analyticsOptOut: Boolean(user.analytics_opt_out),
      ...(linkedPerson ? { showInFamilyLine: Boolean(linkedPerson.show_in_family_line) } : {}),
    };
    const minorState = await settle(minorRead);
    if (minorState.minor) {
      // Locked defaults: show the effective (clamped) scope, never a wider stored one.
      for (const key of Object.keys(MINOR_MAX_SCOPE) as MinorPrivacyField[]) {
        if (scopeExceeds(privacy[key] as VisibilityScope, MINOR_MAX_SCOPE[key])) privacy[key] = MINOR_MAX_SCOPE[key];
      }
    }

    let avatarUrl: string | undefined;
    if (user.avatar_asset_id) {
      avatarUrl = this.generateSignedMediaUrl(user.avatar_asset_id, userId, 3600)+'&variant=display';
    }

    return {
      id: user.id,
      phoneNumber: user.phone_number || '',
      isActive: user.is_active ?? true,
      isVerified: true,
      isPhoneVerified: user.is_phone_verified,
      personId: user.person_id || undefined,
      personalProfile: personalProfile || undefined,
      onboarding: { required: !user.person_id && !personalProfile, completed: !!user.person_id || !!personalProfile, familyStatus: user.person_id ? 'LINKED' as const : 'UNLINKED' as const },
      avatarAssetId: (user as any).avatar_asset_id || undefined,
      avatarUrl,
      roles: roles.length > 0 ? roles : [Role.REGISTERED_USER],
      roleAssignments,
      person: personDetail,
      privacy,
      privacySettings: privacy,
      minorDefaults: minorState.minor ? { active: true as const, reason: MINOR_LOCK_REASON, maxScope: { ...MINOR_MAX_SCOPE } } : undefined,
      turnedAdultPromptDue: minorState.promptDue,
      preferences,
      createdAt: user.created_at ? new Date(user.created_at).toISOString() : new Date().toISOString(),
      updatedAt: user.updated_at ? new Date(user.updated_at).toISOString() : new Date().toISOString(),
    };
  }

  /** IAM-08 / PRF-10: minor locks and the one-time turning-18 prompt. All false while the switch is off or the AD DOB is unknown. */
  private async minorState(userId: string, client?: Queryable): Promise<{ minor: boolean; promptDue: boolean }> {
    if (!this.appConfig?.minAge?.enforcementEnabled) return { minor: false, promptDue: false };
    const { birthDate, joinedDay, ackAt } = await loadAccountBirthDate(client ?? this.db, userId);
    const today = todayInNepal();
    return {
      minor: isMinor(birthDate, today) === true,
      promptDue: !ackAt && !!joinedDay && turnedAdultSince(birthDate, joinedDay, today),
    };
  }

  /** AC-IAM-08-5: records that the member saw the one-time privacy review prompt. Changes no visibility setting. */
  async acknowledgeAdultPrivacyPrompt(userId: string) {
    return this.db.transaction(async client => {
      const locked = await client.query('SELECT id FROM user_accounts WHERE id = $1 FOR UPDATE', [userId]);
      if (!locked.rows[0]) throw new NotFoundException('User account not found');
      if ((await this.minorState(userId, client)).promptDue) {
        await client.query('UPDATE user_accounts SET adult_privacy_prompt_ack_at = NOW() WHERE id = $1', [userId]);
        await this.auditOutboxRepo.recordAuditIntent({
          action: 'ADULT_PRIVACY_PROMPT_ACKNOWLEDGED', entityType: 'USER_ACCOUNT', entityId: userId,
          actorId: userId, actorRole: 'MEMBER', oldValue: {}, newValue: { acknowledged: true },
        }, client);
      }
      return { turnedAdultPromptDue: false };
    });
  }

  async completePersonalProfile(userId: string, body: unknown) {
    const minAge = this.appConfig?.minAge;
    const enforceAge = !!minAge?.enforcementEnabled;
    const wantsBs = (body as { birthDate?: { calendar?: unknown } } | null)?.birthDate?.calendar === 'BS';
    const bsConversionApproved = wantsBs && this.settings ? await this.settings.bsConversionApproved() : false;
    const profile = validatePersonalProfile(body, new Date(), enforceAge ? minAge!.years : undefined, { bsConversionApproved });
    const result = await this.db.transaction(async client => {
      const result = await client.query('SELECT * FROM user_accounts WHERE id = $1 FOR UPDATE', [userId]);
      const user = result.rows[0];
      if (!user) throw new NotFoundException('User account not found');
      if (!user.is_active || user.is_suspended || user.deleted_at) throw new ForbiddenException('Account is not active');
      if (user.person_id) throw new ConflictException('Linked genealogy details require the governed correction workflow');
      const current = typeof user.unlinked_profile === 'string' ? JSON.parse(user.unlinked_profile) : (user.unlinked_profile || {});
      const previousProfile = readPersonalProfile(current.personalProfile);
      // A date that says under 18 cannot be replaced, by the same person, with one that says adult.
      const today = todayInNepal();
      if (isMinor(selfReportedAdBirthDate(previousProfile?.birthDate), today) === true &&
          isMinor(selfReportedAdBirthDate(profile.birthDate), today) !== true) {
        throw new ForbiddenException({
          statusCode: 403,
          code: 'MINOR_BIRTH_DATE_LOCKED',
          errorCode: 'MINOR_BIRTH_DATE_LOCKED',
          message: 'The date of birth you saved says you are under 18, so it cannot be changed here. If it was a mistake, ask a family admin: they can record your correct date when they add you to the family tree.',
          messageNepali: 'तपाईंले राख्नुभएको जन्ममिति अनुसार तपाईं १८ वर्षभन्दा कम हुनुहुन्छ, त्यसैले यहाँबाट बदल्न मिल्दैन। गल्ती भएको भए परिवारका एडमिनलाई भन्नुहोस्: तपाईंलाई वंशावलीमा थप्दा उहाँले सही मिति राख्न सक्नुहुन्छ।',
        });
      }
      // An app that does not ask (or a resave of the other details) keeps the earlier answer.
      if (profile.gender === undefined && previousProfile?.gender) profile.gender = previousProfile.gender;
      if (JSON.stringify(previousProfile) !== JSON.stringify(profile)) {
        await client.query('UPDATE user_accounts SET unlinked_profile = $1, updated_at = NOW() WHERE id = $2', [JSON.stringify({ ...current, personalProfile: profile }), userId]);
        await this.auditOutboxRepo.recordAuditIntent({
          action: 'PERSONAL_PROFILE_COMPLETED', entityType: 'USER_ACCOUNT', entityId: userId,
          actorId: userId, actorRole: 'MEMBER',
          oldValue: { completed: !!previousProfile },
          newValue: { completed: true, sourceCalendar: profile.birthDate.calendar },
        }, client);
      }
      if (enforceAge) {
        await client.query('UPDATE user_accounts SET min_age_attested_at = COALESCE(min_age_attested_at, NOW()) WHERE id = $1', [userId]);
      }
      return this.getMe(userId, client);
    });
    this.analytics?.record(AnalyticsEventName.PROFILE_SAVED, userId, {
      dob_calendar: profile.birthDate.calendar,
      has_parent_hint: Boolean(profile.fatherName || profile.motherName),
    });
    return result;
  }

  async updateProfile(userId: string, dto: any) {
    if (severalFamiliesEnabled(this.appConfig)) allowedFields(dto, ['currentAddress','current_address','occupation','education','biography','privacy','privacySettings','preferences']);
    // Column widths: say so plainly instead of failing the write.
    for (const [key, limit] of [['currentAddress', 255], ['current_address', 255], ['occupation', 150], ['education', 150], ['biography', 5000]] as const) {
      const value = dto?.[key];
      if (value !== undefined && value !== null && (typeof value !== 'string' || value.length > limit)) {
        throw new BadRequestException(`${key} must be text of at most ${limit} characters`);
      }
    }
    return this.db.transaction(async (client) => {
      const userRes = await client.query('SELECT * FROM user_accounts WHERE id = $1 FOR UPDATE', [userId]);
      const user = userRes.rows[0];
      if (!user) throw new NotFoundException('User not found');

      if (dto.preferences) {
        await this.updateNotificationPreferences(userId, dto.preferences, client);
      }
      if (dto.privacy || dto.privacySettings) {
        await this.updatePrivacySettings(userId, dto.privacy || dto.privacySettings, client);
      }

      let personId = await selfPersonForUpdate(client, userId, user.person_id);
      let targetPerson: any = null;
      if (personId) {
        targetPerson = await this.personRepo.findById(personId, false, client);
        if (!targetPerson) {
          const resolved = await this.personRepo.resolveCanonicalPerson(personId);
          targetPerson = resolved.person;
          if (targetPerson) personId = targetPerson.id;
        }
      }

      if (personId && targetPerson) {
        const updates: string[] = [];
        const params: any[] = [];
        let idx = 1;

        if (dto.currentAddress !== undefined || dto.current_address !== undefined) {
          updates.push(`current_address = $${idx++}`);
          params.push(dto.currentAddress ?? dto.current_address);
        }
        if (dto.occupation !== undefined) {
          updates.push(`occupation = $${idx++}`);
          params.push(dto.occupation);
        }
        if (dto.education !== undefined) {
          updates.push(`education = $${idx++}`);
          params.push(dto.education);
        }
        if (dto.biography !== undefined) {
          updates.push(`biography = $${idx++}`);
          params.push(dto.biography);
        }

        if (updates.length > 0) {
          updates.push(`version = version + 1`);
          updates.push(`updated_at = NOW()`);
          params.push(personId);
          await client.query(
            `UPDATE persons SET ${updates.join(', ')} WHERE id = $${idx}`,
            params,
          );

          await this.auditOutboxRepo.recordAuditIntent(
            {
              action: 'PROFILE_UPDATED',
              entityType: 'PERSON_PROFILE',
              entityId: personId,
              actorId: userId,
              actorRole: 'MEMBER',
              // Undoing a mistaken join puts these back.
              oldValue: { currentAddress: targetPerson.current_address, occupation: targetPerson.occupation, education: targetPerson.education, biography: targetPerson.biography },
              newValue: { currentAddress: dto.currentAddress ?? dto.current_address, occupation: dto.occupation, education: dto.education, biography: dto.biography },
            },
            client,
          );
        }
      } else {
        const currentUnlinked = typeof user.unlinked_profile === 'string'
          ? JSON.parse(user.unlinked_profile)
          : (user.unlinked_profile || {});
        const updatedUnlinked = { ...currentUnlinked };
        if (dto.currentAddress !== undefined) updatedUnlinked.currentAddress = dto.currentAddress;
        if (dto.current_address !== undefined) updatedUnlinked.currentAddress = dto.current_address;
        if (dto.occupation !== undefined) updatedUnlinked.occupation = dto.occupation;
        if (dto.education !== undefined) updatedUnlinked.education = dto.education;
        if (dto.biography !== undefined) updatedUnlinked.biography = dto.biography;

        await client.query(
          `UPDATE user_accounts SET unlinked_profile = $1, updated_at = NOW() WHERE id = $2`,
          [JSON.stringify(updatedUnlinked), userId],
        );

        await this.auditOutboxRepo.recordAuditIntent(
          {
            action: 'UNLINKED_PROFILE_UPDATED',
            entityType: 'USER_ACCOUNT',
            entityId: userId,
            actorId: userId,
            actorRole: 'MEMBER',
            oldValue: { unlinkedProfile: currentUnlinked },
            newValue: { unlinkedProfile: updatedUnlinked },
          },
          client,
        );
      }

      return this.getMe(userId, client);
    });
  }

  async updatePrivacySettings(
    userId: string,
    dto: PrivacySettingsDto & { dobVisibility?: string },
    client?: any,
  ): Promise<PrivacySettingsDto> {
    const scopeFields = ['profileVisibility', 'contactVisibility', 'addressVisibility', 'dobVisibility'] as const;
    const fields = [...scopeFields, 'analyticsOptOut', 'showInFamilyLine'];
    const scopes = ['PUBLIC', 'VERIFIED_COMMUNITY', 'RELATIVES', 'IMMEDIATE_FAMILY', 'PRIVATE'];
    allowedFields(dto, fields);
    for (const field of scopeFields) {
      if (dto[field] !== undefined && !scopes.includes(dto[field] as string)) {
        throw new BadRequestException('Choose a valid privacy scope');
      }
    }
    if (dto.analyticsOptOut !== undefined && typeof dto.analyticsOptOut !== 'boolean') {
      throw new BadRequestException('Choose a valid analytics preference');
    }
    if (dto.showInFamilyLine !== undefined && typeof dto.showInFamilyLine !== 'boolean') {
      throw new BadRequestException('Choose whether your name is shown in the family line');
    }
    const runner = async (txClient: any) => {
      // Ordinary clients omit DOB. Serialize with profile/account lifecycle
      // writes and preserve each omitted scope instead of expanding it to a default.
      const existingRes = await txClient.query(
        'SELECT person_id, privacy_settings, analytics_opt_out FROM user_accounts WHERE id = $1 FOR UPDATE', [userId],
      );
      const existing = existingRes.rows[0];
      if (!existing) throw new NotFoundException('User not found');
      existing.person_id = await selfPersonForUpdate(txClient, userId, existing.person_id);
      const previousOptOut = Boolean(existing.analytics_opt_out);
      const nextOptOut = dto.analyticsOptOut !== undefined ? dto.analyticsOptOut : previousOptOut;
      const person = existing.person_id ? (await txClient.query(
        `SELECT profile_visibility, phone_visibility, address_visibility, dob_visibility, show_in_family_line, ${livingMinorSql('persons')} AS living_minor
           FROM persons WHERE id = $1 FOR UPDATE`,
        [existing.person_id],
      )).rows[0] : undefined;
      if (dto.showInFamilyLine !== undefined && !person) {
        throw new BadRequestException('Your name can be shown in the family line once you are in the family tree');
      }
      const showInFamilyLine: boolean | undefined = person ? dto.showInFamilyLine ?? Boolean(person.show_in_family_line) : undefined;
      const saved = existing.privacy_settings || {};
      const previous = {
        profileVisibility: person?.profile_visibility ?? saved.profileVisibility ?? defaultAccountPrivacy,
        contactVisibility: person?.phone_visibility ?? saved.contactVisibility ?? defaultAccountPrivacy,
        addressVisibility: person?.address_visibility ?? saved.addressVisibility ?? defaultAccountPrivacy,
        dobVisibility: person?.dob_visibility ?? saved.dobVisibility ?? defaultAccountPrivacy,
      };
      const effective = {
        profileVisibility: dto.profileVisibility ?? previous.profileVisibility,
        contactVisibility: dto.contactVisibility ?? previous.contactVisibility,
        addressVisibility: dto.addressVisibility ?? previous.addressVisibility,
        dobVisibility: dto.dobVisibility ?? previous.dobVisibility,
      };
      // Holds for every known date, also while the minimum-age setting is off.
      if (dto.showInFamilyLine
        && (person?.living_minor || isMinor((await loadAccountBirthDate(txClient, userId)).birthDate, todayInNepal()) === true)) {
        throw minorVisibilityLocked(['showInFamilyLine']);
      }
      if ((await this.minorState(userId, txClient)).minor) {
        const widened = (Object.keys(MINOR_MAX_SCOPE) as MinorPrivacyField[])
          .filter(key => dto[key] !== undefined && scopeExceeds(dto[key] as VisibilityScope, MINOR_MAX_SCOPE[key]));
        if (widened.length) throw minorVisibilityLocked(widened);
        // Omitted fields are clamped too, so stored values never stay wider than the locked defaults.
        for (const key of Object.keys(MINOR_MAX_SCOPE) as MinorPrivacyField[]) {
          if (scopeExceeds(effective[key] as VisibilityScope, MINOR_MAX_SCOPE[key])) effective[key] = MINOR_MAX_SCOPE[key];
        }
      }
      // Community sharing also checks the account scopes. Keep any stricter
      // account setting when a linked member edits a different field.
      const accountScope = (key: keyof typeof effective) => {
        const account = saved[key] ?? defaultAccountPrivacy;
        if (dto[key] !== undefined || !person) return effective[key];
        const accountRank = scopes.indexOf(account);
        const personRank = scopes.indexOf(effective[key]);
        if (accountRank < 0 || personRank < 0) return defaultAccountPrivacy;
        return accountRank > personRank ? account : effective[key];
      };
      const effectiveAccount = {
        profileVisibility: accountScope('profileVisibility'),
        contactVisibility: accountScope('contactVisibility'),
        addressVisibility: accountScope('addressVisibility'),
        dobVisibility: accountScope('dobVisibility'),
      };
      const updatedUserRes = await txClient.query(
        `UPDATE user_accounts 
         SET privacy_settings = $1, analytics_opt_out = $2, updated_at = NOW() 
         WHERE id = $3 RETURNING person_id`,
        [JSON.stringify(effectiveAccount), nextOptOut, userId],
      );
      const user = updatedUserRes.rows[0];
      if (!user) throw new NotFoundException('User not found');
      if (severalFamiliesEnabled(this.appConfig)) user.person_id = existing.person_id;

      if (user.person_id) {
        await txClient.query(
          `UPDATE persons 
           SET phone_visibility = $1,
               address_visibility = $2,
               profile_visibility = $3,
               dob_visibility = $4,
               show_in_family_line = $6,
               updated_at = NOW()
           WHERE id = $5`,
          [
            effective.contactVisibility,
            effective.addressVisibility,
            effective.profileVisibility,
            effective.dobVisibility,
            user.person_id,
            showInFamilyLine,
          ],
        );
      }

      if (nextOptOut && (!previousOptOut || dto.analyticsOptOut === true)) {
        await this.analytics?.deleteAccountEvents(userId, txClient);
      }

      await this.auditOutboxRepo.recordAuditIntent(
        {
          action: 'PRIVACY_SETTINGS_UPDATED',
          entityType: 'USER_ACCOUNT',
          entityId: userId,
          actorId: userId,
          actorRole: 'MEMBER',
          oldValue: { ...previous, analyticsOptOut: previousOptOut, showInFamilyLine: person?.show_in_family_line },
          newValue: { ...effective, analyticsOptOut: nextOptOut, showInFamilyLine },
        },
        txClient,
      );

      return {
        profileVisibility: effective.profileVisibility,
        contactVisibility: effective.contactVisibility,
        addressVisibility: effective.addressVisibility,
        dobVisibility: effective.dobVisibility,
        analyticsOptOut: nextOptOut,
        ...(showInFamilyLine === undefined ? {} : { showInFamilyLine }),
      };
    };

    if (client) {
      return runner(client);
    }
    return this.db.transaction(runner);
  }

  async uploadClaimEvidence(userId:string,body:any){
    allowedFields(body,['mimeType','dataBase64','documentType','evidenceNoticeAccepted']);
    if(body.evidenceNoticeAccepted!==true||!['family_photo','event_invitation','clan_record'].includes(body.documentType))
      throw new BadRequestException('Choose permitted limited evidence and acknowledge the collection notice');
    const result=await this.storeProfileImage(userId,body.mimeType,body.dataBase64,undefined,body.documentType);
    return {mediaAssetId:result.assetId,documentType:body.documentType,sha256:result.sha256,quarantineStatus:result.quarantineStatus};
  }

  async uploadPhoto(userId: string, mimeType: string, base64Data: string, cropInput?: unknown): Promise<MediaUploadResult> {
    return this.storeProfileImage(userId,mimeType,base64Data,cropInput);
  }

  private async storeProfileImage(userId: string, mimeType: string, base64Data: string, cropInput?: unknown, evidenceType?:string, familyId?:string, group?:{id:string;allow:(client:import('pg').PoolClient)=>Promise<void>}): Promise<MediaUploadResult> {
    const crop = validateImageCrop(cropInput);
    const validMimes = ['image/jpeg', 'image/png', 'image/webp'];
    if (!validMimes.includes(mimeType)) {
      throw new BadRequestException('Invalid image MIME type. Supported formats: JPEG, PNG, WebP');
    }

    if(typeof base64Data!=='string'||!base64Data.length||base64Data.length>Math.ceil(10*1024*1024/3)*4||base64Data.length%4!==0||!/^[A-Za-z0-9+/]*={0,2}$/.test(base64Data))throw new BadRequestException('Invalid or oversized image data');
    const buffer = Buffer.from(base64Data, 'base64');
    if(buffer.toString('base64')!==base64Data)throw new BadRequestException('Invalid image data');
    if (buffer.length === 0) {
      throw new BadRequestException('Empty file data provided');
    }
    if (buffer.length > 10 * 1024 * 1024) {
      throw new BadRequestException('File exceeds maximum size limit (10MB)');
    }

    // Magic bytes verification
    const isJpeg = buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff;
    const isPng = buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4e && buffer[3] === 0x47;
    const isWebp = buffer.toString('utf8', 0, 4) === 'RIFF' && buffer.toString('utf8', 8, 12) === 'WEBP';

    if (mimeType === 'image/png' && !isPng) {
      throw new BadRequestException('File header does not match PNG format');
    }
    if (mimeType === 'image/jpeg' && !isJpeg) {
      throw new BadRequestException('File header does not match JPEG format');
    }
    if (mimeType === 'image/webp' && !isWebp) {
      throw new BadRequestException('File header does not match WebP format');
    }
    if (!isJpeg && !isPng && !isWebp) {
      throw new BadRequestException('File magic bytes do not match declared image format');
    }

    const sha256 = crypto.createHash('sha256').update(buffer).digest('hex');
    const assetId = crypto.randomUUID();
    const ext = mimeType === 'image/jpeg' ? 'jpg' : mimeType === 'image/png' ? 'png' : 'webp';
    const fileName = `${evidenceType?'evidence':'avatar'}_${assetId}.${ext}`;
    const scanResult = await this.malwareScanner.scanFile(buffer, fileName);
    if(scanResult.status==='CLEAN') await this.processor.inspect(buffer,mimeType);
    const bucket = familyId || group ? 'private-family-pictures' : 'private-profiles';
    const storagePath = await this.storage.put(bucket, fileName, buffer, mimeType,userId);

    try {
      const quarantineStatus=scanResult.status===ScanResultStatus.CLEAN?'CLEAN':scanResult.status===ScanResultStatus.INFECTED?'QUARANTINED':'SCANNER_FAILED';
      await this.db.transaction(async client=>{
        if (familyId) await this.lockFamilyPictureAdmin(client, userId, familyId);
        if (group) await group.allow(client);
        const account=(await client.query('SELECT is_active,is_suspended,deleted_at FROM user_accounts WHERE id=$1 FOR UPDATE',[userId])).rows[0];
        if(!account?.is_active||account.is_suspended||account.deleted_at)throw new ForbiddenException('Active account required to upload a photo');
        await client.query(`INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status,storage_path,scan_evidence)
          VALUES($1,$2,$3,$10,$3,$4,$5,$6,TRUE,$7,'ACTIVE',$8,$9)`,
          [assetId,userId,fileName,mimeType,buffer.length,sha256,quarantineStatus,storagePath,JSON.stringify(scanResult.evidence),bucket]);
        if (familyId) await client.query('UPDATE media_assets SET family_picture_family_id=$2 WHERE id=$1', [assetId,familyId]);
        if (group) await client.query('UPDATE media_assets SET family_group_picture_group_id=$2 WHERE id=$1', [assetId,group.id]);
        if(quarantineStatus==='CLEAN'&&!evidenceType){
          if(this.images)await this.images.enqueue(client,assetId,crop);
          if (familyId) {
            const previous=(await client.query<{picture_asset_id:string|null}>('SELECT picture_asset_id FROM families WHERE id=$1',[familyId])).rows[0]?.picture_asset_id;
            await client.query('UPDATE families SET picture_asset_id=$2,updated_at=NOW() WHERE id=$1', [familyId,assetId]);
            if(previous)await this.retireFamilyPicture(client,previous);
            await this.auditOutboxRepo.recordAuditIntent({action:'FAMILY_PICTURE_CHANGED',entityType:'FAMILY',entityId:familyId,actorId:userId,actorRole:'MEMBER',oldValue:null,newValue:{}},client);
          } else if (!group) await this.writePhoto(client, userId, assetId);
        }
        await this.auditOutboxRepo.recordAuditIntent({action:evidenceType?'PROFILE_CLAIM_EVIDENCE_UPLOADED':group?'FAMILY_GROUP_PICTURE_UPLOADED':'PROFILE_PHOTO_UPLOADED',entityType:'MEDIA_ASSET',entityId:assetId,actorId:userId,actorRole:'MEMBER',newValue:{quarantineStatus,sha256,...(evidenceType?{documentType:evidenceType}:{})}},client);
      });
      if(quarantineStatus==='QUARANTINED')throw new BadRequestException(`File failed security scan and was quarantined: ${scanResult.threatName||'Malware detected'}`);
      if(quarantineStatus!=='CLEAN')throw new ServiceUnavailableException('Malware scanner engine is currently unavailable. File kept inaccessible in quarantine (fail-closed).');
      return {assetId,url:familyId ? familyPictureUrl(familyId,assetId)! : this.generateSignedMediaUrl(assetId,userId,3600),sha256,sizeBytes:buffer.length,mimeType,quarantineStatus:'CLEAN',scanEvidence:scanResult.evidence};
    } catch (error) {
      // A missing commit acknowledgement must never remove committed bytes.
      try { const stored = await this.db.query('SELECT id FROM media_assets WHERE id=$1', [assetId]);
        if (!stored.rows.length) await this.storage.remove({bucket,file_name:fileName,storage_key:fileName,storage_path:storagePath});
      } catch {}
      throw error;
    }
  }

  /** Same byte validation, scanner, dimensions, crop and derivatives as a personal photo. */
  async uploadFamilyPicture(userId: string, familyId: string, body: unknown) {
    const id = uuid(familyId,'family');
    allowedFields(body,['mimeType','dataBase64','crop']);
    const input = body as Record<string,unknown>;
    if (typeof input.mimeType !== 'string' || typeof input.dataBase64 !== 'string') throw new BadRequestException('Image data required');
    await this.db.transaction(tx=>this.lockFamilyPictureAdmin(tx,userId,id));
    return this.storeProfileImage(userId,input.mimeType,input.dataBase64,input.crop,undefined,id);
  }

  /** A picture proposed for a big family: stored like a family picture. `allow` says who may, before and after the bytes are processed. */
  async uploadGroupPicture(userId: string, groupId: string, mimeType: string, base64Data: string, allow: (client: import('pg').PoolClient) => Promise<void>) {
    await this.db.transaction(allow);
    const stored = await this.storeProfileImage(userId, mimeType, base64Data, undefined, undefined, undefined, { id: groupId, allow });
    return { pictureAssetId: stored.assetId };
  }

  /** The bytes of a stored picture the caller has already authorized. */
  async readPicture(asset: Parameters<MediaStorageService['read']>[0] & { file_name: string; mime_type: string; byte_size: number }, variant: string) {
    if (variant !== 'original') {
      if (!this.images) throw new ServiceUnavailableException('Image processing unavailable');
      return this.images.read(asset, variant);
    }
    return { buffer: await this.storage.read(asset), fileName: asset.file_name, mimeType: asset.mime_type, byteSize: asset.byte_size };
  }

  /** A picture that was replaced is removed like a replaced family picture. */
  async retirePicture(tx: import('pg').PoolClient, assetId: string) {
    await this.retireFamilyPicture(tx, assetId);
  }

  private async lockFamilyPictureAdmin(client: import('pg').PoolClient, userId: string, familyId: string) {
    // Lock order matches the family name editor. Membership is rechecked after processing the bytes.
    const family = (await client.query('SELECT id FROM families WHERE id=$1 AND status=\'ACTIVE\' FOR UPDATE',[familyId])).rows[0];
    const membership = (await client.query<{role:string}>(`SELECT m.role FROM family_memberships m
      JOIN user_accounts u ON u.id=m.account_id WHERE m.account_id=$1 AND m.family_id=$2 AND m.status='ACTIVE'
      AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL FOR UPDATE OF m FOR SHARE OF u`,[userId,familyId])).rows[0];
    if (!family || !membership) throw new NotFoundException('Family not found');
    if (!['OWNER','ADMIN'].includes(membership.role)) throw new ForbiddenException({errorCode:'FAMILY_ADMIN_REQUIRED'});
  }

  async removeFamilyPicture(userId: string, familyId: string) {
    const id=uuid(familyId,'family');
    return this.db.transaction(async tx=>{
      await this.lockFamilyPictureAdmin(tx,userId,id);
      const previous=(await tx.query<{picture_asset_id:string|null}>('SELECT picture_asset_id FROM families WHERE id=$1',[id])).rows[0]?.picture_asset_id;
      if(!previous)return {removed:true};
      await tx.query('UPDATE families SET picture_asset_id=NULL,updated_at=NOW() WHERE id=$1',[id]);
      if(previous)await this.retireFamilyPicture(tx,previous);
      await this.auditOutboxRepo.recordAuditIntent({action:'FAMILY_PICTURE_CHANGED',entityType:'FAMILY',entityId:id,actorId:userId,actorRole:'MEMBER',oldValue:null,newValue:{}},tx);
      return {removed:true};
    });
  }

  private async retireFamilyPicture(tx: import('pg').PoolClient, assetId: string) {
    const asset=(await tx.query<{retention_status:string;storage_path:string}>('SELECT retention_status,storage_path FROM media_assets WHERE id=$1 FOR UPDATE',[assetId])).rows[0];
    if(!asset || asset.retention_status==='LEGAL_HOLD')return;
    await tx.query("UPDATE media_assets SET retention_status='DELETED' WHERE id=$1",[assetId]);
    await tx.query("INSERT INTO media_deletion_queue(asset_id,storage_path,status) VALUES($1,$2,'PENDING')",[assetId,asset.storage_path]);
  }

  async getFamilyPicture(userId: string, familyId: string, assetId: string, variant='display') {
    uuid(familyId,'family');
    // A missing picture reference reveals nothing about the family or its membership.
    if (assetId === undefined) throw new NotFoundException('Family picture not found');
    uuid(assetId,'picture');
    return this.db.transaction(async tx=>{
      const asset=(await tx.query(`SELECT a.* FROM families f JOIN family_memberships m ON m.family_id=f.id
        JOIN user_accounts u ON u.id=m.account_id JOIN media_assets a ON a.id=f.picture_asset_id AND a.family_picture_family_id=f.id
        WHERE f.id=$1 AND a.id=$3 AND f.status='ACTIVE' AND m.account_id=$2 AND m.status='ACTIVE'
        AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
        AND a.bucket='private-family-pictures' AND a.is_private AND a.quarantine_status='CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')
        FOR SHARE OF f,m,u,a`,[familyId,userId,assetId])).rows[0];
      if(!asset)throw new NotFoundException('Family picture not found');
      return this.readPicture(asset,variant);
    });
  }

  async imageProcessing(assetId:string,viewer:any,retry=false) {
    await this.authorizedProfileAsset(assetId,viewer);
    if(!this.images)throw new ServiceUnavailableException('Image processing unavailable');
    return retry?this.images.retry(assetId):this.images.status(assetId);
  }

  async removePhoto(userId:string) {
    const result=await this.db.transaction(async client=>{
      const account=(await client.query('SELECT avatar_asset_id FROM user_accounts WHERE id=$1 FOR UPDATE',[userId])).rows[0];
      if(!account)throw new NotFoundException('User account not found');
      if (severalFamiliesEnabled(this.appConfig)) {
        const place = this.photoPlace(userId);
        await client.query('SELECT initialize_family_photo($1)', [userId]);
        const own = (await client.query<{ avatar_asset_id: string | null }>(
          `SELECT p.avatar_asset_id FROM persons p JOIN family_memberships m ON m.person_id=p.id AND m.family_id=p.family_id
           WHERE p.id=$1 AND p.claimed_user_id=$2 AND m.account_id=$2 AND m.status='ACTIVE' AND m.family_id=$3 FOR UPDATE OF p,m`,
          [place.personId, userId, place.familyId])).rows[0];
        if (!own) throw new ForbiddenException('Family place is no longer available');
        account.avatar_asset_id = own.avatar_asset_id;
      }
      if(!account.avatar_asset_id)return {removed:true,retainedForEvidence:false};
      const asset=(await client.query('SELECT * FROM media_assets WHERE id=$1 FOR UPDATE',[account.avatar_asset_id])).rows[0];
      if(!asset||asset.uploader_user_id!==userId||asset.bucket!=='private-profiles')throw new ForbiddenException('Photo ownership mismatch');
      const evidence=await client.query('SELECT 1 FROM claim_evidence_attachments WHERE media_asset_id=$1 LIMIT 1',[asset.id]);
      const otherEvidence = severalFamiliesEnabled(this.appConfig)
        ? (await client.query('SELECT 1 FROM change_request_evidence_attachments WHERE media_asset_id=$1 LIMIT 1', [asset.id])).rows.length > 0 : false;
      const retainedForEvidence=evidence.rows.length>0||otherEvidence||asset.retention_status==='LEGAL_HOLD';
      if (severalFamiliesEnabled(this.appConfig)) await this.writePhoto(client, userId, null);
      else await client.query('UPDATE user_accounts SET avatar_asset_id=NULL,updated_at=NOW() WHERE id=$1',[userId]);
      const stillUsed = severalFamiliesEnabled(this.appConfig)
        ? (await client.query(`SELECT 1 FROM persons WHERE avatar_asset_id=$1
           UNION ALL SELECT 1 FROM user_accounts WHERE avatar_asset_id=$1
           UNION ALL SELECT 1 FROM profile_claims WHERE join_profile IS NOT NULL AND join_profile->>'avatar'=$1::text
           UNION ALL SELECT 1 FROM family_code_join_requests WHERE join_profile IS NOT NULL AND join_profile->>'avatar'=$1::text
           UNION ALL SELECT 1 FROM relative_invitations WHERE join_profile IS NOT NULL AND join_profile->>'avatar'=$1::text
           LIMIT 1`, [asset.id])).rows.length > 0 : false;
      if(!retainedForEvidence && !stillUsed){
        await client.query("UPDATE media_assets SET retention_status='DELETED' WHERE id=$1",[asset.id]);
        await client.query("INSERT INTO media_deletion_queue(asset_id,storage_path,status) VALUES($1,$2,'PENDING')",[asset.id,asset.storage_path]);
      }
      await this.auditOutboxRepo.recordAuditIntent({action:'PROFILE_PHOTO_REMOVED',entityType:'MEDIA_ASSET',entityId:asset.id,actorId:userId,actorRole:'MEMBER',newValue:{retainedForEvidence}},client);
      return {removed:true,retainedForEvidence};
    });
    await this.processMediaDeletionQueue();return result;
  }

  private photoPlace(userId: string) {
    const place = requestPlace();
    if (!place || place.accountId !== userId || !place.personId) {
      throw new ForbiddenException({ errorCode: 'FAMILY_NOT_CHOSEN', message: 'Choose an available family place.' });
    }
    return place;
  }

  /** The caller holds the account row, shared with activation and account deletion. */
  private async writePhoto(client: import('pg').PoolClient, userId: string, assetId: string | null): Promise<void> {
    if (!severalFamiliesEnabled(this.appConfig)) {
      await client.query('UPDATE user_accounts SET avatar_asset_id=$1,updated_at=NOW() WHERE id=$2', [assetId,userId]);
      return;
    }
    const place = this.photoPlace(userId);
    await client.query('SELECT initialize_family_photo($1)', [userId]);
    const changed = await client.query(
      `UPDATE persons p SET avatar_asset_id=$1,version=p.version+1,updated_at=NOW()
       FROM family_memberships m WHERE p.id=$2 AND p.family_id=$3 AND p.claimed_user_id=$4 AND p.is_claimed
         AND NOT p.is_archived AND m.account_id=$4 AND m.family_id=p.family_id AND m.person_id=p.id AND m.status='ACTIVE'`,
      [assetId,place.personId,place.familyId,userId]);
    if (!changed.rowCount) throw new ForbiddenException('Family place is no longer available');
    // The retained account avatar is only the legacy family's compatibility cache.
    // Keep it current so disabling the switch cannot bring that family's removed photo back.
    await client.query('UPDATE user_accounts SET avatar_asset_id=$1,updated_at=NOW() WHERE id=$2 AND legacy_family_id=$3',
      [assetId,userId,place.familyId]);
  }

  generateSignedMediaUrl(assetId: string, userId: string, expiresInSec: number = 3600): string {
    const expiresAt = Math.floor(Date.now() / 1000) + expiresInSec;
    const payload = `${assetId}:${userId}:${expiresAt}`;
    const hmac = crypto.createHmac('sha256', this.hmacSecret).update(payload).digest('hex');
    return `/profile/media/${assetId}?expires=${expiresAt}&user=${userId}&sig=${hmac}`;
  }

  verifySignedMediaUrl(assetId: string, userId: string, expiresAt: number, signature: string): boolean {
    if (!/^[a-f0-9]{64}$/i.test(signature)) return false;
    if (Math.floor(Date.now() / 1000) > expiresAt) {
      return false;
    }
    const payload = `${assetId}:${userId}:${expiresAt}`;
    const expected = crypto.createHmac('sha256', this.hmacSecret).update(payload).digest('hex');
    return crypto.timingSafeEqual(Buffer.from(signature, 'hex'), Buffer.from(expected, 'hex'));
  }

  private async authorizedProfileAsset(
    assetId: string,
    viewer?: { id: string; roles: string[] },
    queryUser?: string,
    queryExpires?: string,
    querySig?: string,
  ) {
    if (!viewer || !viewer.id) {
      throw new UnauthorizedException('Authentication required to access media asset');
    }

    uuid(assetId,'media asset');
    const assetRes = await this.db.query('SELECT * FROM media_assets WHERE id = $1' + profileAssetScopeSql(), [assetId]);
    const asset = assetRes.rows[0];
    if (!asset) {
      throw new NotFoundException('Media asset not found');
    }

    if (asset.bucket !== 'private-profiles') {
      throw new NotFoundException('Media asset not found');
    }

    if (asset.quarantine_status !== 'CLEAN') {
      if (asset.quarantine_status === 'SCANNER_FAILED') {
        throw new ForbiddenException('Media asset is inaccessible due to malware scanner failure (fail-closed policy)');
      }
      throw new ForbiddenException('Media asset failed malware scan and has been quarantined');
    }

    if (asset.retention_status === 'DELETED' || asset.retention_status === 'PURGED') {
      throw new NotFoundException('Media asset has been permanently deleted');
    }

    if (queryUser || queryExpires || querySig) {
      if (!queryUser || !queryExpires || !querySig) {
        throw new UnauthorizedException('Incomplete media URL signature parameters');
      }
      const exp = parseInt(queryExpires, 10);
      if (isNaN(exp) || exp < Math.floor(Date.now() / 1000) || !this.verifySignedMediaUrl(assetId, queryUser, exp, querySig)) {
        throw new UnauthorizedException('Invalid or expired media URL signature');
      }
      if (queryUser !== viewer.id) {
        throw new ForbiddenException('Signed URL user mismatch: signature was issued for another user account');
      }
    }

    const isAdmin = viewer.roles && (viewer.roles.includes('SUPER_ADMIN') || viewer.roles.includes('CENTRAL_ADMIN'));
    const isOwner = asset.uploader_user_id === viewer.id || asset.owner_user_id === viewer.id;

    if (!isAdmin && !isOwner) {
      throw new ForbiddenException('You do not have permission to access or stream this media asset');
    }
    await attachedEvidenceAccess(this.db, asset, viewer);

    return asset;
  }

  async getMediaAsset(assetId:string,viewer?:{id:string;roles:string[]},queryUser?:string,queryExpires?:string,querySig?:string,variant='original') {
    const asset=await this.authorizedProfileAsset(assetId,viewer,queryUser,queryExpires,querySig);
    if (variant !== 'original') { if(!this.images)throw new ServiceUnavailableException('Image processing unavailable');return this.images.read(asset,variant); }
    const buffer = await this.storage.read(asset);
    return {
      buffer,
      fileName: asset.file_name,
      mimeType: asset.mime_type,
      byteSize: asset.byte_size,
    };
  }

  /** "Keep my account": only an account that stayed signed in after asking can still say so here. */
  async keepAccount(userId: string): Promise<{ kept: true }> {
    return this.db.transaction(async (client) => {
      const row = (await client.query('SELECT deletion_effective_at FROM user_accounts WHERE id = $1 AND deleted_at IS NULL FOR UPDATE', [userId])).rows[0];
      if (!row) throw new NotFoundException('User not found');
      if (!row.deletion_effective_at) return { kept: true as const };
      if (new Date(row.deletion_effective_at).getTime() <= Date.now()) throw new ConflictException('The time to keep this account is over');
      await client.query('UPDATE user_accounts SET deletion_requested_at=NULL, deletion_effective_at=NULL, updated_at=NOW() WHERE id=$1', [userId]);
      await this.auditOutboxRepo.recordAuditIntent({
        action: 'ACCOUNT_DELETION_CANCELLED', entityType: 'user_accounts', entityId: userId, actorId: userId, newValue: { cancelledBy: 'keep' },
      }, client);
      return { kept: true as const };
    });
  }

  async requestAccountDeletionChallenge(userId: string): Promise<{ challengeId: string; expiresAt: string; cooldownSeconds: number; otp?: string; confirmCode?: string }> {
    await applyDueFirstEmails(this.db, this.auditOutboxRepo, { userId });
    const userRes = await this.db.query('SELECT phone_number, created_by_qr_at FROM user_accounts WHERE id = $1', [userId]);
    const user = userRes.rows[0];
    if (!user) throw new NotFoundException('User account not found');

    let email: string | null = null;
    // QR-JOIN: an account with no email or phone has nowhere to send a code, and must still be able to leave.
    let confirmOnly = false;
    if (!user.phone_number) {
      const identity = await this.db.query('SELECT email FROM account_email_identities WHERE user_id=$1', [userId]);
      email = identity.rows[0]?.email || null;
      confirmOnly = !email && !!user.created_by_qr_at;
      if (!confirmOnly && (!email || !this.emailProvider)) throw new ServiceUnavailableException('Email reauthentication unavailable');
    }

    const recentRes = await this.db.query(
      `SELECT created_at FROM auth_challenges 
       WHERE user_id = $1 AND action = 'ACCOUNT_DELETION' AND created_at > NOW() - INTERVAL '60 seconds'
       ORDER BY created_at DESC LIMIT 1`,
      [userId],
    );
    if (recentRes.rows.length > 0) {
      throw new BadRequestException({
        errorCode: ErrorCode.OTP_RESEND_COOLDOWN,
        message: 'Please wait 60 seconds before requesting a new account deletion challenge.',
      });
    }

    const otpCode = crypto.randomInt(100000, 1000000).toString();
    const salt = crypto.randomBytes(16).toString('hex');
    const codeHash = crypto.createHash('sha256').update(otpCode + salt).digest('hex');
    const challengeId = `del_chal_${Date.now()}_${crypto.randomBytes(8).toString('hex')}`;
    const expiresAtDate = new Date(Date.now() + 5 * 60 * 1000);

    await this.db.query(
      `INSERT INTO auth_challenges (
        user_id, action, challenge_id, code_hash, salt, phone_number, email_destination, attempts, max_attempts, expires_at
      ) VALUES ($1, 'ACCOUNT_DELETION', $2, $3, $4, $5, $7, 0, 5, $6)`,
      [userId, challengeId, codeHash, salt, user.phone_number, expiresAtDate.toISOString(), email],
    );

    if (email) {
      try {
        await this.emailProvider!.sendCode(email, otpCode, challengeId);
      } catch {
        await this.db.query('UPDATE auth_challenges SET consumed_at=NOW() WHERE challenge_id=$1', [challengeId]);
        throw new ServiceUnavailableException('Email reauthentication unavailable');
      }
    } else if (!confirmOnly && this.smsProvider) {
      try {
        await this.smsProvider.sendOtp(user.phone_number, otpCode);
      } catch (e: any) {
        this.logger.warn(`SMS dispatch failed for account deletion challenge: ${e.message}`);
      }
    }

    this.logger.log(`[DELETION CHALLENGE] Issued cryptographically secured reauthentication challenge for user ${userId}`);

    const resObj: any = {
      challengeId,
      expiresAt: expiresAtDate.toISOString(),
      cooldownSeconds: 60,
    };

    // Nothing to check against but the signed-in phone itself: the app sends this back once the member has
    // ticked "yes". The 30 days in which signing in cancels still apply.
    if (confirmOnly) resObj.confirmCode = otpCode;

    if (process.env.NODE_ENV === 'test') {
      resObj.otp = otpCode;
    }

    return resObj;
  }

  async deleteAccount(
    userId: string,
    reauthChallenge?: { challengeId?: string; otp?: string; password?: string },
  ): Promise<DeleteAccountResponseDto> {
    if (!reauthChallenge || !reauthChallenge.otp) {
      throw new UnauthorizedException({
        errorCode: ErrorCode.UNAUTHORIZED,
        message: 'Explicit reauthentication challenge (OTP) is mandatory for account deletion',
      });
    }

    let isIncorrectOtp = false;

    const result = await this.db.transaction(async (client) => {
      // 1. Lock challenge record inside transaction FIRST for 100% atomic verification decision
      const chalQuery = reauthChallenge.challengeId
        ? `SELECT * FROM auth_challenges WHERE user_id = $1 AND challenge_id = $2 AND action = 'ACCOUNT_DELETION' FOR UPDATE`
        : `SELECT * FROM auth_challenges WHERE user_id = $1 AND action = 'ACCOUNT_DELETION' ORDER BY created_at DESC LIMIT 1 FOR UPDATE`;
      const chalParams = reauthChallenge.challengeId ? [userId, reauthChallenge.challengeId] : [userId];

      const chalRes = await client.query(chalQuery, chalParams);
      const challenge = chalRes.rows[0];

      if (!challenge) {
        throw new UnauthorizedException('No active account deletion challenge found. Request a challenge first.');
      }

      if (challenge.consumed_at) {
        throw new UnauthorizedException('Reauthentication challenge has already been consumed (single-use policy)');
      }

      if (new Date(challenge.expires_at).getTime() < Date.now()) {
        throw new UnauthorizedException('Reauthentication challenge has expired');
      }

      if (challenge.attempts >= challenge.max_attempts) {
        throw new UnauthorizedException('Maximum verification attempts exceeded for this challenge');
      }

      const computedHash = crypto.createHash('sha256').update(reauthChallenge.otp + challenge.salt).digest('hex');
      if (computedHash !== challenge.code_hash) {
        await client.query('UPDATE auth_challenges SET attempts = attempts + 1 WHERE id = $1', [challenge.id]);
        isIncorrectOtp = true;
        return null;
      }

      // Mark challenge consumed atomically inside transaction
      await client.query('UPDATE auth_challenges SET consumed_at = NOW() WHERE id = $1', [challenge.id]);

      const user = (await client.query(
        'SELECT id, deleted_at, deletion_requested_at, deletion_effective_at FROM user_accounts WHERE id = $1 FOR UPDATE', [userId])).rows[0];
      if (!user || user.deleted_at) throw new NotFoundException('User not found');
      // The owner of a family others are in hands it over first.
      await assertNoFamilyLeftOwnerless(client, userId);

      // Doc 19 section 2 steps 1-2: the OTP-confirmed request starts a 30-day grace period. Nothing is removed yet.
      // Repeating the request while one is pending keeps the original dates.
      const requestedAt = user.deletion_requested_at ? new Date(user.deletion_requested_at) : new Date();
      const effectiveAt = user.deletion_effective_at
        ? new Date(user.deletion_effective_at)
        : new Date(requestedAt.getTime() + ACCOUNT_DELETION_GRACE_DAYS * 86400000);
      if (!user.deletion_effective_at) {
        await client.query(
          'UPDATE user_accounts SET deletion_requested_at=$2, deletion_effective_at=$3, updated_at=NOW() WHERE id=$1',
          [userId, requestedAt.toISOString(), effectiveAt.toISOString()]);
        await this.auditOutboxRepo.recordAuditIntent({
          action: 'ACCOUNT_DELETION_REQUESTED', entityType: 'user_accounts', entityId: userId, actorId: userId,
          actorRole: 'MEMBER', newValue: { graceDays: ACCOUNT_DELETION_GRACE_DAYS, effectiveAt: effectiveAt.toISOString() },
        }, client);
      }
      // QR-JOIN: no email and no phone, so this account could never sign in again to cancel. Its phone stays
      // signed in for the 30 days, can keep the account, and the family is told, in case the phone was taken.
      const staySignedIn = (await client.query(`SELECT 1 WHERE ${noWayBackSql('$1::uuid')}`, [userId])).rows.length > 0;
      if (staySignedIn && !user.deletion_effective_at) {
        await tellAccountKeepers(client, this.auditOutboxRepo, userId, { action: 'FAMILY_SAFETY_DELETION', entityType: 'user_accounts', entityId: userId });
      }
      // Sign everybody else out everywhere and stop pushes during the grace period. Signing in again cancels.
      if (!staySignedIn) {
        await client.query('DELETE FROM user_sessions WHERE user_id = $1', [userId]);
        await client.query('DELETE FROM push_token_registrations WHERE user_id = $1', [userId]);
      }

      return {
        success: true,
        scheduled: true,
        ...(staySignedIn ? { staySignedIn: true } : {}),
        message: staySignedIn
          ? 'तपाईंको खाता ३० दिनपछि हट्छ। त्यसअघि यही फोनबाट रोक्न सकिन्छ। (Your account will be deleted after 30 days. Until then you can keep it from this phone.)'
          : 'तपाईंको खाता हटाउने अनुरोध दर्ता भयो। ३० दिनभित्र फेरि साइन इन गरेमा रद्द हुन्छ। वंशवृक्ष तथ्याङ्क सुरक्षित रहन्छ। (Deletion scheduled; signing in within 30 days cancels it. Genealogy is preserved.)',
        genealogyPreserved: true,
        deletedAt: requestedAt.toISOString(),
        deletionEffectiveAt: effectiveAt.toISOString(),
      };
    });

    if (isIncorrectOtp) {
      throw new UnauthorizedException('Invalid reauthentication challenge OTP');
    }

    return result!;
  }

  /** Step 5 of the deletion flow. Never throws and never logs the address; the caller has already committed. */
  async sendAccountDeletedNotice(email: string, requestId: string): Promise<boolean> {
    if (!this.emailProvider) return false;
    try {
      await this.emailProvider.sendAccountDeletedNotice(email, requestId);
      return true;
    } catch {
      this.logger.warn('ACCOUNT_DELETION_NOTICE_FAILED');
      return false;
    }
  }

  async processMediaDeletionQueue(): Promise<number> {
    let processed = 0;
    try {
      const pendingRes = await this.db.query(
        "SELECT id FROM media_deletion_queue WHERE status = 'PENDING' ORDER BY attempts, created_at LIMIT 50",
      );
      for (const pending of pendingRes.rows) {
        try {
          const removed = await this.db.transaction(async client => {
            // Serialize both retention changes and other cleanup workers until bytes are removed.
            const row = (await client.query(
              `SELECT a.*, q.id AS queue_id, q.storage_path AS queued_path FROM media_deletion_queue q
               JOIN media_assets a ON a.id=q.asset_id WHERE q.id=$1 AND q.status='PENDING'
               FOR UPDATE OF q,a SKIP LOCKED`, [pending.id],
            )).rows[0];
            if (!row) return false;
            if (row.queued_path !== row.storage_path || !['DELETED','PURGED'].includes(row.retention_status)) throw new Error('Media deletion location or retention mismatch');
            await this.storage.remove(row);
            await client.query("UPDATE media_deletion_queue SET status='PROCESSED', processed_at=NOW(), error_message=NULL WHERE id=$1", [row.queue_id]);
            return true;
          });
          if (removed) processed++;
        } catch (err: any) {
          await this.db.query(
            "UPDATE media_deletion_queue SET attempts=attempts+1, error_message=$1 WHERE id=$2 AND status='PENDING'",
            [String(err.message).slice(0,1000), pending.id],
          );
        }
      }
    } catch (e: any) {
      this.logger.warn(`Media deletion queue processing encountered error: ${e.message}`);
    }
    return processed;
  }

  async reviewLegalHold(
    holdId: string,
    reviewerId: string,
    decision: 'MAINTAIN' | 'RELEASE',
    notes?: string,
  ) {
    const holdRes = await this.db.query('SELECT * FROM data_retention_records WHERE id = $1', [holdId]);
    const hold = holdRes.rows[0];
    if (!hold) throw new NotFoundException('Data retention record not found');

    if (decision === 'RELEASE') {
      await this.db.transaction(async (client) => {
        await client.query(
          `UPDATE data_retention_records 
           SET released_at = NOW(), released_by = $1, release_conditions = COALESCE($2, release_conditions)
           WHERE id = $3`,
          [reviewerId, notes, holdId],
        );

        if (hold.asset_id) {
          // Multi-hold protection: ensure no other active (unreleased) holds exist for this asset
          const otherHoldsRes = await client.query(
            `SELECT COUNT(*) as cnt FROM data_retention_records WHERE asset_id = $1 AND id != $2 AND released_at IS NULL`,
            [hold.asset_id, holdId],
          );
          const otherHoldsCount = parseInt(otherHoldsRes.rows[0]?.cnt || '0', 10);
          if (otherHoldsCount === 0) {
            await client.query(
              `UPDATE media_assets SET retention_status = 'PURGED' WHERE id = $1`,
              [hold.asset_id],
            );

            const assetRes = await client.query('SELECT storage_path FROM media_assets WHERE id = $1', [hold.asset_id]);
            if (assetRes.rows[0]?.storage_path) {
              await client.query(
                `INSERT INTO media_deletion_queue (asset_id, storage_path, status) VALUES ($1, $2, 'PENDING')`,
                [hold.asset_id, assetRes.rows[0].storage_path],
              );
            }
          }
        }
      });

      await this.processMediaDeletionQueue();
      return { success: true, status: 'RELEASED' };
    }

    await this.db.query(
      `UPDATE data_retention_records SET review_scheduled_at = NOW() + INTERVAL '180 days' WHERE id = $1`,
      [holdId],
    );
    return { success: true, status: 'MAINTAINED' };
  }

  async getPrivacy(userId: string): Promise<PrivacySettingsDto> {
    const me = await this.getMe(userId);
    return me.privacy;
  }

  async getPreferences(userId: string): Promise<NotificationPreferencesDto> {
    const me = await this.getMe(userId);
    return me.preferences;
  }

  async updateNotificationPreferences(
    userId: string,
    dto: NotificationPreferencesDto,
    client?: any,
  ): Promise<NotificationPreferencesDto> {
    if (severalFamiliesEnabled(this.appConfig)) allowedFields(dto, ['pushEnabled','smsEnabled','emailEnabled','familyEventsEnabled','juthoAlertsEnabled','communityPostsEnabled','birthdaysEnabled']);
    await this.db.query(
      `INSERT INTO notification_preferences (
        user_id, push_enabled, sms_enabled, email_enabled, 
        family_events_enabled, jutho_alerts_enabled, community_posts_enabled, updated_at
      ) VALUES ($1, $2, $3, $4, $5, $6, $7, NOW())
      ON CONFLICT (user_id) DO UPDATE SET
        push_enabled = EXCLUDED.push_enabled,
        sms_enabled = EXCLUDED.sms_enabled,
        email_enabled = EXCLUDED.email_enabled,
        family_events_enabled = EXCLUDED.family_events_enabled,
        jutho_alerts_enabled = EXCLUDED.jutho_alerts_enabled,
        community_posts_enabled = EXCLUDED.community_posts_enabled,
        updated_at = NOW()`,
      [
        userId,
        dto.pushEnabled ?? true,
        dto.smsEnabled ?? true,
        dto.emailEnabled ?? false,
        dto.familyEventsEnabled ?? true,
        dto.juthoAlertsEnabled ?? true,
        dto.communityPostsEnabled ?? true,
      ],
      client,
    );
    const fields = ['pushEnabled','smsEnabled','emailEnabled','familyEventsEnabled','juthoAlertsEnabled','communityPostsEnabled','birthdaysEnabled'];
    return Object.fromEntries(Object.entries(dto).filter(([key]) => fields.includes(key))) as unknown as NotificationPreferencesDto;
  }

  async getSessions(userId: string): Promise<UserSessionDto[]> {
    const res = await this.db.query(
      `SELECT * FROM user_sessions WHERE user_id = $1 AND revoked_at IS NULL ORDER BY created_at DESC`,
      [userId],
    );
    return res.rows.map((s: any) => ({
      id: s.id,
      deviceName: s.device_name || 'Generic Client',
      ipAddress: s.ip_address || '127.0.0.1',
      userAgent: s.user_agent || 'Unknown Agent',
      createdAt: s.created_at,
      lastActiveAt: s.last_active_at || s.created_at,
      isCurrent: false,
    }));
  }

  async revokeSession(userId: string, sessionId: string): Promise<{ success: boolean }> {
    const res = await this.db.query(
      'UPDATE user_sessions SET revoked_at = CURRENT_TIMESTAMP WHERE id = $1 AND user_id = $2 AND revoked_at IS NULL RETURNING id',
      [sessionId, userId],
    );
    if (res.rows.length === 0) {
      throw new NotFoundException('Session not found or already revoked');
    }
    return { success: true };
  }
}
