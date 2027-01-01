import { expect, test } from '@playwright/test';

// The portal's sign-in by email and password. The answers are made up here; the server's own part is tested in
// services/api/test/password-auth.integration.spec.ts.
const PORTAL = `http://127.0.0.1:${process.env.ADMIN_PORT || '3002'}`;
const cors = {
  'access-control-allow-origin': PORTAL, 'access-control-allow-credentials': 'true',
  'access-control-allow-headers': '*, content-type, authorization', 'access-control-allow-methods': '*',
};

test('signs in with email and password, says plainly what went wrong, and offers a code instead', async ({ page }) => {
  const sent: unknown[] = [];
  let status = 401;
  await page.route('**/auth/refresh', (route) => route.fulfill({ status: 401, headers: cors, json: { message: 'no session' } }));
  await page.route('**/auth/email/password/web-login', (route) => {
    if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers: cors });
    sent.push(route.request().postDataJSON());
    return route.fulfill({ status, headers: cors, json: status === 200
      ? { accessToken: 'made-up', expiresInSeconds: 900, user: { id: 'made-up', phoneNumber: '', roles: ['REGISTERED_USER'], isActive: true } }
      : { message: 'Email or password is incorrect' } });
  });
  await page.goto(`${PORTAL}/login`);
  // Hosted portals open on email; elsewhere the mobile number comes first.
  const byEmail = page.getByRole('button', { name: 'Continue with email', exact: true });
  if (await byEmail.count()) await byEmail.click();

  const signIn = page.getByRole('button', { name: 'Sign in', exact: true });
  await expect(signIn).toBeDisabled();
  await page.getByLabel('Email address', { exact: true }).fill('made.up@example.org');
  const password = page.getByLabel('Password', { exact: true });
  await password.fill('wrong-lantern-1');
  await expect(password).toHaveAttribute('type', 'password');
  await page.getByRole('button', { name: 'Show password', exact: true }).click();
  await expect(password).toHaveAttribute('type', 'text');
  await signIn.click();
  await expect(page.getByText('The email or password is not right.', { exact: false })).toBeVisible();
  expect(sent).toEqual([{ email: 'made.up@example.org', password: 'wrong-lantern-1' }]);

  status = 429;
  await signIn.click();
  await expect(page.getByText('Too many tries.', { exact: false })).toBeVisible();

  // A right password lets in only the people the portal is for.
  status = 200;
  await signIn.click();
  await expect(page.getByRole('heading', { name: 'Access denied', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Try another account', exact: true }).click();
  await expect(password).toHaveValue('');

  await page.getByRole('button', { name: 'Email me a code instead', exact: true }).click();
  await expect(password).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Send code', exact: true })).toBeVisible();
});
