'use client';

import React, { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import {
  Activity,
  Bell,
  BookOpen,
  Calendar,
  ChevronDown,
  Copy,
  FileCheck2,
  GitBranch,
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
import { useAuth } from '../context/auth-context';
import { isEditorOnly, mayOpen } from '../lib/nav-roles';
import {
  DashboardCountsProvider,
  useDashboardCounts,
  type DashboardPendingCounts,
} from './DashboardCountsContext';

export interface NavItem {
  label: string;
  href: string;
  icon: React.ComponentType<{ className?: string }>;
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
  return pathname === baseHref || pathname.startsWith(`${baseHref}/`);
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
  const { user } = useAuth();
  const roles = user?.roles ?? [];
  const rolesKey = roles.join(',');
  const groups = NAV_GROUPS.map((group) => ({ ...group, items: group.items.filter((item) => mayOpen(item.href, roles)) }))
    .filter((group) => group.items.length > 0);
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
    <div className="flex h-full flex-col">
      <div className="flex shrink-0 items-center justify-between gap-3 border-b border-maroon-800 px-4 py-4">
        <div className="flex min-w-0 items-center gap-3">
          <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-gold-500 text-sm font-bold text-slate-950">
            NB
          </div>
          <div className="min-w-0">
            <p className="truncate text-sm font-bold leading-tight text-white">
              Nepali Bansawali
            </p>
            <p className="truncate text-xs text-maroon-200">Admin Portal</p>
          </div>
        </div>
        {closeButton}
      </div>

      <nav
        aria-label="Administration navigation"
        className="flex-1 space-y-4 overflow-y-auto px-3 py-4"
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
                <p className="mb-1.5 px-3 text-[11px] font-semibold uppercase tracking-wider text-maroon-200/80">
                  {group.label}
                </p>
              ) : (
                <button
                  type="button"
                  onClick={() => onToggleGroup(group.id)}
                  aria-expanded={!isCollapsed}
                  aria-controls={`nav-group-${group.id}`}
                  className="mb-1 flex min-h-[44px] w-full items-center justify-between rounded-md px-3 py-1.5 text-left text-[11px] font-semibold uppercase tracking-wider text-maroon-200/90 transition-colors hover:bg-maroon-800/60 hover:text-white focus-visible:outline focus-visible:outline-2 focus-visible:outline-gold-300 lg:min-h-[36px]"
                >
                  <span className="flex min-w-0 items-center gap-2">
                    <span className="truncate">{group.label}</span>
                    {isCollapsed && groupPendingTotal > 0 && (
                      <span
                        aria-label={`${groupPendingTotal} pending`}
                        className="rounded-full bg-gold-500 px-1.5 py-0.5 text-[10px] font-bold leading-none text-slate-950"
                      >
                        {groupPendingTotal}
                      </span>
                    )}
                  </span>
                  <ChevronDown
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
                            'flex min-h-[44px] items-center justify-between gap-2 rounded-lg px-3 py-2 text-sm font-medium transition-colors motion-reduce:transition-none lg:min-h-[38px]',
                            'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-gold-300',
                            active
                              ? 'bg-maroon-700 text-white shadow-sm ring-1 ring-inset ring-gold-500/40'
                              : 'text-maroon-100 hover:bg-maroon-800/80 hover:text-white',
                          )}
                        >
                          <span className="flex min-w-0 items-center gap-3">
                            <Icon
                              className={cn(
                                'h-4 w-4 shrink-0',
                                active ? 'text-gold-300' : 'text-maroon-200',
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
                                  ? 'bg-gold-300 text-slate-950'
                                  : 'bg-gold-500/20 text-gold-100 ring-1 ring-inset ring-gold-300/40',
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

      <div className="shrink-0 border-t border-maroon-800 px-4 py-3 text-xs text-maroon-200/80">
        <p className="font-semibold text-maroon-100">Jyphra Technology</p>
        <p>Family administration</p>
      </div>
    </div>
  );
}

function AdminShellInner({ children }: { children: React.ReactNode }) {
  const pathname = usePathname() || '/';
  const router = useRouter();
  const { user, accessToken, isLoading } = useAuth();
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [collapsedGroups, setCollapsedGroups] = useState<Record<string, boolean>>({});
  const menuButtonRef = useRef<HTMLButtonElement>(null);
  const closeButtonRef = useRef<HTMLButtonElement>(null);
  const previousPathname = useRef(pathname);
  const publicPages = ['/login', '/delete-account', '/privacy', '/rules'];
  const isPublicPage = publicPages.includes(pathname);
  const isAuthPage = isPublicPage || pathname === '/mfa';
  const needsSignIn = !isAuthPage && !isLoading && (!user || !accessToken);

  useEffect(() => {
    if (!needsSignIn) return;
    const target = `${pathname}${typeof window !== 'undefined' ? window.location.search : ''}`;
    const next = target && target !== '/' ? `?next=${encodeURIComponent(target)}` : '';
    router.replace(`/login${next}`);
  }, [needsSignIn, pathname, router]);

  // The dashboard has nothing for somebody who only writes stories.
  const toStories = pathname === '/' && !!user && isEditorOnly(user.roles);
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
      <main id="main-content" tabIndex={-1} className="min-h-screen bg-slate-50">
        {children}
      </main>
    );
  }

  if (needsSignIn || toStories) {
    return (
      <main id="main-content" tabIndex={-1} className="flex min-h-screen items-center justify-center bg-slate-50 px-4">
        <p className="text-sm text-slate-600">{toStories ? 'Opening culture stories...' : 'Opening sign in...'}</p>
      </main>
    );
  }

  return (
    <div className="flex min-h-screen w-full min-w-0 bg-slate-50">
      {/* Desktop sidebar */}
      <aside className="hidden bg-maroon-900 text-white lg:sticky lg:top-0 lg:flex lg:h-screen lg:w-64 lg:shrink-0 lg:flex-col">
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
            className="fixed inset-0 bg-slate-900/60"
            onClick={closeDrawer}
            aria-hidden="true"
          />
          <aside className="relative z-10 flex h-full w-72 max-w-[85vw] flex-col bg-maroon-900 text-white shadow-xl">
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
                  className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-lg text-maroon-100 hover:bg-maroon-800 hover:text-white focus-visible:outline focus-visible:outline-2 focus-visible:outline-gold-300"
                >
                  <X className="h-5 w-5" aria-hidden="true" />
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
        <main
          id="main-content"
          tabIndex={-1}
          className="min-w-0 flex-1 px-4 py-6 sm:px-6 lg:px-8 focus:outline-none"
        >
          <div className="w-full max-w-7xl min-w-0">{children}</div>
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
