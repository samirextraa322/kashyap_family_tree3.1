'use client';

import React, { useState, useEffect, useRef } from 'react';
import { useRouter } from 'next/navigation';
import { AlertTriangle, ShieldCheck } from 'lucide-react';
import { Role, type AuthSessionDto } from '@kashyap/contracts';
import { ApiClient } from '../../lib/api-client';
import { useAuth } from '../../context/auth-context';
import { safeNext } from '../../lib/session';
import { isEditorOnly, landingPage } from '../../lib/nav-roles';
import { Alert, Button, Card, CardContent } from '../../components/ui';
import { BansajMark } from '../../components/BansajMark';

function afterSignIn(next: string | null, roles: string[]) {
  const path = landingPage(safeNext(next), roles);
  return path && path !== '/' ? `/mfa?next=${encodeURIComponent(path)}` : '/mfa';
}

export default function LoginPage() {
  const router = useRouter();
  const { login, user, isAdmin } = useAuth();

  const [step, setStep] = useState<'PHONE' | 'OTP' | 'ACCESS_DENIED'>('PHONE');
  const emailPilot = process.env.NEXT_PUBLIC_ENABLE_EMAIL_PILOT === 'true';
  const [emailMethod, setEmailMethod] = useState(emailPilot);
  const [byPassword, setByPassword] = useState(true);
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const withPassword = emailMethod && byPassword;
  const [phoneNumber, setPhoneNumber] = useState('');
  const [otpCode, setOtpCode] = useState('');
  const [otpSessionId, setOtpSessionId] = useState('');
  const [cooldown, setCooldown] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [expired, setExpired] = useState(false);
  useEffect(() => {
    setExpired(new URLSearchParams(window.location.search).get('expired') === '1');
  }, []);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [pendingUserPhone, setPendingUserPhone] = useState<string | null>(null);
  const phoneInput = useRef<HTMLInputElement>(null);
  const otpInput = useRef<HTMLInputElement>(null);
  const deniedHeading = useRef<HTMLHeadingElement>(null);

  useEffect(() => {
    if (step === 'PHONE') phoneInput.current?.focus();
    if (step === 'OTP') otpInput.current?.focus();
    if (step === 'ACCESS_DENIED') deniedHeading.current?.focus();
  }, [step]);

  // Already signed in: go on to the page asked for
  useEffect(() => {
    if (user && (isAdmin || isEditorOnly(user.roles))) {
      const next = new URLSearchParams(window.location.search).get('next');
      router.push(afterSignIn(next, user.roles));
    }
  }, [user, isAdmin, router]);

  // Cooldown countdown timer
  useEffect(() => {
    if (cooldown <= 0) return;
    const timer = setInterval(() => {
      setCooldown((prev) => (prev > 0 ? prev - 1 : 0));
    }, 1000);
    return () => clearInterval(timer);
  }, [cooldown]);

  const handleRequestOtp = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setIsSubmitting(true);

    try {
      const res = await ApiClient.requestOtp(
        emailMethod ? { email: phoneNumber.trim() } : { phoneNumber },
      );
      setOtpSessionId(res.otpSessionId);
      setCooldown(res.cooldownSeconds || 60);
      setStep('OTP');
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Failed to request verification code');
    } finally {
      setIsSubmitting(false);
    }
  };

  /** Signed in, by code or password: only the people this portal is for go on. */
  const enter = (session: AuthSessionDto) => {
    const hasAdminPrivilege =
      session.user.roles.includes(Role.SUPER_ADMIN) ||
      session.user.roles.includes(Role.CENTRAL_ADMIN) ||
      session.user.roles.includes(Role.BRANCH_ADMIN) ||
      session.user.roles.includes(Role.BRANCH_VERIFIER);

    const editor = isEditorOnly(session.user.roles);
    const culturalEntry =
      new URLSearchParams(window.location.search).get('next') === '/cultural' &&
      session.user.roles.some((r) => r !== Role.GUEST && r !== Role.REGISTERED_USER);
    const lookupEntry =
      new URLSearchParams(window.location.search).get('next') === '/lookup' &&
      session.user.roles.some((r) =>
        [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(
          r,
        ),
      );
    if (!hasAdminPrivilege && !editor && !culturalEntry && !lookupEntry) {
      setPendingUserPhone(session.user.phoneNumber || phoneNumber);
      setStep('ACCESS_DENIED');
      return;
    }

    login(session);
    const next = new URLSearchParams(window.location.search).get('next');
    router.push(afterSignIn(next, session.user.roles));
  };

  const handlePassword = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setIsSubmitting(true);
    try {
      const session = await ApiClient.passwordLogin(phoneNumber.trim(), password);
      setPassword('');
      enter(session);
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Could not sign in');
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleVerifyOtp = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setIsSubmitting(true);

    try {
      const session = await ApiClient.verifyOtp(
        {
          otpSessionId,
          code: otpCode,
          deviceInfo: {
            deviceId: 'web-browser',
            platform: 'web',
            appVersion: '1.0.0',
          },
        },
        emailMethod,
      );

      enter(session);
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Verification failed');
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleResendOtp = async () => {
    if (cooldown > 0 || isSubmitting) return;
    setError(null);
    setIsSubmitting(true);

    try {
      const res = await ApiClient.requestOtp(
        emailMethod ? { email: phoneNumber.trim() } : { phoneNumber },
      );
      setOtpSessionId(res.otpSessionId);
      setCooldown(res.cooldownSeconds || 60);
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Could not resend verification code');
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <section
      aria-labelledby="login-heading"
      className="flex min-h-screen flex-col items-center justify-center bg-[#FAF8F5] px-4 py-12"
    >
      <div className="mb-8 text-center">
        <BansajMark size="lg" className="mx-auto mb-4 shadow-warm" />
        <h1 id="login-heading" className="font-wordmark text-3xl font-semibold tracking-tight text-[#1F1A17]">
          Bansaj
        </h1>
        <p className="mt-1.5 text-sm text-[#574D44]">Admin portal</p>
      </div>

      <Card className="w-full max-w-md rounded-[24px] shadow-warm">
        <CardContent className="p-6 sm:p-8">
          {expired && !error && (
            <Alert variant="info" className="mb-6">
              Please sign in again. You will return to the page you were on.
            </Alert>
          )}
          {error && (
            <Alert id="login-error" variant="error" title="Error" className="mb-6">
              {error}
            </Alert>
          )}

          {step === 'PHONE' && (
            <form onSubmit={withPassword ? handlePassword : handleRequestOtp} aria-busy={isSubmitting} className="space-y-5">
              {!emailPilot && (
                <button
                  type="button"
                  disabled={isSubmitting}
                  onClick={() => {
                    setEmailMethod(!emailMethod);
                    setPhoneNumber('');
                    setError(null);
                  }}
                  className="inline-flex min-h-[44px] items-center text-xs font-medium text-maroon-700 underline underline-offset-2 hover:text-maroon-900 sm:min-h-0"
                >
                  {emailMethod ? 'Continue with mobile' : 'Continue with email'}
                </button>
              )}

              <div>
                <label
                  htmlFor="login-phone"
                  className="mb-1.5 block text-sm font-medium text-slate-700"
                >
                  {emailMethod ? 'Email address' : 'Mobile number'}
                </label>
                <div className="relative">
                  <span className="pointer-events-none absolute inset-y-0 left-0 flex items-center pl-3 text-sm font-medium text-slate-500">
                    {emailMethod ? '@' : '+977'}
                  </span>
                  <input
                    id="login-phone"
                    ref={phoneInput}
                    autoComplete={withPassword ? 'username' : emailMethod ? 'email' : 'tel-national'}
                    inputMode={emailMethod ? 'email' : 'tel'}
                    aria-describedby={error ? 'phone-help login-error' : 'phone-help'}
                    aria-invalid={Boolean(error)}
                    disabled={isSubmitting}
                    type={emailMethod ? 'email' : 'tel'}
                    required
                    placeholder={emailMethod ? 'name@example.com' : '98XXXXXXXX'}
                    value={emailMethod ? phoneNumber : phoneNumber.replace(/^\+977/, '')}
                    onChange={(e) => setPhoneNumber(e.target.value)}
                    className="block w-full rounded-[14px] border border-[#E2D5BC] bg-white py-2.5 pl-14 pr-4 font-mono text-base text-[#1F1A17] placeholder:text-[#73665A] focus:border-[#A8182D] focus:outline-none focus:ring-2 focus:ring-[#A8182D]/15 disabled:bg-[#F3F0EB]"
                  />
                </div>
                <p id="phone-help" className="mt-2 text-xs text-slate-600">
                  {emailMethod
                    ? 'Enter your verified administrator email address.'
                    : 'Enter a 10-digit Nepal mobile number starting with 98 or 97.'}
                </p>
              </div>

              {withPassword && (
                <div>
                  <div className="mb-1.5 flex items-center justify-between gap-2">
                    <label htmlFor="login-password" className="text-sm font-medium text-slate-700">
                      Password
                    </label>
                    <button
                      type="button"
                      aria-pressed={showPassword}
                      aria-label="Show password"
                      onClick={() => setShowPassword(!showPassword)}
                      className="inline-flex min-h-[44px] items-center text-xs font-medium text-maroon-700 hover:underline sm:min-h-0"
                    >
                      {showPassword ? 'Hide' : 'Show'}
                    </button>
                  </div>
                  <input
                    id="login-password"
                    type={showPassword ? 'text' : 'password'}
                    autoComplete="current-password"
                    aria-describedby={error ? 'password-help login-error' : 'password-help'}
                    aria-invalid={Boolean(error)}
                    disabled={isSubmitting}
                    required
                    maxLength={128}
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                    className="block w-full rounded-[14px] border border-[#E2D5BC] bg-white px-4 py-2.5 text-base text-[#1F1A17] focus:border-[#A8182D] focus:outline-none focus:ring-2 focus:ring-[#A8182D]/15 disabled:bg-[#F3F0EB]"
                  />
                  <p id="password-help" className="mt-2 text-xs text-slate-600">
                    The same password as in the Bansaj app. No password yet? Set one in the app under Settings, Password.
                  </p>
                </div>
              )}

              <Button
                type="submit"
                variant="primary"
                size="lg"
                disabled={isSubmitting || !phoneNumber.trim() || (withPassword && !password)}
                className="w-full"
              >
                {withPassword
                  ? isSubmitting ? 'Signing in...' : 'Sign in'
                  : isSubmitting ? 'Sending code...' : 'Send OTP'}
              </Button>

              {emailMethod && (
                <div className="text-center">
                  <button
                    type="button"
                    disabled={isSubmitting}
                    onClick={() => {
                      setByPassword(!byPassword);
                      setPassword('');
                      setError(null);
                    }}
                    className="inline-flex min-h-[44px] items-center text-sm font-medium text-maroon-700 underline underline-offset-2 hover:text-maroon-900"
                  >
                    {byPassword ? 'Email me a code instead' : 'Use my password instead'}
                  </button>
                </div>
              )}
            </form>
          )}

          {step === 'OTP' && (
            <form onSubmit={handleVerifyOtp} aria-busy={isSubmitting} className="space-y-5">
              <div>
                <div className="mb-1.5 flex items-center justify-between gap-2">
                  <label htmlFor="login-otp" className="text-sm font-medium text-slate-700">
                    Verification code
                  </label>
                  <button
                    type="button"
                    disabled={isSubmitting}
                    onClick={() => {
                      setStep('PHONE');
                      setOtpCode('');
                      setOtpSessionId('');
                      setError(null);
                    }}
                    className="inline-flex min-h-[44px] items-center text-xs font-medium text-maroon-700 hover:underline sm:min-h-0"
                  >
                    Change
                  </button>
                </div>

                <input
                  id="login-otp"
                  ref={otpInput}
                  autoComplete="one-time-code"
                  inputMode="numeric"
                  aria-describedby={error ? 'otp-help login-error' : 'otp-help'}
                  aria-invalid={Boolean(error)}
                  disabled={isSubmitting}
                  type="text"
                  required
                  maxLength={6}
                  placeholder="6-digit code"
                  value={otpCode}
                  onChange={(e) => setOtpCode(e.target.value.replace(/\D/g, ''))}
                  className="block w-full rounded-[14px] border border-[#E2D5BC] bg-white px-4 py-2.5 text-center font-mono text-2xl font-bold tracking-[0.25em] text-[#1F1A17] placeholder:text-base placeholder:font-normal placeholder:tracking-normal placeholder:text-[#73665A] focus:border-[#A8182D] focus:outline-none focus:ring-2 focus:ring-[#A8182D]/15 disabled:bg-[#F3F0EB]"
                />
                <p id="otp-help" className="mt-2 break-words text-center text-xs text-slate-600">
                  Enter the 6-digit code sent to <span className="break-all font-mono">{phoneNumber}</span>.
                </p>
              </div>

              <Button
                type="submit"
                variant="primary"
                size="lg"
                disabled={isSubmitting || otpCode.length !== 6}
                className="w-full"
              >
                {isSubmitting ? 'Verifying...' : 'Verify and sign in'}
              </Button>

              <div className="pt-1 text-center">
                <button
                  type="button"
                  onClick={handleResendOtp}
                  disabled={cooldown > 0 || isSubmitting}
                  className="inline-flex min-h-[44px] items-center text-xs font-medium text-slate-600 hover:text-maroon-700 disabled:cursor-not-allowed disabled:text-slate-400 sm:min-h-0"
                >
                  {cooldown > 0 ? `Resend code in ${cooldown}s` : 'Resend OTP'}
                </button>
              </div>
            </form>
          )}

          {step === 'ACCESS_DENIED' && (
            <div className="space-y-5 text-center">
              <div className="mx-auto flex h-12 w-12 items-center justify-center rounded-full bg-amber-100 text-amber-800">
                <AlertTriangle className="h-6 w-6" aria-hidden="true" />
              </div>
              <div className="space-y-2">
                <h2
                  ref={deniedHeading}
                  tabIndex={-1}
                  className="text-lg font-bold text-slate-900 focus:outline-none"
                >
                  Access denied
                </h2>
                <p className="break-words text-sm text-slate-600">
                  Account <span className="break-all font-mono font-semibold text-slate-900">{pendingUserPhone}</span>{' '}
                  cannot use this portal. It is for admins, branch checkers and culture editors.
                </p>
                <p className="text-xs text-slate-500">
                  If you should have access, ask an admin of the family to give it to you.
                </p>
              </div>

              <Button
                variant="secondary"
                size="lg"
                className="w-full"
                onClick={() => {
                  setStep('PHONE');
                  setOtpCode('');
                  setPendingUserPhone(null);
                }}
              >
                Try another account
              </Button>
            </div>
          )}
        </CardContent>
      </Card>

      <div className="mt-6 flex items-center gap-1.5 text-xs text-slate-500">
        <ShieldCheck className="h-3.5 w-3.5 text-maroon-700" aria-hidden="true" />
        <span>Protected administrator sign-in</span>
      </div>
    </section>
  );
}
