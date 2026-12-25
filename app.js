/* The phone: its pages, what happens when they are touched, and the look of the whole page. */
(() => {
const { canvas, dotText, svg, DAY, clock, al, blend, light } = Art, T$ = window.THEMES, ORDER = Object.keys(T$);
const $ = (q, r = document) => r.querySelector(q), $$ = (q, r = document) => [...r.querySelectorAll(q)];
const still = matchMedia('(prefers-reduced-motion: reduce)');
const root = document.documentElement, screen = $('#screen'), views = $('#views'), bar = $('#tabs');
const S = { theme: ORDER.includes(location.hash.slice(1)) ? location.hash.slice(1) : 'aura', tab: 'today', stack: [], water: 1.4, tally: [130, 64, 115], add: [], k: 1, cards: 0, medal: 'sport-running', chip: 'chip-30' };
let T = T$[S.theme];
const now = new Date(), fmt = (o, d = now) => d.toLocaleDateString('en-US', o), DATE = fmt({ month: 'short', day: 'numeric' }), LONG = fmt({ weekday: 'short', month: 'short', day: 'numeric' });
const dayOf = (n) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + n);

/* ---- small parts ---- */
/** A figure: "7h 12m", "78%", "1.4 L". Letters are its units and stand smaller. */
function fig(t, size, c = '') {
  const parts = String(t).split(/([a-z%/₂×]+[a-z/]*)/i).filter(Boolean);
  if (T.dots) return `<span class="fig dotted">${parts.map((s) => /^[\d.:,+−–\-\s]+$/.test(s) ? dotText(s.trim(), size / 9.6, c || undefined) : `<i style="font-size:${Math.max(11, size * .4)}px">${s}</i>`).join('')}</span>`;
  return `<span class="fig" style="font-size:${(size * T.fig.k).toFixed(1)}px${c ? `;color:${c}` : ''}">${parts.map((s) => /[a-z%₂×]/i.test(s) ? `<i>${s}</i>` : s).join('')}</span>`;
}
const words = (t, q) => T.dots ? dotText(t, q) : t;
const chev = svg('fwd', 15);
const ICON = { night: 'moon', energy: 'bolt', heart: 'heart', breath: 'wind', move: 'bolt', body: 'scale', food: 'cup', coach: 'spark' };
/** A card. `t` is what it is about: it gives the colour. `go` opens a page. */
function card(t, body, { title = '', side = '', go = '', cls = '', icon, label } = {}) {
  const c = T.tone[t] || T.ink, tag = go ? 'button' : 'div';
  const head = title ? `<span class="ch"><span class="ct">${icon === false ? '' : `<em class="ci">${svg(icon || ICON[t] || 'spark', 15)}</em>`}<b>${title}</b></span><span class="cs">${side}${go ? chev : ''}</span></span>` : '';
  return `<${tag} class="card ${cls}" data-t="${t}" style="--c:${c}"${go ? ` data-go="${go}" type="button"` : ''}${label ? ` aria-label="${label}"` : ''}>${head}${body}</${tag}>`;
}
const row = (...a) => `<div class="row">${a.join('')}</div>`, bars = (o, w = 0) => canvas('bar', w || 322, T.bar === 'marker' ? 36 : T.bar === 'dots' ? 12 : T.bar === 'sand' ? 14 : 12, o);
const three = (...a) => `<span class="three">${a.map(([v, l]) => `<span>${fig(v, 23)}<small>${l}</small></span>`).join('')}</span>`;
const scoreOf = { sleep: { v: .91, n: '91', label: 'Sleep', sub: '7h 12m', y: .84, topic: 'night' }, recovery: { v: .78, n: '78', u: '%', label: 'Recovery', sub: 'HRV 66 ms', y: .71, topic: 'energy' }, strain: { v: 11.4 / 21, n: '11.4', label: 'Strain', sub: 'Target 10.7–14.5', y: .39, lo: 10.7 / 21, hi: 14.5 / 21, topic: 'move' } };
const ringO = (k, more = {}) => { const s = scoreOf[k]; return { k, v: s.v, c: T.sc[k], y: s.y, topic: s.topic, ...(s.lo ? { lo: s.lo, hi: s.hi } : {}), ...more }; };
const waterText = () => S.water.toFixed(S.water * 10 % 1 > .01 ? 2 : 1).replace(/0$/, (m, i, a) => a.at(-2) === '.' ? '0' : '');

function ringButton(k, size) {
  const s = scoreOf[k], col = ['outline', 'neon'].includes(T.ring) && T.ring === 'outline' || T.inside || T.ring === 'donut' ? T.sc[k] : '';
  return `<button class="rb" data-go="${k}" type="button" aria-label="${s.label} ${s.n}${s.u || ''}. Open.">
    <span class="rg" style="width:${size}px;height:${size}px">${canvas('ring', size, size, ringO(k))}<span class="rv">${fig(s.n + (s.u && !['panel', 'glance'].includes(T.head) ? s.u : ''), size * (T.inside ? .25 : .275), col)}${T.inside ? `<u style="color:${T.sc[k]}">${s.label}</u><small>${k === 'strain' ? 'of 21' : s.sub}</small>` : ''}</span></span>
    ${T.inside ? '' : `<span class="rl">${s.label}${['donut', 'outline'].includes(T.ring) ? '' : chev}</span>${['clay', 'flare', 'summit'].includes(S.theme) ? `<small>${s.sub}</small>` : ''}`}</button>`;
}
const rings = (size) => `<div class="rings">${(T.order || ['sleep', 'recovery', 'strain']).map((k) => ringButton(k, size)).join('')}</div>`;
const orb = (id = '') => `<div class="orb" ${id} aria-hidden="true">${`<svg class="ticks" viewBox="-153 -153 306 306">${Array.from({ length: 72 }, (_, i) => `<path d="M0-140v${i % 6 ? 7 : 12}" transform="rotate(${i * 5})"/>`).join('')}</svg>`}<i class="og"></i><i class="or"></i><span class="ob"><i class="os"></i></span><span class="ow"><b>In</b><b>Hold</b><b>Out</b><b>Hold</b></span></div>`;

const HEAD = {
  orb: () => orb() + `<div class="pills">${['sleep', 'recovery', 'strain'].map((k) => `<button class="pill" type="button" data-go="${k}" style="--c:${T.sc[k]}"><em>${svg({ sleep: 'moon', recovery: 'heart', strain: 'bolt' }[k], 17)}</em><span>${fig(scoreOf[k].n + (scoreOf[k].u || ''), 21)}<small>${scoreOf[k].label}</small></span></button>`).join('')}</div>`,
  rings: () => rings(T.ringGlow ? 122 : T.ring === 'neon' ? 118 : 104) + (T.yesterday ? '<p class="yest"><i></i>Yesterday</p>' : ''),
  panel: () => `<div class="panel">${rings(T.ring === 'threads' ? 116 : 110)}</div>`,
  outline: () => `<div class="card headcard" data-t="heart" style="--c:${T.tone.heart}">${rings(104)}</div>`,
  cards: () => `<div class="hc">${['sleep', 'recovery', 'strain'].map((k) => `<div class="card" data-t="${scoreOf[k].topic}" style="--c:${T.sc[k]}"><span class="ch"><em class="ci">${svg({ sleep: 'moon', recovery: 'heart', strain: 'bolt' }[k], 15)}</em>${chev}</span>${ringButton(k, 88)}</div>`).join('')}</div>`,
  glance: () => `<div class="glance"><button type="button" data-go="recovery" class="rb" aria-label="Recovery 78. Open."><span class="rg" style="width:112px;height:112px">${canvas('ring', 112, 112, ringO('recovery'))}<span class="rv">${fig('78', 32)}</span></span><span class="rl">Recovery</span></button><div><button type="button" data-go="strain"><span>${fig('11.4', 30)}<u>Strain</u><small>2,140 kcal</small></span>${canvas('bar', 232, 22, { v: 11.4 / 21, c: T.sc.strain, lo: .51, hi: .69 })}</button><button type="button" data-go="sleep"><span>${fig('7h 12m', 30)}<u>Sleep 91</u></span>${canvas('bar', 232, 22, { v: .91, c: T.sc.sleep })}</button></div></div>`,
  glow: () => `<button type="button" class="dialb" data-go="recovery" aria-label="Recovery 78 percent. Open."><span class="rg" style="width:276px;height:276px">${canvas('ring', 276, 276, ringO('recovery', { hours: 1 }))}<span class="rv"><small>Recovery</small>${dotText('78', 7)}<small>%</small></span></span></button>` + row(card('move', `${fig('11.4', 30)}${bars({ v: 11.4 / 21, c: T.sc.strain }, 146)}`, { title: 'Strain', go: 'strain', icon: false }), card('night', `${fig('91', 30)}${bars({ v: .91, c: T.sc.sleep }, 146)}`, { title: 'Sleep', go: 'sleep', icon: false })),
  sentence: () => `<p class="say"><span>${LONG}</span>You slept <b data-go="sleep" style="color:${T.sc.sleep}">7h 12m</b>, <b>38m</b> short of your need. Sleep is <b style="color:${T.sc.sleep}">91</b>, recovery <b style="color:${T.sc.recovery}">78%</b>. HRV is <b>66 ms</b>, within your normal.</p><div class="row">${['recovery', 'sleep'].map((k) => `<button type="button" class="sandbar" data-go="${k}" aria-label="${scoreOf[k].label}">${canvas('bar', 176, 14, { k, v: scoreOf[k].v, c: T.sc[k] })}</button>`).join('')}</div>`,
};
const SVEA = [
  ['coach', 'spark', 'Right inside your target', 'Strain 11.4 fits today’s target of 10.7–14.5, set from a recovery of 78%. Bed by 22:50 covers tonight’s need.', '21:10'],
  ['night', 'moon', 'Bed by 22:50', 'You were 38m short last night. An early night brings you back to your need.', '20:30'],
  ['body', 'drop', 'Nearly there with water', '800 ml to go to reach your 2.2 L.', '19:45'],
];
const stack = () => `<div class="deck" data-own="x">${SVEA.map((_, i) => SVEA[(i + S.cards) % 3]).map(([t, ic, h, b, at], i) => `<div class="dk" style="--i:${i}" ${i ? 'aria-hidden="true"' : ''}>${card(t, `<h4>${h}</h4><p>${b}</p>`, { title: t === 'coach' ? 'Svea' : 'For tonight', icon: ic, side: at, cls: 'svea' })}</div>`).reverse().join('')}</div>`;
const legend = () => `<span class="legend">${[['Awake', 'awake'], ['REM', 'rem'], ['Light', 'light'], ['Deep', 'deep']].map(([n, k]) => `<span><i style="background:${T.st[k]}"></i>${n}</span>`).join('')}</span>`;
const night = (h = 84) => { const lanes = ['tracks', 'dots', 'sand'].includes(T.night) || S.theme === 'volt', w = lanes ? 278 : 326; return `<span class="night">${lanes ? '<span class="ln"><i>Awake</i><i>REM</i><i>Light</i><i>Deep</i></span>' : ''}${canvas('night', w, h, {})}</span><span class="ends"><span>23:24</span><span>07:02</span></span>${lanes ? '' : legend()}`; };
const day = () => card('heart', `<span class="read" aria-live="off">${fig('66', 26)}<small><b>bpm</b> · now</small></span><span class="scrub" data-own="x" role="slider" tabindex="0" aria-label="Heart rate through the day" aria-valuemin="0" aria-valuemax="${DAY.length - 1}" aria-valuenow="${DAY.length - 1}" aria-valuetext="${DAY.at(-1)} beats per minute at 21:41">${canvas('day', 326, 172, {})}<i class="sl"></i><i class="sd"></i></span>`, { title: 'Your day', icon: 'wave', side: '23:24 → now', cls: 'daycard' });
const water = () => card('body', `<span class="wr"><span class="rg" style="width:92px;height:92px">${T.bar === 'dots' || T.ring === 'sphere' ? canvas('ring', 92, 92, { style: 'arc', k: 'water', v: S.water / 2.2, c: '#fff' }) : canvas('ring', 92, 92, { style: { glow: 'glow', glass: 'glass', threads: 'arc', sand: 'sand', donut: 'donut', outline: 'outline', neon: 'neon', thin: 'thin', dial: 'dial' }[T.ring], k: 'water', topic: 'body', v: Math.min(1, S.water / 2.2), c: T.tone.body })}<em>${svg('drop', 24)}</em></span><span class="wt">${fig(waterText(), 29)}<small> of 2.2 L</small><b>${S.water >= 2.2 ? 'Goal met' : S.water > 1.5 ? 'On pace' : '600 ml behind'}</b><small>${S.water >= 2.2 ? 'Nothing left to do' : 'Next glass around 22:05'}</small></span></span><button type="button" class="plus" data-do="water" aria-label="Add a glass of water">${svg('plus', 20)}</button>`, { title: 'Water', icon: 'drop', cls: 'water' });
const events = () => [...S.add, ['drop', 'body', 'Water', '4 today', '20:55'], ['lift', 'move', 'Strength', '48m · 318 kcal · 121 bpm', '17:20'], ['cup', 'food', 'Coffee', 'Flat white', '08:40'], ['moon', 'night', 'Sleep', '7h 12m', '07:02']];
const list = (a) => a.map(([ic, t, n, s, at]) => `<span class="li" style="--c:${T.tone[t]}"><em>${svg(ic, 17)}</em><span><b>${n}</b><small>${s}</small></span><small>${at}</small></span>`).join('');
const tile = (t, ic, n, v, tag, seed, up = 0, go = '') => card(t, `${fig(v, 25)}<small class="tag">${tag}</small>${canvas('spark', 146, 34, { seed, up, c: T.tone[t] })}`, { title: n, icon: ic, cls: 'tile', go });
const top = (title, buttons = '', sub = '') => `<header class="top"><div><h2>${words(title, 2.9)}</h2>${sub ? `<small>${sub}</small>` : ''}</div><span class="tb">${buttons}</span></header>`;
const round = (ic, go, label) => `<button type="button" class="ro" data-go="${go}" aria-label="${label}">${svg(ic, 19)}</button>`;
const batt = `<button type="button" class="bat" data-go="you" aria-label="Strap battery 60%. Open You."><svg viewBox="0 0 26 13" width="24" height="12" aria-hidden="true"><rect x=".6" y=".6" width="21.500" height="11.800" rx="3.600" fill="none" stroke="currentColor" stroke-opacity=".5"/><rect x="2.300" y="2.300" width="11" height="8.400" rx="2.100" fill="var(--ok)"/><path d="M23.600 4.300v4.400c.9-.3 1.500-1.200 1.500-2.200s-.6-1.900-1.500-2.200z" fill="currentColor" opacity=".5"/></svg>60%</button>`;
const detail = (title) => `<header class="top det"><button type="button" class="ro" data-back aria-label="Back">${svg('back', 19)}</button><h2>${words(title, 2.9)}</h2><span class="ro ghost"></span></header>`;
const chipDay = '<p class="when"><span>Today</span></p>';
const big = (k, size, sub) => { const s = scoreOf[k], c = T.ring === 'donut' || T.inside || T.ring === 'outline' ? T.sc[k] : ''; return `<div class="big"><span class="rg" style="width:${size}px;height:${size}px">${canvas('ring', size, size, ringO(k))}<span class="rv">${T.ring === 'glow' ? `<small>${s.label}</small>${dotText(s.n, 8)}<small>${s.u || (k === 'strain' ? 'of 21' : 'score')}</small>` : `${fig(s.n + (s.u || ''), size * .27, c)}<small>${sub}</small>`}</span></span></div>`; };
const range = (t, n, v, lo, hi, at, note) => card(t, `<span class="rgv">${fig(v, 27)}<small>${note}</small></span>${bars({ v: at, lo, hi, c: T.tone[t], k: 'plain' })}`, { title: n, icon: { breath: 'wind', heart: 'heart', body: 'wave' }[t] });
const trophy = (id, n, of, sub, v) => `<button type="button" class="tr" data-medal="${id}"><canvas class="coin" data-coin="${id}" style="width:52px;height:52px" aria-hidden="true"></canvas><span><b>${n}<small>${of}</small></b><small>${sub}</small>${canvas('bar', 238, 8, { v, c: T.green, k: 'recovery' })}</span></button>`;

const PAGES = {
  today: () => {
    const title = T.head === 'sentence' ? `<header class="top"><span class="tb">${round('gear', 'looks', 'Settings: look and feel')}</span><span class="tb">${batt}</span></header>` : T.ring === 'glass' ? `<header class="top end"><span class="tb">${batt}${round('gear', 'looks', 'Settings: look and feel')}</span></header><div class="peak"><small>${LONG}</small><h2>Today</h2></div>` : T.ring === 'threads' ? top('Today', batt + round('gear', 'looks', 'Settings: look and feel'), LONG) : top(`Today, ${DATE}`, batt + round('gear', 'looks', 'Settings: look and feel'));
    const tiles = T.head === 'orb' || T.head === 'glow' ? '' : row(card('night', `${fig('7h 12m', 30)}<small>Need 7h 50m</small>${bars({ k: 'sleep', v: .91, c: T.sc.sleep }, 146)}`, { title: 'Sleep', go: 'sleep' }), card('move', `${fig('11.4', 30)}<small>On target</small>${bars({ k: 'strain', v: 11.4 / 21, c: T.sc.strain, lo: 10.7 / 21, hi: 14.5 / 21 }, 146)}`, { title: 'Strain today', go: 'strain' }));
    return `<div class="crown">${title}${HEAD[T.head]()}</div><div class="body">${stack()}${tiles}
      ${card('night', `<span class="rgv">${fig('7h 12m', 34)}<small>38m short of your need</small></span>${night()}`, { title: 'Last night', go: 'sleep', cls: 'opn' })}
      ${water()}${day()}
      ${row(tile('breath', 'wave', 'HRV', '66ms', 'Within your normal', 5, .2, 'recovery'), tile('heart', 'heart', 'Resting HR', '54bpm', '3 below usual', 8, -.2, 'recovery'))}
      ${row(tile('move', 'steps', 'Steps', '7,214', '2,786 to go', 12, .4), tile('breath', 'wind', 'Stress', '0.9', 'Low now', 17, -.1))}
      ${card('coach', list(events()), { title: 'Timeline', icon: 'timer', cls: 'lines opn' })}</div>`;
  },
  trends: () => `<div class="crown">${top('Trends', round('gear', 'looks', 'Settings: look and feel'))}<div class="age">${canvas('age', 402, 420, { c: T.green })}<span>${fig('31.4', 62)}<u>Body Age</u><small style="color:${T.green}">3.2 years younger</small></span></div></div><div class="body">
      ${card('energy', `<span class="rgv">${fig('0.8×', 30)}<small>slower than real time</small></span>${bars({ v: .45, c: T.green, k: 'recovery' })}<span class="ends"><span>−1.0×</span><span>1.0×</span><span>3.0×</span></span>`, { title: 'Pace of aging', icon: 'timer' })}
      <h3>Markers</h3>
      ${row(tile('body', 'scale', 'Weight', '78.4kg', 'Decreasing', 3, -.5), tile('breath', 'wave', 'HRV', '66ms', 'Normal', 5, .2))}
      ${row(tile('heart', 'heart', 'Resting HR', '54bpm', 'Normal', 8, -.2), tile('energy', 'flame', 'Body fat', '17.2%', 'Decreasing', 23, -.4))}
      ${row(tile('move', 'run', 'VO₂ max', '46.1', 'Increasing', 31, .5), tile('night', 'moon', 'Time asleep', '7h 12m', 'Normal', 42, .1, 'sleep'))}</div>`,
  fitness: () => { const c = S.theme === 'aura' ? '#d2f04a' : T.tone.move, wk = [[38, 24], [0, 52], [0, 0], [48, 0], [0, 0], [30, 22], [48, 0]];
    return `<div class="crown">${top('Fitness', round('cal', 'you', 'Your trophies') , fmt({ weekday: 'long', month: 'long', day: 'numeric' }))}<div class="days">${[-3, -2, -1, 0, 1, 2, 3].map((n) => { const d = dayOf(n); return `<span class="${n ? '' : 'on'}"><small>${fmt({ weekday: 'narrow' }, d)}</small><b>${d.getDate()}</b><i class="${[-3, -2, 0].includes(n) ? 'did' : ''}" style="--c:${c}"></i></span>`; }).join('')}</div></div><div class="body">
      ${card('move', `<span class="tr0"><canvas class="coin" data-coin="sport-running" style="width:58px;height:58px" aria-hidden="true"></canvas><span><b>4 weeks in a row</b><small>One more session keeps the streak</small>${canvas('bar', 246, 10, { v: .75, c, k: 'strain' })}</span></span>`, { title: 'Next up', icon: 'trophy', go: 'you' })}
      ${card('move', `<span class="goal"><b>Train 4 days a week<small>3 of 4</small></b>${bars({ v: .75, c, k: 'strain' })}</span><span class="goal"><b>150 cardio minutes<small>112 of 150</small></b>${bars({ v: .75, c, k: 'strain' })}</span>`, { title: 'Goals', icon: 'check' })}
      <h3>Tally</h3><div class="tally">${[['Pull-ups', 'body', 5], ['Squats', 'energy', 10], ['Push-ups', 'move', 10]].map(([n, t, by], i) => `<button type="button" class="card" data-t="${t}" data-tally="${i}" data-by="${by}" style="--c:${T.tone[t]}" aria-label="${n}, ${S.tally[i]} this week. Add ${by}."><b>${n}</b>${fig(S.tally[i], 32)}<small>Tap for +${by}</small></button>`).join('')}</div>
      ${card('move', `${fig('5h 04m', 30)}<span class="cols">${wk.map(([a, b], i) => `<span class="${i === 6 ? 'on' : ''}"><i style="height:${b * .95}px;background:${blend(c, '#ffffff', .5)}"></i><i style="height:${a * .95}px;background:${c}"></i><small>${fmt({ weekday: 'narrow' }, dayOf(i - 6))}</small></span>`).join('')}</span><span class="legend"><span><i style="background:${c}"></i>Weights</span><span><i style="background:${blend(c, '#ffffff', .5)}"></i>Cardio and sports</span></span>`, { title: 'This week', icon: 'bars' })}
      ${card('move', list([['lift', 'move', 'Strength', '17:20 · 48m · 318 kcal', '8.2'], ['run', 'move', 'Walk', '12:35 · 22m · 96 kcal', '2.1']]), { title: 'Today', icon: 'run', cls: 'lines' })}</div>`; },
  sleep: (tab) => `<div class="crown">${tab ? top('Sleep', round('gear', 'looks', 'Settings: look and feel')) : detail('Sleep')}${chipDay}${T.head === 'sentence' ? `<p class="say">You slept <b style="color:${T.sc.sleep}">7h 12m</b> of the <b>7h 50m</b> you need. That is a score of <b style="color:${T.sc.sleep}">91</b>.</p>${canvas('bar', 362, 16, { k: 'sleep', v: .91, c: T.sc.sleep })}` : big('sleep', 228, '7h 12m asleep')}</div><div class="body">
      ${card('night', `${three(['23:24', 'Fell asleep'], ['7h 12m', 'Asleep'], ['07:02', 'Woke up'])}<hr>${night(92)}`, { cls: 'opn' })}
      ${card('night', `<span class="stages">${[['Awake', 'awake', 6, '26m'], ['REM', 'rem', 23, '1h 44m'], ['Light', 'light', 49, '3h 46m'], ['Deep', 'deep', 22, '1h 42m']].map(([n, k, p, m]) => `<span><b><i style="background:${T.st[k]}"></i>${n}</b><small>${p}%</small>${canvas('bar', 150, 12, { v: p / 60, c: T.st[k], k: 'sleep' }, 'sbar')}${fig(m, 17)}</span>`).join('')}</span>`, { title: 'Stages', icon: 'bars' })}
      ${card('night', `${three(['7h 12m', 'Asleep'], ['7h 51m', 'In bed'], ['39m', 'Awake in bed'])}<p>7m to fall asleep and 6m in bed after waking. Only the time asleep counts toward your need.</p>`, { title: 'In bed and asleep', side: '92% of it asleep' })}
      ${card('night', canvas('week', 326, 170, {}), { title: 'Your last seven', side: 'dashes: your need', icon: 'bars' })}</div>`,
  recovery: () => `<div class="crown">${detail('Recovery')}${chipDay}${T.head === 'sentence' ? `<p class="say">You are <b style="color:${T.sc.recovery}">78%</b> recovered. HRV is up at <b>66 ms</b> and your resting heart rate is low at <b>54</b>.</p>${canvas('bar', 362, 16, { k: 'recovery', v: .78, c: T.sc.recovery })}` : big('recovery', 252, 'Recovered')}</div><div class="body">
      ${range('breath', 'HRV', '66ms', .3, .68, .56, 'usual 51–71')}${range('heart', 'Resting HR', '54bpm', .34, .62, .48, 'usual 51–57')}${range('body', 'Breathing', '16.8/min', .32, .64, .6, 'usual 15.9–17.0')}
      <h3>Trophies</h3>${card('energy', trophy('step-up', 'Green Days Tier I', '12 / 100', '88 green days to Tier II', .12) + trophy('sport-yoga', 'Bounce Back Tier I', '2 / 10', '8 more to Tier II', .2), { cls: 'trs' })}</div>`,
  strain: () => `<div class="crown">${detail('Strain')}${chipDay}${T.head === 'sentence' ? `<p class="say">Strain is <b style="color:${T.sc.strain}">11.4</b> of 21, inside today’s target of <b>10.7–14.5</b>.</p>${canvas('bar', 362, 16, { k: 'strain', v: 11.4 / 21, c: T.sc.strain, lo: .51, hi: .69 })}` : big('strain', 238, 'Target 10.7–14.5')}</div><div class="body">
      ${row(tile('move', 'timer', 'Exercise', '48min', '18 above usual', 14, .3), tile('food', 'flame', 'Energy', '2,140kcal', 'So far today', 19, .5))}${day()}
      ${card('move', list([['lift', 'move', 'Strength', '17:20 · 48m · 121 bpm', '8.2'], ['steps', 'body', 'Steps', '7,214 so far', '2.1'], ['run', 'breath', 'Walk', '12:35 · 22m', '1.1']]), { title: 'Where it came from', icon: 'bolt', cls: 'lines' })}</div>`,
  you: () => `<div class="crown">${detail('You')}<div class="me"><i>A</i><h2>${words('Alex', 4)}</h2><small>Level 14 · 42 day streak</small>${canvas('bar', 240, T.bar === 'marker' ? 36 : 14, { v: .64, c: T.sel === '#fff' ? T.green : T.sel, k: 'recovery' })}</div></div><div class="body">
      <h3>Trophy Room</h3><div class="shelf">${Medal.MEDALS.map((m) => `<button type="button" data-medal="${m.id}" aria-label="${m.name}, tier ${m.tier}"><canvas class="coin" data-coin="${m.id}" style="width:104px;height:104px"></canvas><b>${m.name}</b><small>Tier ${['I', 'II', 'III', 'IV', 'V'][m.tier - 1]}</small></button>`).join('')}</div>
      ${card('heart', `<span class="tr0"><canvas class="coin" data-coin="chip-30" style="width:66px;height:66px" aria-hidden="true"></canvas><span><b>34 days free</b><small>Next coin at 60 days</small></span></span>`, { title: 'Sober', icon: 'leaf', go: 'sober' })}
      ${card('coach', '<small>14 themes. Change it as often as you like.</small>', { title: 'Look and feel', icon: 'palette', go: 'looks' })}
      ${card('body', '<small>Kept on this iPhone. No account, no cloud.</small>', { title: 'Your data', icon: 'lock' })}</div>`,
  sober: () => `<div class="crown">${detail('Sober')}<div class="big sob">${canvas('dial', 246, 246, { v: .57, c: S.theme === 'aura' ? '#e88aa6' : T.tone.heart })}<span class="rv">${fig('34', 62)}<u style="color:${S.theme === 'aura' ? '#e88aa6' : T.tone.heart}">days</u><small>13h 41m</small></span></div><p class="mid"><b>Alcohol</b><small>Since ${fmt({ month: 'short', day: 'numeric' }, dayOf(-34))}</small></p><button type="button" class="cta" data-go="breathe">${svg('wind', 19)}I have an urge</button></div><div class="body">
      ${card('heart', `<canvas class="stage" id="chipstage" data-own="xy" style="width:216px;height:216px"></canvas><b class="cn">30 days free</b><small class="hint">Drag to turn. Tap to flip.</small>`, { title: 'Your newest coin', icon: 'leaf', cls: 'chipc' })}
      <h3>Your coins</h3><div class="shelf">${Medal.CHIPS.map((m) => `<button type="button" data-chip="${m.id}" class="${m.days > 34 ? 'ahead' : ''}" aria-label="Coin for ${m.name}"><canvas class="coin" data-coin="${m.id}" style="width:104px;height:104px"></canvas><b>${m.name}</b><small>${m.days > 34 ? 'Ahead' : 'Earned'}</small></button>`).join('')}</div></div>`,
  breathe: () => `<div class="crown calm">${detail('Breathe')}${orb()}<p class="mid"><b>It passes. Stay with your breath.</b><small>In, hold, out, hold. Four seconds each.</small></p><button type="button" class="cta" data-back>It passed</button></div>`,
  looks: () => `<div class="crown">${detail('Look and feel')}</div><div class="body"><div class="lk">${ORDER.map((k) => mini(k, 'in')).join('')}</div></div>`,
  medal: () => { const m = Medal.ITEMS[S.medal]; return `<div class="crown show" style="--ml:${m.light}">${detail(m.chip ? 'Coin' : 'Trophy')}<canvas class="stage" id="medalstage" data-own="xy" style="width:330px;height:330px"></canvas><h2>${m.chip ? m.name : `${m.name}`}</h2><p class="mid"><b style="color:${blend(m.light, '#ffffff', .35)}">${m.chip ? m.finish : `Tier ${['I', 'II', 'III', 'IV', 'V'][m.tier - 1]} · ${m.finish}`}</b><small>Drag to turn. Tap to flip.</small></p></div>`; },
};
const TABS = [['today', 'sun', 'Today'], ['trends', 'bars', 'Trends'], ['add', 'plus', 'Add'], ['fitness', 'run', 'Fitness'], ['sleep', 'moon', 'Sleep']];
function mini(k, cls = '') { const t = T$[k]; return `<button type="button" class="th ${cls}" data-theme="${k}" aria-pressed="${k === S.theme}" aria-label="${t.name} theme. ${t.say}"><span style="--pg:${blend(t.page.today, t.foot, .45)};--ft:${t.foot};--cn:${Math.min(20, t.corner * .62)}px">${t.scene ? `<img src="${t.scene}" alt="" loading="lazy" decoding="async">` : ''}<canvas data-art="ring" data-s="52x52" data-of="${k}" data-o='${JSON.stringify({ style: { thin: 'orb' }[t.ring], k: 'recovery', v: .78, c: t.sc.recovery, topic: 'energy', y: .7 })}' style="width:52px;height:52px"></canvas></span><b>${t.name}</b></button>`; }

/* ---- drawing what is on screen ---- */
const dpr = () => Math.min(3, window.devicePixelRatio || 1);
function measure() { const w = $('.glass').clientWidth; if (!w) return; S.scale = w / 402; screen.style.transform = `scale(${S.scale})`; S.k = Math.min(3, S.scale * dpr()); }
const seen = new WeakMap();
const MOVING = new Set(['ring', 'bar', 'night', 'day', 'week', 'spark', 'dial']);
function draw(view, animate) {
  const cs = $$('canvas[data-art]', view); cs.forEach((c) => { c._drawn = false; });
  const live = [], start = performance.now(), port = view.getBoundingClientRect();
  for (const c of cs) { const b = c.getBoundingClientRect(), theme = c.dataset.of ? T$[c.dataset.of] : T, vis = b.top < port.bottom + 60 && b.bottom > port.top - 60; if (!vis) { (seen.get(view) || watch(view)).observe(c); continue; } if (animate && !still.matches && MOVING.has(c.dataset.art) && !c.dataset.of) live.push(c); else Art.paint(c, theme, S.k); c._drawn = true; }
  if (live.length) run(live, start);
  $$('canvas[data-coin]', view).forEach((c) => (seen.get(view) || watch(view)).observe(c));
}
function run(live, start, ms = 760) { const step = (t) => { const f = Math.min(1, Math.max(0, (t - start) / ms)), p = 1 - Math.pow(1 - f, 4); for (const c of live) if (c.isConnected) Art.paint(c, T, S.k, p); if (f < 1 && live[0].isConnected) requestAnimationFrame(step); }; requestAnimationFrame(step); }
// Drawings further down are made when they come near.
function watch(view) { const io = new IntersectionObserver((es) => { const live = []; for (const e of es) if (e.isIntersecting) { io.unobserve(e.target); const c = e.target; if (c.dataset.coin) Medal.still(c, c.dataset.coin); else if (still.matches || !MOVING.has(c.dataset.art)) Art.paint(c, T, S.k); else live.push(c); } if (live.length) run(live, performance.now(), 620); }, { root: $('.sc', view), rootMargin: '40px' }); seen.set(view, io); return io; }
/** Glow and Neon paint the whole card: the picture needs the size the card came out at. */
function dress(view) {
  if (T.topic !== 'glow' && T.topic !== 'neon') return;
  $$('.card', view).forEach((c) => { const w = c.offsetWidth, h = c.offsetHeight; c.insertAdjacentHTML('afterbegin', canvas(T.topic === 'glow' ? 'edge' : 'paint', w, h, { t: c.dataset.t }, 'bk')); });
}
function build(name, tab) {
  const v = document.createElement('section'); v.className = `view p-${name}`; v.dataset.page = name; v.setAttribute('aria-label', name); fill(v, tab); return v;
}
function fill(v, tab = v.dataset.tab === '1') {
  const n = v.dataset.page, y = $('.sc', v)?.scrollTop || 0, sky = ['sleep', 'recovery', 'strain', 'today', 'fitness', 'sober'].includes(n) ? n : 'other'; seen.get(v)?.disconnect(); seen.delete(v); v._stage?.end(); v._stage = null;
  if (tab) v.dataset.tab = '1';
  v.innerHTML = `<div class="bg">${T.scene ? `<img src="${T.scene}" alt="" decoding="async">` : canvas('sky', 402, 560, { page: sky })}</div><div class="sc">${PAGES[n](tab)}</div>`; $('.sc', v).scrollTop = y;
}
function wake(v, animate = true) {
  dress(v); draw(v, animate); const m = $('#medalstage', v), c = $('#chipstage', v);
  if (m) { v._stage = new Medal.Stage(m, S.medal); setTimeout(() => v._stage?.sway(), 420); } if (c) v._stage = new Medal.Stage(c, 'chip-30');
}
const current = () => S.stack.at(-1) || S.view;

/* ---- going somewhere ---- */
const EASE = 'cubic-bezier(.32,.72,0,1)';
function slide(el, from, to, ms = 340) { if (still.matches) return Promise.resolve(); return el.animate([{ transform: `translate3d(${from},0,0)` }, { transform: `translate3d(${to},0,0)` }], { duration: ms, easing: EASE }).finished.catch(() => {}); }
let busy = 0;
function go(name, quick) {
  if (busy > performance.now()) return; if (name === current().dataset.page) return;
  if (TABS.some((t) => t[0] === name) && !S.stack.length && name !== 'sleep') return tab(name, quick);
  const under = current(), v = build(name); busy = performance.now() + 260; S.stack.push(v); views.append(v); under.inert = true; wake(v); tabs();
  if (!quick) { slide(v, '100%', '0'); slide(under, '0', '-24%'); } $('.sc', v).focus?.();
}
function back(from = '0', quick) {
  const v = S.stack.pop(); if (!v) return; const under = current(); under.inert = false; tabs();
  const end = () => { v._stage?.end(); seen.get(v)?.disconnect(); v.remove(); };
  if (quick || still.matches) return end(); v.style.pointerEvents = 'none'; slide(under, '-24%', '0', 300); v.animate([{ transform: `translate3d(${from},0,0)` }, { transform: 'translate3d(100%,0,0)' }], { duration: 300, easing: EASE, fill: 'forwards' }).finished.then(end, end);
}
function tab(name, quick, dir) {
  if (name === 'add') return sheet(true);
  while (S.stack.length) { const v = S.stack.pop(); v._stage?.end(); v.remove(); }
  const old = S.view; if (old) old.inert = false; if (name === S.tab && old) { tabs(); return $('.sc', old).scrollTo({ top: 0, behavior: still.matches ? 'auto' : 'smooth' }); }
  const ids = TABS.map((t) => t[0]), d = dir || (ids.indexOf(name) > ids.indexOf(S.tab) ? 1 : -1), v = build(name, true); S.tab = name; S.view = v; views.append(v); wake(v); tabs();
  if (!old) return; const off = () => { seen.get(old)?.disconnect(); old.remove(); };
  if (quick || still.matches) return off(); old.inert = true; v.animate([{ transform: `translate3d(${d * 14}%,0,0)`, opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 260, easing: 'cubic-bezier(.23,1,.32,1)' }); old.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, fill: 'forwards' }).finished.then(off, off);
}
function tabs() {
  const at = S.tab;
  bar.dataset.at = at; bar.innerHTML = TABS.map(([id, ic, n]) => `<button type="button" data-tab="${id}" class="${id === 'add' ? 'add' : ''}" ${id === 'add' ? '' : `aria-current="${id === at ? 'page' : 'false'}"`} aria-label="${n}"><span>${svg(ic, id === 'add' ? 23 : 23, id === 'moon')}<b>${n}</b></span></button>`).join('');
  bar.classList.toggle('away', ['medal', 'breathe'].includes(S.stack.at(-1)?.dataset.page));
}
const addSheet = $('#add');
function sheet(open) { addSheet.classList.toggle('open', open); addSheet.inert = !open; if (open) $('button', addSheet).focus({ preventScroll: true }); }
function toast(t) { const el = $('#toast'); el.textContent = t; el.classList.add('on'); clearTimeout(toast.t); toast.t = setTimeout(() => el.classList.remove('on'), 1700); }
function repaint(v = current()) { fill(v); wake(v, false); }
function drink(ml) { S.water = Math.min(9, S.water + ml / 1000); S.add.unshift(['drop', 'body', 'Water', `${ml} ml`, 'now']); S.add.length = Math.min(3, S.add.length); }

/* ---- the theme: the phone and the page around it ---- */
function look(k, at) {
  if (k === S.theme) return; const change = () => { S.theme = k; T = T$[k]; dressPage(); fill(S.view); wake(S.view, false); S.stack.forEach((v) => { fill(v); wake(v, false); }); tabs(); };
  history.replaceState(null, '', k === 'aura' ? location.pathname + location.search : '#' + k);
  if (!document.startViewTransition || still.matches || !at) return change();
  const [x, y] = at, r = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y)); root.classList.add('turning');
  const vt = document.startViewTransition(change); vt.ready.then(() => root.animate({ clipPath: [`circle(0 at ${x}px ${y}px)`, `circle(${r}px at ${x}px ${y}px)`] }, { duration: 620, easing: 'cubic-bezier(.4,0,.1,1)', pseudoElement: '::view-transition-new(root)' })).catch(() => {}); vt.finished.finally(() => root.classList.remove('turning'));
}
function dressPage() {
  const s = root.style, set = (o) => Object.entries(o).forEach(([a, b]) => s.setProperty('--' + a, b)), t = T;
  root.dataset.theme = S.theme; root.dataset.tab = t.tab; root.dataset.topic = t.topic || '';
  set({ ink: t.ink, soft: t.soft, quiet: t.quiet, foot: t.foot, card: t.card, raised: t.raised, rim: t.rim, corner: t.corner + 'px', sel: t.sel, word: t.selWord, onsel: t.onSel, ok: t.green, body: t.body, title: t.title, tw: t.titleW, ff: t.fig.f, fw: t.fig.w, fs: t.fig.s + '%', ft: t.fig.t + 'em', panel: t.panel || t.foot, p1: t.page.today, p2: t.page.sleep, p3: t.page.recovery, p4: t.page.strain, s1: t.sc.sleep, s2: t.sc.recovery, s3: t.sc.strain, act: t.sel === '#fff' ? t.sc.recovery : t.sel });
  $$('.th').forEach((b) => b.setAttribute('aria-pressed', b.dataset.theme === S.theme)); $('meta[name=theme-color]').content = t.foot;
  const on = $(`#pick .th[data-theme=${S.theme}]`), box = $('#pick'); if (on && box.scrollWidth > box.clientWidth) box.scrollTo({ left: on.offsetLeft - box.clientWidth / 2 + on.offsetWidth / 2, behavior: 'smooth' });
  $('#say').textContent = t.say; $$('.tname').forEach((e) => { e.textContent = t.name; });
  $('#recipe').innerHTML = [['Page', t.page.today], ['Card', t.card], ['Words', t.ink], ['Sleep', t.sc.sleep], ['Recovery', t.sc.recovery], ['Strain', t.sc.strain], ['Buttons', t.sel]].map(([n, c]) => `<li><i style="background:${c}"></i><span>${n}</span><code>${c.toUpperCase()}</code></li>`).join('') + `<li><i class="cr"></i><span>Corners</span><code>${t.corner} pt</code></li><li><i class="aa">${t.dots ? '78' : 'Aa'}</i><span>Figures</span><code>${t.dots ? 'Dot letters' : { [T$.neon.fig.f]: 'Serif', [T$.grain.fig.f]: 'Rounded' }[t.fig.f] || (t.fig.f.startsWith('Outfit') ? 'Outfit' : t.fig.f.startsWith('"Instrument') ? 'Instrument Sans' : 'System')}</code></li>`;
}

/* ---- fingers ---- */
views.addEventListener('click', (e) => {
  if (S.dragged) return; const q = (s) => e.target.closest(s), quick = e.detail === 0; let b;
  if (q('[data-back]')) return back('0', quick);
  if ((b = q('button[data-theme]'))) { const r = b.getBoundingClientRect(); return look(b.dataset.theme, quick ? null : [r.left + r.width / 2, r.top + r.height / 2]); }
  if (q('[data-do=water]')) { const was = S.water; drink(250); const v = current(), y = $('.sc', v).scrollTop; repaint(v); $('.sc', v).scrollTop = y; const c = $('.water canvas[data-art=ring]', v); if (c && !still.matches) { const end = c._o || JSON.parse(c.dataset.o), to = end.v, from = Math.min(1, was / 2.2), t0 = performance.now(), st = (t) => { const f = Math.min(1, (t - t0) / 420), p = 1 - Math.pow(1 - f, 3); c._o.v = from + (to - from) * p; if (c.isConnected) Art.paint(c, T, S.k); if (f < 1) requestAnimationFrame(st); }; c._o.v = from; requestAnimationFrame(st); } return toast('250 ml added'); }
  if ((b = q('[data-tally]'))) { const i = +b.dataset.tally; S.tally[i] += +b.dataset.by; const f = $('.fig', b); f.outerHTML = fig(S.tally[i], 32); $$('canvas[data-art=dots]', b).forEach((c) => Art.paint(c, T, S.k)); if (!still.matches) $('.fig', b).animate([{ transform: 'translateY(5px)', opacity: .3 }, { transform: 'none', opacity: 1 }], { duration: 180, easing: 'cubic-bezier(.23,1,.32,1)' }); return; }
  if ((b = q('[data-medal]') || q('[data-chip]'))) { S.medal = b.dataset.medal || b.dataset.chip; return go('medal', quick); }
  if ((b = q('[data-go]'))) go(b.dataset.go, quick);
});
bar.addEventListener('click', (e) => { const b = e.target.closest('[data-tab]'); if (b) tab(b.dataset.tab, e.detail === 0); });
addSheet.addEventListener('click', (e) => { const b = e.target.closest('[data-add]'); if (b) { const k = b.dataset.add; if (k === 'coffee') S.add.unshift(['cup', 'food', 'Coffee', 'Flat white', 'now']); else if (k === 'mood') S.add.unshift(['heart', 'heart', 'Feeling good', 'Mood', 'now']); else drink(+k); repaint(S.stack.length ? S.stack[0] && S.view : S.view); toast(`${b.dataset.say} added`); } sheet(false); });
screen.addEventListener('keydown', (e) => { if (e.key === 'Escape') { if (addSheet.classList.contains('open')) sheet(false); else back('0', true); } });

// Swiping: back on an opened page, the next tab on a tab, the next card on the stack. Up and down stays the browser's.
let d = null;
views.addEventListener('pointerdown', (e) => { S.dragged = false; if (d || e.button || e.target.closest('.stage')) return; const own = e.target.closest('[data-own]'); d = { id: e.pointerId, x: e.clientX, y: e.clientY, t: performance.now(), own, el: e.target, v: current(), mouse: e.pointerType === 'mouse', top: $('.sc', current()).scrollTop }; if (own?.classList.contains('scrub')) { d.kind = d.mouse ? 'scrub' : ''; if (d.mouse) { own.setPointerCapture(e.pointerId); scrub(own, e.clientX); } } });
views.addEventListener('pointermove', (e) => {
  const hov = e.pointerType === 'mouse' && !d && e.target.closest('.scrub'); if (hov) return scrub(hov, e.clientX);
  if (!d || e.pointerId !== d.id) return; const dx = (e.clientX - d.x) / S.scale, dy = (e.clientY - d.y) / S.scale;
  if (!d.kind) { if (Math.hypot(dx, dy) < 7) return; S.dragged = true; if (Math.abs(dx) > Math.abs(dy)) d.kind = d.own?.classList.contains('scrub') ? 'scrub' : d.own ? 'card' : S.stack.length ? 'back' : 'tab'; else d.kind = d.mouse ? 'scroll' : 'none'; if (d.kind !== 'none') views.setPointerCapture(d.id); }
  if (d.kind === 'scrub') scrub(d.own, e.clientX);
  else if (d.kind === 'scroll') { d.v.querySelector('.sc').scrollTop = d.top - dy; d.vy = e.movementY; }
  else if (d.kind === 'back') d.v.style.transform = `translate3d(${Math.max(0, dx)}px,0,0)`;
  else if (d.kind === 'tab') d.v.style.transform = `translate3d(${dx * .32}px,0,0)`;
  else if (d.kind === 'card') { const c = d.own.lastElementChild; c.style.transition = 'none'; c.style.transform = `translate3d(${dx}px,0,0) rotate(${dx * .025}deg)`; }
});
function lift(e) {
  if (!d || e.pointerId !== d.id) return; const g = d, dx = (e.clientX - g.x) / S.scale, sp = Math.abs(dx) / (performance.now() - g.t), off = e.type === 'pointercancel'; d = null; setTimeout(() => { S.dragged = false; }, 60);
  if (g.kind === 'scrub') { if (!g.mouse) setTimeout(() => rest(g.own), 1400); return; }
  if (g.kind === 'back') { g.v.style.transform = ''; if (!off && dx > 0 && (dx > 130 || sp > .45)) back(dx + 'px'); else slide(g.v, Math.max(0, dx) + 'px', '0', 220); }
  if (g.kind === 'tab') { const ids = TABS.map((t) => t[0]).filter((t) => t !== 'add'), n = ids[ids.indexOf(S.tab) + (dx < 0 ? 1 : -1)]; g.v.style.transform = ''; if (!off && n && (Math.abs(dx) > 90 || sp > .45)) tab(n, false, dx < 0 ? 1 : -1); else slide(g.v, dx * .32 + 'px', '0', 220); }
  if (g.kind === 'card') { const c = g.own.lastElementChild; c.style.transition = ''; if (!off && (Math.abs(dx) > 90 || sp > .4)) { const s = Math.sign(dx); c.style.transform = `translate3d(${s * 420}px,0,0) rotate(${s * 9}deg)`; S.cards = (S.cards + 1) % 3; setTimeout(() => { if (!g.own.isConnected) return; const box = document.createElement('div'); box.innerHTML = stack(); const n = box.firstChild; g.own.replaceWith(n); $$('.card', n).forEach((k) => { if (T.topic === 'glow' || T.topic === 'neon') { k.insertAdjacentHTML('afterbegin', canvas(T.topic === 'glow' ? 'edge' : 'paint', k.offsetWidth, k.offsetHeight, { t: k.dataset.t }, 'bk')); Art.paint(k.firstChild, T, S.k); } }); }, still.matches ? 0 : 190); } else c.style.transform = ''; }
}
views.addEventListener('pointerup', lift); views.addEventListener('pointercancel', lift); views.addEventListener('pointerout', (e) => { const s = e.target.closest?.('.scrub'); if (s && !d && e.pointerType === 'mouse' && !s.contains(e.relatedTarget)) rest(s); });
function mark(el, i) { const c = $('canvas', el), { x, y } = Art.dayAt(i, 326, 172), l = $('.sl', el), dot = $('.sd', el), read = $('.read', el.parentNode); el.classList.add('on'); l.style.transform = `translate3d(${x}px,0,0)`; dot.style.transform = `translate3d(${x}px,${y}px,0)`; const what = i < 92 ? 'asleep' : i > 214 && i < 226 ? 'strength' : i === DAY.length - 1 ? 'now' : 'awake'; read.innerHTML = `${fig(DAY[i], 26)}<small><b>bpm</b> · ${clock(i)} · ${what}</small>`; $$('canvas', read).forEach((q) => Art.paint(q, T, S.k)); el.setAttribute('aria-valuenow', i); el.setAttribute('aria-valuetext', `${DAY[i]} beats per minute at ${clock(i)}, ${what}`); el._i = i; }
function scrub(el, cx) { const b = $('canvas', el).getBoundingClientRect(), i = Math.round(Math.min(1, Math.max(0, (cx - b.left) / b.width * 326 / 296)) * (DAY.length - 1)); if (i !== el._i || !el.classList.contains('on')) mark(el, i); }
function rest(el) { if (!el.isConnected) return; mark(el, DAY.length - 1); el.classList.remove('on'); $('.read small', el.parentNode).innerHTML = '<b>bpm</b> · now'; }
views.addEventListener('keydown', (e) => { const el = e.target.closest('.scrub'); if (!el || !['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) return; e.preventDefault(); const i = el._i ?? DAY.length - 1; mark(el, Math.min(DAY.length - 1, Math.max(0, e.key === 'Home' ? 0 : e.key === 'End' ? DAY.length - 1 : i + (e.key === 'ArrowLeft' ? -3 : 3)))); });

/* ---- the page around it ---- */
$('#pick').innerHTML = ORDER.map((k) => mini(k)).join('');
document.addEventListener('click', (e) => {
  const t = e.target.closest('#pick .th'), o = e.target.closest('[data-open]'), quick = e.detail === 0;
  if (t) { const r = t.getBoundingClientRect(); look(t.dataset.theme, quick ? null : [r.left + r.width / 2, r.top + r.height / 2]); }
  if (o) { const n = o.dataset.open; if (['today', 'trends', 'fitness'].includes(n)) tab(n, quick); else { if (S.stack.length) { S.stack.splice(0).forEach((v) => { v._stage?.end(); v.remove(); }); S.view.inert = false; } busy = 0; go(n, quick); }
    const b = $('#phone').getBoundingClientRect(); if (b.top < 0 || b.bottom > innerHeight + 40) $('#phone').scrollIntoView({ block: 'center', behavior: still.matches ? 'auto' : 'smooth' }); }
});
measure(); dressPage(); tab('today'); S.view.inert = false;
let was = $('.glass').clientWidth; new ResizeObserver(() => { const w = $('.glass').clientWidth; if (w === was) return; was = w; measure(); clearTimeout(S.rs); S.rs = setTimeout(() => [S.view, ...S.stack].forEach((v) => repaint(v)), 120); }).observe($('#phone'));
const minis = () => $$('#pick canvas').forEach((c, i) => setTimeout(() => Art.paint(c, T$[c.dataset.of], Math.min(3, dpr() * (c.clientWidth / 52 || 1))), i * 12));
(window.requestIdleCallback || setTimeout)(minis); document.fonts.ready.then(() => { $$('canvas[data-art=ring], canvas[data-art=day], canvas[data-art=week]', S.view).forEach((c) => { if (c._drawn && T.ring === 'glow') Art.paint(c, T, S.k); }); });
new IntersectionObserver(([e]) => $('.nav').classList.toggle('on', !e.isIntersecting), { rootMargin: '60px 0px 0px' }).observe($('h1'));
// Nothing moves when nobody can see it.
new IntersectionObserver(([e]) => screen.classList.toggle('asleep', !e.isIntersecting)).observe($('#phone'));

// The two big ones further down.
const bigs = [['#bigmedal', '#medalpick', Medal.MEDALS, 'sport-running'], ['#bigcoin', '#coinpick', Medal.CHIPS, 'chip-90']];
new IntersectionObserver((es, io) => es.forEach((e) => { if (!e.isIntersecting) return; io.disconnect(); bigs.forEach(([c, p, all, first], i) => {
  const st = new Medal.Stage($(c), first), name = $(p + ' + .mname'), pick = $(p), say = (m) => { name.innerHTML = `<b>${m.name}</b> ${m.chip ? m.finish : `Tier ${['I', 'II', 'III', 'IV', 'V'][m.tier - 1]}, ${m.finish}`}`; $$('button', pick).forEach((b) => b.setAttribute('aria-pressed', b.dataset.id === m.id)); };
  pick.innerHTML = all.map((m) => `<button type="button" data-id="${m.id}" aria-label="${m.name}"><canvas style="width:56px;height:56px"></canvas></button>`).join(''); $$('button', pick).forEach((b) => { Medal.still($('canvas', b), b.dataset.id); b.addEventListener('click', () => { st.show(b.dataset.id); say(Medal.ITEMS[b.dataset.id]); }); }); say(Medal.ITEMS[first]);
  setTimeout(() => st.sway(), 700 + i * 260); }); }), { rootMargin: '300px' }).observe($('#medals'));
// The screens, moved by arrows where nobody swipes.
{ const strip = $('#strip'), arrows = $$('.arrows button'), ends = () => { arrows[0].disabled = strip.scrollLeft < 8; arrows[1].disabled = strip.scrollLeft > strip.scrollWidth - strip.clientWidth - 8; };
  arrows.forEach((b) => b.addEventListener('click', () => strip.scrollBy({ left: b.dataset.by * strip.clientWidth * .7, behavior: still.matches ? 'auto' : 'smooth' })));
  strip.addEventListener('scroll', ends, { passive: true }); ends(); }
// The picture beside the features follows the one being read.
{ const arts = $$('.allcol article'), wide = matchMedia('(min-width:1000px)'), pics = $$('.allpic img'); let now = -1, front = 0;
  const src = (i) => arts[i] && $('img', arts[i]).getAttribute('src');
  const show = async (i) => { if (i === now || !wide.matches) return; now = i; const next = pics[1 - front]; next.src = src(i); try { await next.decode(); } catch {} if (now !== i) return;
    pics[front].classList.remove('on'); next.classList.add('on'); front = 1 - front; [i + 1, i - 1].forEach((n) => { if (src(n)) new Image().src = src(n); }); };
  const io = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) show(arts.indexOf(e.target)); }), { rootMargin: '-50% 0px -50% 0px' }); arts.forEach((a) => io.observe(a));
  new IntersectionObserver(([e], o) => { if (e.isIntersecting && now < 0) { o.disconnect(); show(0); } }, { rootMargin: '400px' }).observe($('.allgrid')); }
views.addEventListener('scroll', (e) => { const v = e.target.closest?.('.view'); if (v && e.target.parentNode === v) v.classList.toggle('moved', e.target.scrollTop > 40); }, { capture: true, passive: true });
window.__aura = { S, look, go, back, tab };
})();
