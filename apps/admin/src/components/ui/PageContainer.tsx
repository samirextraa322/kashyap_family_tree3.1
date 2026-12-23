import React from 'react';
import { cn } from '../../lib/format';

export interface PageContainerProps extends React.HTMLAttributes<HTMLDivElement> {
  width?: 'wide' | 'reading';
}

/**
 * Consistent page content container, always left-aligned with the page title.
 * - `wide`: full available width up to 7xl for tables, tree, map, chat, and review workspaces.
 * - `reading`: comfortable reading width (max-w-3xl) for forms, settings, and account pages.
 */
export function PageContainer({
  width = 'wide',
  className,
  ...props
}: PageContainerProps) {
  return (
    <div
      className={cn(
        'w-full min-w-0 space-y-6',
        width === 'reading' ? 'max-w-3xl' : 'max-w-full',
        className,
      )}
      {...props}
    />
  );
}
