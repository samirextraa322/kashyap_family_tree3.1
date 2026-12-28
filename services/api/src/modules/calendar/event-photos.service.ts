import { selectedContentFamilySql } from '../../common/family/request-place';
import { lockContentActor } from '../../common/family/content-actor';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Injectable,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import { createHash, randomUUID } from 'crypto';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { MediaStorageService } from '../../media/media-storage.service';
import { ImageProcessorService } from '../../media/image-processor.service';
import { ImageDerivativesService } from '../../media/image-derivatives.service';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { HIDDEN_NAME, memberNames } from '../../common/names/member-names';
import { AuthenticatedUser } from '../auth';
import { MalwareScannerService, ScanResultStatus } from '../profile';
import { CalendarDeliveryService } from './calendar-delivery.service';
import { eventManageability, eventVisibility } from './calendar-eligibility';

export const EVENT_PHOTO_MAX_BYTES = 5 * 1024 * 1024;
export const EVENT_PHOTOS_PER_EVENT_LIMIT = 200;
export const EVENT_PHOTOS_PER_DAY_LIMIT = 60;
export const EVENT_PHOTOS_PAGE_SIZE = 30;
export const EVENT_PHOTO_MIME_TYPES = ['image/png', 'image/jpeg', 'image/webp'] as const;

export type EventPhotoMimeType = (typeof EVENT_PHOTO_MIME_TYPES)[number];
export type EventPhotoStatus = 'READY' | 'PROCESSING' | 'FAILED';

export interface DecodedEventPhoto {
  clientUploadId: string;
  mimeType: EventPhotoMimeType;
  buffer: Buffer;
  checksum: string;
}

export interface EventPhotoItem {
  id: string;
  createdAt: string;
  uploaderName: string | null;
  uploaderNameNepali: string | null;
  uploaderNameEnglish: string | null;
  status: EventPhotoStatus;
  canRemove: boolean;
}

export interface EventPhotoListResponse {
  items: EventPhotoItem[];
  nextBefore: string | null;
}

interface EventAccessRow {
  id: string;
  lifecycle_state: string;
  can_manage: boolean;
}

interface PhotoListRow {
  id: string;
  uploader_user_id: string;
  created_at: Date | string;
  job_status: string | null;
}

interface PhotoReplayRow {
  id: string;
  event_id: string;
  sha256_checksum: string;
  mime_type: string;
}

interface PhotoLockRow {
  id: string;
  uploader_user_id: string;
  asset_id: string;
  removed_at: Date | string | null;
  removed_by: string | null;
}

interface DerivativeAssetRow {
  id: string;
  bucket: string;
  file_name: string;
  storage_key: string;
  storage_path: string;
  mime_type: string;
  byte_size: number | string;
  sha256_checksum: string;
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_BASE64_LENGTH = Math.ceil(EVENT_PHOTO_MAX_BYTES / 3) * 4;
const STRICT_BASE64_PATTERN = /^[A-Za-z0-9+/]*={0,2}$/;

function tryUuid(value: string | undefined): string | null {
  if (typeof value !== 'string' || !UUID_PATTERN.test(value)) return null;
  return value.toLowerCase();
}

export function isEventPhotoMimeType(value: unknown): value is EventPhotoMimeType {
  return typeof value === 'string' && (EVENT_PHOTO_MIME_TYPES as readonly string[]).includes(value);
}

export function matchesImageMagicBytes(mimeType: EventPhotoMimeType, buffer: Buffer): boolean {
  switch (mimeType) {
    case 'image/png':
      return buffer.length >= 8 && buffer.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
    case 'image/jpeg':
      return buffer.length >= 3 && buffer[0] === 255 && buffer[1] === 216 && buffer[2] === 255;
    case 'image/webp':
      return (
        buffer.length >= 12 &&
        buffer.toString('ascii', 0, 4) === 'RIFF' &&
        buffer.toString('ascii', 8, 12) === 'WEBP'
      );
  }
}

export function decodeEventPhoto(body: unknown): DecodedEventPhoto {
  allowedFields(body, ['clientUploadId', 'mimeType', 'dataBase64']);
  const obj = body as Record<string, unknown>;
  const clientUploadId = uuid(obj.clientUploadId, 'client upload').toLowerCase();
  if (!isEventPhotoMimeType(obj.mimeType)) {
    throw new BadRequestException('Choose PNG, JPEG or WebP up to 5 MB');
  }
  const dataBase64 = obj.dataBase64;
  if (
    typeof dataBase64 !== 'string' ||
    !dataBase64.length ||
    dataBase64.length > MAX_BASE64_LENGTH ||
    dataBase64.length % 4 !== 0 ||
    !STRICT_BASE64_PATTERN.test(dataBase64)
  ) {
    throw new BadRequestException('Invalid or oversized photo data');
  }
  const buffer = Buffer.from(dataBase64, 'base64');
  if (!buffer.length || buffer.length > EVENT_PHOTO_MAX_BYTES || buffer.toString('base64') !== dataBase64) {
    throw new BadRequestException('Invalid or oversized photo data');
  }
  if (!matchesImageMagicBytes(obj.mimeType, buffer)) {
    throw new BadRequestException('Photo header does not match its declared format');
  }
  return {
    clientUploadId,
    mimeType: obj.mimeType,
    buffer,
    checksum: createHash('sha256').update(buffer).digest('hex'),
  };
}

export function mapEventPhotoStatus(jobStatus: string | null): EventPhotoStatus {
  if (jobStatus === 'READY') return 'READY';
  if (jobStatus === 'FAILED' || jobStatus === 'CANCELLED') return 'FAILED';
  return 'PROCESSING';
}

function extensionForMime(mimeType: EventPhotoMimeType): 'png' | 'jpg' | 'webp' {
  switch (mimeType) {
    case 'image/png':
      return 'png';
    case 'image/jpeg':
      return 'jpg';
    case 'image/webp':
      return 'webp';
  }
}

const NOT_BLOCKED_SQL = `NOT EXISTS (
  SELECT 1 FROM chat_blocks b
  WHERE (b.blocker_id = $2 AND b.blocked_id = p.uploader_user_id)
     OR (b.blocker_id = p.uploader_user_id AND b.blocked_id = $2)
)`;

@Injectable()
export class EventPhotosService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly storage: MediaStorageService,
    private readonly scanner: MalwareScannerService,
    private readonly processor: ImageProcessorService,
    private readonly images: ImageDerivativesService,
    private readonly delivery: CalendarDeliveryService,
  ) {}

  private unavailable(): NotFoundException {
    return new NotFoundException('Photo not found');
  }

  private async visibleEvent(
    eventId: string,
    userId: string,
    client: PoolClient,
    lock = false,
  ): Promise<EventAccessRow> {
    await lockContentActor(client);
    const suffix = lock ? `${selectedContentFamilySql('e.family_id')} FOR NO KEY UPDATE OF e` : '';
    const result = await client.query<EventAccessRow>(
      `SELECT e.id, e.lifecycle_state, (${eventManageability('e', 'u')}) AS can_manage
       FROM calendar_events e
       JOIN user_accounts u ON u.id = $2
       WHERE e.id = $1 AND ${eventVisibility('e', 'u')}${suffix}`,
      [eventId, userId],
    );
    const row = result.rows[0];
    if (!row) throw this.unavailable();
    return row;
  }

  private async assertNotGuest(userId: string, client: PoolClient): Promise<void> {
    const result = await client.query(
      `SELECT 1 FROM user_roles r WHERE r.user_id = $1 AND r.role <> 'GUEST' LIMIT 1`,
      [userId],
    );
    if (!result.rows.length) {
      throw new ForbiddenException('Active member account required to add photos');
    }
  }

  async list(
    eventIdParam: string,
    user: AuthenticatedUser,
    beforeParam?: string,
  ): Promise<EventPhotoListResponse> {
    const eventId = tryUuid(eventIdParam);
    if (!eventId) throw this.unavailable();
    const beforeId = beforeParam !== undefined && beforeParam !== '' ? uuid(beforeParam, 'cursor').toLowerCase() : null;

    return this.db.transaction(async (client) => {
      const event = await this.visibleEvent(eventId, user.id, client);

      let cursorCreatedAt: string | null = null;
      let cursorId: string | null = null;
      if (beforeId) {
        const cursor = (
          await client.query<{ id: string; created_at: string }>(
            // As text: a JS Date drops microseconds and would skip photos.
            `SELECT p.id, p.created_at::text AS created_at
             FROM calendar_event_photos p
             WHERE p.id = $3 AND p.event_id = $1 AND p.removed_at IS NULL AND ${NOT_BLOCKED_SQL}`,
            [eventId, user.id, beforeId],
          )
        ).rows[0];
        if (!cursor) throw new BadRequestException('Invalid cursor');
        cursorCreatedAt = cursor.created_at;
        cursorId = cursor.id;
      }

      const rows = (
        await client.query<PhotoListRow>(
          `SELECT p.id, p.uploader_user_id, p.created_at, j.status AS job_status
           FROM calendar_event_photos p
           JOIN media_assets a ON a.id = p.asset_id
           LEFT JOIN media_image_jobs j ON j.source_asset_id = p.asset_id
           WHERE p.event_id = $1
             AND p.removed_at IS NULL
             AND a.bucket = 'private-events'
             AND a.quarantine_status = 'CLEAN'
             AND a.retention_status IN ('ACTIVE', 'LEGAL_HOLD')
             AND ${NOT_BLOCKED_SQL}
             AND ($3::timestamptz IS NULL OR (p.created_at, p.id) < ($3::timestamptz, $4::uuid))
           ORDER BY p.created_at DESC, p.id DESC
           LIMIT $5`,
          [eventId, user.id, cursorCreatedAt, cursorId, EVENT_PHOTOS_PAGE_SIZE + 1],
        )
      ).rows;

      const page = rows.slice(0, EVENT_PHOTOS_PAGE_SIZE);
      const names = await memberNames(
        this.db,
        page.map((row) => row.uploader_user_id),
        user.id,
        client,
      );

      const items: EventPhotoItem[] = page.map((row) => {
        const name = names.get(row.uploader_user_id) ?? HIDDEN_NAME;
        return {
          id: row.id,
          createdAt: new Date(row.created_at).toISOString(),
          uploaderName: name.name,
          uploaderNameNepali: name.nepali,
          uploaderNameEnglish: name.english,
          status: mapEventPhotoStatus(row.job_status),
          canRemove: event.can_manage || row.uploader_user_id === user.id,
        };
      });

      const nextBefore = rows.length > EVENT_PHOTOS_PAGE_SIZE ? page[EVENT_PHOTOS_PAGE_SIZE - 1].id : null;
      return { items, nextBefore };
    });
  }

  private async checkUpload(
    eventId: string,
    user: AuthenticatedUser,
    input: DecodedEventPhoto,
    client: PoolClient,
  ): Promise<{ replay: { id: string } | null }> {
    await client.query(
      `SELECT id FROM user_accounts WHERE id = $1 FOR NO KEY UPDATE`,
      [user.id],
    );
    const event = await this.visibleEvent(eventId, user.id, client, true);
    await this.assertNotGuest(user.id, client);

    const existing = (
      await client.query<PhotoReplayRow>(
        `SELECT p.id, p.event_id, a.sha256_checksum, a.mime_type
         FROM calendar_event_photos p
         JOIN media_assets a ON a.id = p.asset_id
         WHERE p.uploader_user_id = $1 AND p.client_upload_id = $2`,
        [user.id, input.clientUploadId],
      )
    ).rows[0];
    if (existing) {
      if (
        existing.event_id !== eventId ||
        existing.sha256_checksum !== input.checksum ||
        existing.mime_type !== input.mimeType
      ) {
        throw new ConflictException('Upload retry must keep the original file and event');
      }
      return { replay: { id: existing.id } };
    }

    if (event.lifecycle_state === 'CANCELLED') {
      throw new ConflictException('Cannot add photos to a cancelled event');
    }

    const eventCount = (
      await client.query<{ n: number }>(
        `SELECT count(*)::int AS n FROM calendar_event_photos WHERE event_id = $1 AND removed_at IS NULL`,
        [eventId],
      )
    ).rows[0]?.n ?? 0;
    if (eventCount >= EVENT_PHOTOS_PER_EVENT_LIMIT) {
      throw new ConflictException({
        errorCode: 'EVENT_PHOTOS_FULL',
        message: 'This event already has the maximum number of photos',
      });
    }

    const dailyCount = (
      await client.query<{ n: number }>(
        `SELECT count(*)::int AS n
         FROM calendar_event_photos
         WHERE uploader_user_id = $1 AND created_at >= NOW() - INTERVAL '1 day'`,
        [user.id],
      )
    ).rows[0]?.n ?? 0;
    if (dailyCount >= EVENT_PHOTOS_PER_DAY_LIMIT) {
      throw new HttpException('Daily photo upload limit reached', HttpStatus.TOO_MANY_REQUESTS);
    }

    return { replay: null };
  }

  async upload(
    eventIdParam: string,
    user: AuthenticatedUser,
    body: unknown,
  ): Promise<{ id: string }> {
    const eventId = tryUuid(eventIdParam);
    if (!eventId) throw this.unavailable();
    const input = decodeEventPhoto(body);

    const previous = await this.db.transaction((client) => this.checkUpload(eventId, user, input, client));
    if (previous.replay) return previous.replay;

    const assetId = randomUUID();
    const photoId = randomUUID();
    const fileName = `event_${assetId}.${extensionForMime(input.mimeType)}`;
    const scan = await this.scanner.scanFile(input.buffer, fileName);
    if (scan.status === ScanResultStatus.INFECTED) {
      throw new BadRequestException('Image rejected by malware scanning');
    }
    if (scan.status !== ScanResultStatus.CLEAN) {
      throw new ServiceUnavailableException('Image scanner unavailable; nothing was uploaded');
    }
    await this.processor.inspect(input.buffer, input.mimeType);
    const location = await this.storage.put('private-events', fileName, input.buffer, input.mimeType, user.id);
    const candidate = {
      bucket: 'private-events',
      file_name: fileName,
      storage_key: fileName,
      storage_path: location,
    };
    let linked = false;
    try {
      const result = await this.db.transaction(async (client) => {
        const state = await this.checkUpload(eventId, user, input, client);
        if (state.replay) return state.replay;
        await client.query(
          `INSERT INTO media_assets(id, uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size, sha256_checksum, is_private, quarantine_status, retention_status, storage_path, scan_evidence)
           VALUES($1, $2, $3, 'private-events', $3, $4, $5, $6, TRUE, 'CLEAN', 'ACTIVE', $7, $8)`,
          [assetId, user.id, fileName, input.mimeType, input.buffer.length, input.checksum, location, JSON.stringify(scan.evidence)],
        );
        await client.query(
          `INSERT INTO calendar_event_photos(id, event_id, asset_id, uploader_user_id, client_upload_id)
           VALUES($1, $2, $3, $4, $5)`,
          [photoId, eventId, assetId, user.id, input.clientUploadId],
        );
        await this.images.enqueue(client, assetId);
        await this.audit.recordAuditIntent(
          {
            action: 'EVENT_PHOTO_ADDED',
            entityType: 'calendar_event',
            entityId: eventId,
            actorId: user.id,
            newValue: { photoId, assetId },
          },
          client,
        );
        // checkUpload holds the event's lock, so two uploads cannot both send the day's notice.
        await this.delivery.photosAdded(eventId, user.id, client);
        linked = true;
        return { id: photoId };
      });
      if (!linked) {
        await this.storage.remove(candidate).catch(() => undefined);
      }
      return result;
    } catch (error) {
      // An uncertain COMMIT must not delete possibly linked bytes.
      try {
        const stored = await this.db.query('SELECT id FROM media_assets WHERE id = $1', [assetId]);
        if (!stored.rows.length) {
          await this.storage.remove(candidate).catch(() => undefined);
        }
      } catch {
        /* best effort */
      }
      throw error;
    }
  }

  async download(
    eventIdParam: string,
    photoIdParam: string,
    user: AuthenticatedUser,
    variant = 'display',
  ): Promise<{ buffer: Buffer; mimeType: string }> {
    const eventId = tryUuid(eventIdParam);
    const photoId = tryUuid(photoIdParam);
    if (!eventId || !photoId) throw this.unavailable();
    if (variant !== 'thumbnail' && variant !== 'display') {
      throw new BadRequestException('Choose thumbnail or display');
    }

    return this.db.transaction(async (client) => {
      await this.visibleEvent(eventId, user.id, client);
      const derivative = (
        await client.query<DerivativeAssetRow>(
          `SELECT da.id, da.bucket, da.file_name, da.storage_key, da.storage_path,
                  da.mime_type, da.byte_size, da.sha256_checksum
           FROM calendar_event_photos p
           JOIN media_assets a ON a.id = p.asset_id
           JOIN media_image_jobs j ON j.source_asset_id = a.id AND j.status = 'READY'
           JOIN media_derivatives d ON d.source_asset_id = a.id AND d.kind = $4
                AND d.source_checksum = a.sha256_checksum
           JOIN media_assets da ON da.id = d.asset_id
           WHERE p.event_id = $1
             AND p.id = $3
             AND p.removed_at IS NULL
             AND a.bucket = 'private-events'
             AND a.quarantine_status = 'CLEAN'
             AND a.retention_status IN ('ACTIVE', 'LEGAL_HOLD')
             AND da.bucket = 'private-derivatives'
             AND da.mime_type = 'image/webp'
             AND da.quarantine_status = 'CLEAN'
             AND da.retention_status IN ('ACTIVE', 'LEGAL_HOLD')
             AND ${NOT_BLOCKED_SQL}
           FOR SHARE OF da`,
          [eventId, user.id, photoId, variant],
        )
      ).rows[0];
      if (!derivative) throw this.unavailable();
      try {
        const buffer = await this.storage.read(derivative, EVENT_PHOTO_MAX_BYTES);
        return { buffer, mimeType: derivative.mime_type };
      } catch (error) {
        if (error instanceof NotFoundException) throw this.unavailable();
        throw error;
      }
    });
  }

  async remove(
    eventIdParam: string,
    photoIdParam: string,
    user: AuthenticatedUser,
  ): Promise<{ success: true }> {
    const eventId = tryUuid(eventIdParam);
    const photoId = tryUuid(photoIdParam);
    if (!eventId || !photoId) throw this.unavailable();

    return this.db.transaction(async (client) => {
      const event = await this.visibleEvent(eventId, user.id, client);
      const row = (
        await client.query<PhotoLockRow>(
          `SELECT id, uploader_user_id, asset_id, removed_at, removed_by
           FROM calendar_event_photos
           WHERE id = $1 AND event_id = $2
           FOR UPDATE`,
          [photoId, eventId],
        )
      ).rows[0];
      if (!row) throw this.unavailable();

      const allowed = event.can_manage || row.uploader_user_id === user.id;
      if (!allowed) {
        const blocked = (
          await client.query(
            `SELECT 1 FROM chat_blocks b
             WHERE (b.blocker_id = $1 AND b.blocked_id = $2)
                OR (b.blocker_id = $2 AND b.blocked_id = $1)
             LIMIT 1`,
            [user.id, row.uploader_user_id],
          )
        ).rows.length > 0;
        if (blocked) throw this.unavailable();
        throw new ForbiddenException('Only the uploader or an event manager may remove this photo');
      }

      if (row.removed_at !== null) {
        return { success: true };
      }

      await client.query(
        `UPDATE calendar_event_photos SET removed_at = NOW(), removed_by = $2 WHERE id = $1 AND removed_at IS NULL`,
        [photoId, user.id],
      );
      await this.audit.recordAuditIntent(
        {
          action: 'EVENT_PHOTO_REMOVED',
          entityType: 'calendar_event',
          entityId: eventId,
          actorId: user.id,
          newValue: { photoId: row.id, assetId: row.asset_id },
        },
        client,
      );
      return { success: true };
    });
  }
}
