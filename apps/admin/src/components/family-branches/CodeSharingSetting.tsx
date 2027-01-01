'use client';

import { useEffect, useState } from 'react';
import type { FamilyDetailDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { useAsk } from '../confirm';

export function CodeSharingSetting({ familyId, accessToken }: { familyId: string; accessToken: string }) {
  const ask = useAsk();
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
      const answer = await ask({
        title: codeSharing === 'EVERYBODY'
          ? 'Let everybody share the family code?'
          : 'Let only admins share the family code?',
        message: codeSharing === 'EVERYBODY'
          ? 'Family members will be able to give the code to others so they can ask to join. Each request still needs review.'
          : 'Only family admins will be able to give the code to others so they can ask to join. Family members will need to ask an admin for help.',
        confirmLabel: 'Yes, change sharing',
      });
      if (answer === null) return;
      setFamily(await ApiClient.json<FamilyDetailDto>(`/families/${familyId}`, accessToken, 'PATCH', { codeSharing }));
    } catch {
      setError('The setting could not be saved. Please try again.');
    } finally { setBusy(false); }
  }

  if (!family?.canEditCodeSharing) return error ? <p role="status">{error}</p> : null;
  return <fieldset disabled={busy} className="mt-6 min-w-0 rounded-[20px] bg-[#F3F0EB] p-4 sm:p-6">
    <legend className="float-left mb-1 w-full text-lg font-bold">Who can share the family code</legend>
    {(['EVERYBODY', 'ADMINS'] as const).map(value => <label key={value} className="clear-both flex min-h-12 cursor-pointer items-start gap-3 py-2 text-[15px]">
      <input type="radio" className="mt-1 h-4 w-4 shrink-0 accent-[#A8182D]" name="code-sharing" checked={family.codeSharing === value} onChange={() => void change(value)} />
      <span>{value === 'EVERYBODY' ? 'Everybody' : 'Only admins'}<small className="block text-[13px] text-[#574D44]">
        {value === 'EVERYBODY' ? 'Family members can give the code to others.' : 'Only family admins can give the code to others.'}
      </small></span>
    </label>)}
    {error && <p role="alert">{error}</p>}
  </fieldset>;
}
