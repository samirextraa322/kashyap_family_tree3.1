import React from 'react';
import { AlertCircle, CheckCircle2, Info, AlertTriangle } from 'lucide-react';
import { cn } from '../../lib/format';

export type AlertVariant = 'info' | 'success' | 'warning' | 'error';

const styles: Record<AlertVariant, { container: string; iconColor: string; icon: React.ComponentType<{ className?: string; strokeWidth?: number | string }> }> = {
  info: {
    container: 'bg-[#F3F0EB] text-[#3D352E]',
    iconColor: 'text-[#8A6826]',
    icon: Info,
  },
  success: {
    container: 'bg-[#E7F0E6] text-[#1D3D21]',
    iconColor: 'text-[#2B5930]',
    icon: CheckCircle2,
  },
  warning: {
    container: 'bg-[#F8F1E1] text-[#543C12]',
    iconColor: 'text-[#7A5A1E]',
    icon: AlertTriangle,
  },
  error: {
    container: 'bg-[#F9ECED] text-[#6E0E1D]',
    iconColor: 'text-[#A8182D]',
    icon: AlertCircle,
  },
};

export interface AlertProps extends React.HTMLAttributes<HTMLDivElement> {
  variant?: AlertVariant;
  title?: string;
}

export function Alert({
  className,
  variant = 'info',
  title,
  role,
  children,
  ...props
}: AlertProps) {
  const { container, iconColor, icon: Icon } = styles[variant];
  const resolvedRole =
    role ?? (variant === 'error' ? 'alert' : variant === 'success' ? 'status' : undefined);
  return (
    <div
      role={resolvedRole}
      className={cn(
        'flex items-start gap-3 rounded-[16px] px-5 py-4 text-sm leading-relaxed',
        container,
        className,
      )}
      {...props}
    >
      <Icon className={cn('mt-0.5 h-4 w-4 shrink-0', iconColor)} strokeWidth={1.75} aria-hidden="true" />
      <div className="min-w-0 flex-1 space-y-1">
        {title && <p className="font-semibold text-current">{title}</p>}
        <div>{children}</div>
      </div>
    </div>
  );
}
