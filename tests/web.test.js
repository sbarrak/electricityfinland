// Frontend tests: node --test tests   (Node 18+, no packages)
const test = require('node:test'), assert = require('node:assert'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const web = f => fs.readFileSync(path.join(__dirname, '..', 'web', f), 'utf8');
const ctx = vm.createContext({ Intl, Math, Date, Number, String, Map, Object, Array, Set });
vm.runInContext(web('costs.js') + '\n;this.priceParts = priceParts; this.priceValue = priceValue; this.finHour = finHour; this.composeMessage = composeMessage;', ctx);
const { priceParts, priceValue, finHour, composeMessage } = ctx;
const S = { vat: 25.5, margin: 0.6, other: 0, transfer_day: 3, transfer_night: 1, tax: 0, night_start: 22, night_end: 7,
  monthly_provider: 0, monthly_transfer: 0, monthly_kwh: 0, spread_monthly: false };
const at = (iso) => Date.parse(iso) / 1000;
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.006, `${a} != ${b}`);

test('total = spot + VAT + margin + transfer + tax (screenshot case, 2.75)', () => {
  const t = at('2026-11-10T05:15:00+02:00'), p = priceParts(S, t, 0.92);
  near(p.total, 2.75); near(p.vatOnSpot, 0.23); near(p.transferFee, 1.0);
  near(priceValue(S, t, 0.92, 'total', true), 2.75); near(priceValue(S, t, 0.92, 'total', false), 2.19);
});

test('transmission cost = transfer fee + electricity tax', () => {
  const p = priceParts({ ...S, tax: 2.827 }, at('2026-11-10T12:00:00+02:00'), 1);
  near(p.transmission, 3 + 2.827);
});

test('day / night rate uses Finnish time whatever the browser time zone is', () => {
  assert.strictEqual(finHour(at('2026-11-10T23:30:00+02:00')), 23);
  assert.strictEqual(finHour(at('2026-07-10T00:10:00+03:00')), 0);  // summer time
  assert.strictEqual(priceParts(S, at('2026-11-10T23:30:00+02:00'), 1).night, true);
  assert.strictEqual(priceParts(S, at('2026-11-10T12:00:00+02:00'), 1).night, false);
});

test('a missing or non-finite time does not throw (page error "The provided value is non-finite")', () => {
  for (const t of [NaN, undefined, Infinity, null]) assert.doesNotThrow(() => priceParts(S, t, 1));
  assert.ok(Number.isNaN(finHour(NaN)));
});

test('the same number comes out in every process time zone', () => {
  const { execFileSync } = require('node:child_process');
  const code = `const vm=require('vm'),fs=require('fs');const c=vm.createContext({Intl,Math,Date,Number,String,Map,Object,Array,Set});` +
    `vm.runInContext(fs.readFileSync(${JSON.stringify(path.join(__dirname, '..', 'web', 'costs.js'))},'utf8')+';this.f=finHour',c);console.log(c.f(${at('2026-11-10T23:30:00+02:00')}))`;
  for (const tz of ['Europe/Helsinki', 'America/New_York', 'Asia/Tokyo']) assert.strictEqual(execFileSync('node', ['-e', code], { env: { ...process.env, TZ: tz } }).toString().trim(), '23');
});

test('price breakdown lists the transmission cost', () => assert.match(web('app.js'), /Transmission cost \(transfer \+ tax\)/));

test('default period is -1 day … +2 days', () => {
  assert.match(web('app.js'), /defaultView = \(\) => \(\{ min: midnight\(-1\), max: midnight\(3\) \}\)/);
  assert.match(web('index.html'), /−1 day … \+2 days/); assert.doesNotMatch(web('index.html'), /−3 days/);
  assert.doesNotMatch(web('home.js'), /midnight\(-3\)/);
});

test('readout boxes have fixed lines (Now: three, Explore on a phone: two)', () => {
  assert.match(web('style.css'), /\.readout\{display:block;height:6\.2em;overflow:hidden/);
  assert.match(web('style.css'), /\.readout>div\{[^}]*flex-wrap:nowrap[^}]*height:1\.6em/);
  const home = web('home.js'), app = web('app.js');
  assert.match(home.slice(home.indexOf('function readoutHtml')), /<\/b><\/div>`.*<div><span class="rp.*<\/div><div>.*<\/div>`;/s);
  assert.match(app, /<\/b><\/div><div><span>.*<\/span>`;/); assert.match(web('layout.css'), /#exploreSlot \.readout\{height:3\.8em/);
});

test('readout text is in the text colour, not grey', () => {
  assert.match(web('style.css'), /\.readout span:not\(\.rp\):not\(\.hint\)\{color:var\(--fg\)\}/);
  assert.match(web('layout.css'), /\.readout \.tag\{[^}]*color:var\(--fg\)/);
});

test('temperature labels and zero line stay inside the price panel', () => {
  const app = web('app.js');
  assert.match(app, /v < tempLo - 1e-9 \? ''/); assert.match(app, /py < y\.bottom\) \{ g\.setLineDash\(\[2, 4\]\); g\.strokeStyle = TEMP\.cold/);
});

test('chart canvas is freed before a new chart is made', () => assert.match(web('app.js'), /Chart\.getChart\(\$\('#chart'\)\)\?\.destroy\(\)/));

test('an empty fee box is not saved as 0', () => assert.match(web('app.js'), /el\.type === 'number' && el\.value\.trim\(\) === ''\) return/));

test('browser-only mode sends nothing without WhatsApp / email set up', () => {
  const l = web('local.js');
  assert.match(l, /if \(canSend\(s\)\) for \(const due of dueMessages\(s\)\)/); assert.match(l, /skipped: no CallMeBot API key/);
});

test('temperature gradient never gets a NaN colour stop (Safari: "The provided value is non-finite")', () => {
  const app = web('app.js');
  assert.match(app, /f = Number\.isFinite\(f\) \? Math\.max\(0, Math\.min\(1, f\)\) : 1/);
  // run tempColor with a scale that has no range yet
  const stops = [], ctx2 = vm.createContext({ Math, Number, TEMP: { warm: 'r', cold: 'b' } });
  const fn = app.slice(app.indexOf('function tempColor'), app.indexOf('const WX_STEPS'));
  vm.runInContext(fn + ';this.tempColor = tempColor', ctx2);
  const chart = { chartArea: { top: 10, bottom: 100 }, scales: { y2: { getPixelForValue: () => NaN } },
    ctx: { createLinearGradient: () => ({ addColorStop: (o) => { if (!Number.isFinite(o)) throw new TypeError('The provided value is non-finite'); stops.push(o); } }) } };
  assert.doesNotThrow(() => ctx2.tempColor({ chart }));
});

test('changed page files have a new cache-busting version', () => {
  const h = web('index.html');
  assert.match(h, /costs\.js\?v=17/); assert.match(h, /app\.js\?v=35/); assert.match(h, /home\.js\?v=4/); assert.match(h, /style\.css\?v=22/); assert.match(h, /layout\.css\?v=4/);
  assert.match(h, /grid\.js\?v=3/); assert.match(h, /views\.js\?v=2/);
});

test('no built-in 14:00 message: 14:25 is a removable default, tomorrow is fetched from 14:20', () => {
  const l = web('local.js');
  assert.match(l, /extra_time_1: '14:25'/); assert.match(l, /const out = \[\], seen = new Set\(\);/); assert.match(l, /FETCH_AT = 14 \* 60 \+ 20/);
  assert.doesNotMatch(l, /daily|SEND_HOUR/);
  for (const f of ['app.js', 'home.js', 'views.js', 'index.html', 'local.js']) assert.doesNotMatch(web(f), /14:00|13:45/, f);
  assert.match(web('home.js'), /released at 14:15 and updated here around 14:20/);
});

test('prices are fetched only while missing, estimates every hour', () => {
  const l = web('local.js');
  assert.match(l, /if \(missing && t - last\.p > 300\)/); assert.match(l, /t - last\.f > 3600\) \{ last\.f = t; await track\('forecast', fetchForecasts\)/);
});

test("tomorrow's prices (00:00-23:59) are sent once fetched, in the server and in standalone mode", () => {
  const l = web('local.js');
  assert.match(l, /tomorrow_on: true/); assert.match(l, /function tomorrowMessage/); assert.match(l, /periodMessage\(s, a, b, list, false, b - 60\)/);
  assert.match(web('costs.js'), /to: daystamp\(to \?\? b\)/);
  assert.match(web('app.js'), /'tomorrow_on'/);
});

// Explore tab: one row of controls and the breakdown card above the chart
vm.runInContext(';this.breakdownRows = breakdownRows; this.avgParts = avgParts; this.periodText = periodText; this.axisFloor = axisFloor;', ctx);

test('breakdown lists only the cost parts that are set, the same rows for every hour', () => {
  const s = { ...S, margin: 0, other: 0, transfer_day: 3, transfer_night: 0, tax: 2.827 };
  const labels = t => ctx.breakdownRows(s, priceParts(s, at(t), 1)).map(r => r[0]);
  assert.deepStrictEqual([...labels('2026-11-10T12:00:00+02:00')], ['Spot price', 'VAT 25.5 %', 'Transfer (day)', 'Electricity tax']);
  assert.deepStrictEqual([...labels('2026-11-10T23:30:00+02:00')], ['Spot price', 'VAT 25.5 %', 'Transfer (night)', 'Electricity tax']);
});

test('a longer bar shows the average of its prices', () => {
  const p = ctx.avgParts(S, [[at('2026-11-10T12:00:00+02:00'), 2], [at('2026-11-10T12:15:00+02:00'), 4]]);
  near(p.spotEx, 3); near(p.total, (priceValue(S, at('2026-11-10T12:00:00+02:00'), 2, 'total', true) + priceValue(S, at('2026-11-10T12:15:00+02:00'), 4, 'total', true)) / 2);
});

test('period button says the choice, and picked dates in full', () => {
  const a = +new Date(2026, 11, 6), b = +new Date(2026, 11, 10);
  assert.strictEqual(ctx.periodText('default', a, b), '−1 … +2 days');
  assert.strictEqual(ctx.periodText('7', a, b), 'Last week');
  assert.strictEqual(ctx.periodText('custom', a, b), '6.12.2026 – 9.12.2026');
});

test('price axis starts at 0 unless there are negative prices', () => {
  assert.strictEqual(ctx.axisFloor(0.4, 2), 0); assert.strictEqual(ctx.axisFloor(3, 5), 0); assert.strictEqual(ctx.axisFloor(-4, 1), -5);
});

test('Explore has one toolbar row and the breakdown above the chart', () => {
  const h = web('index.html'), explore = h.slice(h.indexOf('data-page="explore"'), h.indexOf('data-page="usage"'));
  assert.ok(explore.indexOf('id="breakdown"') < explore.indexOf('id="exploreSlot"'));
  assert.strictEqual(explore.match(/class="bar"/g).length, 1);
  for (const id of ['periodMenu', 'styleMenu', 'moreMenu', 'from', 'to', 'avg', 'temp', 'wx', 'wind', 'tip', 'exportBtn', 'legend']) assert.match(explore, new RegExp(`id="${id}"`), id);
  assert.doesNotMatch(explore, /<select/);
});

test('the weather row has the unit on each value, not a lone label', () => assert.doesNotMatch(web('app.js'), /fillText\('m\/s'/));

test('breakdown rows add up to the price the chart shows (Spot / Total cost, with or without VAT)', () => {
  const t = at('2026-11-10T12:00:00+02:00'), p = priceParts(S, t, 2);
  for (const kind of ['spot', 'total']) for (const v of [true, false])
    near(ctx.breakdownRows(S, p, kind, v).reduce((a, r) => a + r[1], 0), priceValue(S, t, 2, kind, v));
});

test('WhatsApp message lists the 3 cheapest and most expensive hours, the email every hour (same as the server)', () => {
  const a = at('2026-12-16T00:00:00+02:00'), spot = [9, 11, 10, 9.5, 10, 10, 12, 13, 12, 13, 14, 15, 17, 15, 13, 12, 12, 12, 13, 13, 14, 13, 14, 14];
  const rows = spot.map((v, i) => [a + 3600 * i, v / 1.255]);
  const s = { ...S, alarm_basis: 'spot', alarm_vat: true, high_on: false, low_on: false, high: 20, low: 2, summary_on: true,
    msg_summary: 'Electricity prices {from} – {to}\nAverage {avg}', msg_high: '', msg_low: '' };
  const m = composeMessage(s, rows, a, a + 86400);
  assert.ok(m.wa.includes('*Cheapest hours*\n00:00  9.00\n03:00  9.50\n02:00  10.00'), m.wa);
  assert.ok(m.wa.includes('*Most expensive hours*\n12:00  17.00\n11:00  15.00\n13:00  15.00'), m.wa);
  assert.ok(!m.wa.includes('Hourly prices') && !m.wa.includes('07:00'));
  assert.ok(m.text.includes('Hourly prices') && m.text.includes('07:00  13.00') && !m.text.includes('Cheapest hours'));
});
