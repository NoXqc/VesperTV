import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

// The playlist editor page's Organize like another playlist (owner,
// 2026-12-27): compare, pick a missing channel by hand, save, undo. And the
// Groups tab with a group made of moved channels only.
const html = fs.readFileSync(new URL('../assets/editor/editor.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

const plan = hides => ({
  live: {found: 5, of: 6, groups: 2, renames: 5, hides,
    not_found: [{id: 'a3', name: 'The Moose <Channel>', group: 'Sports'}],
    check: [{like: 'TSN 1', here: 'CA| TSN1'}], only_here: [{group: 'AR| MIX', channels: 9}]},
  movies: {found: 2, of: 3, hides: 1, not_found: ['Westerns'], only_here: []},
});

function page({groups = [], order = [], answer = {}} = {}) {
  const nodes = new Map(), calls = [];
  const node = id => {
    if (!nodes.has(id)) nodes.set(id, {value: '', textContent: '', innerHTML: '', className: '', disabled: false,
      checked: false, style: {}, dataset: {}, options: [], selectedOptions: [{textContent: 'Tidy'}], children: [], on: {},
      addEventListener(t, f) { (this.on[t] ||= []).push(f); }, setAttribute() {},
      querySelectorAll: () => [], classList: {toggle() {}}});
    return nodes.get(id);
  };
  const context = vm.createContext({document: {getElementById: node, querySelectorAll: () => []},
    window: {addEventListener() {}}, location: {hash: ''}, history: {replaceState() {}},
    setTimeout() { return 1; }, clearTimeout() {}, alert() {}, confirm: () => true, prompt: () => '',
    fetch: async (path, options) => {
      calls.push({path, body: options && options.body ? JSON.parse(options.body) : null});
      const hit = Object.keys(answer).find(k => path.startsWith(k));
      const data = hit ? answer[hit]
        : path.startsWith('/api/like/preview') ? {clean: plan(120), keep: plan(3)}
        : path.startsWith('/api/like/undo') || (path.startsWith('/api/like') && options.method === 'POST') ? {ok: true}
        : path.startsWith('/api/like') ? {models: [{id: 'a', name: 'Tidy'}], undo: {model: 'Tidy', at: 0}}
        : path.startsWith('/api/groups') ? {groups, order, regions: [], undo: 0}
        : path.startsWith('/api/channels') ? {channels: [], edits: {}} : {ok: true};
      return {status: 200, ok: true, json: async () => data};
    }});
  const run = source => vm.runInContext(source, context);
  run(script);
  run(`viewer='main'; pl='b'; gKind='tv'; playlists=[{id:'a',name:'Tidy'},{id:'b',name:'Messy'}];
    edits={names:{},logos:{},hidden:[],shown:[],fallbacks:{},rules:[]};
    data={channels:[{r:'b6',n:'CA: ORIGNAL',g:'CA| OTHER'},{r:'b1',n:'CA: TSN 1',g:'CA| SPORTS'}]};`);
  return {run, calls, node};
}

test('compare shows what was found and changes nothing', async () => {
  const p = page();
  await p.run('openLike()');
  p.node('likeModel').value = 'a';
  await p.run(`$('likeLook').onclick()`);
  const shown = p.node('likePlan').innerHTML;
  assert.match(shown, /5 of 6 channels found/);
  assert.match(shown, /2 of 3 categories found/);
  assert.match(shown, /120 channels/);
  assert.match(shown, /The Moose &lt;Channel&gt;/, 'names are escaped');
  assert.match(shown, /Hide what Tidy doesn't have/);
  assert.equal(p.node('likeGo').disabled, false);
  assert.ok(!p.calls.some(c => c.path.startsWith('/api/like?') && c.body));
});

test('organize sends the parts, the switch and the channels picked by hand', async () => {
  const p = page();
  await p.run('openLike()');
  p.node('likeModel').value = 'a';
  await p.run(`$('likeLook').onclick()`);
  p.run(`like.pairs = {a3: 'b6'}`);
  const change = target => { for (const f of p.node('likePlan').on.change) f({target}); };
  change({id: 'likeHide', checked: false, dataset: {}});
  assert.match(p.node('likePlan').innerHTML, /it stays, after the rest/);
  assert.match(p.node('likePlan').innerHTML, /CA: ORIGNAL/, 'the pick is still shown');
  change({id: '', checked: false, dataset: {lpart: 'movies'}});
  await p.run(`$('likeGo').onclick()`);
  const sent = p.calls.find(c => c.path.startsWith('/api/like?') && c.body);
  assert.deepEqual(sent.body, {model: 'a', pairs: {a3: 'b6'}, hideRest: false, live: true, movies: false, shows: true});
  assert.match(p.node('likeMsg').textContent, /Done/);
  await p.run(`$('likeUndo').onclick()`);
  assert.ok(p.calls.some(c => c.path.startsWith('/api/like/undo')));
});

test('two playlists with little in common: hiding the rest is off', async () => {
  const poor = plan(5000); poor.live.poor = true;
  const p = page({answer: {'/api/like/preview': {clean: poor, keep: poor}}});
  await p.run('openLike()');
  p.node('likeModel').value = 'a';
  await p.run(`$('likeLook').onclick()`);
  assert.equal(p.run('like.hide'), false);
  assert.match(p.node('likePlan').innerHTML, /Few of these channels were found/);
});

test('a refusal is shown', async () => {
  const p = page({answer: {'/api/like/preview': {error: 'Turn on both playlists for this profile first.'}}});
  await p.run('openLike()');
  await p.run(`$('likeLook').onclick()`);
  assert.equal(p.node('likeMsg').textContent, 'Turn on both playlists for this profile first.');
  assert.equal(p.node('likeGo').disabled, true);
});

test('a group of moved channels only: renamed apart, never as a provider group', async () => {
  const p = page({groups: [{t: 'CA| SPORTS', d: 'Sports', n: 3}], order: [{d: 'Sports'}, {d: 'Docs'}]});
  await p.run('loadGroups()');
  assert.ok(!p.node('groupRows').innerHTML.includes('Docs'));
  p.run(`groupData.groups.find(g => g.d0 === 'Docs').d = 'Documentaries'`);
  await p.run(`$('saveGroups').onclick()`);
  const body = p.calls.find(c => c.path.startsWith('/api/groups') && c.body).body;
  assert.deepEqual(body.names, {'CA| SPORTS': 'Sports'});
  assert.deepEqual(body.moved, {Docs: 'Documentaries'});
  assert.deepEqual(body.order, ['Sports', 'Documentaries']);
});
