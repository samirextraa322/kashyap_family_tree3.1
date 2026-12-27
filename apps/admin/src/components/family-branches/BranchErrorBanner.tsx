'use client';

import React from 'react';
import { AlertCircle, RefreshCw, WifiOff } from 'lucide-react';
import { Button } from '../ui';

export function BranchErrorBanner({
  title,
  message,
  lostAnswer = false,
  onRetry,
  retryLabel = 'Try again',
  onRefresh,
}: {
  title?: string;
  message: string;
  lostAnswer?: boolean;
  onRetry?: () => void;
  retryLabel?: string;
  onRefresh?: () => void;
}) {
  const Icon = lostAnswer ? WifiOff : AlertCircle;
  return (
    <div
      role="alert"
      className="flex flex-col gap-3 rounded-[16px] bg-[#F9ECED] p-4 text-[#6E0E1D] sm:flex-row sm:items-start sm:justify-between sm:p-5"
    >
      <div className="flex items-start gap-3">
        <span
          aria-hidden="true"
          className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#A8182D]"
        >
          <Icon className="h-4 w-4" strokeWidth={1.75} />
        </span>
        <div className="min-w-0 space-y-1">
          {title && <p className="text-sm font-semibold text-[#1F1A17]">{title}</p>}
          <p className="break-words text-sm leading-relaxed text-[#6E0E1D]">{message}</p>
        </div>
      </div>
      {(onRetry || onRefresh) && (
        <div className="flex shrink-0 flex-wrap gap-2">
          {onRefresh && (
            <Button variant="outline" size="sm" onClick={onRefresh}>
              <RefreshCw className="h-3.5 w-3.5" strokeWidth={1.75} aria-hidden="true" />
              <span>Refresh to check</span>
            </Button>
          )}
          {onRetry && !lostAnswer && (
            <Button variant="outline" size="sm" onClick={onRetry}>
              {retryLabel}
            </Button>
          )}
        </div>
      )}
    </div>
  );
}
