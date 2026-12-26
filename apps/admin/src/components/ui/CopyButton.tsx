'use client';

import React, { useState } from 'react';
import { Check, Copy } from 'lucide-react';
import { cn } from '../../lib/format';

export interface CopyButtonProps {
  value: string;
  label?: string;
  showText?: boolean;
  className?: string;
}

export function CopyButton({ value, label = 'Copy ID', showText = false, className }: CopyButtonProps) {
  const [copied, setCopied] = useState(false);

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // Clipboard API may be unavailable in insecure contexts.
    }
  };

  return (
    <button
      type="button"
      onClick={() => void handleCopy()}
      aria-label={copied ? 'Copied' : label}
      title={copied ? 'Copied' : label}
      className={cn(
        'inline-flex min-h-[44px] min-w-[44px] items-center justify-center gap-1 rounded-full border border-[#E2D5BC] bg-white px-3 text-xs font-medium text-[#3D352E] transition-colors hover:bg-[#F3F0EB] hover:text-[#1F1A17] sm:h-7 sm:min-h-0 sm:min-w-0 sm:px-2.5 sm:text-[11px]',
        className,
      )}
    >
      {copied ? (
        <>
          <Check className="h-3 w-3 text-green-700" aria-hidden="true" />
          <span className="text-green-700">Copied</span>
        </>
      ) : (
        <>
          <Copy className="h-3 w-3" aria-hidden="true" />
          <span className={showText ? undefined : 'sr-only'}>{label}</span>
        </>
      )}
    </button>
  );
}

export function IdWithCopy({
  id,
  label = 'ID',
  className,
}: {
  id?: string | null;
  label?: string;
  className?: string;
}) {
  if (!id) return null;
  const buttonLabel = label === 'ID' ? 'Copy ID' : `Copy ${label}`;
  return (
    <span className={cn('inline-flex max-w-full items-center gap-1.5 text-xs text-[#6B5F54]', className)}>
      <CopyButton value={id} label={buttonLabel} showText className="shrink-0" />
    </span>
  );
}
