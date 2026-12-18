const $ = (s, el = document) => el.querySelector(s);
const fatal = msg => { const f = document.getElementById('fatal'); f.textContent = '⚠ ' + msg; f.classList.remove('hidden'); };
// pull-to-refresh / leaving the page aborts requests and tears down scripts: ignore errors from then on
let leaving = false;
addEventListener('pagehide', () => leaving = true);
addEventListener('beforeunload', () => leaving = true);
addEventListener('pageshow', () => leaving = false);  // back from the browser's page cache
addEventListener('error', e => {
  // "Script error." without a file is a muted cross-origin error (CDN script, browser extension): no details, not ours
  if (leaving || (!e.filename && !e.lineno && /^script error\.?$/i.test(e.message || ''))) return;
  fatal(`${e.message} (${(e.filename || '').split('/').pop()}:${e.lineno}). Try reloading the page.`);
});
// A rejection whose stack has frames but none from our own scripts comes from a browser extension / content blocker
// injected into the page (e.g. "undefined is not an object (evaluating 'e.useCache')" on iOS Safari): not ours, ignore.
// An empty stack (a failed fetch: "Load failed") is still shown.
const OWN_JS = /\b(app|costs|weather|local|grid|consumption|views|home)\.js\b/;
const foreign = r => { const st = typeof r?.stack === 'string' ? r.stack.trim() : ''; return st !== '' && !OWN_JS.test(st); };
addEventListener('unhandledrejection', e => { if (!leaving && !foreign(e.reason)) fatal(String(e.reason?.message || e.reason)); });
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const store = (k, v) => { try { return v === undefined ? localStorage.getItem(k) : localStorage.setItem(k, v); } catch { return null; } };
const LOCAL = window.LOCAL;  // set by local.js when opened as a file
const MAX_DAYS = 2200, DAY = 864e5, MIN_SPAN = 3 * 36e5, BUCKETS = [900, 3600, 10800, 21600, 86400];
const RES = { 900: '15 min', 3600: '1 h', 10800: '3 h', 21600: '6 h', 86400: '1 day' };
const NAMES = { spot: 'spot', total: 'total cost' };
let priced = [], costs = new Map();  // Consumption tab: [[ts, kWh, c/kWh]] and the cost per chart point
let tempLo = -Infinity;  // lowest temperature label of the y2 axis: the bottom of the price panel
let D = null, S = {}, chart = null, filled = false, loadedDays = 60, bucket = null, avgs = [], tickStep = 1, me = {};
let mode = store('mode') === 'spot' ? 'spot' : 'total', vat = store('vat') !== '0', avgOn = store('avg') === '1';
let tab = 'prices', view = null, yZoom = 1, yPos = 0.5, touched = 0, sel = null;  // sel: chart point picked for the breakdown
let tipOn = store('tip') !== '0';  // the box with the price of the touched chart point
const STYLES = ['bars', 'hourly', 'heat', 'ladder', 'typical', 'calendar', 'scatter'];  // the Chart drop-down of the Prices tab, A … G
const HTML_VIEWS = ['heat', 'ladder', 'calendar'], STAT_VIEWS = ['typical', 'scatter'];  // tables / lists, and charts without a time axis
let chartStyle = STYLES.includes(store('style')) ? store('style') : 'bars';  // A · 15-min bars is the default (an old 'line' choice too)
const sty = () => tab === 'prices' ? chartStyle : 'line';  // Estimate vs actual and Consumption keep their lines
const isBars = st => st === 'bars' || st === 'hourly';
const panZoom = () => chart && !STAT_VIEWS.includes(sty());  // pinch, wheel and drag move the time axis
let tempOn = store('temp') === '1', wxOn = store('wx') !== '0', windOn = store('wind') !== '0';  // temperature curve, weather row under the chart, wind power
const tipEvents = () => tipOn ? ['mousemove', 'mouseout', 'click', 'touchstart', 'touchmove'] : [];  // no events: the box never opens (taps and drags still work)

// ---------------------------------------------------------------- settings form
const FIELDS = {
  costs: [['margin', 'Provider margin'], ['transfer_day', 'Transfer (day)'], ['transfer_night', 'Transfer (night)'],
    ['night_start', 'Night starts (hour)', 1], ['night_end', 'Night ends (hour)', 1],
    ['tax', 'Electricity tax + supply fee'], ['other', 'Other per kWh'], ['vat', 'VAT %']],
  monthly: [['monthly_provider', 'Provider monthly fee €'], ['monthly_transfer', 'Transfer monthly fee €'],
    ['monthly_kwh', 'Monthly consumption kWh'], ['spread_monthly', 'Spread monthly fees into total c/kWh', 'cb']],
  notif: [['tomorrow_on', "Send tomorrow's prices (00:00–23:59) as soon as they are fetched", 'cb'], ['summary_on', 'Start the message with a price summary (average, lowest, highest)', 'cb']],  // the 3 extra send times are in index.html
  smtp: LOCAL ? LOCAL.fields : [['smtp_host', 'Server', 'text'], ['smtp_port', 'Port', 1], ['smtp_security', 'Security', ['starttls', 'ssl', 'none']],
    ['smtp_user', 'Username', 'text'], ['smtp_pass', 'Password', 'password'], ['smtp_from', 'From address (optional)', 'email'],
    ['smtp_verify', 'Verify server certificate', 'cb']],
};
const esc = v => String(v ?? '').replace(/[&"<>]/g, c => `&#${c.charCodeAt(0)};`);
const field = ([k, label, t]) => t === 'cb' ? `<label class="sw full"><input type="checkbox" data-k="${k}"><span>${label}</span></label>`
  : Array.isArray(t) ? `<label>${label}<select data-k="${k}">${t.map(o => `<option>${o}</option>`).join('')}</select></label>`
  : `<label>${label}<input data-k="${k}" type="${typeof t === 'string' ? t : 'number'}" step="${t === 1 ? 1 : 'any'}" autocomplete="off"></label>`;
for (const [id, list] of Object.entries(FIELDS)) $('#' + id).innerHTML = list.map(field).join('');
if (LOCAL) {
  $('#smtpCard summary').innerHTML = 'Email <small>EmailJS</small>';
  $('#emailHint').innerHTML = LOCAL.emailHint;
  $('#tzNote').textContent = 'your computer time';
  ['#account', '#logout', '#who', '#accountCard'].forEach(s => $(s).classList.add('hidden'));
}

const recipRow = (r = {}) => `<div class="recip">
  <label class="pick" title="Select for Send test"><input type="checkbox" data-t aria-label="Select for Send test"></label>
  <label class="f name"><span>Name</span><input data-r="name" placeholder="Name" value="${esc(r.name)}"></label>
  <label class="f phone"><span>WhatsApp phone</span><input data-r="phone" placeholder="+358…" inputmode="tel" autocomplete="tel" value="${esc(r.phone)}"></label>
  <label class="f key"><span>CallMeBot API key</span><input data-r="apikey" placeholder="API key" autocomplete="off" value="${esc(r.apikey)}"></label>
  <label class="f email"><span>Email</span><input data-r="email" type="email" placeholder="name@example.com" autocomplete="email" value="${esc(r.email)}"></label>
  <button type="button" class="ghost del" title="Remove" aria-label="Remove recipient">✕</button></div>`;
$('#addRecip').onclick = () => $('#recips').insertAdjacentHTML('beforeend', recipRow());

function fillSettings() {
  $$('[data-k]').forEach(el => { const v = S[el.dataset.k]; el.type === 'checkbox' ? el.checked = !!v : el.value = v ?? ''; });
  const pw = $('[data-k=smtp_pass]');
  if (pw) pw.placeholder = S.smtp_pass_set ? '•••••• (saved)' : '';
  $('#recips').innerHTML = (S.recipients || []).map(recipRow).join('');
  monthlyInfo();
}
function monthlyInfo() {
  const fixed = S.monthly_provider + S.monthly_transfer;
  $('#monthlyInfo').textContent = `Fixed ${fixed.toFixed(2)} €/month` +
    (S.monthly_kwh > 0 ? ` ≈ ${(fixed * 100 / S.monthly_kwh).toFixed(2)} c/kWh at ${S.monthly_kwh} kWh` : '');
}
function readFields(root) {  // the settings inside root (+ recipients when root holds them)
  const o = {};
  $$('[data-k]', root).forEach(el => {
    if (el.type === 'number' && el.value.trim() === '') return;  // an empty number box (mid-typing) must not save 0: a fee of 0 made the price too low
    o[el.dataset.k] = el.type === 'checkbox' ? el.checked : el.type === 'number' ? +el.value : el.value.trim();
  });
  if ($('#recips', root)) o.recipients = $$('.recip', root).map(row => Object.fromEntries($$('[data-r]', row).map(el =>
    [el.dataset.r, el.type === 'checkbox' ? el.checked : el.value.trim()])));
  return o;
}
const putSettings = async o => { S = await api('settings', { method: 'PUT', body: JSON.stringify(o) }); };
function refreshValues() { if (!D) return; renderCards(); renderBreakdown(); bucket = null; update(); }

// settings below the chart are saved while typing (no save button)
let saveTimer = null;
const saveNow = async () => {
  clearTimeout(saveTimer); saveTimer = null;
  await putSettings(Object.assign({}, ...$$('.autosave').map(readFields)));
  monthlyInfo(); refreshValues();
};
const autosave = e => {
  if (e?.target?.closest?.('#usersCard, #wxCard, #layoutCard')) return;  // the users box has its own Add button, the weather place is picked from a list, the layout saves itself
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => saveNow().then(() => flash('Saved ✓'), e => flash('Not saved: ' + e.message)), 400);
};
for (const root of $$('.autosave')) ['input', 'change'].forEach(ev => root.addEventListener(ev, autosave));  // Alerts and Settings
$('#recips').addEventListener('click', e => {  // remove a recipient (a handler must not return false: that would block the tick boxes)
  if (e.target.classList.contains('del')) { e.target.closest('.recip').remove(); autosave(); }
});
document.addEventListener('click', e => {  // ✕ turns an extra send time off (a time box cannot be emptied by hand on every phone)
  const b = e.target.closest('[data-clr]'); if (!b) return;
  const el = $(`[data-k=${b.dataset.clr}]`); el.value = ''; el.dispatchEvent(new Event('input', { bubbles: true }));
});
$$('.test').forEach(b => b.onclick = async () => {
  const out = t => $$('.testOut').forEach(el => el.textContent = t);
  out('Sending…');
  try {
    await saveNow();
    const only = $$('.recip').map((row, i) => $('[data-t]', row).checked ? i : -1).filter(i => i >= 0);
    if (!only.length) return out('Select at least one recipient first (tick the box at the start of the row).');
    const r = await api('test-notify', { method: 'POST', body: JSON.stringify({ channel: b.dataset.ch, only }) });
    out(Object.entries(r).map(([k, v]) => `${k}: ${v}`).join(' · '));
  } catch (e) { out(e.message); }
});

// users (admin only)
function renderUsers(list) {
  $('#userList').innerHTML = list.map(u => `<div class="urow"><span>👤 ${esc(u.username)}` +
    `${u.is_admin ? ' <small>(admin)</small>' : ''}${u.must_change ? ' <small>(temporary password)</small>' : ''}</span>` +
    `${u.is_admin ? '' : `<span><button type="button" class="ghost" data-act="reset" data-uid="${u.id}" data-name="${esc(u.username)}">Reset password</button> ` +
      `<button type="button" class="ghost" data-act="del" data-uid="${u.id}" data-name="${esc(u.username)}" title="Remove user">✕</button></span>`}</div>`).join('');
}
$('#userList').addEventListener('click', async e => {
  const b = e.target.closest('[data-uid]'), name = b?.dataset.name;
  if (!b) return;
  try {
    if (b.dataset.act === 'reset') {
      const pw = prompt(`New temporary password for ${name} (min 8 characters). ${name} must choose their own at the next login.`);
      if (pw === null) return;
      renderUsers(await api(`users/${b.dataset.uid}/password`, { method: 'POST', body: JSON.stringify({ password: pw }) }));
      $('#nuErr').textContent = ''; $('#nuMsg').textContent = `Password of ${name} reset. Give them the temporary password.`;
    } else if (confirm(`Remove ${name}? Their recipients and settings are deleted too.`)) {
      renderUsers(await api('users/' + b.dataset.uid, { method: 'DELETE' }));
    }
  } catch (err) { $('#nuErr').textContent = err.message; }
});
$('#nuAdd').onclick = async () => {
  try {
    renderUsers(await api('users', { method: 'POST', body: JSON.stringify({ username: $('#nuName').value.trim(), password: $('#nuPw').value }) }));
    $('#nuName').value = $('#nuPw').value = ''; $('#nuErr').textContent = '';
  } catch (err) { $('#nuErr').textContent = err.message; }
};

// what is scheduled, who gets it, and how the last scheduled message went (shown under the send times)
function renderSchedule() {
  const sc = D?.schedule, el = $('#schedInfo');
  if (!sc || !el) return;
  const n = (c, w) => `${c} ${w} recipient${c === 1 ? '' : 's'}`, lines = [], warn = [];
  if (S.tomorrow_on) lines.push(`Tomorrow's prices (00:00–23:59) are sent to <b>every</b> recipient as soon as they are fetched (about 14:20), or in the 14:20-or-later send time's message when there is one: one message with the rest of today and tomorrow.`);
  if (!sc.times.length) { if (!S.tomorrow_on) warn.push('No send time is set, so no scheduled message is sent.'); }
  else lines.push(`Scheduled messages at <b>${sc.times.join(' · ')}</b> go to <b>every</b> recipient in the list: ` +
    `WhatsApp ${S.wa_on ? n(sc.wa, '') : 'is off'}, email ${S.email_on ? n(sc.email, '') : 'is off'}.`);
  if (!S.wa_on && !S.email_on) warn.push('The WhatsApp alerts and Email alerts switches above the chart are both off, so no message is sent.');
  if (S.wa_on && !sc.wa) warn.push('WhatsApp is on, but no recipient has both a phone number and a CallMeBot key.');
  if (S.email_on && !sc.email) warn.push('Email is on, but no recipient has an email address' + (LOCAL ? ' / EmailJS is not set up.' : ' / the email server is not set up.'));
  const l = sc.last;
  if (l) {
    const res = Object.entries(l.results || {}).map(([k, v]) => `${k}: ${v}`).join(' · ');
    (l.ok ? lines : warn).push(`Last scheduled message (${l.time}), ${dayFmt(l.at * 1000)} ${hm(l.at * 1000)}: ${l.ok ? 'sent' : 'not delivered to everyone'} — ${res}`);
  }
  el.innerHTML = lines.map(t => `<p class="hint">${t}</p>`).join('') + warn.map(t => `<p class="hint warn">⚠ ${esc(t)}</p>`).join('');
}

// message templates popup
const dlg = $('#msgDialog');
$('#phAlarm').textContent = TEMPLATE_FIELDS.alarm.map(f => `{${f}}`).join(' ');
$('#phSummary').textContent = TEMPLATE_FIELDS.summary.map(f => `{${f}}`).join(' ');
function sampleFields(k) {
  if (k === 'msg_summary') return { from: 'Fri 10.10. 14:25', to: 'Sat 11.10. 14:25', avg: '8.40', min: '1.20', min_time: 'Sat 11.10. 03:00',
    max: '21.70', max_time: 'Fri 10.10. 18:00', basis: alarmBasis(S), weekday: 'Fri', date: '10.10.' };
  const kind = k === 'msg_high' ? 'high' : 'low', t = Math.floor(Date.now() / 9e5) * 900 + 7200;
  return windowFields(S, kind, { start: t, end: t + 5400, ps: [[kind === 'high' ? S.high + 1.5 : S.low - 0.5, 5400]] });
}
function fullExample() {  // the whole message for made-up prices that cross both limits, with the texts as typed in the window
  const cost = Object.fromEntries(['vat', 'margin', 'transfer_day', 'transfer_night', 'tax', 'other', 'monthly_provider', 'monthly_transfer'].map(k => [k, 0]));
  const o = { ...S, ...cost, spread_monthly: false, high_on: true, low_on: true, summary_on: true, ...Object.fromEntries($$('[data-m]', dlg).map(t => [t.dataset.m, t.value])) };
  const d = new Date(); d.setHours(14, 0, 0, 0);
  const a = d / 1000, mid = (o.high + o.low) / 2, span = Math.abs(o.high - o.low);
  const rows = Array.from({ length: 50 }, (_, i) => { const t = a - 3600 + i * 3600, h = new Date(t * 1000).getHours();
    return [t, h >= 17 && h <= 18 ? o.high + 3 : h >= 3 && h <= 4 ? o.low - 0.6 : mid + Math.sin(i) * span * 0.15]; });
  return composeMessage(o, rows, a, a + 90000)?.text || '';
}
const preview = () => {
  $$('[data-m]', dlg).forEach(t => $(`[data-p=${t.dataset.m}]`, dlg).textContent = 'Example: ' + fillTemplate(t.value, sampleFields(t.dataset.m)));
  $('#msgFull').textContent = fullExample();
};
$$('.openMsg').forEach(b => b.onclick = () => {
  $$('[data-m]', dlg).forEach(t => t.value = S[t.dataset.m] || MSG_DEFAULTS[t.dataset.m]);
  $('#msgErr').textContent = ''; preview(); dlg.showModal();
});
dlg.addEventListener('input', preview);
$('#msgDefaults').onclick = () => { $$('[data-m]', dlg).forEach(t => t.value = MSG_DEFAULTS[t.dataset.m]); preview(); };
$('#msgCancel').onclick = () => dlg.close();
$('#msgForm').onsubmit = async e => {
  e.preventDefault();
  try {
    await putSettings(Object.fromEntries($$('[data-m]', dlg).map(t => [t.dataset.m, t.value.trim() || MSG_DEFAULTS[t.dataset.m]])));
    dlg.close(); flash('Messages saved ✓');
  } catch (err) { $('#msgErr').textContent = err.message; }
};

// weather place: search places in Finland, pick one from the list
let wxTimer = 0, wxFound = [];
$('#wxQ').addEventListener('input', e => {
  clearTimeout(wxTimer);
  const q = e.target.value.trim();
  if (q.length < 2) { $('#wxList').innerHTML = ''; return; }
  wxTimer = setTimeout(async () => {
    try {
      wxFound = await api('places?q=' + encodeURIComponent(q));
      $('#wxList').innerHTML = wxFound.length ? wxFound.map((p, i) => `<button type="button" class="ghost" data-i="${i}">${esc(p.name)}` +
        `${p.area && p.area !== p.name ? ` <small>${esc(p.area)}</small>` : ''}</button>`).join('') : '<p class="hint">No place in Finland with that name.</p>';
      $('#wxMsg').textContent = '';
    } catch (err) { $('#wxMsg').textContent = 'Place search: ' + err.message; }
  }, 350);
});
$('#wxList').onclick = async e => {
  const p = wxFound[e.target.closest('[data-i]')?.dataset.i];
  if (!p) return;
  const place = p.area && p.area !== p.name ? `${p.name}, ${p.area}` : p.name;
  $('#wxMsg').textContent = `Loading the weather for ${place} (a year back)…`;
  try {
    const r = await api('weather', { method: 'POST', body: JSON.stringify({ place, lat: p.lat, lon: p.lon }) });
    $('#wxQ').value = ''; $('#wxList').innerHTML = '';
    $('#wxMsg').textContent = r.weather === 'ok' ? `Weather for ${place} ✓` : `${place} saved, but the weather could not be loaded: ${r.weather}`;
    await load();
  } catch (err) { $('#wxMsg').textContent = err.message; }
};

// export: the prices of a year, month, week or day (or a custom period up to a year) as CSV or Excel
const xd = $('#expDialog');
let expKind = ['year', 'month', 'week', 'day', 'custom'].includes(store('expKind')) ? store('expKind') : 'year';
const markExp = seg('expKind', expKind, v => { expKind = v; store('expKind', v); expShow(); });
{
  const y = new Date().getFullYear(), oldest = new Date(Date.now() - MAX_DAYS * DAY).getFullYear() + 1;
  for (let i = y; i >= oldest; i--) $('#expYear').insertAdjacentHTML('beforeend', `<option>${i}</option>`);
  $('#expMonth').innerHTML = Array.from({ length: 12 }, (_, i) => `<option value="${i}">${new Date(2000, i, 1).toLocaleDateString('en-GB', { month: 'long' })}</option>`).join('');
}
const day0 = v => v ? +new Date(v + 'T00:00') : NaN;
function expRange() {  // {a, b} in ms (b excluded), a name for the file and a text for the dialog; or {err}
  const y = +$('#expYear').value, m = +$('#expMonth').value, d = day0($('#expDay').value), D_ = 'en-GB';
  let a, b, name, what;
  if (expKind === 'year') { a = +new Date(y, 0, 1); b = +new Date(y + 1, 0, 1); name = `${y}`; what = `Year ${y}`; }
  else if (expKind === 'month') { a = +new Date(y, m, 1); b = +new Date(y, m + 1, 1); name = isoDate(a).slice(0, 7); what = new Date(a).toLocaleDateString(D_, { month: 'long', year: 'numeric' }); }
  else if (expKind === 'week' || expKind === 'day') {
    if (isNaN(d)) return { err: 'Pick a day.' };
    const s = new Date(d);
    if (expKind === 'week') s.setDate(s.getDate() - (s.getDay() + 6) % 7);  // weeks start on Monday
    a = +s; s.setDate(s.getDate() + (expKind === 'week' ? 7 : 1)); b = +s;
    const wk = (t => { const x = new Date(t), th = new Date(x.getFullYear(), x.getMonth(), x.getDate() + 3), w1 = new Date(th.getFullYear(), 0, 4);
      return [th.getFullYear(), 1 + Math.round(((th - w1) / DAY - 3 + (w1.getDay() + 6) % 7) / 7)]; })(a);
    name = expKind === 'week' ? `${wk[0]}-W${String(wk[1]).padStart(2, '0')}` : isoDate(a);
    what = expKind === 'week' ? `Week ${wk[1]}: ${dayFmt(a)} – ${dayFmt(b - DAY)}` : dayFmt(a);
  } else {
    a = day0($('#expFrom').value); b = day0($('#expTo').value) + DAY;
    if (isNaN(a) || isNaN(b)) return { err: 'Pick the first and the last day.' };
    if (b <= a) return { err: 'The last day is before the first day.' };
    if (b - a > 366 * DAY) return { err: 'A custom period can be at most a year: pick Year for a whole year.' };
    name = `${isoDate(a)}_${isoDate(b - DAY)}`; what = `${dayFmt(a)} – ${dayFmt(b - DAY)}`;
  }
  if (a < Date.now() - MAX_DAYS * DAY) return { err: `Prices can be loaded back to ${dayFmt(Date.now() - MAX_DAYS * DAY)}.` };
  if (a > Date.now() + 2 * DAY) return { err: 'There are no prices for this period yet.' };
  return { a, b, name, what };
}
function expShow() {
  markExp(expKind);
  $$('[data-for]', xd).forEach(el => el.classList.toggle('hidden', !el.dataset.for.split(' ').includes(expKind)));
  $('#expDayLabel').firstChild.textContent = expKind === 'week' ? 'Any day of the week' : 'Day';
  const r = expRange(), res = $('#expRes').value, step = { 900: 900e3, 3600: 36e5, day: DAY }[res];
  $('#expErr').textContent = r.err || '';
  $('#expSum').textContent = r.err ? '' : `${r.what} · about ${Math.round((r.b - r.a) / step).toLocaleString('en-GB')} rows of ${$('#expRes').selectedOptions[0].text}` +
    ` · spot, total cost, wind power, temperature, wind m/s and weather in ${S.wx_place}`;
  $$('#expCsv, #expXlsx').forEach(b => b.disabled = !!r.err);
}
$('#exportBtn').onclick = () => {
  const d = isoDate(view?.min ?? Date.now());
  for (const id of ['expDay', 'expFrom']) if (!$('#' + id).value) $('#' + id).value = d;
  if (!$('#expTo').value) $('#expTo').value = isoDate((view?.max ?? Date.now() + DAY) - 1);
  $('#expVat').checked = vat;
  if (!$('#expMonth').dataset.set) { $('#expMonth').value = new Date().getMonth(); $('#expMonth').dataset.set = 1; }
  expShow(); xd.showModal();
};
xd.addEventListener('input', expShow);
xd.addEventListener('change', expShow);
$('#expCancel').onclick = () => xd.close();
$$('#expCsv, #expXlsx').forEach(btn => btn.onclick = async () => {
  const r = expRange();
  if (r.err) return;
  $$('#expCsv, #expXlsx').forEach(b => b.disabled = true);
  try {
    const need = Math.ceil((Date.now() - r.a) / DAY) + 1;
    if (need > loadedDays) {  // older than what the page has: fetch the prices (and the weather) of that time first
      $('#expSum').textContent = 'Loading the prices of that period…';
      const days = Math.min(MAX_DAYS, need);
      await api('history', { method: 'POST', body: JSON.stringify({ days }) }).catch(() => {});
      await load(days);
    }
    const res = $('#expRes').value, n = GridView.exportRange(r.a / 1000, r.b / 1000, res === 'day' ? 'day' : +res, $('#expVat').checked,
      btn.id === 'expCsv' ? 'csv' : 'xlsx', `electricity-${r.name}_${$('#expRes').selectedOptions[0].text.replace(' ', '')}`);
    if (!n) { $('#expErr').textContent = 'There are no prices in this period.'; return; }
    xd.close(); flash(`Exported ${n.toLocaleString('en-GB')} rows ✓`);
  } catch (err) { $('#expErr').textContent = err.message; }
  finally { expShow(); }
});

// ---------------------------------------------------------------- api, login, account
async function api(path, opts = {}) {
  if (LOCAL) return LOCAL.api(path, opts);
  const r = await fetch('/api/' + path, { headers: { 'Content-Type': 'application/json' }, ...opts });
  const j = await r.json().catch(() => ({}));
  if (r.status === 401 && path !== 'login') { screen('login'); throw new Error('login required'); }
  if (r.status === 403) { openChange(true); throw new Error(j.detail); }
  if (!r.ok) throw new Error(j.detail || r.statusText);
  return j;
}
const screen = name => ['loading', 'login', 'change', 'main'].forEach(n => $('#' + n).classList.toggle('hidden', n !== name));
function openChange(forced) {
  $('#changeCancel').classList.toggle('hidden', forced);
  $('#changeHint').classList.toggle('hidden', !forced);
  $('#changeErr').textContent = '';
  $('#changeForm').reset();
  if (me.username && me.username.toLowerCase() !== 'admin') $('#newUser').value = me.username;
  screen('change');
}
async function boot() {
  try { me = await api('me'); } catch (e) {
    if (e.message !== 'login required') {  // server not running or not reachable
      screen('login');
      $('#loginErr').textContent = 'Cannot reach the server. Is it running? (' + e.message + ')';
    }
    return;
  }
  if (me.must_change) return openChange(true);
  $('#who').textContent = 'Signed in as ' + me.username + (me.is_admin ? ' (admin)' : '');
  if (me.dev) ['#account', '#logout'].forEach(s => $(s).classList.add('hidden'));
  $('#usersCard').classList.toggle('hidden', !me.is_admin);
  if (me.is_admin) api('users').then(renderUsers, () => {});
  filled = false;  // another user may have logged in: load their settings into the form
  screen('main');
  await load();
  // fetch the latest prices as soon as the app opens, then show them
  api('refresh', { method: 'POST', body: JSON.stringify({ auto: true }) }).then(r => r.prices === 'ok' && load(), () => {});
}
$('#loginForm').onsubmit = async e => {
  e.preventDefault();
  try {
    await api('login', { method: 'POST', body: JSON.stringify({ username: $('#user').value, password: $('#pw').value }) });
    $('#pw').value = ''; $('#loginErr').textContent = ''; boot();
  } catch (err) { $('#loginErr').textContent = err.message; }
};
$('#changeForm').onsubmit = async e => {
  e.preventDefault();
  if ($('#newPw').value !== $('#newPw2').value) return $('#changeErr').textContent = 'New passwords do not match';
  try {
    await api('account', { method: 'POST', body: JSON.stringify({ password: $('#curPw').value, new_username: $('#newUser').value, new_password: $('#newPw').value }) });
    boot();
  } catch (err) { $('#changeErr').textContent = err.message; }
};
$('#changeCancel').onclick = () => screen('main');
$('#account').onclick = () => openChange(false);
$('#logout').onclick = () => api('logout', { method: 'POST' }).then(() => screen('login'));
$('#refresh').onclick = async () => {
  flash('Refreshing…');
  try { const r = await api('refresh', { method: 'POST' }); await load(); flash(Object.entries(r).map(([k, v]) => `${k}: ${v}`).join(' · ')); }
  catch (e) { flash('Refresh: ' + e.message); }
};
const flash = t => { $('#status').textContent = t; clearTimeout(flash.t); flash.t = setTimeout(status, 5000); };

// ---------------------------------------------------------------- toolbar
function seg(id, cur, fn) {
  const el = $('#' + id), mark = v => $$('button', el).forEach(b => b.classList.toggle('on', b.dataset.v === v));
  mark(cur);
  el.onclick = e => { const v = e.target.dataset.v; if (v) { mark(v); fn(v); } };
  return mark;
}
seg('mode', mode, v => { store('mode', mode = v); build(); });
const markTab = seg('tabs', tab, v => onTab(v));
function onTab(v) {  // also used by home.js: the Usage section is the Consumption tab
  markTab(v); tab = v; hoverT = null; closeMenus();
  const c = D?.consumption;  // the Consumption tab opens on the last week of imported use when none is in view
  if (v === 'consumption' && c?.length && !c.some(r => r[0] * 1000 >= view.min && r[0] * 1000 < view.max)) {
    const end = (c.at(-1)[0] + D.consRes) * 1000; view = { min: Math.max(c[0][0] * 1000, end - 7 * DAY), max: end }; setPreset('custom');
  }
  build();
}
const check = (id, cur, fn) => { $('#' + id).checked = cur; $('#' + id).onchange = e => fn(e.target.checked); };
check('vat', vat, v => { vat = v; store('vat', v ? '1' : '0'); build(); });
check('avg', avgOn, v => { avgOn = v; store('avg', v ? '1' : '0'); update(); });
const markStyle = () => $$('#styleMenu [data-s]').forEach(b => b.setAttribute('aria-pressed', b.dataset.s === chartStyle));
function setStyle(v) { store('style', chartStyle = v); markStyle(); build(); }
markStyle();
check('tip', tipOn, v => {  // the box with the price of the touched point can cover most of the chart on a phone
  tipOn = v; store('tip', v ? '1' : '0');
  if (!chart) return;
  chart.options.plugins.tooltip.events = tipEvents();
  if (!v) { chart.setActiveElements([]); chart.tooltip.setActiveElements([], { x: 0, y: 0 }); }  // hide a box that is showing right now
  chart.update('none');
});

check('temp', tempOn, v => { tempOn = v; store('temp', v ? '1' : '0'); build(); });
check('wx', wxOn, v => { wxOn = v; store('wx', v ? '1' : '0'); build(); });
check('wind', windOn, v => { windOn = v; store('wind', v ? '1' : '0'); build(); });
// imported consumption (Consumption tab): read the file, save it in parts, then show its period
$('#cFile').onchange = async e => {
  const f = e.target.files[0], note = t => $('#cnote').textContent = t;
  e.target.value = '';  // the same file can be picked again
  if (!f) return;
  try {
    note(`Reading ${f.name}…`);
    const r = Consumption.parse(await Consumption.read(f)), N = 5000;
    for (let i = 0; i < r.rows.length; i += N) {
      note(`Saving ${r.rows.length} readings… ${Math.round(i / r.rows.length * 100)} %`);
      await api('consumption', { method: 'POST', body: JSON.stringify({ rows: r.rows.slice(i, i + N).map(([t, v]) => [t, +v.toFixed(5)]) }) });
    }
    const a = r.rows[0][0] * 1000, z = (r.rows.at(-1)[0] + r.res) * 1000;
    await load();
    tab = 'consumption'; markTab(tab); setPreset('custom'); build();
    await showRange(a, z);  // loads older prices first when the file reaches further back
    note(`Imported ${r.rows.length} readings of ${RES[r.res] || r.res / 3600 + ' h'}, ${dayFmt(a)} – ${dayFmt(z - 1)}` +
      (r.notes.length ? ` (${r.notes.join('; ')})` : '') + '.');
  } catch (err) { note('Import failed: ' + err.message); }
};
$('#cDel').onclick = async () => {
  if (!D?.consumption.length || !confirm('Delete all imported consumption? You can import the file again later.')) return;
  try { await api('consumption', { method: 'DELETE' }); await load(); $('#cnote').textContent = 'Imported consumption deleted.'; }
  catch (err) { $('#cnote').textContent = err.message; }
};

const midnight = (days = 0) => { const d = new Date(); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() + days); return +d; };
const defaultView = () => ({ min: midnight(-1), max: midnight(3) });  // yesterday … +2 days
const isoDate = ms => { const d = new Date(ms); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
async function showRange(min, max) {
  touched = 0;
  const need = Math.ceil((Date.now() - min) / DAY) + 1;
  if (need > loadedDays) {  // the period reaches further back than what is loaded: fetch it from the source first
    const days = Math.min(MAX_DAYS, need);
    $('#status').textContent = 'Loading prices for the selected period…';
    let note = '';
    try {
      const r = await api('history', { method: 'POST', body: JSON.stringify({ days }) });
      if (r.rows === 0) note = 'No older prices were returned by the source.';
      if (String(r.weather).startsWith('failed')) note += (note ? ' ' : '') + 'Older weather: ' + r.weather;
    } catch (e) { note = 'Cannot fetch older prices: ' + e.message; }
    await load(days);
    if (note) { flash(note); clearTimeout(flash.t); flash.t = setTimeout(status, 20000); }
  }
  setView(min, max);
}
let preset = 'default';  // the chosen period; moving or zooming the time makes it 'custom' (its dates are then shown)
function showPeriod() {
  if (!view) return;
  $('#from').value = isoDate(view.min); $('#to').value = isoDate(view.max - 1);
  $('#periodBtn').textContent = `${periodText(preset, view.min, view.max)} ▾`;
  $('#periodBtn').classList.toggle('custom', preset === 'custom');
  $$('#periodMenu [data-p]').forEach(b => b.setAttribute('aria-pressed', b.dataset.p === preset));
}
function setPreset(v) { preset = v; showPeriod(); }
const userView = (min, max) => { preset = 'custom'; setView(min, max); };

// the menus of the toolbar: one open at a time; a tap outside or Esc closes it
const closeMenus = keep => $$('[data-menu]').forEach(b => {
  if (b.dataset.menu === keep) return;
  $('#' + b.dataset.menu).hidden = true; b.setAttribute('aria-expanded', 'false');
});
$$('[data-menu]').forEach(b => b.onclick = () => {
  const m = $('#' + b.dataset.menu);
  closeMenus(b.dataset.menu); m.hidden = !m.hidden; b.setAttribute('aria-expanded', !m.hidden);
  if (b.dataset.menu === 'periodMenu') $('#dates').hidden = preset !== 'custom';
});
document.addEventListener('click', e => { if (e.target.isConnected && !e.target.closest('[data-menu], .menu')) closeMenus(); });
document.addEventListener('keydown', e => { if (e.key === 'Escape') closeMenus(); });
$('#periodMenu').addEventListener('click', e => {
  const v = e.target.closest('[data-p]')?.dataset.p;
  if (!v) return;
  setPreset(v);
  if (v === 'custom') { $('#dates').hidden = false; return; }
  closeMenus();
  if (v === 'default') { const d = defaultView(); showRange(d.min, d.max); }
  else showRange(midnight(-+v), midnight(2));
});
$('#styleMenu').addEventListener('click', e => { const v = e.target.closest('[data-s]')?.dataset.s; if (v) { closeMenus(); setStyle(v); } });
$('#exportBtn').addEventListener('click', () => closeMenus());
['from', 'to'].forEach(id => $('#' + id).onchange = () => {
  const a = $('#from').value, b = $('#to').value;
  if (!a || !b) return;
  setPreset('custom');
  const min = +new Date(a + 'T00:00'), max = +new Date(b + 'T00:00') + DAY;
  showRange(Math.min(min, max - DAY), Math.max(max, min + DAY));
});
$$('[data-z]').forEach(b => b.onclick = () => {
  const z = b.dataset.z;
  touched = 0;  // stop a still-running smooth scroll from moving the new view
  if (tab === 'grid' && z !== 'reset') return GridView.zoom(z === 'x+' ? -1 : 1);  // the grid: finer / coarser rows (15 min … 1 year)
  if (z === 'x+') zoomX(0.5); else if (z === 'x-') zoomX(2);
  else if (z === 'y+') { yZoom = Math.min(20, yZoom * 1.5); update(); }
  else if (z === 'y-') { yZoom = Math.max(1, yZoom / 1.5); if (yZoom < 1.01) yZoom = 1; update(); }
  else { yZoom = 1; yPos = 0.5; if (tab === 'grid') GridView.zoom(-99); preset = 'default'; const d = defaultView(); setView(d.min, d.max); }
});

// ---------------------------------------------------------------- data and chart
async function load(days = loadedDays) {
  try { D = await api('data?days_back=' + days); } catch (e) { if (e.message !== 'login required') flash('Cannot load data: ' + e.message); return; }
  loadedDays = Math.max(days, 60); S = D.settings; D.wx = WX.parse(D.weather);
  D.consumption ||= []; D.consRes = Consumption.resolution(D.consumption);
  if (!D.consumption.length) $('#chelp').open = true;  // nothing imported yet: show how to get the file
  if (!filled) { fillSettings(); filled = true; }
  Home.layout(S.ui_layout);  // the user's own layout (Signal, Studio or Calm), saved with their settings
  $('#wxPlace').textContent = S.wx_place;
  renderSchedule();
  if (!view) view = defaultView();
  build();
}
const css = v => getComputedStyle(document.body).getPropertyValue(v).trim();
const hm = d => new Date(d).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
const WD = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const dayFmt = ms => { const d = new Date(ms); return `${WD[d.getDay()]} ${d.getDate()}.${d.getMonth() + 1}.${d.getFullYear()}`; };
const fmt = v => v == null || !isFinite(v) ? '–' : v.toFixed(2);
const val = r => priceValue(S, r[0], r[1], mode, vat);
const lastActual = () => D.actual.length ? D.actual.at(-1)[0] : 0;
const showThr = () => tab !== 'consumption' && mode === S.alarm_basis && vat === S.alarm_vat;
let limCol = {};  // the colours of the high / low limit lines, read when the chart is built
const alarmVal = r => priceValue(S, r[0], r[1], S.alarm_basis, S.alarm_vat);  // the price the alarms check, whatever the chart shows
// a chart point (its price on the alarm basis in .a) at or above the high limit is red, at or below the low limit green
const limitColor = p => p?.a == null || tab === 'consumption' ? undefined
  : S.high_on && +p.a.toFixed(2) >= S.high ? limCol.hi : S.low_on && +p.a.toFixed(2) <= S.low ? limCol.lo : undefined;
const bucketStart = (ts, b) => { const off = -new Date(ts * 1000).getTimezoneOffset() * 60; return Math.floor((ts + off) / b) * b - off; };

function agg(rows, b, f, tail, g) {  // [[ts, v]] -> [{x, y}] averaged per bucket of b seconds (local time); g: also average g(r) into .a
  const out = []; let key = null, sum = 0, n = 0, sa = 0, lo = 0, hi = 0;  // with g, also the lowest and highest value in .lo / .hi
  const push = () => n && out.push(g ? { x: key * 1000, y: sum / n, a: sa / n, lo, hi } : { x: key * 1000, y: sum / n });
  for (const r of rows) {
    const k = b === 900 ? r[0] : bucketStart(r[0], b), v = f(r);
    if (k !== key) { push(); key = k; sum = 0; n = 0; sa = 0; lo = hi = v; }
    sum += v; n++; if (g) { sa += g(r); lo = Math.min(lo, v); hi = Math.max(hi, v); }
  }
  push();
  if (tail && out.length) out.push({ ...out.at(-1), x: out.at(-1).x + (out.length > 1 ? out.at(-1).x - out.at(-2).x : b * 1000) });
  return out;
}

function aggSum(rows, b, f = r => r[1]) {  // [[ts, v]] -> [{x, y}] summed per bucket (b >= the step of the rows); a gap breaks the line
  const out = []; let key = null, sum = 0;
  const push = () => { if (key == null) return; const prev = out.at(-1); if (prev && key * 1000 - prev.x > 1.5 * b * 1000) out.push({ x: prev.x + b * 1000, y: null }); out.push({ x: key * 1000, y: sum }); };
  for (const r of rows) {
    const k = b === 900 ? r[0] : bucketStart(r[0], b);
    if (k !== key) { push(); key = k; sum = 0; }
    sum += f(r);
  }
  push();
  if (out.length) out.push({ x: out.at(-1).x + b * 1000, y: out.at(-1).y });
  return out;
}

function extent() {
  const dv = defaultView(), la = lastActual(), first = D.actual.length ? D.actual[0][0] * 1000 : dv.min;
  if (tab === 'compare') return { min: Math.min(first, dv.min), max: la ? (la + 900) * 1000 : dv.max };
  if (tab === 'consumption' && D.consumption.length) {
    const c = D.consumption;
    return { min: Math.min(first, dv.min, c[0][0] * 1000), max: Math.max(dv.max, (la + 900) * 1000, (c.at(-1)[0] + D.consRes) * 1000) };
  }
  const ends = [la && la + 900, D.forecast.at(-1)?.[0] + 3600, D.wind.at(-1)?.[0]].filter(Boolean).map(t => t * 1000);
  return { min: Math.min(first, dv.min), max: Math.max(dv.max, ...ends) };
}
function setView(min, max) {
  if (!D) return;
  const e = extent(), span = Math.min(Math.max(max - min, MIN_SPAN), e.max - e.min);
  min = Math.max(e.min, Math.min(min, e.max - span));
  view = { min, max: min + span };
  update();
}
const zoomTo = (span, c, r) => userView(c - r * span, c - r * span + span);
const zoomX = (f, c = (view.min + view.max) / 2) => zoomTo((view.max - view.min) * f, c, (c - view.min) / (view.max - view.min));

function series() {
  const la = lastActual(), price = (label, rows, color, extra) => ({ label, rows, kind: 'price', borderColor: color, ...extra });
  const slot = Math.floor(Date.now() / 9e5) * 900;  // start of the current 15-min slot
  if (tab === 'consumption') return [
    { label: 'Consumption kWh', rows: D.consumption, kind: 'kwh', axis: 'y', borderColor: css('--cons'), backgroundColor: css('--cons-bg'), fill: 'origin' },
    price(`Price (${NAMES[mode]}) c/kWh`, D.actual, priceCol(), { axis: 'y1' }),
  ].filter(d => d.rows.length);
  const list = tab === 'compare' ? [
    price('Actual c/kWh', D.actual, priceCol()),
    price('Estimate before publish c/kWh', D.forecast.filter(r => r[0] <= la), css('--est'), { borderDash: [6, 4] }),
  ] : [
    price('Price c/kWh', D.actual.filter(r => r[0] <= slot), priceCol()),  // no shade under the prices: only the wind power is shaded
    price('Fixed future price c/kWh', D.actual.filter(r => r[0] >= slot), css('--fixed')),
    price('Estimate (not fixed) c/kWh', D.forecast.filter(r => r[0] > la), css('--est'), { borderDash: [6, 4] }),
  ];
  if (windOn) list.push(
    { label: 'Wind forecast MW', rows: D.wind, kind: 'wind', borderColor: css('--wind'), backgroundColor: css('--wind-bg'), fill: 'origin', tension: .3 },
    { label: 'Wind actual MW', rows: D.wind_actual, kind: 'wind', borderColor: css('--wind-act') });
  if (showTemp()) list.push({ label: 'Temperature °C', rows: D.wx.map(w => [w.t, w.temp]), kind: 'temp', borderColor: tempColor, tension: .35, borderWidth: 2.5,
    borderDash: [1, 5], borderCapStyle: 'round' });  // dotted, so it does not look like a price line (the estimate is dashed)
  return list.filter(d => d.rows.length);
}

function makeTicks(min, max, width) {
  const H = (max - min) / 36e5, n = s => Math.max(2, width / (s >= 24 ? 96 : 46));  // daily labels are wider (weekday, date, year)
  tickStep = [0.25, 0.5, 1, 2, 3, 6, 12, 24, 48, 168, 720, 2160, 4320, 8640].find(s => H / s <= n(s)) || 8640;  // 15 min … daily … monthly … yearly
  const months = tickStep >= 720 ? Math.round(tickStep / 720) : 0;  // month steps: 1, 3, 6, 12
  const d = new Date(min); d.setSeconds(0, 0);
  if (tickStep < 1) d.setMinutes(Math.floor(d.getMinutes() / (tickStep * 60)) * tickStep * 60);
  else {
    d.setMinutes(0);
    if (months) { d.setDate(1); d.setMonth(Math.floor(d.getMonth() / months) * months); }
    if (tickStep >= 24) d.setHours(0); else d.setHours(Math.floor(d.getHours() / tickStep) * tickStep);
  }
  const out = [];
  for (let i = 0; +d <= max && i < 400; i++) {
    if (+d >= min) out.push({ value: +d });
    if (months) d.setMonth(d.getMonth() + months); else if (tickStep >= 24) d.setDate(d.getDate() + tickStep / 24); else d.setMinutes(d.getMinutes() + tickStep * 60);
  }
  return out;
}
function tickLabel(value, i, ticks) {
  const d = new Date(value);
  if (tickStep >= 720) return tickStep === 8640 ? String(d.getFullYear()) : d.toLocaleDateString('en-GB', { month: 'short', year: 'numeric' });
  const p = i ? new Date(ticks[i - 1].value) : null, day = !p || p.toDateString() !== d.toDateString() ? dayFmt(d) : ' ';
  return tickStep >= 24 ? day : [hm(d), day];  // hours on top, day below
}

const overlay = {
  id: 'overlay', afterDatasetsDraw(c) {
    const { left, right, top, bottom } = c.chartArea, g = c.ctx, x = c.scales.x, y = c.scales.y;
    const hline = (v, color, label) => {  // limit lines and averages stay in the price panel (above the wind panel of the bar charts)
      const py = y.getPixelForValue(v); if (py < y.top || py > y.bottom) return;
      g.strokeStyle = g.fillStyle = color; g.setLineDash([4, 4]); g.beginPath(); g.moveTo(left, py); g.lineTo(right, py); g.stroke();
      if (label) {
        g.setLineDash([]); g.font = '600 12px sans-serif';
        const w = g.measureText(label).width + 10;
        g.fillStyle = '#fde047'; g.fillRect(left + 4, py - 18, w, 16);
        g.fillStyle = '#111827'; g.fillText(label, left + 9, py - 6);
      }
    };
    g.save(); g.lineWidth = 1;
    if (view.max - view.min <= 14 * DAY) {  // day separators
      g.strokeStyle = css('--grid-strong');
      for (let d = new Date(view.min); +d <= view.max; d.setDate(d.getDate() + 1)) {
        d.setHours(0, 0, 0, 0); const px = x.getPixelForValue(+d);
        if (px > left && px < right) { g.beginPath(); g.moveTo(px, top); g.lineTo(px, bottom); g.stroke(); }
      }
    }
    if (showThr()) { if (S.high_on) hline(S.high, css('--hi')); if (S.low_on) hline(S.low, css('--lo')); }
    if (showTemp() && c.scales.y2) {  // a faint 0 °C line, where the temperature turns from red to blue
      const py = c.scales.y2.getPixelForValue(0);
      if (py > top && py < y.bottom) { g.setLineDash([2, 4]); g.strokeStyle = TEMP.cold; g.globalAlpha = .6; g.beginPath(); g.moveTo(left, py); g.lineTo(right, py); g.stroke(); g.globalAlpha = 1; }
    }
    if (avgOn) {  // one average per part of the chart, drawn over that part; labels move up when they would overlap
      const placed = [];
      g.font = '600 12px sans-serif';
      for (const a of avgs) {
        const py = y.getPixelForValue(a.v), x0 = Math.max(left, x.getPixelForValue(a.x0)), x1 = Math.min(right, x.getPixelForValue(a.x1));
        if (py < y.top || py > y.bottom || x1 <= x0) continue;
        g.strokeStyle = a.color; g.lineWidth = 2; g.setLineDash([6, 3]);
        g.beginPath(); g.moveTo(x0, py); g.lineTo(x1, py); g.stroke();
        const text = `${a.name} ${fmt(a.v)}`, w = g.measureText(text).width + 14;
        let lx = Math.min(Math.max(x0 + 4, left + 4), right - w - 4), ly = py - 19;
        while (placed.some(p => lx < p.x + p.w && lx + w > p.x && ly < p.y + 17 && ly + 17 > p.y)) ly -= 19;
        if (ly < y.top) ly = Math.min(y.bottom - 17, py + 3 + placed.filter(p => p.y > py).length * 19);
        placed.push({ x: lx, y: ly, w });
        g.setLineDash([]); g.fillStyle = '#fde047'; g.fillRect(lx, ly, w, 17);
        g.fillStyle = a.color; g.fillRect(lx, ly, 4, 17);
        g.fillStyle = '#111827'; g.fillText(text, lx + 9, ly + 13);
      }
      g.lineWidth = 1;
    }
    if (sel != null) {
      const sx = x.getPixelForValue(sel * 1000);
      if (sx > left && sx < right) { g.setLineDash([2, 3]); g.strokeStyle = css('--muted'); g.beginPath(); g.moveTo(sx, top); g.lineTo(sx, bottom); g.stroke(); }
    }
    const nx = x.getPixelForValue(Date.now());
    if (nx > left && nx < right) { g.setLineDash([]); g.strokeStyle = css('--fg'); g.beginPath(); g.moveTo(nx, top); g.lineTo(nx, bottom); g.stroke(); }
    g.restore();
  },
};

// ---------------------------------------------------------------- A bars and B hourly bars with their range
const fade = (c, a) => {  // any CSS colour with opacity a (canvas cannot fade a colour by itself)
  const g = fade.g ||= document.createElement('canvas').getContext('2d');
  g.fillStyle = '#000'; g.fillStyle = c; const s = g.fillStyle;
  if (s[0] === '#') { const n = parseInt(s.slice(1), 16); return `rgba(${n >> 16},${n >> 8 & 255},${n & 255},${a})`; }
  return s.replace(/rgba?\(([^)]+)\)/, (m, p) => `rgba(${p.split(',').slice(0, 3).join(',')},${a})`);
};
const barColor = (d, p) => { const c = limitColor(p) || d.borderColor; return d.borderDash ? fade(c, .5) : c; };  // the estimate is paler
const priceBars = {  // one bar per point of each price dataset, from 0 to the price, as wide as its interval; B also gets the lowest-to-highest range
  id: 'priceBars', beforeDatasetsDraw(c) {
    const x = c.scales.x, y = c.scales.y, g = c.ctx, hourly = sty() === 'hourly';
    const base = Math.min(Math.max(y.getPixelForValue(0), y.top), y.bottom), cap = Math.max(bucket * 1000, 36e5) * 1.1;
    const now = Date.now();
    g.save(); g.beginPath(); g.rect(c.chartArea.left, y.top, c.chartArea.right - c.chartArea.left, y.bottom - y.top); g.clip();
    g.textAlign = 'center';
    c.data.datasets.forEach((d, i) => {
      if (d.kind !== 'price' || !c.isDatasetVisible(i)) return;
      const pts = d.data;
      for (let k = 0; k < pts.length; k++) {
        const p = pts[k], n = pts[k + 1], w = n && n.x - p.x <= cap ? n.x - p.x : Math.min(k ? p.x - pts[k - 1].x : bucket * 1000, cap);
        if (p.y == null || p.x + w < x.min || p.x > x.max) continue;
        let x0 = x.getPixelForValue(p.x), x1 = x.getPixelForValue(p.x + w);
        const gap = hourly ? Math.min(3, (x1 - x0) * .18) : (x1 - x0 > 4 ? .5 : 0);  // B: separate bars, A: touching columns
        x0 += gap / 2; x1 -= gap / 2;
        const lim = limitColor(p), past = p.x + w <= now, col = past && !d.borderDash ? fade(barColor(d, p), .55) : barColor(d, p);  // the past is paler
        if (hourly && p.hi > p.lo) {
          const a = y.getPixelForValue(p.hi), b = Math.max(y.getPixelForValue(p.lo), a + 1);
          g.fillStyle = fade(col, .3); g.fillRect(x0, Math.min(a, base), x1 - x0, Math.max(b, base) - Math.min(a, base));
        }
        const py = y.getPixelForValue(p.y), bw = x1 - x0;
        g.fillStyle = col; g.fillRect(x0, Math.min(py, base), Math.max(bw, 1), Math.abs(base - py));
        // ▲ / ▼ on bars past a limit (readable without telling red from green), and the price itself when the bar is wide enough
        const mark = lim === limCol.hi ? '▲' : lim === limCol.lo ? '▼' : '', top = Math.min(py, hourly && p.hi > p.lo ? y.getPixelForValue(p.hi) : py);
        let text = bw >= 24 ? (mark && bw >= 34 ? mark + ' ' : '') + (Math.abs(p.y) < 10 ? p.y.toFixed(1) : Math.round(p.y)) : bw >= 7 ? mark : '';
        if (!text) continue;
        g.font = `${bw >= 24 ? 600 : 400} ${bw >= 44 ? 12 : bw >= 24 ? 10 : 9}px sans-serif`;
        if (g.measureText(text).width > bw + 6) { text = mark; g.font = '9px sans-serif'; if (!text) continue; }
        g.fillStyle = lim || css('--fg'); g.globalAlpha = past ? .6 : 1;
        g.fillText(text, (x0 + x1) / 2, p.y < 0 ? Math.max(py, base) + 11 : top - 3);
        g.globalAlpha = 1;
      }
    });
    g.restore();
  },
};
function pointsAt(c, v) {  // each dataset's point whose interval holds the time v (ms)
  const out = [];
  c.data.datasets.forEach((d, i) => {
    if (!c.isDatasetVisible(i)) return;
    const pts = d.data; let lo = 0, hi = pts.length - 1, k = -1;
    while (lo <= hi) { const m = (lo + hi) >> 1; if (pts[m].x <= v) { k = m; lo = m + 1; } else hi = m - 1; }
    if (k >= 0 && pts[k].y != null && v - pts[k].x <= Math.max(bucket * 1000, 36e5) * 1.1) out.push({ element: c.getDatasetMeta(i).data[k], datasetIndex: i, index: k, dataset: d, raw: pts[k] });
  });
  return out;
}
const stepMode = (c, e) => pointsAt(c, c.scales.x.getValueForPixel(Chart.helpers.getRelativePosition(e, c).x));  // the default mode needs the pointer near a point

// the windows of sec seconds over the published prices from the current slot on: [{ ts, end, avg }] (cheapest 3 h, the cost helper)
function windows(sec) {
  const fut = D.actual.filter(r => r[0] >= Date.now() / 1000 - 900), step = fut.length > 1 ? fut[1][0] - fut[0][0] : 3600, n = Math.max(1, Math.round(sec / step)), out = [];
  let sum = 0;
  fut.forEach((r, i) => {
    sum += val(r);
    if (i >= n) sum -= val(fut[i - n]);
    if (i >= n - 1) out.push({ ts: fut[i - n + 1][0], end: r[0] + step, avg: sum / n });
  });
  return out;
}
const cheapest = () => windows(10800).reduce((x, y) => !x || y.avg < x.avg ? y : x, null);
const nightBands = () => +S.transfer_day > 0 && +S.transfer_night > 0 && +S.transfer_day !== +S.transfer_night;  // only when both rates are set and differ
const isNight = h => S.night_start > S.night_end ? h >= S.night_start || h < S.night_end : S.night_start <= h && h < S.night_end;
let best3 = null;  // the cheapest 3 h block, worked out when the chart is built
const bands = {  // behind the bars: the night-tariff hours and the cheapest 3 h block
  id: 'bands', beforeDatasetsDraw(c) {
    const { left, right, top, bottom } = c.chartArea, x = c.scales.x, g = c.ctx;
    const band = (a, b, col) => { const x0 = Math.max(left, x.getPixelForValue(a)), x1 = Math.min(right, x.getPixelForValue(b)); if (x1 > x0) { g.fillStyle = col; g.fillRect(x0, top, x1 - x0, bottom - top); } };
    g.save();
    if (nightBands() && view.max - view.min <= 31 * DAY) {
      const col = css('--night'), d = new Date(view.min); d.setMinutes(0, 0, 0);
      let start = null;
      for (let i = 0; +d <= view.max + 36e5 && i < 800; i++, d.setHours(d.getHours() + 1)) {
        const n = isNight(finHour(+d / 1000)) && +d < view.max;
        if (n && start == null) start = +d;
        if (!n && start != null) { band(start, +d, col); start = null; }
      }
    }
    if (best3) band(best3.ts * 1000, best3.end * 1000, fade(limCol.lo, .14));
    g.restore();
  },
};
const DAYS_ROW = 30;  // px above the price panel
const notes = {  // a summary of each day above the price panel (no line crosses it), and the label of the cheapest 3 h block
  id: 'notes', afterDatasetsDraw(c) {
    const { left, right } = c.chartArea, x = c.scales.x, y = c.scales.y, g = c.ctx, la = lastActual();
    g.save(); g.textAlign = 'center'; g.textBaseline = 'top';
    const label = (text, cx, ty, col, x0 = left, x1 = right) => {
      const w = g.measureText(text).width + 10, lx = Math.min(Math.max(cx - w / 2, x0 + 2, left), Math.min(x1, right) - w - 2);
      if (lx < left - 1) return;
      g.fillStyle = css('--card'); g.globalAlpha = .85; g.fillRect(lx, ty - 2, w, 16); g.globalAlpha = 1;
      g.fillStyle = col; g.fillText(text, lx + w / 2, ty);
    };
    if (view.max - view.min <= 14 * DAY) {
      for (const d = new Date(view.min); +d < view.max; d.setDate(d.getDate() + 1)) {
        d.setHours(0, 0, 0, 0);
        const a = +d, b = new Date(a).setDate(d.getDate() + 1), x0 = Math.max(left, x.getPixelForValue(a)), x1 = Math.min(right, x.getPixelForValue(b)), w = x1 - x0;
        if (w < 44) continue;
        const pub = D.actual.filter(r => r[0] * 1000 >= a && r[0] * 1000 < b), rows = pub.length ? pub : D.forecast.filter(r => r[0] > la && r[0] * 1000 >= a && r[0] * 1000 < b);
        if (!rows.length) continue;
        const v = rows.map(val), avg = v.reduce((s, z) => s + z, 0) / v.length, max = Math.max(...v), est = !pub.length;
        const name = w >= 70 ? `${WD[d.getDay()]} ${d.getDate()}.${d.getMonth() + 1}.` : WD[d.getDay()];
        const stats = w >= 150 ? `${est ? 'est. ' : ''}avg ${fmt(avg)} · max ${fmt(max)}` : w >= 70 ? `${est ? '≈ ' : 'avg '}${fmt(avg)}` : `${est ? '≈' : ''}${avg.toFixed(1)}`;
        g.font = '700 11px sans-serif'; g.fillStyle = css('--fg'); g.fillText(name, (x0 + x1) / 2, y.top - DAYS_ROW + 2);
        g.font = '11px sans-serif'; g.fillStyle = css('--muted'); g.fillText(stats, (x0 + x1) / 2, y.top - DAYS_ROW + 16);
      }
    }
    if (best3) {
      const x0 = x.getPixelForValue(best3.ts * 1000), x1 = x.getPixelForValue(best3.end * 1000);
      if (x1 > left && x0 < right) { g.font = '600 11px sans-serif'; label(`cheapest 3 h · avg ${fmt(best3.avg)}`, (Math.max(x0, left) + Math.min(x1, right)) / 2, y.top + 4, limCol.lo); }
    }
    g.restore();
  },
};

// the line above the bars: the point under the pointer or finger, otherwise the current 15 minutes (instead of a box over the bars)
function readout(items) {
  const el = $('#readout');
  if (!chart || !isBars(sty())) return;
  const nowMs = Date.now(), hovered = items?.find(i => i.dataset.kind === 'price');
  const at = hovered ? hovered.raw.x / 1000 : null;
  if (at !== hoverT) { hoverT = at; renderBreakdown(); }
  if (!items) items = pointsAt(chart, nowMs);
  const pr = items.find(i => i.dataset.kind === 'price');
  if (!items.length || !pr) { el.innerHTML = '<div><span class="hint">Move over the bars, or drag a finger along them, to read a price.</span></div><div></div>'; el.title = ''; return; }
  const t = pr.raw.x, end = t + Math.max(bucket, 900) * 1000, isNow = t <= nowMs && nowMs < end, c = limitColor(pr.raw);
  const kind = pr.dataset.borderDash ? 'estimate' : t > nowMs ? 'fixed' : 'published';
  // phone only (wider screens have the card): two fixed lines, so the chart does not jump; only the weather words at the end
  // of line 2 can be cut off (with …) on the narrowest screens, the title of the box then has the whole text
  const d = new Date(t), day = `${WD[d.getDay()]} ${d.getDate()}.${d.getMonth() + 1}.${d.getFullYear() === new Date().getFullYear() ? '' : d.getFullYear()}`;
  let h = `<div><span class="rp${c === limCol.hi ? ' hi' : c === limCol.lo ? ' lo' : ''}">${c === limCol.hi ? '▲ ' : c === limCol.lo ? '▼ ' : ''}${fmt(pr.raw.y)} c/kWh</span>` +
    `<b>${isNow ? 'Now · ' : ''}${day} ${hm(t)}</b></div><div><span>${bucket > 900 ? 'avg · ' : ''}${kind}</span>`;
  const wd = items.find(i => i.dataset.kind === 'wind'), tp = items.find(i => i.dataset.kind === 'temp');
  const w = showWx() ? WX.summarize(WX.between(D.wx, t / 1000, end / 1000), bucket >= 86400) : null;
  const near = [tp && `${tp.raw.y.toFixed(1)} °C`, w && `${Math.round(w.ms)} m/s`].filter(Boolean).join(' · ');
  if (near) h += `<span>${near}</span>`;
  if (wd) h += `<span>wind ${Math.round(wd.raw.y).toLocaleString('en-GB')} MW</span>`;
  if (w) h += `<span class="wxd">${WX.describe(w).replace(/^(Clear|Partly cloudy|Mostly cloudy|Cloudy), (?=.)/, '')}</span>`;  // rain or snow says more than the clouds
  el.innerHTML = h + '</div>'; el.title = [...el.children].map(x => [...x.children].map(c => c.textContent).join('  ')).filter(Boolean).join('\n');
  const wxd = $('.wxd', el), fits = () => wxd.scrollWidth <= wxd.clientWidth + 1;  // a narrow phone: one word ("sleet"), or none, rather than "mo…"
  if (wxd && !fits()) { wxd.textContent = w.fog && !w.kind ? 'fog' : w.kind || ['clear', 'cloudy', 'cloudy', 'cloudy'][w.sky]; if (!fits()) wxd.remove(); }
}

// a cell or day coloured by how far it is past a limit (the heatmap and the calendar)
const tint = (cls, v, amin, amax) => cls === 'mid' ? '' :
  ` style="background:color-mix(in srgb,var(--${cls}) ${Math.round(55 + 45 * (cls === 'hi' ? (v - S.high) / (amax - S.high || 1) : (S.low - v) / (S.low - amin || 1)))}%,var(--card))"`;

// ---------------------------------------------------------------- C heatmap: one row per day, the hourly average in each cell
function renderHeat() {
  const la = lastActual(), now = bucketStart(Math.floor(Date.now() / 1000), 3600) * 1000, a = view.min / 1000 - 3600, b = view.max / 1000 + 3600;
  const cells = new Map(), part = rows => rows.filter(r => r[0] >= a && r[0] < b);
  agg(part(D.forecast.filter(r => r[0] > la)), 3600, val, false, alarmVal).forEach(p => cells.set(p.x, { ...p, kind: 'est' }));
  agg(part(D.actual), 3600, val, false, alarmVal).forEach(p => cells.set(p.x, { ...p, kind: p.x > now ? 'fix' : 'pub' }));
  const al = [...cells.values()].map(p => +p.a.toFixed(2)), amax = Math.max(...al), amin = Math.min(...al);
  const head = '<tr><th></th>' + Array.from({ length: 24 }, (_, h) => `<th>${h % 3 ? '' : String(h).padStart(2, '0')}</th>`).join('') + '</tr>';
  const rows = [], d = new Date(view.min); d.setHours(0, 0, 0, 0);
  for (let i = 0; +d < view.max && i < 1100; i++, d.setDate(d.getDate() + 1)) {
    let tr = `<tr><th>${WD[d.getDay()]} <span>${d.getDate()}.${d.getMonth() + 1}.</span></th>`;
    for (let h = 0; h < 24; h++) {
      const t = new Date(d).setHours(h), p = cells.get(t);
      if (!p) { tr += '<td class="none"></td>'; continue; }
      const v = +p.a.toFixed(2), hi = S.high_on && v >= S.high, lo = !hi && S.low_on && v <= S.low, bg = tint(hi ? 'hi' : lo ? 'lo' : 'mid', v, amin, amax);
      const tip = `${dayFmt(t)} ${hm(t)}–${hm(t + 36e5)} · avg ${fmt(p.y)} c/kWh` + (p.hi > p.lo ? ` (${fmt(p.lo)} – ${fmt(p.hi)})` : '') +
        ` · ${{ pub: 'published price', fix: 'published future price (fixed)', est: 'estimate (not fixed)' }[p.kind]}`;
      const cls = [hi ? 'hi' : lo ? 'lo' : 'mid', p.kind, t === now && 'now', sel != null && sel * 1000 >= t && sel * 1000 < t + 36e5 && 'on'].filter(Boolean).join(' ');
      tr += `<td class="${cls}" data-t="${t}" title="${tip}"${bg}>${Math.round(p.y)}</td>`;
    }
    rows.push(tr + '</tr>');
  }
  return `<table id="heat"><thead>${head}</thead><tbody>${rows.join('')}</tbody></table>`;  // a cell picks its hour for the breakdown (Views.init)
}

// ---------------------------------------------------------------- weather row (icon, then wind m/s) and temperature
const WX_ROW = 50;  // px under the time labels
const showWx = () => wxOn && tab === 'prices' && D?.wx?.length > 0;
const showTemp = () => tempOn && tab === 'prices' && D?.wx?.length > 0;
let PAL = {}, TEMP = {}, wxCache = null;
function tempColor(ctx) {  // red above 0 °C, blue below, switching exactly at the zero line
  const c = ctx.chart, a = c.chartArea, y = c.scales.y2;
  if (!a || !y || !Number.isFinite(a.top + a.bottom)) return TEMP.warm;
  let f = (y.getPixelForValue(0) - a.top) / (a.bottom - a.top);
  f = Number.isFinite(f) ? Math.max(0, Math.min(1, f)) : 1;  // before the scale has a range the position is NaN: addColorStop(NaN) throws "The provided value is non-finite" (Safari)
  const key = `${a.top}|${a.bottom}|${f}`;
  if (TEMP.key !== key) {
    const gr = c.ctx.createLinearGradient(0, a.top, 0, a.bottom);
    gr.addColorStop(0, TEMP.warm); gr.addColorStop(f, TEMP.warm); gr.addColorStop(f, TEMP.cold); gr.addColorStop(1, TEMP.cold);
    Object.assign(TEMP, { key, gr });
  }
  return TEMP.gr;
}
const WX_STEPS = [0.25, 0.5, 1, 2, 3, 6, 12, 24, 48, 168];  // hours; then months, then years
function wxIntervals(x) {  // the shortest step that leaves room for an icon: at 15 min each hourly icon repeats 4 times, longer steps combine hours
  const px = (x.right - x.left) / (x.max - x.min), MIN = 40;
  const st = WX_STEPS.find(h => h * 36e5 * px >= MIN), unit = st ? '' : 30 * DAY * px >= MIN ? 'month' : 'year';
  const d = new Date(x.min);
  if (st && st < 1) d.setTime(Math.floor(x.min / (st * 36e5)) * st * 36e5);  // Finnish time is a whole number of hours from UTC
  else {
    d.setMinutes(0, 0, 0);
    if (st && st < 24) d.setHours(Math.floor(d.getHours() / st) * st);
    else {
      d.setHours(0);
      if (st === 168) d.setDate(d.getDate() - (d.getDay() + 6) % 7);  // weeks start on Monday
      if (unit) d.setDate(1);
      if (unit === 'year') d.setMonth(0);
    }
  }
  const next = t => { const n = new Date(t);
    if (unit === 'month') n.setMonth(n.getMonth() + 1); else if (unit === 'year') n.setFullYear(n.getFullYear() + 1);
    else if (st < 24) n.setTime(t + st * 36e5); else n.setDate(n.getDate() + st / 24);
    return +n; };
  const out = [];
  for (let a = +d, i = 0; a < x.max && i < 800; i++) {
    const b = next(a), px0 = x.getPixelForValue(Math.max(a, x.min)), px1 = x.getPixelForValue(Math.min(b, x.max));
    if (px1 - px0 >= 24) {  // too little of it in view for an icon: left out
      const w = WX.summarize(WX.between(D.wx, a / 1000, b / 1000), b - a >= 23 * 36e5);
      if (w) out.push({ cx: (px0 + px1) / 2, s: w });
    }
    a = b;
  }
  return out;
}
const weatherRow = {
  id: 'weatherRow', afterDraw(c) {
    if (!showWx()) return;
    const x = c.scales.x, { left, right } = c.chartArea, top = x.bottom + 4, g = c.ctx;
    const key = `${x.min}|${x.max}|${D.wx.length}|${D.wx.at(-1).t}|${c.width}`;
    if (wxCache?.key !== key) wxCache = { key, list: wxIntervals(x) };
    g.save();
    g.textBaseline = 'middle';
    g.beginPath(); g.rect(left - 4, top - 2, right - left + 8, WX_ROW); g.clip();
    g.font = '600 11px sans-serif'; g.textAlign = 'center';
    const fg = css('--fg');
    for (const { cx, s } of wxCache.list) {
      WX.draw(g, cx, top + 13, 26, s, PAL);
      g.fillStyle = fg; g.fillText(`${Math.round(s.ms)} m/s`, cx, top + 38);
    }
    g.restore();
  },
};

function freeCanvas() {  // a chart still attached to the canvas (a build() that overlapped another one) would stop the next one: "Canvas is already in use"
  chart?.destroy(); chart = null;
  if (typeof Chart !== 'undefined') Chart.getChart($('#chart'))?.destroy();
}

function build() {
  if (!D) return;
  markColorBtn();
  PAL = WX.palette(); TEMP = { warm: css('--t-warm'), cold: css('--t-cold') }; wxCache = null;
  $('.plot').classList.toggle('wx', showWx());
  $$('.prices-only').forEach(el => el.classList.toggle('hidden', tab !== 'prices'));
  $('.chartcard').classList.toggle('gridmode', tab === 'grid');
  $('.chartcard').classList.toggle('consmode', tab === 'consumption');
  const st = sty(), bars = isBars(st), panel = bars && windOn, html = HTML_VIEWS.includes(st), stat = STAT_VIEWS.includes(st);  // the bar charts put the wind power in its own panel
  limCol = { hi: css('--hi'), lo: css('--lo') };
  $('.chartcard').classList.toggle('htmlmode', html);
  $('.chartcard').classList.toggle('statmode', stat);
  $('.chartcard').classList.toggle('barmode', bars);
  if (html) {  // C heatmap, D cheapest hours, F calendar: a table or list instead of the chart
    chart?.destroy(); chart = null;
    renderCards(); renderBreakdown();
    $('#legend').textContent = Views.legend(st);
    bucket = null;
    setView(view.min, view.max);
    return status();
  }
  if (stat && typeof Chart !== 'undefined') {  // E typical day, G price vs wind: charts of the period without a time axis
    freeCanvas();
    renderCards(); renderBreakdown();
    chart = Views.makeChart(st, $('#chart'));
    $('#legend').textContent = Views.legend(st);
    bucket = null;
    setView(view.min, view.max);
    return status();
  }
  if (tab === 'grid') {  // the table instead of the chart (grid.js)
    chart?.destroy(); chart = null;
    renderCards(); renderBreakdown();
    $('#legend').textContent = '· red ▲ = at or above your high limit, green ▼ = at or below your low limit (on the Spot or Total cost column picked above, underlined) · violet rows = published future price (fixed) · grey italic rows = estimate (not fixed) · yellow = wind power MW (actual when there is one, otherwise the forecast)' +
      ` · temperature (red above 0 °C, blue below), wind m/s and weather in ${S.wx_place}`;
    setView(view.min, view.max);
    return status();
  }
  if (typeof Chart === 'undefined') { renderCards(); status(); return fatal('The chart library could not be loaded. Check the internet connection and reload.'); }
  freeCanvas();
  renderCards(); renderBreakdown();
  Chart.Interaction.modes.step ||= stepMode;
  const grid = { color: css('--grid') }, ticks = { color: css('--muted') }, small = innerWidth < 600;
  best3 = bars ? cheapest() : null;
  const datasets = series().map(d => ({ ...d, data: [], pointRadius: 0, borderWidth: d.borderWidth || (d.kind === 'wind' ? 1.5 : 2),
    stepped: d.kind === 'wind' || d.kind === 'temp' ? false : 'after', yAxisID: d.axis || { price: 'y', wind: 'y1', temp: 'y2' }[d.kind],
    ...d.kind === 'price' && (bars ? { showLine: false, backgroundColor: d.borderColor, borderDash: d.borderDash, pointHoverRadius: 3 }  // drawn as bars by priceBars
      : { segment: { borderColor: s => limitColor(s.chart.data.datasets[s.datasetIndex].data[s.p0DataIndex]) } }) }));  // a step takes the colour of its price
  const cons = tab === 'consumption';
  chart = new Chart($('#chart'), {
    type: 'line', data: { datasets }, plugins: [...bars ? [bands, priceBars, notes] : [], overlay, weatherRow],
    options: {
      responsive: true, maintainAspectRatio: false, animation: false, parsing: false, normalized: true,
      layout: { padding: { bottom: showWx() ? WX_ROW : 0 } },
      interaction: { mode: bars ? 'step' : 'x', intersect: false }, elements: { point: { hitRadius: 4 } },
      onClick: (evt, _, ch) => { pickPrice(ch.scales.x.getValueForPixel(evt.x) / 1000); ch.draw(); },
      onHover: bars ? (evt, _, ch) => readout(evt.type === 'mouseout' ? null : stepMode(ch, evt)) : undefined,
      scales: {
        x: { type: 'time', grid, afterBuildTicks: sc => { sc.ticks = makeTicks(sc.min, sc.max, sc.width || 600); },
          ticks: { ...ticks, autoSkip: false, maxRotation: 0, callback: tickLabel } },
        y: { grid, ticks: { ...ticks, callback: v => +v.toFixed(cons ? 2 : 1) }, title: { display: !small, text: cons ? 'kWh' : 'c/kWh', color: ticks.color },
          ...panel && { stack: 'p', stackWeight: 3, weight: 1 } },  // weight: the price panel above the wind panel
        y1: panel ? { position: 'left', stack: 'p', stackWeight: 1, min: 0, grid, ticks: { ...ticks, maxTicksLimit: 4,
            callback(v, i, t) { return i === t.length - 1 ? '' : Chart.Ticks.formatters.numeric.call(this, v, i, t); } },  // its top label would touch the lowest price
          title: { display: !small, text: 'wind MW', color: ticks.color } }
          : { display: tab !== 'compare' && (cons || windOn), position: 'right', min: cons ? undefined : 0, grid: { display: false }, ticks,
            title: { display: !small, text: cons ? 'c/kWh' : 'MW', color: ticks.color } },
        y2: { display: showTemp(), position: 'right', grid: { display: false }, ticks: { color: c => c.tick?.value <= 0 ? TEMP.cold : TEMP.warm, callback: v => v < tempLo - 1e-9 ? '' : +v.toFixed(1) + '°' },  // no labels in the wind panel
          title: { display: !small, text: '°C', color: css('--fg') } },  // tick labels: blue at or below 0 °C, red above; the title in the text colour
      },
      plugins: {
        legend: { display: tab !== 'prices', labels: { color: css('--fg'), boxWidth: 12, font: { size: small ? 10 : 12 } } },
        tooltip: { enabled: !bars, events: tipEvents(), filter: (it, i, all) => all.findIndex(o => o.datasetIndex === it.datasetIndex) === i, callbacks: {
          title: it => it.length ? `${dayFmt(it[0].parsed.x)} ${hm(it[0].parsed.x)}` + (bucket > 900 ? `–${hm(it[0].parsed.x + bucket * 1000)}` : '') : '',
          label: c => `${c.dataset.label}: ${c.parsed.y == null ? '–' : c.parsed.y.toFixed(c.dataset.kind === 'wind' ? 0 : c.dataset.kind === 'temp' ? 1 : 2)}` +
            (st === 'hourly' && c.raw.hi > c.raw.lo ? ` (${fmt(c.raw.lo)} – ${fmt(c.raw.hi)})` : ''),
          footer: it => {
            const k = it.find(i => i.dataset.kind === 'kwh'), e = k && costs.get(k.parsed.x);
            if (e) return `Cost ${e.eur.toFixed(2)} €${e.missing ? ' (some hours have no price)' : ''}`;
            if (!it.length || !showWx()) return '';  // the weather of that point: what the icon shows, the temperature and the wind
            const t = it[0].parsed.x / 1000, w = WX.summarize(WX.between(D.wx, t, t + bucket), bucket >= 86400);
            return w ? `${WX.describe(w)} · ${w.temp.toFixed(1)} °C · ${Math.round(w.ms)} m/s` : '';
          } } },
      },
    },
  });
  $('#legend').textContent = cons
    ? (D.consumption.length ? `· violet = your consumption, kWh per bar (one bar = the Resolution, longer when zoomed out) · line = price (${NAMES[mode]}, ${vat ? 'incl.' : 'excl.'} VAT) · tap a bar for its cost` : '')
    : tab === 'compare'
    ? '· solid = published day-ahead price · dashed = estimate made before the price was published'
    : `· ${st === 'hourly' ? 'hourly average bars, the pale bar behind each is the lowest to highest price in that hour' : 'one bar per interval of the Resolution (15 min when zoomed in)'}` +
      ' · charcoal (or your Price colour) = published price, paler once it has passed · violet = published future price (fixed) · pale orange = estimate (not fixed)' +
      ' · ▲ / ▼ = past your high / low limit · prices are written on the bars when zoomed in · green band = cheapest 3 h · the top row sums up each day' +
      (nightBands() ? ` · shaded = night transfer rate (${S.night_start}–${S.night_end})` : '') + (windOn ? ' · wind power MW in its own panel below' : '') +
      (showTemp() ? ' · dotted = temperature °C, red above 0, blue below' : '') + (showWx() ? ` · under the time: weather and wind m/s in ${S.wx_place}` : '');
  if (!cons) $('#legend').textContent += bars ? ' · a bar is red where the price is at or above your high alarm limit and green at or below your low limit (checked on the alarm basis)' : ' · the price curve is red where the price is at or above your high alarm limit and green at or below your low limit (checked on the alarm basis)';
  bucket = null;
  setView(view.min, view.max);
  status();
}

function yRange() {
  let lo = Infinity, hi = -Infinity;
  for (const d of chart.data.datasets) if (d.yAxisID === 'y')
    for (const p of d.data) if (p.y != null && p.x >= view.min - bucket * 1000 && p.x <= view.max) {
      lo = Math.min(lo, p.y); hi = Math.max(hi, p.y);
      if (sty() === 'hourly' && p.hi != null) { lo = Math.min(lo, p.lo); hi = Math.max(hi, p.hi); }  // B: room for the range behind the bars
    }
  if (!isFinite(lo)) return [0, 10];
  if (showThr()) for (const k of ['high', 'low']) if (S[k + '_on']) { lo = Math.min(lo, S[k]); hi = Math.max(hi, S[k]); }
  const pad = (hi - lo) * 0.08 || 1;
  return [axisFloor(lo, pad), hi + pad + (isBars(sty()) ? (hi - Math.min(0, lo)) * .08 : 0)];  // the bars: room for the cheapest 3 h label
}
function averages() {  // time-weighted averages of the visible past, fixed-future and estimated prices
  if (tab === 'consumption') return [];  // the info line has the averages of the used electricity
  const slot = Math.floor(Date.now() / 9e5) * 900, la = lastActual();
  const parts = tab === 'compare'
    ? [['avg actual', D.actual, '--price-line'], ['avg estimate', D.forecast.filter(r => r[0] <= la), '--est']]
    : [['avg past', D.actual.filter(r => r[0] <= slot), '--price-line'], ['avg fixed', D.actual.filter(r => r[0] > slot), '--fixed'],
      ['avg estimate', D.forecast.filter(r => r[0] > la), '--est']];
  return parts.map(([name, rows, color]) => {
    const vis = visible(rows);
    let sw = 0, sv = 0, w = 0;
    vis.forEach((r, i) => { w = Math.min(3600, (vis[i + 1]?.[0] ?? r[0] + 900) - r[0]); sw += w; sv += val(r) * w; });
    return sw && { name, color: color === '--price-line' ? priceCol() : css(color), v: sv / sw, x0: vis[0][0] * 1000, x1: (vis.at(-1)[0] + w) * 1000 };
  }).filter(Boolean);
}
function visible(rows) { const a = view.min / 1000, b = view.max / 1000; return rows.filter(r => r[0] >= a && r[0] < b); }

function update() {
  if (tab === 'grid' && view) { GridView.render(); showPeriod(); renderBreakdown(); return; }
  const st = sty(), bars = isBars(st);
  if (HTML_VIEWS.includes(st) && view) {  // C heatmap, D cheapest hours, F calendar
    bucket = st === 'calendar' ? 86400 : 3600; avgs = averages();
    $('#htmlview').innerHTML = st === 'heat' ? renderHeat() : Views[st]();
    syncScroll(); info(); renderBreakdown(); return showPeriod();
  }
  if (STAT_VIEWS.includes(st) && view) {  // E typical day, G price vs wind: the published hours of the period
    if (!chart) return;
    bucket = 3600; avgs = averages(); Views.updateChart(st, chart);
    syncScroll(); info(); renderBreakdown(); return showPeriod();
  }
  if (!chart || !view) return;
  const W = chart.chartArea?.width || 600, span = view.max - view.min;
  let b = BUCKETS.find(x => span / 1000 / x <= W / 2) || 86400;
  if (tab === 'consumption') b = Math.max(b, D.consRes);  // never finer than the meter readings
  if (st === 'hourly') b = Math.max(b, 3600);  // B: hourly averages (longer when zoomed out)
  if (b !== bucket) {
    bucket = b;
    for (const d of chart.data.datasets) d.data = d.kind === 'kwh' ? aggSum(d.rows, b) : agg(d.rows, d.kind === 'temp' ? Math.max(b, 3600) : b, d.kind === 'price' ? val : r => r[1], d.kind === 'price' && !bars, d.kind === 'price' && alarmVal);
    costs = new Map();
    if (tab === 'consumption') {
      chart.options.scales.y.title.text = `kWh per ${RES[b]}`;  // what each interval cost: kWh × its price (spot or total cost, with or without VAT, as chosen above)
      priced = Consumption.priced(D.consumption, D.actual, D.consRes, val);
      for (const [t, kwh, p] of priced) {
        const k = (b === 900 ? t : bucketStart(t, b)) * 1000, e = costs.get(k) || { eur: 0, missing: false };
        if (p == null) e.missing = true; else e.eur += kwh * p / 100;
        costs.set(k, e);
      }
    }
  }
  const markers = span / 1000 / b <= W / 14;  // few enough points in view: draw each data point
  for (const d of chart.data.datasets) {
    d.pointRadius = markers && !(bars && d.kind === 'price') ? 2.5 : 0;
    d.pointBackgroundColor = d.kind === 'price' ? (c => limitColor(c.raw) || d.borderColor) : d.borderColor;
  }
  avgs = averages();
  Object.assign(chart.options.scales.x, { min: view.min, max: view.max });
  let [lo, hi] = yRange(); lo = Math.floor(lo); hi = Math.ceil(hi);
  const h = (hi - lo) / yZoom, top = hi - yPos * (hi - lo - h);
  Object.assign(chart.options.scales.y, { min: top - h, max: top });
  const temps = chart.data.datasets.find(d => d.kind === 'temp')?.data.filter(p => p.x >= view.min - 36e5 && p.x <= view.max).map(p => p.y);
  if (temps?.length) {
    const lo = Math.floor(Math.min(...temps) - 1), hi = Math.ceil(Math.max(...temps) + 1);
    tempLo = lo;  // the scale is stretched down so the curve stays above the wind panel, but nothing of it (labels, zero line) is drawn below the price panel
    Object.assign(chart.options.scales.y2, { min: chart.options.scales.y1.stack ? hi - (hi - lo) * 4 / 3 : lo, max: hi });
  }
  chart.options.layout.padding.top = bars && span <= 14 * DAY ? DAYS_ROW : 0;  // room above the price panel for the day summaries
  chart.update('none');
  syncScroll(); info(); readout(); renderBreakdown();
  showPeriod();
}

function info() {
  let t = `Resolution ${RES[bucket]}`;
  if (avgOn) t += ` · ${avgs.map(a => `${a.name} ${fmt(a.v)}`).join(' · ') || 'no prices in view'} c/kWh (${NAMES[mode]}, ${vat ? 'incl.' : 'excl.'} VAT)`;
  if (tab === 'consumption') {  // use and cost in view, and what timing the use saved against an even use
    const a = view.min / 1000, b = view.max / 1000, vis = priced.filter(r => r[0] >= a && r[0] < b);
    if (!D.consumption.length) t = 'No consumption imported yet: download it from Oma Datahub and use ⬆ Import consumption above.';
    else if (!vis.length) t += ' · no imported consumption in this period';
    else {
      let kwh = 0, pk = 0, eur = 0, ps = 0, n = 0, miss = 0;
      for (const [, k, p] of vis) { kwh += k; if (p == null) { miss++; continue; } pk += k; eur += k * p / 100; ps += p; n++; }
      const mine = pk ? eur * 100 / pk : null, even = n ? ps / n : null;
      t += ` · used ${kwh.toFixed(1)} kWh · cost ${eur.toFixed(2)} € (${NAMES[mode]}, ${vat ? 'incl.' : 'excl.'} VAT)`;
      if (mine != null) t += ` · you paid on average ${fmt(mine)} c/kWh, the average price was ${fmt(even)}` +
        (even > 0.5 && Math.abs(mine - even) >= 0.005 ? ` (${mine < even ? 'timing saved' : 'timing cost'} ${Math.abs((1 - mine / even) * 100).toFixed(1)} %)` : '');
      if (miss) t += ` · ⚠ ${miss} reading${miss === 1 ? '' : 's'} without a price, not in the cost`;
    }
  }
  if (tab === 'compare') {  // hourly comparison of estimate vs actual in view
    const hourly = rows => { const m = new Map(); agg(visible(rows), 3600, val).forEach(p => m.set(p.x, p.y)); return m; };
    const a = hourly(D.actual), f = hourly(D.forecast); let n = 0, err = 0, bias = 0;
    f.forEach((v, x) => { if (a.has(x)) { n++; err += Math.abs(v - a.get(x)); bias += v - a.get(x); } });
    t += n ? ` · estimate error avg ${fmt(err / n)} c/kWh, bias ${bias >= 0 ? '+' : ''}${fmt(bias / n)} (${n} h)` : ' · no estimates recorded for this period yet';
  }
  if (STAT_VIEWS.includes(sty())) t = t.replace(/^Resolution [^·]*/, 'Hourly prices of the period ') + Views.info();
  $('#info').textContent = t;
}

// ---------------------------------------------------------------- scrollbars, pinch, pan
let expectH = -1, expectV = -1, dragging = false;
const userActive = el => dragging || Date.now() - touched < 1000 || el.matches(':hover');
for (const el of [$('#hscroll'), $('#vscroll')]) {
  el.addEventListener('pointerdown', () => dragging = true);
  ['wheel', 'touchmove', 'keydown'].forEach(ev => el.addEventListener(ev, () => touched = Date.now(), { passive: true }));
}
addEventListener('pointerup', () => { if (dragging) touched = Date.now(); dragging = false; });
function syncScroll() {
  const e = extent(), full = e.max - e.min, span = view.max - view.min, h = $('#hscroll'), v = $('#vscroll');
  h.firstElementChild.style.width = Math.max(100, full / span * 100) + '%';
  const maxH = h.scrollWidth - h.clientWidth;
  h.scrollLeft = expectH = Math.round(full > span ? (view.min - e.min) / (full - span) * maxH : 0);
  v.classList.toggle('off', yZoom <= 1);
  v.firstElementChild.style.height = yZoom * 100 + '%';
  v.scrollTop = expectV = Math.round(yPos * (v.scrollHeight - v.clientHeight));
}
$('#hscroll').addEventListener('scroll', ({ target: h }) => {
  if (!userActive(h)) { if (Math.abs(h.scrollLeft - expectH) >= 2) h.scrollLeft = expectH; return; }
  const e = extent(), span = view.max - view.min, maxH = h.scrollWidth - h.clientWidth;
  const min = e.min + (maxH ? h.scrollLeft / maxH : 0) * (e.max - e.min - span);
  userView(min, min + span);
});
$('#vscroll').addEventListener('scroll', ({ target: v }) => {
  if (!userActive(v)) { if (Math.abs(v.scrollTop - expectV) >= 2) v.scrollTop = expectV; return; }
  const maxV = v.scrollHeight - v.clientHeight;
  yPos = maxV ? v.scrollTop / maxV : 0.5;
  update();
});
const cv = $('#chart'), pxToMs = px => px / chart.chartArea.width * (view.max - view.min);
const centerOf = clientX => chart.scales.x.getValueForPixel(clientX - cv.getBoundingClientRect().left);
cv.addEventListener('wheel', e => {  // trackpad pinch arrives as ctrl+wheel (Chrome, Edge, Firefox)
  if (!panZoom()) return;
  if (e.ctrlKey) { e.preventDefault(); zoomX(Math.exp(e.deltaY * 0.01), centerOf(e.clientX)); }
  else if (Math.abs(e.deltaX) > Math.abs(e.deltaY)) { e.preventDefault(); const d = pxToMs(e.deltaX); userView(view.min + d, view.max + d); }
}, { passive: false });
let g0 = null, t0 = null;  // Safari trackpad pinch uses gesture events
cv.addEventListener('gesturestart', e => {
  if (!panZoom()) return;
  e.preventDefault(); if (t0) return;
  const c = centerOf(e.clientX); g0 = { span: view.max - view.min, c, r: (c - view.min) / (view.max - view.min) };
});
cv.addEventListener('gesturechange', e => { if (!g0) return; e.preventDefault(); if (!t0) zoomTo(g0.span / e.scale, g0.c, g0.r); });
cv.addEventListener('gestureend', e => { if (g0) e.preventDefault(); g0 = null; });
cv.addEventListener('mouseleave', () => readout());  // back to now
const tdist = t => Math.hypot(t[0].clientX - t[1].clientX, t[0].clientY - t[1].clientY);
cv.addEventListener('touchstart', e => {  // phone/tablet: pinch to zoom, drag sideways to pan
  if (!panZoom()) { t0 = null; return; }
  const t = e.touches, s = view.max - view.min;
  if (t.length === 2) { const c = centerOf((t[0].clientX + t[1].clientX) / 2); t0 = { n: 2, d: tdist(t), s, c, r: (c - view.min) / s }; }
  else if (t.length === 1) t0 = { n: 1, x: t[0].clientX, y: t[0].clientY, min: view.min, s };
}, { passive: true });
cv.addEventListener('touchmove', e => {
  const t = e.touches;
  if (!t0) return;
  if (t.length === 2 && t0.n === 2) { e.preventDefault(); zoomTo(t0.s * t0.d / tdist(t), t0.c, t0.r); }
  else if (t.length === 1 && t0.n === 1) {
    const dx = t[0].clientX - t0.x;
    if (Math.abs(dx) > Math.abs(t[0].clientY - t0.y)) { const m = t0.min - pxToMs(dx); userView(m, m + t0.s); }
  }
}, { passive: false });
cv.addEventListener('touchend', e => { if (!e.touches.length) t0 = null; });

// ---------------------------------------------------------------- cards and status
function renderCards() {  // the Now page (home.js) shows the current price, the day's numbers and the helper in the chosen layout
  Views.helper();
  Home.render();
}
const INFO = {
  now: 'Price of the current 15-minute slot: the spot price or your total cost (buttons above the chart), with or without VAT (checkbox).',
  transfer: 'Your network transfer fee for this hour (day or night rate) plus electricity tax, from the Costs settings. It does not depend on the market.',
  today: "Average of today's prices. The small numbers are today's lowest and highest price.",
  tomorrow: "Average of tomorrow's prices, lowest and highest. The actual prices are released at 14:15 Finnish time and this site is updated around 14:20.",
  cheap: 'Start time of the cheapest 3-hour block in the already published prices from now on, and its average price. Good for laundry, dishwasher or car charging.',
  wind: 'Latest wind power production in Finland (or the forecast) in megawatts. More wind usually means cheaper electricity.',
};
// all cost parts of one slot (seconds), as HTML: the Explore card, and the breakdown of the Now page (home.js)
function breakdownHtml(t, isNow) {
  const la = lastActual();
  let row = t < la + 900 ? D.actual.filter(r => r[0] <= t).at(-1) : null, est = false;
  if (!row) { row = D.forecast.filter(r => r[0] <= t).at(-1); est = true; }
  if (!row) return '<p class="hint">No price for this time. Tap a bar in the chart.</p>';
  const p = priceParts(S, row[0], row[1]), exT = p.spotEx + (p.total - p.spotEx - p.vatOnSpot) / p.k, ms = row[0] * 1000;
  const kind = est ? 'est' : ms > Date.now() ? 'fix' : 'pub';
  const parts = [['Spot price excl. VAT', p.spotEx, 'c1'], [`VAT ${S.vat} % on spot`, p.vatOnSpot, 'c2'], ['Provider margin', p.margin, 'c3'], ['Other per kWh', p.other, 'c3'],
    [`Transfer (${p.night ? 'night' : 'day'})`, p.transferFee, 'c4'], ['Electricity tax', p.tax, 'c5'], ...p.monthly ? [['Monthly fees per kWh', p.monthly, 'c6']] : []];
  const pos = parts.reduce((a, x) => a + Math.max(0, x[1]), 0) || 1;
  return `<p class="bd-when">${dayFmt(ms)} ${hm(ms)}${isNow ? ' · now' : ''} <span class="tag k-${kind}">${{ pub: 'published price', fix: 'fixed, still to come', est: 'estimate' }[kind]}</span></p>
    <p class="bd-total"><b>${fmt(p.total)}</b> <small>c/kWh incl. VAT</small></p>
    <div class="stack" aria-hidden="true">${parts.filter(x => x[1] > 0).map(x => `<i class="${x[2]}" style="flex:${(x[1] / pos).toFixed(4)}"></i>`).join('')}</div>
    <table>${parts.map(([l, v, c]) => `<tr><td><i class="dotk ${c}"></i>${l}</td><td>${fmt(v)}</td></tr>`).join('')}` +
    `<tr class="sum"><td>Total incl. VAT</td><td>${fmt(p.total)}</td></tr><tr class="muted"><td>Total excl. VAT</td><td>${fmt(exT)}</td></tr>` +
    `<tr class="muted trm"><td>Transmission cost (transfer + tax)</td><td>${fmt(p.transmission)}</td></tr></table>`;
}
// The Explore tab's price card: the price under the pointer, else the picked one, else now
let hoverT = null;
function spanOf(t) {  // [from, to] in seconds of the bar, cell or row that holds the time t
  if (tab === 'grid') return GridView.span(t);
  const st = sty(), step = HTML_VIEWS.includes(st) ? (st === 'calendar' ? 86400 : 3600) : Math.max(bucket || 900, 900);
  const a = step === 900 ? Math.floor(t / 900) * 900 : bucketStart(Math.floor(t), step);
  return [a, a + step];
}
function cardHtml(t) {  // t: seconds, or null for now
  const [a, b] = t == null ? [Math.floor(Date.now() / 9e5) * 900, Math.floor(Date.now() / 9e5) * 900 + 900] : spanOf(t);
  const la = lastActual(), inside = r => r[0] >= a && r[0] < b;
  let rows = D.actual.filter(inside), est = false;
  if (!rows.length) { rows = D.forecast.filter(r => r[0] > la && inside(r)); est = rows.length > 0; }
  if (!rows.length) {  // a 15-min slot inside an hourly price
    est = a >= la + 900;
    const r = (est ? D.forecast : D.actual).filter(r => r[0] <= a).at(-1);
    if (r && a - r[0] < 3600) rows = [[a, r[1]]];
  }
  if (!rows.length) return '<p class="hint">No price for this time.</p>';
  const p = avgParts(S, rows), mean = f => rows.reduce((x, r) => x + f(r), 0) / rows.length;
  const price = mean(val), parts = breakdownRows(S, p, mode, vat), pos = parts.reduce((x, r) => x + Math.max(0, r[1]), 0) || 1;
  const now = Date.now() / 1000, kind = t == null ? 'Now' : est ? 'Estimate' : a > now ? 'Fixed, still to come' : 'Published';
  const other = mode === 'spot' ? `total cost ${fmt(mean(r => priceValue(S, r[0], r[1], 'total', vat)))}`
    : vat ? `${fmt(mean(r => priceValue(S, r[0], r[1], mode, false)))} excl. VAT` : `${fmt(mean(r => priceValue(S, r[0], r[1], mode, true)))} incl. VAT`;
  const when = b - a <= 900 ? `${dayFmt(a * 1000)} ${hm(a * 1000)}` : b - a < 86400 ? `${dayFmt(a * 1000)} ${hm(a * 1000)}–${hm(b * 1000)}`
    : b - a < 2 * 86400 ? dayFmt(a * 1000) : `${shortDate(a * 1000)} – ${shortDate(b * 1000 - 1)}`;
  const alarm = mean(alarmVal), level = S.high_on && +alarm.toFixed(2) >= S.high ? 'hi' : S.low_on && +alarm.toFixed(2) <= S.low ? 'lo' : '';
  const windRows = [D.wind_actual, D.wind].map(l => l.filter(r => r[0] >= a && r[0] < Math.max(b, a + 3600))).find(l => l.length);
  const wind = windRows && (b - a < 3600 ? windRows[0][1] : windRows.reduce((x, r) => x + r[1], 0) / windRows.length);
  const w = D.wx?.length ? WX.summarize(WX.between(D.wx, a, Math.max(b, a + 3600)), b - a >= 86400) : null;
  const range = rows.length > 1 ? rows.map(val) : null;
  return `<div class="bdc"><div class="head"><div class="when">${when}</div>` +
    `<div class="total">${fmt(price)}<small>c/kWh</small></div><div class="ex">${kind}${range ? ' · average' : ''} · ${other}</div></div>` +
    `<div class="stack" aria-hidden="true">${parts.filter(r => r[1] > 0).map(r => `<i class="${r[2]}" style="flex:${(r[1] / pos).toFixed(4)}"></i>`).join('')}</div>` +
    `<div class="brows">${parts.map(([l, v, c]) => `<div><i class="dotk ${c}"></i><span>${l}</span><b>${fmt(v)}</b></div>`).join('')}</div>` +
    `<div class="extra">${level ? `<b class="${level}">${level === 'hi' ? '▲ high price' : '▼ low price'}</b>` : ''}` +
    `${range ? `<span>Range ${fmt(Math.min(...range))} – ${fmt(Math.max(...range))}</span>` : ''}` +
    `${wind != null ? `<span>Wind ${Math.round(wind).toLocaleString('en-GB')} MW</span>` : ''}` +
    `${w ? `<span>${w.temp.toFixed(1)} °C · ${Math.round(w.ms)} m/s · ${WX.describe(w)}</span>` : ''}</div></div>`;
}
function renderBreakdown() {
  if (!D) return;
  const t = hoverT ?? sel;
  $('#breakdown').innerHTML = cardHtml(t) + (sel != null && hoverT == null ? '<button type="button" class="linkbtn" id="bdNow">Back to now</button>' : '');
}
function pickPrice(t) {  // a tapped bar, cell or row; a phone has no room for the card, so it slides up as a sheet
  sel = t; renderBreakdown();
  if (innerWidth < 600 && tab !== 'consumption') Home.sheet('Price breakdown', cardHtml(t));
}
$('#breakdown').addEventListener('click', e => { if (e.target.id === 'bdNow') { sel = null; renderBreakdown(); chart?.draw(); } });
function status() {
  if (!D) return;
  const la = lastActual();
  const end = (la + 900) * 1000;
  $('#status').textContent = `Published prices until ${la ? `${dayFmt(end)} ${hm(end)}` : '–'}` +
    ` · Fingrid ${D.fingrid ? 'on' : 'off'}` + (D.errors?.length ? ' · ⚠ ' + D.errors.join(' · ') : '');
  $('#sideStatus').textContent = la ? `Prices published until ${WD[new Date(la * 1000).getDay()]} ${hm(la * 1000)}` : '';
}

GridView.init();
Views.init();
Home.init();
matchMedia('(prefers-color-scheme: dark)').addEventListener('change', build);
let rz; addEventListener('resize', () => { clearTimeout(rz); rz = setTimeout(() => { bucket = null; update(); }, 250); });
document.addEventListener('visibilitychange', () => !document.hidden && $('#main:not(.hidden)') && load());
setInterval(() => $('#main:not(.hidden)') && load(), 5 * 60 * 1000);
boot();

// ---------------------------------------------------------------- price line colour (the box after Email alerts)
const SWATCHES = [['', 'Default'], ['#000000', 'Black'], ['#1f2937', 'Charcoal'], ['#64748b', 'Slate'], ['#e5e7eb', 'Light grey'],
  ['#1e3a8a', 'Navy'], ['#2563eb', 'Blue'], ['#0284c7', 'Sky'], ['#92400e', 'Brown'], ['#ca8a04', 'Gold']];  // no red / green: those are the limits
const cdlg = $('#colorDialog');
function priceCol() { return S.price_color || css('--price-line'); }
function markColorBtn() { $('#lineColorBtn span').style.background = priceCol(); }
async function setPriceColor(c) {
  cdlg.close();
  try { await putSettings({ price_color: c }); markColorBtn(); build(); flash('Saved ✓'); } catch (e) { flash('Not saved: ' + e.message); }
}
$('#swatches').innerHTML = SWATCHES.map(([c, n]) => `<button type="button" data-c="${c}"${c ? '' : ' class="auto"'} title="${n}${c ? ' ' + c : ': charcoal, light grey in dark mode'}"><i${c ? ` style="background:${c}"` : ''}></i>${n}</button>`).join('');
$('#swatches').onclick = e => { const b = e.target.closest('[data-c]'); if (b) setPriceColor(b.dataset.c); };
$('#customColor').onchange = e => setPriceColor(e.target.value);
$('#colorCancel').onclick = () => cdlg.close();  // Esc closes the window too, without a change
$('#lineColorBtn').onclick = () => {
  $$('#swatches [data-c]').forEach(b => b.classList.toggle('on', b.dataset.c === (S.price_color || '')));
  $('#customColor').value = /^#[0-9a-f]{6}$/i.test(S.price_color) ? S.price_color : '#1f2937';
  cdlg.showModal();
};
