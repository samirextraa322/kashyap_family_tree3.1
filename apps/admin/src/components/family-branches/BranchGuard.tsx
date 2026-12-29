'use client';

import React from 'react';
import Link from 'next/link';
import { useAuth } from '../../context/auth-context';
import type { FamilyAdminInfo } from '../../lib/family-admin';
import { hasFamilyBranchPortalRole } from '../../lib/family-branches';
import { PageContainer, Skeleton } from '../ui';

export interface BranchContextValue {
  accessToken: string;
  family: FamilyAdminInfo;
  isOwner: boolean;
  roles: string[];
}

export function BranchGuard({
  children,
}: {
  children: (ctx: BranchContextValue) => React.ReactNode;
}) {
  const { user, accessToken, isLoading, familyAccess, familyBranchesEnabled, capabilitiesStatus } =
    useAuth();

  const checking =
    isLoading ||
    capabilitiesStatus === 'loading' ||
    capabilitiesStatus === 'idle' ||
    familyAccess.status === 'loading';

  if (checking) {
    return (
      <PageContainer aria-label="Checking branch access">
        <p role="status" className="text-sm text-[#574D44]">
          Checking access…
        </p>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          <Skeleton className="h-28 w-full rounded-[20px]" />
          <Skeleton className="h-28 w-full rounded-[20px]" />
          <Skeleton className="h-28 w-full rounded-[20px]" />
        </div>
      </PageContainer>
    );
  }

  const family = familyAccess.status === 'ready' ? familyAccess.family : null;
  const roles = user?.roles ?? [];

  if (!user || !accessToken || !familyBranchesEnabled || !family || !(familyAccess.localRights ? familyAccess.localRights.owner || familyAccess.localRights.admin : hasFamilyBranchPortalRole(roles))) {
    return (
      <PageContainer>
        <div className="max-w-lg space-y-4 rounded-[20px] bg-white p-6 shadow-warm">
          <p className="text-sm text-[#1F1A17]">This page is not available for your account.</p>
          <Link
            href="/"
            className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
          >
            Go to dashboard
          </Link>
        </div>
      </PageContainer>
    );
  }

  return (
    <>
      {children({
        accessToken,
        family,
        isOwner: family.role === 'OWNER',
        roles,
      })}
    </>
  );
}
