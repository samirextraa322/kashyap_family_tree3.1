import { endRequestsWithoutPlace } from '../../database/repositories/family-code-ended';
import { accountOwnsPersonSql, selectedFamilySql } from '../../common/family/request-place';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { hiddenIds } from '../auth';
import { inFamilySql } from '../../database/repositories/families';
import { branchHidden } from '../../database/repositories/branch-wall';
import { accountsWalledFrom } from '../auth';
import { highestRole } from '../auth';
import { isLivingMinor, MinorFacts } from '../../common/privacy/known-minor';
import { assertLifeDates, isoDay } from './life-dates';
import { validatePersonNames } from './validate-person-names';
import {
  Injectable,
  NotFoundException,
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Logger,
  Optional,
  Inject,
} from '@nestjs/common';
import {
  PersonSummaryDto,
  PersonDetailDto,
  TreeNodeDto,
  TreeQueryDto,
  CreatePersonDto,
  AdminCreatePersonDto,
  AdminUpdatePersonDto,
  AdminArchivePersonDto,
  ErrorCode,
  PrivacyVisibility,
  ParentType,
  SpouseStatus,
  LivingStatus,
  Role,
  GenealogyExportQueryDto,
  GenealogyExportDto,
} from '@kashyap/contracts';
import { mockPersons, mockBranches } from '@kashyap/test-fixtures';
import { PersonRepository } from '../../database/repositories/person.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { DatabaseService } from '../../database/database.service';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';
import { FamilyCirclesService } from './privacy/family-circles.service';
import { TreeReader } from './tree-reader';
import { connectedCards, connectedDetail, connectedTree } from './connected-view';
import { PersonPhotoService } from './person-photo.service';
import { DuplicateService } from './duplicate.service';
import { bsOnlyLabel, isBsOnlyDate } from './bs-only-date';
import { PoolClient } from 'pg';
import { reconsiderMinorMark } from './minor-mark';

export const GENEALOGY_TEST_FIXTURE_MODE = 'GENEALOGY_TEST_FIXTURE_MODE';

export interface ActorContext {
  id: string;
  personId?: string;
  roles: Role[];
  roleAssignments?: { role: Role; branchId?: string | null }[];
  branchId?: string;
  branchIds?: string[];
  ipAddress?: string;
  userAgent?: string;
}

/** Every node of a tree, for one batch photo lookup. */
function treeNodes(root: TreeNodeDto): TreeNodeDto[] {
  return [root, ...[...root.spouses, ...root.children, ...(root.ancestors || [])].flatMap(treeNodes)];
}

/** Which fields an edit named. Values only where they say nothing about the person; the rest is just marked as changed. */
const AUDIT_VALUES = ['branchId', 'generation', 'gender', 'livingStatus', 'phoneVisibility', 'addressVisibility', 'dobVisibility',
  'profileVisibility', 'privacyVisibility', 'isMinorProtected', 'showInFamilyLine'];
function changedForAudit(dto: object): Record<string, unknown> {
  return Object.fromEntries(Object.entries(dto).filter(([, value]) => value !== undefined)
    .map(([key, value]) => [key, AUDIT_VALUES.includes(key) ? value : 'changed']));
}

@Injectable()
export class GenealogyService {
  private readonly logger = new Logger(GenealogyService.name);

  // In-memory structures for isolated unit test configuration only (when explicit test fixtures mode is enabled)
  private persons = new Map<string, any>();
  private parentLinks = new Map<string, Set<string>>();
  private childLinks = new Map<string, Set<string>>();
  private spouseLinks = new Map<string, Set<{ spouseId: string; status: SpouseStatus; marriageDateBs?: string }>>();
  private isTestFixtureMode = false;

  /**
   * Create an instance with explicit test fixture mode.
   * This is the ONLY supported way to use in-memory fixtures.
   * Strictly restricted to NODE_ENV='test'.
   * Use this in unit tests instead of `new GenealogyService()`.
   */
  static createWithTestFixtures(): GenealogyService {
    if (process.env.NODE_ENV !== 'test') {
      throw new Error(
        `FATAL SECURITY CONFIGURATION: Test fixture mode is strictly prohibited when NODE_ENV is not 'test'. ` +
        `Current NODE_ENV='${process.env.NODE_ENV}'. Fixture creation rejected.`,
      );
    }
    const instance = new GenealogyService(
      undefined,
      undefined,
      undefined,
      undefined,
      undefined,
      undefined,
      true,
    );
    return instance;
  }

  constructor(
    @Optional() private readonly personRepo?: PersonRepository,
    @Optional() private readonly linkRepo?: GenealogyLinkRepository,
    @Optional() private readonly db?: DatabaseService,
    @Optional() private readonly auditOutboxRepo?: AuditOutboxRepository,
    @Optional() private readonly privacyEngine?: PrivacyEngineService,
    @Optional() private readonly duplicateService?: DuplicateService,
    @Optional() @Inject(GENEALOGY_TEST_FIXTURE_MODE) explicitTestFixtureMode?: boolean,
    @Optional() private readonly familyCircles?: FamilyCirclesService,
    @Optional() private readonly personPhotos?: PersonPhotoService,
  ) {
    // Support legacy unit test constructor signature where 4th argument was boolean
    const isFixtureMode =
      explicitTestFixtureMode === true || (auditOutboxRepo as any) === true;

    if (isFixtureMode) {
      if (process.env.NODE_ENV !== 'test') {
        throw new Error(
          `FATAL SECURITY CONFIGURATION: Test fixture mode is strictly prohibited when NODE_ENV is not 'test'. ` +
          `Current NODE_ENV='${process.env.NODE_ENV}'. Direct constructor opt-in rejected.`,
        );
      }
      this.isTestFixtureMode = true;
      this.resetToFixtures();
      this.logger.warn('GenealogyService initialized in EXPLICIT TEST FIXTURE mode.');
      return;
    }

    if (!this.personRepo || !this.linkRepo || !this.db || !this.auditOutboxRepo || !this.privacyEngine || !this.duplicateService) {
      throw new Error(
        'FATAL CONFIGURATION: GenealogyService requires PersonRepository, GenealogyLinkRepository, DatabaseService, AuditOutboxRepository, PrivacyEngineService, and DuplicateService. ' +
        'Missing runtime dependencies must be resolved. For unit tests, use GenealogyService.createWithTestFixtures().',
      );
    }
  }

  private get isDatabaseAvailable(): boolean {
    return !this.isTestFixtureMode;
  }

  private checkBranchAuthority(actor?: ActorContext, branchId?: string): void {
    if (!actor) return;
    if (this.privacyEngine.isAuthorizedAdmin(actor, branchId)) {
      return;
    }
    throw new ForbiddenException({
      errorCode: ErrorCode.BRANCH_MISMATCH,
      message: 'Branch administrator cannot mutate records outside their assigned branch',
    });
  }

  private checkDualBranchAuthority(actor?: ActorContext, branchA?: string, branchB?: string): void {
    if (!actor) return;
    const allowedA = this.privacyEngine.isAuthorizedAdmin(actor, branchA);
    const allowedB = this.privacyEngine.isAuthorizedAdmin(actor, branchB);
    if (!allowedA || !allowedB) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: 'Branch administrator cannot link records outside their assigned branch',
      });
    }
  }

  public resetToFixtures() {
    this.persons.clear();
    this.parentLinks.clear();
    this.childLinks.clear();
    this.spouseLinks.clear();

    mockPersons.forEach((p) => this.persons.set(p.id, { ...p, version: 1 }));

    this.addParentChildLinkInternal('p-101', 'p-201');
    this.addParentChildLinkInternal('p-101', 'p-202');
    this.addParentChildLinkInternal('p-201', 'p-301');
    this.addParentChildLinkInternal('p-201', 'p-302');
    this.addParentChildLinkInternal('p-301', 'p-401');
    this.addParentChildLinkInternal('p-301', 'p-402');
  }

  private addParentChildLinkInternal(parentId: string, childId: string) {
    if (!this.parentLinks.has(parentId)) this.parentLinks.set(parentId, new Set());
    this.parentLinks.get(parentId)!.add(childId);

    if (!this.childLinks.has(childId)) this.childLinks.set(childId, new Set());
    this.childLinks.get(childId)!.add(parentId);
  }

  async addParentLink(
    parentId: string,
    childId: string,
    parentType: ParentType = ParentType.BIOLOGICAL,
    actor?: ActorContext,
  ): Promise<void> {
    if (parentId === childId) {
      throw new BadRequestException({
        errorCode: ErrorCode.SELF_LINK_PROHIBITED,
        message: 'A person cannot be linked as their own parent',
      });
    }

    if (this.isDatabaseAvailable) {
      return this.db!.transaction(async (client: PoolClient) => {
        // 1. Acquire transaction graph lock to ensure deterministic serialization
        await this.linkRepo!.acquireGraphMutationLock(client);

        const [parent, child] = await Promise.all([
          this.personRepo!.findById(parentId, false, client),
          this.personRepo!.findById(childId, false, client),
        ]);

        if (!parent || !child) {
          throw new NotFoundException({
            errorCode: ErrorCode.PERSON_NOT_FOUND,
            message: 'Parent or Child person record not found',
          });
        }

        // Dual-branch check for both persons
        if (actor) {
          this.checkDualBranchAuthority(actor, parent.branch_id, child.branch_id);
        }

        const existingParents = await this.linkRepo!.getParentsByChildId(childId, client);
        if (existingParents.some((p) => p.parent_id === parentId)) {
          throw new BadRequestException({
            errorCode: ErrorCode.DUPLICATE_PARENT_LINK,
            message: 'Parent link already exists',
          });
        }

        // Check for directed ancestry loop (cycle)
        const wouldCycle = await this.linkRepo!.checkWouldCreateCycle(parentId, childId, client);
        if (wouldCycle) {
          throw new BadRequestException({
            errorCode: ErrorCode.CYCLE_DETECTED,
            message: 'Cannot link parent: this would create an impossible ancestry loop (cycle)',
          });
        }

        await this.linkRepo!.addParentLink(parentId, childId, parentType, client);

        if (actor) await this.recordParentAdded(actor, parentId, childId, parentType, client);
      });
    }

    // In-memory fallback
    if (!this.persons.has(parentId) || !this.persons.has(childId)) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: 'Parent or Child person record not found',
      });
    }

    if (this.parentLinks.get(parentId)?.has(childId)) {
      throw new BadRequestException({
        errorCode: ErrorCode.DUPLICATE_PARENT_LINK,
        message: 'Parent link already exists',
      });
    }

    if (this.isDescendantOf(parentId, childId)) {
      throw new BadRequestException({
        errorCode: ErrorCode.CYCLE_DETECTED,
        message: 'Cannot link parent: this would create an impossible ancestry loop (cycle)',
      });
    }

    this.addParentChildLinkInternal(parentId, childId);
  }

  async removeParentLink(parentId: string, childId: string, actor?: ActorContext): Promise<void> {
    if (this.isDatabaseAvailable) {
      return this.db!.transaction(async (client: PoolClient) => {
        await this.linkRepo!.acquireGraphMutationLock(client);
        const [parent, child] = await Promise.all([
          this.personRepo!.findById(parentId, true, client),
          this.personRepo!.findById(childId, true, client),
        ]);

        // Archived relatives still belong to a branch, so both ends are always checked.
        if (actor) {
          if (!parent || !child) {
            throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'Parent link not found to remove' });
          }
          this.checkDualBranchAuthority(actor, parent.branch_id, child.branch_id);
        }

        const removed = await this.linkRepo!.removeParentLink(parentId, childId, client);
        if (!removed) {
          throw new NotFoundException({
            errorCode: ErrorCode.PERSON_NOT_FOUND,
            message: 'Parent link not found to remove',
          });
        }

        if (actor) await this.recordParentRemoved(actor, parentId, childId, client);
      });
    }

    this.parentLinks.get(parentId)?.delete(childId);
    this.childLinks.get(childId)?.delete(parentId);
  }

  /**
   * One parent put right: the link the admin saw is removed and the right one added, both or neither. Sent again
   * after a lost answer, it finds the work done and writes nothing.
   */
  async replaceParentLink(
    childId: string,
    oldParentId: string,
    newParentId: string,
    parentType: ParentType,
    oldParentType: ParentType | undefined,
    actor: ActorContext,
  ): Promise<void> {
    if (newParentId === childId) {
      throw new BadRequestException({ errorCode: ErrorCode.SELF_LINK_PROHIBITED, message: 'A person cannot be linked as their own parent' });
    }
    if (newParentId === oldParentId) {
      throw new BadRequestException({ errorCode: ErrorCode.DUPLICATE_PARENT_LINK, message: 'Choose a different person as the correct parent' });
    }
    if (!this.isDatabaseAvailable) throw new BadRequestException('Replacing a parent requires the database');

    await this.db!.transaction(async (client: PoolClient) => {
      await this.linkRepo!.acquireGraphMutationLock(client);
      const child = await this.personRepo!.findById(childId, false, client);
      // The wrong parent may be archived, as when a link alone is removed. The right one may not.
      const oldParent = await this.personRepo!.findById(oldParentId, true, client);
      const newParent = await this.personRepo!.findById(newParentId, false, client);
      if (!child || !oldParent || !newParent) {
        throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'Parent or Child person record not found' });
      }
      // What removing asks and what adding asks.
      this.checkDualBranchAuthority(actor, oldParent.branch_id, child.branch_id);
      this.checkDualBranchAuthority(actor, newParent.branch_id, child.branch_id);

      const links = await this.linkRepo!.getParentsByChildId(childId, client);
      const old = links.find((link) => link.parent_id === oldParentId);
      const added = links.find((link) => link.parent_id === newParentId);
      if (!old && added?.parent_type === parentType) return;
      if (!old || (oldParentType && old.parent_type !== oldParentType)) {
        throw new ConflictException({ errorCode: 'PARENT_LINK_CHANGED', message: 'Somebody else corrected this meanwhile. Please look again.' });
      }
      if (added) {
        throw new BadRequestException({ errorCode: ErrorCode.DUPLICATE_PARENT_LINK, message: 'Parent link already exists' });
      }
      if (await this.linkRepo!.checkWouldCreateCycle(newParentId, childId, client)) {
        throw new BadRequestException({
          errorCode: ErrorCode.CYCLE_DETECTED,
          message: 'Cannot link parent: this would create an impossible ancestry loop (cycle)',
        });
      }

      // Removed first, so that the child never has one parent too many.
      await this.linkRepo!.removeParentLink(oldParentId, childId, client);
      await this.recordParentRemoved(actor, oldParentId, childId, client);
      await this.linkRepo!.addParentLink(newParentId, childId, parentType, client);
      await this.recordParentAdded(actor, newParentId, childId, parentType, client);
    });
  }

  private async recordParentAdded(actor: ActorContext, parentId: string, childId: string, parentType: ParentType, client: PoolClient): Promise<void> {
    await this.auditOutboxRepo?.recordAuditIntent(
      {
        actorId: actor.id,
        actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
        ipAddress: actor.ipAddress || '127.0.0.1',
        userAgent: actor.userAgent || 'system',
        action: 'GENEALOGY_ADD_PARENT_LINK',
        entityType: 'parent_link',
        entityId: `${parentId}_${childId}`,
        oldValue: null,
        newValue: { parentId, childId, parentType },
      },
      client,
    );
  }

  private async recordParentRemoved(actor: ActorContext, parentId: string, childId: string, client: PoolClient): Promise<void> {
    await this.auditOutboxRepo?.recordAuditIntent(
      {
        actorId: actor.id,
        actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
        ipAddress: actor.ipAddress || '127.0.0.1',
        userAgent: actor.userAgent || 'system',
        action: 'GENEALOGY_REMOVE_PARENT_LINK',
        entityType: 'parent_link',
        entityId: `${parentId}_${childId}`,
        oldValue: { parentId, childId },
        newValue: null,
      },
      client,
    );
  }

  public isDescendantOf(candidateDescendantId: string, ancestorId: string): boolean {
    const visited = new Set<string>();
    const queue = [ancestorId];

    while (queue.length > 0) {
      const current = queue.shift()!;
      if (current === candidateDescendantId) return true;
      if (visited.has(current)) continue;
      visited.add(current);

      const children = this.parentLinks.get(current);
      if (children) {
        for (const child of children) {
          if (!visited.has(child)) queue.push(child);
        }
      }
    }
    return false;
  }

  async addSpouseLink(
    personId: string,
    spouseId: string,
    status: SpouseStatus = SpouseStatus.CURRENT,
    marriageDateBs?: string,
    actor?: ActorContext,
  ): Promise<void> {
    if (personId === spouseId) {
      throw new BadRequestException({
        errorCode: ErrorCode.SELF_LINK_PROHIBITED,
        message: 'A person cannot be linked as their own spouse',
      });
    }

    if (this.isDatabaseAvailable) {
      return this.db!.transaction(async (client: PoolClient) => {
        await this.linkRepo!.acquireGraphMutationLock(client);

        const [p1, p2] = await Promise.all([
          this.personRepo!.findById(personId, false, client),
          this.personRepo!.findById(spouseId, false, client),
        ]);

        if (!p1 || !p2) {
          throw new NotFoundException({
            errorCode: ErrorCode.PERSON_NOT_FOUND,
            message: 'Person record not found',
          });
        }

        if (actor) {
          this.checkDualBranchAuthority(actor, p1.branch_id, p2.branch_id);
        }

        const previous = (await client.query<{ status: SpouseStatus | null; marriage_date_bs: string | null }>(
          `SELECT status, marriage_date_bs FROM spouse_links
           WHERE (person_id = $1 AND spouse_id = $2) OR (person_id = $2 AND spouse_id = $1)
           ORDER BY (person_id = $1) DESC LIMIT 1`,
          [personId, spouseId],
        )).rows[0];
        await this.linkRepo!.addSpouseLink(personId, spouseId, status, marriageDateBs, client, actor?.id);
        const saved = (await client.query<{ marriage_date_bs: string | null }>(
          'SELECT marriage_date_bs FROM spouse_links WHERE person_id = $1 AND spouse_id = $2', [personId, spouseId],
        )).rows[0];

        if (this.auditOutboxRepo && actor) {
          await this.auditOutboxRepo.recordAuditIntent(
            {
              actorId: actor.id,
              actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
              ipAddress: actor.ipAddress || '127.0.0.1',
              userAgent: actor.userAgent || 'system',
              action: 'GENEALOGY_ADD_SPOUSE_LINK',
              entityType: 'spouse_link',
              entityId: `${personId}_${spouseId}`,
              oldValue: previous ? { personId, spouseId, status: previous.status, marriageDateBs: previous.marriage_date_bs } : null,
              newValue: { personId, spouseId, status, marriageDateBs: saved?.marriage_date_bs ?? null },
            },
            client,
          );
        }
      });
    }

    // In-memory fallback
    if (!this.persons.has(personId) || !this.persons.has(spouseId)) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: 'Person record not found',
      });
    }

    if (!this.spouseLinks.has(personId)) this.spouseLinks.set(personId, new Set());
    if (!this.spouseLinks.has(spouseId)) this.spouseLinks.set(spouseId, new Set());

    this.spouseLinks.get(personId)!.add({ spouseId, status, marriageDateBs });
    this.spouseLinks.get(spouseId)!.add({ spouseId: personId, status, marriageDateBs });
  }

  async removeSpouseLink(personId: string, spouseId: string, actor?: ActorContext): Promise<void> {
    if (this.isDatabaseAvailable) {
      return this.db!.transaction(async (client: PoolClient) => {
        await this.linkRepo!.acquireGraphMutationLock(client);

        const [p1, p2] = await Promise.all([
          this.personRepo!.findById(personId, true, client),
          this.personRepo!.findById(spouseId, true, client),
        ]);

        // Archived relatives still belong to a branch, so both ends are always checked.
        if (actor) {
          if (!p1 || !p2) {
            throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'Spouse link not found to remove' });
          }
          this.checkDualBranchAuthority(actor, p1.branch_id, p2.branch_id);
        }

        const removed = await this.linkRepo!.removeSpouseLink(personId, spouseId, client);
        if (!removed) {
          throw new NotFoundException({
            errorCode: ErrorCode.PERSON_NOT_FOUND,
            message: 'Spouse link not found to remove',
          });
        }

        if (this.auditOutboxRepo && actor) {
          await this.auditOutboxRepo.recordAuditIntent(
            {
              actorId: actor.id,
              actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
              ipAddress: actor.ipAddress || '127.0.0.1',
              userAgent: actor.userAgent || 'system',
              action: 'GENEALOGY_REMOVE_SPOUSE_LINK',
              entityType: 'spouse_link',
              entityId: `${personId}_${spouseId}`,
              oldValue: { personId, spouseId },
              newValue: null,
            },
            client,
          );
        }
      });
    }

    const set1 = this.spouseLinks.get(personId);
    if (set1) {
      for (const item of set1) {
        if (item.spouseId === spouseId) set1.delete(item);
      }
    }
    const set2 = this.spouseLinks.get(spouseId);
    if (set2) {
      for (const item of set2) {
        if (item.spouseId === personId) set2.delete(item);
      }
    }
  }

  async createPerson(dto: CreatePersonDto | AdminCreatePersonDto, actor?: ActorContext): Promise<PersonDetailDto> {
    isBsOnlyDate(dto.birthDateBs, dto.birthDateAd, 'birthDateBs');
    isBsOnlyDate(dto.deathDateBs, dto.deathDateAd, 'deathDateBs');
    assertLifeDates(dto.birthDateAd, dto.deathDateAd);
    // 1. Mandatory Justification Validation (minimum 10 characters, non-boilerplate)
    const justification = (dto as AdminCreatePersonDto).justificationReason?.trim();
    if (!justification || justification.length < 10 || /^(test|none|n\/a|asdf|created|person created|admin create)$/i.test(justification)) {
      throw new BadRequestException({
        errorCode: ErrorCode.JUSTIFICATION_REQUIRED,
        message: 'A meaningful administrative justification reason is mandatory (minimum 10 characters, non-boilerplate)',
      });
    }
    validatePersonNames(dto.names, true);

    if (this.isDatabaseAvailable) {
      if (!dto.branchId) {
        throw new BadRequestException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'Branch identifier (branchId) is required for creating a person record',
        });
      }

      if (actor) {
        this.checkBranchAuthority(actor, dto.branchId);
      }

      const branchRes = await this.db!.query('SELECT id FROM branches WHERE id = $1', [dto.branchId]);
      if (branchRes.rows.length === 0) {
        throw new BadRequestException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: `Branch with ID ${dto.branchId} does not exist`,
        });
      }

      const createdId = await this.db!.transaction(async (client: PoolClient) => {
        // 1. Acquire transaction graph lock to ensure deterministic serialization & concurrency safety
        await this.linkRepo!.acquireGraphMutationLock(client);

        // 2. Validate dual-branch authority on embedded links before mutation
        if (dto.parentPersonIds && dto.parentPersonIds.length > 0) {
          for (const p of dto.parentPersonIds) {
            const parent = await this.personRepo!.findById(p.personId, false, client);
            if (!parent) {
              throw new NotFoundException({
                errorCode: ErrorCode.PERSON_NOT_FOUND,
                message: `Parent person record with ID ${p.personId} not found`,
              });
            }
            if (actor) {
              this.checkDualBranchAuthority(actor, dto.branchId, parent.branch_id);
            }
          }
        }

        if (dto.spousePersonIds && dto.spousePersonIds.length > 0) {
          for (const s of dto.spousePersonIds) {
            const spouse = await this.personRepo!.findById(s.personId, false, client);
            if (!spouse) {
              throw new NotFoundException({
                errorCode: ErrorCode.PERSON_NOT_FOUND,
                message: `Spouse person record with ID ${s.personId} not found`,
              });
            }
            if (actor) {
              this.checkDualBranchAuthority(actor, dto.branchId, spouse.branch_id);
            }
          }
        }

        // 3. Concurrency-safe authoritative duplicate candidate evaluation inside transaction
        let matchedCandidates: Array<{ personId: string }> = [];
        const primaryName = dto.names?.find((n) => n.isPrimary) || dto.names?.[0];
        if (primaryName && primaryName.fullName.trim() && this.duplicateService) {
          const baseViewer: ViewerContext | undefined = actor
            ? {
                userId: actor.id,
                personId: actor.personId,
                roles: actor.roles,
                roleAssignments: actor.roleAssignments,
                branchId: actor.branchId,
                branchIds: actor.branchIds,
                isVerifiedMember:
                  actor.roles.includes(Role.VERIFIED_MEMBER) ||
                  actor.roles.includes(Role.SUPER_ADMIN) ||
                  actor.roles.includes(Role.CENTRAL_ADMIN) ||
                  actor.roles.includes(Role.BRANCH_ADMIN),
              }
            : undefined;
          const actorViewer = baseViewer ? await this.withCircles(baseViewer, client) : undefined;
          const evalDto = {
            names: dto.names,
            branchId: dto.branchId,
            birthYearBs: dto.birthYearBs,
          };

          const matches = await this.duplicateService.evaluateProposedPerson(
            evalDto,
            actorViewer,
            client,
            { scope: 'system', crossBranch: true, askedBy: actor.id },
          );

          const strongMatches = matches.filter((m) => m.score >= 0.70);
          if (strongMatches.length > 0) {
            if (!(dto as AdminCreatePersonDto).allowDuplicateOverride) {
              const visibleMatches = actorViewer
                ? await this.duplicateService.evaluateProposedPerson(
                    evalDto,
                    actorViewer,
                    client,
                    { scope: 'viewer', crossBranch: true },
                  )
                : [];
              const visibleStrongIds = new Set(
                visibleMatches.filter((m) => m.score >= 0.70).map((m) => m.person.id),
              );
              const visibleCandidateMatches = visibleMatches
                .filter((m) => visibleStrongIds.has(m.person.id))
                .map((m) => ({ person: m.person }));

              if (visibleCandidateMatches.length > 0) {
                throw new BadRequestException({
                  errorCode: ErrorCode.DUPLICATE_CANDIDATE_DETECTED,
                  message: 'Potential duplicate candidate detected. Please review candidates or supply explicit override justification.',
                  details: { candidateMatches: visibleCandidateMatches },
                });
              }
              throw new BadRequestException({
                errorCode: ErrorCode.DUPLICATE_CANDIDATE_DETECTED,
                message: 'Potential duplicate candidate detected. Please review candidates or supply explicit override justification.',
              });
            }
            matchedCandidates = strongMatches.map((m) => ({ personId: m.person.id }));
          }
        }

        const created = await this.personRepo!.createPerson(
          {
            branch_id: dto.branchId,
            generation: dto.generation,
            gender: dto.gender,
            living_status: dto.livingStatus,
            birth_year_bs: dto.birthYearBs,
            birth_date_bs: dto.birthDateBs,
            birth_date_ad: dto.birthDateAd,
            birth_place: dto.birthPlace,
            death_year_bs: dto.deathYearBs,
            death_date_bs: dto.deathDateBs,
            death_date_ad: dto.deathDateAd,
            death_place: dto.deathPlace,
            gotra: dto.gotra,
            kuldevata: dto.kuldevata,
            mool_ghar: dto.moolGhar,
            current_address: dto.currentAddress,
            occupation: dto.occupation,
            education: dto.education,
            biography: dto.biography,
            phone_visibility: dto.phoneVisibility || PrivacyVisibility.IMMEDIATE_FAMILY,
            address_visibility: dto.addressVisibility || PrivacyVisibility.IMMEDIATE_FAMILY,
            dob_visibility: dto.dobVisibility || PrivacyVisibility.VERIFIED_COMMUNITY,
            profile_visibility: (dto as any).profileVisibility || (dto as any).privacyVisibility || PrivacyVisibility.VERIFIED_COMMUNITY,
            is_minor_protected: dto.isMinorProtected ?? false,
          },
          dto.names.map((n) => ({
            language: n.language,
            first_name: n.firstName,
            middle_name: n.middleName,
            last_name: n.lastName,
            full_name: n.fullName,
            is_primary: n.isPrimary,
          })),
          client,
        );

        // Add parent links if provided
        if (dto.parentPersonIds && dto.parentPersonIds.length > 0) {
          for (const p of dto.parentPersonIds) {
            const wouldCycle = await this.linkRepo!.checkWouldCreateCycle(p.personId, created.id, client);
            if (wouldCycle) {
              throw new BadRequestException({
                errorCode: ErrorCode.CYCLE_DETECTED,
                message: 'Cannot link parent: creates cycle',
              });
            }
            await this.linkRepo!.addParentLink(p.personId, created.id, p.parentType, client);
          }
        }

        // Add spouse links if provided
        if (dto.spousePersonIds && dto.spousePersonIds.length > 0) {
          for (const s of dto.spousePersonIds) {
            await this.linkRepo!.addSpouseLink(created.id, s.personId, s.status, s.marriageDateBs, client, actor?.id);
          }
        }

        // Audit outbox recording
        if (this.auditOutboxRepo && actor) {
          await this.auditOutboxRepo.recordAuditIntent(
            {
              actorId: actor.id,
              actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
              ipAddress: actor.ipAddress || '127.0.0.1',
              userAgent: actor.userAgent || 'system',
              action: 'GENEALOGY_CREATE_PERSON',
              entityType: 'person',
              entityId: created.id,
              oldValue: null,
              newValue: {
                id: created.id,
                names: dto.names,
                branchId: dto.branchId,
                generation: dto.generation,
                // A mark put here by hand is never lifted by a later correction (reconsiderMinorMark).
                isMinorProtected: dto.isMinorProtected ?? false,
                justificationReason: justification,
                duplicateOverride: (dto as AdminCreatePersonDto).allowDuplicateOverride ? true : false,
                matchedCandidates: matchedCandidates.length > 0 ? matchedCandidates : undefined,
              },
            },
            client,
          );
        }

        return created.id;
      });

      return (await this.getPersonById(createdId, actor ? { userId: actor.id, personId: actor.personId, roles: actor.roles, roleAssignments: actor.roleAssignments, branchId: actor.branchId, branchIds: actor.branchIds } : { userId: 'system', roles: [Role.SUPER_ADMIN] }))!;
    }

    // In-memory fallback
    const id = `p_${Date.now()}`;
    const primaryName = dto.names.find((n) => n.isPrimary) || dto.names[0];
    const newPerson: any = {
      id,
      primaryNameNepali: primaryName?.fullName || 'नयाँ व्यक्ति',
      primaryNameEnglish: primaryName?.fullName || 'New Person',
      gender: dto.gender,
      livingStatus: dto.livingStatus,
      generation: dto.generation,
      branchId: dto.branchId,
      branchName: undefined,
      birthYearBs: dto.birthYearBs,
      birthDateBs: dto.birthDateBs,
      birthPlace: dto.birthPlace,
      names: dto.names,
      isClaimed: false,
      version: 1,
      privacy: {
        phoneVisibility: PrivacyVisibility.VERIFIED_COMMUNITY,
        addressVisibility: PrivacyVisibility.VERIFIED_COMMUNITY,
        dobVisibility: PrivacyVisibility.VERIFIED_COMMUNITY,
      },
      parents: [],
      children: [],
      spouses: [],
    };
    this.persons.set(id, newPerson);
    return newPerson;
  }

  async deLinkUserAccount(personId: string): Promise<void> {
    if (this.isDatabaseAvailable) {
      const person = await this.personRepo!.findById(personId);
      if (!person) {
        throw new NotFoundException({
          errorCode: ErrorCode.PERSON_NOT_FOUND,
          message: 'Person not found',
        });
      }
      await this.personRepo!.updateClaimStatus(personId, false, undefined);
      return;
    }

    const person = this.persons.get(personId);
    if (!person) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: 'Person not found',
      });
    }
    person.isClaimed = false;
    person.claimedByUserId = undefined;
  }

  async updatePerson(id: string, dto: AdminUpdatePersonDto, actor: ActorContext): Promise<PersonDetailDto> {
    isBsOnlyDate(dto.birthDateBs, dto.birthDateAd, 'birthDateBs');
    isBsOnlyDate(dto.deathDateBs, dto.deathDateAd, 'deathDateBs');
    if (dto.version === undefined || dto.version === null || typeof dto.version !== 'number') {
      throw new BadRequestException({
        errorCode: ErrorCode.STALE_UPDATE_DETECTED,
        message: 'Record version is required for optimistic concurrency control (GEN-FR-016)',
      });
    }

    if (!dto.justificationReason || dto.justificationReason.trim().length < 10 || /^(test|none|n\/a|asdf|updated|admin update)$/i.test(dto.justificationReason.trim())) {
      throw new BadRequestException({
        errorCode: ErrorCode.JUSTIFICATION_REQUIRED,
        message: 'A detailed justification reason is mandatory for administrative person updates (minimum 10 characters, non-boilerplate)',
      });
    }
    validatePersonNames(dto.names, false);

    if (this.isDatabaseAvailable) {
      const updatedId = await this.db!.transaction(async (client: PoolClient) => {
        const existing = await this.personRepo!.findById(id, false, client);
        if (!existing) {
          throw new NotFoundException({
            errorCode: ErrorCode.PERSON_NOT_FOUND,
            message: `Person with ID ${id} not found`,
          });
        }

        this.checkBranchAuthority(actor, existing.branch_id);
        assertLifeDates(
          dto.birthDateAd !== undefined ? dto.birthDateAd : existing.birth_date_ad,
          dto.deathDateAd !== undefined ? dto.deathDateAd : existing.death_date_ad,
        );

        const updated = await this.personRepo!.updatePerson(
          id,
          {
            branch_id: dto.branchId,
            generation: dto.generation,
            gender: dto.gender,
            living_status: dto.livingStatus,
            // null reaches the column and clears it
            birth_year_bs: dto.birthYearBs as number | undefined,
            birth_date_bs: dto.birthDateBs as string | undefined,
            birth_date_ad: dto.birthDateAd as string | undefined,
            birth_place: dto.birthPlace,
            death_year_bs: dto.deathYearBs as number | undefined,
            death_date_bs: dto.deathDateBs as string | undefined,
            death_date_ad: dto.deathDateAd as string | undefined,
            death_place: dto.deathPlace,
            gotra: dto.gotra,
            kuldevata: dto.kuldevata,
            mool_ghar: dto.moolGhar,
            current_address: dto.currentAddress,
            occupation: dto.occupation,
            education: dto.education,
            biography: dto.biography,
            phone_visibility: dto.phoneVisibility,
            address_visibility: dto.addressVisibility,
            dob_visibility: dto.dobVisibility,
            profile_visibility: (dto as any).profileVisibility || (dto as any).privacyVisibility,
            is_minor_protected: dto.isMinorProtected,
            show_in_family_line: dto.showInFamilyLine,
          },
          dto.names ? dto.names.map((n) => ({
            language: n.language,
            first_name: n.firstName,
            middle_name: n.middleName,
            last_name: n.lastName,
            full_name: n.fullName,
            is_primary: n.isPrimary,
          })) : undefined,
          dto.version,
          client,
        );

        if (dto.showInFamilyLine !== undefined && (typeof dto.showInFamilyLine !== 'boolean' || updated?.claimed_user_id)) {
          throw new BadRequestException('Only the member can choose whether their name is shown in the family line');
        }

        if (dto.showInFamilyLine && updated && isLivingMinor(updated)) {
          throw new BadRequestException('A name can be shown in the family line only from age 18');
        }

        if (!updated) {
          throw new BadRequestException({
            errorCode: ErrorCode.STALE_UPDATE_DETECTED,
            message: `Conflict: Person record was updated by another process (expected version ${dto.version}, current ${existing.version})`,
          });
        }

        if (this.auditOutboxRepo) {
          await this.auditOutboxRepo.recordAuditIntent(
            {
              actorId: actor.id,
              actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
              ipAddress: actor.ipAddress || '127.0.0.1',
              userAgent: actor.userAgent || 'system',
              action: 'GENEALOGY_UPDATE_PERSON',
              entityType: 'person',
              entityId: id,
              oldValue: { version: existing.version, branchId: existing.branch_id, generation: existing.generation, gender: existing.gender, livingStatus: existing.living_status },
              newValue: { ...changedForAudit(dto), version: updated.version, justificationReason: dto.justificationReason },
            },
            client,
          );
        }

        const bornOrLiving = [dto.birthDateBs, dto.birthDateAd, dto.birthYearBs, dto.livingStatus];
        if (this.auditOutboxRepo && dto.isMinorProtected === undefined && bornOrLiving.some((value) => value !== undefined)) {
          await reconsiderMinorMark(client, this.auditOutboxRepo, {
            personId: id, actorId: actor.id, actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
          });
        }

        return id;
      });

      return (await this.getPersonById(updatedId, actor ? { userId: actor.id, personId: actor.personId, roles: actor.roles, roleAssignments: actor.roleAssignments, branchId: actor.branchId, branchIds: actor.branchIds } : { userId: 'system', roles: [Role.SUPER_ADMIN] }))!;
    }

    // In-memory fallback
    const mem = this.persons.get(id);
    if (!mem) throw new NotFoundException('Person not found');
    if (dto.version !== undefined && mem.version !== dto.version) {
      throw new BadRequestException({
        errorCode: ErrorCode.STALE_UPDATE_DETECTED,
        message: 'Conflict: Stale update detected',
      });
    }
    Object.assign(mem, dto, { version: (mem.version || 1) + 1 });
    return mem;
  }

  async archivePerson(id: string, dto: AdminArchivePersonDto, actor: ActorContext): Promise<void> {
    if (!dto.reason || !dto.reason.trim()) {
      throw new BadRequestException({
        errorCode: ErrorCode.JUSTIFICATION_REQUIRED,
        message: 'A reason is mandatory for archiving a person record (GEN-FR-017)',
      });
    }

    if (this.isDatabaseAvailable) {
      return this.db!.transaction(async (client: PoolClient) => {
        await this.linkRepo!.acquireGraphMutationLock(client);
        const existing = await this.lockArchiveRecord(id, actor, client);
        if (existing.is_archived) throw new ConflictException('This person is already archived');

        await this.personRepo!.archivePerson(id, dto.reason, client);
        await endRequestsWithoutPlace(client, [id]);

        if (this.auditOutboxRepo) {
          await this.auditOutboxRepo.recordAuditIntent(
            {
              actorId: actor.id,
              actorRole: actor.roles[0] || Role.SUPER_ADMIN,
              ipAddress: actor.ipAddress || '127.0.0.1',
              userAgent: actor.userAgent || 'system',
              action: 'GENEALOGY_ARCHIVE_PERSON',
              entityType: 'person',
              entityId: id,
              oldValue: { is_archived: false },
              newValue: { is_archived: true, archive_reason: dto.reason },
            },
            client,
          );
        }
      });
    }

    const mem = this.persons.get(id);
    if (mem) mem.isArchived = true;
  }

  /** Archive and restore serialize state checks, and never expose a foreign/hidden record. */
  private async lockArchiveRecord(id: string, actor: ActorContext, client: PoolClient) {
    if (!actor.roles.some(role => role === Role.SUPER_ADMIN || role === Role.CENTRAL_ADMIN)) {
      throw new ForbiddenException('Only a central administrator or super administrator may archive or bring back a person');
    }
    const row = (await client.query<{
      is_archived: boolean; archive_reason: string | null; branch_id: string;
      privacy_redacted_at: Date | null; is_claimed: boolean; claimed_user_id: string | null; version: number;
    }>(`SELECT p.* FROM persons p WHERE p.id = $1 AND ${inFamilySql('$2::uuid', 'p.family_id')} FOR UPDATE OF p`, [id, actor.id])).rows[0];
    if (!row || (await branchHidden(client, actor.id)).persons.includes(id)) throw this.personNotFound();
    this.checkBranchAuthority(actor, row.branch_id);
    return row;
  }

  async restorePerson(id: string, dto: AdminArchivePersonDto, actor: ActorContext): Promise<void> {
    if (typeof dto.reason !== 'string' || !dto.reason.trim()) throw new BadRequestException({ errorCode: ErrorCode.JUSTIFICATION_REQUIRED, message: 'A reason is mandatory for bringing back a person record' });
    if (!this.isDatabaseAvailable) throw new BadRequestException('Restore requires the database');
    await this.db!.transaction(async (client: PoolClient) => {
      await this.linkRepo!.acquireGraphMutationLock(client);
      const existing = await this.lockArchiveRecord(id, actor, client);
      if (!existing.is_archived) throw new ConflictException('This person is not archived');
      if (existing.archive_reason?.startsWith('MERGED_INTO:')) throw new ConflictException('Merged records cannot be brought back');
      if (existing.privacy_redacted_at) throw new ConflictException('Erased records cannot be brought back');
      // Archiving never touches the account, so a person whose account still matches comes back with it.
      // Where the two no longer match, or a personal-data removal is under way, somebody has to look first.
      const state = (await client.query<{ owners: string[]; removal: boolean }>(
        `SELECT ARRAY(SELECT a.id FROM user_accounts a WHERE ${accountOwnsPersonSql('a', '$1::uuid')}) AS owners,
          EXISTS(SELECT 1 FROM person_removal_requests WHERE person_id = $1 AND status IN ('received', 'first_approved', 'granted')) AS removal`, [id])).rows[0];
      if (state.removal) throw new ConflictException('Someone has asked to erase this person. Decide that request first');
      const claimed = existing.is_claimed || Boolean(existing.claimed_user_id);
      if (claimed ? !state.owners.includes(existing.claimed_user_id ?? '') : state.owners.length > 0) {
        throw new ConflictException('This person and their account no longer match. Ask the technical team to check before bringing them back');
      }
      await client.query('UPDATE persons SET is_archived = FALSE, archive_reason = NULL, version = version + 1, updated_at = NOW() WHERE id = $1', [id]);
      // 085 handles only false -> true. A restored node may be absent from the latest basis,
      // so conservatively re-resolve every active, still relevant ceremony in this family.
      await client.query('UPDATE graph_state SET graph_version = graph_version + 1, updated_at = clock_timestamp() WHERE id = TRUE');
      await client.query(`WITH affected AS (
        SELECT e.id FROM calendar_events e JOIN persons p ON p.id = $1
        WHERE e.family_id = p.family_id AND e.lifecycle_state = 'ACTIVE' AND e.audience_preview_id IS NOT NULL
          AND (e.starts_at IS NULL OR (e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date >= (clock_timestamp() AT TIME ZONE 'Asia/Kathmandu')::date
            OR EXISTS (SELECT 1 FROM calendar_recurrence_rules rr WHERE rr.state = 'APPROVED' AND (rr.id = e.recurrence_rule_id OR rr.source_event_id = e.id)))
        ORDER BY e.id FOR UPDATE OF e
      ), marked AS (
        UPDATE calendar_events e SET audience_stale_since = COALESCE(e.audience_stale_since, clock_timestamp())
        FROM affected a WHERE e.id = a.id RETURNING e.id
      ) INSERT INTO calendar_audience_reresolve_jobs(event_id) SELECT id FROM marked ON CONFLICT (event_id) DO NOTHING`, [id]);
      await this.auditOutboxRepo!.recordAuditIntent({
        actorId: actor.id, actorRole: highestRole(actor.roles, Role.CENTRAL_ADMIN),
        ipAddress: actor.ipAddress || '127.0.0.1', userAgent: actor.userAgent || 'system',
        action: 'GENEALOGY_RESTORE_PERSON', entityType: 'person', entityId: id,
        oldValue: { is_archived: true, archive_reason: existing.archive_reason, version: existing.version },
        newValue: { is_archived: false, archive_reason: null, version: existing.version + 1, reason: dto.reason.trim() },
      }, client);
    });
  }

  /** The viewer with their family circles, read once per request. Without the service nobody is seen through the family. */
  async withCircles(viewer?: ViewerContext, client?: PoolClient): Promise<ViewerContext | undefined> {
    return this.familyCircles ? this.familyCircles.withCircles(viewer, client) : viewer;
  }

  /** One answer for "hidden", "archived" and "no such person", so an id can never be probed. */
  private personNotFound(): NotFoundException {
    return new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'Person not found' });
  }

  /** True for people whose page the viewer may open. Someone known by name only has no page. */
  async canSeeContactRecord(personId: string, viewer: ViewerContext, client: PoolClient): Promise<boolean> {
    const seen = await this.withCircles(viewer, client);
    const person = await this.personRepo!.findById(personId, false, client);
    return !!person && this.privacyEngine!.isRecordVisible(person, seen)
      && !this.privacyEngine!.isNameOnly(seen, person.id, person.branch_id);
  }

  /** For chat, follows and disputes: like getPersonById, but someone known by name only counts as not there. */
  async getOpenPerson(id: string, viewer: ViewerContext): Promise<PersonDetailDto> {
    const person = await this.getPersonById(id, viewer);
    if (person.nameOnly) throw this.personNotFound();
    return person;
  }

  /**
   * For notices to many members about one Person: the accounts among these viewers whose own request for the page
   * would be answered in full (the request walls, then getOpenPerson's rules), with a number of reads that does not
   * grow with the number of viewers.
   */
  async whoMayOpen(id: string, viewers: Array<ViewerContext & { userId: string }>): Promise<string[]> {
    if (!viewers.length) return [];
    const person = await this.personRepo!.findById(id, false);
    if (!person) return [];
    const seen = await this.familyCircles?.viewersOf(id, viewers.flatMap((v) => v.personId ?? []), undefined, { withLine: true });
    const walled = await accountsWalledFrom(this.db!, viewers.map((v) => v.userId), id);
    const open = viewers.filter((viewer) => {
      if (walled.has(viewer.userId)) return false;
      const found = viewer.personId ? seen?.get(viewer.personId) : undefined;
      // As withCircles has it: an account that is not a verified member sees its close family only.
      const hit = found && (viewer.isVerifiedMember || viewer.roles?.includes(Role.VERIFIED_MEMBER) || found.circle === 'CLOSE') ? found : undefined;
      const seeing: ViewerContext = { ...viewer, circles: {
        seen: new Map(hit ? [[id, hit.circle]] : []), immediate: new Set(hit?.immediate ? [id] : []),
      } };
      return !this.privacyEngine || (this.privacyEngine.isRecordVisible(person, seeing)
        && !this.privacyEngine.isNameOnly(seeing, id, person.branch_id || undefined));
    }).map((v) => v.userId);
    // A connected family's person is also open to the few the marriage connects (family-door.ts). Only members of
    // another family can be among them, and only they are asked about one by one.
    if (familiesConnectEnabled() && !selectedFamilySql() && open.length < viewers.length) {
      const refused = viewers.map((v) => v.userId).filter((userId) => !open.includes(userId));
      const elsewhere = await this.db!.query<{ account_id: string }>(
        `SELECT DISTINCT m.account_id FROM family_memberships m JOIN persons p ON p.id=$2
          WHERE m.account_id=ANY($1::uuid[]) AND m.status='ACTIVE' AND m.family_id<>p.family_id`, [refused, id]);
      for (const { account_id } of elsewhere.rows) {
        if ((await connectedCards(this.db!, account_id)).has(id)) open.push(account_id);
      }
    }
    return open;
  }

  /**
   * The door of a person's page: the record behind the id, and whether this viewer may open it at all. The page
   * and openPersonFacts both come through here. `viewer` already holds its circles.
   */
  private async personDoor(id: string, viewer?: ViewerContext) {
    const canonicalRes = await this.personRepo!.resolveCanonicalPerson(id);
    const person = canonicalRes.person;
    // Somebody of a connected family is shown as a short card, whatever roles the viewer holds in their own.
    const across = person && !canonicalRes.wasRedirected ? await connectedCards(this.db!, viewer?.userId) : undefined;
    if (across?.has(person!.id)) return { canonicalRes, person: person!, across };
    if (!person || (this.privacyEngine && !this.privacyEngine.isRecordVisible(person, viewer))) throw this.personNotFound();
    return { canonicalRes, person, across: undefined };
  }

  /**
   * What getOpenPerson would answer about who this is and whether they are living, by the same rules and with the
   * same "not found", without reading the rest of the page.
   */
  async openPersonFacts(id: string, viewer: ViewerContext): Promise<{ id: string; livingStatus: LivingStatus }> {
    if (!this.isDatabaseAvailable) return this.getOpenPerson(id, viewer);
    const seeing = await this.withCircles(viewer);
    const { person, across } = await this.personDoor(id, seeing);
    // A page that would show a name only is not open (projectPersonDetail asks the same question).
    if (!across && this.privacyEngine?.isNameOnly(seeing, person.id, person.branch_id || undefined)) throw this.personNotFound();
    return { id: person.id, livingStatus: person.living_status };
  }

  async getPersonById(id: string, viewer?: ViewerContext): Promise<PersonDetailDto> {
    if (this.isDatabaseAvailable) {
      viewer = await this.withCircles(viewer);
      const { canonicalRes, person, across } = await this.personDoor(id, viewer);
      if (across) {
        const detail = await connectedDetail(this.db!, across, person.id);
        await this.personPhotos?.addPhotoVersions(
          [detail, ...[...detail.parents, ...detail.spouses, ...detail.children, ...(detail.siblings ?? [])].map((link) => link.person)], viewer);
        return detail;
      }

      const activeId = person.id;

      const [names, parentLinks, childLinks, spouseLinks, siblingLinks, branchRes, phoneRes, behind] = await Promise.all([
        this.personRepo!.findNamesByPersonId(activeId),
        this.linkRepo!.getParentsByChildId(activeId),
        this.linkRepo!.getChildrenByParentId(activeId),
        this.linkRepo!.getSpousesByPersonId(activeId),
        this.linkRepo!.getSiblingLinksByChildId(activeId),
        person.branch_id
          ? this.db!.query('SELECT name_nepali, name_english FROM branches WHERE id = $1', [person.branch_id])
          : Promise.resolve({ rows: [] }),
        viewer?.userId &&
        person.claimed_user_id &&
        person.living_status === 'LIVING' &&
        !person.is_archived &&
        !person.is_minor_protected &&
        this.privacyEngine
          ? this.db!.query<{ phone_number: string; contact_visibility: string | null }>(
              `SELECT u.phone_number, u.privacy_settings->>'contactVisibility' AS contact_visibility
                 FROM user_accounts u
                WHERE u.id = $1
                  AND u.is_active = TRUE
                  AND u.is_suspended = FALSE
                  AND u.deleted_at IS NULL
                  AND u.is_phone_verified = TRUE
                  AND u.phone_number IS NOT NULL
                  AND BTRIM(u.phone_number) <> ''`,
              [person.claimed_user_id],
            )
          : Promise.resolve({ rows: [] }),
        branchHidden(this.db!, viewer?.userId),
      ]);
      const phoneRow = phoneRes.rows[0];

      const primaryNameNe = names.find((n) => n.language === 'ne' && n.is_primary)?.full_name
        || names.find((n) => n.language === 'ne')?.full_name
        || names[0]?.full_name
        || 'अज्ञात';

      const primaryNameEn = names.find((n) => n.language === 'en' && n.is_primary)?.full_name
        || names.find((n) => n.language === 'en')?.full_name
        || names[0]?.full_name
        || 'Unknown';

      const branchName = branchRes.rows[0]?.name_nepali || undefined;
      const branchNameEnglish = branchRes.rows[0]?.name_english || undefined;

      // Every relative is read together, siblings with them; which siblings are shown is decided below.
      const summaries = await this.getPersonSummaries([
        ...parentLinks.map((l) => l.parent_id), ...childLinks.map((l) => l.child_id),
        ...spouseLinks.map((l) => l.spouse_id), ...siblingLinks.map((l) => l.child_id),
      ], viewer);
      const summaryOf = (personId: string): PersonSummaryDto | null => {
        const summary = summaries.get(personId);
        return summary ? { ...summary } : null;
      };
      const parentSummaries = parentLinks.map((pl) => ({
        id: pl.id,
        personId: pl.parent_id,
        parentType: pl.parent_type,
        person: summaryOf(pl.parent_id)!,
      }));
      const childSummaries = childLinks.map((cl) => ({
        id: cl.id,
        personId: cl.child_id,
        parentType: cl.parent_type,
        person: summaryOf(cl.child_id)!,
      }));
      const spouseSummaries = spouseLinks.map((sl) => ({
        id: sl.id,
        spousePersonId: sl.spouse_id,
        status: sl.status,
        marriageDateBs: sl.marriage_date_bs,
        person: summaryOf(sl.spouse_id)!,
      }));

      // Only parents the viewer may actually see (privacy engine + private branch wall) can reveal siblings.
      const hiddenPersons = new Set(behind.persons);
      const visibleParentIds = new Set(
        parentSummaries
          .filter((p) => p.person !== null && !hiddenPersons.has(p.personId))
          .map((p) => p.personId),
      );
      const seenSiblingIds = new Set<string>();
      const visibleSiblingLinks = siblingLinks.filter((sl) => {
        if (!visibleParentIds.has(sl.parent_id) || hiddenPersons.has(sl.child_id) || seenSiblingIds.has(sl.child_id)) {
          return false;
        }
        seenSiblingIds.add(sl.child_id);
        return true;
      });
      const siblingSummaries = visibleSiblingLinks.map((sl) => ({
        id: sl.id,
        personId: sl.child_id,
        parentType: sl.parent_type,
        person: summaryOf(sl.child_id)!,
      }));

      const detail: PersonDetailDto = {
        id: person.id,
        primaryNameNepali: primaryNameNe,
        primaryNameEnglish: primaryNameEn,
        gender: person.gender,
        livingStatus: person.living_status,
        generation: person.generation,
        branchId: person.branch_id || undefined,
        branchName,
        branchNameEnglish,
        birthYearBs: person.birth_year_bs,
        birthDateBs: person.birth_date_bs,
        birthDateAd: isoDay(person.birth_date_ad) ?? undefined,
        birthDateBsOnly: !!bsOnlyLabel(person.birth_date_bs, person.birth_date_ad),
        birthDateLabel: bsOnlyLabel(person.birth_date_bs, person.birth_date_ad) ?? undefined,
        birthPlace: person.birth_place,
        deathYearBs: person.death_year_bs,
        deathDateBs: person.death_date_bs,
        deathDateAd: isoDay(person.death_date_ad) ?? undefined,
        deathDateBsOnly: !!bsOnlyLabel(person.death_date_bs, person.death_date_ad),
        deathDateLabel: bsOnlyLabel(person.death_date_bs, person.death_date_ad) ?? undefined,
        deathPlace: person.death_place,
        gotra: person.gotra,
        kuldevata: person.kuldevata,
        moolGhar: person.mool_ghar,
        currentAddress: person.current_address,
        occupation: person.occupation,
        education: person.education,
        biography: person.biography,
        isClaimed: person.is_claimed,
        claimedByUserId: person.claimed_user_id,
        isArchived: person.is_archived,
        version: person.version || 1,
        isMinorProtected: person.is_minor_protected,
        showInFamilyLine: Boolean(person.show_in_family_line),
        canonicalPersonId: canonicalRes.wasRedirected ? canonicalRes.canonicalId : undefined,
        ...(phoneRow?.phone_number ? { contactPhone: phoneRow.phone_number } : {}),
        names: names.map((n) => ({
          language: n.language,
          firstName: n.first_name,
          middleName: n.middle_name,
          lastName: n.last_name,
          fullName: n.full_name,
          isPrimary: n.is_primary,
        })),
        privacy: {
          phoneVisibility: person.phone_visibility,
          addressVisibility: person.address_visibility,
          dobVisibility: person.dob_visibility,
          profileVisibility: person.profile_visibility,
        },
        parents: parentSummaries.filter((p) => p.person !== null && !hiddenPersons.has(p.personId)),
        spouses: spouseSummaries.filter((s) => s.person !== null && !hiddenPersons.has(s.spousePersonId)),
        children: childSummaries.filter((c) => c.person !== null && !hiddenPersons.has(c.personId)),
        siblings: siblingSummaries.filter((s) => s.person !== null && !s.person.isArchived),
      };

      const result = this.privacyEngine
        ? this.privacyEngine.filterPersonDetail(detail, viewer, {
            accountContactVisibility: phoneRow?.contact_visibility ?? undefined,
          })
        : (() => {
            const safe = { ...detail };
            delete safe.contactPhone;
            return safe;
          })();
      await this.personPhotos?.addPhotoVersions(
        [result, ...[...result.parents, ...result.spouses, ...result.children, ...(result.siblings ?? [])].map((link) => link.person)],
        viewer,
      );
      return result;
    }

    // In-memory fallback
    const person = this.persons.get(id);
    if (!person) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: `Person with ID ${id} not found`,
      });
    }

    const parentIds = Array.from(this.childLinks.get(id) || []);
    const childIds = Array.from(this.parentLinks.get(id) || []);
    const spouses = Array.from(this.spouseLinks.get(id) || []);

    return {
      ...person,
      names: person.names || [
        { language: 'ne', firstName: 'राम', lastName: 'अधिकारी', fullName: person.primaryNameNepali, isPrimary: true },
      ],
      parents: parentIds.map((pId) => ({
        id: `link_${pId}_${id}`,
        personId: pId,
        parentType: ParentType.BIOLOGICAL,
        person: this.persons.get(pId) || ({} as any),
      })),
      spouses: spouses.map((s) => ({
        id: `spouse_${id}_${s.spouseId}`,
        spousePersonId: s.spouseId,
        status: s.status,
        person: this.persons.get(s.spouseId) || ({} as any),
      })),
      children: childIds.map((cId) => ({
        id: `link_${id}_${cId}`,
        personId: cId,
        parentType: ParentType.BIOLOGICAL,
        person: this.persons.get(cId) || ({} as any),
      })),
      siblings: Array.from(
        new Set(
          parentIds
            .filter((pId) => {
              const parent = this.persons.get(pId);
              return parent && !parent.isArchived;
            })
            .flatMap((pId) => Array.from(this.parentLinks.get(pId) || []))
            .filter((sId) => sId !== id),
        ),
      )
        .filter((sId) => {
          const sibling = this.persons.get(sId);
          return Boolean(sibling && !sibling.isArchived);
        })
        .map((sId) => ({
          id: `sibling_${id}_${sId}`,
          personId: sId,
          parentType: ParentType.BIOLOGICAL,
          person: this.persons.get(sId)!,
        })),
    };
  }

  /**
   * The short cards of these people, as far as the viewer may see them: one read for the records, then one each
   * for the names and branches of those who are visible. A hidden person's name is never read.
   */
  private async getPersonSummaries(ids: string[], viewer?: ViewerContext): Promise<Map<string, PersonSummaryDto>> {
    const result = new Map<string, PersonSummaryDto>();
    if (!ids.length) return result;
    const visible = (await this.personRepo!.findByIds([...new Set(ids)]))
      .filter((p) => !this.privacyEngine || this.privacyEngine.isRecordVisible(p, viewer));
    if (!visible.length) return result;
    const branchIds = [...new Set(visible.flatMap((p) => p.branch_id ?? []))];
    const [allNames, branches] = await Promise.all([
      this.personRepo!.findNamesByPersonIds(visible.map((p) => p.id)),
      branchIds.length
        ? this.db!.query<{ id: string; name_nepali: string }>('SELECT id, name_nepali FROM branches WHERE id = ANY($1::uuid[])', [branchIds])
        : Promise.resolve({ rows: [] }),
    ]);
    const branchNames = new Map(branches.rows.map((b) => [b.id, b.name_nepali]));
    for (const p of visible) {
      const names = allNames.filter((n) => n.person_id === p.id);
      const ne = names.find((n) => n.language === 'ne' && n.is_primary)?.full_name
        || names.find((n) => n.language === 'ne')?.full_name
        || names[0]?.full_name
        || 'अज्ञात';
      const en = names.find((n) => n.language === 'en' && n.is_primary)?.full_name
        || names.find((n) => n.language === 'en')?.full_name
        || names[0]?.full_name
        || 'Unknown';

      const summary: PersonSummaryDto = {
        id: p.id,
        primaryNameNepali: ne,
        primaryNameEnglish: en,
        gender: p.gender,
        livingStatus: p.living_status,
        generation: p.generation,
        branchId: p.branch_id || undefined,
        branchName: (p.branch_id && branchNames.get(p.branch_id)) || undefined,
        birthYearBs: p.birth_year_bs,
        deathYearBs: p.death_year_bs,
        isClaimed: p.is_claimed,
        claimedByUserId: p.claimed_user_id,
        isArchived: p.is_archived,
        version: p.version || 1,
        isMinorProtected: p.is_minor_protected,
      };

      result.set(p.id, this.privacyEngine
        ? this.privacyEngine.filterPersonSummary({ ...summary, dobVisibility: p.dob_visibility }, viewer)
        : summary);
    }
    return result;
  }

  async getTree(query: TreeQueryDto, viewer?: ViewerContext): Promise<TreeNodeDto> {
    const descDepth = query.descendantGenerations !== undefined ? query.descendantGenerations : 2;
    const ascDepth = query.ancestorGenerations !== undefined ? query.ancestorGenerations : 2;

    if (descDepth < 0 || descDepth > 10 || ascDepth < 0 || ascDepth > 10) {
      throw new BadRequestException({
        errorCode: ErrorCode.MAX_TREE_DEPTH_EXCEEDED,
        message: 'Requested tree depth exceeds safe rendering limits (0 to 10 generations)',
      });
    }

    if (this.isDatabaseAvailable) {
      viewer = await this.withCircles(viewer);
      const root = (await this.personRepo!.resolveCanonicalPerson(query.rootPersonId)).person;
      const across = root ? await connectedCards(this.db!, viewer?.userId) : undefined;
      const tree = root && (across?.has(root.id)
        ? await connectedTree(this.db!, across, root.id, ascDepth, descDepth)
        : await new TreeReader(this.db!, this.privacyEngine!, viewer).read(root.id, ascDepth, descDepth));
      if (!tree) throw this.personNotFound();
      await this.personPhotos?.addPhotoVersions(treeNodes(tree), viewer);
      return tree;
    }

    // In-memory fallback
    const root = this.persons.get(query.rootPersonId);
    if (!root) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: `Root person with ID ${query.rootPersonId} not found`,
      });
    }

    return this.buildSubtree(query.rootPersonId, descDepth, ascDepth);
  }

  private buildSubtree(personId: string, descDepthRemaining: number, ascDepthRemaining: number = 0): TreeNodeDto {
    const p = this.persons.get(personId);
    const childIds = Array.from(this.parentLinks.get(personId) || []);
    const parentIds = Array.from(this.childLinks.get(personId) || []);

    return {
      id: p.id,
      nameNepali: p.primaryNameNepali,
      nameEnglish: p.primaryNameEnglish,
      gender: p.gender,
      generation: p.generation,
      livingStatus: p.livingStatus,
      isClaimed: p.isClaimed,
      avatarUrl: p.avatarUrl,
      spouses: [],
      children: descDepthRemaining > 0 ? childIds.map((cId) => this.buildSubtree(cId, descDepthRemaining - 1, 0)) : [],
      ancestors: ascDepthRemaining > 0 ? parentIds.map((pId) => this.buildSubtree(pId, 0, ascDepthRemaining - 1)) : [],
      hasMoreAncestors: parentIds.length > 0 && ascDepthRemaining === 0,
      hasMoreDescendants: childIds.length > 0 && descDepthRemaining === 0,
    };
  }

  async listBranches(userId: string) {
    if (this.isDatabaseAvailable) {
      const res = await this.db!.query(
        `SELECT id, name_nepali, name_english, code, mool_ghar, kuldevata FROM branches WHERE ${inFamilySql('$1::uuid', 'family_id')} ORDER BY name_nepali`,
        [userId],
      );
      return res.rows.map((r) => ({
        id: r.id,
        nameNepali: r.name_nepali,
        nameEnglish: r.name_english,
        code: r.code,
        moolGhar: r.mool_ghar,
        kuldevata: r.kuldevata,
      }));
    }

    return mockBranches;
  }

  /**
   * Authorized, privacy-filtered genealogy data export (GEN-FR-018, PRIV-FR-007)
   */
  async exportGenealogy(query: GenealogyExportQueryDto, actor: ActorContext): Promise<GenealogyExportDto> {
    if (!actor.roles.some((r) => [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN].includes(r))) {
      throw new ForbiddenException({
        errorCode: ErrorCode.FORBIDDEN,
        message: 'Only authorized administrators may export genealogy data (GEN-FR-018)',
      });
    }

    const isSuperAdmin = actor.roles.includes(Role.SUPER_ADMIN) || actor.roles.includes(Role.CENTRAL_ADMIN);
    const actorBranches = actor.branchIds || (actor.branchId ? [actor.branchId] : []);
    const exportBranches = actor.roleAssignments !== undefined
      ? actor.roleAssignments.filter((assignment) => assignment.role === Role.BRANCH_ADMIN)
          .map((assignment) => assignment.branchId).filter((id): id is string => Boolean(id))
      : actorBranches;

    let targetBranchId: string | undefined = undefined;

    if (isSuperAdmin) {
      targetBranchId = query.branchId;
    } else {
      if (query.branchId && !exportBranches.includes(query.branchId)) {
        throw new ForbiddenException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'Branch administrators can only export genealogy data for their assigned branch',
        });
      }
      targetBranchId = query.branchId || exportBranches[0];
      if (!targetBranchId) {
        throw new ForbiddenException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'Branch administrator has no assigned branch for export',
        });
      }
    }

    // Only the exporter's own families, whatever their role reaches.
    const conditions = ['p.is_archived = FALSE', inFamilySql('$1::uuid', 'p.family_id')];
    const params: any[] = [actor.id];
    let paramIdx = 2;

    if (targetBranchId) {
      params.push(targetBranchId);
      conditions.push(`p.branch_id = $${paramIdx++}`);
    }

    if (query.generationStart) {
      params.push(query.generationStart);
      conditions.push(`p.generation >= $${paramIdx++}`);
    }

    if (query.generationEnd) {
      params.push(query.generationEnd);
      conditions.push(`p.generation <= $${paramIdx++}`);
    }

    const personsRes = await this.db!.query(
      `SELECT p.*, COALESCE(n.full_name, en.full_name, 'अज्ञात') as primary_name_nepali,
              COALESCE(en.full_name, n.full_name, 'Unknown') as primary_name_english, b.name_nepali as branch_name
       FROM persons p
       LEFT JOIN person_names n ON p.id = n.person_id AND n.language = 'ne' AND n.is_primary = TRUE
       LEFT JOIN person_names en ON p.id = en.person_id AND en.language = 'en' AND en.is_primary = TRUE
       LEFT JOIN branches b ON p.branch_id = b.id
       WHERE ${conditions.join(' AND ')}
       ORDER BY p.generation ASC, p.id ASC`,
      params,
    );

    const viewerContext: ViewerContext = {
      userId: actor.id,
      personId: actor.personId,
      roles: actor.roles,
      roleAssignments: actor.roleAssignments,
      branchId: targetBranchId,
      branchIds: actorBranches,
      isVerifiedMember: true,
    };

    // Also for a file that is not JSON: nobody behind a wall is read into it (family-wall.ts).
    const behind = new Set(await hiddenIds(this.db!, actor.id, personsRes.rows.map((r) => r.id as string)));
    const sanitizedPersons = personsRes.rows
      .filter((r) => !behind.has(r.id))
      .filter((r: any) => {
        if (this.privacyEngine) {
          return this.privacyEngine.isRecordVisible(r, viewerContext);
        }
        return true;
      })
      .map((r: any) => {
        const summary: PersonSummaryDto = {
          id: r.id,
          primaryNameNepali: r.primary_name_nepali,
          primaryNameEnglish: r.primary_name_english,
          gender: r.gender,
          livingStatus: r.living_status,
          generation: r.generation,
          branchId: r.branch_id || undefined,
          branchName: r.branch_name || undefined,
          birthYearBs: r.birth_year_bs,
          deathYearBs: r.death_year_bs,
          isClaimed: r.is_claimed,
          version: r.version,
        };
        return this.privacyEngine ? this.privacyEngine.filterPersonSummary(summary, viewerContext) : summary;
      });

    const sanitizedPersonIds = sanitizedPersons.map((r: any) => r.id);
    let parentLinks: any[] = [];
    let spouseLinks: any[] = [];

    if (sanitizedPersonIds.length > 0) {
      const pLinksRes = await this.db!.query(
        'SELECT parent_id, child_id, parent_type FROM parent_links WHERE parent_id = ANY($1) AND child_id = ANY($1)',
        [sanitizedPersonIds],
      );
      parentLinks = pLinksRes.rows;

      const sLinksRes = await this.db!.query(
        'SELECT person_id, spouse_id, status, marriage_date_bs FROM spouse_links WHERE person_id = ANY($1) AND spouse_id = ANY($1)',
        [sanitizedPersonIds],
      );
      // A marriage date stays out of the export if either person is a living minor.
      const minors = new Set((personsRes.rows as Array<MinorFacts & { id: string }>).filter((r) => isLivingMinor(r)).map((r) => r.id));
      spouseLinks = (sLinksRes.rows as Array<{ person_id: string; spouse_id: string }>)
        .map((s) => (minors.has(s.person_id) || minors.has(s.spouse_id) ? { ...s, marriage_date_bs: null } : s));
    }

    if (this.auditOutboxRepo) {
      await this.auditOutboxRepo.recordAuditIntent({
        actorId: actor.id,
        actorRole: actor.roles[0],
        ipAddress: actor.ipAddress || '127.0.0.1',
        userAgent: actor.userAgent || 'system',
        action: 'GENEALOGY_EXPORT',
        entityType: 'export',
        entityId: targetBranchId || 'global',
        oldValue: null,
        newValue: { totalRecords: sanitizedPersons.length, format: query.format || 'json' },
      });
    }

    return {
      exportedAt: new Date().toISOString(),
      exportedBy: actor.id,
      viewerRole: actor.roles[0],
      branchId: targetBranchId,
      totalRecords: sanitizedPersons.length,
      persons: sanitizedPersons,
      parentLinks,
      spouseLinks,
    };
  }
}
