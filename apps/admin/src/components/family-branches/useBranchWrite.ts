'use client';

import React, { useCallback, useRef, useState } from 'react';
import {
  familyBranchErrorMessage,
  isLostAnswerError,
} from '../../lib/family-branches';

export interface WriteErrorState {
  message: string;
  lostAnswer: boolean;
}

/**
 * Prevents double-submits (using both a ref lock and busy state) and distinguishes
 * explicit server refusals from lost network responses.
 */
export function useBranchWrite() {
  const busyRef = useRef(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<WriteErrorState | null>(null);

  const clearError = useCallback(() => setError(null), []);

  const run = useCallback(
    async <T>(
      work: () => Promise<T>,
      fallbackMessage: string,
    ): Promise<{ ok: true; value: T } | { ok: false; error: WriteErrorState } | null> => {
      if (busyRef.current) return null;
      busyRef.current = true;
      setBusy(true);
      setError(null);
      try {
        const value = await work();
        return { ok: true, value };
      } catch (err: unknown) {
        const next: WriteErrorState = {
          message: familyBranchErrorMessage(err, fallbackMessage, { isWrite: true }),
          lostAnswer: isLostAnswerError(err),
        };
        setError(next);
        return { ok: false, error: next };
      } finally {
        busyRef.current = false;
        setBusy(false);
      }
    },
    [],
  );

  return { busy, error, setError, clearError, run };
}
