import { useLayoutEffect, useRef, useState } from 'react';
import { Download } from 'lucide-react';
import { ApiClient } from '../../lib/api-client';
import { Button } from '../../components/ui';

interface EvidenceAsset {
  id: string;
  mimeType: string;
}

export function ReviewEvidence({ requestId, token }: { requestId: string; token: string }) {
  const lifetime = useRef<AbortController | null>(null);
  const busy = useRef(false);
  const [assets, setAssets] = useState<EvidenceAsset[] | null>(null);
  const [downloading, setDownloading] = useState(false);
  const [unavailable, setUnavailable] = useState(false);

  useLayoutEffect(() => {
    const controller = new AbortController();
    lifetime.current = controller;
    async function load() {
      try {
        const response = await ApiClient.changeRequestEvidence(token, requestId, controller.signal);
        const files: EvidenceAsset[] = await response.json();
        if (!controller.signal.aborted) setAssets(files);
      } catch {
        if (!controller.signal.aborted) setUnavailable(true);
      }
    }
    void load();
    return () => controller.abort();
  }, [requestId, token]);

  async function download(asset: EvidenceAsset) {
    const signal = lifetime.current?.signal;
    if (!signal || signal.aborted || busy.current) return;
    busy.current = true;
    setDownloading(true);
    setUnavailable(false);
    try {
      const response = await ApiClient.changeRequestEvidence(token, requestId, signal, asset.id);
      const blob = await response.blob();
      if (signal.aborted) return;
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      const extensions: Record<string, string> = {
        'image/jpeg': '.jpg',
        'image/png': '.png',
        'image/webp': '.webp',
      };
      link.download = `request-evidence-${asset.id}${extensions[asset.mimeType] ?? ''}`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch {
      if (!signal.aborted) setUnavailable(true);
    } finally {
      busy.current = false;
      if (!signal.aborted) setDownloading(false);
    }
  }

  return (
    <section className="space-y-2 text-sm">
      <h4 className="font-semibold text-slate-900">Private evidence</h4>
      {unavailable && (
        <p role="status" className="text-red-700">
          Evidence unavailable
        </p>
      )}
      {!unavailable && !assets && (
        <p role="status" className="text-slate-600">
          Loading evidence
        </p>
      )}
      {assets?.length === 0 && <p className="text-slate-600">No available attachments</p>}
      <div className="flex flex-wrap gap-2">
        {assets?.map((asset, index) => (
          <Button
            key={asset.id}
            size="sm"
            variant="outline"
            disabled={downloading}
            onClick={() => void download(asset)}
          >
            <Download className="h-3.5 w-3.5" aria-hidden="true" />
            Download evidence {index + 1}
          </Button>
        ))}
      </div>
    </section>
  );
}
