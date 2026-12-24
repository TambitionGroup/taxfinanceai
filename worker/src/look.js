// The look of every web view (OD-078, OD-081; FSD 1.0 FU-11): one page frame with the company menu, one style sheet,
// the typefaces, the icons and the pictures, all served by the Worker (the content security policy keeps default-src
// 'self'; no inline style, no outside host). Three looks share the sheet and differ in colours and pictures (OD-083); the
// user picks one in the menu. Also the words, amounts and times a user reads instead of codes, minor units and UTC. No
// company data is in the assets. Every text and ground pair of every look is at least 4.5 to 1 (worker/test/look.test.mjs).
import { FONTS } from './fonts.js';
import { PICTURES } from './pictures.js';
import { TOWN } from './town_pictures.js';
import { escapeHtml as e } from './util.js';

// UL-018: the deployed build keeps function names through a helper that exists only in the Worker; a page script made
// from a function's source calls it, so each script brings its own.
export const SCRIPT_HEAD = 'const __name = (f) => f;\n';

// ------------------------------------------------------------------------------------------------ words for codes
const WORDS = {
  NOT_READ: 'Not read yet', TO_CONFIRM: 'Read, to confirm', READ: 'Read',
  NEEDS_CONFIRMATION: 'Waits for your confirmation', PENDING_CONFIRMATION: 'Waits for your confirmation',
  PENDING_APPROVAL: 'Waits for your approval', NOT_APPLICABLE: 'Not applicable', VALIDATED: 'Read, to confirm',
  EXTRACTED: 'Read, to confirm', BANK_STATEMENT: 'Bank statement', CARD_STATEMENT: 'Card statement',
  OUTSIDE_CANADA: 'Outside Canada', CANADA: 'In Canada', UNRESOLVED: 'Not answered yet', BALANCE_MISMATCH: 'The balances do not add up',
  BALANCE_FAILED: 'The balances do not add up', CONTINUITY_GAP: 'A period between two statements is missing',
  DOCUMENT_TOTAL_MISMATCH: 'The total of the document does not add up', SOURCE: 'Document', STATEMENT: 'Statement',
};
export function words(code) {
  const c = String(code ?? '');
  if (WORDS[c]) return WORDS[c];
  if (!/^[A-Z][A-Z0-9_]+$/.test(c)) return c;
  const t = c.toLowerCase().replace(/_/g, ' ').replace(/\b(cpa|cra|gst|hst|gifi|csv|pdf|ai|id|t2)\b/g, (x) => x.toUpperCase());
  return t[0].toUpperCase() + t.slice(1);
}

// an amount in minor units as printed: 115000 CAD -> 1,150.00 CAD
export function money(minor, currency) {
  const t = String(minor ?? '');
  if (!/^-?[0-9]{1,18}$/.test(t)) return t;
  const places = currency === 'JPY' ? 0 : 2;
  const neg = t.startsWith('-');
  const d = t.replace('-', '').padStart(places + 1, '0');
  const whole = d.slice(0, d.length - places).replace(/\B(?=([0-9]{3})+$)/g, ',');
  return `${neg ? '-' : ''}${whole}${places ? `.${d.slice(-places)}` : ''}${currency ? ` ${currency}` : ''}`;
}

// a stored time as the calendar day and hour in Ontario
export function when(ts) {
  const d = new Date(String(ts ?? ''));
  if (!ts || Number.isNaN(d.getTime())) return String(ts ?? '');
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Toronto', year: 'numeric', month: '2-digit',
    day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(d).map((x) => [x.type, x.value]));
  return `${p.year}-${p.month}-${p.day} ${p.hour}:${p.minute}`;
}

// ---------------------------------------------------------------------------------------------------------- icons
// Drawn for this product on a 24-unit grid, one stroke width; decorative (the word stands beside each)
const ICONS = {
  home: '<path d="M3 11.5 12 4l9 7.5M5.5 9.5V20h13V9.5M10 20v-6h4v6"/>',
  settings: '<circle cx="12" cy="12" r="3.2"/><path d="M12 2.8v3M12 18.2v3M2.8 12h3M18.2 12h3M5.5 5.5l2.1 2.1M16.4 16.4l2.1 2.1M18.5 5.5l-2.1 2.1M7.6 16.4l-2.1 2.1"/>',
  inbox: '<path d="M3.5 13.5 6.5 5h11l3 8.5V19h-17zM3.5 13.5h5l1.2 2.5h4.6l1.2-2.5h5"/>',
  confirm: '<path d="M6 3.5h9l3.5 3.5v13.5H6zM15 3.5V7h3.5M9 13.5l2.2 2.2 4.3-4.7"/>',
  worklist: '<path d="M9 6.5h11M9 12h11M9 17.5h11M3.8 6.3l1.1 1.1 2-2.2M3.8 11.8l1.1 1.1 2-2.2M3.8 17.3l1.1 1.1 2-2.2"/>',
  decisions: '<path d="M12 4v16M8 20h8M5 7h14M5 7l-2.8 6h5.6zM19 7l-2.8 6h5.6zM2.2 13a2.8 2.8 0 0 0 5.6 0M16.2 13a2.8 2.8 0 0 0 5.6 0"/>',
  look: '<path d="M12 3.5a8.5 8.5 0 1 0 0 17c1.6 0 2-1 1.6-2-.6-1.6.4-2.6 2-2.6h2.2a2.7 2.7 0 0 0 2.7-2.8c0-5.2-3.8-9.6-8.5-9.6z"/><path d="M7.6 12.2v.1M9.6 8v.1M14.4 8v.1"/>',
  workpapers: '<path d="M4 4.5h6a2 2 0 0 1 2 2V20a2 2 0 0 0-2-1.5H4zM20 4.5h-6a2 2 0 0 0-2 2V20a2 2 0 0 1 2-1.5h6z"/>',
  reset: '<path d="M4 4.5h16v4H4zM5.5 8.5V20h13V8.5M9.5 12.5h5"/>',
  status: '<path d="M3 12.5h4l2.5-7 4.5 13 2.5-6H21"/>',
  signout: '<path d="M10 4H4.5v16H10M9.5 12H20M16 8l4 4-4 4"/>',
  yes: '<path d="m5 12.5 4.5 4.5L19 7"/>', no: '<path d="m6 6 12 12M18 6 6 18"/>', back: '<path d="M20 12H5M10 6.5 4.5 12l5.5 5.5"/>',
  save: '<path d="M4.5 4.5h12l3 3v12h-15zM8 4.5v5h7v-5M8 19.5v-6h8v6"/>', play: '<path d="M7 4.5 19 12 7 19.5z"/>',
  link: '<path d="M14 4.5h5.5V10M19.5 4.5 11 13M10 6H4.5v13.5H18V14"/>', refresh: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3M19.5 3.5v4h-4"/>',
  company: '<path d="M4 20.5h16M5.5 20.5V9M18.5 20.5V9M9.8 20.5V9M14.2 20.5V9M3.5 9h17L12 3.5z"/>',
};
export const icon = (name) => (ICONS[name] ? `<svg class="i" viewBox="0 0 24 24" aria-hidden="true">${ICONS[name]}</svg>` : '');

// --------------------------------------------------------------------------------------------- background engraving
// A temple front over a guilloche band, as on old bank notes and ledgers: line work drawn here, no photograph
export function engraving(stroke = '#7de3f4') {
  const out = [];
  const col = (x) => {
    for (let k = 0; k <= 6; k += 1) out.push(`M${x + 6 + k * 8} 330V700`);
    out.push(`M${x - 4} 318h68M${x} 324h60M${x - 6} 306h72M${x - 6} 306q-8 12 6 18M${x + 66} 306q8 12-6 18M${x - 2} 706h64M${x - 8} 716h76`);
  };
  for (let i = 0; i < 6; i += 1) col(110 + i * 136);
  out.push('M70 300h820M70 290h820M60 250h840M52 240h856M60 250v40M900 250v40M480 70 40 232M480 70 920 232M480 92 96 232M480 92 864 232');
  for (let x = 74; x < 890; x += 16) out.push(`M${x} 240v10`);
  for (let i = 0; i < 12; i += 1) out.push(`M${92 + i * 68} 256v28M${100 + i * 68} 256v28M${108 + i * 68} 256v28`);
  for (let r = 14; r <= 46; r += 8) out.push(`M${480 - r} 176a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0`);
  for (let k = 0; k < 24; k += 1) {
    const a = (k * Math.PI) / 12;
    out.push(`M${(480 + 14 * Math.cos(a)).toFixed(1)} ${(176 + 14 * Math.sin(a)).toFixed(1)}L${(480 + 46 * Math.cos(a)).toFixed(1)} ${(176 + 46 * Math.sin(a)).toFixed(1)}`);
  }
  [0, 1, 2, 3].forEach((k) => out.push(`M${60 - k * 20} ${726 + k * 12}h${840 + k * 40}`));
  for (let s = 0; s < 14; s += 1) {
    const pts = [];
    for (let x = 0; x <= 960; x += 12) {
      const t = (x / 960) * Math.PI * 8;
      pts.push(`${x} ${(830 + 34 * Math.sin(t + (s * Math.PI) / 7) * Math.cos(t / 4 + s / 5)).toFixed(1)}`);
    }
    out.push(`M${pts.join('L')}`);
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 900" fill="none" stroke="${stroke}" stroke-width="1.2" `
    + `opacity="0.22"><path d="${out.join('')}"/></svg>`;
}

// --------------------------------------------------------------------------------------------------- the three looks
// 1 (OD-082): the blue family of the Church's Global Visual Style Guide, Blue 5 to Blue 40, with its Yellow 10 for the
// current place and its Red 5 and Green 10 for states; temples and religious art. 2 (OD-078): the first look, walnut and
// ivory, antique gold and the engraving, with lighter text than at first. 3 (OD-083): an autumn town at dusk, forest
// green, turquoise and pumpkin, drawn for this product. shade: the darkest ground as red green blue, laid over pictures.
const fade = (from, mid, to, up) => `linear-gradient(90deg,rgb(var(--shade)/${from}),rgb(var(--shade)/${mid}) 38%,rgb(var(--shade)/${to}) 72%),`
  + `linear-gradient(0deg,rgb(var(--shade)/${up}),transparent 60%)`;
const SLOTS = ['temple', 'tabernacle', 'sermon', 'plains', 'cumorah'];
const hero = (image, places, cover) => SLOTS.map((k) => `.${k}{background-image:${cover},url(/app/assets/${image[k]});`
  + `background-position:${`center,center,${places[k]}`}}`).join('\n');
const WARM = Object.fromEntries(SLOTS.map((k) => [k, 'engraving-2.svg']));
export const LOOKS = {
  1: { name: 'Temples, deep blue', icon: 'company', shade: '0 26 46',
    colours: { ground: '#00263f', deep: '#001a2e', raise: '#003057', rule: '#2c6283', line: '#1b4a68', text: '#ffffff', soft: '#d0e4ec',
      link: '#7de3f4', gold: '#ffb81c', act: '#007da5', act2: '#006184', green: '#bed21e', rose: '#fda1b2', red: '#8f124a', edge: '#6fa3bd', ok: '#123a2c' },
    more: `${hero(Object.fromEntries(SLOTS.map((k) => [k, `${k}.webp`])), { temple: 'center 34%', tabernacle: 'center 42%', sermon: 'center 19%',
      plains: 'center 72%', cumorah: 'center 20%' }, fade(0.8, 0.42, 0.1, 0.82))}
.hero.big.temple{background-position:center,center,center 8%}
.plain{background:var(--ground) url(/app/assets/engraving.svg) no-repeat center bottom -60px/min(900px,120vw)}` },
  2: { name: 'Classical, walnut and gold', icon: 'workpapers', shade: '27 17 15',
    colours: { ground: '#251713', deep: '#1b110f', raise: '#35231c', rule: '#7a5b44', line: '#4f392d', text: '#fdf6e6', soft: '#e6d8c0',
      link: '#f3d290', gold: '#d9ab55', act: '#7a5317', act2: '#5e3f10', green: '#b9d8a6', rose: '#f9b6ac', red: '#7d2836', edge: '#a98d6a', ok: '#2c4026' },
    more: `${hero(WARM, { temple: 'right 4% top -40px', tabernacle: 'right 8% top -150px', sermon: 'right 4% top -40px', plains: 'right 12% top -300px',
      cumorah: 'right 8% top -90px' }, 'linear-gradient(90deg,rgb(var(--shade)),rgb(var(--shade)/0) 75%),linear-gradient(0deg,rgb(var(--shade)/.6),transparent 60%)')}
.hero{background-color:#4a3021;background-size:auto,auto,760px auto}
main{background:url(/app/assets/engraving-2.svg) no-repeat right -120px bottom -80px/820px fixed}
.plain{background:var(--ground) url(/app/assets/engraving-2.svg) no-repeat center bottom -60px/min(900px,120vw)}.plain main{background:none}` },
  3: { name: 'Autumn town', icon: 'home', shade: '13 28 21',
    colours: { ground: '#14291f', deep: '#0d1c15', raise: '#1f3d2e', rule: '#5f7d4e', line: '#34523d', text: '#fff9ea', soft: '#e6dfc4',
      link: '#8feadb', gold: '#ffb52e', act: '#b0410f', act2: '#8a300a', green: '#c4e472', rose: '#ffb0a2', red: '#a3202e', edge: '#93b181', ok: '#24502f' },
    more: `${hero({ temple: 'town.webp', tabernacle: 'street.webp', sermon: 'lake.webp', plains: 'harvest.webp', cumorah: 'bridge.webp' },
      { temple: 'center 66%', tabernacle: 'center 72%', sermon: 'center 56%', plains: 'center 86%', cumorah: 'center 62%' }, fade(0.94, 0.62, 0, 0.55))}
.hero.big.temple{background-position:center,center,center 78%}
.plain{background:linear-gradient(0deg,rgb(var(--shade)/.1),rgb(var(--shade)/.72)),url(/app/assets/town.webp) no-repeat center/cover;min-height:100vh}
.plain main{background:rgb(var(--shade)/.92);border-radius:4px}` },
};
export const lookOf = (v) => (Object.hasOwn(LOOKS, String(v ?? '')) ? String(v) : '1');

// ---------------------------------------------------------------------------------------------------- style sheet
const sheet = (root, more) => `
@font-face{font-family:"EB Garamond";font-weight:500;font-display:swap;src:url(/app/assets/garamond-500.woff2) format("woff2")}
@font-face{font-family:"Source Sans 3";font-weight:400;font-display:swap;src:url(/app/assets/sans-400.woff2) format("woff2")}
@font-face{font-family:"Source Sans 3";font-weight:600;font-display:swap;src:url(/app/assets/sans-600.woff2) format("woff2")}
${root}
*{box-sizing:border-box}
html{scroll-behavior:smooth}
body{margin:0;background:var(--ground);color:var(--text);font:400 15px/1.4 "Source Sans 3",system-ui,sans-serif;font-variant-numeric:lining-nums tabular-nums}
.shell{display:grid;grid-template-columns:212px minmax(0,1fr);min-height:100vh}
.side{background:var(--deep);border-right:1px solid var(--rule);padding:18px 0;display:flex;flex-direction:column}
.side .in{position:sticky;top:18px}
.brand{display:flex;gap:9px;align-items:center;padding:0 18px;font:500 23px/1.1 "EB Garamond",Georgia,serif;color:var(--link);text-decoration:none}
.co{padding:5px 18px 12px;color:var(--soft);overflow-wrap:anywhere}
.side a.nav,.side button.nav,.side summary.nav{display:flex;gap:11px;align-items:center;width:100%;padding:7px 18px;border:0;border-left:3px solid transparent;border-radius:0;background:none;color:var(--text);font:inherit;text-align:left;text-decoration:none;cursor:pointer;min-height:36px}
.side a.nav:hover,.side button.nav:hover,.side summary.nav:hover{background:var(--raise)}
.side a.nav[aria-current]{border-left-color:var(--gold);background:var(--raise);color:#fff;font-weight:600}
.side hr{border:0;border-top:1px solid var(--rule);margin:10px 18px}
.side form{margin:0}
.looks summary{list-style:none}.looks summary::-webkit-details-marker{display:none}.looks{margin:0}
.looks form{padding:2px 0 6px}.side .looks button.nav{padding-left:34px;font-size:14px;min-height:32px}.side .looks button[aria-pressed=true]{color:var(--gold);font-weight:600}
.n{margin-left:auto;min-width:22px;padding:0 6px;border-radius:11px;background:var(--red);color:#fff;text-align:center;font-size:13px;line-height:20px}
main{min-width:0}
.hero{position:relative;display:flex;flex-direction:column;justify-content:flex-end;min-height:172px;padding:20px 26px 16px;background:var(--deep) center/cover no-repeat;border-bottom:2px solid var(--gold);text-shadow:0 1px 10px rgb(var(--shade)),0 0 3px rgb(var(--shade))}
.hero h1{margin:0}
.hero p{margin:3px 0 0;color:var(--text);max-width:70ch}
.hero.big{min-height:372px}.hero.big h1{font-size:46px}
.hero .tiles{grid-template-columns:repeat(auto-fit,minmax(150px,1fr));margin:16px 0 0;text-shadow:none}.hero .tile{background:rgb(var(--shade)/.82)}
.body{padding:16px 26px 60px}
.home{display:grid;grid-template-columns:minmax(300px,5fr) minmax(0,8fr);gap:14px;align-items:start}
.home .panel{margin:0}.home h2{font-size:22px}.home h2 .i{color:var(--link);width:21px;height:21px}
.home .tw{border:0;background:none;margin:4px 0}
.lists ul{columns:230px;column-gap:22px}
.steps{padding-left:0;list-style:none;counter-reset:s}
.steps li{counter-increment:s;position:relative;padding:7px 0 7px 38px;border-top:1px solid var(--line)}
.steps li:first-child{border-top:0}
.steps li::before{content:counter(s);position:absolute;left:0;top:6px;width:25px;height:25px;border:1px solid var(--link);border-radius:50%;color:var(--text);font:500 16px/23px "EB Garamond",Georgia,serif;text-align:center}
.year td.m,.year th.m{padding:5px 2px;text-align:center;font-size:13px;min-width:28px}
i.got,i.gone,i.later{display:inline-block;width:15px;height:15px;border-radius:2px;vertical-align:-3px;border:1px solid var(--green);background:var(--green)}
i.gone{border:2px solid var(--rose);background:none}i.later{border:1px dashed var(--edge);background:none}
.key{color:var(--soft);font-size:13px}.key i:not(:first-child){margin-left:12px}
.plain main{max-width:640px;margin:8vh auto 0;padding:32px;background:none}
h1,h2,h3{font-family:"EB Garamond",Georgia,serif;font-weight:500;line-height:1.15;text-wrap:balance}
h1{font-size:36px;margin:0 0 10px}
h2{font-size:24px;margin:24px 0 8px;padding-bottom:4px;border-bottom:1px solid var(--rule)}
h3{font-size:19px;margin:16px 0 6px;color:var(--text)}
h4{margin:12px 0 4px;font-size:15px}
p{margin:6px 0;max-width:88ch}
a{color:var(--link);text-underline-offset:3px}
a:hover{color:var(--text)}
ul{margin:6px 0;padding-left:20px}
code,pre{font-family:ui-monospace,Consolas,monospace;font-size:13px;overflow-wrap:anywhere}
pre{white-space:pre-wrap;background:var(--deep);border:1px solid var(--rule);border-radius:3px;padding:8px 10px;max-height:320px;overflow:auto}
small,.hint{color:var(--soft);font-size:13px}label small{white-space:nowrap}
.i{width:19px;height:19px;flex:none;fill:none;stroke:currentColor;stroke-width:1.6;stroke-linecap:round;stroke-linejoin:round;vertical-align:-4px}
:focus-visible{outline:2px solid var(--text);outline-offset:2px}
button,.button{display:inline-flex;gap:8px;align-items:center;min-height:36px;padding:6px 15px;border:1px solid var(--act);border-radius:4px;background:var(--act);color:#fff;font:600 15px/1.2 "Source Sans 3",system-ui,sans-serif;text-decoration:none;cursor:pointer}
button:hover,.button:hover{background:var(--act2);border-color:var(--link);color:#fff}
button.quiet,.button.quiet{border-color:var(--link);background:var(--deep);color:var(--text)}
button.quiet:hover,.button.quiet:hover{background:var(--raise);color:var(--text)}
button:disabled{opacity:.5;cursor:not-allowed}
input[type=text],input[type=date],input:not([type]),select{width:100%;min-height:36px;padding:6px 10px;border:1px solid var(--edge);border-radius:3px;background:var(--deep);color:var(--text);font:inherit}
input[type=checkbox]{width:18px;height:18px;accent-color:var(--link);vertical-align:-4px;margin:0 6px 0 0}
.fields{display:grid;grid-template-columns:repeat(auto-fill,minmax(205px,1fr));gap:9px 16px;align-items:start}
.field label{display:block;font-weight:600;margin-bottom:3px}
.field label small{font-weight:400}
.field .hint,.field .msg{display:block;font-size:13px;line-height:1.3;margin-top:3px}
.field .msg{color:var(--soft)}
.field.ok input,.field.ok select{border-color:var(--green)}
.field.ok .msg{color:var(--green)}
.field.bad input,.field.bad select{border:2px solid var(--rose);padding:5px 9px}
.field.bad .msg{color:var(--rose);font-weight:600}
.field.off{display:none}
.field .saved{color:var(--link)}
.fixed{display:block;min-height:36px;padding:7px 0;border-bottom:1px solid var(--rule)}
.msg{color:var(--rose)}
.lead{color:var(--soft)}
.notice{margin:0 0 14px;padding:9px 14px;border-radius:3px;border:1px solid var(--rule);background:var(--raise);max-width:none}
.notice.bad{background:var(--red);border-color:var(--red)}
.notice.ok{border-color:var(--green);background:var(--ok)}
.notice.warn{border-color:var(--gold)}
.panel,.card{background:rgb(var(--shade)/.86);border:1px solid var(--rule);border-radius:4px;padding:12px 16px;margin:0 0 14px}
.panel h2,.card h2{margin-top:0}
.save{position:sticky;bottom:0;display:flex;gap:10px;flex-wrap:wrap;margin-top:20px;padding:10px 0;background:linear-gradient(transparent,var(--ground) 30%)}
.row{display:flex;gap:10px;flex-wrap:wrap;align-items:center}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;margin:8px 0}
.tile{display:flex;gap:10px;align-items:center;padding:8px 11px;border:1px solid var(--rule);border-radius:4px;background:var(--deep);color:var(--text);text-decoration:none;min-height:52px}
.tile:hover{border-color:var(--link);color:var(--text)}
.tile .i{width:24px;height:24px;color:var(--link)}
.tile b{display:block;font:500 21px/1 "EB Garamond",Georgia,serif}
.tile span{font-size:13px;line-height:1.2;color:var(--soft)}
.tile.todo{border-color:var(--rose)}
.tile.todo b{color:var(--rose)}
.cols{display:grid;grid-template-columns:repeat(auto-fit,minmax(270px,1fr));gap:4px 22px}
.cols h3{margin-top:8px}
ol{margin:6px 0;padding-left:22px}li{margin:2px 0}
.tw{overflow-x:auto;margin:6px 0 12px;background:rgb(var(--shade)/.86);border:1px solid var(--rule);border-radius:4px}
table{border-collapse:collapse;width:100%}
th,td{padding:5px 11px;text-align:left;vertical-align:top;border-top:1px solid var(--line)}
tr:first-child>th{border-top:0;color:var(--soft);font-weight:600;border-bottom:1px solid var(--rule)}
tr>th[colspan]{color:var(--text);font:500 18px "EB Garamond",Georgia,serif}
td.num,th.num{text-align:right;white-space:nowrap}
.total td{border-top:1px solid var(--text);border-bottom:3px double var(--text);font-weight:600}
dl{display:grid;grid-template-columns:max-content minmax(0,1fr);gap:3px 16px;margin:6px 0}
dt{color:var(--soft)}dd{margin:0;overflow-wrap:anywhere}
dl dl{margin:0}
details{margin:8px 0}
summary{cursor:pointer;color:var(--link);padding:4px 0}
.review{display:grid;grid-template-columns:minmax(320px,5fr) minmax(0,7fr);gap:16px;align-items:start}
.document{position:sticky;top:10px}
.document iframe{width:100%;height:calc(100vh - 70px);border:1px solid var(--rule);background:#fff}
.review form{margin:0;display:flex;flex-wrap:wrap;gap:4px 8px;align-items:center}
.review td form label{flex:1 1 100%}
.review td button{min-height:30px;padding:3px 10px;font-size:14px}
.region{float:right;margin-left:8px}
.rose{color:var(--rose)}
${more}
@media (max-width:1100px){.home{grid-template-columns:minmax(0,1fr)}.review{grid-template-columns:1fr}.document{position:static}.document iframe{height:60vh}}
@media (max-width:760px){.year .num{display:none}.year td,.year th{padding-left:4px;padding-right:4px}.year td.m,.year th.m{min-width:0;padding:5px 1px;font-size:10px}.year i{width:11px;height:11px}.shell{grid-template-columns:1fr}.side{border-right:0;border-bottom:1px solid var(--rule);padding:10px 0}.side .in{position:static}
.side nav{display:flex;flex-wrap:wrap}.side a.nav,.side button.nav,.side summary.nav{width:auto;min-height:44px;padding:8px 12px;border-left:0;border-bottom:3px solid transparent}.side a.nav[aria-current]{border-bottom-color:var(--gold)}
.side hr{display:none}.hero{padding:14px}.hero.big{min-height:300px}.hero.big h1{font-size:34px}.body{padding:14px 14px 50px}h1{font-size:30px}button,.button,input[type=text],input[type=date],select{min-height:44px}}
@media (prefers-reduced-motion:reduce){html{scroll-behavior:auto}}
@media print{.side,.save,button,.button{display:none}.shell{display:block}body,main{background:#fff;color:#000}}
`;

const SHEETS = Object.fromEntries(Object.entries(LOOKS).map(([k, t]) => [k, sheet(`:root{color-scheme:dark;--shade:${t.shade};${Object.entries(t.colours)
  .map(([n, v]) => `--${n}:${v}`).join(';')}}`, t.more)]));
const sheetPath = (look) => `/app/assets/look${look === '1' ? '' : `-${look}`}.css`;

const bytes = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
export const LOOK_ASSET = new RegExp('^/app/assets/(?:look(?:-([23]))?\\.css|engraving(-2)?\\.svg|(garamond-500|sans-400|sans-600)\\.woff2|'
  + '(temple|tabernacle|sermon|plains|cumorah|town|street|lake|harvest|bridge)\\.webp)$');
export function lookAsset(path) {
  const m = path.match(LOOK_ASSET);
  if (!m) return null;
  const [, look, warm, font, picture] = m;
  const [body, type] = font ? [bytes(FONTS[font]), 'font/woff2'] : picture ? [bytes(PICTURES[picture] ?? TOWN[picture]), 'image/webp']
    : path.endsWith('.svg') ? [engraving(warm ? '#d9ab55' : undefined), 'image/svg+xml'] : [SHEETS[look ?? '1'], 'text/css; charset=utf-8'];
  return new Response(body, { status: 200, headers: { 'content-type': type, 'x-content-type-options': 'nosniff',
    'cache-control': font || picture ? 'public, max-age=604800' : 'no-cache' } });
}

// ----------------------------------------------------------------------------------------------------- page frame
const MENU = [['settings', 'Settings'], ['inbox', 'Inbox'], ['confirm', 'Confirmation'], ['exceptions', 'Worklist', 'worklist'],
  ['decisions', 'Decisions'], ['workpapers', 'Workpapers']];

// the picture behind the title of each page
const PICTURE_OF = { settings: 'tabernacle', inbox: 'plains', confirm: 'sermon', decisions: 'sermon', workpapers: 'cumorah' };

const head = (title, look) => '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
  + `<title>${e(title)}</title><link rel="stylesheet" href="${sheetPath(look)}"></head>`;
const wrap = (body) => body.replace(/<table/g, '<div class="tw"><table').replace(/<\/table>/g, '</table></div>');

// The button that changes the look (OD-083): it opens the three names; a press comes back to the same page
const looksMenu = (ctx, look) => `<details class="looks"><summary class="nav">${icon('look')}Style</summary><form method="post" action="/app/look?back=${e(encodeURIComponent(ctx.here ?? '/app/'))}">`
  + `<input type="hidden" name="csrf" value="${e(ctx.csrf)}">`
  + `${Object.entries(LOOKS).map(([k, t]) => `<button class="nav" name="look" value="${k}" aria-pressed="${k === look}">${icon(t.icon)}${e(t.name)}</button>`).join('')}</form></details>`;

// ctx: { look, here, csrf, view, company: { id, name, archived }, counts: { confirm, exceptions, decisions } }; without csrf the
// page of a user who is not signed in
export function frame(title, body, ctx = {}) {
  const look = lookOf(ctx.look);
  if (!ctx.csrf) return `${head(title, look)}<body class="plain"><main><h1>${e(title)}</h1>${wrap(body)}</main></body></html>`;
  const h = ctx.hero ?? {};
  const main = `<main><div class="hero ${PICTURE_OF[ctx.view] ?? 'temple'}${ctx.hero ? ' big' : ''}"><h1>${e(h.title ?? title)}</h1>`
    + `${h.html ?? ''}</div><div class="body">${wrap(body)}</div></main>`;
  const item = (href, name, ic, on, n) => `<a class="nav" href="${e(href)}"${on ? ' aria-current="page"' : ''}>${icon(ic)}${name}`
    + `${n ? `<span class="n">${e(n)}</span>` : ''}</a>`;
  const co = ctx.company;
  const menu = co ? MENU.map(([k, name, ic]) => item(`/app/c/${co.id}/${k}`, name, ic ?? k, ctx.view === k, ctx.counts?.[k])).join('')
    + `<hr>${item(`/app/c/${co.id}/reset`, 'Reset or archive', 'reset', ctx.view === 'reset')}` : '';
  return `${head(co ? `${title} · ${co.name}` : title, look)}<body><div class="shell"><header class="side"><div class="in">`
    + `<a class="brand" href="/app/">${icon('company')}TaxFinanceAI</a><div class="co">${co ? e(co.name) : ''}`
    + `${co?.archived ? ' (archived, read-only)' : ''}</div><nav aria-label="Menu">${item('/app/', 'Home', 'home', ctx.view === 'home')}`
    + `${menu}${item('/app/status', 'Status', 'status', ctx.view === 'status')}`
    + looksMenu(ctx, look)
    + `<form method="post" action="/app/signout"><input type="hidden" name="csrf" value="${e(ctx.csrf)}">`
    + `<button class="nav">${icon('signout')}Sign out</button></form></nav></div></header>${main}</div></body></html>`;
}

export const notice = (text, kind) => (text ? `<p class="notice ${kind}" role="${kind === 'bad' ? 'alert' : 'status'}">${e(text)}</p>` : '');

const HEX = /^[0-9a-f]{40,64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const label = (k) => {
  const t = k.replace(/_minor$/, '').replace(/_/g, ' ');
  return t ? t[0].toUpperCase() + t.slice(1) : k;
};
// A record in words for the user: names and amounts, without identifiers and hashes (those stay in the technical details)
export function facts(v) {
  if (v === null || v === undefined || v === '') return '';
  if (typeof v === 'boolean') return v ? 'Yes' : 'No';
  if (Array.isArray(v)) {
    const xs = v.map(facts).filter(Boolean);
    return xs.length ? `<ul>${xs.map((x) => `<li>${x}</li>`).join('')}</ul>` : '';
  }
  if (typeof v !== 'object') {
    const t = String(v);
    if (HEX.test(t) || UUID.test(t)) return '';
    return e(/^[0-9]{4}-[0-9]{2}-[0-9]{2}T/.test(t) ? when(t) : words(t));
  }
  const rows = Object.entries(v).map(([k, x]) => [e(label(k)), k.endsWith('_minor') ? e(money(x, v.currency)) : facts(x)])
    .filter(([, x]) => x);
  return rows.length ? `<dl>${rows.map(([k, x]) => `<dt>${k}</dt><dd>${x}</dd>`).join('')}</dl>` : '';
}
