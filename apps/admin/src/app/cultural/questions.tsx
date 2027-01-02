'use client';

import { FormEvent, useCallback, useEffect, useState } from 'react';
import { ArrowDown, ArrowUp } from 'lucide-react';
import { ApiClient } from '../../lib/api-client';
import { Alert, Badge, Button, Card, CardContent, Dialog, Field, Select, Skeleton, Textarea } from '../../components/ui';
import { FAMILY_TOPICS } from './stories';
import { plainError } from '../../lib/plain-error';

interface Question {
  id: string;
  textNepali: string;
  textEnglish: string | null;
  isActive: boolean;
  topic: string | null;
}

/** "Ask an elder": the app shows one of these each week, the same for everyone. */
export function WeeklyQuestions({ token }: { token: string }) {
  const [items, setItems] = useState<Question[] | null>(null);
  const [currentId, setCurrentId] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [editing, setEditing] = useState<{ question: Question | null; ne: string; en: string; topic: string } | null>(null);

  const load = useCallback(async () => {
    const result = await ApiClient.cultural<{ items?: Question[]; currentId?: string | null }>('/questions', token);
    setItems(result.items ?? []);
    setCurrentId(result.currentId ?? null);
  }, [token]);
  useEffect(() => {
    load().catch((e: unknown) => setError(plainError(e)));
  }, [load]);

  async function change(path: string, body: object) {
    setBusy(true);
    setError('');
    let done = false;
    try {
      await ApiClient.cultural(path, token, 'POST', body);
      done = true;
      setEditing(null);
      await load();
    } catch (e) {
      setError(done ? 'Saved. The list could not be read again. Reload the page to see it.' : (e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  function save(event: FormEvent) {
    event.preventDefault();
    if (!editing) return;
    const text = { textNepali: editing.ne, textEnglish: editing.en, topic: editing.topic };
    void change(
      editing.question ? `/questions/${editing.question.id}` : '/questions',
      editing.question ? { ...text, isActive: editing.question.isActive } : text,
    );
  }

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="max-w-xl text-sm text-slate-600">
          The app asks one question each week, going down this list. A new week starts on Sunday in Nepal. Turning a
          question off or moving it can change which one shows this week.
        </p>
        <Button size="sm" variant="primary" onClick={() => setEditing({ question: null, ne: '', en: '', topic: '' })}>
          Add question
        </Button>
      </div>
      {error && !editing && <Alert variant="error">{error}</Alert>}
      {items === null ? (
        !error && <Skeleton className="h-28 w-full rounded-xl" />
      ) : (
        <ol className="space-y-2" aria-label="Weekly questions">
          {items.map((q, index) => (
            <li key={q.id}>
              <Card>
                <CardContent className="space-y-2">
                  <div className="flex flex-wrap items-center gap-2">
                    {q.id === currentId && <Badge variant="success">This week</Badge>}
                    {!q.isActive && <Badge variant="neutral">Off</Badge>}
                    {q.topic && <Badge variant="neutral">{`Our roots: ${FAMILY_TOPICS[q.topic] ?? 'other'}`}</Badge>}
                  </div>
                  <p lang="ne" className="break-words text-sm font-medium text-slate-900">{q.textNepali}</p>
                  {q.textEnglish && <p className="break-words text-sm text-slate-600">{q.textEnglish}</p>}
                  <div className="flex flex-wrap gap-2">
                    <Button size="sm" disabled={busy || index === 0} aria-label={`Move question ${index + 1} up`} onClick={() => void change(`/questions/${q.id}/move`, { direction: 'up' })}>
                      <ArrowUp className="h-4 w-4" aria-hidden="true" />
                    </Button>
                    <Button size="sm" disabled={busy || index === items.length - 1} aria-label={`Move question ${index + 1} down`} onClick={() => void change(`/questions/${q.id}/move`, { direction: 'down' })}>
                      <ArrowDown className="h-4 w-4" aria-hidden="true" />
                    </Button>
                    <Button size="sm" disabled={busy} onClick={() => setEditing({ question: q, ne: q.textNepali, en: q.textEnglish ?? '', topic: q.topic ?? '' })}>
                      Edit
                    </Button>
                    <Button
                      size="sm"
                      disabled={busy}
                      onClick={() => void change(`/questions/${q.id}`, { textNepali: q.textNepali, textEnglish: q.textEnglish ?? '', isActive: !q.isActive })}
                    >
                      {q.isActive ? 'Turn off' : 'Turn on'}
                    </Button>
                  </div>
                </CardContent>
              </Card>
            </li>
          ))}
        </ol>
      )}

      <Dialog
        open={editing !== null}
        onClose={() => setEditing(null)}
        title={editing?.question ? 'Edit question' : 'Add question'}
        description="Keep it simple and kind."
        variant="dialog"
        size="md"
        closeLabel="Close"
      >
        {editing && (
          <form onSubmit={save} className="space-y-3">
            {error && <Alert variant="error">{error}</Alert>}
            <Field label="Question in Nepali" htmlFor="question-ne" required>
              <Textarea id="question-ne" lang="ne" required maxLength={300} value={editing.ne} onChange={(e) => setEditing({ ...editing, ne: e.target.value })} />
            </Field>
            <Field label="Question in English" htmlFor="question-en" hint="Optional">
              <Textarea id="question-en" maxLength={300} value={editing.en} onChange={(e) => setEditing({ ...editing, en: e.target.value })} />
            </Field>
            <Field label="Topic on “Our roots”" htmlFor="question-topic" hint="Answers an elder keeps for the family then also show under this topic, only to the elder's own family.">
              <Select id="question-topic" value={editing.topic} onChange={(e) => setEditing({ ...editing, topic: e.target.value })}>
                <option value="">None, an everyday question</option>
                {Object.entries(FAMILY_TOPICS).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
              </Select>
            </Field>
            <div className="flex justify-end gap-2">
              <Button size="sm" onClick={() => setEditing(null)}>Cancel</Button>
              <Button size="sm" variant="primary" type="submit" disabled={busy || !editing.ne.trim()}>Save question</Button>
            </div>
          </form>
        )}
      </Dialog>
    </div>
  );
}
