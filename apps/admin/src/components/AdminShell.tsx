'use client';

import React, { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { PortalFamilySelector } from './PortalFamilyBoundary';
import { usePathname, useRouter } from 'next/navigation';
import {
  Activity,
  Bell,
  BookOpen,
  Calendar,
  ChevronDown,
  Copy,
  FileCheck2,
  Flag,
  GitBranch,
  History,
  HardDrive,
  HeartHandshake,
  Home,
  Laptop,
  MailOpen,
  LayoutDashboard,
  ListChecks,
  Mail,
  MapPin,
  Megaphone,
  MessageSquare,
  Network,
  Search,
  Settings,
  ShieldCheck,
  Upload,
  UserCheck,
  UserCircle,
  UserCog,
  UserMinus,
  Users,
  X,
} from 'lucide-react';
import { cn } from '../lib/format';
import { AdminHeader } from './AdminHeader';
import { BansajMark } from './BansajMark';
import { useAuth } from '../context/auth-context';
import { isEditorOnly, isFamilyBranchRoute, isFamilyRestrictedRoute, mayOpen } from '../lib/nav-roles';
import {
  DashboardCountsProvider,
  useDashboardCounts,
  type DashboardPendingCounts,
} from './DashboardCountsContext';

export interface NavItem {
  label: string;
  href: string;
  icon: React.ComponentType<{ className?: string; strokeWidth?: number | string }>;
  countKey?: keyof DashboardPendingCounts;
}

export interface NavGroup {
  id: string;
  label: string;
  items: NavItem[];
}

export const NAV_GROUPS: NavGroup[] = [
  {
    id: 'overview',
    label: 'Overview',
    items: [{ label: 'Dashboard', href: '/', icon: LayoutDashboard }],
  },
  {
    id: 'family-records',
    label: 'Family records',
    items: [
      { label: 'People', href: '/people', icon: Users },
      { label: 'Members', href: '/members', icon: UserCog },
      { label: 'Not joined yet', href: '/not-joined', icon: Mail },
      { label: 'Missing details', href: '/missing-details', icon: ListChecks },
      { label: 'Tree', href: '/tree', icon: Network },
      { label: 'Family invitations', href: '/invitations', icon: MailOpen },
      { label: 'Claims', href: '/claims', icon: UserCheck, countKey: 'claims' },
      {
        label: 'Change requests',
        href: '/change-requests',
        icon: FileCheck2,
        countKey: 'changes',
      },
      { label: 'Duplicates', href: '/duplicates', icon: Copy, countKey: 'duplicates' },
      { label: 'Marriages', href: '/marriages', icon: HeartHandshake, countKey: 'marriages' },
      { label: 'Gotra to check', href: '/gotra', icon: ListChecks },
      { label: 'Removal requests', href: '/removal-requests', icon: UserMinus, countKey: 'removals' },
      { label: 'Branches', href: '/branches', icon: GitBranch },
      { label: 'Family branches', href: '/family-branches', icon: GitBranch },
      { label: 'Family settings', href: '/family-settings', icon: Settings },
      { label: 'Branch admins', href: '/family-branches/admins', icon: ShieldCheck },
      { label: 'Move history', href: '/family-branches/history', icon: History },
      { label: 'Imports', href: '/imports', icon: Upload },
      { label: 'ID lookup', href: '/lookup', icon: Search },
    ],
  },
  {
    id: 'community',
    label: 'Community',
    items: [
      { label: 'Community', href: '/community', icon: Home },
      { label: 'Messages', href: '/chat', icon: MessageSquare },
      { label: 'Event reports', href: '/reports', icon: Flag, countKey: 'reports' },
      { label: 'Notices', href: '/broadcasts', icon: Megaphone },
      { label: 'Calendar', href: '/calendar', icon: Calendar },
      { label: 'Culture stories', href: '/cultural', icon: BookOpen },
      { label: 'Household map', href: '/map', icon: MapPin, countKey: 'locations' },
      { label: 'Following', href: '/follows', icon: HeartHandshake },
    ],
  },
  {
    id: 'operations',
    label: 'Operations',
    items: [
      { label: 'Audit history', href: '/audit', icon: Activity },
      { label: 'Media operations', href: '/media-operations', icon: HardDrive },
      { label: 'Policies', href: '/policies', icon: FileCheck2 },
      { label: 'Notifications', href: '/notifications', icon: Bell },
    ],
  },
  {
    id: 'account',
    label: 'Account',
    items: [
      { label: 'Profile', href: '/profile', icon: UserCircle },
      { label: 'Security', href: '/mfa?setup=1', icon: ShieldCheck },
      { label: 'Devices', href: '/devices', icon: Laptop },
      { label: 'Settings', href: '/settings', icon: Settings },
    ],
  },
];

const COLLAPSED_GROUPS_KEY = 'kashyap_admin_nav_collapsed_groups';

function readCollapsedGroups(): Record<string, boolean> {
  if (typeof window === 'undefined') return {};
  try {
    const raw = window.localStorage.getItem(COLLAPSED_GROUPS_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? (parsed as Record<string, boolean>) : {};
  } catch {
    return {};
  }
}

function writeCollapsedGroups(value: Record<string, boolean>) {
  if (typeof window === 'undefined') return;
  try {
    window.localStorage.setItem(COLLAPSED_GROUPS_KEY, JSON.stringify(value));
  } catch {
    // Ignore storage errors (private browsing, quota, disabled storage).
  }
}

function isLinkActive(pathname: string, href: string): boolean {
  const baseHref = href.split('?')[0];
  if (baseHref === '/') return pathname === '/';
  if (pathname === baseHref) return true;
  if (!pathname.startsWith(`${baseHref}/`)) return false;
  // A page with its own link (such as /family-branches/admins) lights up that link only, not the one above it.
  return !NAV_GROUPS.some((group) => group.items.some((item) => item.href.split('?')[0] === pathname));
}

function findActiveGroupId(pathname: string): string | null {
  for (const group of NAV_GROUPS) {
    if (group.items.some((item) => isLinkActive(pathname, item.href))) {
      return group.id;
    }
  }
  return null;
}

function SidebarContent({
  pathname,
  collapsedGroups,
  onToggleGroup,
  onNavigate,
  closeButton,
}: {
  pathname: string;
  collapsedGroups: Record<string, boolean>;
  onToggleGroup: (groupId: string) => void;
  onNavigate?: () => void;
  closeButton?: React.ReactNode;
}) {
  const { counts } = useDashboardCounts();
  const { user, familyAccess, familyBranchesEnabled } = useAuth();
  const roles = user?.roles ?? [];
  const rolesKey = `${roles.join(',')}:${familyAccess.status}:${familyAccess.family?.role ?? ''}:${familyBranchesEnabled ? 'fb' : ''}`;
  const groups = NAV_GROUPS.map((group) => ({
    ...group,
    items: group.items.filter((item) => mayOpen(item.href, roles, familyAccess, familyBranchesEnabled)),
  })).filter((group) => group.items.length > 0);
  const activeLinkRef = useRef<HTMLAnchorElement | null>(null);

  useEffect(() => {
    const el = activeLinkRef.current;
    if (!el) return;
    try {
      el.scrollIntoView({ block: 'nearest' });
    } catch {
      // Older environments may not support options object.
    }
  }, [pathname, collapsedGroups, rolesKey]);

  return (
    <div className="flex h-full flex-col bg-[#FAF8F5] text-[#1F1A17]">
      <div className="flex shrink-0 items-center justify-between gap-3 border-b border-[#EDE3CF] px-5 py-5">
        <div className="flex min-w-0 items-center gap-3">
          <BansajMark size="md" />
          <div className="min-w-0">
            <p className="font-wordmark truncate text-[16px] font-semibold leading-tight text-[#1F1A17]">
              Bansaj
            </p>
            <p className="truncate text-xs text-[#6B5F54]">Admin portal</p>
          </div>
        </div>
        {closeButton}
      </div>

      <PortalFamilySelector />
      <nav
        aria-label="Administration navigation"
        className="flex-1 space-y-5 overflow-y-auto px-3 py-4"
      >
        {groups.map((group) => {
          const isOverview = group.id === 'overview';
          const isCollapsed = !isOverview && Boolean(collapsedGroups[group.id]);
          const groupPendingTotal = group.items.reduce((sum, item) => {
            if (!item.countKey) return sum;
            return sum + (counts[item.countKey] ?? 0);
          }, 0);

          return (
            <div key={group.id}>
              {isOverview ? (
                <p className="mb-1.5 px-3 text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54]">
                  {group.label}
                </p>
              ) : (
                <button
                  type="button"
                  onClick={() => onToggleGroup(group.id)}
                  aria-expanded={!isCollapsed}
                  aria-controls={`nav-group-${group.id}`}
                  className="mb-1 flex min-h-[44px] w-full items-center justify-between rounded-full px-3 py-1.5 text-left text-[11px] font-semibold uppercase tracking-[0.08em] text-[#6B5F54] transition-colors hover:bg-[#F3F0EB] hover:text-[#1F1A17] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#A8182D] lg:min-h-[34px]"
                >
                  <span className="flex min-w-0 items-center gap-2">
                    <span className="truncate">{group.label}</span>
                    {isCollapsed && groupPendingTotal > 0 && (
                      <span
                        aria-label={`${groupPendingTotal} pending`}
                        className="rounded-full bg-[#F3DFE2] px-2 py-0.5 text-[10px] font-bold leading-none text-[#8A1224]"
                      >
                        {groupPendingTotal}
                      </span>
                    )}
                  </span>
                  <ChevronDown
                    strokeWidth={1.65}
                    className={cn(
                      'h-3.5 w-3.5 shrink-0 transition-transform motion-reduce:transition-none',
                      isCollapsed && '-rotate-90',
                    )}
                    aria-hidden="true"
                  />
                </button>
              )}

              {!isCollapsed && (
                <ul id={`nav-group-${group.id}`} className="space-y-0.5">
                  {group.items.map((item) => {
                    const Icon = item.icon;
                    const active = isLinkActive(pathname, item.href);
                    const pendingCount = item.countKey ? counts[item.countKey] : undefined;

                    return (
                      <li key={item.href}>
                        <Link
                          ref={active ? activeLinkRef : undefined}
                          href={item.href}
                          onClick={onNavigate}
                          aria-current={active ? 'page' : undefined}
                          className={cn(
                            'relative flex min-h-[44px] items-center justify-between gap-2 rounded-[14px] px-3 py-2 text-sm transition-colors motion-reduce:transition-none lg:min-h-[40px]',
                            'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
                            active
                              ? 'bg-[#F9ECED] font-semibold text-[#8A1224]'
                              : 'font-medium text-[#3D352E] hover:bg-[#F3F0EB] hover:text-[#1F1A17]',
                          )}
                        >
                          {active && (
                            <span
                              aria-hidden="true"
                              className="absolute left-0 top-2 bottom-2 w-[3px] rounded-full bg-[#A8182D]"
                            />
                          )}
                          <span className="flex min-w-0 items-center gap-3">
                            <Icon
                              strokeWidth={1.65}
                              className={cn(
                                'h-4 w-4 shrink-0',
                                active ? 'text-[#A8182D]' : 'text-[#6B5F54]',
                              )}
                              aria-hidden="true"
                            />
                            <span className="truncate">{item.label}</span>
                          </span>
                          {typeof pendingCount === 'number' && pendingCount > 0 && (
                            <span
                              aria-label={`${pendingCount} pending`}
                              className={cn(
                                'shrink-0 rounded-full px-2 py-0.5 text-[11px] font-semibold leading-none',
                                active
                                  ? 'bg-[#A8182D] text-white'
                                  : 'bg-[#F3F0EB] text-[#574D44]',
                              )}
                            >
                              {pendingCount}
                            </span>
                          )}
                        </Link>
                      </li>
                    );
                  })}
                </ul>
              )}
            </div>
          );
        })}
      </nav>

      <div className="shrink-0 border-t border-[#EDE3CF] px-5 py-4 text-xs text-[#6B5F54]">
        <p className="font-semibold text-[#2B2520]">Jyphra Technology</p>
        <p className="mt-0.5">Family administration</p>
      </div>
    </div>
  );
}

function AdminShellInner({ children }: { children: React.ReactNode }) {
  const pathname = usePathname() || '/';
  const router = useRouter();
  const { user, accessToken, isLoading, reconnecting, expired, familyAccess, familyBranchesEnabled, capabilitiesStatus } = useAuth();
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [collapsedGroups, setCollapsedGroups] = useState<Record<string, boolean>>({});
  const menuButtonRef = useRef<HTMLButtonElement>(null);
  const closeButtonRef = useRef<HTMLButtonElement>(null);
  const previousPathname = useRef(pathname);
  const publicPages = ['/login', '/delete-account', '/privacy', '/rules'];
  const isPublicPage = publicPages.includes(pathname);
  const isAuthPage = isPublicPage || pathname === '/mfa';
  const needsSignIn = !isAuthPage && !isLoading && !reconnecting && (!user || !accessToken);

  useEffect(() => {
    if (!needsSignIn) return;
    const target = `${pathname}${typeof window !== 'undefined' ? window.location.search : ''}`;
    // The same address as the redirect after an ended session: whichever comes first, the reason stays.
    const query = [expired && 'expired=1', target && (expired || target !== '/') && `next=${encodeURIComponent(target)}`].filter(Boolean).join('&');
    router.replace(`/login${query && `?${query}`}`);
  }, [needsSignIn, expired, pathname, router]);

  // The dashboard has nothing for somebody who only writes stories.
  const toStories = pathname === '/' && !!user && isEditorOnly(user.roles) && !familyAccess.localRights?.owner && !familyAccess.localRights?.admin;
  useEffect(() => {
    if (toStories) router.replace('/cultural');
  }, [toStories, router]);

  useEffect(() => {
    const stored = readCollapsedGroups();
    const activeGroup = findActiveGroupId(pathname);
    if (activeGroup && stored[activeGroup]) {
      setCollapsedGroups({ ...stored, [activeGroup]: false });
    } else {
      setCollapsedGroups(stored);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (previousPathname.current !== pathname) {
      previousPathname.current = pathname;
      setDrawerOpen(false);
      const activeGroup = findActiveGroupId(pathname);
      if (activeGroup) {
        setCollapsedGroups((prev) => {
          if (!prev[activeGroup]) return prev;
          const next = { ...prev, [activeGroup]: false };
          writeCollapsedGroups(next);
          return next;
        });
      }
    }
  }, [pathname]);

  const toggleGroup = useCallback((groupId: string) => {
    setCollapsedGroups((prev) => {
      const next = { ...prev, [groupId]: !prev[groupId] };
      writeCollapsedGroups(next);
      return next;
    });
  }, []);

  useEffect(() => {
    if (!drawerOpen) return;
    closeButtonRef.current?.focus();

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault();
        setDrawerOpen(false);
        menuButtonRef.current?.focus();
      }
    };

    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    window.addEventListener('keydown', handleKeyDown);
    return () => {
      document.body.style.overflow = previousOverflow;
      window.removeEventListener('keydown', handleKeyDown);
    };
  }, [drawerOpen]);

  const closeDrawer = () => {
    setDrawerOpen(false);
    menuButtonRef.current?.focus();
  };

  if (isPublicPage) {
    return (
      <main id="main-content" tabIndex={-1} className="min-h-screen bg-[#FAF8F5]">
        {children}
      </main>
    );
  }

  if (needsSignIn || toStories) {
    return (
      <main id="main-content" tabIndex={-1} className="flex min-h-screen items-center justify-center bg-[#FAF8F5] px-4">
        <p className="text-sm text-[#574D44]">{toStories ? 'Opening culture stories...' : 'Opening sign in...'}</p>
      </main>
    );
  }

  const isFamilyBranchPath = isFamilyBranchRoute(pathname);
  const blockedForFamilyBranches =
    !isAuthPage &&
    !needsSignIn &&
    !toStories &&
    Boolean(user) &&
    isFamilyBranchPath &&
    !mayOpen(pathname, user!.roles, familyAccess, familyBranchesEnabled);
  const blockedForFamily =
    !isAuthPage &&
    !needsSignIn &&
    !toStories &&
    Boolean(user) &&
    isFamilyRestrictedRoute(pathname, user!.roles, familyAccess);
  const checkingAccess =
    (blockedForFamily && familyAccess.status === 'loading') ||
    (blockedForFamilyBranches && (capabilitiesStatus === 'loading' || capabilitiesStatus === 'idle' || familyAccess.status === 'loading'));

  return (
    <div className="flex min-h-screen w-full min-w-0 bg-[#FAF8F5]">
      {/* Desktop sidebar */}
      <aside className="hidden border-r border-[#E2D5BC] bg-[#FAF8F5] lg:sticky lg:top-0 lg:flex lg:h-screen lg:w-[266px] lg:shrink-0 lg:flex-col">
        <SidebarContent
          pathname={pathname}
          collapsedGroups={collapsedGroups}
          onToggleGroup={toggleGroup}
        />
      </aside>

      {/* Mobile navigation drawer */}
      {drawerOpen && (
        <div
          id="admin-navigation-drawer"
          role="dialog"
          aria-modal="true"
          aria-label="Administration navigation menu"
          className="fixed inset-0 z-50 flex lg:hidden"
        >
          <div
            className="fixed inset-0 bg-[#1F1A17]/40"
            onClick={closeDrawer}
            aria-hidden="true"
          />
          <aside className="relative z-10 flex h-full w-72 max-w-[85vw] flex-col border-r border-[#E2D5BC] bg-[#FAF8F5] shadow-warm-lg">
            <SidebarContent
              pathname={pathname}
              collapsedGroups={collapsedGroups}
              onToggleGroup={toggleGroup}
              onNavigate={() => setDrawerOpen(false)}
              closeButton={
                <button
                  ref={closeButtonRef}
                  type="button"
                  onClick={closeDrawer}
                  aria-label="Close navigation menu"
                  className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#3D352E] hover:bg-[#E9E3DA] hover:text-[#1F1A17] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#A8182D]"
                >
                  <X className="h-5 w-5" strokeWidth={1.65} aria-hidden="true" />
                </button>
              }
            />
          </aside>
        </div>
      )}

      {/* Main content area — consistently left-aligned across every route */}
      <div className="flex min-w-0 flex-1 flex-col">
        <AdminHeader
          onOpenMenu={() => setDrawerOpen(true)}
          menuButtonRef={menuButtonRef}
          menuOpen={drawerOpen}
        />
        {reconnecting && (
          <div
            role="status"
            className="border-b border-[#EDE3CF] bg-[#F8F1E1] px-4 py-2 text-sm text-[#574D44] sm:px-6 lg:px-10"
          >
            Cannot reach the server. Trying again…
          </div>
        )}
        <main
          id="main-content"
          tabIndex={-1}
          className="min-w-0 flex-1 px-4 py-6 sm:px-6 lg:px-10 lg:py-8 focus:outline-none"
        >
          <div className="w-full max-w-7xl min-w-0">
            {blockedForFamily || blockedForFamilyBranches ? (
              checkingAccess ? (
                <p role="status" className="text-sm text-[#574D44]">
                  Checking access…
                </p>
              ) : (
                <div className="max-w-lg space-y-4 rounded-[20px] bg-white p-6 shadow-warm">
                  <p className="text-sm text-[#1F1A17]">
                    This page is not available for your account.
                  </p>
                  <Link
                    href="/"
                    className="inline-flex min-h-[44px] items-center justify-center rounded-full bg-[#A8182D] px-5 py-2 text-sm font-semibold text-white transition-colors hover:bg-[#8A1224] sm:min-h-[40px]"
                  >
                    Go to dashboard
                  </Link>
                </div>
              )
            ) : (
              children
            )}
          </div>
        </main>
      </div>
    </div>
  );
}

export function AdminShell({ children }: { children: React.ReactNode }) {
  return (
    <DashboardCountsProvider>
      <AdminShellInner>{children}</AdminShellInner>
    </DashboardCountsProvider>
  );
}
