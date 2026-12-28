import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import { createServer } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || 'playwright');
const server = await createServer({ configFile:false, plugins:[{
  name:'offline-property-ports', enforce:'pre', resolveId(source,importer) {
    if (importer?.endsWith('/AdminPropertiesPage.tsx') && source === './propertyApi') return path.resolve('tests/fixtures/property-dialog-api.ts');
    if (source === './LazyPropertyMap') return '\0offline-map';
  }, load(id) { if (id === '\0offline-map') return 'export const PropertyMap = () => null;'; },
},react(),tailwindcss()],server:{host:'127.0.0.1',port:4174,strictPort:true},logLevel:'error' });
await server.listen();
const browser = await chromium.launch({headless:true, ...(process.env.CHROMIUM_PATH ? {executablePath:process.env.CHROMIUM_PATH} : {})});
const results=[]; const errors=[];
try {
  const context=await browser.newContext();
  await context.route('**/*',route => { const u=new URL(route.request().url()); return u.hostname === '127.0.0.1' && u.port === '4174' ? route.continue() : route.abort(); });
  const page=await context.newPage(); page.on('pageerror', e => errors.push(e.message));
  const check=async label => {
    const metrics=await page.locator('dialog[open]').last().evaluate(el => {
      const r=el.getBoundingClientRect(); const footer=el.querySelector('footer')?.getBoundingClientRect();
      return {left:r.left,right:r.right,top:r.top,bottom:r.bottom,width:innerWidth,height:innerHeight,
        overflow:el.scrollWidth>el.clientWidth, footerVisible: !footer || footer.bottom<=innerHeight};
    });
    assert.ok(metrics.left>=0 && metrics.right<=metrics.width+1 && metrics.top>=0 && metrics.bottom<=metrics.height+1,JSON.stringify({label,metrics}));
    assert.equal(metrics.overflow,false,label); assert.equal(metrics.footerVisible,true,label);
  };
  for (const width of [320,375,390,430,768,1024,1440]) for (const dark of [false,true]) {
    await page.setViewportSize({width,height:800});
    await page.goto('http://127.0.0.1:4174/tests/fixtures/property-dialogs.html');
    await page.evaluate(dark => document.documentElement.classList.toggle('dark',dark),dark);
    await page.getByRole('button',{name:'View Property',exact:true}).first().click();
    await check('details');
    await page.getByRole('checkbox',{name:'Show changed sections only'}).check();
    await check('comparison');
    await page.getByRole('button',{name:'Preview property photograph'}).click();
    await check('photo'); await page.keyboard.press('Escape');
    await page.getByRole('button',{name:'Permanently delete',exact:true}).last().click();
    await check('delete');
    const modal=page.locator('dialog[open]').last();
    const submit=modal.getByRole('button',{name:'Permanently delete property',exact:true});
    assert.equal(await submit.isDisabled(),true);
    await modal.getByRole('textbox',{name:/Reason/}).fill('A valid deletion reason for local testing');
    await modal.getByRole('textbox',{name:/Type the exact/}).fill('wrong-code');
    assert.equal(await submit.isDisabled(),true);
    await modal.getByRole('textbox',{name:/Type the exact/}).fill('PG-2026-000001');
    await submit.click(); await modal.getByRole('alert').waitFor();
    assert.equal(await modal.getByRole('textbox',{name:/Type the exact/}).inputValue(),'PG-2026-000001');
    for(let i=0;i<9;i++) { await page.keyboard.press('Tab'); assert.equal(await modal.evaluate(el=>el.contains(document.activeElement)),true); }
    await check('error');
    if(width===390 && !dark) await page.screenshot({path:'docs/property-delete-dialog-mobile.png'});
    await page.keyboard.press('Escape');
    assert.equal(await page.locator('dialog[open]').count(),1);
    results.push({width,dark,details:true,comparison:true,photo:true,deletionValidation:true,focusTrap:true});
  }
  await page.goto('http://127.0.0.1:4174/tests/fixtures/property-dialogs.html');
  await page.getByRole('button',{name:'View Property',exact:true}).last().click();
  for(const action of ['APPROVE','UNDER REVIEW','CORRECTIONS REQUIRED','REJECTED']) {
    await page.getByRole('button',{name:action,exact:true}).click(); await check(action); await page.keyboard.press('Escape');
  }
  await page.keyboard.press('Escape');
  await page.getByRole('button',{name:'View Property',exact:true}).first().click();
  for(const action of ['SUSPENDED','Archive']) {
    await page.locator('dialog[open]').getByRole('button',{name:action,exact:true}).click(); await check(action); await page.keyboard.press('Escape');
  }
  assert.deepEqual(errors,[]);
  await fs.writeFile('docs/property-dialog-validation.json',JSON.stringify({scope:'Offline fixture UI only; no hosted Supabase or R2 calls',results,errors},null,2));
  console.log(`PASS: ${results.length} viewport/theme combinations, all action dialogs, focus trap, validation and retry fields.`);
} finally { await browser.close(); await server.close(); }
