import { BrowserContext, Page, expect } from '@playwright/test';
export const API = process.env.API_BASE || 'http://127.0.0.1:3000';

const tokens = new WeakMap<BrowserContext, string>();
const pending = new WeakMap<BrowserContext, Promise<void>>();
const watching = new WeakSet<BrowserContext>();

export function trackTokens(page: Page) {
  const context = page.context();
  if (watching.has(context)) return;
  watching.add(context);
  context.on('response', (response) => {
    let path: string;
    try { path = new URL(response.url()).pathname; } catch { return; }
    if (!response.ok()) return;
    if (path === '/auth/logout') {
      tokens.delete(context);
      return;
    }
    if (path !== '/auth/otp/verify' && path !== '/auth/email/verify' && path !== '/auth/refresh') return;
    const work = response.json()
      .then((body) => {
        if (typeof body?.accessToken === 'string' && body.accessToken) {
          tokens.set(context, body.accessToken);
        }
      })
      .catch(() => {});
    const previous = pending.get(context);
    pending.set(context, previous ? previous.then(() => work) : work);
  });
}

export async function currentToken(page: Page): Promise<string> {
  const context = page.context();
  trackTokens(page);
  const inflight = pending.get(context);
  if (inflight) await inflight;
  const token = tokens.get(context);
  expect(token).toBeTruthy();
  return token!;
}

export async function login(page:Page, phone='9800000001',next?:string) {
  trackTokens(page);
  const clear=await page.request.post(`${API}/auth/test-clear-cooldown`,{data:{phoneNumber:phone}});expect(clear.ok()).toBeTruthy();
  await page.goto(next==='/cultural'?'/login?next=/cultural':'/login');await page.locator('input[type="tel"]').fill(phone);
  await page.getByRole('button',{name:/Send code/}).click();
  await expect(page.getByText('Verification code',{exact:true})).toBeVisible();
  const response=await page.request.get(`${API}/auth/test-otp`,{params:{phoneNumber:`+977${phone}`}});expect(response.ok()).toBeTruthy();
  const {otp}=await response.json();await page.locator('input[placeholder="6-digit code"]').fill(otp);
  const [verify]=await Promise.all([
    page.waitForResponse((r)=>{
      try{const p=new URL(r.url()).pathname;return p==='/auth/otp/verify'||p==='/auth/email/verify';}catch{return false;}
    }),
    page.getByRole('button',{name:/Verify and sign in/}).click(),
  ]);
  expect(verify.ok()).toBeTruthy();
  const session=await verify.json();
  if(typeof session?.accessToken==='string'&&session.accessToken){
    tokens.set(page.context(),session.accessToken);
  }
  await expect(page.getByRole('button',{name:'Account menu'})).toBeVisible();
}
export async function logoutFromMenu(page:Page) {
  await page.getByRole('button',{name:'Account menu'}).click();
  await page.getByRole('menuitem',{name:'Log out'}).click();
}
export async function headers(page:Page){
  return {Authorization:`Bearer ${await currentToken(page)}`};
}
