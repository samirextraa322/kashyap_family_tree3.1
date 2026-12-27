'use client';
import React from 'react';
import { useParams } from 'next/navigation';
import { PageContainer } from '../../../../components/ui';
import { FamilyCodeGate } from '../../../../components/join-review/FamilyCodeGate';
import { FamilyCodePerson } from '../../../../components/join-review/FamilyCodePerson';
export default function FamilyCodeReviewPage() {
  const params = useParams<{ id: string }>();
  return <PageContainer><FamilyCodeGate>{token => <FamilyCodePerson key={`${token}:${params.id}`} token={token} id={params.id}/>}</FamilyCodeGate></PageContainer>;
}
