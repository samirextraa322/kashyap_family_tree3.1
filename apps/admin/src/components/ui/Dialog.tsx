'use client';

import React, { useEffect, useId, useRef, useState } from 'react';
import { AlertTriangle, X } from 'lucide-react';
import { cn } from '../../lib/format';
import { Button } from './Button';

const FOCUSABLE_SELECTOR = [
  'a[href]',
  'button:not([disabled])',
  'input:not([disabled]):not([type="hidden"])',
  'select:not([disabled])',
  'textarea:not([disabled])',
  '[tabindex]:not([tabindex="-1"])',
].join(',');

function getFocusableElements(container: HTMLElement): HTMLElement[] {
  return Array.from(container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR)).filter(
    (el) => !el.hasAttribute('disabled') && el.getAttribute('aria-hidden') !== 'true' && el.offsetParent !== null,
  );
}

export interface DialogProps {
  open: boolean;
  onClose: () => void;
  title: string;
  description?: string;
  children: React.ReactNode;
  footer?: React.ReactNode;
  variant?: 'dialog' | 'drawer';
  size?: 'sm' | 'md' | 'lg' | 'xl';
  isDirty?: boolean;
  discardTitle?: string;
  discardMessage?: string;
  initialFocusRef?: React.RefObject<HTMLElement | null>;
  closeLabel?: string;
  className?: string;
  bodyClassName?: string;
  testId?: string;
}

const dialogSizeClasses: Record<NonNullable<DialogProps['size']>, string> = {
  sm: 'max-w-md',
  md: 'max-w-lg',
  lg: 'max-w-2xl',
  xl: 'max-w-4xl',
};

const drawerSizeClasses: Record<NonNullable<DialogProps['size']>, string> = {
  sm: 'max-w-md',
  md: 'max-w-xl',
  lg: 'max-w-2xl',
  xl: 'max-w-4xl',
};

export function Dialog({
  open,
  onClose,
  title,
  description,
  children,
  footer,
  variant = 'drawer',
  size = 'lg',
  isDirty = false,
  discardTitle = 'Discard unsaved changes?',
  discardMessage = 'You have unsaved text in this form. If you close now, your entries will be lost.',
  initialFocusRef,
  closeLabel = 'Close panel',
  className,
  bodyClassName,
  testId,
}: DialogProps) {
  const titleId = useId();
  const descriptionId = useId();
  const panelRef = useRef<HTMLDivElement>(null);
  const triggerRef = useRef<HTMLElement | null>(null);
  const keepEditingRef = useRef<HTMLButtonElement>(null);
  const [confirmingDiscard, setConfirmingDiscard] = useState(false);

  useEffect(() => {
    if (!open) {
      setConfirmingDiscard(false);
    }
  }, [open]);

  const requestClose = () => {
    if (isDirty) {
      setConfirmingDiscard(true);
      requestAnimationFrame(() => keepEditingRef.current?.focus());
      return;
    }
    onClose();
  };

  // Callers pass a new onClose on every render. The focus effect below must run only when the panel
  // opens or closes: running it on each keystroke would move the cursor out of the field being typed in.
  const latest = useRef({ onClose, isDirty, confirmingDiscard });
  latest.current = { onClose, isDirty, confirmingDiscard };

  useEffect(() => {
    if (!open) return;

    triggerRef.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';

    const focusTimer = requestAnimationFrame(() => {
      if (initialFocusRef?.current) {
        initialFocusRef.current.focus();
        return;
      }
      const panel = panelRef.current;
      if (!panel) return;
      const focusables = getFocusableElements(panel);
      if (focusables.length > 0) {
        focusables[0].focus();
      } else {
        panel.focus();
      }
    });

    const handleKeyDown = (event: KeyboardEvent) => {
      // When one dialog opens over another, only the one on top answers the keyboard.
      const open = document.querySelectorAll('[role="dialog"]');
      if (panelRef.current && open[open.length - 1] !== panelRef.current) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        if (latest.current.confirmingDiscard) {
          setConfirmingDiscard(false);
          return;
        }
        if (latest.current.isDirty) {
          setConfirmingDiscard(true);
          requestAnimationFrame(() => keepEditingRef.current?.focus());
          return;
        }
        latest.current.onClose();
        return;
      }

      if (event.key === 'Tab') {
        const panel = panelRef.current;
        if (!panel) return;
        const focusables = getFocusableElements(panel);
        if (focusables.length === 0) {
          event.preventDefault();
          panel.focus();
          return;
        }
        const first = focusables[0];
        const last = focusables[focusables.length - 1];
        const active = document.activeElement as HTMLElement | null;
        if (event.shiftKey) {
          if (!active || active === first || !panel.contains(active)) {
            event.preventDefault();
            last.focus();
          }
        } else if (!active || active === last || !panel.contains(active)) {
          event.preventDefault();
          first.focus();
        }
      }
    };

    window.addEventListener('keydown', handleKeyDown, true);
    return () => {
      cancelAnimationFrame(focusTimer);
      document.body.style.overflow = previousOverflow;
      window.removeEventListener('keydown', handleKeyDown, true);
      const trigger = triggerRef.current;
      if (trigger && document.contains(trigger)) {
        requestAnimationFrame(() => trigger.focus());
      }
    };
  }, [open, initialFocusRef]);

  if (!open) return null;

  const isDrawer = variant === 'drawer';

  return (
    <div
      className={cn(
        'fixed inset-0 z-50 flex',
        isDrawer ? 'justify-end' : 'items-center justify-center p-4',
      )}
      role="presentation"
    >
      <div
        className="fixed inset-0 bg-[#1F1A17]/40 backdrop-blur-[1px] transition-opacity motion-reduce:transition-none"
        aria-hidden="true"
        onClick={requestClose}
      />

      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        aria-describedby={description ? descriptionId : undefined}
        tabIndex={-1}
        data-testid={testId}
        className={cn(
          'relative z-10 flex w-full flex-col bg-white shadow-warm-lg focus:outline-none',
          isDrawer
            ? cn('h-full max-w-full border-l border-[#EDE3CF]', drawerSizeClasses[size])
            : cn('max-h-[90vh] max-h-[90dvh] rounded-[24px]', dialogSizeClasses[size]),
          className,
        )}
      >
        <div className="flex shrink-0 items-start justify-between gap-3 border-b border-[#EDE3CF] px-5 py-4 sm:gap-4 sm:px-6">
          <div className="min-w-0">
            <h2 id={titleId} className="break-words text-lg font-bold text-[#1F1A17]">
              {title}
            </h2>
            {description && (
              <p id={descriptionId} className="mt-1 break-words text-sm text-[#574D44]">
                {description}
              </p>
            )}
          </div>
          <button
            type="button"
            onClick={requestClose}
            aria-label={closeLabel}
            className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-[#F3F0EB] text-[#3D352E] hover:bg-[#E9E3DA] hover:text-[#1F1A17] sm:h-9 sm:w-9"
          >
            <X className="h-5 w-5" strokeWidth={1.65} aria-hidden="true" />
          </button>
        </div>

        {confirmingDiscard && (
          <div
            role="alertdialog"
            aria-label={discardTitle}
            className="shrink-0 border-b border-[#E6D7B7] bg-[#F8F1E1] px-5 py-3.5 sm:px-6"
          >
            <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
              <div className="flex items-start gap-2.5 text-sm text-[#432F0D]">
                <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-[#7A5A1E]" strokeWidth={1.65} aria-hidden="true" />
                <div>
                  <p className="font-semibold">{discardTitle}</p>
                  <p className="text-xs text-[#543C12]">{discardMessage}</p>
                </div>
              </div>
              <div className="flex shrink-0 flex-wrap items-center gap-2">
                <Button
                  ref={keepEditingRef}
                  variant="outline"
                  size="sm"
                  onClick={() => setConfirmingDiscard(false)}
                >
                  Keep editing
                </Button>
                <Button
                  variant="danger"
                  size="sm"
                  onClick={() => {
                    setConfirmingDiscard(false);
                    onClose();
                  }}
                >
                  Discard changes
                </Button>
              </div>
            </div>
          </div>
        )}

        <div className={cn('min-h-0 flex-1 overflow-y-auto px-4 py-4 sm:px-6 sm:py-5', bodyClassName)}>
          {children}
        </div>

        {footer && (
          <div className="flex shrink-0 flex-wrap items-center justify-end gap-2.5 border-t border-[#EDE3CF] bg-[#FAF8F5] px-5 py-3.5 sm:px-6">
            {footer}
          </div>
        )}
      </div>
    </div>
  );
}
