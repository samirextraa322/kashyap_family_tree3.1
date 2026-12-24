'use client';

import { useState } from 'react';
import { cn } from '../../lib/format';
import { CATEGORY_LABELS } from './stories';

export interface PreviewStory {
  titleNepali: string;
  titleEnglish: string;
  contentNepali: string;
  contentEnglish: string;
  category: string;
  provenance: string;
  toldBy: string;
  pictureDescription: string;
  pictureCredit: string;
}

/** Roughly how the story reads on a phone, one language at a time. */
export function PhonePreview({ story, pictureUrl }: { story: PreviewStory; pictureUrl: string | null }) {
  const [language, setLanguage] = useState<'ne' | 'en'>('ne');
  const ne = language === 'ne';
  const title = ne ? story.titleNepali : story.titleEnglish || story.titleNepali;
  const content = ne ? story.contentNepali : story.contentEnglish || story.contentNepali;
  const missingEnglish = !ne && (!story.titleEnglish || !story.contentEnglish);
  const category = CATEGORY_LABELS[story.category]?.[language];

  return (
    <section aria-label="Phone preview" className="mx-auto w-full max-w-[320px] space-y-2">
      <div className="flex items-center justify-between gap-2">
        <h2 className="text-sm font-semibold text-slate-900">On a phone</h2>
        <div role="group" aria-label="Preview language" className="flex gap-1">
          {(['ne', 'en'] as const).map((code) => (
            <button
              key={code}
              type="button"
              aria-pressed={language === code}
              onClick={() => setLanguage(code)}
              className={cn(
                'min-h-[44px] rounded-lg border px-3 text-xs font-medium sm:min-h-[32px]',
                language === code ? 'border-maroon-700 bg-maroon-700 text-white' : 'border-slate-300 bg-white text-slate-700',
              )}
            >
              {code === 'ne' ? 'नेपाली' : 'English'}
            </button>
          ))}
        </div>
      </div>
      {missingEnglish && <p className="text-xs text-slate-600">Where English is empty, readers see the Nepali.</p>}
      <div className="rounded-[2rem] border-[6px] border-slate-800 bg-white">
        <article lang={language} className="max-h-[560px] space-y-2 overflow-y-auto break-words p-4" tabIndex={0}>
          {pictureUrl && (
            // A local or signed-in blob: the Next image optimiser cannot fetch it.
            // eslint-disable-next-line @next/next/no-img-element
            <img src={pictureUrl} alt={story.pictureDescription} className="w-full rounded-xl object-cover" />
          )}
          {pictureUrl && story.pictureCredit && <p className="text-[11px] text-slate-500">{story.pictureCredit}</p>}
          {category && <p className="text-xs font-semibold text-maroon-700">{category}</p>}
          <h3 className="text-lg font-bold text-slate-900">{title || (ne ? 'शीर्षक' : 'Title')}</h3>
          <p className="whitespace-pre-wrap text-sm leading-relaxed text-slate-800">{content || (ne ? 'कथा यहाँ देखिन्छ।' : 'The story shows here.')}</p>
          {story.toldBy && <p className="text-xs text-slate-600">{ne ? 'सुनाउने' : 'Told by'}: {story.toldBy}</p>}
          {story.provenance && <p className="text-xs text-slate-600">{ne ? 'स्रोत' : 'Source'}: {story.provenance}</p>}
        </article>
      </div>
    </section>
  );
}
