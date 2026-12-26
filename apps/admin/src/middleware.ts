import { NextRequest, NextResponse } from 'next/server';

const PERMISSIONS_POLICY =
  'camera=(), microphone=(), geolocation=(), payment=(), usb=(), browsing-topics=()';

function createNonce(): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  let binary = '';
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary);
}

function httpOrigin(value: string | undefined): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    if (url.protocol !== 'http:' && url.protocol !== 'https:') return null;
    return url.origin;
  } catch {
    return null;
  }
}

function wsOrigin(origin: string): string {
  return origin.startsWith('https://')
    ? `wss://${origin.slice('https://'.length)}`
    : `ws://${origin.slice('http://'.length)}`;
}

function buildConnectSources(): string {
  const sources = new Set<string>(["'self'"]);
  const apiUrl = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
  const apiOrigin = httpOrigin(apiUrl);
  if (apiOrigin) {
    sources.add(apiOrigin);
    sources.add(wsOrigin(apiOrigin));
  }
  const socketOrigin = httpOrigin(process.env.NEXT_PUBLIC_SOCKET_ORIGIN);
  if (socketOrigin) {
    sources.add(socketOrigin);
    sources.add(wsOrigin(socketOrigin));
  }
  return Array.from(sources).join(' ');
}

function buildCsp(nonce: string): string {
  const isDev = process.env.NODE_ENV === 'development';
  const scriptSrc = isDev
    ? `script-src 'self' 'nonce-${nonce}' 'strict-dynamic' 'unsafe-eval'`
    : `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'`;
  return [
    "default-src 'self'",
    scriptSrc,
    `style-src 'self' 'nonce-${nonce}'`,
    "style-src-attr 'unsafe-inline'",
    "font-src 'self'",
    "img-src 'self' blob: data:",
    `connect-src ${buildConnectSources()}`,
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join('; ');
}

export function middleware(request: NextRequest) {
  const nonce = createNonce();
  const csp = buildCsp(nonce);

  const requestHeaders = new Headers(request.headers);
  requestHeaders.set('x-nonce', nonce);
  requestHeaders.set('Content-Security-Policy', csp);

  const response = NextResponse.next({
    request: { headers: requestHeaders },
  });
  response.headers.set('Content-Security-Policy', csp);
  response.headers.set('X-Frame-Options', 'DENY');
  response.headers.set('X-Content-Type-Options', 'nosniff');
  response.headers.set('Referrer-Policy', 'strict-origin-when-cross-origin');
  response.headers.set('Permissions-Policy', PERMISSIONS_POLICY);
  return response;
}

export const config = {
  matcher: [
    '/((?!backend(?:/|$)|_next/static|_next/image|favicon\\.ico|join(?:/|$)|prepared-articles(?:/|$)|\\.well-known(?:/|$)).*)',
  ],
};
