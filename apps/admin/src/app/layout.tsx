import type { Metadata } from 'next';
import './globals.css';
import { AuthProvider } from '../context/auth-context';
import { AdminShell } from '../components/AdminShell';
import { ConfirmProvider } from '../components/confirm';

export const metadata: Metadata = {
  title: 'Bansaj Administration Portal',
  description: 'Calm family governance, verification, and genealogy administration portal',
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="en">
      <body className="min-h-screen bg-[#FAF8F5] text-[#1F1A17] antialiased">
        <a className="skip-to-content" href="#main-content">
          Skip to main content
        </a>
        <AuthProvider>
          <ConfirmProvider>
            <AdminShell>{children}</AdminShell>
          </ConfirmProvider>
        </AuthProvider>
      </body>
    </html>
  );
}
