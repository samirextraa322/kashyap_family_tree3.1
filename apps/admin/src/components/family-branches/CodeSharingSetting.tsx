'use client';

import { useEffect, useState } from 'react';
import type { FamilyDetailDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';

export function CodeSharingSetting({ familyId, accessToken }: { familyId: string; accessToken: string }) {
  const [family, setFamily] = useState<FamilyDetailDto | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  useEffect(() => {
    let current = true;
    setFamily(null);
    void ApiClient.json<FamilyDetailDto>(`/families/${familyId}`, accessToken)
      .then(value => { if (current) setFamily(value); })
      .catch(() => { if (current) setError('Family code setting could not be loaded.'); });
    return () => { current = false; };
  }, [familyId, accessToken]);

  async function change(codeSharing: 'EVERYBODY' | 'ADMINS') {
    setBusy(true);
    setError('');
    try {
      setFamily(await ApiClient.json<FamilyDetailDto>(`/families/${familyId}`, accessToken, 'PATCH', { codeSharing }));
    } catch {
      setError('The setting could not be saved. Please try again.');
    } finally { setBusy(false); }
  }

  if (!family?.canEditCodeSharing) return error ? <p role="status">{error}</p> : null;
  return <fieldset disabled={busy} className="my-4 rounded-xl border border-current/20 p-4">
    <legend>Who can share the family code</legend>
    {(['EVERYBODY', 'ADMINS'] as const).map(value => <label key={value} className="flex min-h-12 items-start gap-3 py-2">
      <input type="radio" name="code-sharing" checked={family.codeSharing === value} onChange={() => void change(value)} />
      <span>{value === 'EVERYBODY' ? 'Everybody' : 'Only admins'}<small className="block">
        {value === 'EVERYBODY' ? 'Family members can give the code to others.' : 'Only family admins can give the code to others.'}
      </small></span>
    </label>)}
    {error && <p role="alert">{error}</p>}
  </fieldset>;
}
