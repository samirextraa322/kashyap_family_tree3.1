/**
 * Hosted admin: ADMIN_API_ORIGIN proxies /backend/* to the API, so the SameSite=Strict refresh cookie is
 * first-party. Build with NEXT_PUBLIC_API_URL=/backend and NEXT_PUBLIC_SOCKET_ORIGIN=<API origin>.
 * Without ADMIN_API_ORIGIN (local, CI, Docker) the browser calls NEXT_PUBLIC_API_URL directly.
 */
const apiOrigin = process.env.ADMIN_API_ORIGIN;
if (process.env.NEXT_PUBLIC_API_URL === '/backend' && !apiOrigin) {
  throw new Error('NEXT_PUBLIC_API_URL=/backend requires ADMIN_API_ORIGIN');
}
if (apiOrigin && !/^https:\/\/[^/\s@?#]+$/.test(apiOrigin)) {
  throw new Error('ADMIN_API_ORIGIN must be an https origin without a path');
}

/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  poweredByHeader: false,
  transpilePackages: ['@kashyap/contracts', '@kashyap/localization', '@kashyap/design-tokens'],
  async headers() {
    // Never shown inside another site's frame, no content-type guessing, no full page addresses sent elsewhere,
    // and powerful browser features disabled. Portal HTML pages also receive a per-request nonce CSP in middleware.ts.
    const base = {
      source: '/:path*',
      headers: [
        { key: 'X-Frame-Options', value: 'DENY' },
        { key: 'X-Content-Type-Options', value: 'nosniff' },
        { key: 'Referrer-Policy', value: 'no-referrer' },
        { key: 'Permissions-Policy', value: 'camera=(), microphone=(), geolocation=(), payment=(), usb=(), browsing-topics=()' },
      ],
    };
    const noindex = (source) => ({
      source,
      headers: [{ key: 'X-Robots-Tag', value: 'noindex, nofollow' }],
    });
    // The public page behind an invitation link (public/join). It is plain files: no portal code runs there.
    const join = {
      source: '/join/:path*',
      headers: [
        { key: 'Content-Security-Policy', value: "default-src 'none'; img-src 'self'; script-src 'self'; style-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" },
        { key: 'Referrer-Policy', value: 'no-referrer' },
        { key: 'X-Robots-Tag', value: 'noindex, nofollow' },
      ],
    };
    return [base, join, noindex('/delete-account'), noindex('/privacy'), noindex('/rules')];
  },
  async rewrites() {
    return [
      { source: '/join', destination: '/join/index.html' },
      ...(apiOrigin ? [{ source: '/backend/:path*', destination: `${apiOrigin}/:path*` }] : []),
    ];
  },
}

module.exports = nextConfig
