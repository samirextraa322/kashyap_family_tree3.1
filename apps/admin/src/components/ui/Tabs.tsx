'use client';

import React, { useRef } from 'react';
import { cn } from '../../lib/format';

export interface TabItem<T extends string = string> {
  id: T;
  label: string;
  count?: number | null;
  icon?: React.ComponentType<{ className?: string; strokeWidth?: number | string }>;
  disabled?: boolean;
}

export interface TabsProps<T extends string = string> {
  items: TabItem<T>[];
  value: T;
  onChange: (value: T) => void;
  ariaLabel: string;
  className?: string;
}

export function Tabs<T extends string = string>({
  items,
  value,
  onChange,
  ariaLabel,
  className,
}: TabsProps<T>) {
  const refs = useRef<Array<HTMLButtonElement | null>>([]);

  const handleKeyDown = (event: React.KeyboardEvent, index: number) => {
    const enabledIndices = items
      .map((item, i) => (item.disabled ? -1 : i))
      .filter((i) => i >= 0);
    const pos = enabledIndices.indexOf(index);
    if (pos < 0) return;

    let nextIndex = -1;
    if (event.key === 'ArrowRight') {
      nextIndex = enabledIndices[(pos + 1) % enabledIndices.length];
    } else if (event.key === 'ArrowLeft') {
      nextIndex = enabledIndices[(pos - 1 + enabledIndices.length) % enabledIndices.length];
    } else if (event.key === 'Home') {
      nextIndex = enabledIndices[0];
    } else if (event.key === 'End') {
      nextIndex = enabledIndices[enabledIndices.length - 1];
    }

    if (nextIndex >= 0) {
      event.preventDefault();
      onChange(items[nextIndex].id);
      refs.current[nextIndex]?.focus();
    }
  };

  return (
    <div
      role="tablist"
      aria-label={ariaLabel}
      className={cn(
        'flex w-full gap-2 overflow-x-auto border-b border-[#EDE3CF] pb-px',
        className,
      )}
    >
      {items.map((item, index) => {
        const active = item.id === value;
        const Icon = item.icon;
        return (
          <button
            key={item.id}
            ref={(el) => {
              refs.current[index] = el;
            }}
            type="button"
            role="tab"
            id={`tab-${item.id}`}
            aria-selected={active}
            aria-controls={`panel-${item.id}`}
            tabIndex={active ? 0 : -1}
            disabled={item.disabled}
            onClick={() => onChange(item.id)}
            onKeyDown={(event) => handleKeyDown(event, index)}
            className={cn(
              'inline-flex min-h-[44px] shrink-0 items-center gap-2 whitespace-nowrap border-b-2 px-3.5 py-2.5 text-sm font-semibold transition-colors motion-reduce:transition-none sm:min-h-[40px]',
              'focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[#A8182D]',
              active
                ? 'border-[#C5A25D] text-[#1F1A17]'
                : 'border-transparent text-[#574D44] hover:border-[#E2D5BC] hover:text-[#1F1A17]',
              item.disabled && 'cursor-not-allowed opacity-50',
            )}
          >
            {Icon && <Icon className="h-4 w-4 shrink-0" strokeWidth={1.65} aria-hidden="true" />}
            <span>{item.label}</span>
            {typeof item.count === 'number' && (
              <span
                className={cn(
                  'rounded-full px-2 py-0.5 text-xs font-semibold',
                  active ? 'bg-[#F9ECED] text-[#8A1224]' : 'bg-[#F3F0EB] text-[#574D44]',
                )}
              >
                {item.count}
              </span>
            )}
          </button>
        );
      })}
    </div>
  );
}
