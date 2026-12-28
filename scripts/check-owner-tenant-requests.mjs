import assert from 'node:assert/strict';
import { createServer } from 'vite';
import react from '@vitejs/plugin-react';
import tailwind from '@tailwindcss/vite';
import { chromium } from '../node_modules/.m43-test-tools/node_modules/playwright-core/index.mjs';

// Isolated UI contract tests ONLY. Synthetic stress inputs never enter the app's
// production data source. All external requests are intercepted or blocked.
const propertyId = '11111111-1111-4111-8111-111111111111';
const makeRows = () => Array.from({ length: 21 }, (_, i) => ({
  id: `22222222-2222-4222-8222-${String(i).padStart(12, '0')}`, propertyId,
  fullName: i === 0 ? '' : `Width test ${i} ${'LongUnbrokenText'.repeat(i === 1 ? 6 : 1)}`,
  propertyName: `Property width ${'LongUnbrokenText'.repeat(4)}`, mobile: '9000000000',
  status: i === 0 || i === 20 ? 'DRAFT' : ['APPROVED', 'PENDING', 'REJECTED', 'APPROVED'][i % 4],
  stayStatus: i % 4 === 3 ? 'ENDED' : i % 4 === 0 ? 'ACTIVE' : null,
  accountStatus: 'Unclaimed', source: 'MANUAL', stayType: 'MONTHLY', joiningDate: '2026-12-23',
  submittedAt: '', createdAt: '2026-12-23',
  terms: { floorName: 'First', roomNumber: '101', bedLabel: 'A', sharingName: 'Double', agreedRent: '100', stayType: 'MONTHLY' },
}));
let rows = makeRows(), listCalls = 0, deleteCalls = 0, failDelete = false;
const server = await createServer({ configFile: false, plugins: [{
  name: 'isolated-owner-requests',
  resolveId(id) { if (id === '/requests-entry') return '\0requests-entry'; },
  load(id) {
    if (id !== '\0requests-entry') return;
    return `import React from 'react';import{createRoot}from'react-dom/client';import{HashRouter}from'react-router-dom';
      import{OwnerTenantManagementPage}from'/src/features/onboarding/OwnerTenantManagement.tsx';
      import'/src/index.css';import'/src/pages/owner/ownerDashboard.css';
      createRoot(document.getElementById('root')).render(React.createElement(HashRouter,null,
        React.createElement('div',{className:'owner-app-shell',style:{height:'100dvh',display:'flex',flexDirection:'column'}},
          React.createElement('header',{style:{padding:'12px',background:'#075b35',color:'white'}},'Isolated UI check'),
          React.createElement('div',{style:{display:'flex',flex:1,minHeight:0}},
            React.createElement('main',{className:'owner-main-scroll owner-onboarding-scroll',style:{flex:1,overflowY:'auto',minHeight:0}},
              React.createElement('div',{style:{padding:'12px',width:'100%',boxSizing:'border-box'}},React.createElement(OwnerTenantManagementPage)))),
          React.createElement('nav',{style:{height:64,display:'grid',gridTemplateColumns:'repeat(5,minmax(0,1fr))'}},...['Home','Properties','Tenants','Finance','Profile'].map(x=>React.createElement('span',{key:x,style:{fontSize:12,textAlign:'center'}},x))))));`;
  },
  configureServer(vite) {
    vite.middlewares.use('/requests-layout', (_req, res) => {
      res.setHeader('Content-Type', 'text/html');
      res.end(`<html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0"><div id="root"></div><script type="module">import R from '/@react-refresh';R.injectIntoGlobalHook(window);window.$RefreshReg$=()=>{};window.$RefreshSig$=()=>type=>type;window.__vite_plugin_react_preamble_installed__=true;</script><script type="module" src="/requests-entry"></script></body></html>`);
    });
  },
}, react(), tailwind()], server: { host: '127.0.0.1', port: 4192, strictPort: true } });
let browser;
try {
  await server.listen();
  browser = await chromium.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: true });
  const page = await browser.newPage({ reducedMotion: 'reduce' });
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (url.hostname === '127.0.0.1') return route.continue();
    const args = route.request().postDataJSON() || {};
    const name = url.pathname.split('/').at(-1);
    const respond = (data, status = 200) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(data) });
    if (name === 'tenant_onboarding_list_v1') {
      listCalls++;
      const f = args.p_filters || {};
      const scoped = rows.filter(r => (!f.propertyId || r.propertyId === f.propertyId) && (!f.search || `${r.fullName} ${r.mobile}`.toLowerCase().includes(f.search.toLowerCase())) && (!f.source || r.source === f.source) && (!f.stayType || r.stayType === f.stayType) && (!f.date || r.joiningDate === f.date));
      const filtered = scoped.filter(r => !f.status || r.status === f.status);
      return respond({ items: filtered.slice(args.p_offset, args.p_offset + args.p_limit), total: filtered.length, counts: { all: scoped.length, pending: scoped.filter(r => r.status === 'PENDING').length, approved: scoped.filter(r => r.status === 'APPROVED').length, rejected: scoped.filter(r => r.status === 'REJECTED').length } });
    }
    if (name === 'owner_delete_tenant_draft_v1') {
      deleteCalls++;
      if (failDelete) return respond({ code: '42501', message: 'Draft not found or access denied' }, 403);
      const row = rows.find(r => r.id === args.p_id);
      assert.equal(row?.status, 'DRAFT'); rows = rows.filter(r => r.id !== args.p_id);
      return respond({ deleted: true, alreadyDeleted: false, mediaCleanupPending: false });
    }
    if (name === 'owner_list_property_summaries_v2') return respond({ items: [{ id: propertyId, propertyName: 'Property width test', approvalStatus: 'APPROVED', photos: [] }], totalCount: 1 });
    if (name === 'get_property_qr_status_v1') return respond([]);
    return route.abort();
  });
  const open = async (query = '') => {
    await page.goto(`http://127.0.0.1:4192/requests-layout#/owner/tenant-onboarding${query}`);
    await page.locator('.owner-tenant-card').first().waitFor();
  };
  const fits = async () => {
    const geometry = await page.evaluate(() => {
      const main = document.querySelector('main');
      return { page: document.documentElement.scrollWidth, width: innerWidth, main: main.scrollWidth, mainWidth: main.clientWidth };
    });
    assert(geometry.page <= geometry.width && geometry.main <= geometry.mainWidth, JSON.stringify(geometry));
  };
  for (const width of [320, 360, 375, 390, 393, 412, 430, 768, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    await open();
    for (const theme of ['light', 'dark']) {
      await page.evaluate(theme => document.documentElement.classList.toggle('dark', theme === 'dark'), theme);
      await fits();
      const toolbar = await page.locator('.owner-onboarding-toolbar-actions a').evaluateAll(es => es.map(e => { const r = e.getBoundingClientRect(); return { width: r.width, top: r.top, right: r.right }; }));
      assert(Math.abs(toolbar[0].width - toolbar[1].width) < 1); assert.equal(toolbar[0].top, toolbar[1].top);
      const tabs = await page.locator('.owner-onboarding-status-tabs button').evaluateAll(es => es.map(e => e.getBoundingClientRect().top));
      assert.equal(tabs[0], tabs[2]); assert.equal(tabs[3], tabs[4]); assert(tabs[3] > tabs[2]);
      const requestsBefore = listCalls;
      await page.getByRole('button', { name: 'Switch to table view' }).click();
      await page.locator('.owner-request-table').waitFor(); await fits(); assert.equal(listCalls, requestsBefore);
      assert.equal(await page.locator('.owner-request-table tbody tr').count(), 20);
      await page.getByRole('button', { name: 'Switch to card view' }).click();
      assert.equal(listCalls, requestsBefore);
      await page.getByRole('button', { name: 'Delete draft: Unfinished draft', exact: true }).click();
      await page.locator('.owner-draft-dialog[open]').waitFor(); await fits(); assert.equal(deleteCalls, 0);
      await page.getByRole('button', { name: 'Cancel', exact: true }).click();
    }
  }
  // Same filters and page survive a view change. No separate table query.
  await page.setViewportSize({ width: 390, height: 844 });
  await open(`?propertyId=${propertyId}&stayType=MONTHLY&source=MANUAL&date=2026-12-23&page=1`);
  await page.waitForFunction(() => document.querySelectorAll('.owner-tenant-card').length === 1);
  assert.equal(await page.locator('.owner-tenant-card').count(), 1);
  const beforeToggle = listCalls, urlBefore = page.url();
  await page.getByRole('button', { name: 'Switch to table view' }).click();
  assert.equal(page.url(), urlBefore); assert.equal(listCalls, beforeToggle);
  // A failed delete keeps the row and dialog; retry only removes after success.
  await page.getByRole('button', { name: /^Delete draft:/ }).click(); failDelete = true;
  await page.getByRole('button', { name: 'Delete Draft', exact: true }).click();
  await page.locator('.owner-draft-dialog [role="alert"]').waitFor();
  assert.equal(await page.locator('tbody tr').count(), 1); assert.equal(deleteCalls, 1);
  failDelete = false;
  await page.getByRole('button', { name: 'Delete Draft', exact: true }).click();
  await page.getByText('Draft deleted successfully.', { exact: true }).waitFor();
  await page.waitForFunction(() => !location.hash.includes('page=1') && document.querySelectorAll('tbody tr').length === 20);
  assert.equal(deleteCalls, 2); assert(page.url().includes('stayType=MONTHLY')); assert(page.url().includes('source=MANUAL'));
  // Search and shared sheet filters apply to both views.
  await page.getByRole('searchbox').fill('Width test 1');
  await page.waitForFunction(() => location.hash.includes('search=Width'));
  await page.locator('.owner-request-table').waitFor();
  const searchUrl = page.url();
  await page.getByRole('button', { name: 'Switch to card view' }).click(); assert.equal(page.url(), searchUrl);
  await page.getByRole('button', { name: 'Filters', exact: true }).click();
  await page.getByLabel('Stay Type', { exact: true }).selectOption('DAILY');
  await page.getByRole('button', { name: 'Apply filters', exact: true }).click();
  await page.getByRole('heading', { name: 'No matching tenant records' }).waitFor();
  assert(page.url().includes('stayType=DAILY'));
  assert.deepEqual(errors, []);
  console.log('PASS: populated cards/table at all requested widths + tablet/desktop, light/dark, shell/table overflow, two filter rows, toggle without refetch/reset, explicit deletion, failure retention/retry, last-page recovery, shared filters. Test-only intercepted data; no hosted calls.');
} finally { await browser?.close(); await server.close(); }
