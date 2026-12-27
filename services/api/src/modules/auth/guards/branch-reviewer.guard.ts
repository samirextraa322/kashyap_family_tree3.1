import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { DatabaseService } from '../../../database/database.service';
import { looksAfterPrivateBranch } from '../../../database/repositories/branch-wall';
import { RolesGuard } from './roles.guard';

/**
 * The role check of the review routes, which an admin of a private branch also passes. Passing decides nothing:
 * the service gives them authority for one request of their own branch only (branch-wall.ts).
 */
@Injectable()
export class BranchReviewerGuard implements CanActivate {
  private readonly roles: RolesGuard;

  constructor(reflector: Reflector, private readonly db: DatabaseService) {
    this.roles = new RolesGuard(reflector);
  }

  async canActivate(context: ExecutionContext): Promise<boolean> {
    try {
      return this.roles.canActivate(context);
    } catch (error) {
      const { user } = context.switchToHttp().getRequest();
      if (user?.id && await looksAfterPrivateBranch(this.db, user.id)) return true;
      throw error;
    }
  }
}
