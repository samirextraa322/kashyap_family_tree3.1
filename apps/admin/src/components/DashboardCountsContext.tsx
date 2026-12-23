'use client';

import React, { createContext, useCallback, useContext, useState } from 'react';

export interface DashboardPendingCounts {
  pendingClaims?: number;
  pendingChanges?: number;
  pendingLocations?: number;
}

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
    setCountsState((prev) => {
      if (
        prev.pendingClaims === next.pendingClaims &&
        prev.pendingChanges === next.pendingChanges &&
        prev.pendingLocations === next.pendingLocations
      ) {
        return prev;
      }
      return {
        pendingClaims: next.pendingClaims,
        pendingChanges: next.pendingChanges,
        pendingLocations: next.pendingLocations,
      };
    });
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
