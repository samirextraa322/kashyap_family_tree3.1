'use client';

import { useEffect, useRef, useState } from 'react';
import { Button } from '../../components/ui';
import { ApiClient } from '../../lib/api-client';

/** The reported photo, asked for only on a click: it may be something nobody wants to see by surprise. */
export function ReportedPhoto({ eventId, photoId, token }: { eventId: string; photoId: string; token: string }) {
  const [state, setState] = useState<'closed' | 'loading' | 'shown' | 'refused' | 'failed'>('closed');
  const [url, setUrl] = useState<string | null>(null);
  const request = useRef<AbortController | null>(null);

  useEffect(() => () => request.current?.abort(), [eventId, photoId, token]);
  useEffect(() => () => { if (url) URL.revokeObjectURL(url); }, [url]);

  async function show() {
    request.current?.abort();
    const abort = new AbortController();
    request.current = abort;
    setState('loading');
    try {
      const blob = await ApiClient.eventPhoto(eventId, photoId, token, abort.signal);
      if (abort.signal.aborted) return;
      if (blob) setUrl(URL.createObjectURL(blob));
      setState(blob ? 'shown' : 'refused');
    } catch {
      if (!abort.signal.aborted) setState('failed');
    }
  }

  function hide() {
    setUrl(null);
    setState('closed');
  }

  return (
    <div className="space-y-2">
      {state === 'shown' && url && (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={url}
          alt="The reported photo"
          className="max-h-96 max-w-full rounded-lg object-contain"
          onError={() => { setUrl(null); setState('failed'); }}
        />
      )}
      <p role="status" className="text-xs text-slate-600 empty:hidden">
        {state === 'refused' && 'Your account cannot open this photo, or it is already gone. Ask somebody who can see the event before you decide.'}
        {state === 'failed' && 'The photo could not be loaded. Please try again.'}
      </p>
      {state !== 'refused' && (
        <Button size="sm" variant="secondary" disabled={state === 'loading'} onClick={() => (state === 'shown' ? hide() : void show())}>
          {state === 'shown' ? 'Hide photo' : state === 'loading' ? 'Loading photo…' : 'Look at the photo'}
        </Button>
      )}
    </div>
  );
}
