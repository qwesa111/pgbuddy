import fs from 'node:fs/promises';
import assert from 'node:assert/strict';
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || 'playwright');
const browser = await chromium.launch({ headless: true });
const results = [];
const errors = [];
try {
  const context = await browser.newContext();
  // This is an offline UI smoke test: never contact hosted Auth, R2, maps or fonts.
  await context.route('**/*', (route) => {
    const url = new URL(route.request().url());
    return url.hostname === '127.0.0.1' && url.port === '4173' ? route.continue() : route.abort();
  });
  const page = await context.newPage();
  page.on('pageerror', (error) => errors.push(error.message));
  for (const width of [360, 390, 768, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    await page.goto('http://127.0.0.1:4173/#/auth');
    await page.locator('input[type=email]').waitFor();
    const metrics = await page.evaluate(() => ({
      overflow: document.documentElement.scrollWidth > innerWidth,
      js: performance.getEntriesByType('resource').filter((entry) => entry.name.endsWith('.js')).map((entry) => new URL(entry.name).pathname),
    }));
    assert.equal(metrics.overflow, false, `Auth overflow at ${width}`);
    assert.equal(metrics.js.some((name) => /PGFinderContext|demoData|PropertyMap|BarChart|AdminProperties|OwnerProperties/.test(name)), false);
    results.push({ route: '/auth', width, ...metrics });
    if (width === 390) await page.screenshot({ path: 'docs/auth-mobile-smoke.png', fullPage: true });
  }
  for (const path of ['/owner/properties', '/admin/properties', '/tenant/explore']) {
    await page.goto(`http://127.0.0.1:4173/#${path}`);
    await page.waitForURL('**/#/auth');
    results.push({ route: path, unauthenticatedRedirect: 'passed' });
  }
  assert.deepEqual(errors, []);
  await fs.writeFile('docs/browser-smoke-results.json', JSON.stringify({ scope: 'Offline production-build smoke tests. No authenticated or hosted workflows executed.', results, errors }, null, 2));
  console.log(`PASS: ${results.length} offline browser checks; no uncaught errors.`);
} finally { await browser.close(); }
