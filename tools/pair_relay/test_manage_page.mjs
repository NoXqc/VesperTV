// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// node tools/pair_relay/test_manage_page.mjs
// Manage on the web's page (manage.html): its math gives the Dart code's
// answers (web_vectors.json, from test/web_manage_crypto_test.dart), every
// language has every text, and it pulls in nothing from outside.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const html = readFileSync(join(here, 'manage.html'), 'utf8').replace(/\r\n/g, '\n');
const vec = JSON.parse(readFileSync(join(here, 'web_vectors.json'), 'utf8'));
const part = (name) => {
  const text = html.split(`/* WEB-${name}-BEGIN */`)[1]?.split(`/* WEB-${name}-END */`)[0];
  assert.ok(text, `${name} is delimited by its BEGIN / END markers`);
  return text;
};
const C = new Function(`${part('CRYPTO')}; return WebCrypto;`)();
const T = new Function(`${part('TEXTS')}; return T;`)();
const app = html.split('/* WEB-TEXTS-END */')[1];

let passed = 0;
async function test(name, fn) {
  try { await fn(); passed++; console.log(`ok - ${name}`); }
  catch (e) { console.error(`FAIL - ${name}\n`, e); process.exitCode = 1; }
}

const mine = C.start(C.unb64(vec.a));
const login = (over = {}) => C.session(mine, { password: vec.password, room: vec.room, sid: vec.sid,
  salt: C.unb64(vec.salt), iterations: vec.iterations, B: C.unb64(vec.B), ...over });

await test('the password gives the Dart numbers', async () => {
  assert.equal(C.b64(mine.A), vec.A);
  const s = await login();
  assert.equal(C.b64(C.pad(s.math.k, 32)), vec.k);
  assert.equal(C.b64(C.pad(s.math.u, 32)), vec.u);
  assert.equal(C.b64(C.pad(s.math.x, 32)), vec.x);
  assert.equal(C.b64(s.math.S), vec.S);
  assert.equal(C.b64(s.pageProof), vec.pageProof);
  assert.equal(C.b64(s.hostProof), vec.hostProof);
});

await test('another password, room or login gives another proof', async () => {
  for (const over of [{ password: vec.password + ' ' }, { room: 'f'.repeat(32) }, { sid: '0'.repeat(32) }]) {
    assert.notEqual(C.b64((await login(over)).pageProof), vec.pageProof);
  }
});

await test('a number that would give the key away is refused', async () => {
  assert.equal(await login({ B: new Uint8Array(256) }), null);
  assert.equal(await login({ B: new Uint8Array(256).fill(255) }), null);
  assert.equal(await login({ B: new Uint8Array(3) }), null);
});

await test('a browser let in before shows its secret', async () => {
  assert.equal(C.b64(await C.browserProof(vec.browserSecret, mine.A)), vec.browserProof);
});

await test('sealed messages open on both sides, only as sent', async () => {
  const s = await login();
  assert.deepEqual(await C.open(s, vec.toPageSealed, vec.toPageNumber), vec.toPage);
  assert.deepEqual(await C.open(s, vec.toHostSealed, vec.toHostNumber, 'c2h'), vec.toHost);
  await assert.rejects(C.open(s, vec.toPageSealed, vec.toPageNumber + 1));
  await assert.rejects(C.open(s, vec.toHostSealed, vec.toHostNumber));
  const mineSealed = await C.seal(s, { m: 'é' }, 7);
  assert.deepEqual(await C.open(s, mineSealed, 7, 'c2h'), { m: 'é' });
});

await test('nine languages, each with every text and its blanks', () => {
  assert.deepEqual(Object.keys(T).sort(), ['de', 'el', 'en', 'es', 'fr', 'it', 'pl', 'pt', 'uk']);
  const blanks = (s) => (s.match(/\{\w+\}/g) || []).sort().join();
  for (const [lang, words] of Object.entries(T)) {
    assert.deepEqual(Object.keys(words).sort(), Object.keys(T.en).sort(), lang);
    for (const key in words) assert.equal(blanks(words[key]), blanks(T.en[key]), `${lang}.${key}`);
  }
});

await test('every text the page asks for exists, and none is left over', () => {
  const quoted = new Set([...app.matchAll(/'(\w+)'/g)].map((m) => m[1]));
  for (const m of app.matchAll(/\bt\('(\w+)'/g)) assert.ok(T.en[m[1]], `t('${m[1]}')`);
  for (const key in T.en) assert.ok(quoted.has(key) || new RegExp(`\\b${key}:`).test(app), `unused: ${key}`);
});

await test('nothing from outside, names never as markup', () => {
  assert.doesNotMatch(html, /<(link|img|iframe|object|embed)\b|<script[^>]+src=|@import|url\(/i);
  assert.doesNotMatch(app, /innerHTML|outerHTML|insertAdjacentHTML|document\.write|\beval\(|new Function/);
  assert.equal((html.match(/<script>/g) || []).length, 1);
  assert.equal((app.match(/https?:\/\//g) || []).filter(Boolean).length <= 4, true);
});

await test('no word on this page is for one shop\'s devices only', () => {
  // The same page serves the App Store build's viewers.
  assert.doesNotMatch(JSON.stringify(T), /android|fire ?tv|google|play store/i);
});

console.log(`${passed} passed`);
