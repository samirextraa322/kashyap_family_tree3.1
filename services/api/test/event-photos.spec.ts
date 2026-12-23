import { randomUUID } from 'crypto';
import {
  EVENT_PHOTO_MAX_BYTES,
  decodeEventPhoto,
  mapEventPhotoStatus,
  matchesImageMagicBytes,
} from '../src/modules/calendar/event-photos.service';

const PNG_BASE64 =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

describe('Event photos payload rules (ALBUM-1)', () => {
  const validBody = (overrides: Record<string, unknown> = {}) => ({
    clientUploadId: randomUUID(),
    mimeType: 'image/png',
    dataBase64: PNG_BASE64,
    ...overrides,
  });

  it('accepts valid PNG, JPEG and WebP headers and rejects mismatches', () => {
    const png = Buffer.from(PNG_BASE64, 'base64');
    const jpeg = Buffer.from([255, 216, 255, 224, 0, 16]);
    const webp = Buffer.concat([Buffer.from('RIFF'), Buffer.alloc(4), Buffer.from('WEBP')]);

    expect(matchesImageMagicBytes('image/png', png)).toBe(true);
    expect(matchesImageMagicBytes('image/jpeg', jpeg)).toBe(true);
    expect(matchesImageMagicBytes('image/webp', webp)).toBe(true);

    expect(matchesImageMagicBytes('image/png', jpeg)).toBe(false);
    expect(matchesImageMagicBytes('image/jpeg', png)).toBe(false);
    expect(matchesImageMagicBytes('image/webp', png)).toBe(false);
    expect(matchesImageMagicBytes('image/png', Buffer.from('%PDF-1.7'))).toBe(false);
  });

  it('decodes a valid PNG payload and computes its SHA-256 checksum', () => {
    const uploadId = randomUUID().toUpperCase();
    const result = decodeEventPhoto(validBody({ clientUploadId: uploadId }));
    expect(result.clientUploadId).toBe(uploadId.toLowerCase());
    expect(result.mimeType).toBe('image/png');
    expect(result.buffer).toEqual(Buffer.from(PNG_BASE64, 'base64'));
    expect(result.checksum).toMatch(/^[0-9a-f]{64}$/);
  });

  it('rejects unsupported mime types, unexpected fields and invalid upload ids', () => {
    expect(() => decodeEventPhoto(validBody({ mimeType: 'application/pdf' }))).toThrow(
      'Choose PNG, JPEG or WebP up to 5 MB',
    );
    expect(() => decodeEventPhoto(validBody({ mimeType: 'image/svg+xml' }))).toThrow(
      'Choose PNG, JPEG or WebP up to 5 MB',
    );
    expect(() => decodeEventPhoto(validBody({ extra: 'nope' }))).toThrow();
    expect(() => decodeEventPhoto(validBody({ clientUploadId: 'not-a-uuid' }))).toThrow();
  });

  it('rejects malformed base64, mismatched magic bytes and payloads over 5 MB', () => {
    expect(() => decodeEventPhoto(validBody({ dataBase64: '' }))).toThrow('Invalid or oversized photo data');
    expect(() => decodeEventPhoto(validBody({ dataBase64: 'not-base64!' }))).toThrow(
      'Invalid or oversized photo data',
    );
    const nonCanonical = PNG_BASE64.slice(0, -2) + 'B=';
    expect(() => decodeEventPhoto(validBody({ dataBase64: nonCanonical }))).toThrow(
      'Invalid or oversized photo data',
    );

    const jpegAsPng = Buffer.from([255, 216, 255, 224, 0, 16]).toString('base64');
    expect(() => decodeEventPhoto(validBody({ mimeType: 'image/png', dataBase64: jpegAsPng }))).toThrow(
      'Photo header does not match its declared format',
    );

    const oversized = Buffer.alloc(EVENT_PHOTO_MAX_BYTES + 1);
    oversized.set([137, 80, 78, 71, 13, 10, 26, 10], 0);
    expect(() =>
      decodeEventPhoto(validBody({ dataBase64: oversized.toString('base64') })),
    ).toThrow('Invalid or oversized photo data');
  });

  it('maps media image job statuses to public photo statuses', () => {
    expect(mapEventPhotoStatus('READY')).toBe('READY');
    expect(mapEventPhotoStatus('FAILED')).toBe('FAILED');
    expect(mapEventPhotoStatus('CANCELLED')).toBe('FAILED');
    expect(mapEventPhotoStatus('PENDING')).toBe('PROCESSING');
    expect(mapEventPhotoStatus(null)).toBe('PROCESSING');
  });
});
