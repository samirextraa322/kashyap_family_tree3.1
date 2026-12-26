import React from 'react';
import { cn } from '../../lib/format';

export interface PageHeaderProps {
  title: string;
  description?: string;
  eyebrow?: string;
  actions?: React.ReactNode;
  className?: string;
  titleId?: string;
}

export function PageHeader({
  title,
  description,
  eyebrow,
  actions,
  className,
  titleId,
}: PageHeaderProps) {
  return (
    <div
      className={cn(
        'flex flex-col gap-3 border-b border-slate-200 pb-5 sm:flex-row sm:items-start sm:justify-between',
        className,
      )}
    >
      <div className="min-w-0">
        {eyebrow && (
          <p className="text-xs font-semibold uppercase tracking-wide text-maroon-700">
            {eyebrow}
          </p>
        )}
        <h1
          id={titleId}
          className="break-words text-2xl font-bold tracking-tight text-slate-900 sm:text-3xl"
        >
          {title}
        </h1>
        {description && (
          <p className="mt-1.5 max-w-3xl text-sm text-slate-600">{description}</p>
        )}
      </div>
      {actions && (
        <div className="flex flex-wrap items-center gap-2 sm:shrink-0">{actions}</div>
      )}
    </div>
  );
}
