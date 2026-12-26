import React from 'react';
import { cn } from '../../lib/format';

export type BadgeVariant = 'neutral' | 'maroon' | 'saffron' | 'success' | 'warning' | 'danger' | 'info';

const variantClasses: Record<BadgeVariant, string> = {
  neutral: 'bg-slate-100 text-slate-700 ring-slate-200',
  maroon: 'bg-maroon-50 text-maroon-800 ring-maroon-200',
  saffron: 'bg-gold-100 text-gold-900 ring-gold-300',
  success: 'bg-green-50 text-green-800 ring-green-200',
  warning: 'bg-amber-50 text-amber-800 ring-amber-200',
  danger: 'bg-red-50 text-red-800 ring-red-200',
  info: 'bg-blue-50 text-blue-800 ring-blue-200',
};

export interface BadgeProps extends React.HTMLAttributes<HTMLSpanElement> {
  variant?: BadgeVariant;
}

export function Badge({ className, variant = 'neutral', ...props }: BadgeProps) {
  return (
    <span
      className={cn(
        'inline-flex max-w-full items-center rounded-full px-2.5 py-0.5 text-xs font-medium ring-1 ring-inset break-words whitespace-normal sm:whitespace-nowrap',
        variantClasses[variant],
        className,
      )}
      {...props}
    />
  );
}
