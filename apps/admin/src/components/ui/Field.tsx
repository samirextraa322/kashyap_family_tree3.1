import React from 'react';
import { cn } from '../../lib/format';

export interface FieldProps {
  label: string;
  htmlFor: string;
  hint?: string;
  error?: string;
  required?: boolean;
  className?: string;
  children: React.ReactNode;
}

export function Field({
  label,
  htmlFor,
  hint,
  error,
  required,
  className,
  children,
}: FieldProps) {
  return (
    <div className={cn('space-y-1.5', className)}>
      <div className="flex gap-1 text-sm font-medium text-[#3D352E]">
        <label htmlFor={htmlFor}>{label}</label>
        {/* Outside the label, so the field's name stays the plain label text. */}
        {required && (
          <span className="text-[#A8182D]" aria-hidden="true">
            *
          </span>
        )}
      </div>
      {children}
      {hint && !error && <p className="text-xs text-[#6B5F54]">{hint}</p>}
      {error && (
        <p role="alert" className="text-xs font-medium text-[#A8182D]">
          {error}
        </p>
      )}
    </div>
  );
}

const inputBase =
  'block w-full min-h-[44px] sm:min-h-[40px] rounded-[14px] border border-[#E2D5BC] bg-white px-3.5 py-2 text-base sm:text-sm text-[#1F1A17] placeholder:text-[#73665A] ' +
  'focus:border-[#A8182D] focus:outline-none focus:ring-2 focus:ring-[#A8182D]/15 ' +
  'disabled:bg-[#F3F0EB] disabled:text-[#6B5F54] disabled:cursor-not-allowed';

export const Input = React.forwardRef<HTMLInputElement, React.InputHTMLAttributes<HTMLInputElement>>(
  ({ className, ...props }, ref) => (
    <input ref={ref} className={cn(inputBase, className)} {...props} />
  ),
);
Input.displayName = 'Input';

export const Textarea = React.forwardRef<
  HTMLTextAreaElement,
  React.TextareaHTMLAttributes<HTMLTextAreaElement>
>(({ className, ...props }, ref) => (
  <textarea ref={ref} className={cn(inputBase, 'min-h-[88px]', className)} {...props} />
));
Textarea.displayName = 'Textarea';

export const Select = React.forwardRef<
  HTMLSelectElement,
  React.SelectHTMLAttributes<HTMLSelectElement>
>(({ className, ...props }, ref) => (
  <select ref={ref} className={cn(inputBase, className)} {...props} />
));
Select.displayName = 'Select';
