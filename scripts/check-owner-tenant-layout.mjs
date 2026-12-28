import assert from 'node:assert/strict';
import { createServer } from 'vite';
import react from '@vitejs/plugin-react';
import tailwind from '@tailwindcss/vite';
import { chromium } from '../node_modules/.m43-test-tools/node_modules/playwright-core/index.mjs';

// Layout-only checks: no tenant fixtures, fabricated records, or hosted calls.
const server = await createServer({ configFile: false, plugins: [{
  name: 'owner-tenant-layout-check',
  resolveId(id) { if (id === '/owner-layout-entry') return '\0owner-layout-entry'; },
  load(id) {
    if (id !== '\0owner-layout-entry') return;
    return `import React from 'react';
      import {createRoot} from 'react-dom/client';
      import {MemoryRouter} from 'react-router-dom';
      import {OwnerTenantActionSheet} from '/src/features/onboarding/OwnerTenantActionSheet.tsx';
      import {OwnerTenantManagementPage} from '/src/features/onboarding/OwnerTenantManagement.tsx';
      import '/src/index.css';
      import '/src/features/onboarding/onboarding.css';
      import '/src/features/onboarding/ownerTenantManagement.css';
      const params = new URLSearchParams(location.search);
      document.documentElement.classList.toggle('dark', params.has('dark'));
      const action = params.get('action');
      function Preview() {
        const [open,setOpen] = React.useState(true);
        return action ? React.createElement(OwnerTenantActionSheet, {preview: open ? {action,name:'',property:'',terms:null} : null,onClose:()=>setOpen(false)})
          : React.createElement(MemoryRouter,{initialEntries:['/owner/tenant-onboarding']},React.createElement(OwnerTenantManagementPage));
      }
      createRoot(document.getElementById('root')).render(React.createElement(Preview));`;
  },
  configureServer(vite) {
    vite.middlewares.use('/owner-layout', (_req, res) => {
      res.setHeader('Content-Type', 'text/html');
      res.end(`<html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0;padding:12px"><div id="root"></div><script type="module">import RefreshRuntime from '/@react-refresh';RefreshRuntime.injectIntoGlobalHook(window);window.$RefreshReg$=()=>{};window.$RefreshSig$=()=>type=>type;window.__vite_plugin_react_preamble_installed__=true;</script><script type="module" src="/owner-layout-entry"></script></body></html>`);
    });
  },
}, react(), tailwind()], server: { host: '127.0.0.1', port: 4191, strictPort: true } });
let browser;
try {
  await server.listen();
  browser = await chromium.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: true });
  const page = await browser.newPage({ reducedMotion: 'reduce' });
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.route('**/*', route => new URL(route.request().url()).hostname === '127.0.0.1' ? route.continue() : route.abort());
  for (const width of [320, 360, 375, 390, 393, 412, 430, 768, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    for (const theme of ['light', 'dark']) {
      for (const action of ['rent', 'transfer']) {
        await page.goto(`http://127.0.0.1:4191/owner-layout?action=${action}&${theme}`);
        await page.locator('.owner-action-sheet').waitFor();
        assert.equal(await page.locator('.owner-action-sheet button:disabled').count(), 1);
        assert(await page.getByRole('status').innerText());
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${width}/${theme}/${action} overflow`);
        const controls = await page.locator('.owner-action-sheet button').evaluateAll(elements => elements.map(element => element.getBoundingClientRect().height));
        assert(controls.every(height => height >= 44), '44px action targets');
        await page.keyboard.press('Escape');
        assert.equal(await page.getByRole('dialog').count(), 0);
      }
      await page.goto(`http://127.0.0.1:4191/owner-layout?${theme}`);
      await page.locator('.owner-onboarding-toolbar-actions').waitFor();
      const geometry = await page.locator('.owner-onboarding-toolbar-actions a').evaluateAll(elements => elements.map(element => {
        const r = element.getBoundingClientRect(); return { width: r.width, top: r.top, height: r.height };
      }));
      assert(Math.abs(geometry[0].width - geometry[1].width) < 1, 'equal primary action widths');
      assert.equal(geometry[0].top, geometry[1].top, 'primary actions share one row');
      const overflow = await page.evaluate(() => ({ width: innerWidth, page: document.documentElement.scrollWidth, elements: [...document.querySelectorAll('body *')].filter(e => e.getBoundingClientRect().right > innerWidth + 1).map(e => e.className).slice(0, 8) }));
      assert(overflow.page <= overflow.width, `${width}/${theme} list overflow: ${JSON.stringify(overflow)}`);
      await page.getByRole('button', { name: 'Filters', exact: true }).click();
      await page.getByRole('dialog').waitFor();
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${width}/${theme} filter overflow`);
    }
  }
  assert.deepEqual(errors, []);
  console.log('PASS: 7 requested mobile widths, tablet and desktop; light/dark; equal toolbar actions; list loading/error shell and filters; unavailable sheets; disabled confirmations; 44px actions; Escape. No hosted calls or tenant fixtures.');
} finally { await browser?.close(); await server.close(); }
