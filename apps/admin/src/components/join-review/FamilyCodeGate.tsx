'use client';
import React, { useEffect, useState } from 'react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { familyCodeEnabled } from '../../lib/join-review';
import { Alert, Button } from '../ui';
export function FamilyCodeGate({ children }: { children: (token: string) => React.ReactNode }) {
  const { accessToken, user, isLoading } = useAuth();
  const scope = `${user?.id}:${accessToken}`;
  const [state, setState] = useState<{ scope: string; enabled: boolean; error?: boolean } | null>(null);
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    let live = true;
    if (!accessToken || isLoading) return;
    ApiClient.json<unknown>('/capabilities', accessToken).then(value => {
      if (live) setState({ scope, enabled: familyCodeEnabled(value) });
    }).catch(() => { if (live) setState({ scope, enabled: false, error: true }); });
    return () => { live = false; };
  }, [scope, accessToken, isLoading, revision]);
  if (isLoading || !accessToken || state?.scope !== scope) return <p role="status">Checking availability…</p>;
  if (state.error) return <Alert variant="error">We could not check availability. <Button variant="secondary" onClick={() => setRevision(value => value + 1)}>Try again</Button></Alert>;
  if (!state.enabled) return <p>Joining with a family code is not available.</p>;
  return <React.Fragment key={scope}>{children(accessToken)}</React.Fragment>;
}
