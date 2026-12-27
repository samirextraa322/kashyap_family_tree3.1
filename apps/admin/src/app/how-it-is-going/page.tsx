'use client';

import { useEffect } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { Role } from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { HowItIsGoing } from '../../components/HowItIsGoing';
import { PageContainer, PageHeader, Skeleton } from '../../components/ui';

export default function HowItIsGoingPage() {
  const router = useRouter();
  const { user, accessToken, isLoading, reconnecting } = useAuth();

  useEffect(() => {
    if (!isLoading && !reconnecting && (!user || !accessToken)) router.replace('/login');
  }, [isLoading, reconnecting, user, accessToken, router]);

  if (isLoading || !user || !accessToken) {
    return (
      <PageContainer>
        <Skeleton className="h-40 w-full rounded-xl" />
      </PageContainer>
    );
  }

  if (!user.roles.includes(Role.SUPER_ADMIN)) {
    return (
      <PageContainer className="space-y-6">
        <PageHeader eyebrow="Owner summary" title="How it is going" />
        <div className="max-w-lg space-y-4 rounded-[20px] bg-white p-6 shadow-warm">
          <p className="text-sm text-[#1F1A17]">Only the app owner can view this summary.</p>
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
    <PageContainer className="space-y-6">
      <PageHeader
        eyebrow="Owner summary"
        title="How it is going"
        description="Six simple measures of how families are joining and using the app. Small groups are hidden as fewer than 5."
      />
      <HowItIsGoing fullPage />
    </PageContainer>
  );
}
