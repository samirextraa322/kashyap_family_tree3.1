'use client';

import React from 'react';
import { ChevronRight } from 'lucide-react';
import { cn } from '../../lib/format';
import { Skeleton } from '../ui';
import type { ActionResponse } from './types';

export const DAY_MS = 86_400_000;
export const UNDO_WINDOW_DAYS = 7;

export function asArray<T>(value: T[] | null | undefined): T[] {
  return Array.isArray(value) ? value : [];
}

export function cleanText(value: string | null | undefined): string {
  return typeof value === 'string' ? value.trim() : '';
}

export function displayName(value: string | null | undefined, fallback = 'Name not recorded'): string {
  const cleaned = cleanText(value);
  return cleaned || fallback;
}

export function safeCount(value: number | null | undefined): number | null {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) return null;
  return Math.floor(value);
}

export function formatPeopleCount(count: number | null | undefined): string {
  const n = safeCount(count);
  if (n === null) return 'Count unavailable';
  return n === 1 ? '1 person' : `${n} people`;
}

export function formatAdminCount(count: number | null | undefined): string {
  const n = safeCount(count);
  if (n === null) return 'Admins unavailable';
  return n === 1 ? '1 admin' : `${n} admins`;
}

export function formatDayCount(days: number): string {
  const safe = Math.max(0, Math.floor(days));
  return safe === 1 ? '1 day' : `${safe} days`;
}

export function parseTimestamp(value: string | Date | null | undefined): number | null {
  if (value === null || value === undefined || value === '') return null;
  const ms = value instanceof Date ? value.getTime() : Date.parse(value);
  return Number.isFinite(ms) ? ms : null;
}

export function getErrorMessage(error: unknown, fallback: string): string {
  if (error instanceof Error && cleanText(error.message)) {
    return error.message.trim();
  }
  if (typeof error === 'string' && cleanText(error)) {
    return error.trim();
  }
  return fallback;
}

export function isActionFailure(result: ActionResponse): result is { ok: false; error?: string } {
  return Boolean(result && typeof result === 'object' && 'ok' in result && result.ok === false);
}

export function getActionSuccessMessage(result: ActionResponse, fallback: string): string {
  if (result && typeof result === 'object' && 'ok' in result && result.ok === true) {
    const msg = cleanText(result.message);
    if (msg) return msg;
  }
  return fallback;
}

export function formatBreakdownSentence(
  lines: Array<{ name: string; totalCount: number }>,
): string {
  const parts = lines
    .filter((line) => safeCount(line.totalCount) !== null)
    .map((line) => `${safeCount(line.totalCount)} from ${displayName(line.name, 'this line')}`);
  if (parts.length === 0) return 'No records are deleted or copied.';
  if (parts.length === 1) return `${parts[0]}. No records are deleted or copied.`;
  if (parts.length === 2) return `${parts[0]} and ${parts[1]}. No records are deleted or copied.`;
  return `${parts.slice(0, -1).join(', ')}, and ${parts[parts.length - 1]}. No records are deleted or copied.`;
}

export function FamilyBreadcrumb({
  familyName,
  items,
  className,
}: {
  familyName?: string | null;
  items: string[];
  className?: string;
}) {
  const all = [cleanText(familyName), ...items.map((item) => cleanText(item))].filter(Boolean);
  if (all.length === 0) return null;
  return (
    <nav aria-label="Breadcrumb" className={cn('text-xs text-[#6B5F54]', className)}>
      <ol className="flex flex-wrap items-center gap-1">
        {all.map((item, idx) => {
          const last = idx === all.length - 1;
          return (
            <li key={`${item}-${idx}`} className="inline-flex min-w-0 items-center gap-1">
              {idx > 0 && (
                <ChevronRight
                  className="h-3.5 w-3.5 shrink-0 text-[#C5A25D]"
                  strokeWidth={1.65}
                  aria-hidden="true"
                />
              )}
              <span
                className={cn(
                  'break-words',
                  last ? 'font-semibold text-[#1F1A17]' : 'text-[#6B5F54]',
                )}
              >
                {item}
              </span>
            </li>
          );
        })}
      </ol>
    </nav>
  );
}

export function LoadingBlock({
  label,
  className,
  children,
}: {
  label: string;
  className?: string;
  children?: React.ReactNode;
}) {
  return (
    <div
      role="status"
      aria-live="polite"
      className={cn('space-y-4 rounded-[24px] bg-[#F3F0EB] p-5 sm:p-6', className)}
    >
      <p className="text-sm text-[#574D44]">{label}</p>
      {children ?? (
        <div className="space-y-3">
          <Skeleton className="h-24 w-full rounded-[20px] bg-white/80" />
          <Skeleton className="h-40 w-full rounded-[20px] bg-white/80" />
        </div>
      )}
    </div>
  );
}
