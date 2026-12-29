import type { Metadata } from 'next';
import { headers } from 'next/headers';
import './globals.css';
import { AuthProvider } from '../context/auth-context';
import { PortalFamilyBoundary } from '../components/PortalFamilyBoundary';
import { AdminShell } from '../components/AdminShell';
import { ConfirmProvider } from '../components/confirm';

export const metadata: Metadata = {
  title: 'Bansaj Administration Portal',
  description: 'Calm family governance, verification, and genealogy administration portal',
};

export default async function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  // Reading request headers opts routes into dynamic rendering so Next.js applies
  // the per-request CSP nonce to its inline scripts rather than serving static HTML.
  await headers();
  return (
    <html lang="en">
      <body className="min-h-screen bg-[#FAF8F5] text-[#1F1A17] antialiased">
        <a className="skip-to-content" href="#main-content">
          Skip to main content
        </a>
        <AuthProvider>
          <ConfirmProvider>
            <PortalFamilyBoundary><AdminShell>{children}</AdminShell></PortalFamilyBoundary>
          </ConfirmProvider>
        </AuthProvider>
      </body>
    </html>
  );
}
