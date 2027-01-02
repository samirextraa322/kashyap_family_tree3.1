'use client';

import { useEffect, useState, useRef } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useAuth } from '../../context/auth-context';
import { Alert, Button, Card, CardContent, Field, Input, PageContainer, PageHeader, Skeleton } from '../../components/ui';
import { apiFetch, safeNext } from '../../lib/session';
import { plainError } from '../../lib/plain-error';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

function destination() {
  return safeNext(new URLSearchParams(window.location.search).get('next')) ?? '/';
}

export default function VerificationPage() {
  const { accessToken, isLoading, reconnecting } = useAuth();
  const router = useRouter();
  const epoch = useRef(0);
  const tokenRef = useRef(accessToken);
  tokenRef.current = accessToken;
  const [status, setStatus] = useState<{
    enrolled: boolean;
    required: boolean;
    verified: boolean;
    eligible: boolean;
  } | null>(null);
  const [secret, setSecret] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [recovery, setRecovery] = useState(false);
  const [replacement, setReplacement] = useState(false);
  const [codes, setCodes] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [setupUnavailable, setSetupUnavailable] = useState(false);

  useEffect(() => {
    epoch.current++;
    setBusy(false);
    setRecovery(false);
    setReplacement(false);
    setStatus(null);
    setSecret(null);
    setCodes([]);
    setCode('');
    setError('');
    setSetupUnavailable(false);
    if (isLoading || (reconnecting && !accessToken)) return;
    if (!accessToken) {
      router.replace(destination() === '/' ? '/login' : `/login?next=${encodeURIComponent(destination())}`);
      return;
    }
    const controller = new AbortController();
    apiFetch(`${API}/auth/mfa/status`, {
      headers: { Authorization: `Bearer ${accessToken}` },
      credentials: 'include',
      cache: 'no-store',
      signal: controller.signal,
    })
      .then(async (response) => {
        const data = await response.json();
        if (!response.ok) throw new Error(data.message || 'Unable to load verification');
        return data;
      })
      .then((data) => {
        if (controller.signal.aborted) return;
        setStatus(data);
        const wantsSetup = new URLSearchParams(window.location.search).get('setup') === '1';
        if (wantsSetup && !data.eligible) {
          setSetupUnavailable(true);
          return;
        }
        if (
          (!data.required || data.verified) &&
          !(wantsSetup && data.eligible)
        ) {
          router.replace(destination());
        }
      })
      .catch((e: unknown) => {
        if (!controller.signal.aborted) {
          setError(plainError(e, 'Unable to load verification'));
        }
      });
    return () => {
      epoch.current++;
      controller.abort();
    };
    // An outage during a renewal must not throw away the recovery codes on the screen.
  }, [accessToken, isLoading, reconnecting && !accessToken, router]);

  async function submit(operation: string) {
    if (!accessToken || busy) return;
    const token = accessToken;
    const generation = epoch.current;
    setBusy(true);
    setError('');
    try {
      const response = await apiFetch(`${API}/auth/mfa/${operation}`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
        credentials: 'include',
        cache: 'no-store',
        body: JSON.stringify(operation === 'enroll' ? {} : { code }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || 'Verification failed');
      if (generation !== epoch.current || tokenRef.current !== token) return;
      if (operation === 'enroll' || operation === 'replace/start') {
        setSecret(data.secret);
        setReplacement(operation === 'replace/start');
        setCode('');
      } else if (data.recoveryCodes) {
        setCodes(data.recoveryCodes);
        setSecret(null);
        setReplacement(false);
        setCode('');
      } else {
        router.replace(destination());
      }
    } catch (e: unknown) {
      if (generation === epoch.current && tokenRef.current === token) {
        setError(plainError(e, 'Verification failed'));
      }
    } finally {
      if (generation === epoch.current && tokenRef.current === token) setBusy(false);
    }
  }

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Account security"
        title="Security verification"
        description="Enter the code from your authenticator app. Your phone login is required first."
      />

      {error && <Alert variant="error">{error}</Alert>}

      {!status && !error && (
        <Card>
          <CardContent className="space-y-3">
            <Skeleton className="h-5 w-1/3" />
            <Skeleton className="h-10 w-full" />
            <Skeleton className="h-9 w-36" />
          </CardContent>
        </Card>
      )}

      {setupUnavailable && (
        <div className="max-w-lg space-y-4 rounded-[20px] bg-white p-6 shadow-warm">
          <p className="text-sm text-[#1F1A17]">
            Authenticator setup is only for app-wide administrators.
          </p>
          <Link
            href="/"
            className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
          >
            Go to dashboard
          </Link>
        </div>
      )}

      {!setupUnavailable && (codes.length > 0 ? (
        <Card>
          <CardContent className="space-y-4">
            <h2 className="text-lg font-semibold text-slate-900">Save your recovery codes</h2>
            <Alert variant="warning">
              These codes are shown once. Keep them offline in a safe place. Each code can be used
              once after phone login. If you lose the authenticator and all codes, access cannot be
              recovered through phone login alone.
            </Alert>
            <ul className="grid gap-2 sm:grid-cols-2">
              {codes.map((value) => (
                <li
                  key={value}
                  className="break-all rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-center font-mono text-xs text-slate-900"
                >
                  <code>{value}</code>
                </li>
              ))}
            </ul>
            <Button
              variant="primary"
              onClick={() => {
                setCodes([]);
                router.replace(destination());
              }}
            >
              I saved the codes — continue
            </Button>
          </CardContent>
        </Card>
      ) : (
        status && (
          <Card>
            <CardContent className="space-y-5">
              {!status.enrolled && !secret && (
                <Button variant="primary" disabled={busy} onClick={() => void submit('enroll')}>
                  Set up authenticator
                </Button>
              )}

              {secret && (
                <div className="space-y-3 rounded-lg border border-slate-200 bg-slate-50 p-4 text-sm text-slate-700">
                  <p>
                    In your authenticator app, add a time-based account with the existing issuer
                    label shown by your setup (Kashyap). Enter this setup key:
                  </p>
                  <code className="block break-all rounded-md border border-slate-300 bg-white px-3 py-2 font-mono text-sm font-semibold text-slate-900">
                    {secret}
                  </code>
                  <p className="text-xs text-slate-600">
                    Setup expires after 10 minutes. Keep this key private.
                  </p>
                  <Button
                    variant="outline"
                    size="sm"
                    disabled={busy}
                    onClick={() => {
                      setSecret(null);
                      setCode('');
                      if (replacement) setReplacement(false);
                      else void submit('enroll');
                    }}
                  >
                    Restart expired setup
                  </Button>
                </div>
              )}

              {(status.enrolled || secret) && (
                <form
                  className="space-y-4"
                  onSubmit={(event) => {
                    event.preventDefault();
                    void submit(
                      secret
                        ? replacement
                          ? 'replace/confirm'
                          : 'confirm'
                        : status.verified
                        ? 'recovery-codes/renew'
                        : recovery
                        ? 'recover'
                        : 'verify',
                    );
                  }}
                >
                  {status.verified && !secret && (
                    <p className="text-sm text-slate-600">
                      Enter a fresh code from your current authenticator. Renewal or replacement
                      invalidates old recovery codes and signs out other sessions.
                    </p>
                  )}

                  <Field
                    label={recovery ? 'Recovery code' : 'Authenticator code'}
                    htmlFor="verification-code"
                  >
                    <Input
                      id="verification-code"
                      value={code}
                      onChange={(event) => setCode(event.target.value)}
                      autoComplete="off"
                      inputMode={recovery ? 'text' : 'numeric'}
                      maxLength={recovery ? 32 : 6}
                      className="font-mono"
                    />
                  </Field>

                  <div className="flex flex-wrap gap-2">
                    <Button
                      variant="primary"
                      type="submit"
                      disabled={busy || !(recovery ? /^[a-f0-9]{32}$/ : /^\d{6}$/).test(code)}
                    >
                      {busy
                        ? 'Verifying...'
                        : status.verified && !secret
                        ? 'Renew recovery codes'
                        : 'Verify'}
                    </Button>
                    {status.verified && !secret && (
                      <Button
                        variant="outline"
                        type="button"
                        disabled={busy || !/^\d{6}$/.test(code)}
                        onClick={() => void submit('replace/start')}
                      >
                        Replace authenticator
                      </Button>
                    )}
                  </div>
                </form>
              )}

              {status.enrolled && !status.verified && !secret && (
                <div className="border-t border-slate-100 pt-4">
                  <Button
                    variant="ghost"
                    size="sm"
                    disabled={busy}
                    onClick={() => {
                      setRecovery(!recovery);
                      setCode('');
                    }}
                  >
                    {recovery ? 'Use authenticator' : 'Use a recovery code'}
                  </Button>
                </div>
              )}
            </CardContent>
          </Card>
        )
      ))}
    </PageContainer>
  );
}
