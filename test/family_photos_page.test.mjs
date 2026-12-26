import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import vm from 'node:vm';

// Family photos > Add pictures from phone (owner, 2026-12-24): the page a
// phone's browser gets from the TV (assets/pair/photos.html). Its encryption
// against node's own, and one press on Send against a TV that is busy, gone,
// full or closed. The picture part needs a browser and isn't here.
const html = fs.readFileSync(new URL('../assets/pair/photos.html', import.meta.url), 'utf8');

function page(strings = {}, lang = 'en') {
  const script = html.match(/<script>([\s\S]*?)<\/script>/)[1]
    .replace('/*VTV_STRINGS*/{}', JSON.stringify(strings))
    .replace("/*VTV_LANG*/'en'", JSON.stringify(lang));
  const context = vm.createContext({TextEncoder, atob, btoa, console});
  vm.runInContext(script + ';globalThis.out = {t, tp, letter, seal, keyOf, Batch, sizeFor, b64u};', context);
  return context.out;
}

function open(key, box, aad) {
  const b = Buffer.from(box);
  const d = crypto.createDecipheriv('chacha20-poly1305', key, b.subarray(0, 12), {authTagLength: 16});
  d.setAAD(Buffer.from(aad), {plaintextLength: b.length - 28});
  d.setAuthTag(b.subarray(b.length - 16));
  return Buffer.concat([d.update(b.subarray(12, b.length - 16)), d.final()]);
}

test('what the page seals is ChaCha20-Poly1305, whatever the size', () => {
  const {seal} = page();
  for (let i = 0; i < 300; i++) {
    const key = crypto.randomBytes(32), nonce = crypto.randomBytes(12);
    // All ones carries furthest.
    const length = i < 140 ? i : crypto.randomInt(5000);
    const plain = i % 3 ? crypto.randomBytes(length) : Buffer.alloc(length, 255);
    const aad = crypto.randomBytes(i % 40);
    const c = crypto.createCipheriv('chacha20-poly1305', key, nonce, {authTagLength: 16});
    c.setAAD(aad, {plaintextLength: length});
    const want = Buffer.concat([nonce, c.update(plain), c.final(), c.getAuthTag()]);
    const cut = crypto.randomInt(length + 1);
    const got = seal(key, nonce, [plain.subarray(0, cut), plain.subarray(cut)], aad);
    assert.deepEqual(Buffer.from(got), want, `round ${i}, ${length} bytes`);
  }
});

test('the largest photo is sealed in a moment', () => {
  const {seal} = page();
  const photo = crypto.randomBytes(1400 * 1024);
  const at = performance.now();
  seal(crypto.randomBytes(32), crypto.randomBytes(12), [photo], Buffer.from('x'));
  const ms = performance.now() - at;
  assert.ok(ms < 250, `${ms} ms`);
  console.log(`# ${ms.toFixed(0)} ms`);
});

test('a letter: its words, then the photo', () => {
  const {letter} = page();
  const key = crypto.randomBytes(32);
  const clear = open(key, letter(key, crypto.randomBytes(12), 'visit', 'photo', {n: 'Zoé'}, Uint8Array.of(9, 8, 7)),
    'vtv-photo/add/visit/photo');
  const end = 2 + clear.readUInt16BE(0);
  assert.deepEqual(JSON.parse(clear.subarray(2, end).toString()), {n: 'Zoé'});
  assert.deepEqual([...clear.subarray(end)], [9, 8, 7]);
});

test('the key comes from the link, a cut one is none', () => {
  const {keyOf, b64u} = page();
  const key = crypto.randomBytes(32);
  assert.deepEqual(Buffer.from(keyOf('#' + b64u(key))), key);
  for (const bad of ['', '#', '#abc', '#' + b64u(key).slice(1), '#' + b64u(key) + 'A', undefined]) {
    assert.equal(keyOf(bad), null);
  }
});

test('one and many, in the languages that have more of them', () => {
  const say = (lang, n) => page({one: '1', many: 'm', 'many#few': 'f'}, lang).tp(n, 'one', 'many');
  assert.deepEqual([0, 1, 2, 5].map(n => say('en', n)), ['m', '1', 'm', 'm']);
  assert.deepEqual([0, 1, 2].map(n => say('fr', n)), ['1', '1', 'm']);
  assert.deepEqual([1, 3, 5, 13, 21, 23].map(n => say('pl', n)), ['1', 'f', 'm', 'm', 'm', 'f']);
  assert.deepEqual([1, 3, 5, 13, 23].map(n => say('uk', n)), ['1', 'f', 'm', 'm', 'f']);
});

test('photos are made smaller, never larger', () => {
  const {sizeFor} = page();
  const size = (w, h) => Object.values(sizeFor(w, h, 1920));
  assert.deepEqual(size(8160, 6120), [1920, 1440]);
  assert.deepEqual(size(3024, 4032), [1440, 1920]);
  assert.deepEqual(size(800, 600), [800, 600]);
  assert.deepEqual(size(9000, 2), [1920, 1]);
});

/** One press on Send with [names]; [tv] answers each request. */
function sending(names, tv) {
  const {Batch} = page();
  let clock = 0, ids = 0, making = 0;
  const sent = [], states = [];
  const batch = new Batch({
    files: names.map(name => ({name})),
    name: 'Anna', phone: 'phone-id',
    id: () => 'id-' + ++ids,
    make: async f => {
      assert.equal(++making, 1, 'two photos are made at once');
      await null;
      making--;
      if (f.name.endsWith('.HEIC')) throw new Error('no');
      return Uint8Array.of(names.indexOf(f.name));
    },
    now: () => clock,
    wait: async ms => { clock += ms; },
    post: async (what, words, photo) => {
      clock += 100;
      sent.push({what, words: {...words}, photo: photo && photo[0]});
      return tv(sent.length, words, what);
    },
    onChange: b => states.push(b.state),
    onPhoto: () => {},
  });
  return {batch, sent, states};
}
const ok = r => ({status: 200, answer: {r}});
const names = n => Array.from({length: n}, (_, i) => `IMG_${i}.jpg`);
/** What came over from the page's own realm. */
const plain = v => JSON.parse(JSON.stringify(v));

test('many photos: one after another, the TV hears how many are left', async () => {
  const {batch, sent} = sending(names(5), () => ok('saved'));
  await batch.run();
  assert.equal(batch.state, 'done');
  assert.equal(batch.count('in'), 5);
  assert.deepEqual(sent.map(s => s.photo), [0, 1, 2, 3, 4, undefined]);
  assert.deepEqual(sent.map(s => s.words.l), [4, 3, 2, 1, 0, 0]);
  assert.deepEqual(new Set(sent.map(s => s.words.b)).size, 1);
  assert.ok(sent.every(s => s.words.c === 5 && s.words.n === 'Anna' && s.words.s === 'phone-id'));
});

test('one this browser can\'t read is named, the rest goes on', async () => {
  const {batch, sent} = sending(['a.jpg', 'b.HEIC', 'c.jpg', 'd.HEIC'], () => ok('saved'));
  await batch.run();
  assert.deepEqual(plain(batch.names('unread')), ['b.HEIC', 'd.HEIC']);
  assert.equal(batch.count('in'), 2);
  assert.deepEqual(plain(sent.at(-1).words), {n: 'Anna', s: 'phone-id', b: batch.id, c: 4, l: 0, x: 2});
});

test('a short cut: the same photo again, with the same id', async () => {
  const {batch, sent, states} = sending(names(3), n => (n >= 2 && n <= 5 ? {status: 0} : ok(n === 6 ? 'duplicate' : 'saved')));
  await batch.run();
  assert.equal(batch.count('in'), 3);
  assert.ok(states.includes('lost'));
  assert.equal(batch.state, 'done');
  assert.equal(new Set(sent.slice(1, 6).map(s => s.words.i)).size, 1);
  assert.equal(new Set(sent.map(s => s.words.i).filter(Boolean)).size, 3);
});

test('a TV that stays away: which ones are missing, then only those', async () => {
  let away = true;
  const {batch, sent} = sending(names(4), n => (away && n >= 3 ? {status: 0} : ok('saved')));
  await batch.run();
  assert.equal(batch.state, 'gone');
  assert.deepEqual(plain(batch.names('wait')), ['IMG_2.jpg', 'IMG_3.jpg']);
  away = false;
  const before = sent.length;
  await batch.run();
  assert.equal(batch.state, 'done');
  assert.deepEqual(sent.slice(before).map(s => s.photo), [2, 3, undefined]);
});

test('a busy TV is waited for; a full album and an ended code stop it', async () => {
  const busy = sending(names(2), n => (n === 1 ? {status: 503} : n === 2 ? {status: 429} : ok('saved')));
  await busy.batch.run();
  assert.equal(busy.batch.count('in'), 2);

  const full = sending(names(5), n => ok(n < 3 ? 'saved' : 'full'));
  await full.batch.run();
  assert.equal(full.batch.state, 'full');
  assert.equal(full.batch.count('wait'), 3);
  // Nothing more comes: the TV doesn't wait for them.
  assert.deepEqual([full.sent.length, full.sent.at(-1).what, full.sent.at(-1).words.l], [4, 'hello', 0]);

  for (const status of [410, 404, 403]) {
    const ended = sending(names(3), n => (n === 2 ? {status} : ok('saved')));
    await ended.batch.run();
    assert.equal(ended.batch.state, 'ended');
    assert.deepEqual(plain(ended.batch.names('wait')), ['IMG_1.jpg', 'IMG_2.jpg']);
    assert.equal(ended.sent.length, 2);
  }
});

test('a photo the TV can\'t save is named', async () => {
  const {batch} = sending(names(3), n => (n === 1 ? {status: 413} : ok(n === 2 ? 'failed' : 'saved')));
  await batch.run();
  assert.deepEqual(plain(batch.names('unsaved')), ['IMG_0.jpg', 'IMG_1.jpg']);
  assert.equal(batch.state, 'done');
});
