// The Neon Club buy page (docs/neon-club/) without a browser or a network: the words, the lock-down, and the way from a plan to a key.
// Run: node scripts/test-club-page.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const read = (p) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const html = read('docs/neon-club/index.html'), js = read('docs/neon-club/club.js'), words = read('docs/neon-club/strings.js');
const box = {}; box.globalThis = box; vm.runInNewContext(words, box);
const STRINGS = JSON.parse(JSON.stringify(box.CLUB_STRINGS));
const LANGS = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt-BR', 'zh-Hans'];
const holes = (s) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join();

test('nine languages, the same sentences and placeholders, no price and no store written into the words', () => {
  assert.deepEqual(Object.keys(STRINGS), LANGS);
  for (const l of LANGS) {
    assert.deepEqual(Object.keys(STRINGS[l]), Object.keys(STRINGS.en), l);
    for (const [k, v] of Object.entries(STRINGS[l])) {
      assert.ok(v.trim(), `${l}.${k} is empty`);
      assert.equal(holes(v), holes(STRINGS.en[k]), `${l}.${k} placeholders`);
      assert.doesNotMatch(v, /[$€£¥]\s?\d|\d\s?(USD|EUR)|Google Play|Play Store|\u2014|\u2013/i, `${l}.${k}`);
      if (l !== 'en' && v.length > 40) assert.notEqual(v, STRINGS.en[k], `${l}.${k} is still English`);
    }
  }
});

test('the support note is the apps\' own, word for word', () => {
  const rust = read('crates/parlor-desktop/src/club.rs');
  assert.ok(rust.includes(JSON.stringify(STRINGS.en.optional)));
  const table = read('crates/parlor-desktop/src/i18n.rs');
  for (const l of LANGS.slice(1)) assert.ok(table.includes(STRINGS[l].optional), l);
});

test('the page is locked down and every id the script uses is there', () => {
  const csp = /Content-Security-Policy" content="([^"]+)"/.exec(html)[1];
  assert.match(csp, /default-src 'none'/); assert.match(csp, /connect-src https:\/\/licensed\.wemiller\.com;/); assert.doesNotMatch(csp, /unsafe-|\*/);
  assert.doesNotMatch(html, /<script(?![^>]*\bsrc=)|\sstyle=|\son\w+=/);
  assert.doesNotMatch(js, /innerHTML|insertAdjacentHTML|eval\(|new Function|localStorage|document\.cookie/);
  const ids = new Set([...html.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
  for (const id of [...js.matchAll(/(?:\$|say)\('(\w+)'/g)].map((m) => m[1])) assert.ok(ids.has(id), id);
});

test('both apps open this page, with the app ids it knows', () => {
  const url = 'https://wemiller.com/apps/parlor/neon-club/';
  assert.ok(read('crates/parlor-desktop/src/licence.rs').includes(`BUY_URL: &str = "${url}"`));
  assert.ok(read('Android/Parlor/app/src/sideload/kotlin/com/blainemiller/parlor/licence/ClubLicence.kt').includes(`BUY_URL = "${url}"`));
  for (const app of ['parlor-windows', 'parlor-linux', 'parlor-android']) assert.ok(js.includes(`'${app}': [`));
});

function open({ search = '', hash = '', responses = [], languages = ['en-US'] }) {
  const make = () => ({ _t: '', get textContent() { return this._t; }, set textContent(v) { this._t = v; this.kids = []; }, hidden: false, disabled: false, checked: false, value: '', on: {}, kids: [],
    append(...k) { this.kids.push(...k); }, addEventListener(t, f) { this.on[t] = f; }, select() {} });
  const els = {}, calls = [];
  const document = { documentElement: {}, title: '', getElementById: (id) => (els[id] ??= make()), createElement: make, execCommand() {} };
  const location = { search, hash, origin: 'https://wemiller.com', pathname: '/apps/parlor/neon-club/', href: '' };
  const fetch = async (url, init) => {
    calls.push([url, init && JSON.parse(init.body)]);
    const r = responses.shift(); if (!r) throw new Error('offline');
    const status = r.status ?? 200; return { status, ok: status < 300, json: async () => r.body };
  };
  const ctx = { document, location, navigator: { languages }, fetch, URLSearchParams, Intl, setTimeout: (f) => { f(); }, CLUB_STRINGS: STRINGS };
  vm.runInNewContext(js, ctx);
  return { els, calls, location, document, pick: (group, i) => { const k = els[group].kids[i].kids[0]; k.on.change(); }, texts: (group) => els[group].kids.map((k) => k.kids.map((x) => x.textContent).join('|')) };
}
const settle = async () => { for (let i = 0; i < 12; i++) await new Promise((r) => setImmediate(r)); };
const plans = () => ({ body: { plans: [{ plan: 'lifetime', price_cents: 8901, currency: 'usd' }, { plan: 'yearly', price_cents: 4567, currency: 'usd' }, { plan: 'monthly', price_cents: 123, currency: 'usd' }, { plan: 'gift', price_cents: null, currency: null }] } });

test('from the Windows app: the service\'s prices, nothing picked, and checkout for the right plan and edition', async () => {
  const p = open({ hash: '#parlor-windows', languages: ['de-DE'], responses: [plans(), { body: { url: 'https://checkout.stripe.com/c/pay/x' } }] });
  await settle();
  assert.equal(p.els.gets.kids.length, 6);
  assert.equal(p.els.plans.kids.length, 3); assert.match(p.texts('plans')[0], /1,23/); assert.match(p.texts('plans')[2], /89,01/);
  assert.ok(p.els.plans.kids.every((k) => !k.kids[0].checked));
  p.pick('plans', 1); await p.els.go.on.click(); await settle();
  const body = p.calls[1][1];
  assert.equal(body.product, 'neon-club'); assert.equal(body.plan, 'yearly');
  assert.equal(body.success_url, 'https://wemiller.com/apps/parlor/neon-club/?app=parlor-windows&lang=de');
  assert.equal(p.location.href, 'https://checkout.stripe.com/c/pay/x');
});

test('without an edition nothing is loaded until one is picked, and Android is promised only what it has', async () => {
  const p = open({ search: '?app=constructor', responses: [plans()] });
  await settle(); assert.equal(p.calls.length, 0);
  p.pick('editions', 2); await settle();
  assert.equal(p.els.gets.kids.length, 3); assert.equal(p.els.freeLine.textContent, STRINGS.en.freeLineAndroid);
  p.pick('editions', 1); await settle();
  assert.equal(p.els.gets.kids.length, 6); assert.equal(p.calls.length, 1, 'the plans are the same for every edition');
});

test('back from checkout: waits for the payment, claims for the edition, shows the key', async () => {
  const p = open({ search: '?app=parlor-linux&lang=en&session_id=cs_1', responses: [{ status: 202, body: { status: 'pending' } }, { body: { licence: 'NCL1.a.b' } }] });
  await settle();
  assert.deepEqual(p.calls[1][1], { session_id: 'cs_1', app: 'parlor-linux' });
  assert.equal(p.els.key.value, 'NCL1.a.b'); assert.equal(p.els.keybox.hidden, false); assert.equal(p.els.shop.hidden, true);
});

test('failures are said plainly and never show a key', async () => {
  for (const [r, word] of [[{ status: 404, body: {} }, 'unknown'], [{ status: 403, body: {} }, 'failed'], [undefined, 'failed']]) {
    const p = open({ search: '?app=parlor-linux&session_id=cs_1', responses: r ? [r] : [] }); await settle();
    assert.equal(p.els.status.textContent, STRINGS.en[word]); assert.equal(p.els.key?.value ?? '', '');
  }
  const p = open({ hash: '#parlor-linux', responses: [plans(), { body: { url: 'javascript:alert(1)' } }] }); await settle();
  p.pick('plans', 0); await p.els.go.on.click(); await settle();
  assert.equal(p.location.href, ''); assert.equal(p.els.status.textContent, STRINGS.en.checkoutFailed); assert.equal(p.els.go.disabled, false);
});
