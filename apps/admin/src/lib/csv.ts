/** A spreadsheet-safe CSV: every cell quoted, formulas defused, and a BOM so Excel reads Nepali text. */
export function toCsv(rows: Array<Array<string | number | null | undefined>>): string {
  const cell = (value: string | number | null | undefined) => {
    const text = String(value ?? '');
    // A leading = + - @ (or tab/return) would be run as a formula when the file is opened.
    const safe = /^ *[=+\-@\t\r]/.test(text) ? `'${text}` : text;
    return `"${safe.replace(/"/g, '""')}"`;
  };
  return '﻿' + rows.map((row) => row.map(cell).join(',')).join('\r\n');
}
