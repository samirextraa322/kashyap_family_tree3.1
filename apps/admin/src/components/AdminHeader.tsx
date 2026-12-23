'use client';

import React from 'react';
import Link from 'next/link';
import { LogOut, Menu } from 'lucide-react';
import { useAuth } from '../context/auth-context';
import { formatEnumLabel } from '../lib/format';
import { Badge } from './ui/Badge';
import { Button } from './ui/Button';

export interface AdminHeaderProps {
  onOpenMenu?: () => void;
  menuButtonRef?: React.RefObject<HTMLButtonElement>;
  menuOpen?: boolean;
}

export function AdminHeader({ onOpenMenu, menuButtonRef, menuOpen }: AdminHeaderProps) {
  const { user, logout } = useAuth();

  const roleLabel = user?.roles?.includes('SUPER_ADMIN' as never)
    ? formatEnumLabel('SUPER_ADMIN')
    : user?.roles?.includes('CENTRAL_ADMIN' as never)
    ? formatEnumLabel('CENTRAL_ADMIN')
    : user?.roles?.includes('BRANCH_ADMIN' as never)
    ? formatEnumLabel('BRANCH_ADMIN')
    : user?.roles?.[0]
    ? formatEnumLabel(String(user.roles[0]))
    : 'Member';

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
            className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-lg border border-slate-200 text-slate-700 hover:bg-slate-100 lg:hidden"
          >
            <Menu className="h-5 w-5" aria-hidden="true" />
          </button>
        )}
        <p className="truncate text-sm font-medium text-slate-600">
          Central Administration Console
        </p>
      </div>

      <div className="flex shrink-0 items-center gap-3">
        {user ? (
          <>
            <div className="hidden text-right sm:block">
              <div className="flex items-center justify-end gap-2">
                <span className="text-xs font-semibold text-slate-800">{roleLabel}</span>
                <Badge variant="success">Active</Badge>
              </div>
              <p className="mt-0.5 font-mono text-xs text-slate-500">{user.phoneNumber}</p>
            </div>

            <Button
              variant="outline"
              size="sm"
              onClick={() => void logout()}
            >
              <LogOut className="h-3.5 w-3.5" aria-hidden="true" />
              <span>Logout</span>
            </Button>
          </>
        ) : (
          <Link
            href="/login"
            className="inline-flex items-center justify-center rounded-lg bg-maroon-700 px-3.5 py-1.5 text-xs font-semibold text-white hover:bg-maroon-800 transition-colors"
          >
            Sign in
          </Link>
        )}
      </div>
    </header>
  );
}
