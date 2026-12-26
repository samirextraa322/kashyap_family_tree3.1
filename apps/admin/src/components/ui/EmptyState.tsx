import React from 'react';
import { cn } from '../../lib/format';

export interface EmptyStateProps {
  title: string;
  description?: string;
  icon?: React.ComponentType<{ className?: string; strokeWidth?: number | string }>;
  action?: React.ReactNode;
  className?: string;
}

export function EmptyState({
  title,
  description,
  icon: Icon,
  action,
  className,
}: EmptyStateProps) {
  return (
    <div
      className={cn(
        'flex flex-col items-center justify-center rounded-[20px] bg-[#F3F0EB] px-6 py-12 text-center',
        className,
      )}
    >
      {Icon && (
        <div className="mb-3.5 flex h-11 w-11 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm">
          <Icon className="h-5 w-5" strokeWidth={1.65} aria-hidden="true" />
        </div>
      )}
      <p className="text-base font-semibold text-[#1F1A17]">{title}</p>
      {description && (
        <p className="mt-1.5 max-w-md text-sm leading-relaxed text-[#574D44]">{description}</p>
      )}
      {action && <div className="mt-5">{action}</div>}
    </div>
  );
}
