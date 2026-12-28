import { build } from 'esbuild';
const result = await build({
  entryPoints: ['tests/property-api.integration.ts'], bundle: true, write: false,
  platform: 'node', format: 'esm', target: 'node22',
  define: { 'import.meta.env': JSON.stringify({ VITE_SUPABASE_URL: 'https://synthetic.invalid', VITE_SUPABASE_PUBLISHABLE_KEY: 'synthetic-public-key' }) },
});
try {
  await import(`data:text/javascript;base64,${Buffer.from(result.outputFiles[0].text).toString('base64')}`);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
