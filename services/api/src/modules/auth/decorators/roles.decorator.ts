import { SetMetadata } from '@nestjs/common';
import { Role } from '@kashyap/contracts';

export const ROLES_KEY = 'roles';
export const Roles = (...roles: Role[]) => SetMetadata(ROLES_KEY, roles);

export const FAMILY_ADMINS_KEY = 'familyAdmins';
/**
 * Lets an owner or admin of any family past a route kept for the main admin. The service must then check that the
 * record is of a family they run (may-administer.ts).
 */
export const FamilyAdmins = () => SetMetadata(FAMILY_ADMINS_KEY, true);
