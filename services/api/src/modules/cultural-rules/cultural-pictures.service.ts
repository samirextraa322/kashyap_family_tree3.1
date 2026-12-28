import { selectedFamilySql, selectedContentFamilySql } from '../../common/family/request-place';
import { Injectable, BadRequestException, ForbiddenException, NotFoundException, ServiceUnavailableException } from '@nestjs/common';
import { createHash, randomUUID } from 'crypto';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { MediaStorageService } from '../../media/media-storage.service';
import { ImageProcessorService } from '../../media/image-processor.service';
import { ImageDerivativesService } from '../../media/image-derivatives.service';
import { MalwareScannerService, ScanResultStatus } from '../profile';
import type { AuthenticatedUser } from '../auth';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { isWriter, requireWriter } from './cultural-people';
import { CulturalContentService } from './cultural-content.service';

const MAX_BYTES = 5 * 1024 * 1024;
const EXTENSIONS: Record<string, string> = { 'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp' };
const CHOOSE = 'Choose a PNG, JPEG or WebP picture up to 5 MB';

/** Story pictures use the same scan, private storage and derivative path as community pictures. */
@Injectable()
export class CulturalPicturesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly storage: MediaStorageService,
    private readonly scanner: MalwareScannerService,
    private readonly processor: ImageProcessorService,
    private readonly images: ImageDerivativesService,
    private readonly stories: CulturalContentService,
  ) {}

  /** Stores a picture for the writer. It joins a story when a revision naming it is saved. */
  async upload(u: AuthenticatedUser, body: Record<string, unknown>) {
    if (!isWriter(u.roles)) throw new ForbiddenException('Only an admin or a culture historian can add pictures');
    allowedFields(body, ['clientUploadId', 'mimeType', 'dataBase64']);
    const clientUploadId = uuid(body.clientUploadId, 'upload');
    const mimeType = String(body.mimeType);
    const data = body.dataBase64;
    if (!Object.prototype.hasOwnProperty.call(EXTENSIONS, mimeType) || typeof data !== 'string' || !data.length
      || data.length > Math.ceil(MAX_BYTES / 3) * 4 || !/^[A-Za-z0-9+/]*={0,2}$/.test(data)) throw new BadRequestException(CHOOSE);
    const buffer = Buffer.from(data, 'base64');
    if (!buffer.length || buffer.length > MAX_BYTES) throw new BadRequestException(CHOOSE);
    const previous = await this.db.transaction(async (c) => {
      await requireWriter(c, u.id);
      return (await c.query<{ asset_id: string }>(`SELECT asset_id FROM cultural_pictures WHERE uploaded_by=$1 AND client_upload_id=$2${selectedContentFamilySql('family_id')}`, [u.id, clientUploadId])).rows[0];
    });
    if (previous) return { assetId: previous.asset_id };
    const assetId = randomUUID();
    // The community bucket and its file naming: the storage, derivative and inventory code already knows them.
    const fileName = `community_${assetId}.${EXTENSIONS[mimeType]}`;
    const scan = await this.scanner.scanFile(buffer, fileName);
    if (scan.status === ScanResultStatus.INFECTED) throw new BadRequestException('Picture rejected by the safety scan');
    if (scan.status !== ScanResultStatus.CLEAN) throw new ServiceUnavailableException('The safety scan is not available; nothing was uploaded');
    await this.processor.inspect(buffer, mimeType);
    const location = await this.storage.put('private-community', fileName, buffer, mimeType, u.id);
    const stored = { bucket: 'private-community', file_name: fileName, storage_key: fileName, storage_path: location };
    try {
      await this.db.transaction(async (c) => {
        await requireWriter(c, u.id);
        await c.query(
          `INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status,storage_path,scan_evidence)
           VALUES($1,$2,$3,'private-community',$3,$4,$5,$6,TRUE,'CLEAN','ACTIVE',$7,$8)`,
          [assetId, u.id, fileName, mimeType, buffer.length, createHash('sha256').update(buffer).digest('hex'), location, JSON.stringify(scan.evidence)],
        );
        await c.query(`INSERT INTO cultural_pictures(asset_id,client_upload_id,uploaded_by${selectedFamilySql() ? ',family_id' : ''}) VALUES($1,$2,$3${selectedFamilySql() ? `,${selectedFamilySql()}` : ''})`, [assetId, clientUploadId, u.id]);
        await this.images.enqueue(c, assetId);
        await this.audit.recordAuditIntent({ action: 'CULTURAL_PICTURE_ADDED', entityType: 'MEDIA_ASSET', entityId: assetId, actorId: u.id, newValue: { byteSize: buffer.length } }, c);
      });
    } catch (error) {
      // An uncertain COMMIT must not delete possibly linked bytes.
      try {
        if (!(await this.db.query('SELECT id FROM media_assets WHERE id=$1', [assetId])).rows.length) await this.storage.remove(stored);
      } catch { /* best effort */ }
      throw error;
    }
    return { assetId };
  }

  /** The picture on the latest revision, for writers and the chosen checker. */
  async draftPicture(documentId: string, u: AuthenticatedUser, variant = 'display') {
    const asset = await this.db.transaction(async (c) => {
      await this.stories.document(c, documentId, u);
      return (await c.query(
        `SELECT a.* FROM cultural_revisions r JOIN media_assets a ON a.id=r.picture_asset_id
         WHERE r.document_id=$1 AND r.revision=(SELECT max(revision) FROM cultural_revisions WHERE document_id=$1)
           AND a.quarantine_status='CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')`,
        [documentId],
      )).rows[0];
    });
    if (!asset) throw new NotFoundException('Picture not found');
    return this.images.read(asset, variant);
  }

  /** The picture of the published revision only. */
  async publishedPicture(documentId: string, variant = 'display') {
    const asset = (await this.db.query(
      `SELECT a.* FROM cultural_documents d
       JOIN cultural_revisions r ON r.document_id=d.id AND r.revision=d.published_revision AND r.state='PUBLISHED'
       JOIN media_assets a ON a.id=r.picture_asset_id
       WHERE d.id=$1${selectedFamilySql() ? ` AND (d.family_id IS NULL OR d.family_id=${selectedFamilySql()})` : ''} AND a.quarantine_status='CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')`,
      [uuid(documentId)],
    )).rows[0];
    if (!asset) throw new NotFoundException('Picture not found');
    return this.images.read(asset, variant);
  }
}
