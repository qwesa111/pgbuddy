import assert from 'node:assert/strict';
import { normalizePublicAppUrl, publicAppUrl, PUBLIC_APP_URL } from '../src/lib/appUrl';

const vercelUrl = 'https://pgbuddys-285qo5krt-freelancer-ab73.vercel.app';

assert.equal(PUBLIC_APP_URL, vercelUrl);
assert.equal(normalizePublicAppUrl(`${vercelUrl}///`), vercelUrl);
assert.equal(publicAppUrl('/auth?mode=register&role=owner&ref=AB12', `${vercelUrl}/`),
  `${vercelUrl}/#/auth?mode=register&role=owner&ref=AB12`);
assert.equal(publicAppUrl('#/join-pg/0123456789abcdef0123456789abcdef', vercelUrl),
  `${vercelUrl}/#/join-pg/0123456789abcdef0123456789abcdef`);
assert.equal(publicAppUrl('/auth'), `${vercelUrl}/#/auth`);
assert.throws(() => normalizePublicAppUrl('http://pgbuddy.example'));
console.log('Application URL routing tests passed.');
