import React from 'react';
import { cn } from '../../lib/format';

export type BadgeVariant = 'neutral' | 'maroon' | 'saffron' | 'success' | 'warning' | 'danger' | 'info';

const variantClasses: Record<BadgeVariant, string> = {
  neutral: 'bg-[#F3F0EB] text-[#3D352E]',
  maroon: 'bg-[#F9ECED] text-[#8A1224]',
  saffron: 'bg-[#F8F1E1] text-[#6B4F18]',
  success: 'bg-[#E7F0E6] text-[#2B5930]',
  warning: 'bg-[#F8F1E1] text-[#7A5A1E]',
  danger: 'bg-[#F9ECED] text-[#A8182D]',
  info: 'bg-[#EEF2F5] text-[#244056]',
};

export interface BadgeProps extends React.HTMLAttributes<HTMLSpanElement> {
  variant?: BadgeVariant;
}

export function Badge({ className, variant = 'neutral', ...props }: BadgeProps) {
  return (
    <span
      className={cn(
        'inline-flex max-w-full items-center whitespace-normal break-words rounded-full px-3 py-1 text-xs font-semibold sm:whitespace-nowrap',
        variantClasses[variant],
        className,
      )}
      {...props}
    />
  );
}
