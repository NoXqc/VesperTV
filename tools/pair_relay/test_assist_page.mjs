// node tools/pair_relay/test_assist_page.mjs
// Remote assistance's web helper page (assist.html): its WebCrypto block gives
// the Dart code's answers (vectors from test/assist_web_vectors_test.dart),
// its key list is the Dart side's allowed list, and it pulls in nothing from
// outside (the relay's CSP allows only the page's own inline script / style).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const html = readFileSync(join(here, 'assist.html'), 'utf8');
const vec = JSON.parse(readFileSync(join(here, 'assist_vectors.json'), 'utf8'));

const block = html.split('/* ASSIST-CRYPTO-BEGIN */')[1]?.split('/* ASSIST-CRYPTO-END */')[0];
assert.ok(block, 'the crypto block is delimited by its BEGIN / END markers');
const C = new Function(`${block}; return AssistCrypto;`)();

const hex = (b) => C.bytesToHex(b);
const subtle = globalThis.crypto.subtle;
let passed = 0;
async function test(name, fn) {
  try { await fn(); passed++; console.log(`ok - ${name}`); }
  catch (e) { console.error(`FAIL - ${name}\n`, e); process.exitCode = 1; }
}

// A private key from a 32-byte seed (WebCrypto only imports PKCS8).
async function privateFrom(seedHex) {
  const prefix = C.hexToBytes('302e020100300506032b656e04220420');
  const pkcs8 = new Uint8Array([...prefix, ...C.hexToBytes(seedHex)]);
  return subtle.importKey('pkcs8', pkcs8, { name: 'X25519' }, true, ['deriveBits']);
}
async function publicOf(priv) {
  const jwk = await subtle.exportKey('jwk', priv);
  return jwk.x; // base64url, no padding
}

await test('this runtime has X25519 (the page says so when a browser has not)', async () => {
  assert.equal(await C.supported(), true);
});

await test('the seeds give the Dart public keys', async () => {
  assert.equal(await publicOf(await privateFrom(vec.helperSeed)), vec.helperPublic);
  assert.equal(await publicOf(await privateFrom(vec.hostSeed)), vec.hostPublic);
});

await test('helper side: same key and check number as the Dart code', async () => {
  const priv = await privateFrom(vec.helperSeed);
  const s = await C.deriveSession(priv, C.unb64u(vec.hostPublic), vec.sid);
  assert.equal(hex(s.raw), vec.sharedKey);
  assert.equal(s.check, vec.check);
  assert.match(s.check, /^\d{4}$/);
});

await test('host side derives the same key (both ends agree)', async () => {
  const priv = await privateFrom(vec.hostSeed);
  const s = await C.deriveSession(priv, C.unb64u(vec.helperPublic), vec.sid);
  assert.equal(hex(s.raw), vec.sharedKey);
  assert.equal(s.check, vec.check);
});

await test('another session id gives another key', async () => {
  const priv = await privateFrom(vec.helperSeed);
  const s = await C.deriveSession(priv, C.unb64u(vec.hostPublic), 'f'.repeat(32));
  assert.notEqual(hex(s.raw), vec.sharedKey);
});

await test('seals what the helper sends exactly like Dart (fixed nonce)', async () => {
  const priv = await privateFrom(vec.helperSeed);
  const s = await C.deriveSession(priv, C.unb64u(vec.hostPublic), vec.sid);
  const sealed = await C.seal(s, new TextEncoder().encode(vec.c2h.plain), 'c2h', C.hexToBytes(vec.c2h.nonce));
  assert.equal(C.b64u(sealed), vec.c2h.sealed);
});

await test("opens what the host sealed (Dart's bytes), only in its direction", async () => {
  const priv = await privateFrom(vec.helperSeed);
  const s = await C.deriveSession(priv, C.unb64u(vec.hostPublic), vec.sid);
  const sealed = C.unb64u(vec.h2c.sealed);
  assert.equal(new TextDecoder().decode(await C.open(s, sealed, 'h2c')), vec.h2c.plain);
  assert.deepEqual(await C.openJson(s, sealed, 'h2c'),
    { t: 'hello', name: 'Salon de Mamie é', check: '0000' });
  assert.equal(await C.open(s, sealed, 'c2h'), null, 'replayed the other way');
  const bad = sealed.slice();
  bad[20] ^= 1;
  assert.equal(await C.open(s, bad, 'h2c'), null, 'damaged');
  assert.equal(await C.open(s, sealed.slice(0, 20), 'h2c'), null, 'too short');
});

await test('a fresh pair round-trips with a random nonce', async () => {
  const a = await C.generateKeys();
  const b = await C.generateKeys();
  assert.equal(a.pub.length, 32);
  const sa = await C.deriveSession(a.priv, b.pub, vec.sid);
  const sb = await C.deriveSession(b.priv, a.pub, vec.sid);
  assert.equal(sa.check, sb.check);
  const one = await C.sealJson(sa, { t: 'key', code: 19, hold: 0 }, 'c2h');
  const two = await C.sealJson(sa, { t: 'key', code: 19, hold: 0 }, 'c2h');
  assert.notEqual(C.b64u(one), C.b64u(two), 'a new nonce each time');
  assert.deepEqual(await C.openJson(sb, one, 'c2h'), { t: 'key', code: 19, hold: 0 });
});

await test("the page's key list is the Dart side's allowed list", () => {
  const dart = readFileSync(join(here, '..', '..', 'lib', 'services', 'remote_assist', 'assist_crypto.dart'), 'utf8');
  const cls = dart.split('abstract final class AssistKeyCodes')[1].split('/// Quick actions')[0];
  const codes = new Set([...cls.matchAll(/\b[a-zA-Z]+ = (\d+)/g)].map((m) => Number(m[1])));
  for (let d = 7; d <= 16; d++) codes.add(d); // digits = [7, ..., 16]
  const page = html.match(/const KEYS = new Set\(\[([^\]]+)\]\)/)[1].split(',').map((n) => Number(n.trim()));
  assert.deepEqual([...new Set(page)].sort((a, b) => a - b), [...codes].sort((a, b) => a - b));
  // every pad button sends a code the host accepts
  for (const m of html.matchAll(/data-key="(\d+)"/g)) assert.ok(codes.has(Number(m[1])), `button ${m[1]}`);
});

await test('nothing comes from outside the page (CSP: inline only, same origin)', () => {
  assert.ok(!/<script[^>]*\ssrc=/i.test(html), 'no external script');
  assert.ok(!/<link\b/i.test(html), 'no link (fonts, styles, icons)');
  const css = html.split('<style>')[1].split('</style>')[0];
  assert.ok(!/@import|url\(/i.test(css), 'no CSS import / url()');
  assert.ok(!/<img[^>]*\ssrc=/i.test(html), 'no picture source in the markup');
  const code = html.replace(/<!--[\s\S]*?-->/g, '');
  assert.ok(!/https?:\/\//i.test(code), 'no absolute address in the code');
  for (const m of code.matchAll(/'(\/api\/assist\/[^']*)'/g)) assert.ok(m[1].startsWith('/api/assist/'));
});

await test('the relay calls match the spec (route names, app header)', () => {
  for (const r of ["'/api/assist/join'", "'/poll?after='", "'/frame?after='", "'/send'", "'/end'"]) {
    assert.ok(html.includes(r) || html.includes(r.replace(/'/g, '')), r);
  }
  assert.ok(html.includes("'X-VesperTV-App': '1'"));
  assert.ok(html.includes("'X-Assist-Token'"));
  assert.ok(html.includes('X-Assist-Seq'));
});

await test('a click is mapped to the fitted picture; the wheel counts notches', () => {
  const block = html.split('/* ASSIST-POINTER-BEGIN */')[1]?.split('/* ASSIST-POINTER-END */')[0];
  assert.ok(block, 'the pointer block is delimited by its BEGIN / END markers');
  const P = new Function(`${block}; return P;`)();
  // Wider than the picture: bars left and right.
  assert.deepEqual(P.fraction(600, 450, 2000, 900, 960, 540), { x: 0.25, y: 0.5 });
  assert.equal(P.fraction(100, 450, 2000, 900, 960, 540), null);
  // Taller: bars above and below.
  assert.deepEqual(P.fraction(480, 300, 960, 600, 960, 540), { x: 0.5, y: 0.5 });
  assert.equal(P.fraction(480, 10, 960, 600, 960, 540), null);
  assert.equal(P.fraction(0, 0, 0, 0, 960, 540), null);
  assert.deepEqual([P.holdFor(40), P.holdFor(550), P.holdFor(900), P.holdFor(99999)], [0, 700, 900, 5000]);
  const w = P.wheel();
  assert.equal(w(100, 0), 1);
  assert.equal(w(-100, 0), -1);
  assert.equal(w(53, 0), 1);
  assert.equal(w(3, 1), 1, 'Firefox: a notch in lines');
  assert.equal(w(5000, 0), 10);
  assert.deepEqual([w(15, 0), w(15, 0), w(15, 0)], [0, 0, 1], 'a trackpad adds up');
});

console.log(`${passed} passed`);
