'use client';

import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ClaimDisputeDetailDto, ResolveClaimDisputeDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import { Alert, Badge, Button, Field, Textarea } from '../../components/ui';

export default function ClaimDisputesPanel({
  claimId,
  token,
  accountId,
  onResolved,
}: {
  claimId: string;
  token: string;
  accountId: string;
  onResolved: () => void;
}) {
  const scope = JSON.stringify([claimId, token, accountId]);
  const currentScope = useRef(scope);
  currentScope.current = scope;
  const revision = useRef(0);
  const busy = useRef(false);
  const [loadedScope, setLoadedScope] = useState('');
  const [disputes, setDisputes] = useState<ClaimDisputeDetailDto[]>([]);
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState(false);
  const [reload, setReload] = useState(0);

  useLayoutEffect(() => {
    currentScope.current = scope;
    revision.current++;
    busy.current = false;
    setLoadedScope('');
    setDisputes([]);
    setNotes({});
    setError(false);
    setSaving(false);
    return () => {
      currentScope.current = '';
      revision.current++;
    };
  }, [scope]);

  useEffect(() => {
    const request = ++revision.current;
    setLoading(true);
    setLoadedScope('');
    setDisputes([]);
    setError(false);
    ApiClient.listClaimDisputes(token, claimId)
      .then((data) => {
        if (currentScope.current !== scope || revision.current !== request) return;
        setDisputes(data);
        setLoadedScope(scope);
      })
      .catch(() => {
        if (currentScope.current === scope && revision.current === request) setError(true);
      })
      .finally(() => {
        if (currentScope.current === scope && revision.current === request) setLoading(false);
      });
    return () => {
      revision.current++;
    };
  }, [scope, token, claimId, reload]);

  async function resolve(dispute: ClaimDisputeDetailDto, decision: ResolveClaimDisputeDto['decision']) {
    const reason = (notes[dispute.id] || '').trim();
    if (
      currentScope.current !== scope ||
      loadedScope !== scope ||
      busy.current ||
      !reason ||
      reason.length > 4000
    ) {
      return;
    }
    busy.current = true;
    setSaving(true);
    setError(false);
    try {
      await ApiClient.resolveDispute(token, dispute.id, { decision, notes: reason });
      if (currentScope.current !== scope) return;
      onResolved();
    } catch {
      if (currentScope.current !== scope) return;
      setLoadedScope('');
      setDisputes([]);
      setNotes({});
      setError(true);
    } finally {
      if (currentScope.current === scope) {
        busy.current = false;
        setSaving(false);
      }
    }
  }

  return (
    <section aria-label="Claim disputes" className="space-y-3 border-t border-slate-200 pt-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h4 className="text-sm font-semibold text-slate-900">Claim disputes</h4>
        <Button
          size="sm"
          variant="outline"
          disabled={loading || saving}
          onClick={() => setReload((value) => value + 1)}
        >
          Reload disputes
        </Button>
      </div>
      <p className="text-xs text-slate-600">Claimants and disputants must recuse themselves.</p>
      {loading && (
        <p role="status" className="text-xs text-slate-600">
          Loading disputes...
        </p>
      )}
      {error && (
        <Alert variant="error">Dispute action unconfirmed; reload before retry.</Alert>
      )}
      {loadedScope === scope && !disputes.length && (
        <p className="text-xs text-slate-600">No disputes.</p>
      )}
      {loadedScope === scope &&
        disputes.map((dispute) => (
          <article
            key={dispute.id}
            className="space-y-3 rounded-xl border border-slate-200 bg-slate-50 p-3 text-xs"
          >
            <p className="whitespace-pre-wrap break-words text-slate-900">{dispute.reason}</p>
            <div className="flex items-center gap-2">
              <span className="text-slate-600">Status:</span>
              <Badge variant={dispute.status === 'OPEN' ? 'warning' : 'neutral'}>
                {formatEnumLabel(dispute.status)}
              </Badge>
            </div>
            {dispute.resolutionNotes && (
              <p className="whitespace-pre-wrap break-words text-slate-700">
                {dispute.resolutionNotes}
              </p>
            )}
            {dispute.status === 'OPEN' && (
              <div className="space-y-2 border-t border-slate-200 pt-3">
                <Field
                  label="Dispute resolution reason"
                  htmlFor={`dispute-notes-${dispute.id}`}
                >
                  <Textarea
                    id={`dispute-notes-${dispute.id}`}
                    maxLength={4000}
                    value={notes[dispute.id] || ''}
                    disabled={saving}
                    onChange={(event) =>
                      setNotes((value) => ({ ...value, [dispute.id]: event.target.value }))
                    }
                    className="text-xs"
                  />
                </Field>
                <p className="text-xs text-slate-600">
                  Upholding supersedes the claim and unlinks its account; genealogy is retained.
                </p>
                <div className="flex flex-wrap gap-2">
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={saving || !(notes[dispute.id] || '').trim()}
                    onClick={() => void resolve(dispute, 'DISMISSED')}
                  >
                    Dismiss dispute
                  </Button>
                  <Button
                    size="sm"
                    variant="danger"
                    disabled={saving || !(notes[dispute.id] || '').trim()}
                    onClick={() => void resolve(dispute, 'RESOLVED')}
                  >
                    Uphold dispute
                  </Button>
                </div>
              </div>
            )}
          </article>
        ))}
    </section>
  );
}
