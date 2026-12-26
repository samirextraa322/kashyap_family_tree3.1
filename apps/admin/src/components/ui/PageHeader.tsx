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
        'flex flex-col gap-4 border-b border-[#EDE3CF] pb-5 sm:flex-row sm:items-end sm:justify-between',
        className,
      )}
    >
      <div className="min-w-0">
        {eyebrow && (
          <p className="mb-1 text-xs font-semibold uppercase tracking-[0.08em] text-[#7A5A1E]">
            {eyebrow}
          </p>
        )}
        <h1
          id={titleId}
          className="break-words text-[26px] font-bold leading-tight tracking-tight text-[#1F1A17] sm:text-[28px]"
        >
          {title}
        </h1>
        {description && (
          <p className="mt-1.5 max-w-3xl text-[15px] leading-relaxed text-[#574D44]">{description}</p>
        )}
      </div>
      {actions && (
        <div className="flex flex-wrap items-center gap-2.5 sm:shrink-0">{actions}</div>
      )}
    </div>
  );
}
