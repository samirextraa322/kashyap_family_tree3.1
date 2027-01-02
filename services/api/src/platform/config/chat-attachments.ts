/** MSG-03: the legacy inline base64 attachment path stays on for older app builds until switched off. */
import { envNotOff } from './env-read';
export function chatInlineAttachmentsEnabled(env: NodeJS.ProcessEnv = process.env): boolean {
  return envNotOff('CHAT_INLINE_ATTACHMENTS_ENABLED', env);
}
