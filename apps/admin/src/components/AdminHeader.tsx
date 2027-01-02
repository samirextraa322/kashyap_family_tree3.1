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
import { useAsk } from './confirm';
import { formatEnumLabel, isUuid } from '../lib/format';
import { usePortalFamilyLabel } from './PortalFamilyBoundary';
import { familyAdminRoleLabel } from '../lib/family-admin';
import { mayOpen } from '../lib/nav-roles';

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
  if (pathname.startsWith('/claims/family-code/')) {
    return [
      { label: 'Family records' },
      { label: 'Claims', href: '/claims' },
      { label: 'Family code check' },
    ];
  }
  if (pathname === '/change-requests') {
    return [{ label: 'Family records' }, { label: 'Change requests' }];
  }
  if (pathname === '/duplicates') return [{ label: 'Family records' }, { label: 'Duplicates' }];
  if (pathname === '/branches') return [{ label: 'Family records' }, { label: 'Branches' }];
  if (pathname === '/family-branches') return [{ label: 'Family records' }, { label: 'Branches' }];
  if (pathname === '/family-branches/new') {
    return [
      { label: 'Family records' },
      { label: 'Branches', href: '/family-branches' },
      { label: 'Make a branch' },
    ];
  }
  if (pathname === '/family-branches/join') {
    return [
      { label: 'Family records' },
      { label: 'Branches', href: '/family-branches' },
      { label: 'Join two branches' },
    ];
  }
  if (pathname === '/family-branches/history') {
    return [{ label: 'Family records' }, { label: 'Move history' }];
  }
  if (pathname === '/family-branches/admins') {
    return [{ label: 'Family records' }, { label: 'Branch admins' }];
  }
  if (pathname.startsWith('/family-branches/')) {
    return [
      { label: 'Family records' },
      { label: 'Branches', href: '/family-branches' },
      { label: 'Branch details' },
    ];
  }
  if (pathname === '/family-settings') {
    return [{ label: 'Family records' }, { label: 'Family settings' }];
  }
  if (pathname === '/imports') return [{ label: 'Family records' }, { label: 'Imports' }];
  if (pathname === '/lookup') return [{ label: 'Family records' }, { label: 'ID lookup' }];
  if (pathname === '/community') return [{ label: 'Community' }, { label: 'Community' }];
  if (pathname === '/chat') return [{ label: 'Community' }, { label: 'Messages' }];
  if (pathname === '/reports') return [{ label: 'Community' }, { label: 'Event reports' }];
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
  if (pathname === '/cultural/new') {
    return [
      { label: 'Community' },
      { label: 'Culture', href: '/cultural' },
      { label: 'New story' },
    ];
  }
  if (pathname.startsWith('/cultural/')) {
    return [
      { label: 'Community' },
      { label: 'Culture', href: '/cultural' },
      { label: 'Story' },
    ];
  }
  if (pathname === '/how-it-is-going') {
    return [{ label: 'Owner summary' }, { label: 'How it is going' }];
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
  const candidates = [user.fullName, user.displayName];
  for (const candidate of candidates) {
    if (candidate && candidate.trim() && !isUuid(candidate)) {
      return candidate.trim();
    }
  }
  return 'Signed-in account';
}

export function AdminHeader({ onOpenMenu, menuButtonRef, menuOpen }: AdminHeaderProps) {
  const pathname = usePathname() || '/';
  const { user, logout, hasUnsavedDraft, isLoading, familyAdmin, familyAccess } = useAuth();
  const ask = useAsk();
  const [menuOpened, setMenuOpened] = useState(false);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const dropdownRef = useRef<HTMLDivElement>(null);

  const crumbs = getBreadcrumbs(pathname);
  const familyRoleText = familyAdminRoleLabel(familyAdmin);
  const familyName = familyAdmin?.name ?? '';
  const portalFamilyLabel = usePortalFamilyLabel();

  const roleLabel = familyRoleText
    ? familyRoleText
    : user?.roles?.includes('SUPER_ADMIN' as never)
    ? formatEnumLabel('SUPER_ADMIN')
    : user?.roles?.includes('CENTRAL_ADMIN' as never)
    ? formatEnumLabel('CENTRAL_ADMIN')
    : user?.roles?.includes('BRANCH_ADMIN' as never)
    ? formatEnumLabel('BRANCH_ADMIN')
    : user?.roles?.[0]
    ? formatEnumLabel(String(user.roles[0]))
    : 'Member';

  const badgeText = portalFamilyLabel ?? (familyName && familyRoleText ? `${familyName} · ${familyRoleText}` : roleLabel);
  const canOpenSecurity = user ? mayOpen('/mfa?setup=1', user.roles, familyAccess) : false;

  const accountLabel = user
    ? getDisplayIdentity(user as { phoneNumber?: string; email?: string; id?: string; fullName?: string; displayName?: string })
    : '';

  /** A sign-out the person chose asks once before an unsaved story is lost. */
  const signOut = async () => {
    if (await hasUnsavedDraft()) {
      const yes = await ask({ title: 'Sign out?', message: 'Your unsaved story will be deleted.', confirmLabel: 'Sign out', danger: true });
      if (yes === null) return;
    }
    await logout();
  };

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
    <header className="sticky top-0 z-30 flex h-16 shrink-0 items-center justify-between gap-3 border-b border-[#EDE3CF] bg-white/95 px-4 backdrop-blur-sm sm:px-6 lg:px-10">
      <div className="flex min-w-0 items-center gap-3">
        {onOpenMenu && (
          <button
            ref={menuButtonRef}
            type="button"
            onClick={onOpenMenu}
            aria-label="Open navigation menu"
            aria-expanded={Boolean(menuOpen)}
            aria-controls="admin-navigation-drawer"
            className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#3D352E] hover:bg-[#E9E3DA] lg:hidden"
          >
            <Menu className="h-5 w-5" strokeWidth={1.65} aria-hidden="true" />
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
                      strokeWidth={1.65}
                      className={idx === 1 ? 'hidden h-3.5 w-3.5 shrink-0 text-[#6B5F54] sm:inline' : 'h-3.5 w-3.5 shrink-0 text-[#6B5F54]'}
                      aria-hidden="true"
                    />
                  )}
                  {crumb.href && !isLast ? (
                    <Link
                      href={crumb.href}
                      className="-my-3 inline-flex min-h-[44px] min-w-[44px] items-center truncate text-[#574D44] hover:text-[#A8182D] hover:underline"
                    >
                      {crumb.label}
                    </Link>
                  ) : (
                    <span
                      className={
                        isLast
                          ? 'truncate font-semibold text-[#1F1A17]'
                          : 'truncate text-[#574D44]'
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
          {portalFamilyLabel && <p className="max-w-full truncate text-xs text-[#6B5F54] md:hidden" title={portalFamilyLabel}>{portalFamilyLabel}</p>}
        </nav>
      </div>

      <div className="relative flex shrink-0 items-center gap-2">
        {user ? (
          <>
            <span className="hidden max-w-[260px] items-center gap-1.5 rounded-full bg-[#F3F0EB] px-3 py-1.5 text-xs font-medium text-[#3D352E] md:inline-flex">
              <ShieldCheck className="h-3.5 w-3.5 shrink-0 text-[#7A5A1E]" strokeWidth={1.65} aria-hidden="true" />
              <span className="truncate">{badgeText}</span>
            </span>
            <button
              ref={triggerRef}
              type="button"
              onClick={() => setMenuOpened((prev) => !prev)}
              aria-haspopup="menu"
              aria-expanded={menuOpened}
              aria-label="Account menu"
              className="inline-flex min-h-[44px] items-center gap-2 rounded-full border border-[#EDE3CF] bg-white px-3 py-1.5 text-left text-sm transition-colors hover:bg-[#FAF8F5] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D] sm:min-h-[40px] sm:px-3.5"
            >
              <UserCircle className="h-5 w-5 shrink-0 text-[#A8182D]" strokeWidth={1.65} aria-hidden="true" />
              <span className="hidden min-w-0 sm:block">
                <span className="block max-w-[160px] truncate text-xs font-semibold leading-tight text-[#1F1A17]">
                  {accountLabel}
                </span>
                <span className="block max-w-[160px] truncate text-[11px] leading-tight text-[#574D44]">
                  {roleLabel}
                </span>
              </span>
              <ChevronDown
                className="h-4 w-4 shrink-0 text-[#6B5F54]"
                strokeWidth={1.65}
                aria-hidden="true"
              />
            </button>

            {menuOpened && (
              <div
                ref={dropdownRef}
                role="menu"
                aria-label="Account actions"
                className="shadow-warm-lg absolute right-0 top-full z-40 mt-2 w-60 max-w-[calc(100vw-2rem)] rounded-[20px] border border-[#EDE3CF] bg-white py-2"
              >
                <div className="border-b border-[#EDE3CF] px-4 py-2.5">
                  <p className="break-words text-sm font-semibold text-[#1F1A17]">{accountLabel}</p>
                  {familyName && (
                    <p className="break-words text-xs font-medium text-[#3D352E]">{familyName}</p>
                  )}
                  <p className="break-words text-xs text-[#574D44]">{roleLabel}</p>
                </div>
                <div className="py-1">
                  <Link
                    href="/profile"
                    role="menuitem"
                    onClick={() => setMenuOpened(false)}
                    className="flex min-h-[44px] items-center gap-2.5 px-4 py-2 text-sm text-[#3D352E] hover:bg-[#FAF8F5] hover:text-[#1F1A17] sm:min-h-[38px]"
                  >
                    <UserCircle className="h-4 w-4 text-[#6B5F54]" strokeWidth={1.65} aria-hidden="true" />
                    <span>Profile</span>
                  </Link>
                  {canOpenSecurity && (
                    <Link
                      href="/mfa?setup=1"
                      role="menuitem"
                      onClick={() => setMenuOpened(false)}
                      className="flex min-h-[44px] items-center gap-2.5 px-4 py-2 text-sm text-[#3D352E] hover:bg-[#FAF8F5] hover:text-[#1F1A17] sm:min-h-[38px]"
                    >
                      <ShieldCheck className="h-4 w-4 text-[#6B5F54]" strokeWidth={1.65} aria-hidden="true" />
                      <span>Security</span>
                    </Link>
                  )}
                  <Link
                    href="/devices"
                    role="menuitem"
                    onClick={() => setMenuOpened(false)}
                    className="flex min-h-[44px] items-center gap-2.5 px-4 py-2 text-sm text-[#3D352E] hover:bg-[#FAF8F5] hover:text-[#1F1A17] sm:min-h-[38px]"
                  >
                    <Laptop className="h-4 w-4 text-[#6B5F54]" strokeWidth={1.65} aria-hidden="true" />
                    <span>Devices</span>
                  </Link>
                </div>
                <div className="border-t border-[#EDE3CF] pt-1">
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setMenuOpened(false);
                      void signOut();
                    }}
                    className="flex min-h-[44px] w-full items-center gap-2.5 px-4 py-2 text-left text-sm font-medium text-[#A8182D] hover:bg-[#F9ECED] sm:min-h-[38px]"
                  >
                    <LogOut className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
                    <span>Log out</span>
                  </button>
                </div>
              </div>
            )}
          </>
        ) : isLoading ? null : (
          <Link
            href="/login"
            className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#A8182D] px-4 py-1.5 text-xs font-semibold text-white transition-colors hover:bg-[#8A1224] sm:min-h-[36px]"
          >
            Sign in
          </Link>
        )}
      </div>
    </header>
  );
}
