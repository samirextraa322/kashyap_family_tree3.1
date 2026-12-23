/**
 * Hosted admin: ADMIN_API_ORIGIN proxies /backend/* to the API, so the SameSite=Strict refresh cookie is
 * first-party. Build with NEXT_PUBLIC_API_URL=/backend and NEXT_PUBLIC_SOCKET_ORIGIN=<API origin>.
 * Without ADMIN_API_ORIGIN (local, CI, Docker) the browser calls NEXT_PUBLIC_API_URL directly.
 */
const apiOrigin = process.env.ADMIN_API_ORIGIN;
if (apiOrigin && !/^https:\/\/[^/\s@?#]+$/.test(apiOrigin)) {
  throw new Error('ADMIN_API_ORIGIN must be an https origin without a path');
}

/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@kashyap/contracts', '@kashyap/localization', '@kashyap/design-tokens'],
  async rewrites() {
    return apiOrigin ? [{ source: '/backend/:path*', destination: `${apiOrigin}/:path*` }] : [];
  },
}

module.exports = nextConfig
