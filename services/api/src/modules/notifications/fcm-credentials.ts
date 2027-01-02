import { createHash, createPrivateKey } from 'crypto';

/** The shape the push key must have. Sends nothing; throws an empty error so no part of the key can be printed. */
export function parseFcmServiceAccount(raw: string) {
  const value = JSON.parse(raw);
  if (value.type !== 'service_account' || typeof value.project_id !== 'string' ||
    /\s/.test(value.project_id) || !/^[a-z][a-z0-9-]{4,61}[a-z0-9]$/.test(value.project_id) ||
    typeof value.client_email !== 'string' || !/^[a-zA-Z0-9._-]+@[a-z0-9-]+\.iam\.gserviceaccount\.com$/.test(value.client_email) ||
    /\s/.test(value.client_email) || typeof value.private_key !== 'string') throw new Error();
  const key = createPrivateKey(value.private_key);
  if (key.asymmetricKeyType !== 'rsa' || (key.asymmetricKeyDetails?.modulusLength || 0)<2048) throw new Error();
  return { project: value.project_id as string, email: value.client_email as string, key,
    fingerprint: createHash('sha256').update(raw).digest('hex') };
}

export function fcmServiceAccountUsable(raw: string): boolean {
  try { parseFcmServiceAccount(raw); return true; } catch { return false; }
}
