/** Finds a name in the loaded list, whatever the case and the spaces. Every typed word has to be there. */
export function nameMatches(search: string, names: Array<string | null | undefined>): boolean {
  const words = search.normalize('NFC').toLowerCase().split(/\s+/).filter(Boolean);
  const text = names.filter(Boolean).join(' ').normalize('NFC').toLowerCase();
  return words.every((word) => text.includes(word));
}
