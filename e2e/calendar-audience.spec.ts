import {test,expect} from '@playwright/test';
import {API,login,headers} from './helpers/auth';
test('late recurring reminder rows do not move the event creation control',async({page})=>{
 await login(page);
 let release!:()=>void;const gate=new Promise<void>(resolve=>{release=resolve;});
 await page.route('**/calendar/recurrences*',async route=>{
  await gate;
  const items=Array.from({length:12},(_,i)=>({id:`fictional-layout-${i}`,source_ref:`Fictional layout evidence ${i}`,source_date:'2020-01-01',local_time:'09:00',leap_policy:'SKIP_YEAR',state:'WITHDRAWN',version:1,source_event_id:'fictional-source',source_version:1}));
  await route.fulfill({json:{items,nextAfter:null}});
 });
 try{
  await page.goto('/calendar');const create=page.getByRole('button',{name:/Create event/i});await expect(create).toBeEnabled();
  const before=await create.boundingBox();expect(before).not.toBeNull();
  await page.getByRole('button',{name:'Annual reminders',exact:true}).click();
  const reminders=page.getByRole('dialog',{name:'Annual reminders',exact:true});await expect(reminders).toBeVisible();
  release();await expect(reminders.getByRole('region',{name:'Annual recurring reminders'})).toContainText('Fictional layout evidence 11');
  const after=await create.boundingBox();expect(after).not.toBeNull();expect(Math.abs(after!.y-before!.y)).toBeLessThan(1);
  await reminders.getByRole('button',{name:'Close panel',exact:true}).click();await expect(reminders).toHaveCount(0);
  await create.click();const dialog=page.getByRole('dialog',{name:'New calendar event',exact:true});await expect(dialog).toBeVisible();
  await dialog.getByPlaceholder('e.g. Kul Puja BS 2083').fill('Fictional stable calendar creation');
  await expect(dialog.getByPlaceholder('e.g. Kul Puja BS 2083')).toHaveValue('Fictional stable calendar creation');
 }finally{release();await page.unroute('**/calendar/recurrences*');}
});
test('calendar creation waits for restored session before opening the private form',async({page})=>{
 await login(page);
 let release!:()=>void;
 const gate=new Promise<void>(resolve=>{release=resolve;});
 let entered!:()=>void;
 const restoring=new Promise<void>(resolve=>{entered=resolve;});
 await page.route('**/auth/refresh',async route=>{entered();await gate;await route.continue();});
 try{
  await page.goto('/calendar');await restoring;
  const create=page.getByRole('button',{name:/Create event/i});
  await expect(create).toBeDisabled();
  await expect(page.getByRole('dialog',{name:'New calendar event',exact:true})).toHaveCount(0);
  release();await expect(create).toBeEnabled();await create.click();
  const dialog=page.getByRole('dialog',{name:'New calendar event',exact:true});
  await dialog.getByPlaceholder('e.g. Kul Puja BS 2083').fill('Fictional restored-session event');
  await expect(dialog.getByPlaceholder('e.g. Kul Puja BS 2083')).toHaveValue('Fictional restored-session event');
  await page.unroute('**/auth/refresh');
  await page.evaluate(async()=>{await (window as any).__kashyap_refreshSession();});
  await expect(dialog.getByPlaceholder('e.g. Kul Puja BS 2083')).toHaveValue('Fictional restored-session event');
 }finally{release();await page.unroute('**/auth/refresh');}
});
test('same-account token refresh does not disable creation while the event list reloads',async({page})=>{
 await login(page);await page.goto('/calendar');
 const create=page.getByRole('button',{name:/Create event/i});await expect(create).toBeEnabled();
 let release!:()=>void;const gate=new Promise<void>(resolve=>{release=resolve;});
 let entered!:()=>void;const reloading=new Promise<void>(resolve=>{entered=resolve;});
 const eventList=(url:URL)=>url.pathname==='/calendar/events';
 await page.route(eventList,async route=>{entered();await gate;await route.continue();});
 try{
  await page.evaluate(async()=>{localStorage.setItem('kashyap_token_refreshed_at','0');await (window as any).__kashyap_refreshSession();});await reloading;
  await expect(create).toBeEnabled();await create.click();
  const dialog=page.getByRole('dialog',{name:'New calendar event',exact:true});await expect(dialog).toBeVisible();
  await dialog.getByPlaceholder('e.g. Kul Puja BS 2083').fill('Fictional creation during list refresh');
  release();await expect(dialog.getByPlaceholder('e.g. Kul Puja BS 2083')).toHaveValue('Fictional creation during list refresh');
 }finally{release();await page.unroute(eventList);}
});
test('account changes clear private calendar drafts without a page reload',async({page})=>{
 await login(page);await page.goto('/calendar');
 const create=page.getByRole('button',{name:/Create event/i});await expect(create).toBeEnabled();await create.click();
 const dialog=page.getByRole('dialog',{name:'New calendar event',exact:true});await dialog.getByPlaceholder('e.g. Kul Puja BS 2083').fill('Fictional previous-account private draft');
 let release!:()=>void;const gate=new Promise<void>(resolve=>{release=resolve;});
 let entered!:()=>void;const searching=new Promise<void>(resolve=>{entered=resolve;});
 await page.route('**/calendar/invitees?*',async route=>{entered();await gate;await route.fulfill({json:[{userId:'fictional-old-account',name:'Fictional previous-account private recipient'}]});});
 try{
 await dialog.getByRole('textbox',{name:/Search members/}).fill('Fictional');await dialog.getByRole('button',{name:/Search members/}).click();await searching;
 const lateResponse=page.waitForResponse(r=>r.url().includes('/calendar/invitees?'));
 const phone='9800000123';expect((await page.request.post(`${API}/auth/test-clear-cooldown`,{data:{phoneNumber:phone}})).ok()).toBeTruthy();
 const requested=await page.request.post(`${API}/auth/otp/request`,{data:{phoneNumber:phone}});expect(requested.ok()).toBeTruthy();const otpSession=await requested.json();
 const code=await page.request.get(`${API}/auth/test-otp`,{params:{phoneNumber:`+977${phone}`}});expect(code.ok()).toBeTruthy();const {otp}=await code.json();
 const verified=await page.request.post(`${API}/auth/otp/verify`,{data:{otpSessionId:otpSession.otpSessionId,code:otp,deviceInfo:{deviceId:'calendar-switch-fixture',platform:'web',appVersion:'1.0.0'}}});expect(verified.ok()).toBeTruthy();const session=await verified.json();
 await page.evaluate(session=>{
  const generation=crypto.randomUUID();
  const key='kashyap_admin_user',oldValue=localStorage.getItem(key),newValue=JSON.stringify(session.user);
  localStorage.setItem('kashyap_chat_outbox_generation',generation);
  localStorage.setItem(key,newValue);
  window.dispatchEvent(new StorageEvent('storage',{key,oldValue,newValue,storageArea:localStorage}));
  const channel=new BroadcastChannel('kashyap_auth_channel');
  channel.postMessage({type:'TOKEN_REFRESHED',accessToken:session.accessToken,user:session.user,generation,refreshedAt:Date.now()});
  channel.close();
 },session);
 await expect(dialog).toHaveCount(0);await expect(create).toBeEnabled();await create.click();await expect(dialog.getByPlaceholder('e.g. Kul Puja BS 2083')).toHaveValue('');
 release();await (await lateResponse).finished();await page.evaluate(()=>new Promise<void>(resolve=>requestAnimationFrame(()=>requestAnimationFrame(()=>resolve()))));
 await expect(dialog).not.toContainText('Fictional previous-account private recipient');await expect(dialog.getByRole('textbox',{name:/Search members/})).toHaveValue('');
 await expect(page).toHaveURL(/\/calendar$/);
 }finally{release();await page.unroute('**/calendar/invitees?*');}
});
test('organizer previews a generation, invalidates changed criteria and creates an auditable invitation audience',async({page})=>{
 await login(page);
 const profileResponse=await page.request.get(`${API}/profile/me`,{headers:await headers(page)});expect(profileResponse.ok()).toBeTruthy();const profile=await profileResponse.json();
 expect(profile.person.branchId).toBeTruthy();
 await page.goto('/calendar');await page.getByRole('button',{name:/Create event/i}).click();const create=page.getByRole('dialog',{name:'New calendar event',exact:true});
 const title='Fictional audience browser '+Date.now();await create.getByPlaceholder('e.g. Kul Puja BS 2083').fill(title);
 await create.getByRole('combobox',{name:/Date source/}).selectOption('AD');await create.getByLabel(/Gregorian date and time/).fill(new Date(Date.now()+86400000*5).toISOString().slice(0,16));
 // Restrict event visibility separately from the recipient-selection criterion.
 const visibility=create.locator('select').filter({has:page.locator('option[value="PRIVATE"]')});await visibility.selectOption('PRIVATE');
 await create.getByLabel('Invitee selection method',{exact:true}).selectOption('GENERATION');
 await create.getByLabel('Invitation branch',{exact:true}).selectOption(profile.person.branchId);await create.getByLabel('Invitation generation',{exact:true}).fill(String(profile.person.generation));
 await create.getByRole('button',{name:/Preview invitations/}).click();const roster=create.getByRole('region',{name:'Genealogy recipient preview'});await expect(roster).toContainText('Recipient accounts');
 await create.getByLabel('Invitation generation',{exact:true}).fill('100');await expect(roster).toHaveCount(0);await expect(create.getByRole('button',{name:/Confirm and save/})).toHaveCount(0);
 await create.getByLabel('Invitation generation',{exact:true}).fill(String(profile.person.generation));
 const responsePromise=page.waitForResponse(r=>r.url().endsWith('/calendar/events/preview')&&r.request().method()==='POST');
 await create.getByRole('button',{name:/Preview invitations/}).click();const preview=await(await responsePromise).json();expect(preview.recipientCount).toBeGreaterThan(0);await expect(roster).toContainText('Recipient accounts');
 await create.getByRole('button',{name:/Confirm and save/}).click();await expect(page.getByRole('article',{name:title,exact:true})).toBeVisible();
 const events=await page.request.get(`${API}/calendar/events`,{headers:await headers(page)});const event=(await events.json()).find((e:any)=>e.title===title);
 expect(event.invitedUserIds.sort()).toEqual(preview.recipients.map((r:any)=>r.userId).sort());
 const history=await page.request.get(`${API}/calendar/events/${event.id}/history`,{headers:await headers(page)});expect(history.ok()).toBeTruthy();const revisions=await history.json();
 expect(revisions[0].audienceEvidence.previewId).toBe(preview.previewId);expect(revisions[0].audienceEvidence.basis.selection).toEqual({type:'GENERATION',branchId:profile.person.branchId,generation:profile.person.generation});
});
