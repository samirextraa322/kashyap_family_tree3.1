import { Role } from './enums';

export interface MemberRoleDto {
  role: Role;
  branchId: string | null;
  branchName: string | null;
}

/** One sign-in account as a Super Admin sees it. Email and phone arrive partly hidden. */
export interface MemberSummaryDto {
  id: string;
  name: string | null;
  email: string | null;
  phone: string | null;
  personId: string | null;
  personName: string | null;
  roles: MemberRoleDto[];
  lastSeenAt: string | null;
  status: 'ACTIVE' | 'SUSPENDED' | 'CLOSED';
}

export interface MemberDetailDto extends MemberSummaryDto {
  suspensionReason: string | null;
  signedInDevices: number;
  joinedAt: string;
}

export interface MemberPageDto {
  items: MemberSummaryDto[];
  total: number;
  page: number;
  pageSize: number;
}
