import {test,expect} from '@playwright/test';
import {API,login,headers} from './helpers/auth';
test('Administrative exact lookup finds accounts and clears old results on missing IDs',async({page})=>{
 await page.context().grantPermissions(['clipboard-read','clipboard-write']);
 await login(page);const me=await page.request.get(`${API}/auth/me`,{headers:await headers(page)});expect(me.ok()).toBeTruthy();const account=await me.json();
 await page.goto('/lookup');await page.getByLabel('Record type').selectOption('USER');await page.getByLabel('Record ID').fill(account.id);
 await page.getByRole('button',{name:/Find exact ID/}).click();const result=page.getByRole('region',{name:'Exact lookup result'});
 await result.getByRole('button',{name:'Copy Account ID',exact:true}).click();await expect.poll(()=>page.evaluate(()=>navigator.clipboard.readText())).toBe(account.id);
 await expect(result).toContainText('Super Admin');await expect(result).not.toContainText(account.phoneNumber);
 await page.getByLabel('Record ID').fill('00000000-0000-4000-8000-000000000001');await expect(result).toHaveCount(0);await page.getByRole('button',{name:/Find exact ID/}).click();await expect(page.getByRole('alert').filter({hasText:'Record not found'})).toContainText('Record not found');await expect(result).toHaveCount(0);
});
