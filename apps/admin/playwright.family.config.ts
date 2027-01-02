// CI runs these e2e specs through the root playwright.config.ts; no separate workflow step is required.
import { defineConfig, devices } from '@playwright/test';

export default defineConfig({
  testDir: '../../e2e',
  testMatch: ['several-r15.spec.ts', 'family-admin-rules.spec.ts', 'family-branches-rules.spec.ts', 'family-admin-portal.spec.ts', 'admin-shell.spec.ts', 'admin-queues.spec.ts', 'calendar-create-recovery.spec.ts', 'calendar-management.spec.ts', 'calendar-audience.spec.ts', 'calendar-recurrence.spec.ts', 'culture-editor.spec.ts', 'portal63-tour.spec.ts', 'portal63.spec.ts', 'portal80.spec.ts', 'portal81.spec.ts', 'links84.spec.ts', 'undo86.spec.ts', 'review-33.spec.ts', 'parents92.spec.ts', 'portal108.spec.ts', 'portal109.spec.ts', 'next87.spec.ts'],
  workers: 1,
  fullyParallel: false,
  // Specs that call a live API directly need the Origin a browser would send, as the root config gives it.
  use: { baseURL: 'http://127.0.0.1:3102', ...devices['Desktop Chrome'], extraHTTPHeaders: { Origin: 'http://127.0.0.1:3102' } },
  webServer: process.env.R15_RULES_ONLY === 'true' ? undefined : {
    command: './node_modules/.bin/next start -p 3102',
    cwd: __dirname,
    stdout: 'pipe',
    stderr: 'pipe',
    url: 'http://127.0.0.1:3102/login',
    reuseExistingServer: false,
    env: { NEXT_PUBLIC_API_URL: 'http://127.0.0.1:3000' },
  },
});
