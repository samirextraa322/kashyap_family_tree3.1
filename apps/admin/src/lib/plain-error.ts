/**
 * What a person may read when something goes wrong. Our server's own words are kept; a fault in the page or a lost
 * connection never shows a programming message such as "Cannot read properties of undefined".
 */
export function plainError(error: unknown, fallback = 'That did not work. Please try again.'): string {
  const text = error && typeof error === 'object' && 'message' in error ? String(error.message ?? '').trim() : '';
  const kind = error && typeof error === 'object' && 'name' in error ? String(error.name) : '';
  if (/^(Failed to fetch|Load failed|NetworkError|Network request failed)/i.test(text)) {
    return 'There is no connection right now. Check the internet and try again.';
  }
  if (!text || ['TypeError', 'ReferenceError', 'SyntaxError', 'RangeError'].includes(kind)) return fallback;
  return text;
}
