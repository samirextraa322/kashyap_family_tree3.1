import { test, expect, Page } from '@playwright/test';
import { API, login, logoutFromMenu, currentToken } from './helpers/auth';

const JWT_RE = /eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/;

async function assertNoTokenInBrowserStorage(page: Page, knownToken?: string) {
  const dump = await page.evaluate(() => {
    const read = (storage: Storage) =>
      Object.fromEntries(Array.from({ length: storage.length }, (_, i) => {
        const key = storage.key(i)!;
        return [key, storage.getItem(key) ?? ''];
      }));
    return { local: read(localStorage), session: read(sessionStorage) };
  });

  for (const [storeName, entries] of [['localStorage', dump.local], ['sessionStorage', dump.session]] as const) {
    expect(entries.kashyap_admin_access_token, `${storeName} must not contain kashyap_admin_access_token`).toBeUndefined();
    expect(entries.kashyap_admin_refresh_token, `${storeName} must not contain kashyap_admin_refresh_token`).toBeUndefined();
    for (const [key, value] of Object.entries(entries)) {
      if (knownToken) {
        expect(value, `${storeName}[${key}] must not contain access token`).not.toContain(knownToken);
      }
      expect(JWT_RE.test(value), `${storeName}[${key}] must not contain a JWT`).toBe(false);
    }
  }
}

function directiveOf(csp: string, name: string): string {
  const match = csp
    .split(';')
    .map((part) => part.trim())
    .find((part) => part === name || part.startsWith(`${name} `));
  return match ?? '';
}

test('localStorage and sessionStorage hold no token after sign-in and reload, and legacy token is removed', async ({ page }) => {
  const legacyToken = 'legacy-token-from-older-version';
  await page.addInitScript((token) => {
    localStorage.setItem('kashyap_admin_access_token', token);
  }, legacyToken);

  await login(page);
  const signInToken = await currentToken(page);
  await assertNoTokenInBrowserStorage(page, signInToken);

  // Confirm reload restores session via refresh without flashing the login form.
  let sawLoginForm = false;
  page.on('framenavigated', (frame) => {
    if (frame === page.mainFrame() && new URL(frame.url()).pathname === '/login') {
      sawLoginForm = true;
    }
  });

  const refreshPromise = page.waitForResponse((r) => {
    try { return new URL(r.url()).pathname === '/auth/refresh'; } catch { return false; }
  });
  await page.reload();
  const refreshResponse = await refreshPromise;
  expect(refreshResponse.status()).toBe(200);
  await expect(page.getByRole('button', { name: 'Account menu' })).toBeVisible();
  expect(sawLoginForm).toBe(false);

  const reloadedToken = await currentToken(page);
  expect(reloadedToken).not.toBe(signInToken);
  await assertNoTokenInBrowserStorage(page, reloadedToken);
  await assertNoTokenInBrowserStorage(page, signInToken);
});

test('two tabs share one refresh request, keep tokens out of storage, and sign out together', async ({ page, context }) => {
  await login(page);
  const page2 = await context.newPage();
  const secondRefresh = page2.waitForResponse((r) => {
    try { return new URL(r.url()).pathname === '/auth/refresh'; } catch { return false; }
  });
  await page2.goto('/');
  expect((await secondRefresh).status()).toBe(200);
  await expect(page2.getByRole('button', { name: 'Account menu' })).toBeVisible();

  await assertNoTokenInBrowserStorage(page);
  await assertNoTokenInBrowserStorage(page2);

  let refreshRequests = 0;
  const countRequest = (req: { url: () => string }) => {
    try {
      if (new URL(req.url()).pathname === '/auth/refresh') refreshRequests += 1;
    } catch {}
  };
  page.on('request', countRequest);
  page2.on('request', countRequest);

  let started = 0;
  let release!: () => void;
  const bothStarted = new Promise<void>((resolve) => { release = resolve; });
  await context.exposeFunction('__twoTabRefreshStarted', () => {
    started += 1;
    if (started === 2) release();
  });
  const holdRefresh = async (route: { continue: () => Promise<void> }) => {
    await bothStarted;
    await route.continue();
  };
  await context.route('**/auth/refresh', holdRefresh);

  const refreshInTab = () => {
    const pending = (window as unknown as { __kashyap_refreshSession: () => Promise<string | null> }).__kashyap_refreshSession();
    void (window as unknown as { __twoTabRefreshStarted: () => Promise<void> }).__twoTabRefreshStarted();
    return pending;
  };

  try {
    const [token1, token2] = await Promise.all([
      page.evaluate(refreshInTab),
      page2.evaluate(refreshInTab),
    ]);
    expect(token1).toBeTruthy();
    expect(token2).toBe(token1);
    expect(refreshRequests).toBe(1);
    await assertNoTokenInBrowserStorage(page, token1!);
    await assertNoTokenInBrowserStorage(page2, token2!);
  } finally {
    await context.unroute('**/auth/refresh', holdRefresh);
  }

  await expect(page.getByRole('button', { name: 'Account menu' })).toBeVisible();
  await expect(page2.getByRole('button', { name: 'Account menu' })).toBeVisible();

  await logoutFromMenu(page);
  await expect(page).toHaveURL(/\/login/);
  await expect(page2).toHaveURL(/\/login/);
  await expect(page2.locator('input[type="tel"]')).toBeVisible();
  await page2.close();
});

test('portal pages send strict security headers and fresh nonce CSP without unsafe-eval or unsafe-inline scripts', async ({ page }) => {
  const cspViolations: string[] = [];
  await page.addInitScript(() => {
    window.addEventListener('securitypolicyviolation', (event) => {
      (window as unknown as { __cspViolations: string[] }).__cspViolations =
        (window as unknown as { __cspViolations?: string[] }).__cspViolations ?? [];
      (window as unknown as { __cspViolations: string[] }).__cspViolations.push(
        `${event.violatedDirective}: ${event.blockedURI}`,
      );
    });
  });

  const firstResponse = await page.goto('/login');
  expect(firstResponse).not.toBeNull();
  const headers1 = firstResponse!.headers();

  expect(headers1['x-content-type-options']).toBe('nosniff');
  expect(headers1['x-frame-options']).toBe('DENY');
  expect(headers1['referrer-policy']).toBe('strict-origin-when-cross-origin');
  expect(headers1['permissions-policy']).toContain('camera=()');
  expect(headers1['permissions-policy']).toContain('microphone=()');
  expect(headers1['permissions-policy']).toContain('geolocation=()');

  const csp1 = headers1['content-security-policy'];
  expect(csp1).toBeTruthy();

  const scriptSrc = directiveOf(csp1, 'script-src');
  const styleSrc = directiveOf(csp1, 'style-src');
  const fontSrc = directiveOf(csp1, 'font-src');
  const imgSrc = directiveOf(csp1, 'img-src');
  const connectSrc = directiveOf(csp1, 'connect-src');
  const apiUrl = new URL(API);
  const wsOrigin = apiUrl.origin.startsWith('https://')
    ? `wss://${apiUrl.origin.slice('https://'.length)}`
    : `ws://${apiUrl.origin.slice('http://'.length)}`;

  const nonceMatch1 = scriptSrc.match(/'nonce-([^']+)'/);
  expect(nonceMatch1).not.toBeNull();
  const nonce1 = nonceMatch1![1];

  expect(directiveOf(csp1, 'default-src')).toBe("default-src 'self'");
  expect(scriptSrc).toContain("'self'");
  expect(scriptSrc).toContain("'strict-dynamic'");
  expect(scriptSrc).not.toContain("'unsafe-eval'");
  expect(scriptSrc).not.toContain("'unsafe-inline'");
  expect(styleSrc).toContain("'self'");
  expect(styleSrc).toContain(`'nonce-${nonce1}'`);
  expect(styleSrc).not.toContain("'unsafe-inline'");
  expect(fontSrc).toBe("font-src 'self'");
  expect(imgSrc).toContain("'self'");
  expect(imgSrc).toContain('blob:');
  expect(imgSrc).toContain('data:');
  expect(connectSrc).toContain("'self'");
  expect(connectSrc).toContain(apiUrl.origin);
  expect(connectSrc).toContain(wsOrigin);
  expect(directiveOf(csp1, 'frame-ancestors')).toBe("frame-ancestors 'none'");
  expect(directiveOf(csp1, 'object-src')).toBe("object-src 'none'");
  expect(directiveOf(csp1, 'base-uri')).toBe("base-uri 'self'");
  expect(directiveOf(csp1, 'form-action')).toBe("form-action 'self'");

  // Every inline script in the initial document must carry the response nonce.
  const unnoncedInlineScripts = await page.evaluate((expectedNonce) => {
    return Array.from(document.querySelectorAll('script'))
      .filter((script) => !script.src && script.nonce !== expectedNonce && script.getAttribute('nonce') !== expectedNonce)
      .map((script) => script.textContent?.slice(0, 80) ?? '');
  }, nonce1);
  expect(unnoncedInlineScripts).toEqual([]);

  const reportedViolations = await page.evaluate(
    () => (window as unknown as { __cspViolations?: string[] }).__cspViolations ?? [],
  );
  cspViolations.push(...reportedViolations);
  expect(cspViolations).toEqual([]);

  // Second request must receive a fresh nonce.
  const secondResponse = await page.goto('/login');
  const csp2 = secondResponse!.headers()['content-security-policy'];
  const nonce2 = directiveOf(csp2, 'script-src').match(/'nonce-([^']+)'/)?.[1];
  expect(nonce2).toBeTruthy();
  expect(nonce2).not.toBe(nonce1);

  // Public /join page keeps its stricter standalone CSP and no-referrer policy.
  const joinResponse = await page.request.get('/join');
  expect(joinResponse.ok()).toBeTruthy();
  expect(joinResponse.headers()['content-security-policy']).toContain("default-src 'none'");
  expect(joinResponse.headers()['content-security-policy']).toContain("frame-ancestors 'none'");
  expect(joinResponse.headers()['referrer-policy']).toBe('no-referrer');
  expect(joinResponse.headers()['x-content-type-options']).toBe('nosniff');
});
