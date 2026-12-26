'use client';

import React, { useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import {
  ChevronDown,
  ChevronRight,
  Laptop,
  LogOut,
  Menu,
  ShieldCheck,
  UserCircle,
} from 'lucide-react';
import { useAuth } from '../context/auth-context';
import { formatEnumLabel, isUuid } from '../lib/format';

export interface AdminHeaderProps {
  onOpenMenu?: () => void;
  menuButtonRef?: React.RefObject<HTMLButtonElement>;
  menuOpen?: boolean;
}

interface Crumb {
  label: string;
  href?: string;
}

function getBreadcrumbs(pathname: string): Crumb[] {
  if (pathname === '/') return [{ label: 'Dashboard' }];
  if (pathname === '/people') return [{ label: 'Family records' }, { label: 'People' }];
  if (pathname.startsWith('/people/')) {
    return [
      { label: 'Family records' },
      { label: 'People', href: '/people' },
      { label: 'Person details' },
    ];
  }
  if (pathname === '/tree') return [{ label: 'Family records' }, { label: 'Tree' }];
  if (pathname === '/members') return [{ label: 'Family records' }, { label: 'Members' }];
  if (pathname === '/not-joined') return [{ label: 'Family records' }, { label: 'Not joined yet' }];
  if (pathname === '/missing-details') return [{ label: 'Family records' }, { label: 'Missing details' }];
  if (pathname === '/gotra') return [{ label: 'Family records' }, { label: 'Gotra to check' }];
  if (pathname === '/marriages') return [{ label: 'Family records' }, { label: 'Marriages' }];
  if (pathname === '/removal-requests') return [{ label: 'Family records' }, { label: 'Removal requests' }];
  if (pathname === '/invitations') return [{ label: 'Family records' }, { label: 'Family invitations' }];
  if (pathname === '/claims') return [{ label: 'Family records' }, { label: 'Claims' }];
  if (pathname === '/change-requests') {
    return [{ label: 'Family records' }, { label: 'Change requests' }];
  }
  if (pathname === '/duplicates') return [{ label: 'Family records' }, { label: 'Duplicates' }];
  if (pathname === '/branches') return [{ label: 'Family records' }, { label: 'Branches' }];
  if (pathname === '/imports') return [{ label: 'Family records' }, { label: 'Imports' }];
  if (pathname === '/lookup') return [{ label: 'Family records' }, { label: 'ID lookup' }];
  if (pathname === '/community') return [{ label: 'Community' }, { label: 'Community' }];
  if (pathname === '/chat') return [{ label: 'Community' }, { label: 'Messages' }];
  if (pathname === '/broadcasts') return [{ label: 'Community' }, { label: 'Notices' }];
  if (pathname === '/calendar') return [{ label: 'Community' }, { label: 'Calendar' }];
  if (pathname === '/cultural') return [{ label: 'Community' }, { label: 'Culture' }];
  if (pathname === '/cultural/rule-proposals') {
    return [
      { label: 'Community' },
      { label: 'Culture', href: '/cultural' },
      { label: 'Rule proposals' },
    ];
  }
  if (pathname === '/map') return [{ label: 'Community' }, { label: 'Household map' }];
  if (pathname === '/follows') return [{ label: 'Community' }, { label: 'Following' }];
  if (pathname === '/audit') return [{ label: 'Operations' }, { label: 'Audit history' }];
  if (pathname === '/media-operations') {
    return [{ label: 'Operations' }, { label: 'Media operations' }];
  }
  if (pathname === '/policies') return [{ label: 'Operations' }, { label: 'Policies' }];
  if (pathname === '/notifications') return [{ label: 'Operations' }, { label: 'Notifications' }];
  if (pathname === '/profile') return [{ label: 'Account' }, { label: 'Profile' }];
  if (pathname === '/mfa') return [{ label: 'Account' }, { label: 'Security' }];
  if (pathname === '/devices') return [{ label: 'Account' }, { label: 'Devices' }];
  if (pathname === '/settings') return [{ label: 'Account' }, { label: 'Settings' }];
  return [{ label: 'Admin Portal' }];
}

function getDisplayIdentity(user: {
  phoneNumber?: string | null;
  email?: string | null;
  id?: string | null;
  fullName?: string | null;
  displayName?: string | null;
}): string {
  const candidates = [user.fullName, user.displayName, user.email, user.phoneNumber];
  for (const candidate of candidates) {
    if (candidate && candidate.trim() && !isUuid(candidate)) {
      return candidate.trim();
    }
  }
  return 'Signed-in account';
}

export function AdminHeader({ onOpenMenu, menuButtonRef, menuOpen }: AdminHeaderProps) {
  const pathname = usePathname() || '/';
  const { user, logout } = useAuth();
  const [menuOpened, setMenuOpened] = useState(false);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const dropdownRef = useRef<HTMLDivElement>(null);

  const crumbs = getBreadcrumbs(pathname);

  const roleLabel = user?.roles?.includes('SUPER_ADMIN' as never)
    ? formatEnumLabel('SUPER_ADMIN')
    : user?.roles?.includes('CENTRAL_ADMIN' as never)
    ? formatEnumLabel('CENTRAL_ADMIN')
    : user?.roles?.includes('BRANCH_ADMIN' as never)
    ? formatEnumLabel('BRANCH_ADMIN')
    : user?.roles?.[0]
    ? formatEnumLabel(String(user.roles[0]))
    : 'Member';

  const accountLabel = user
    ? getDisplayIdentity(user as { phoneNumber?: string; email?: string; id?: string; fullName?: string; displayName?: string })
    : '';

  useEffect(() => {
    setMenuOpened(false);
  }, [pathname]);

  useEffect(() => {
    if (!menuOpened) return;
    const handleClickOutside = (event: MouseEvent) => {
      if (
        dropdownRef.current &&
        !dropdownRef.current.contains(event.target as Node) &&
        triggerRef.current &&
        !triggerRef.current.contains(event.target as Node)
      ) {
        setMenuOpened(false);
      }
    };
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault();
        setMenuOpened(false);
        triggerRef.current?.focus();
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    document.addEventListener('keydown', handleKeyDown);
    return () => {
      document.removeEventListener('mousedown', handleClickOutside);
      document.removeEventListener('keydown', handleKeyDown);
    };
  }, [menuOpened]);

  return (
    <header className="sticky top-0 z-30 flex h-16 shrink-0 items-center justify-between gap-3 border-b border-slate-200 bg-white px-4 sm:px-6 lg:px-8">
      <div className="flex min-w-0 items-center gap-3">
        {onOpenMenu && (
          <button
            ref={menuButtonRef}
            type="button"
            onClick={onOpenMenu}
            aria-label="Open navigation menu"
            aria-expanded={Boolean(menuOpen)}
            aria-controls="admin-navigation-drawer"
            className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-lg border border-slate-200 text-slate-700 hover:bg-slate-100 lg:hidden"
          >
            <Menu className="h-5 w-5" aria-hidden="true" />
          </button>
        )}
        <nav aria-label="Breadcrumb" className="min-w-0">
          <ol className="flex min-w-0 items-center gap-1.5 text-sm">
            {crumbs.map((crumb, idx) => {
              const isLast = idx === crumbs.length - 1;
              return (
                <li
                  key={`${crumb.label}-${idx}`}
                  className={idx === 0 && crumbs.length > 1 ? 'hidden sm:flex sm:items-center sm:gap-1.5' : 'flex min-w-0 items-center gap-1.5'}
                >
                  {idx > 0 && (
                    <ChevronRight
                      className={idx === 1 ? 'hidden h-3.5 w-3.5 shrink-0 text-slate-400 sm:inline' : 'h-3.5 w-3.5 shrink-0 text-slate-400'}
                      aria-hidden="true"
                    />
                  )}
                  {crumb.href && !isLast ? (
                    <Link
                      href={crumb.href}
                      className="truncate text-slate-600 hover:text-maroon-700 hover:underline"
                    >
                      {crumb.label}
                    </Link>
                  ) : (
                    <span
                      className={
                        isLast
                          ? 'truncate font-semibold text-slate-900'
                          : 'truncate text-slate-500'
                      }
                      aria-current={isLast ? 'page' : undefined}
                    >
                      {crumb.label}
                    </span>
                  )}
                </li>
              );
            })}
          </ol>
        </nav>
      </div>

      <div className="relative flex shrink-0 items-center gap-2">
        {user ? (
          <>
            <button
              ref={triggerRef}
              type="button"
              onClick={() => setMenuOpened((prev) => !prev)}
              aria-haspopup="menu"
              aria-expanded={menuOpened}
              aria-label="Account menu"
              className="inline-flex min-h-[44px] items-center gap-2 rounded-lg border border-slate-200 bg-white px-2.5 py-1.5 text-left text-sm transition-colors hover:bg-slate-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-maroon-600 sm:min-h-[40px] sm:px-3"
            >
              <UserCircle className="h-5 w-5 shrink-0 text-maroon-700" aria-hidden="true" />
              <span className="hidden min-w-0 sm:block">
                <span className="block max-w-[160px] truncate text-xs font-semibold leading-tight text-slate-900">
                  {accountLabel}
                </span>
                <span className="block max-w-[160px] truncate text-[11px] leading-tight text-slate-600">
                  {roleLabel}
                </span>
              </span>
              <ChevronDown
                className="h-4 w-4 shrink-0 text-slate-500"
                aria-hidden="true"
              />
            </button>

            {menuOpened && (
              <div
                ref={dropdownRef}
                role="menu"
                aria-label="Account actions"
                className="absolute right-0 top-full z-40 mt-2 w-60 max-w-[calc(100vw-2rem)] rounded-xl border border-slate-200 bg-white py-1.5 shadow-lg"
              >
                <div className="border-b border-slate-100 px-3.5 py-2.5">
                  <p className="break-words text-sm font-semibold text-slate-900">{accountLabel}</p>
                  <p className="break-words text-xs text-slate-600">{roleLabel}</p>
                </div>
                <div className="py-1">
                  <Link
                    href="/profile"
                    role="menuitem"
                    onClick={() => setMenuOpened(false)}
                    className="flex min-h-[44px] items-center gap-2.5 px-3.5 py-2 text-sm text-slate-700 hover:bg-slate-50 hover:text-slate-900 sm:min-h-[38px]"
                  >
                    <UserCircle className="h-4 w-4 text-slate-500" aria-hidden="true" />
                    <span>Profile</span>
                  </Link>
                  <Link
                    href="/mfa?setup=1"
                    role="menuitem"
                    onClick={() => setMenuOpened(false)}
                    className="flex min-h-[44px] items-center gap-2.5 px-3.5 py-2 text-sm text-slate-700 hover:bg-slate-50 hover:text-slate-900 sm:min-h-[38px]"
                  >
                    <ShieldCheck className="h-4 w-4 text-slate-500" aria-hidden="true" />
                    <span>Security</span>
                  </Link>
                  <Link
                    href="/devices"
                    role="menuitem"
                    onClick={() => setMenuOpened(false)}
                    className="flex min-h-[44px] items-center gap-2.5 px-3.5 py-2 text-sm text-slate-700 hover:bg-slate-50 hover:text-slate-900 sm:min-h-[38px]"
                  >
                    <Laptop className="h-4 w-4 text-slate-500" aria-hidden="true" />
                    <span>Devices</span>
                  </Link>
                </div>
                <div className="border-t border-slate-100 pt-1">
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setMenuOpened(false);
                      void logout();
                    }}
                    className="flex min-h-[44px] w-full items-center gap-2.5 px-3.5 py-2 text-left text-sm font-medium text-red-700 hover:bg-red-50 sm:min-h-[38px]"
                  >
                    <LogOut className="h-4 w-4" aria-hidden="true" />
                    <span>Log out</span>
                  </button>
                </div>
              </div>
            )}
          </>
        ) : (
          <Link
            href="/login"
            className="inline-flex min-h-[44px] items-center justify-center rounded-lg bg-maroon-700 px-3.5 py-1.5 text-xs font-semibold text-white transition-colors hover:bg-maroon-800 sm:min-h-[36px]"
          >
            Sign in
          </Link>
        )}
      </div>
    </header>
  );
}
