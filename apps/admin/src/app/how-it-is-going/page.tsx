'use client';

import { useEffect } from 'react';
import { useRouter } from 'next/navigation';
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
