'use client';
import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import { ChevronRight } from 'lucide-react';
import type { FamilyCodeJoinRequestDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { requestName, requestSays } from '../../lib/join-review';
import { Alert, Button } from '../ui';
export function FamilyCodeWaiting({ token, familyId }: { token: string; familyId: string }) {
  const [items, setItems] = useState<FamilyCodeJoinRequestDto[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    let live = true; setItems(null); setFailed(false);
    ApiClient.json<{ items: FamilyCodeJoinRequestDto[] }>(`/family-code-join/admin/families/${encodeURIComponent(familyId)}/requests`, token)
      .then(data => { if (live) setItems(data.items); }).catch(() => { if (live) setFailed(true); });
    return () => { live = false; };
  }, [token, familyId, revision]);
  return <section className="space-y-4 border-t border-[#E2D5BC] pt-6" aria-label="People asking to join with a family code">
    <h2 className="text-xl font-semibold">People asking to join with a family code</h2>
    {failed && <Alert variant="error">We could not load the waiting people. <Button variant="secondary" onClick={() => setRevision(value => value + 1)}>Try again</Button></Alert>}
    {!items && !failed && <p role="status">Loading waiting people…</p>}
    {items?.length === 0 && <p>Nobody is waiting to join with a family code.</p>}
    {items?.map(item => <Link key={item.id} href={`/claims/family-code/${encodeURIComponent(item.id)}`} className="flex min-h-[64px] items-center justify-between gap-4 border-b border-[#EDE3CF] py-4 hover:text-[#A8182D]">
      <div className="min-w-0 break-words"><h3 className="font-semibold">{requestName(item)}</h3><p className="text-sm text-[#574D44]">{requestSays(item)}</p>{item.reviewState === 'ONE_MORE_ADMIN_NEEDED' && <p className="text-sm">One more admin must also say yes</p>}</div><ChevronRight className="h-4 w-4 shrink-0" strokeWidth={1.65} aria-hidden="true"/>
    </Link>)}
  </section>;
}
