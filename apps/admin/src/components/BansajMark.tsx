import React from 'react';
import { cn } from '../lib/format';

/**
 * Minimalist Y-branch emblem for Bansaj (matches apps/admin/design-ref/p1-family-home.png).
 */
export function BansajMark({
  className,
  size = 'md',
}: {
  className?: string;
  size?: 'sm' | 'md' | 'lg';
}) {
  const dims =
    size === 'lg'
      ? 'h-12 w-12 rounded-[16px]'
      : size === 'sm'
      ? 'h-8 w-8 rounded-[10px]'
      : 'h-9 w-9 rounded-[12px]';
  const iconDims = size === 'lg' ? 'h-6 w-6' : size === 'sm' ? 'h-4 w-4' : 'h-5 w-5';

  return (
    <span
      aria-hidden="true"
      className={cn(
        'inline-flex shrink-0 items-center justify-center bg-[#F9ECED] text-[#A8182D]',
        dims,
        className,
      )}
    >
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={1.75}
        strokeLinecap="round"
        strokeLinejoin="round"
        className={iconDims}
      >
        <path d="M12 20v-7" />
        <path d="M12 13L7 8" />
        <path d="M12 13l5-5" />
        <circle cx="7" cy="6.5" r="2" fill="#C5A25D" stroke="none" />
        <circle cx="17" cy="6.5" r="2" fill="currentColor" stroke="none" />
      </svg>
    </span>
  );
}
