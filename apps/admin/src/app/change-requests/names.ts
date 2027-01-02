import { useEffect, useState } from 'react';
import { ChangeRequestDetailDto, MemberDetailDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';

/** The names behind a request's ids. Only a Super Admin can look up who asked. */
export function useProposedNames(token: string | null, request: ChangeRequestDetailDto | null, canSeeMembers: boolean) {
  const [names, setNames] = useState<{ id?: string; relative?: string; secondParent?: string; requester?: string }>({});
  const proposed = request?.visualDiff?.graphImpact?.proposedRelationship?.relative;
  const relativeId = proposed && 'personId' in proposed ? proposed.personId : undefined;
  const proposedName = proposed && !('personId' in proposed) ? proposed.proposedName : undefined;

  useEffect(() => {
    let current = true;
    const id = request?.id;
    setNames({ id });
    if (!token || !request) return;
    const secondId = request.proposedChanges?.secondParentPersonId;
    if (typeof secondId === 'string') {
      ApiClient.getPerson(secondId, token).then((person) => {
        if (current) setNames((now) => ({ ...now, secondParent: person.primaryNameEnglish || person.primaryNameNepali }));
      }).catch(() => {
        // Not being allowed to read a name is ordinary; the sentence says so.
        if (current) setNames((now) => ({ ...now, secondParent: 'another parent you cannot see' }));
      });
    }
    if (relativeId) {
      ApiClient.getPerson(relativeId, token)
        .then((person) => {
          const relative = person.primaryNameNepali || person.primaryNameEnglish;
          if (current) setNames((now) => ({ ...now, relative }));
        })
        .catch(() => {});
    }
    if (canSeeMembers) {
      ApiClient.json<MemberDetailDto>(`/admin/members/${request.requesterUserId}`, token)
        .then((member) => {
          const requester = member.name || member.email || member.phone || undefined;
          if (current) setNames((now) => ({ ...now, requester }));
        })
        .catch(() => {});
    }
    return () => {
      current = false;
    };
  }, [token, request?.id, relativeId, canSeeMembers]); // eslint-disable-line react-hooks/exhaustive-deps

  const shown = names.id === request?.id ? names : {};
  return { secondParent: shown.secondParent, requester: shown.requester, relative: shown.relative ?? (proposedName ? `${proposedName} (new person)` : undefined) };
}
