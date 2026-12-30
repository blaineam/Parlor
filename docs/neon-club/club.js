// The Neon Club buy and key page for Windows, Linux and the direct Android app (docs/NEON-CLUB.md). It talks only to the licensing
// service, keeps nothing, and shows only prices the service gives it. The app opens it with "#parlor-windows", "#parlor-linux" or
// "#parlor-android"; that part never leaves the browser.
(() => {
  'use strict';
  const API = 'https://licensed.wemiller.com', PRODUCT = 'neon-club';
  // What each edition really has. A Mac, iPhone, iPad or Apple TV membership is sold in the App Store app, never here.
  const EVERYWHERE = ['slots', 'rewind', 'cheats'], DESKTOP = [...EVERYWHERE, 'capture', 'looks', 'picture'];
  const EDITIONS = { 'parlor-windows': ['Windows', DESKTOP], 'parlor-linux': ['Linux', DESKTOP], 'parlor-android': ['Android', EVERYWHERE] };
  const PLANS = ['monthly', 'yearly', 'lifetime'];
  const STRINGS = globalThis.CLUB_STRINGS, LANGS = Object.keys(STRINGS);

  const params = new URLSearchParams(location.search);
  const lang = pickLanguage();
  const S = STRINGS[lang];
  const $ = (id) => document.getElementById(id);
  const say = (id, text) => { $(id).textContent = text; };
  const own = (o, k) => (Object.prototype.hasOwnProperty.call(o, k) ? k : null);
  const post = (path, body) => fetch(API + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });

  document.documentElement.lang = lang;
  document.title = S.title + ' · Parlor';
  for (const id of ['title', 'lead', 'editionHead', 'editionNote', 'getsHead', 'freeHead', 'planHead', 'renews', 'optional', 'stripe', 'yourKey', 'keyHelp', 'keyRefresh', 'copy']) say(id, S[id]);
  say('go', S.continue);

  let edition = own(EDITIONS, params.get('app') || '') || own(EDITIONS, location.hash.slice(1));
  let plan = null, plansAsked = false;
  const session = params.get('session_id');
  drawEditions();
  if (session && edition) claim(session);
  else {
    if (params.has('canceled')) say('status', S.cancelled);
    if (edition) chooseEdition(edition);
  }
  $('go').addEventListener('click', checkout);

  function pickLanguage() {
    for (const w of [params.get('lang'), ...(navigator.languages || [navigator.language])].filter(Boolean)) {
      if (LANGS.includes(w)) return w;
      const base = w.split('-')[0].toLowerCase();
      const hit = { zh: 'zh-Hans', pt: 'pt-BR' }[base] || LANGS.find((l) => l === base);
      if (hit) return hit;
    }
    return 'en';
  }

  function choice(group, value, title, detail, checked, onPick) {
    const label = document.createElement('label'); label.className = 'choice';
    const input = document.createElement('input'); input.type = 'radio'; input.name = group; input.value = value; input.checked = checked;
    input.addEventListener('change', () => onPick(value));
    const name = document.createElement('strong'); name.textContent = title;
    label.append(input, name);
    if (detail) { const d = document.createElement('span'); d.textContent = detail; label.append(d); }
    return label;
  }

  function drawEditions() {
    for (const [app, [name]] of Object.entries(EDITIONS)) $('editions').append(choice('edition', app, name, '', app === edition, picked));
  }

  // Someone back from checkout whose edition was lost picks it here and gets the key; everyone else sees the offer.
  function picked(app) { edition = app; if (session) claim(session); else chooseEdition(app); }

  function chooseEdition(app) {
    const list = $('gets'); list.textContent = '';
    for (const f of EDITIONS[app][1]) {
      const li = document.createElement('li'), t = document.createElement('strong'), d = document.createElement('span');
      t.textContent = S[f]; d.textContent = S[f + 'Text']; li.append(t, d); list.append(li);
    }
    say('freeLine', app === 'parlor-android' ? S.freeLineAndroid : S.freeLine);
    $('offer').hidden = false;
    if (!plansAsked) { plansAsked = true; loadPlans(); }
  }

  async function loadPlans() {
    const cancelled = params.has('canceled');
    if (!cancelled) say('status', S.loadingPlans);
    let list;
    try {
      const r = await fetch(API + '/v1/plans/' + PRODUCT);
      list = (await r.json()).plans.filter((p) => PLANS.includes(p.plan) && p.price_cents > 0 && p.currency);
      if (!r.ok || !list.length) throw new Error('plans');
    } catch { plansAsked = false; say('status', S.plansFailed); return; }
    if (!cancelled) say('status', '');
    list.sort((a, b) => PLANS.indexOf(a.plan) - PLANS.indexOf(b.plan));
    for (const p of list) {
      const price = new Intl.NumberFormat(lang, { style: 'currency', currency: p.currency.toUpperCase() }).format(p.price_cents / 100);
      let detail = S[p.plan + 'Price'].replace('{price}', price);
      if (p.free_trial_days) detail += ' · ' + S.trial.replace('{days}', p.free_trial_days);
      // Nothing is picked for the visitor.
      $('plans').append(choice('plan', p.plan, S[p.plan], detail, false, (v) => { plan = v; $('go').disabled = false; }));
    }
  }

  async function checkout() {
    if (!plan || !edition) return;
    $('go').disabled = true; say('status', '');
    try {
      const back = location.origin + location.pathname + '?app=' + edition + '&lang=' + lang;
      const r = await post('/v1/checkout', { product: PRODUCT, plan, success_url: back, cancel_url: back + '&canceled=1' });
      const d = await r.json();
      if (!r.ok || typeof d.url !== 'string' || !d.url.startsWith('https://')) throw new Error('checkout');
      location.href = d.url;
    } catch { say('status', S.checkoutFailed); $('go').disabled = false; }
  }

  async function claim(id) {
    $('shop').hidden = true; say('status', S.claiming);
    for (let i = 0; i < 40; i++) {
      let r, d;
      try { r = await post('/v1/claim', { session_id: id, app: edition }); d = await r.json(); } catch { say('status', S.failed); return; }
      if (r.status === 200 && typeof d.licence === 'string') { show(d.licence); return; }
      if (r.status !== 202) { say('status', r.status === 404 ? S.unknown : S.failed); return; }
      say('status', S.pending);
      await new Promise((ok) => setTimeout(ok, 3000));
    }
    say('status', S.unknown);
  }

  // The address keeps the purchase, so reloading this page or saving it brings the key back.
  function show(key) {
    say('status', ''); $('keybox').hidden = false; $('key').value = key;
    $('copy').addEventListener('click', async () => {
      try { await navigator.clipboard.writeText(key); } catch { $('key').select(); document.execCommand('copy'); }
      say('copy', S.copied); setTimeout(() => say('copy', S.copy), 2000);
    });
  }
})();
