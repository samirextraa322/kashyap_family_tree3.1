'use client';

import { useRef, useState } from 'react';
import type { FormEvent } from 'react';
import type { IssuePersonInvitationDto, PersonInvitationReceiptDto } from '@kashyap/contracts';
import { ApiClient, SessionRefreshError } from '../lib/api-client';
import { formatEnumLabel } from '../lib/format';
import { Alert, Button, Card, CardContent, Field, Input, Select, Textarea } from './ui';
import { formatDateTimeNepal } from '../lib/format';

export function PersonInvitationPanel({
  personId,
  accessToken,
}: {
  personId: string;
  accessToken: string;
}) {
  const [open, setOpen] = useState(false);
  const [channel, setChannel] = useState<'EMAIL' | 'PHONE'>('EMAIL');
  const [receipt, setReceipt] = useState<PersonInvitationReceiptDto | null>(null);
  const [busy, setBusy] = useState(false);
  const [issueUnconfirmed, setIssueUnconfirmed] = useState(false);
  const [pendingList, setPendingList] = useState<PersonInvitationReceiptDto[] | null>(null);
  const [error, setError] = useState('');
  const pendingIssue = useRef<IssuePersonInvitationDto | null>(null);
  const inFlight = useRef(false);

  async function issue(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (inFlight.current) return;
    const data = new FormData(event.currentTarget);
    const draft = pendingIssue.current ?? {
      creationKey: crypto.randomUUID(),
      personId,
      recipient: { channel, value: String(data.get('recipient') || '').trim() },
      expiresInHours: Number(data.get('expiry')),
      reason: String(data.get('reason') || '').trim(),
    };
    pendingIssue.current = draft;
    inFlight.current = true;
    setBusy(true);
    setError('');
    try {
      const result = await ApiClient.issuePersonInvitation(draft, accessToken);
      if (
        typeof result.id !== 'string' ||
        !result.id ||
        !['PENDING', 'REVOKED', 'EXPIRED', 'REDEEMED'].includes(result.status) ||
        !Number.isFinite(Date.parse(result.expiresAt)) ||
        (result.token !== undefined && !/^[A-Za-z0-9_-]{43}$/.test(result.token))
      ) {
        throw new Error('Invalid invitation response');
      }
      pendingIssue.current = null;
      setIssueUnconfirmed(false);
      setReceipt(result);
    } catch (cause) {
      if (cause instanceof SessionRefreshError && [400, 401, 403, 404].includes(cause.status)) {
        pendingIssue.current = null;
        setIssueUnconfirmed(false);
        setError('The invitation was refused. Check the recipient details and your review authority.');
      } else {
        setIssueUnconfirmed(true);
        setError('Issuance could not be confirmed. Retry the same request to check its outcome.');
      }
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  async function showPending() {
    if (inFlight.current) return;
    inFlight.current = true;
    setOpen(true);
    setPendingList([]);
    setBusy(true);
    setError('');
    try {
      setPendingList(await ApiClient.listPendingPersonInvitations(personId, accessToken));
    } catch {
      setPendingList([]);
      setError('Pending invitations could not be loaded. Close the panel and try again.');
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  async function revoke(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!receipt || inFlight.current) return;
    const reason = String(new FormData(event.currentTarget).get('reason') || '').trim();
    inFlight.current = true;
    setBusy(true);
    setError('');
    try {
      const result = await ApiClient.revokePersonInvitation(receipt.id, reason, accessToken);
      if (result.id !== receipt.id || result.revoked !== true) {
        throw new Error('Invalid revocation response');
      }
      setReceipt({ ...receipt, status: 'REVOKED', token: undefined });
    } catch {
      setError('Revocation could not be confirmed. Check the invitation or retry.');
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  function close() {
    if (inFlight.current) return;
    setOpen(false);
    setReceipt(null);
    setPendingList(null);
    setIssueUnconfirmed(false);
    pendingIssue.current = null;
    setError('');
    setChannel('EMAIL');
  }

  return (
    <Card>
      <CardContent>
        <section aria-labelledby="person-invitation-title" className="space-y-3">
          <h3 id="person-invitation-title" className="text-base font-semibold text-slate-900">
            Family invitation
          </h3>
          {!open ? (
            <div className="flex flex-wrap gap-2">
              <Button variant="outline" size="sm" onClick={() => setOpen(true)}>
                Create invitation
              </Button>
              <Button variant="outline" size="sm" onClick={() => void showPending()}>
                Pending invitations
              </Button>
            </div>
          ) : (
            <>
              {receipt ? (
                <div className="space-y-3">
                  <p role="status" className="text-sm font-medium text-slate-800">
                    {receipt.status === 'PENDING'
                      ? 'Invitation created.'
                      : `Invitation status: ${formatEnumLabel(receipt.status).toLowerCase()}.`}
                  </p>
                  <p className="text-sm text-slate-600">
                    Expires {formatDateTimeNepal(receipt.expiresAt)}
                  </p>
                  {receipt.status === 'PENDING' &&
                    (receipt.token ? (
                      <>
                        <Field label="Invitation code" htmlFor="invitation-code">
                          <Input
                            id="invitation-code"
                            readOnly
                            value={receipt.token}
                            autoComplete="off"
                            spellCheck={false}
                            className="font-mono"
                          />
                        </Field>
                        <p className="text-sm text-slate-600">
                          This code is shown once. Share it privately with the intended recipient,
                          who can enter it in My Profile.
                        </p>
                      </>
                    ) : (
                      <p className="text-sm text-slate-600">
                        The code was already issued. Revoke this invitation and create a new one if
                        the recipient needs a code.
                      </p>
                    ))}
                  {receipt.status === 'PENDING' && (
                    <form onSubmit={revoke} className="space-y-2">
                      <Field label="Revocation reason" htmlFor="invitation-revoke-reason" required>
                        <Input
                          id="invitation-revoke-reason"
                          name="reason"
                          required
                          maxLength={1000}
                          disabled={busy}
                        />
                      </Field>
                      <Button type="submit" variant="danger" size="sm" disabled={busy}>
                        Revoke invitation
                      </Button>
                    </form>
                  )}
                </div>
              ) : pendingList !== null ? (
                <ul className="space-y-2 text-sm">
                  {busy && <li role="status">Loading pending invitations...</li>}
                  {!busy && pendingList.length === 0 && !error && (
                    <li className="text-slate-600">
                      You have no pending invitations for this person.
                    </li>
                  )}
                  {pendingList.map((item) => (
                    <li key={item.id} className="flex flex-wrap items-center gap-2">
                      <span>Expires {formatDateTimeNepal(item.expiresAt)}</span>
                      <Button size="sm" variant="outline" onClick={() => setReceipt(item)}>
                        Manage invitation {item.id.slice(0, 8)}
                      </Button>
                    </li>
                  ))}
                </ul>
              ) : (
                <form onSubmit={issue} className="space-y-3">
                  <fieldset disabled={busy || issueUnconfirmed} className="space-y-3">
                    <Field label="Recipient verification" htmlFor="invitation-channel">
                      <Select
                        id="invitation-channel"
                        value={channel}
                        onChange={(event) =>
                          setChannel(event.target.value === 'PHONE' ? 'PHONE' : 'EMAIL')
                        }
                      >
                        <option value="EMAIL">Email address</option>
                        <option value="PHONE">International phone number</option>
                      </Select>
                    </Field>
                    <Field
                      label={channel === 'EMAIL' ? 'Recipient email' : 'Recipient phone'}
                      htmlFor="invitation-recipient"
                      required
                    >
                      <Input
                        id="invitation-recipient"
                        key={channel}
                        name="recipient"
                        type={channel === 'EMAIL' ? 'email' : 'tel'}
                        required
                        maxLength={254}
                        autoComplete="off"
                      />
                    </Field>
                    <Field label="Expires in hours" htmlFor="invitation-expiry" required>
                      <Input
                        id="invitation-expiry"
                        name="expiry"
                        type="number"
                        min={1}
                        max={168}
                        defaultValue={24}
                        required
                      />
                    </Field>
                    <Field label="Reason" htmlFor="invitation-reason" required>
                      <Textarea id="invitation-reason" name="reason" required maxLength={1000} />
                    </Field>
                  </fieldset>
                  <Button type="submit" variant="primary" size="sm" disabled={busy}>
                    {issueUnconfirmed && !busy ? 'Retry issuance' : 'Issue invitation'}
                  </Button>
                </form>
              )}
              {error && <Alert variant="error">{error}</Alert>}
              <Button variant="ghost" size="sm" disabled={busy} onClick={close}>
                Close invitation panel
              </Button>
            </>
          )}
        </section>
      </CardContent>
    </Card>
  );
}
