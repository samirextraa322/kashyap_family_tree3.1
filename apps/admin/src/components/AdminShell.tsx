'use client';

import React, { useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import {
  Activity,
  Bell,
  BookOpen,
  Calendar,
  Copy,
  FileCheck2,
  GitBranch,
  HardDrive,
  HeartHandshake,
  Home,
  Laptop,
  LayoutDashboard,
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
  Users,
  X,
} from 'lucide-react';
import { cn } from '../lib/format';
import { AdminHeader } from './AdminHeader';

interface NavItem {
  label: string;
  href: string;
  icon: React.ComponentType<{ className?: string }>;
}

interface NavGroup {
  label: string;
  items: NavItem[];
}

const NAV_GROUPS: NavGroup[] = [
  {
    label: 'Overview',
    items: [{ label: 'Dashboard', href: '/', icon: LayoutDashboard }],
  },
  {
    label: 'Family records',
    items: [
      { label: 'People', href: '/people', icon: Users },
      { label: 'Tree', href: '/tree', icon: Network },
      { label: 'Claims', href: '/claims', icon: UserCheck },
      { label: 'Change requests', href: '/change-requests', icon: FileCheck2 },
      { label: 'Duplicates', href: '/duplicates', icon: Copy },
      { label: 'Branches', href: '/branches', icon: GitBranch },
      { label: 'Imports', href: '/imports', icon: Upload },
      { label: 'ID lookup', href: '/lookup', icon: Search },
    ],
  },
  {
    label: 'Community',
    items: [
      { label: 'Community', href: '/community', icon: Home },
      { label: 'Messages', href: '/chat', icon: MessageSquare },
      { label: 'Notices', href: '/broadcasts', icon: Megaphone },
      { label: 'Calendar', href: '/calendar', icon: Calendar },
      { label: 'Culture', href: '/cultural', icon: BookOpen },
      { label: 'Household map', href: '/map', icon: MapPin },
      { label: 'Following', href: '/follows', icon: HeartHandshake },
    ],
  },
  {
    label: 'Operations',
    items: [
      { label: 'Audit history', href: '/audit', icon: Activity },
      { label: 'Media operations', href: '/media-operations', icon: HardDrive },
      { label: 'Policies', href: '/policies', icon: FileCheck2 },
      { label: 'Notifications', href: '/notifications', icon: Bell },
    ],
  },
  {
    label: 'Account',
    items: [
      { label: 'Profile', href: '/profile', icon: UserCircle },
      { label: 'Security', href: '/mfa?setup=1', icon: ShieldCheck },
      { label: 'Devices', href: '/devices', icon: Laptop },
      { label: 'Settings', href: '/settings', icon: Settings },
    ],
  },
];

function isLinkActive(pathname: string, href: string): boolean {
  const baseHref = href.split('?')[0];
  if (baseHref === '/') return pathname === '/';
  return pathname === baseHref || pathname.startsWith(`${baseHref}/`);
}

function SidebarContent({
  pathname,
  onNavigate,
  closeButton,
}: {
  pathname: string;
  onNavigate?: () => void;
  closeButton?: React.ReactNode;
}) {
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
        className="flex-1 overflow-y-auto px-3 py-4 space-y-5"
      >
        {NAV_GROUPS.map((group) => (
          <div key={group.label}>
            <p className="mb-1.5 px-3 text-[11px] font-semibold uppercase tracking-wider text-maroon-200/80">
              {group.label}
            </p>
            <ul className="space-y-0.5">
              {group.items.map((item) => {
                const Icon = item.icon;
                const active = isLinkActive(pathname, item.href);
                return (
                  <li key={item.href}>
                    <Link
                      href={item.href}
                      onClick={onNavigate}
                      aria-current={active ? 'page' : undefined}
                      className={cn(
                        'flex items-center gap-3 rounded-lg px-3 py-2 text-sm font-medium transition-colors',
                        'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-gold-300',
                        active
                          ? 'bg-maroon-700 text-white shadow-sm ring-1 ring-inset ring-gold-500/40'
                          : 'text-maroon-100 hover:bg-maroon-800/80 hover:text-white',
                      )}
                    >
                      <Icon
                        className={cn(
                          'h-4 w-4 shrink-0',
                          active ? 'text-gold-300' : 'text-maroon-200',
                        )}
                        aria-hidden="true"
                      />
                      <span className="truncate">{item.label}</span>
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        ))}
      </nav>

      <div className="shrink-0 border-t border-maroon-800 px-4 py-3 text-xs text-maroon-200/80">
        <p className="font-semibold text-maroon-100">Jyphra Technology</p>
        <p>Release 1.0 (Baseline v1.1)</p>
      </div>
    </div>
  );
}

export function AdminShell({ children }: { children: React.ReactNode }) {
  const pathname = usePathname() || '/';
  const [drawerOpen, setDrawerOpen] = useState(false);
  const menuButtonRef = useRef<HTMLButtonElement>(null);
  const closeButtonRef = useRef<HTMLButtonElement>(null);
  const previousPathname = useRef(pathname);

  useEffect(() => {
    if (previousPathname.current !== pathname) {
      previousPathname.current = pathname;
      setDrawerOpen(false);
    }
  }, [pathname]);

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

  if (pathname === '/login') {
    return (
      <main id="main-content" tabIndex={-1} className="min-h-screen bg-slate-50">
        {children}
      </main>
    );
  }

  return (
    <div className="flex min-h-screen w-full min-w-0 bg-slate-50">
      {/* Desktop sidebar */}
      <aside className="hidden lg:sticky lg:top-0 lg:flex lg:h-screen lg:w-64 lg:shrink-0 lg:flex-col bg-maroon-900 text-white">
        <SidebarContent pathname={pathname} />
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
              onNavigate={() => setDrawerOpen(false)}
              closeButton={
                <button
                  ref={closeButtonRef}
                  type="button"
                  onClick={closeDrawer}
                  aria-label="Close navigation menu"
                  className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-lg text-maroon-100 hover:bg-maroon-800 hover:text-white focus-visible:outline focus-visible:outline-2 focus-visible:outline-gold-300"
                >
                  <X className="h-5 w-5" aria-hidden="true" />
                </button>
              }
            />
          </aside>
        </div>
      )}

      {/* Main content area */}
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
          <div className="mx-auto w-full max-w-7xl min-w-0">{children}</div>
        </main>
      </div>
    </div>
  );
}
