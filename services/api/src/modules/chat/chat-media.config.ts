import { envOn } from '../../platform/config/env-read';

type Name = 'CHAT_LIVEKIT_URL' | 'CHAT_LIVEKIT_API_KEY' | 'CHAT_LIVEKIT_API_SECRET';

/** Which call-media settings are unusable; none when call media is not set up at all. Used at start and per call. */
export function liveKitProblems(env: NodeJS.ProcessEnv): Name[] {
  if (!env.CHAT_LIVEKIT_URL && !env.CHAT_LIVEKIT_API_KEY && !env.CHAT_LIVEKIT_API_SECRET && !envOn('CHAT_MEDIA_ENABLED', env)) return [];
  const problems: Name[] = [];
  let url: URL | undefined;
  try { url = new URL(env.CHAT_LIVEKIT_URL ?? ''); } catch { /* reported below */ }
  if (!url || url.protocol !== 'wss:' || !url.hostname.endsWith('.livekit.cloud') ||
    url.username || url.password || url.search || url.hash || url.pathname !== '/' || url.port) problems.push('CHAT_LIVEKIT_URL');
  if (!env.CHAT_LIVEKIT_API_KEY) problems.push('CHAT_LIVEKIT_API_KEY');
  if (!env.CHAT_LIVEKIT_API_SECRET || env.CHAT_LIVEKIT_API_SECRET.length < 32) problems.push('CHAT_LIVEKIT_API_SECRET');
  return problems;
}
