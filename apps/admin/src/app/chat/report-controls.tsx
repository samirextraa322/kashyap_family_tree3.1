import { useState } from 'react';
import { formatEnumLabel } from '../../lib/format';
import { Alert, Badge, Button, Card, CardContent, Field, Textarea } from '../../components/ui';
import { useAsk } from '../../components/confirm';

interface ChatReportRow {
  id: string;
  isDeleted: boolean;
  content: string;
  reason: string;
  status: string;
  hasAttachment?: boolean;
  isPrivateElderAnswer?: boolean;
}

export function ChatReports({
  call,
  roles,
  download,
}: {
  download: (id: string) => Promise<void>;
  call: (path: string, method?: string, body?: unknown) => Promise<any>;
  roles: string[];
}) {
  const [rows, setRows] = useState<ChatReportRow[]>([]);
  const [error, setError] = useState('');
  const [note, setNote] = useState('');
  const [selected, setSelected] = useState('');
  const ask = useAsk();
  const [busy, setBusy] = useState(false);

  if (!roles.some((r) => ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'COMMUNITY_MODERATOR'].includes(r))) {
    return null;
  }

  async function load() {
    setBusy(true);
    setError('');
    try {
      setRows(await call('/reports'));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function resolve(decision: string) {
    setBusy(true);
    setError('');
    try {
      await call(`/reports/${selected}/resolve`, 'POST', { decision, note });
      setSelected('');
      setNote('');
      setRows(await call('/reports'));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card>
      <CardContent className="space-y-3">
        <Button size="sm" variant="outline" disabled={busy} onClick={() => void load()}>
          Review message reports
        </Button>
        {error && <Alert variant="error">{error}</Alert>}
        {rows.map((r) => (
          <article
            key={r.id}
            className="space-y-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm"
          >
            <p className="whitespace-pre-wrap break-words text-slate-900">
              {r.isDeleted
                ? 'Message removed'
                : r.isPrivateElderAnswer
                  ? 'Private answer (text and audio are kept private; you can still dismiss or hide it)'
                  : r.content}
            </p>
            <p className="whitespace-pre-wrap break-words text-xs text-slate-600">{r.reason}</p>
            <div className="flex flex-wrap items-center gap-2">
              <Badge variant={r.status === 'OPEN' ? 'warning' : 'neutral'}>
                {formatEnumLabel(r.status)}
              </Badge>
              {r.hasAttachment && (
                <Button
                  size="sm"
                  variant="outline"
                  disabled={busy}
                  onClick={() => void download(r.id).catch((e) => setError((e as Error).message))}
                >
                  Download reported attachment
                </Button>
              )}
              {r.status === 'OPEN' && (
                <Button
                  size="sm"
                  variant="primary"
                  onClick={() => {
                    setSelected(r.id);
                    setNote('');
                  }}
                >
                  Review
                </Button>
              )}
            </div>
          </article>
        ))}
        {selected && (
          <form
            className="space-y-3 border-t border-slate-200 pt-3"
            onSubmit={(e) => {
              e.preventDefault();
              void resolve('DISMISSED');
            }}
          >
            <Field label="Review note" htmlFor="chat-report-note" required>
              <Textarea
                id="chat-report-note"
                required
                maxLength={1000}
                value={note}
                onChange={(e) => setNote(e.target.value)}
              />
            </Field>
            <div className="flex flex-wrap gap-2">
              <Button size="sm" variant="outline" type="submit" disabled={busy || !note.trim()}>
                Dismiss report
              </Button>
              <Button
                size="sm"
                variant="danger"
                disabled={busy || !note.trim()}
                onClick={async () => {
                  if ((await ask({ title: 'Remove the reported message for all participants?', confirmLabel: 'Remove message', danger: true })) !== null) {
                    void resolve('REMOVED');
                  }
                }}
              >
                Remove message
              </Button>
              <Button size="sm" variant="ghost" onClick={() => setSelected('')}>
                Cancel
              </Button>
            </div>
          </form>
        )}
      </CardContent>
    </Card>
  );
}
