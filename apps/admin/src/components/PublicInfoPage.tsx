import Link from 'next/link';
import type { ReactNode } from 'react';

export function readPublicHelpEmail(): string | null {
  const raw = (process.env.PUBLIC_HELP_EMAIL ?? '').trim();
  if (!raw) return null;
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(raw) ? raw : null;
}

export function PublicHelpNotice({
  email,
  lang,
}: {
  email: string | null;
  lang: 'en' | 'ne';
}) {
  if (email) {
    return (
      <p className="text-sm text-slate-800">
        {lang === 'ne' ? 'सहायता इमेल: ' : 'Help email: '}
        <a
          href={`mailto:${email}`}
          className="font-semibold text-maroon-800 underline underline-offset-2"
        >
          {email}
        </a>
      </p>
    );
  }
  return (
    <p className="text-sm text-slate-700">
      {lang === 'ne'
        ? 'सहायता इमेल अहिले सेट गरिएको छैन।'
        : 'Help email is not set up yet.'}
    </p>
  );
}

export function PublicInfoPage({
  titleEn,
  titleNe,
  current,
  draftBanner = true,
  children,
}: {
  titleEn: string;
  titleNe: string;
  current: 'delete-account' | 'privacy' | 'rules';
  draftBanner?: boolean;
  children: ReactNode;
}) {
  const nav = [
    { href: '/privacy', id: 'privacy', label: 'Privacy / गोपनीयता' },
    { href: '/rules', id: 'rules', label: 'Rules / नियम' },
    { href: '/delete-account', id: 'delete-account', label: 'Delete account / खाता हटाउने' },
  ] as const;

  return (
    <div className="min-h-screen bg-slate-50 text-slate-900">
      <header className="border-b border-slate-200 bg-white">
        <div className="mx-auto flex max-w-3xl flex-wrap items-center justify-between gap-4 px-5 py-4">
          <div className="flex items-center gap-3">
            <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-maroon-900 text-sm font-bold text-gold-300">
              NB
            </div>
            <div>
              <p className="text-sm font-bold leading-tight text-slate-900">
                Nepali Bansawali
              </p>
              <p className="text-xs text-slate-600">नेपाली वंशावली</p>
            </div>
          </div>
          <nav aria-label="Public information pages" className="flex flex-wrap gap-x-4 gap-y-1 text-sm">
            {nav.map((item) => (
              <Link
                key={item.id}
                href={item.href}
                aria-current={current === item.id ? 'page' : undefined}
                className={
                  current === item.id
                    ? 'inline-flex min-h-[44px] items-center font-semibold text-maroon-800 underline underline-offset-4 sm:min-h-0'
                    : 'inline-flex min-h-[44px] items-center text-slate-700 hover:text-maroon-800 hover:underline underline-offset-4 sm:min-h-0'
                }
              >
                {item.label}
              </Link>
            ))}
          </nav>
        </div>
      </header>

      <div className="mx-auto max-w-3xl space-y-6 px-4 py-6 sm:px-5 sm:py-8">
        {draftBanner && (
          <div
            role="note"
            className="rounded-xl border border-amber-300 bg-amber-50 px-4 py-3 text-sm text-amber-950"
          >
            <p className="font-semibold">
              Draft, to be approved by the owner.
            </p>
            <p className="mt-1">मस्यौदा — मालिकको स्वीकृति बाँकी।</p>
          </div>
        )}

        <div className="space-y-2">
          <h1 className="break-words text-2xl font-bold tracking-tight text-slate-900 sm:text-3xl">
            {titleEn}
          </h1>
          <p className="break-words text-lg font-medium text-slate-700">{titleNe}</p>
          <div className="flex flex-wrap items-center gap-3 pt-1 text-sm">
            <a href="#english" className="inline-flex min-h-[44px] items-center font-medium text-maroon-800 underline underline-offset-2 sm:min-h-0">
              English
            </a>
            <span aria-hidden="true" className="text-slate-400">·</span>
            <a href="#nepali" className="inline-flex min-h-[44px] items-center font-medium text-maroon-800 underline underline-offset-2 sm:min-h-0">
              नेपाली
            </a>
          </div>
        </div>

        <article className="space-y-8 break-words rounded-2xl border border-slate-200 bg-white p-4 shadow-sm sm:p-8">
          {children}
        </article>

        <footer className="pb-8 text-center text-xs text-slate-500">
          Nepali Bansawali · Private family genealogy and events
        </footer>
      </div>
    </div>
  );
}
