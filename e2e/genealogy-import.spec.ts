import { test, expect } from '@playwright/test';
import { login, API, headers } from './helpers/auth';
test('Super Admin stages source data, revalidates after reload and erases payload with retained reports',async({page})=>{
 await login(page);const response=await page.request.get(`${API}/genealogy/branches`,{headers:await headers(page)});expect(response.ok()).toBeTruthy();const branches=await response.json();const branchId=(Array.isArray(branches)?branches:branches.items)[0].id;
 const datasetKey=`FICTIONAL_BROWSER_${Date.now()}`,displayTitle=datasetKey.replace(/_/g,' ').toLowerCase().replace(/^./,c=>c.toUpperCase()),name='काल्पनिक आयात परीक्षण';
 const source={schemaVersion:1,datasetKey,branchId,sourceDescription:'Fictional browser-only source fixture',persons:[{sourceId:'PER-BROWSER-1',nameNepali:name,gender:'UNKNOWN',livingStatus:'LIVING',generation:1,sourceRef:'SRC-BROWSER-1',consent:'PENDING',verification:'VERIFIED',visibility:'PRIVATE'}],parentLinks:[]};
 await page.goto('/imports');
 // An empty list offers the same button a second time; the one at the top is always there.
 await page.getByRole('button',{name:'Upload spreadsheet',exact:true}).first().click();
 const uploadDialog=page.getByRole('dialog',{name:'Upload a family spreadsheet',exact:true});
 await uploadDialog.getByRole('tab',{name:'Advanced JSON',exact:true}).click();
 await uploadDialog.getByLabel('Source JSON').fill(JSON.stringify(source));
 await uploadDialog.getByRole('button',{name:'Upload JSON',exact:true}).click();
 await expect(uploadDialog).toHaveCount(0);
 await expect(page.getByRole('heading',{name:displayTitle,exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Check spreadsheet',exact:true}).click();
 const reports=page.getByRole('region',{name:'Import reports'});
 await expect(page.getByRole('alert').filter({hasText:'needs confirmation that this living person agreed to be added.'})).toBeVisible();
 await expect(reports).toContainText('Run #1');await expect(reports).toContainText('Problems found');
 // A list with problems cannot go on to the family tree.
 await expect(page.getByRole('button',{name:'Send for approval',exact:true})).toHaveCount(0);
 await page.reload();await page.getByRole('button',{name:new RegExp(displayTitle)}).click();
 await expect(reports).toContainText('Run #1');
 await page.getByRole('button',{name:'Check again',exact:true}).click();
 await expect(reports).toContainText('Run #2');
 await expect(reports).toContainText('Run #1');
 await page.getByText('Remove staged copy and reviewer notes',{exact:true}).click();
 await page.getByLabel('Reason',{exact:true}).fill('Fictional browser payload erasure');
 await page.getByLabel('I understand the staged file cannot be restored.',{exact:true}).check();
 await page.getByRole('button',{name:'Remove staged copy',exact:true}).click();
 await expect(page.getByRole('heading',{name:'Family preview',exact:true})).toHaveCount(0);
 await expect(reports).toContainText('Run #2');
 await page.reload();await page.getByRole('button',{name:new RegExp(displayTitle)}).click();
 await expect(page.getByRole('alert').filter({hasText:'Source payload erased'})).toContainText('erased');
 await expect(reports).toContainText('Run #1');
 await expect(reports).toContainText('needs confirmation that this living person agreed to be added.');
 await expect(page.locator('body')).not.toContainText(name);
});
