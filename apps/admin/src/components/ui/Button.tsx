import React from 'react';
import { cn } from '../../lib/format';

export type ButtonVariant = 'primary' | 'secondary' | 'outline' | 'ghost' | 'danger';
export type ButtonSize = 'sm' | 'md' | 'lg';

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: ButtonVariant;
  size?: ButtonSize;
}

const variantClasses: Record<ButtonVariant, string> = {
  primary: 'bg-[#A8182D] text-white hover:bg-[#8A1224] border border-transparent shadow-warm',
  secondary: 'bg-[#F3F0EB] text-[#1F1A17] hover:bg-[#E9E3DA] border border-transparent',
  outline: 'bg-white text-[#3D352E] hover:bg-[#F3F0EB] border border-[#E2D5BC]',
  ghost: 'bg-transparent text-[#3D352E] hover:bg-[#F3F0EB] border border-transparent',
  danger: 'bg-[#A8182D] text-white hover:bg-[#8A1224] border border-transparent shadow-warm',
};

const sizeClasses: Record<ButtonSize, string> = {
  sm: 'min-h-[44px] sm:min-h-[34px] px-4 py-1.5 text-xs gap-1.5',
  md: 'min-h-[44px] sm:min-h-[40px] px-5 py-2 text-sm gap-2',
  lg: 'min-h-[48px] px-6 py-2.5 text-sm gap-2',
};

export const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant = 'outline', size = 'md', type = 'button', ...props }, ref) => (
    <button
      ref={ref}
      type={type}
      className={cn(
        'inline-flex items-center justify-center rounded-full font-semibold transition-colors motion-reduce:transition-none',
        'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#A8182D]',
        'disabled:cursor-not-allowed disabled:opacity-50',
        variantClasses[variant],
        sizeClasses[size],
        className,
      )}
      {...props}
    />
  ),
);
Button.displayName = 'Button';
