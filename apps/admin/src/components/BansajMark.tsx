import Image from 'next/image';
import React from 'react';
import { cn } from '../lib/format';
import logo from './bansaj-logo.png';

/** The app's own logo (apps/mobile/assets/heritage/app_icon.png), so the portal and the phone show the same one. */
export function BansajMark({
  className,
  size = 'md',
}: {
  className?: string;
  size?: 'sm' | 'md' | 'lg';
}) {
  const dims =
    size === 'lg'
      ? 'h-14 w-14 rounded-[16px]'
      : size === 'sm'
      ? 'h-8 w-8 rounded-[9px]'
      : 'h-10 w-10 rounded-[11px]';

  return (
    <Image
      src={logo}
      alt=""
      aria-hidden="true"
      unoptimized
      priority
      className={cn('inline-block shrink-0 object-cover', dims, className)}
    />
  );
}
