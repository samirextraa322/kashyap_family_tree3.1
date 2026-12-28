import type { FamilyContext } from '../family-context';
import { createParamDecorator, ExecutionContext } from '@nestjs/common';
import { Role } from '@kashyap/contracts';

export interface UserRoleAssignment {
  role: Role;
  branchId: string | null;
  /** Set when the row comes from being owner or admin of this family. */
  familyId?: string | null;
}

export interface AuthenticatedUser {
  familyContext?: FamilyContext;
  id: string;
  phoneNumber: string;
  roles: Role[];
  branchIds: string[];
  roleAssignments: UserRoleAssignment[];
  sessionId: string;
  personId?: string;
}

export const CurrentUser = createParamDecorator(
  (data: unknown, ctx: ExecutionContext): AuthenticatedUser => {
    const request = ctx.switchToHttp().getRequest();
    return request.user;
  },
);
