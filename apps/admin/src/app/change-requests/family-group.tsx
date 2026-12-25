import { useEffect, useState } from 'react';
import type { ChangeRequestDetailDto, FamilyApprovalResultDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { useAsk } from '../../components/confirm';
import { Button } from '../../components/ui';

/** The close family one member sent together. Requests from before have no number and stand alone. */
export const sendingKey = (request: ChangeRequestDetailDto) =>
  request.familySendingId ? `${request.requesterUserId}:${request.familySendingId}` : null;

/** Keeps the order of the list, with the others of a sending moved up to its first one. */
export function groupTogether(requests: ChangeRequestDetailDto[]): ChangeRequestDetailDto[][] {
  const groups = new Map<string, ChangeRequestDetailDto[]>();
  for (const request of requests) {
    const key = sendingKey(request) ?? request.id;
    groups.set(key, [...(groups.get(key) ?? []), request]);
  }
  return Array.from(groups.values());
}

export const askedName = (request: ChangeRequestDetailDto) =>
  request.proposedChanges?.primaryNameNepali ||
  request.proposedChanges?.primaryNameEnglish ||
  'Someone already in the tree';

/**
 * The head of one sending. "Approve all" appears only when the server, asked first, says this admin could
 * approve every one of them; each can always be opened and decided by itself.
 */
export function FamilyGroupHead({ token, requests, onDone }: {
  token: string;
  requests: ChangeRequestDetailDto[];
  onDone: (message: { type: 'success' | 'error'; text: string }) => void;
}) {
  const ask = useAsk();
  const waiting = requests.filter((request) => request.status === 'PENDING');
  const [check, setCheck] = useState<FamilyApprovalResultDto | null>(null);
  const [busy, setBusy] = useState(false);
  const what = JSON.stringify(waiting.map((request) => [request.id, request.version]));

  const body = {
    requesterUserId: requests[0].requesterUserId,
    sendingId: requests[0].familySendingId!,
    ids: waiting.map((request) => request.id),
  };

  useEffect(() => {
    let current = true;
    setCheck(null);
    if (waiting.length < 2) return;
    ApiClient.approveFamilySending(token, { ...body, dryRun: true })
      .then((answer) => { if (current) setCheck(answer); })
      .catch(() => {});
    return () => { current = false; };
  }, [token, what]); // eslint-disable-line react-hooks/exhaustive-deps

  async function approveAll() {
    const answer = await ask({
      title: `Approve all ${waiting.length} people?`,
      message: `${waiting.map(askedName).join(', ')}. The family records change as soon as you approve.`,
      confirmLabel: 'Yes, approve all',
    });
    if (answer === null) return;
    setBusy(true);
    try {
      const result = await ApiClient.approveFamilySending(token, body);
      onDone(result.approved
        ? { type: 'success', text: `${waiting.length} requests approved` }
        : { type: 'error', text: 'Nothing was approved: something changed. Open each one.' });
    } catch {
      onDone({ type: 'error', text: 'That did not save. Press Refresh and try again.' });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-2 bg-slate-50 px-4 py-3">
      <p className="text-xs font-semibold text-slate-800">
        One family sent these together ({requests.length})
      </p>
      {check?.approvable && (
        <Button size="sm" variant="primary" disabled={busy} onClick={() => void approveAll()}>
          Approve all {waiting.length}
        </Button>
      )}
      {check && !check.approvable && (
        <p className="text-xs text-slate-600">
          You cannot approve all of these at once. Open each one.
        </p>
      )}
    </div>
  );
}
