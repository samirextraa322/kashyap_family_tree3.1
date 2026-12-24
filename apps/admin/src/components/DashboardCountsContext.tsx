'use client';

import React, { createContext, useCallback, useContext, useState } from 'react';
import type { AttentionKey } from '@kashyap/contracts';

export type DashboardPendingCounts = Partial<Record<AttentionKey, number>>;

interface DashboardCountsContextValue {
  counts: DashboardPendingCounts;
  setCounts: (next: DashboardPendingCounts) => void;
}

const DashboardCountsContext = createContext<DashboardCountsContextValue>({
  counts: {},
  setCounts: () => {},
});

export function DashboardCountsProvider({ children }: { children: React.ReactNode }) {
  const [counts, setCountsState] = useState<DashboardPendingCounts>({});

  const setCounts = useCallback((next: DashboardPendingCounts) => {
    setCountsState((prev) => (JSON.stringify(prev) === JSON.stringify(next) ? prev : next));
  }, []);

  return (
    <DashboardCountsContext.Provider value={{ counts, setCounts }}>
      {children}
    </DashboardCountsContext.Provider>
  );
}

export function useDashboardCounts(): DashboardCountsContextValue {
  return useContext(DashboardCountsContext);
}
