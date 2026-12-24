'use client';

import React, { createContext, useCallback, useContext, useRef, useState } from 'react';
import { Button, Dialog, Field, Select, Textarea } from './ui';

export interface AskOptions {
  title: string;
  message?: string;
  confirmLabel: string;
  danger?: boolean;
  /** Ask for a written reason as well; `minLength` 0 makes it optional. */
  reason?: { label: string; minLength?: number };
  /** Ask to pick one instead; resolves to the chosen value. The first is pre-selected. */
  choice?: { label: string; options: Array<[value: string, label: string]> };
}

/** Resolves to the written reason ('' when none was asked for), or null when the person backs out. */
type Ask = (options: AskOptions) => Promise<string | null>;

const AskContext = createContext<Ask | null>(null);

export function useAsk(): Ask {
  const ask = useContext(AskContext);
  if (!ask) throw new Error('useAsk must be used within ConfirmProvider');
  return ask;
}

export function ConfirmProvider({ children }: { children: React.ReactNode }) {
  const [options, setOptions] = useState<AskOptions | null>(null);
  const [text, setText] = useState('');
  const resolver = useRef<((value: string | null) => void) | null>(null);

  const ask = useCallback<Ask>((next) => {
    resolver.current?.(null);
    setText(next.choice?.options[0]?.[0] ?? '');
    setOptions(next);
    return new Promise((resolve) => {
      resolver.current = resolve;
    });
  }, []);

  const finish = (value: string | null) => {
    resolver.current?.(value);
    resolver.current = null;
    setOptions(null);
  };

  const needed = options?.reason?.minLength ?? 0;
  return (
    <AskContext.Provider value={ask}>
      {children}
      <Dialog
        open={options !== null}
        onClose={() => finish(null)}
        title={options?.title ?? ''}
        variant="dialog"
        size="sm"
        closeLabel="Cancel and close"
        footer={
          <>
            <Button variant="outline" onClick={() => finish(null)}>
              Cancel
            </Button>
            <Button
              variant={options?.danger ? 'danger' : 'primary'}
              disabled={text.trim().length < needed}
              onClick={() => finish(text.trim())}
            >
              {options?.confirmLabel}
            </Button>
          </>
        }
      >
        {options?.message && <p className="whitespace-pre-line text-sm text-slate-700">{options.message}</p>}
        {options?.choice && (
          <Field label={options.choice.label} htmlFor="confirm-choice" className="mt-3">
            <Select id="confirm-choice" value={text} onChange={(e) => setText(e.target.value)}>
              {options.choice.options.map(([value, label]) => (
                <option key={value} value={value}>
                  {label}
                </option>
              ))}
            </Select>
          </Field>
        )}
        {options?.reason && (
          <Field
            label={options.reason.label}
            htmlFor="confirm-reason"
            hint={needed ? `At least ${needed} characters` : 'Optional'}
            className="mt-3"
          >
            <Textarea id="confirm-reason" value={text} onChange={(e) => setText(e.target.value)} />
          </Field>
        )}
      </Dialog>
    </AskContext.Provider>
  );
}
