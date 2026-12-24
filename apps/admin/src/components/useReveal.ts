import { useEffect, useRef } from 'react';

/** On a narrow screen the details sit under the queue, so bring them into view when one is picked. */
export function useReveal<T extends HTMLElement = HTMLDivElement>(selected: string | null | undefined) {
  const ref = useRef<T>(null);
  useEffect(() => {
    if (selected && window.matchMedia('(max-width: 1023px)').matches) {
      ref.current?.scrollIntoView({ block: 'start' });
    }
  }, [selected]);
  return ref;
}
