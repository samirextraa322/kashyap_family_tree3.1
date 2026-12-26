import React from 'react';
import { cn } from '../../lib/format';

export function Skeleton({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
  return (
    <div
      aria-hidden="true"
      className={cn('animate-pulse rounded-[16px] bg-[#EDE8DF]', className)}
      {...props}
    />
  );
}
