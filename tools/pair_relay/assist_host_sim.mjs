// node tools/pair_relay/assist_host_sim.mjs http://127.0.0.1:8099
// A stand-in for Mom's box, to try the web helper page (assist.html) against a
// local relay: opens a session, prints the code, accepts the helper after 2 s,
// sends a test picture + status, prints what the helper presses, answers the
// quick actions. Dev tool only; uses the page's own WebCrypto block.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const html = readFileSync(join(here, 'assist.html'), 'utf8');
const block = html.split('/* ASSIST-CRYPTO-BEGIN */')[1].split('/* ASSIST-CRYPTO-END */')[0];
const C = new Function(`${block}; return AssistCrypto;`)();
const base = process.argv[2] || 'http://127.0.0.1:8099';
const H = { 'X-VesperTV-App': '1' };

// A tiny JPEG (a gold 8x8 block), enough to see a picture arrive.
const JPG = '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/yQALCAAIAAgBAREA/8wABgAQEAX/2gAIAQEAAD8A0n//2Q==';

const keys = await C.generateKeys();
let r = await fetch(`${base}/api/assist/open`, {
  method: 'POST', headers: { ...H, 'content-type': 'application/json' },
  body: JSON.stringify({ pk: C.b64u(keys.pub) }),
});
const open = await r.json();
console.log(`CODE ${open.code}  sid ${open.sid}`);
const auth = { ...H, 'X-Assist-Token': open.token };
let seal = null, after = 0, sent = false;

async function sendMsg(obj) {
  const body = await C.sealJson(seal, obj, 'h2c');
  await fetch(`${base}/api/assist/${open.sid}/send`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/octet-stream' }, body,
  });
}
async function frames() {
  for (let n = 1; ; n++) {
    const jpg = JPG;
    const body = await C.sealJson(seal, { w: 8, h: 8, jpg, playing: n % 2 ? 'CBC Montréal' : null, route: 'tv' }, 'h2c');
    const res = await fetch(`${base}/api/assist/${open.sid}/frame`, {
      method: 'POST', headers: { ...auth, 'content-type': 'application/octet-stream' }, body,
    });
    if (res.status !== 204 && res.status !== 429) return;
    await new Promise((ok) => setTimeout(ok, 1500));
  }
}

for (;;) {
  const res = await fetch(`${base}/api/assist/${open.sid}/poll?after=${after}`, { headers: auth });
  if (res.status !== 200) { console.log('poll ->', res.status); break; }
  const j = await res.json();
  after = j.next;
  if (j.pk && !seal) {
    seal = await C.deriveSession(keys.priv, C.unb64u(j.pk), open.sid);
    console.log(`JOINED  check ${seal.check}`);
  }
  for (const m of j.m) {
    const msg = await C.openJson(seal, C.unb64u(m), 'c2h');
    console.log('GOT', JSON.stringify(msg));
    if (msg?.t === 'hi' && !sent) {
      sent = true;
      setTimeout(async () => {
        await sendMsg({ t: 'hello', name: 'Living room box', check: seal.check });
        console.log('ACCEPTED');
        frames();
      }, 2000);
    }
    if (msg?.t === 'action') {
      await sendMsg({ t: 'result', id: msg.id, ok: true, text: msg.a === 'send_log' ? 'LOG-ABC123' : 'done' });
    }
    if (msg?.t === 'bye') console.log('HELPER LEFT');
  }
  if (j.ended) { console.log('ENDED'); break; }
}
process.exit(0);
