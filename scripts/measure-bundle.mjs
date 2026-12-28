import fs from 'node:fs';
import { gzipSync } from 'node:zlib';

const manifest = JSON.parse(fs.readFileSync('dist/.vite/manifest.json', 'utf8'));
function measure(roots) {
  const seen = new Set();
  function visit(key) {
    if (seen.has(key)) return;
    if (!manifest[key]) throw new Error(`Missing manifest entry: ${key}`);
    seen.add(key);
    (manifest[key].imports ?? []).forEach(visit);
  }
  roots.forEach(visit);
  const files = [...seen].map((key) => manifest[key].file).filter((file) => file.endsWith('.js'));
  return {
    files,
    rawBytes: files.reduce((sum, file) => sum + fs.statSync(`dist/${file}`).size, 0),
    gzipBytes: files.reduce((sum, file) => sum + gzipSync(fs.readFileSync(`dist/${file}`)).length, 0),
  };
}
const report = {
  method: 'Vite manifest static import closure; gzip per resource, Node default compression. Excludes CSS, images and network headers. Not a browser timing.',
  entry: measure(['index.html']),
  auth: measure(['index.html', 'src/pages/public/AuthPage.tsx']),
  ownerProperties: measure(['index.html', 'src/layouts/DashboardShell.tsx', 'src/features/properties/OwnerPropertiesPage.tsx']),
};
if (process.argv[2]) fs.writeFileSync(process.argv[2], JSON.stringify(report, null, 2) + '\n');
console.log(JSON.stringify(report, null, 2));
