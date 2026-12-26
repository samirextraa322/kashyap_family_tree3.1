import React from 'react';
import { cn } from '../lib/format';

const TONES = [
  'monogram-blue',
  'monogram-sage',
  'monogram-sand',
  'monogram-blush',
  'monogram-lilac',
  'monogram-honey',
] as const;

export function pickMonogramTone(seed: string): string {
  let hash = 0;
  for (let i = 0; i < seed.length; i += 1) {
    hash = (hash * 31 + seed.charCodeAt(i)) >>> 0;
  }
  return TONES[hash % TONES.length];
}

export function extractInitials(name?: string | null, fallback = '?'): string {
  const cleaned = (name ?? '').trim();
  if (!cleaned) return fallback;
  const parts = cleaned.split(/\s+/).filter(Boolean);
  if (parts.length === 1) {
    return Array.from(parts[0]).slice(0, 2).join('').toUpperCase();
  }
  const first = Array.from(parts[0])[0] ?? '';
  const last = Array.from(parts[parts.length - 1])[0] ?? '';
  return `${first}${last}`.toUpperCase() || fallback;
}

export function Monogram({
  name,
  seed,
  size = 'md',
  className,
}: {
  name?: string | null;
  seed?: string;
  size?: 'sm' | 'md' | 'lg';
  className?: string;
}) {
  const text = extractInitials(name);
  const tone = pickMonogramTone(seed ?? name ?? text);
  const dims =
    size === 'sm'
      ? 'h-9 w-9 text-xs'
      : size === 'lg'
      ? 'h-12 w-12 text-base'
      : 'h-10 w-10 text-sm';

  return (
    <span
      aria-hidden="true"
      className={cn(
        'inline-flex shrink-0 items-center justify-center rounded-full font-semibold tracking-tight',
        dims,
        tone,
        className,
      )}
    >
      {text}
    </span>
  );
}
