// The look of every web view (OD-078, OD-081, OD-110; FSD 1.0 FU-11, FU-80): one page frame with the company menu, one style sheet,
// the typefaces, the icons and the pictures, all served by the Worker (the content security policy keeps default-src
// 'self'; no inline style, no outside host). Three looks share the sheet and differ in colours and pictures (OD-083); the
// user picks one in the menu. Also the words, amounts and times a user reads instead of codes, minor units and UTC. No
// company data is in the assets. Every text and ground pair of every look is at least 4.5 to 1 (worker/test/look.test.mjs).
import { FONTS } from './fonts.js';
import { KAI, KAIT_CHARS, KAI_CHARS, KAI_RANGE } from './kai_fonts.js';
import { PICTURES } from './pictures.js';
import { TOWN } from './town_pictures.js';
import { FIELD_SAYS, PATTERN_SAYS, bindFields } from './field_script.js';
import { LANGS } from './lang.js';
import { SEARCH_WORDS, bindSearch, searchHtml } from './search_view.js';
import { yearsHtml } from './years.js';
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
  HST_RETURN_V1: 'GST/HST return', ONTARIO_CCPC_T2_V1: 'T2 return of an Ontario CCPC', HELD: 'Not accepted yet',
  // the reasons of a change whose word is not the code itself (reason_view.js)
  WRONG_DATE: 'Wrong date or year', WRONG_TEXT: 'Wrong name or description', LATE_DOCUMENT: 'A document arrived later', WRONG_DOCUMENT: 'Wrong or unreadable document', CPA_ENTRY: 'Entry of the CPA', CRA_NOTICE: 'Notice of the CRA',
};
export function words(code) {
  const c = String(code ?? '');
  if (WORDS[c]) return WORDS[c];
  if (!/^[A-Z][A-Z0-9_]+$/.test(c)) return c;
  const t = c.toLowerCase().replace(/_/g, ' ').replace(/\b(cpa|cra|gst|hst|gifi|csv|pdf|ai|id|t2)\b/g, (x) => x.toUpperCase());
  return t[0].toUpperCase() + t.slice(1);
}

// a refusal that has no sentence of its own: the reference is what the user gives to the support
const COMMON = { 'E-AUTH-ROLE': 'only the CPA can do this', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  'E-YEAR-LOCKED': 'this belongs to a locked fiscal year, in whole or in part: use a report that starts after that year, or the CPA unlocks the year in the CPA area',
  'E-REASON-MISSING': 'the return of this year is filed: choose the reason of the change', 'E-REVIEW-OPEN': 'points of this year are still open, so it cannot be marked as reviewed',
  'E-REVIEW-DONE': 'this year is marked as reviewed already', 'E-REVIEW-NONE': 'this year is not marked as reviewed',
  'E-HOLDER-ONLY': 'only the person who holds this company can do this', 'E-CPA-DOES': 'this company has a CPA, who does this step', 'E-ADMIN-ONLY': 'only the administrator can do this',
  'E-ACCOUNT-SUSPENDED': 'this account is suspended: it can read and export, nothing else', 'E-ACCESS-READ-ONLY': 'the permission of the CPA is for reading only', 'E-AUTH-ENTITLEMENT': 'this account cannot open a company',
  'E-INPUT': 'an entry is not right', 'E-AMT-PRECISION': 'this amount has too many decimals', 'E-AMT-RANGE': 'this amount is too large', 'E-NOT-FOUND': 'not found in this company', 'E-STORE-PLATFORM': 'the files of this company lie in the storage of the platform, which needs no set-up',
  'E-STORE-OWN-DRIVE': 'the files of this company lie in the Google Drive of its owner', 'E-RELEASE-STATE': 'this version cannot be released; look at the list again', 'E-MAINTENANCE': 'the system is being updated; try again in a few minutes' };
export const commonLabels = () => Object.values(COMMON);
export const unknown = (code) => COMMON[code] ?? `the system could not complete this step (reference ${/^E-[A-Z0-9-]{1,40}$/.test(String(code)) ? code : 'E-UNAVAILABLE'})`;

// an amount in minor units as printed: 115000 CAD -> 1,150.00 CAD
export function money(minor, currency) {
  const t = String(minor ?? '');
  if (!/^-?[0-9]{1,18}$/.test(t)) return t;
  const places = currency === 'JPY' || currency === 'KRW' ? 0 : 2;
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
  edit: '<path d="m4.5 19.5 1-4L16 5l3 3L8.5 18.5zM13.5 7.5l3 3"/>',
  lock: '<path d="M5.5 10.5h13v10h-13zM8 10.5V7.5a4 4 0 0 1 8 0v3M12 14.5v2.5"/>',
  home: '<path d="M3 11.5 12 4l9 7.5M5.5 9.5V20h13V9.5M10 20v-6h4v6"/>',
  settings: '<circle cx="12" cy="12" r="3.2"/><path d="M12 2.8v3M12 18.2v3M2.8 12h3M18.2 12h3M5.5 5.5l2.1 2.1M16.4 16.4l2.1 2.1M18.5 5.5l-2.1 2.1M7.6 16.4l-2.1 2.1"/>',
  inbox: '<path d="M3.5 13.5 6.5 5h11l3 8.5V19h-17zM3.5 13.5h5l1.2 2.5h4.6l1.2-2.5h5"/>',
  confirm: '<path d="M6 3.5h9l3.5 3.5v13.5H6zM15 3.5V7h3.5M9 13.5l2.2 2.2 4.3-4.7"/>',
  worklist: '<path d="M9 6.5h11M9 12h11M9 17.5h11M3.8 6.3l1.1 1.1 2-2.2M3.8 11.8l1.1 1.1 2-2.2M3.8 17.3l1.1 1.1 2-2.2"/>',
  decisions: '<path d="M12 4v16M8 20h8M5 7h14M5 7l-2.8 6h5.6zM19 7l-2.8 6h5.6zM2.2 13a2.8 2.8 0 0 0 5.6 0M16.2 13a2.8 2.8 0 0 0 5.6 0"/>',
  look: '<path d="M12 3.5a8.5 8.5 0 1 0 0 17c1.6 0 2-1 1.6-2-.6-1.6.4-2.6 2-2.6h2.2a2.7 2.7 0 0 0 2.7-2.8c0-5.2-3.8-9.6-8.5-9.6z"/><path d="M7.6 12.2v.1M9.6 8v.1M14.4 8v.1"/>',
  workpapers: '<path d="M4 4.5h6a2 2 0 0 1 2 2V20a2 2 0 0 0-2-1.5H4zM20 4.5h-6a2 2 0 0 0-2 2V20a2 2 0 0 1 2-1.5h6z"/>',
  gst: '<path d="M5 19 19 5"/><circle cx="7.5" cy="7.5" r="3"/><circle cx="16.5" cy="16.5" r="3"/>',
  calendar: '<path d="M4 6h16v14H4zM4 10.5h16M8.5 3.5V8M15.5 3.5V8M8 14h2.5M13.5 14H16M8 17h2.5"/>',
  cpa: '<path d="M4 8.5h16v11H4zM9 8.5V6a1.5 1.5 0 0 1 1.5-1.5h3A1.5 1.5 0 0 1 15 6v2.5M4 13h16M12 12v2.5"/>',
  tasks: '<path d="M4 5h9v7H8l-2.5 2.5V12H4zM15.5 9.5H20v7h-1.5V19L16 16.5h-5V14"/>',
  registers: '<path d="M5 3.5h12.5a1.5 1.5 0 0 1 1.5 1.5v15.5H6.5A1.5 1.5 0 0 1 5 19zM5 19a1.5 1.5 0 0 1 1.5-1.5H19M8.5 7.5h7M8.5 11h7"/>',
  costs: '<path d="M4 11.5 12 5l8 6.5M6.5 10v9h11v-9M9.5 19v-4.5h5V19"/>',
  invoices: '<path d="M6 2.5h12v19l-3-2-3 2-3-2-3 2zM9 7.5h6M9 11h6M9 14.5h3.5"/>',
  payroll: '<circle cx="8" cy="8" r="3.2"/><path d="M2.5 19.5v-2a4 4 0 0 1 4-4h3a4 4 0 0 1 4 4v2M15 6.5h6.5M15 10.5h6.5M17 14.5h4.5"/>',
  ledger: '<path d="M4 4h16v16H4zM4 9h16M9.5 9v11M12.5 12.5H17M12.5 16H17"/>',
  clients: '<circle cx="9" cy="8" r="3.2"/><path d="M3 19.5v-1.8a4.2 4.2 0 0 1 4.2-4.2h3.6a4.2 4.2 0 0 1 4.2 4.2v1.8M15.5 5.2a3 3 0 0 1 0 5.6M17.5 13.8a4 4 0 0 1 3.5 4v1.7"/>',
  reset: '<path d="M4 4.5h16v4H4zM5.5 8.5V20h13V8.5M9.5 12.5h5"/>',
  status: '<path d="M3 12.5h4l2.5-7 4.5 13 2.5-6H21"/>',
  device: '<path d="M7 2.5h10v19H7zM10.5 18.5h3M10 9.5a2 2 0 0 1 4 0v2l1 1.5H9l1-1.5z"/>',
  admin: '<path d="M12 3 4.5 6v5.5c0 4.6 3.2 7.8 7.5 9.5 4.3-1.7 7.5-4.9 7.5-9.5V6zM8.8 12l2.3 2.3 4.2-4.4"/>',
  signout: '<path d="M10 4H4.5v16H10M9.5 12H20M16 8l4 4-4 4"/>',
  yes: '<path d="m5 12.5 4.5 4.5L19 7"/>', no: '<path d="m6 6 12 12M18 6 6 18"/>', back: '<path d="M20 12H5M10 6.5 4.5 12l5.5 5.5"/>',
  save: '<path d="M4.5 4.5h12l3 3v12h-15zM8 4.5v5h7v-5M8 19.5v-6h8v6"/>', play: '<path d="M7 4.5 19 12 7 19.5z"/>',
  link: '<path d="M14 4.5h5.5V10M19.5 4.5 11 13M10 6H4.5v13.5H18V14"/>', refresh: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3M19.5 3.5v4h-4"/>',
  file: '<path d="M6 3.5h9l3.5 3.5v13.5H6zM15 3.5V7h3.5M9 11h6.5M9 14h6.5M9 17h4"/>',
  send: '<path d="M12 19V5M6 11l6-6 6 6"/>', later: '<circle cx="12" cy="12" r="8.2"/><path d="M12 7.5V12l3.2 2"/>',
  copy: '<path d="M8.5 8.5h11v11h-11zM15.5 8.5v-4h-11v11h4"/>', menu: '<path d="M4 7h16M4 12h16M4 17h16"/>',
  lang: '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c5 5 5 12 0 17M12 3.5c-5 5-5 12 0 17"/>',
  banking: '<path d="M2.5 6.5h19v11h-19zM2.5 10.5h19M6 14.2h4M15.5 14.2h2.5"/>', search: '<circle cx="10.5" cy="10.5" r="6"/><path d="m15 15 5.5 5.5"/>',
  cra: '<path d="M4 6.5h16v12H4zM4 7l8 6.5L20 7"/>', slips: '<path d="M3.5 5.5h17v13h-17zM3.5 9.5h17M12 9.5v9M6 13h3M6 16h3M14.8 13h3M14.8 16h3"/>',
  dividends: '<path d="M12 3.5a8.5 8.5 0 1 0 8.5 8.5H12zM15 3.8A8.5 8.5 0 0 1 20.2 9H15z"/>',
  reports: '<path d="M4 20.5h16.5M6.5 20.5v-7M11 20.5V9M15.5 20.5v-9.5M20 20.5V5"/>', messages: '<path d="M4 5h16v11h-8.5L7 19.5V16H4zM8 9h8M8 12h5"/>',
  people: '<circle cx="12" cy="7.5" r="3.4"/><path d="M5 20v-1.5a5 5 0 0 1 5-5h4a5 5 0 0 1 5 5V20"/>', wave: '<path d="M12 3.5v10M8 9.8l4 4 4-4M4 14v6h16v-6"/>',
  sales: '<path d="M6 2.5h12v19l-3-2-3 2-3-2-3 2zM12 14.5v-7M9 10.3l3-3 3 3"/>', purchases: '<path d="M6 2.5h12v19l-3-2-3 2-3-2-3 2zM12 7.5v7M9 11.7l3 3 3-3"/>',
  overview: '<path d="M4 4.5h7v6H4zM13.5 4.5H20v6h-6.5zM4 13.5h7v6H4zM13.5 13.5H20v6h-6.5z"/>', aiuse: '<path d="M4 17.5a8.5 8.5 0 1 1 16 0M12 15l4-5M12 15v.1"/>', leave: '<path d="M12 4v10M8 10.5l4 4 4-4M4.5 19.5h15"/>',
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
      link: '#7de3f4', gold: '#ffb81c', act: '#007da5', act2: '#006184', green: '#bed21e', rose: '#fda1b2', red: '#8f124a', edge: '#6fa3bd', ok: '#123a2c', c1: '#3f8ef0', c2: '#de7d22', c3: '#12ab8a' },
    more: `${hero(Object.fromEntries(SLOTS.map((k) => [k, `${k}.webp`])), { temple: 'center 34%', tabernacle: 'center 42%', sermon: 'center 19%',
      plains: 'center 72%', cumorah: 'center 20%' }, fade(0.8, 0.42, 0.1, 0.82))}
.hero.big.temple{background-position:center,center,center 8%}
body.plain{background:var(--ground) url(/app/assets/engraving.svg) no-repeat center bottom -60px/min(900px,120vw)}` },
  2: { name: 'Classical, walnut and gold', icon: 'workpapers', shade: '27 17 15',
    colours: { ground: '#251713', deep: '#1b110f', raise: '#35231c', rule: '#7a5b44', line: '#4f392d', text: '#fdf6e6', soft: '#e6d8c0',
      link: '#f3d290', gold: '#d9ab55', act: '#7a5317', act2: '#5e3f10', green: '#b9d8a6', rose: '#f9b6ac', red: '#7d2836', edge: '#a98d6a', ok: '#2c4026', c1: '#4f97dd', c2: '#c98a1e', c3: '#d9679a' },
    more: `${hero(WARM, { temple: 'right 4% top -40px', tabernacle: 'right 8% top -150px', sermon: 'right 4% top -40px', plains: 'right 12% top -300px',
      cumorah: 'right 8% top -90px' }, 'linear-gradient(90deg,rgb(var(--shade)),rgb(var(--shade)/0) 75%),linear-gradient(0deg,rgb(var(--shade)/.6),transparent 60%)')}
.hero{background-color:#4a3021;background-size:auto,auto,760px auto}
main{background:url(/app/assets/engraving-2.svg) no-repeat right -120px bottom -80px/820px fixed}
body.plain{background:var(--ground) url(/app/assets/engraving-2.svg) no-repeat center bottom -60px/min(900px,120vw)}body.plain main{background:none}` },
  3: { name: 'Autumn town', icon: 'home', shade: '13 28 21',
    colours: { ground: '#14291f', deep: '#0d1c15', raise: '#1f3d2e', rule: '#5f7d4e', line: '#34523d', text: '#fff9ea', soft: '#e6dfc4',
      link: '#8feadb', gold: '#ffb52e', act: '#b0410f', act2: '#8a300a', green: '#c4e472', rose: '#ffb0a2', red: '#a3202e', edge: '#93b181', ok: '#24502f', c1: '#3fae9f', c2: '#dd7a2c', c3: '#9a8fe0' },
    more: `${hero({ temple: 'town.webp', tabernacle: 'street.webp', sermon: 'lake.webp', plains: 'harvest.webp', cumorah: 'bridge.webp' },
      { temple: 'center 66%', tabernacle: 'center 72%', sermon: 'center 56%', plains: 'center 86%', cumorah: 'center 62%' }, fade(0.94, 0.62, 0, 0.55))}
.hero.big.temple{background-position:center,center,center 78%}
body.plain{background:linear-gradient(0deg,rgb(var(--shade)/.1),rgb(var(--shade)/.72)),url(/app/assets/town.webp) no-repeat center/cover;min-height:100vh}
body.plain main{background:rgb(var(--shade)/.92);border-radius:4px}` },
};
export const lookOf = (v) => (Object.hasOwn(LOOKS, String(v ?? '')) ? String(v) : '1');

// ---------------------------------------------------------------------------------------------------- style sheet
const sheet = (root, more) => `
@font-face{font-family:"EB Garamond";font-weight:500;font-display:swap;src:url(/app/assets/garamond-500.woff2) format("woff2")}
@font-face{font-family:"Source Sans 3";font-weight:400;font-display:swap;src:url(/app/assets/sans-400.woff2) format("woff2")}
@font-face{font-family:"Source Sans 3";font-weight:600;font-display:swap;src:url(/app/assets/sans-600.woff2) format("woff2")}
@font-face{font-family:"LXGW WenKai";font-weight:400;font-display:swap;src:url(/app/assets/kai-400.woff2?v=${KAI_CHARS.length}) format("woff2");unicode-range:${KAI_RANGE}}
@font-face{font-family:"LXGW WenKai";font-weight:500 700;font-display:swap;src:url(/app/assets/kai-500.woff2?v=${KAI_CHARS.length}) format("woff2");unicode-range:${KAI_RANGE}}
@font-face{font-family:"LXGW WenKai T";font-weight:400;font-display:swap;src:url(/app/assets/kait-400.woff2?v=${KAIT_CHARS.length}) format("woff2");unicode-range:${KAI_RANGE}}
@font-face{font-family:"LXGW WenKai T";font-weight:500 700;font-display:swap;src:url(/app/assets/kait-500.woff2?v=${KAIT_CHARS.length}) format("woff2");unicode-range:${KAI_RANGE}}
@view-transition{navigation:auto}
${root}
*{box-sizing:border-box}
html{scroll-behavior:smooth}
body{margin:0;background:var(--ground);color:var(--text);font:400 15px/1.4 "Source Sans 3","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",system-ui,sans-serif;font-variant-numeric:lining-nums tabular-nums}
.shell{display:grid;grid-template-columns:212px minmax(0,1fr);min-height:100vh}
.side{background:var(--deep);border-right:1px solid var(--rule);padding:18px 0;display:flex;flex-direction:column}
.side .in{position:static}
.top{display:flex;flex-direction:column}.top .brand{order:0}.burger,.vh{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
.langs{display:flex;gap:2px;align-items:center;padding:0 8px 12px 18px}.langs button{min-height:34px;padding:4px 6px;white-space:nowrap;border:0;border-bottom:2px solid transparent;border-radius:0;background:none;color:var(--soft);font-weight:400}
.langs button:hover{color:var(--text);background:var(--raise)}.langs button[aria-pressed=true]{color:var(--text);border-bottom-color:var(--gold)}.langs .i{color:var(--link);margin-right:4px}
body.plain .langs{padding:0 0 22px;margin-left:-4px}
.tabs{display:none}
.brand{display:flex;gap:9px;align-items:center;padding:0 18px;font:500 23px/1.1 "EB Garamond","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",Georgia,serif;color:var(--link);text-decoration:none}
.co{padding:5px 18px 12px;color:var(--soft);overflow-wrap:anywhere}
.co small{color:var(--soft)}details.co{margin:0}details.co summary{display:flex;gap:8px;align-items:flex-start;padding:6px 8px;margin:0 -8px;border:1px solid var(--rule);border-radius:4px;color:var(--text);list-style:none}details.co summary::-webkit-details-marker{display:none}
details.co summary::after{content:"";flex:none;width:7px;height:7px;margin:5px 2px 0 auto;border:solid var(--link);border-width:0 2px 2px 0;transform:rotate(45deg)}details.co summary:hover{background:var(--raise)}details.co[open] summary::after{transform:translateY(4px) rotate(225deg)}
details.co ul{list-style:none;margin:4px -8px 0;padding:0;max-height:50vh;overflow:auto;background:var(--raise);border-radius:4px}details.co li{margin:0}details.co li a{display:block;padding:8px 10px;color:var(--text);text-decoration:none}details.co li a:hover{background:var(--ground)}
.side .nav.off{opacity:.6}.side span.nav.off{cursor:not-allowed}
.grp{margin:0}.grp summary{display:flex;align-items:center;padding:11px 18px 4px;color:var(--soft);font-size:12.5px;font-weight:600;letter-spacing:.04em;list-style:none;cursor:pointer}.grp summary::-webkit-details-marker{display:none}.grp summary::after{content:"";width:6px;height:6px;margin:0 2px 0 auto;border:solid var(--soft);border-width:0 1.5px 1.5px 0;transform:rotate(-45deg)}.grp[open] summary::after{transform:rotate(45deg)}.grp summary:hover{color:var(--text)}
.find{position:relative;margin:0 10px 8px}.find .i{position:absolute;left:9px;top:9px;width:18px;height:18px;color:var(--link);pointer-events:none}.find input[data-find]{width:100%;min-height:36px;padding:5px 8px 5px 34px}.find ul{position:absolute;z-index:8;left:0;right:0;top:100%;min-width:230px;margin:3px 0 0;padding:4px;list-style:none;background:var(--raise);border:1px solid var(--rule);border-radius:4px;box-shadow:0 8px 24px rgb(0 0 0/.35)}.find li{margin:0}.find li[data-none]{padding:9px 10px;color:var(--soft)}.find li a{display:block;padding:9px 10px;border-radius:3px;color:var(--text);text-decoration:none}.find li a:hover,.find li a:focus{background:var(--ground)}
.foot{display:flex;flex-wrap:wrap;gap:2px 18px;margin:0;padding:14px 26px 18px;border-top:1px solid var(--rule);background:rgb(var(--shade)/.86);color:var(--soft);font-size:13px}body.plain .foot{max-width:640px;margin:18px auto;padding:14px 32px}
.side a.nav,.side button.nav,.side summary.nav,.side span.nav{display:flex;gap:11px;align-items:center;width:100%;padding:7px 18px;border:0;border-left:3px solid transparent;border-radius:0;background:none;color:var(--text);font:inherit;text-align:left;text-decoration:none;cursor:pointer;min-height:36px}
.side a.nav:hover,.side button.nav:hover,.side summary.nav:hover{background:var(--raise)}
.side a.nav[aria-current]{border-left-color:var(--gold);background:var(--raise);color:#fff;font-weight:600}
.side hr{border:0;border-top:1px solid var(--rule);margin:10px 18px}
.side form{margin:0}
.looks summary{list-style:none}.looks summary::-webkit-details-marker{display:none}.looks{margin:0}
.looks form{padding:2px 0 6px}.side .looks button.nav{padding-left:34px;font-size:14px;min-height:32px}.side .looks button[aria-pressed=true]{color:var(--gold);font-weight:600}
.n{margin-left:auto;min-width:22px;padding:0 6px;border-radius:11px;background:var(--red);color:#fff;text-align:center;font-size:13px;line-height:20px}
main{min-width:0}
.hero{position:relative;display:flex;flex-direction:column;justify-content:flex-end;min-height:172px;padding:20px 26px 16px;background:var(--deep) center/cover no-repeat;border-bottom:2px solid var(--gold);text-shadow:0 1px 10px rgb(var(--shade)),0 0 3px rgb(var(--shade))}
.hero h1{margin:0}.hero .mark-co{margin:4px 0 0;font-size:.9rem}.co li .mark-co{padding:0 8px}.co .add .off{opacity:.55;cursor:not-allowed}
.hero p{margin:3px 0 0;color:var(--text);max-width:70ch}
.yearbar{display:flex;flex-wrap:wrap;gap:4px 18px;align-items:center;margin-top:8px}.yearbar p{margin:0}.yearbar .others a{margin-left:10px;white-space:nowrap}
.years{position:relative;margin:0}.years summary{display:flex;gap:8px;align-items:center;min-height:36px;padding:5px 12px;border:1px solid var(--gold);border-radius:4px;background:rgb(var(--shade)/.86);color:var(--text);list-style:none}.years summary::-webkit-details-marker{display:none}.years summary b{font-weight:600}
.years summary::after{content:"";flex:none;width:7px;height:7px;margin:-4px 2px 0 4px;border:solid var(--link);border-width:0 2px 2px 0;transform:rotate(45deg)}.years[open] summary::after{transform:translateY(4px) rotate(225deg)}.years summary:hover{background:var(--raise)}
.years ul{position:absolute;z-index:4;left:0;min-width:100%;width:max-content;max-width:calc(100vw - 28px);max-height:50vh;overflow:auto;list-style:none;margin:4px 0 0;padding:0;background:var(--raise);border:1px solid var(--rule);border-radius:4px;text-shadow:none}.years li{margin:0}
.years li a{display:flex;gap:12px;align-items:center;min-height:36px;padding:7px 12px;color:var(--text);text-decoration:none}.years li a:hover{background:var(--ground)}.years li a[aria-current]{box-shadow:inset 3px 0 var(--gold);font-weight:600}
.body{padding:16px 26px 60px}
.hero.big{min-height:0;padding:34px 32px 0}.hero.big h1{font-size:clamp(30px,3.6vw,46px);line-height:1.14;max-width:18em}
.hero .sub{margin-top:10px;font-size:17px;text-shadow:0 0 8px rgb(var(--shade)),0 0 2px rgb(var(--shade))}.hero .sub b{font-weight:600;margin-right:6px}.hero .sub span{display:inline-block}
.wins{display:flex;gap:18px;margin-top:24px;align-items:flex-start}
.win{width:122px;color:var(--text);text-align:center;line-height:1.3;text-decoration:none;text-shadow:0 0 8px rgb(var(--shade)),0 0 3px rgb(var(--shade))}
.win .glass{display:grid;place-items:center;height:104px;margin:0 12px;border:2px solid var(--edge);border-bottom:0;border-radius:49px 49px 0 0;background:linear-gradient(90deg,transparent 48.5%,rgb(var(--shade)) 48.5% 51.5%,transparent 51.5%),linear-gradient(0deg,transparent 58%,rgb(var(--shade)) 58% 61%,transparent 61%),linear-gradient(rgb(var(--shade)/.6),rgb(var(--shade)/.88))}
.win .glass .i{width:44px;height:44px;padding:9px;border-radius:50%;background:rgb(var(--shade)/.94)}
.win .name{display:block;padding:8px 2px 14px;border-top:3px solid var(--edge)}.win .name b{display:block;font-weight:600}
.win:hover .glass{border-color:var(--text)}.win[aria-current] .glass{border-color:var(--gold)}.win[aria-current] .name{border-top-color:var(--gold)}
.win.lit .glass{border-color:var(--gold);color:#1b110f;box-shadow:0 0 34px rgb(255 184 28/.5);background:linear-gradient(90deg,transparent 48.5%,#7a4a00 48.5% 51.5%,transparent 51.5%),linear-gradient(0deg,transparent 58%,#7a4a00 58% 61%,transparent 61%),radial-gradient(circle at 50% 45%,#fff3c9,#ffc84a 60%,#f0a010)}
.win.lit .glass .i{background:#fff3c9}
.mark{display:block;width:26px;height:36px;border:2px solid var(--gold);border-radius:13px 13px 2px 2px;background:linear-gradient(90deg,transparent 45%,#7a4a00 45% 55%,transparent 55%),linear-gradient(0deg,transparent 52%,#7a4a00 52% 59%,transparent 59%),radial-gradient(circle at 50% 45%,#fff3c9,#ffc84a 65%,#f0a010);box-shadow:0 0 16px rgb(255 184 28/.45);animation:breathe 1.6s ease-in-out 2}
.busy .mark{animation-iteration-count:infinite}
@keyframes breathe{50%{box-shadow:0 0 30px 5px rgb(255 184 28/.75);filter:brightness(1.18)}}
.home-page .body{padding:0}.home-page .body>.notice{margin:18px 32px 0}
.desk{display:grid;grid-template-columns:minmax(0,1fr) 340px;align-items:start}
.flow{display:flex;flex-direction:column;min-height:62vh;padding:26px 32px 0}
.turn{display:grid;grid-template-columns:26px minmax(0,1fr);gap:16px;margin-bottom:28px;max-width:900px}
.full .turn:first-child{max-width:none}
.said>*{margin:0 0 14px}.said p{max-width:44em}
.say{margin:0 0 12px;padding:0;border:0;font-size:24px;line-height:1.4;text-wrap:pretty}
.said>.need{padding:14px 16px 16px;border:1px solid var(--gold);background:rgb(var(--shade)/.6)}.need .fields{margin-bottom:16px}
.said .row form{margin:0}
.next{color:var(--soft)}.next a{margin-right:12px}
.me{width:fit-content;max-width:80%;margin:0 0 18px auto;padding:9px 16px;border-radius:18px 18px 3px 18px;background:var(--act);color:#fff;overflow-wrap:anywhere}
#answer{max-width:900px;scroll-margin-top:24px}
.letter{white-space:pre-wrap;overflow-wrap:anywhere;max-width:80ch;max-height:420px;overflow:auto;margin:0 0 12px;padding:12px 16px;border:1px solid var(--rule);background:var(--deep)}
.hand blockquote{margin:0 0 10px;padding:10px 14px;border-left:3px solid var(--gold);background:var(--deep);overflow-wrap:anywhere}
button.ok[data-copy]{border-color:var(--green);color:var(--green)}
.cards+.part,.cards+.record{margin-top:20px}.cards.wide{grid-template-columns:repeat(auto-fit,minmax(min(440px,100%),1fr))}.card.account .tw{margin-bottom:8px}ul.files,ul.points{list-style:none;margin:0;padding:0}ul.files li{display:flex;flex-wrap:wrap;justify-content:space-between;gap:2px 12px;padding:7px 0;border-top:1px solid var(--line);overflow-wrap:anywhere}ul.files li:first-child{border-top:0}ul.files .state{align-self:flex-start}ul.points li{padding:1px 0}
article.terms{max-width:80ch;margin:12px 0;padding:14px 18px;border:1px solid var(--rule);border-radius:4px;background:var(--deep);overflow-wrap:anywhere}.outline{border-style:dashed;color:var(--soft)}.outline h2{color:var(--text)}
ol.talk{list-style:none;margin:0 0 18px;padding:0;max-width:900px}.talk .msg{width:fit-content;max-width:min(80ch,88%);margin:0 0 12px;padding:9px 14px;border:1px solid var(--rule);border-radius:4px 14px 14px 14px;background:rgb(var(--shade)/.86);color:var(--text)}.talk .msg.own{margin-left:auto;border-radius:14px 4px 14px 14px;background:var(--raise)}.talk .msg.new{border-color:var(--gold)}.talk .who{display:flex;flex-wrap:wrap;gap:2px 10px;align-items:center;margin:0 0 4px}.talk .who time{color:var(--soft);font-size:13px}.talk .text{margin:0;white-space:pre-wrap;overflow-wrap:anywhere}.talk blockquote{margin:0 0 6px;padding:2px 10px;border-left:3px solid var(--rule);color:var(--soft)}
ul.gone{list-style:none;padding:0;margin:4px 0 12px}ul.gone li{display:flex;flex-wrap:wrap;gap:2px 14px;padding:7px 0;border-top:1px solid var(--line)}ul.gone b{min-width:12em;font-weight:600}ul.gone span{color:var(--soft)}
.ask{position:sticky;bottom:0;z-index:3;margin:auto -32px 0;padding:22px 32px 16px;background:linear-gradient(transparent,var(--ground) 24%)}
.chips{display:flex;gap:8px;margin:0 -32px 10px 0;padding:3px 32px 3px 3px;overflow-x:auto;scrollbar-width:none}
.chip{flex:none;padding:5px 14px;border-color:var(--rule);border-radius:18px;background:var(--deep);color:var(--text);font-weight:400}.chip:hover{border-color:var(--link);background:var(--raise);color:var(--text)}
.bar{display:flex;gap:12px;align-items:center;max-width:860px;padding:6px 6px 6px 8px;border:1px solid var(--edge);border-radius:6px;background:var(--deep)}.bar:focus-within{border-color:var(--gold)}
.bar input[type=text]{flex:1;min-width:0;min-height:44px;border:0;background:none;outline:0;font-size:17px}.bar input::placeholder{color:var(--soft);opacity:1}
.bar .send{justify-content:center;width:44px;height:44px;padding:0}
.ask small{display:block;margin-top:6px}
.facts{display:grid;gap:22px;padding:24px 26px 30px 0}.facts h2{display:flex;gap:9px;align-items:center;margin:0 0 4px;font-size:20px}.facts h2 .i{color:var(--link)}
.facts h3{margin:10px 0 2px;font-size:16px}.facts .tw{border:0;background:none;margin:2px 0}
.accs{list-style:none;margin:0;padding:0}.accs li{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:0 10px;margin:0;padding:8px 0;border-bottom:1px solid var(--line)}.accs b{font-weight:600;overflow-wrap:anywhere}.accs small{grid-column:1/-1}
.facts .year{table-layout:fixed}.facts .year th:first-child{width:92px}.facts .year td:first-child,.facts .year th:first-child{padding-left:0}
.desk.full{grid-template-columns:minmax(0,1fr)}.desk.full .facts{grid-template-columns:repeat(auto-fit,minmax(290px,1fr));padding:10px 32px 30px}
.lists ul{columns:230px;column-gap:22px}
.year td.m,.year th.m{padding:4px 1px;text-align:center;font-size:12px}
.slow{visibility:hidden;animation:slow 0s 3s forwards}@keyframes slow{to{visibility:visible}}
.uploads{list-style:none;margin:8px 0 0;padding:0}.uploads li{display:flex;flex-wrap:wrap;gap:4px 12px;align-items:center;padding:8px 0;border-top:1px solid var(--line)}.uploads li.ok{color:var(--text)}.uploads li.bad{color:var(--rose)}.uploads progress{flex:1 1 120px;max-width:220px;height:8px;accent-color:var(--gold)}
i.got,i.gone,i.later,i.twice{display:inline-block;width:14px;height:14px;border-radius:2px;vertical-align:-3px;border:1px solid var(--act);background:var(--act)}
i.twice{border-color:var(--gold);background:var(--gold)}i.gone{border:2px solid var(--rose);background:none}i.later{border:1px dashed var(--edge);background:none}
.key{color:var(--soft);font-size:13px}.key i:not(:first-child){margin-left:12px}:lang(zh) .key i{margin-right:5px}
body.plain main{max-width:640px;margin:8vh auto 0;padding:32px;background:none}
h1,h2,h3{font-family:"EB Garamond","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",Georgia,serif;font-weight:500;line-height:1.15;text-wrap:balance}
h1{font-size:36px;margin:0 0 10px}
h2{font-size:24px;margin:24px 0 8px;padding-bottom:4px;border-bottom:1px solid var(--rule)}
h3{font-size:19px;margin:16px 0 6px;color:var(--text)}
:is(h2,h3) small{font-family:"Source Sans 3","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",system-ui,sans-serif;font-size:15px}:is(h2,h3) .state{margin-left:8px;font-family:"Source Sans 3","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",system-ui,sans-serif}
h4{margin:12px 0 4px;font-size:15px}
p{margin:6px 0;max-width:88ch}
a{color:var(--link);text-underline-offset:3px}
a:hover{color:var(--text)}
ul{margin:6px 0;padding-left:20px}
code,pre{font-family:ui-monospace,Consolas,monospace;font-size:13px;overflow-wrap:anywhere}
pre{white-space:pre-wrap;background:var(--deep);border:1px solid var(--rule);border-radius:3px;padding:8px 10px;max-height:320px;overflow:auto}
small,.hint{color:var(--soft);font-size:13px}label small{white-space:nowrap}:lang(zh) :is(label,.year td,.parts a,summary,h2,h3) small,:lang(zh) summary span[translate=no]{margin-left:4px}
.i{width:19px;height:19px;flex:none;fill:none;stroke:currentColor;stroke-width:1.6;stroke-linecap:round;stroke-linejoin:round;vertical-align:-4px}
:focus-visible{outline:2px solid var(--text);outline-offset:2px}
button,.button{display:inline-flex;gap:8px;align-items:center;min-height:36px;padding:6px 15px;border:1px solid var(--act);border-radius:4px;background:var(--act);color:#fff;font:600 15px/1.2 "Source Sans 3","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",system-ui,sans-serif;text-decoration:none;cursor:pointer}
button:hover,.button:hover{background:var(--act2);border-color:var(--link);color:#fff}
button.quiet,.button.quiet{border-color:var(--link);background:var(--deep);color:var(--text)}
button.quiet:hover,.button.quiet:hover{background:var(--raise);color:var(--text)}
button:disabled{border-color:var(--rule);background:var(--deep);color:var(--soft);opacity:.75;cursor:not-allowed}
:is(input,select,textarea):disabled{border-color:var(--rule);color:var(--soft);opacity:.85;cursor:not-allowed}
input[type=text],input[type=search],input[type=email],input[type=date],input:not([type]),select{width:100%;min-height:36px;padding:6px 10px;border:1px solid var(--edge);border-radius:3px;background:var(--deep);color:var(--text);font:inherit}
input[type=checkbox]{width:18px;height:18px;accent-color:var(--link);vertical-align:-4px;margin:0 6px 0 0}
.steps{list-style:none;padding:0}.steps h3{margin-top:0}.grouphead{display:flex;flex-wrap:wrap;gap:6px 12px;align-items:center;margin-top:18px}.grouphead h2{margin:0;flex:1}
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
.msg{color:var(--rose)}form .msg.wrong{display:block;font-size:13px;line-height:1.3;margin-top:3px;font-weight:600}form .notice.msg{color:var(--text)}
:is(input,select,textarea)[aria-invalid=true]{border:2px solid var(--rose)}
.lead{color:var(--soft)}
.notice{margin:0 0 14px;padding:9px 14px;border-radius:3px;border:1px solid var(--rule);background:var(--raise);max-width:none}
.notice.bad{background:var(--red);border-color:var(--red)}
.notice.ok{border-color:var(--green);background:var(--ok)}
.notice.warn{border-color:var(--gold)}
.panel,.card{background:rgb(var(--shade)/.86);border:1px solid var(--rule);border-radius:4px;padding:12px 16px;margin:0 0 14px}
.panel h2,.card h2{margin-top:0}
.areas{margin:26px 0 10px}.areas>h2{margin-top:0}.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(290px,100%),1fr));gap:12px;margin-top:12px}
.cards .card{display:flex;flex-direction:column;margin:0}.cards .card>p,.cards .card>dl{margin:0 0 6px}.cards .card>.row{margin-top:auto;padding-top:8px}.cards .card h3{display:flex;gap:8px;align-items:center;margin:0 0 6px}
.save{position:sticky;bottom:0;display:flex;gap:10px;flex-wrap:wrap;margin-top:20px;padding:10px 0;background:linear-gradient(transparent,var(--ground) 30%)}
.row{display:flex;gap:10px;flex-wrap:wrap;align-items:center}
.cols{display:grid;grid-template-columns:repeat(auto-fit,minmax(270px,1fr));gap:4px 22px}
.cols h3{margin-top:8px}
ol{margin:6px 0;padding-left:22px}li{margin:2px 0}
.tw{overflow-x:auto;margin:6px 0 12px;background:rgb(var(--shade)/.86);border:1px solid var(--rule);border-radius:4px}
table{border-collapse:collapse;width:100%}
th,td{padding:5px 11px;text-align:left;vertical-align:top;border-top:1px solid var(--line)}
tr:first-child>th{border-top:0;word-break:keep-all;color:var(--soft);font-weight:600;border-bottom:1px solid var(--rule)}
tr>th[colspan]{color:var(--text);font:500 18px "EB Garamond","LXGW WenKai","LXGW WenKai T","Kaiti SC","KaiTi",Georgia,serif}
td.num,th.num{text-align:right;white-space:nowrap}
.total td{border-top:1px solid var(--text);border-bottom:3px double var(--text);font-weight:600}
dl{display:grid;grid-template-columns:max-content minmax(0,1fr);gap:3px 16px;margin:6px 0}
dt{color:var(--soft)}dd{margin:0;overflow-wrap:anywhere}
dl dl{margin:0}
@media (max-width:760px){dl{grid-template-columns:fit-content(45%) minmax(0,1fr)}.proof dd:has(dl){grid-column:1/-1}.proof dd:has(dl)>ul{margin:0;padding-left:18px}}
details{margin:8px 0}
summary{cursor:pointer;color:var(--link);padding:4px 0}
.pill{display:inline-flex;gap:8px;align-items:center;min-height:36px;padding:6px 15px;border:1px solid var(--gold);border-radius:4px;background:var(--raise);font-weight:600}
.tally{display:flex;flex-wrap:wrap;gap:4px 22px;margin:8px 0 12px}.tally b{font-size:18px;margin-right:4px}.tally>div{display:flex;gap:6px;align-items:baseline;white-space:nowrap}
.state{display:inline-block;padding:0 8px;border:1px solid var(--rule);border-radius:10px;font-size:13px;line-height:20px;white-space:nowrap}.state.waiting{border-color:var(--gold);color:var(--gold)}.state.accepted{border-color:var(--green);color:var(--green)}.state.rejected{border-color:var(--rose);color:var(--rose)}
td.acts{min-width:250px}.choice textarea{min-height:36px;height:36px;padding:5px 10px;margin-bottom:6px}.choice .row{gap:6px}ul.findings{margin:6px 0 0;padding-left:18px}.group.none{display:flex;gap:12px;margin:8px 0;color:var(--soft)}.mark{width:34px;height:34px;border-radius:7px;flex:none}body.plain .brand{padding:0;margin:0 0 14px}.ai form{margin:8px 0}details.co li.add a{display:flex;gap:8px;align-items:center;border-top:1px solid var(--rule);color:var(--link)}td.acts form{margin:0}td.acts details{margin:2px 0}td.acts button{min-height:32px;padding:4px 11px;font-size:14px}
.hint.grey{margin:0 26px 14px}.todo{border-left:3px solid var(--gold)}.wait{color:var(--soft)}.check h2{display:flex;gap:9px}
textarea{width:100%;min-height:72px;padding:6px 10px;border:1px solid var(--edge);border-radius:3px;background:var(--deep);color:var(--text);font:inherit}
.group>summary span{margin-left:12px;color:var(--soft)}
.review{display:grid;grid-template-columns:minmax(320px,5fr) minmax(0,7fr);gap:16px;align-items:start}
.review>*{min-width:0}.document{position:sticky;top:10px}
.document iframe{width:100%;height:calc(100vh - 70px);border:1px solid var(--rule);background:#fff}
.review form{margin:0;display:flex;flex-wrap:wrap;gap:4px 8px;align-items:center}
.review td form label{flex:1 1 100%}
.review form.decide{display:block;margin:0 0 12px}.review form.decide .row{margin-top:10px}kbd{margin-left:4px;padding:0 5px;border:1px solid currentColor;border-radius:3px;font:inherit;font-size:12px;opacity:.8}.field .msg.note{color:var(--soft);font-weight:400}tr[aria-current]{background:var(--raise)}input:user-invalid{border-color:var(--rose)}
td select{min-width:8.5em}
.review td button{min-height:30px;padding:3px 10px;font-size:14px}
.statement h3{margin:18px 0 4px}details.cut{margin:0}details.cut>summary{padding:0;color:inherit;list-style:none}details.cut>summary::-webkit-details-marker{display:none}tr.bad{background:var(--raise)}.answer{position:sticky;bottom:0;z-index:2;background:var(--ground)}.answer h2{margin:0}table.correct input[type=text]{width:100%}.correct>.row{margin-top:12px}.review form.correct{display:block}
@media (min-width:1200px){table.lines{table-layout:fixed}table.lines td,table.lines th{padding:4px 8px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}table.lines details.cut:not([open])>summary{overflow:hidden;text-overflow:ellipsis}table.lines details[open]>summary{white-space:normal}table.lines th:nth-child(1){width:36px}table.lines tr>:first-child{text-overflow:clip}table.lines th:nth-child(2){width:120px}table.lines th:nth-child(4),table.lines th:nth-child(5){width:106px}table.lines th:nth-child(6){width:164px}table.lines th:nth-child(7){width:12%}table.lines th:nth-child(8){width:176px}}.filter select{width:auto}
.body>p,.card p,.panel p,.lead{max-width:72ch}.decision{display:flex;flex-direction:column}.decision .say{display:contents;font-size:inherit;line-height:inherit}.decision .proof{order:1;min-width:0}.decision .act{order:2;display:flex;flex-wrap:wrap;gap:10px 14px;align-items:flex-end;margin-top:12px}.decision .act form{margin:0}.decision .proof>h3:first-child{margin-top:0}
@media (min-width:1100px){.decision{display:grid;grid-template-columns:minmax(300px,4fr) minmax(0,7fr);gap:28px;align-items:start}.decision .say{display:block;margin:0;position:sticky;top:12px;max-height:calc(100vh - 24px);overflow:auto}.decision .proof{border-left:1px solid var(--rule);padding-left:28px}.decision .proof dl{grid-template-columns:minmax(120px,max-content) minmax(0,1fr)}.decision input[type=text],.decision input:not([type]){width:100%}}
.region{display:block;margin:0 0 4px}.region+br{display:none}
.rose{color:var(--rose)}
.parts{display:flex;gap:4px 24px;margin:-4px 0 16px;overflow-x:auto;scrollbar-width:none;border-bottom:1px solid var(--rule);max-width:none}.parts a{flex:none;padding:8px 1px 7px;border-bottom:3px solid transparent;color:var(--soft);text-decoration:none}.parts a:hover{color:var(--text);border-bottom-color:var(--rule)}.parts a[aria-current]{border-bottom-color:var(--gold);color:var(--text);font-weight:600}.parts.small{gap:4px 18px;margin:10px 0 0;border:0}
ul.records{list-style:none;margin:10px 0 14px;padding:0;border:1px solid var(--rule);border-radius:4px;background:rgb(var(--shade)/.86)}.records li{margin:0}.records li+li{border-top:1px solid var(--line)}.records a{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:1px 14px;padding:9px 14px;border-left:3px solid transparent;color:var(--text);text-decoration:none}.records a:hover{background:var(--raise)}.records a[aria-current]{border-left-color:var(--gold);background:var(--raise)}.records b{font-weight:600;overflow-wrap:anywhere}.records small{grid-column:1/-1;overflow-wrap:anywhere}.records .sum{justify-self:end;color:var(--soft);text-align:right;white-space:nowrap}.records small .state{margin-left:8px}.nb{white-space:nowrap}
.look-for{display:flex;gap:8px;margin:12px 0 0}.look-for input{min-width:0}.look-for button{flex:none;white-space:nowrap}fieldset{min-width:0;margin:0;padding:0;border:0}legend{padding:0}.part{margin:0 0 18px}.part h3{margin:0 0 8px}details.part{margin:0 0 10px;border-top:1px solid var(--line)}details.part>summary{padding:9px 0}details.part>summary h3{display:inline;margin:0;color:inherit}details.part>.fields{padding:4px 0 14px}.fields>.wide,.fields>.triple,.fields>.pairs{grid-column:1/-1}.triple,.pairs{display:grid;gap:9px 16px;align-items:start}.triple{grid-template-columns:repeat(3,minmax(0,1fr))}.pairs{grid-template-columns:repeat(2,minmax(0,205px))}
.field label.tick,label.tick{display:flex;gap:4px;align-items:center;min-height:32px;margin:0;font-weight:400}.record .field :is(input,select,textarea){font-size:16px}input[type=color]{width:72px;height:38px;padding:3px;border:1px solid var(--edge);border-radius:3px;background:var(--deep);cursor:pointer}.field.bad textarea{border:2px solid var(--rose)}.field input[type=file]{width:100%;min-height:36px;font:inherit}
.picks{grid-column:1/-1;display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px}.field label.pick,.pick{position:relative;display:grid;justify-items:center;align-content:start;gap:4px;margin:0;padding:14px 12px 12px;border:1px solid var(--rule);border-radius:4px;background:var(--deep);text-align:center;cursor:pointer}.pick:hover{border-color:var(--link)}.pick:has(:checked){border-color:var(--gold);box-shadow:inset 0 0 0 1px var(--gold)}.pick input{position:absolute;top:10px;left:10px;width:18px;height:18px;margin:0;accent-color:var(--gold)}.pick small{white-space:normal}.sheet{width:84px;height:auto;margin-bottom:4px;box-shadow:0 2px 10px rgb(var(--shade)/.8)}.logo .paper{margin:6px 0 10px;padding:14px;border-radius:3px;background:#fff}.logo img{display:block;max-width:100%;max-height:120px;width:auto;height:auto;margin:0 auto}
:not(.row,.fields,.look-for,.save,.question,.review form)>:is(.fields,.shares,.sums,.hint,.tw,.field)+:is(.row:not(.save),button:not(.vh)),.row:not(.save)+:is(.notice,.panel,.card){margin-top:12px}:is(.hint,.fields)+.part{margin-top:16px}
[hidden]{display:none!important}
.sale{display:grid;gap:18px 28px;align-items:start}.sale>*{min-width:0}.write{container-type:inline-size}.frame{position:relative;overflow:hidden;border:1px solid var(--rule);background:var(--deep)}.frame>.hint{margin:0;padding:14px 16px}.frame iframe{display:block;width:816px;height:1056px;border:0;background:#fff;transform-origin:0 0}.frame iframe.next{position:absolute;inset:0 auto auto 0;visibility:hidden}
.line{margin:0 0 12px;padding:8px 14px 2px;border:1px solid var(--rule);border-radius:4px;background:rgb(var(--shade)/.86)}.line-top{display:flex;gap:10px;align-items:center;justify-content:space-between}.line-top b{min-width:0;overflow-wrap:anywhere}.tools{display:flex;flex:none;gap:4px;margin-left:auto}.tool{justify-content:center;min-width:34px;min-height:32px;padding:2px 7px}.figures{display:grid;grid-template-columns:minmax(0,2fr) minmax(0,2fr) minmax(0,3fr) minmax(0,5fr) minmax(0,3fr);gap:9px 12px;align-items:start;margin-top:8px}.figures input{text-align:right;font-variant-numeric:tabular-nums}.figures input[name$=".unit"]{text-align:left}.ticks{order:1;grid-column:1/-1;display:flex;flex-wrap:wrap;gap:0 18px;align-items:center}.field.amount{text-align:right}.amount b{display:block;margin-bottom:3px}.amount output{display:block;padding:7px 0;overflow-wrap:anywhere;font-weight:600;font-variant-numeric:tabular-nums}
@container (max-width:520px){.figures{grid-template-columns:minmax(0,2fr) minmax(0,2fr) minmax(0,3fr)}.figures .field:nth-child(4){grid-column:span 2}}
.nowrap{flex-wrap:nowrap}.nowrap select{flex:1;min-width:0}.fields:has(>.sums){grid-template-columns:repeat(auto-fit,minmax(min(250px,100%),1fr))}.pair{display:grid;grid-template-columns:minmax(0,3fr) minmax(0,2fr);gap:12px;align-items:start}dl.sums{grid-template-columns:minmax(0,1fr) max-content;gap:4px 0;margin:0;font-variant-numeric:tabular-nums}.sums dt{text-wrap:balance}.sums dd{padding-left:18px;text-align:right}.sums .total{margin-top:3px;padding-top:6px;border-top:1px solid var(--text);color:var(--text);font-size:19px;font-weight:600}.sums .soft{color:var(--soft);font-size:13px}
.start h3{margin-top:2px}.start button{width:100%;justify-content:center;min-height:42px}.facts-of{gap:4px 20px;margin:12px 0}.related{margin:14px 0}.tally.money{display:grid;grid-template-rows:auto auto;grid-auto-flow:column;justify-content:start;gap:0 34px}.tally.money b{font-variant-numeric:tabular-nums}
.papers .heads{display:none}:is(.papers,.marks) .what{grid-column:1;display:flex;flex-wrap:wrap;gap:0 14px;white-space:normal}:is(.papers,.marks) .how{justify-self:end}.papers .what>:empty{display:none}.how .state{margin-block:2px}.papers .sum{color:var(--text);font-variant-numeric:tabular-nums}
@media (min-width:1100px){.sale{grid-template-columns:minmax(0,7fr) minmax(0,6fr)}.beside{position:sticky;top:12px;max-height:calc(100vh - 24px);overflow:auto;scrollbar-width:thin}.record>.facts-of{grid-template-columns:max-content minmax(0,1fr) max-content minmax(0,1fr)}
.papers.wide .heads,.papers.wide .records a{display:grid;grid-template-columns:minmax(130px,2fr) minmax(0,5fr) minmax(104px,2fr) minmax(104px,2fr) minmax(130px,2fr) minmax(130px,2fr);gap:0 14px;align-items:center}.papers.wide .heads{margin:14px 0 -6px;padding:0 15px 0 18px;max-width:none;color:var(--soft);font-weight:600}.papers.wide .heads span:last-child{text-align:right}.papers.wide .what{display:contents}.papers.wide .what>:empty{display:block}.papers.wide .what>*{color:var(--text);font-size:15px;overflow-wrap:anywhere}.papers.wide .no{order:1}.papers.wide b{order:2}.papers.wide .day{order:3}.papers.wide .end{order:4}.papers.wide .how{order:5;justify-self:start}.papers.wide .sum{order:6;text-align:right}.papers.wide .lab{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
.papers.accounts.wide .heads,.papers.accounts.wide .records a{grid-template-columns:minmax(0,5fr) 92px 84px minmax(150px,3fr) 150px}.papers.accounts.wide .how small{white-space:normal}}
.papers.accounts .d1 b{padding-left:18px}.papers.accounts .d2 b{padding-left:36px}.papers.accounts .d3 b{padding-left:54px}.papers.accounts .d4 b{padding-left:72px}
@media (max-width:480px){.facts-of{grid-template-columns:fit-content(34%) minmax(0,1fr);gap:4px 12px}}
@media (max-width:760px){.tool{min-width:44px}.tally.money{grid-template-columns:minmax(0,1fr) auto;grid-template-rows:none;grid-auto-flow:row;gap:4px 18px;justify-content:stretch}.tally.money dd{text-align:right}}
ul.log{list-style:none;margin:4px 0 0;padding:0}.log>li{padding:7px 0;border-top:1px solid var(--line);overflow-wrap:anywhere}.record h2{margin-top:4px}.record .acts{margin:4px 0 14px}.record .acts form{margin:0}.columns .field label{overflow-wrap:anywhere}
@media (min-width:1100px){.split{display:grid;grid-template-columns:minmax(250px,4fr) minmax(0,8fr);gap:26px;align-items:start}.split>.list{position:sticky;top:12px;max-height:calc(100vh - 24px);overflow:auto;scrollbar-width:thin}.split>.list .parts.small{flex-wrap:wrap;overflow:visible}.split .back{display:none}.look{display:grid;grid-template-columns:minmax(0,8fr) minmax(250px,3fr);gap:26px;align-items:start}}
@media (max-width:1099px){.split>.list{display:none}}
h4{margin:14px 0 6px;font-size:16px}ul.plain{list-style:none;margin:0;padding:0}.live [data-count]{display:none}.settle{display:grid;gap:4px 28px;align-items:start}.settle>*{min-width:0}.settle .panel{margin:0 0 12px}
.shares,.wait-lines{list-style:none;margin:8px 0 10px;padding:0}.share{display:grid;grid-template-columns:minmax(0,1fr) max-content minmax(96px,136px);gap:4px 18px;align-items:center;margin:0;padding:9px 0;border-top:1px solid var(--line)}.share:last-child{border-bottom:1px solid var(--line)}.share label{margin:0;font-weight:400;overflow-wrap:anywhere}.share small{color:var(--soft)}.share label small{display:block}:lang(zh) .share label small{margin-left:0}.share .open{text-align:right;font-variant-numeric:tabular-nums}.share input{width:100%;text-align:right;font-size:16px;font-variant-numeric:tabular-nums}.share.bad input{border:2px solid var(--rose)}.share .msg{grid-column:1/-1}
.question{padding:10px 16px 12px;border:1px solid var(--rule);border-radius:4px;background:rgb(var(--shade)/.86)}.question legend{float:left;width:100%}.question legend+*{clear:both}.question .hint{margin:-4px 0 8px 22px}.ask-one{display:grid;grid-template-columns:minmax(0,1fr) auto auto;gap:4px 20px;align-items:center;padding:8px 0;border-top:1px solid var(--line)}.ask-one p{margin:0}
.same form{margin:0}.same .row+.row{margin-top:8px}:is(li,dd,td,p:not(.row,.parts))>a:not(.button)+a:not(.button){margin-left:10px}.wait-line{margin:0 0 10px;padding:12px 16px;border:1px solid var(--rule);border-radius:4px;background:rgb(var(--shade)/.86)}.wait-line form{margin:0}.wait-line .hint{margin:2px 0 8px}.wait-line .row+.row{margin-top:12px}.wait-line .sum{white-space:nowrap;font-variant-numeric:tabular-nums}.statement-of{align-items:end}.statement-of+*{margin-top:12px}.statement-of~table{margin-top:16px}.statement-sums{max-width:420px;margin:0 0 14px auto}.offers{margin:12px 0}.offers label.tick{align-items:flex-start;padding:4px 0}
.week h3{display:flex;flex-wrap:wrap;gap:4px 14px;justify-content:space-between;align-items:baseline;margin:18px 0 4px}.week:first-child h3{margin-top:4px}.week h3 small{font-variant-numeric:tabular-nums}.line .asset{margin:2px 0 12px}.asset .hint{margin:2px 0 8px}.asset .field .hint{margin:4px 0 0}.line details.wide{margin:0 0 10px}.line details.wide>.fields{padding:4px 0 0}#lines-left{margin:0 0 10px}.marks li{display:grid;grid-template-columns:auto minmax(0,1fr);gap:0 4px;align-items:center;padding-left:12px}.marks li>div{min-width:0}.marks li p{margin:0 0 8px;padding:0 18px}.files-of{max-height:240px;overflow:auto;padding:2px 0}.filter-of{margin:0 0 12px}.filter-of .look-for{margin-bottom:6px}.filter-of select{width:100%}.says{overflow-wrap:anywhere}.bill-lines td{overflow-wrap:break-word}.bill-lines td:first-child{min-width:8.5em}.bill-lines td.num{overflow-wrap:normal}
.reports-of{margin-bottom:22px}.reports-of .card.open{position:relative}.reports-of .open:hover{border-color:var(--link)}.reports-of .open h3 a{text-decoration:none}.reports-of .open h3 a::after{content:"";position:absolute;inset:0}.reports-of .open h3 a:focus-visible{outline:0}.reports-of .open:has(a:focus-visible){outline:2px solid var(--text);outline-offset:2px}
.report-ask{margin:0 0 18px;padding:12px 16px 16px;border:1px solid var(--rule);border-radius:4px;background:rgb(var(--shade)/.86)}.field.go{align-self:end}.field.go button{width:100%;justify-content:center;min-height:38px}.accounts-of{margin:0}.accounts-of .cols{max-height:340px;overflow:auto;padding:2px}.accounts-of h4{margin:8px 0 2px}.accounts-of .tick{overflow-wrap:anywhere}
.report-head{margin:0 0 16px}.report-head .lead{margin:0 0 8px}.agreed ul{list-style:none;margin:4px 0 8px;padding:0}.agreed li{padding:5px 0;border-top:1px solid var(--line)}.agreed b,.notice b{font-variant-numeric:tabular-nums}.notice.bad p{margin:2px 0}.kept-as{margin:12px 0 20px}.kept-as form{margin:0}.kept-as .notice{margin:10px 0 0}
.hand+details{margin-top:14px}.report tr>th{vertical-align:bottom;word-break:normal;text-wrap:balance}.report th.num:not(.nb){white-space:normal}.report td{overflow-wrap:break-word}.report :is(td,th):not(.num,[colspan]){min-width:5.5em}.report :is(td,th):not(.num,[colspan]):first-child{min-width:8.5em}.report:has(th.code:first-child) :is(td,th):first-child{min-width:3.6em}.report td.num{overflow-wrap:normal;font-variant-numeric:tabular-nums}.report td.num a{color:inherit;text-decoration-color:var(--edge)}.report td.num a:hover{color:var(--link);text-decoration-color:currentColor}.report .rh td{padding-top:14px;border-top:0;font-weight:600}.report .rs td{border-top:1px solid var(--rule);font-weight:600}.report .rt td{border-top:1px solid var(--text);border-bottom:3px double var(--text);font-weight:600}
@media (min-width:600px){.report-ask .field:has(select[name=span]){grid-column:span 2}}
.chart{margin:8px 0 18px;padding:14px 16px 10px;border:1px solid var(--rule);border-radius:4px;background:var(--ground)}.chart figcaption{display:flex;flex-wrap:wrap;gap:4px 24px;justify-content:space-between;align-items:baseline;margin:0 0 10px}.legend{list-style:none;display:flex;flex-wrap:wrap;gap:2px 20px;margin:0;padding:0;font-size:15px}.legend svg{margin-right:8px;vertical-align:-1px}
.plot{display:flex}.axis{flex:none}.draw{flex:1;min-width:0;overflow:visible}.chart text{fill:var(--soft);font-size:13px;font-variant-numeric:tabular-nums}.axis text{text-anchor:end}.draw text{text-anchor:middle}.chart line{stroke-width:2;stroke-linecap:round}.chart circle{stroke:var(--ground);stroke-width:2}.chart .grid{stroke:var(--line);stroke-width:1}.chart .zero{stroke:var(--edge);stroke-width:1}
${[1, 2, 3].map((n) => `.chart .c${n}{fill:var(--c${n})}.chart line.c${n}{stroke:var(--c${n})}`).join('')}.chart .c4{fill:var(--edge)}.chart rect.cut{fill:var(--ground);opacity:.5}.chart path.cut{fill:none;stroke:var(--ground);stroke-width:2;opacity:.5}.hit{fill:transparent}.hit:hover{fill:var(--line);opacity:.35}.defs{position:absolute}
.bars{list-style:none;margin:0;padding:0}.bars li{display:grid;grid-template-columns:minmax(0,3fr) minmax(0,6fr) 132px;gap:2px 16px;align-items:center;padding:7px 0;border-top:1px solid var(--line)}.bars .who{overflow-wrap:anywhere}.bars .sum{text-align:right;font-variant-numeric:tabular-nums}.bars .sum small{display:block;color:var(--soft)}.bars svg{display:block}
.part-list{list-style:none;margin:0;padding:0}.part-list a{display:block;padding:10px 14px;border:1px solid transparent;border-top-color:var(--line);color:var(--text);text-decoration:none}.part-list a:hover{border-color:var(--link)}.part-list a[aria-current]{border-color:var(--gold);border-radius:4px;background:rgb(var(--shade)/.86)}.part-list b{display:block}.part-list small{color:var(--soft)}.lead-figure{display:flex;flex-wrap:wrap;gap:2px 14px;align-items:baseline;margin:6px 0 12px}.lead-figure b{font-size:28px;font-variant-numeric:tabular-nums}
.comment ul{margin:6px 0 12px;padding-left:20px}.comment li{margin:0 0 6px;overflow-wrap:anywhere}.comment li small{display:block;color:var(--rose)}
@media (min-width:1100px){.parted .report :is(td,th){padding:5px 8px}.parted .report :is(td,th):not(.num,[colspan]){min-width:5em}}
@media (min-width:1100px) and (max-width:1399px){.split.parted{display:block}.split.parted>.list{display:none}}
@media (min-width:1400px){.split.parted{grid-template-columns:230px minmax(0,1fr)}.report-ask .field:has(select[name=of]){display:none}}
@media (max-width:760px){.accounts-of .cols{max-height:none}.check+.state{grid-area:2/1;justify-self:start}table.match:has(td.acts) tr:not(:has(th)){display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:4px 10px}table.match td:nth-child(2){grid-column:2/-1}table.match td:nth-child(3){grid-column:2}table.match:has(td.acts) td.num{text-align:right}table.match td.acts{grid-column:1/-1}.bars li{grid-template-columns:minmax(0,1fr) auto}.bars svg{grid-row:2;grid-column:1/-1}.chart{padding:12px 12px 8px}}
@media (max-width:480px){.draw .wide{display:none}}
.way{list-style:none;display:flex;flex-wrap:wrap;gap:2px 26px;margin:12px 0 16px;padding:0}.way :is(a,.at){display:flex;align-items:center;gap:9px;min-height:44px}.way b{display:grid;place-items:center;flex:none;width:28px;height:28px;border:1px solid var(--rule);border-radius:50%;font-size:15px;font-variant-numeric:tabular-nums}.way .done b{border-color:var(--green);color:var(--green)}.way .done b .i{width:15px;height:15px;margin:0}ul.files li:has(>.check){display:grid;grid-template-columns:minmax(0,1fr) auto}.check{display:contents}.check>*{grid-column:1/-1;min-width:0}.check>b{grid-column:1}.check+.state{grid-area:1/2}.check p{margin:2px 0}.check ul.files{margin:4px 0}.check .tw{margin:6px 0}
.set-to .share{grid-template-columns:minmax(0,1fr) max-content minmax(220px,38%)}.share select{width:100%;min-width:0;font-size:16px}.share.bad select{border:2px solid var(--rose)}
@media (min-width:1100px){.settle{grid-template-columns:minmax(0,8fr) minmax(0,5fr)}}
@media (max-width:760px){.share{grid-template-columns:minmax(0,1fr) minmax(120px,44%)}.share input{grid-column:2;min-height:44px}.set-to .share{grid-template-columns:minmax(0,1fr) max-content}.set-to .share select{grid-column:1/-1;min-height:44px}.ask-one{grid-template-columns:auto auto 1fr}.ask-one p{grid-column:1/-1}.ask-one label.tick,.question label.tick,.offers label.tick{min-height:44px}.statement-sums{max-width:none}}
@media (max-width:760px){.save{bottom:61px;z-index:2}.save button{flex:1;justify-content:center}.triple{grid-template-columns:1fr}.triple .field:nth-child(3n){margin-bottom:12px}.pairs{grid-template-columns:repeat(2,minmax(0,1fr))}.records a{padding:12px 14px}.parts a{padding:12px 1px 11px}.picks{grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}.pick small{display:none}.sheet{width:64px}}
${more}
@media (max-width:1100px){.desk{grid-template-columns:minmax(0,1fr)}.facts{grid-template-columns:repeat(auto-fit,minmax(290px,1fr));padding:10px 32px 30px}.review{grid-template-columns:1fr}.document{position:static}.document iframe{height:60vh}}
@media (max-width:760px){body{padding-bottom:62px}.shell{display:block}.side{position:sticky;top:0;z-index:5;display:block;border-right:0;border-bottom:1px solid var(--rule);padding:0}.side .in{position:static}
.top{flex-direction:row;align-items:center;min-height:54px}.top .brand{flex:1;min-width:0;overflow:hidden;white-space:nowrap;padding:0 14px;font-size:20px}.langs{padding:0}.langs>.i{display:none}.langs button{min-height:44px;padding:8px 7px;font-size:14px}
.burger{position:static;flex:none;width:auto;height:auto;clip-path:none;display:grid;place-items:center;min-width:48px;min-height:48px;cursor:pointer}.vh:focus-visible+.burger{outline:2px solid var(--text)}
.co{padding:0 14px 8px}.find{display:none;margin:0 14px 8px}.in:has(#find-open:checked) .find{display:block}.find input[data-find]{min-height:46px}.find .i{top:14px}.grp summary{min-height:46px;padding:0 18px;font-size:14px}.side nav{display:none;max-height:calc(100dvh - 116px);overflow:auto;padding-bottom:10px}.in:has(#menu:checked) nav{display:block}.side a.nav,.side button.nav,.side summary.nav,.side span.nav{min-height:46px}.foot{padding:12px 14px 16px}
.tabs{position:fixed;z-index:6;inset:auto 0 0;display:grid;grid-auto-flow:column;grid-auto-columns:minmax(0,1fr);background:var(--deep);border-top:1px solid var(--rule)}
.tabs a{position:relative;display:grid;justify-items:center;gap:1px;min-height:61px;padding:7px 2px 8px;border-top:3px solid transparent;color:var(--soft);font-size:13px;text-decoration:none}.tabs a[aria-current]{border-top-color:var(--gold);color:var(--text);font-weight:600}.tabs .n{position:absolute;top:4px;left:54%;margin:0;min-width:18px;font-size:12px;line-height:17px;padding:0 5px}
.hero{padding:14px;min-height:120px}.hero.big{padding:22px 16px 0}.hero .sub{font-size:16px}.body{padding:14px 14px 50px}h1{font-size:30px}
.wins{gap:6px}.win{flex:1;min-width:0;width:auto;font-size:14px}.win .glass{height:78px;margin:0 6px;border-radius:40px 40px 0 0}.win .glass .i{width:36px;height:36px;padding:7px}
.flow{padding:20px 16px 0}.turn{grid-template-columns:20px minmax(0,1fr);gap:12px}.turn>.mark{width:20px;height:28px;border-radius:10px 10px 2px 2px}.say{font-size:21px}.home-page .body>.notice{margin:14px 16px 0}
.full .turn:first-child{display:block}.full .turn:first-child>.mark{float:left;margin-right:12px}
.ask{bottom:61px;margin:auto -16px 0;padding:18px 16px 10px}.chips{margin-inline:-16px;padding-inline:16px}.facts,.desk.full .facts{padding:16px 16px 30px}
button,.button,.years summary,.years li a,input[type=text],input[type=date],select{min-height:44px}.review td{display:block;padding:4px 10px;border:0}.review tr{display:block;border-top:1px solid var(--line);padding:6px 0}.review tr:has(>th:not([colspan])){display:none}.review tr>th[colspan]{display:block;border:0}}
@media (max-width:440px){.top .brand{gap:6px;padding:0 4px 0 10px;font-size:17px}.top .brand .mark{width:28px;height:28px}.top .langs{gap:0}.top .langs button{padding:8px 4px;font-size:13px}.burger{min-width:44px}}
@media (max-width:760px){table.wide{min-width:680px}table:has(td.acts) tr:has(th){display:none}table:has(td.acts) tr{display:flex;flex-wrap:wrap;gap:4px 14px;padding:10px 12px;border-bottom:1px solid var(--rule)}table:has(td.acts) td{border:0;padding:0;text-align:left}table:has(td.acts) td.acts{flex:1 0 100%;min-width:0}}
.working{position:fixed;z-index:20;inset:0 0 auto;display:flex;justify-content:center;gap:12px;align-items:center;padding:8px;background:var(--deep);border-bottom:2px solid var(--gold)}.working[hidden]{display:none}.working .button{display:none}body.late .working .button{display:inline-flex}body.busy{cursor:progress}[aria-busy]{opacity:.6}
@media (prefers-reduced-motion:reduce){html{scroll-behavior:auto}.mark{animation:none}@view-transition{navigation:none}}
@media print{.side,.tabs,.ask,.save,.parts,.yearbar,.report-ask,.kept-as,.back-of,button,.button{display:none}.shell{display:block}body,main{background:#fff;color:#000}.chart{background:#fff}.chart text{fill:#000}.chart .grid{stroke:#bbb}}
`;

const SHEETS = Object.fromEntries(Object.entries(LOOKS).map(([k, t]) => [k, sheet(`:root{color-scheme:dark;--shade:${t.shade};${Object.entries(t.colours)
  .map(([n, v]) => `--${n}:${v}`).join(';')}}`, t.more)]));
const sheetPath = (look) => `/app/assets/look${look === '1' ? '' : `-${look}`}.css`;

const bytes = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
export const LOOK_ASSET = new RegExp('^/app/assets/(?:look(?:-([23]))?\\.css|engraving(-2)?\\.svg|(garamond-500|sans-400|sans-600|kai-400|kai-500|kait-400|kait-500)\\.woff2|'
  + '(temple|tabernacle|sermon|plains|cumorah|town|street|lake|harvest|bridge)\\.webp)$');
export function lookAsset(path) {
  const m = path.match(LOOK_ASSET);
  if (!m) return null;
  const [, look, warm, font, picture] = m;
  const [body, type] = font ? [bytes(FONTS[font] ?? KAI[font]), 'font/woff2'] : picture ? [bytes(PICTURES[picture] ?? TOWN[picture]), 'image/webp']
    : path.endsWith('.svg') ? [engraving(warm ? '#d9ab55' : undefined), 'image/svg+xml'] : [SHEETS[look ?? '1'], 'text/css; charset=utf-8'];
  return new Response(body, { status: 200, headers: { 'content-type': type, 'x-content-type-options': 'nosniff',
    'cache-control': font || picture ? 'public, max-age=604800' : 'no-cache' } });
}

// ----------------------------------------------------------------------------------------------------- page frame
// The menu: the areas in groups. [view, name, page and query where they are not the view, picture, 'cpa': a page a client reads in outline only]
const GROUPS = [
  ['Start', [['home', 'Home'], ['decisions', 'Decisions'], ['confirm', 'Confirmation']]],
  ['Documents', [['inbox', 'Inbox'], ['wave', 'Import the year', 'import', 'wave', 'cpa'], ['processed', 'Processed', '', 'file']]],
  ['Money', [['banking', 'Banking'], ['invoices:INCOME', 'Sales and payments', 'sales', 'sales'], ['invoices:EXPENSE', 'Purchases', 'invoices?side=EXPENSE', 'purchases'], ['bookkeeping', 'Bookkeeping', '', 'workpapers']]],
  ['People and costs', [['payroll', 'Payroll'], ['costs', 'Office and vehicle']]],
  ['Tax', [['cra', 'CRA'], ['gst', 'GST/HST'], ['slips', 'Tax slips received'], ['cpa', 'CPA area']]],
  ['Results', [['reports', 'Company reports'], ['ledger', 'Ledger and comparison'], ['dividends', 'Dividends']]],
  ['Company', [['settings', 'Settings'], ['registers', 'Registers'], ['calendar', 'Calendar'], ['people', 'People'], ['messages', 'Messages'], ['tasks', 'AI tasks', '', 'tasks', 'cpa'], ['reset', 'Reset, archive or delete', '', 'reset', 'cpa']]],
];
export const menuLabels = () => GROUPS.flatMap(([name, xs]) => [name, ...xs.map((x) => x[1])]);
const MENU = GROUPS.flatMap((x) => x[1]);
const TABS = ['inbox', 'confirm', 'decisions'];
const PATH = { wave: 'import' };  // a page whose address has another name
const ACCOUNT = ['home', 'status', 'clients', 'device', 'admin', 'reset', 'overview', 'aiuse', undefined];  // no page of a single company

// the picture behind the title of each page
const PICTURE_OF = { settings: 'tabernacle', clients: 'tabernacle', inbox: 'plains', processed: 'plains', ledger: 'cumorah', bookkeeping: 'cumorah', confirm: 'sermon', decisions: 'sermon', cpa: 'cumorah' };

const head = (title, look, lang) => `<!doctype html><html lang="${LANGS[lang][1]}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">`
  + `<title>${e(title)}</title><link rel="stylesheet" href="${sheetPath(look)}"><link rel="manifest" href="/app/manifest.webmanifest"><link rel="icon" href="/app/assets/icon-192.png">`
  + '<link rel="apple-touch-icon" href="/app/assets/apple-touch-icon.png"><meta name="theme-color" content="#062c44"></head>';
// R-279: a day, a month or the number of a document is one word in a list and never breaks at its hyphen. The class is set here, once for every page
const ONE_WORD = /<(td|th|span|small|b|strong|a)((?: [a-z-]+(?:="[^"]*")?)*)>(?=(?:[A-Za-z0-9]{1,8}(?:-[A-Za-z0-9]{1,8}){1,3}|[0-9]{4}-[0-9]{2}-[0-9]{2} to [0-9]{4}-[0-9]{2}-[0-9]{2})<)(?=[^<]*[0-9])/g;
const whole = (html) => html.replace(ONE_WORD, (all, tag, attrs) => (attrs.includes(' class="') ? `<${tag}${attrs.replace(' class="', ' class="nb ')}>` : `<${tag} class="nb"${attrs}>`));
const wrap = (body) => whole(body).replace(/<table/g, '<div class="tw"><table').replace(/<\/table>/g, '</table></div>');

// The three language buttons (OD-072, OD-110), each in its own language, on every page, signed in or not
const langsMenu = (ctx, lang) => (!ctx.here ? '' : `<form method="post" class="langs" action="/app/language?back=${e(encodeURIComponent(ctx.here))}" aria-label="Language">${icon('lang')}`
  + `${Object.entries(LANGS).map(([k, [name, code]]) => `<button name="lang" value="${k}" lang="${code}" aria-pressed="${k === lang}" translate="no">${name}</button>`).join('')}</form>`);

// The button that changes the look (OD-083): it opens the three names; a press comes back to the same page
const looksMenu = (ctx, look) => `<details class="looks"><summary class="nav">${icon('look')}Style</summary><form method="post" action="/app/look?back=${e(encodeURIComponent(ctx.here ?? '/app/'))}">`
  + `<input type="hidden" name="csrf" value="${e(ctx.csrf)}">`
  + `${Object.entries(LOOKS).map(([k, t]) => `<button class="nav" name="look" value="${k}" aria-pressed="${k === look}">${icon(t.icon)}${e(t.name)}</button>`).join('')}</form></details>`;

// The page in English; web.js puts the finished page into the user's language (lang.js).
// ctx: { look, lang, here, csrf, view, company: { id, name, archived }, companies: the ones to choose from, client: the
// user is a client, counts: { inbox, confirm, exceptions, decisions }, hero: { title, html } of the Home page }; without
// csrf the page of a user who is not signed in
// R-207: who makes this program, the same in every installation. Nothing else in the program names a person, a company or an address; what belongs to one installation comes from its settings
const MAKER = { name: 'Tambition Technologies Group Inc.', place: 'Markham, Ontario, Canada', support: 'support@tambition.com' };
export const supportLink = `<a href="mailto:${MAKER.support}" translate="no">${MAKER.support}</a>`;
const FOOT = `<footer class="foot"><span translate="no">${MAKER.name}</span> <span>${MAKER.place}</span> ${supportLink}</footer>`;

// the sign of the product, the same picture as the icon of the installed application
const BRAND = '<img class="mark" src="/app/assets/icon-192.png" width="34" height="34" alt="">';

// R-201: the company for development and tests is named as such, to the administrator alone (K3 tells nobody else)
export const MARK = 'Development and test company';
const marked = (c) => (c?.marked ? ` <small class="mark-co">${MARK}</small>` : '');

// The company shown and, for the CPA, the choice of another one or the way to add one: the same page of that company opens (Owner order of 2026-12-25)
function companyMenu({ company: co, companies = [], view, client, mayOpen = true }) {
  const label = (c) => (c.code ? `${c.code} ${c.name}` : c.name);
  const name = co ? `<span translate="no">${e(label(co))}</span>${co.archived ? ' <small>archived, read-only</small>' : ''}${marked(co)}` : '<span>Choose a company</span>';
  const others = companies.filter((c) => c.id !== co?.id && !c.archived);
  if (client) return `<div class="co">${co ? name : ''}</div>`;
  const page = (id) => (ACCOUNT.includes(view) ? `${view === 'status' ? '/app/status' : '/app/'}?company=${e(id)}` : `/app/c/${e(id)}/${PATH[view] ?? view}`);
  return `<details class="co"><summary aria-label="Company">${icon('company')}<span>${name}</span></summary>${others.length > 8 ? '<input type="search" data-filter aria-label="Search companies" placeholder="Search companies">' : ''}<ul>${others.map((c) => `<li><a href="${page(c.id)}" translate="no">${e(label(c))}</a>${marked(c)}</li>`).join('')}<li class="add">${mayOpen ? `<a href="/app/clients${co ? `?company=${e(co.id)}` : ''}#add">${icon('company')}Add a company</a>` : `<span class="off" aria-disabled="true">${icon('company')}Add a company</span>`}</li></ul></details>`;
}

// R-029: every press shows at once that the page is working; after 5 seconds without an answer, a Refresh button
const working = (here) => `<div class="working" role="status" hidden><span>Loading</span> <a class="button" href="${e(here ?? '/app/')}">Refresh</a></div>`
  + '<script type="module" src="/app/assets/page.js"></script>';
// The mark of a page that waits for something. page.js asks for the address in the background every 20 seconds, for 15 minutes at
// most, and opens it when it no longer waits; the page and its notice stay as they are meanwhile. Such a request says so in its
// head, so that it does not count as use of a client (K3: tfai_page_auto).
export const poll = (to) => `<span hidden data-poll="${e(to)}"></span><p class="hint" data-still hidden>This page no longer updates by itself. Load it again to see the present state.</p>`;
function bindPage(doc, win) {
  let timer = 0;
  let sent = 0;
  const box = () => doc.querySelector('.working');
  const rest = () => {
    win.clearTimeout(timer);
    sent = 0;
    doc.body.classList.remove('busy', 'late');
    if (box()) box().hidden = true;
    for (const x of doc.querySelectorAll('[aria-busy]')) x.removeAttribute('aria-busy');
  };
  const press = (control) => {
    doc.body.classList.add('busy');
    if (control) control.setAttribute('aria-busy', 'true');
    if (box()) box().hidden = false;
    win.clearTimeout(timer);
    timer = win.setTimeout(() => doc.body.classList.add('late'), 5000);
  };
  // a second press within 5 seconds sends nothing: the first one is on its way
  doc.addEventListener('submit', (ev) => {
    if (ev.defaultPrevented) return;
    if (sent && Date.now() - sent < 5000) { ev.preventDefault(); return; }
    sent = Date.now();
    press(ev.submitter);
  });
  doc.addEventListener('click', (ev) => {
    const a = ev.target.closest?.('a[href]');
    if (!a || ev.defaultPrevented || ev.button !== 0 || ev.metaKey || ev.ctrlKey || ev.shiftKey || ev.altKey) return;
    if ((a.target && a.target !== '_self') || a.hasAttribute('download')) return;
    const to = new URL(a.href, win.location.href);
    if (to.origin !== win.location.origin || (to.pathname === win.location.pathname && to.search === win.location.search && to.hash)) return;
    press(a);
  });
  win.addEventListener('pageshow', rest);
  if (win.matchMedia?.('(max-width: 760px)').matches) for (const g of doc.querySelectorAll('details.grp')) g.open = Boolean(g.querySelector('[aria-current]'));
  // the chosen part of a page stands in view, also where the row of its parts is wider than a phone
  for (const a of doc.querySelectorAll('.parts a[aria-current]')) a.parentElement.scrollLeft = Math.max(0, a.offsetLeft - a.parentElement.offsetLeft - (a.parentElement.clientWidth - a.offsetWidth) / 2);
  // R-076: one key for each control of the review, unless the person is typing; a key held down counts once
  doc.addEventListener('keydown', (ev) => {
    if (ev.repeat || ev.metaKey || ev.ctrlKey || ev.altKey || ev.target.matches?.('input, textarea, select') || doc.body.classList.contains('busy')) return;
    const control = /^[a-z]$/i.test(ev.key) && doc.querySelector(`[data-key="${ev.key.toLowerCase()}"]:not([disabled])`);
    if (control) { ev.preventDefault(); control.click(); }
  });
  // the box "all of them" ticks every box of its list, so that a person sees what the press takes; taking one tick away takes it from "all" too
  doc.addEventListener('change', (ev) => {
    const one = ev.target;
    if (one.type !== 'checkbox' || !one.form) return;
    if (one.dataset.marks) for (const x of one.form.querySelectorAll(`input[type="checkbox"][name="${one.dataset.marks}"]`)) x.checked = one.checked;
    else if (!one.checked) for (const x of one.form.querySelectorAll('input[data-marks]')) if (x.dataset.marks === one.name) x.checked = false;
  });
  // R-047: typing narrows a long list to the matching lines; the line that adds a company stays
  doc.addEventListener('input', (ev) => {
    const box2 = ev.target;
    const typed = String(box2.value ?? '').trim().toLowerCase();
    // the same for the lines of a long table
    if (box2.matches?.('[data-rows]')) for (const tr of doc.querySelectorAll('.body table tr')) tr.hidden = !tr.querySelector('th') && !tr.textContent.toLowerCase().includes(typed);
    if (!box2.matches?.('[data-filter]')) return;
    for (const li of box2.parentElement.querySelectorAll('li:not(.add)')) li.hidden = !li.textContent.toLowerCase().includes(typed);
  });
  // R-048: a page that waits for a report asks for itself again in the background and opens anew when the report is ready, unless
  // the user is typing. It asks for 15 minutes at most, and stops at once when the server no longer answers with a page.
  const mark = doc.querySelector('[data-poll]');
  if (mark) {
    let left = 45;
    const stop = () => { for (const x of doc.querySelectorAll('[data-still]')) x.hidden = false; };
    const open = () => (doc.activeElement?.matches?.('input, textarea, select') || doc.body.classList.contains('busy')
      ? win.setTimeout(open, 5000) : win.location.assign(mark.dataset.poll));
    const again = async () => {
      if (!left) return stop();
      left -= 1;
      let page = null;
      try {
        const r = await win.fetch(mark.dataset.poll, { headers: { 'x-tfai-poll': '1' }, cache: 'no-store' });
        if (r.status >= 400 && r.status < 500) return stop();
        if (r.ok) page = await r.text();
      } catch {
        page = null;  // no connection: the next try
      }
      return page !== null && !page.includes('data-poll=') ? open() : win.setTimeout(again, 20000);
    };
    win.setTimeout(again, 20000);
  }
}
export function pageScript() {
  return `const __name = (f) => f;\n(${bindPage.toString()})(document, window);\n(${bindSearch.toString()})(document, window, ${JSON.stringify(SEARCH_WORDS)});\n(${bindFields.toString()})(document, window, ${JSON.stringify(FIELD_SAYS)}, ${JSON.stringify(PATTERN_SAYS)});\n`;
}

export function frame(title, body, ctx = {}) {
  const look = lookOf(ctx.look);
  const lang = Object.hasOwn(LANGS, String(ctx.lang ?? '')) ? ctx.lang : 'en';
  if (!ctx.csrf) return `${head(title, look, lang)}<body class="plain"><main><p class="brand" translate="no">${BRAND}TaxFinanceAI</p>${langsMenu(ctx, lang)}<h1>${e(title)}</h1>${wrap(body)}</main>${FOOT}${working(ctx.here)}</body></html>`;
  const h = ctx.hero;
  // the one year switch, on every page that shows a company (R-033)
  const years = ctx.company && ctx.years ? yearsHtml(ctx.years, ctx.here ?? '/app/', lang) : '';
  const main = `<main><div class="hero ${PICTURE_OF[ctx.view] ?? 'temple'}${h ? ' big' : ''}"><h1>${h ? h.title : e(title)}</h1>${ctx.company?.marked ? `<p class="mark-co">${MARK}</p>` : ''}`
    + `${years}${h?.html ?? ''}</div><div class="body">${wrap(body)}</div>${FOOT}</main>`;
  const count = (n) => (n ? `<span class="n">${e(n)}</span>` : '');
  const item = (href, name, ic, on, n) => `<a class="nav" href="${e(href)}"${on ? ' aria-current="page"' : ''}>${icon(ic)}${name}${count(n)}</a>`;
  // a page of the CPA alone, or of the person who holds the company: the others see its name in grey (the database refuses it as well)
  // R-219: for a client the name leads to the outline of the page, so that the whole program can be read
  const cpa = (href, name, ic, on, off = false) => (off ? `<span class="nav off" aria-disabled="true">${icon(ic)}${name}</span>` : ctx.client ? `<a class="nav off" href="${e(href)}"${on ? ' aria-current="page"' : ''}>${icon(ic)}${name}</a>` : item(href, name, ic, on));
  const co = ctx.company;
  const homeHref = co && !co.archived ? `/app/?company=${co.id}` : '/app/';
  const now = ctx.view === 'invoices' ? `invoices:${ctx.part ?? 'INCOME'}` : ctx.view;
  const entry = ([k, name, to, ic, who]) => (k === 'home' ? item(homeHref, name, 'home', now === 'home')
    : who === 'cpa' ? cpa(`/app/c/${co.id}/${to || k}`, name, ic ?? k, now === k, k === 'reset' && ctx.rights?.holder === false) : item(`/app/c/${co.id}/${to || k}`, name, ic ?? k, now === k, ctx.counts?.[k]));
  // a group is a heading that opens and closes; page.js closes all but the present one on a phone, where one press opens a group
  const menu = co ? GROUPS.map(([name, xs]) => `<details class="grp" open><summary>${name}</summary>${xs.map(entry).join('')}</details>`).join('') : item(homeHref, 'Home', 'home', now === 'home');
  // on a phone: the pages used most, at the thumb
  const tab = (href, name, ic, on, n) => `<a href="${e(href)}"${on ? ' aria-current="page"' : ''}>${icon(ic)}<span>${name}</span>${count(n)}</a>`;
  const tabs = co ? `<nav class="tabs" aria-label="Main pages">${tab(homeHref, 'Home', 'home', ctx.view === 'home')}${TABS.map((k) => MENU.find((m) => m[0] === k))
    .map(([k, name]) => tab(`/app/c/${co.id}/${k}`, name, k, ctx.view === k, ctx.counts?.[k])).join('')}</nav>` : '';
  return `${head(co ? `${title} · ${co.name}` : title, look, lang)}<body${h ? ' class="home-page"' : ''}><div class="shell"><header class="side"><div class="in"><div class="top">`
    + `<a class="brand" href="${homeHref}" translate="no">${BRAND}TaxFinanceAI</a>${langsMenu(ctx, lang)}<input type="checkbox" class="vh" id="find-open" aria-label="Search"><label for="find-open" class="burger">${icon('search')}</label><input type="checkbox" class="vh" id="menu" aria-label="Menu"><label for="menu" class="burger">${icon('menu')}</label></div>`
    + companyMenu(ctx) + searchHtml(ctx)
    + `<nav aria-label="Menu">${menu}<hr>${cpa(`/app/clients${co ? `?company=${co.id}` : ''}`, 'Companies and clients', 'clients', ctx.view === 'clients')}${cpa('/app/overview', 'Overview', 'overview', ctx.view === 'overview')}${cpa('/app/ai-use', 'AI use', 'aiuse', ctx.view === 'aiuse')}`
    + `${ctx.admin ? item('/app/admin', 'Administration', 'admin', ctx.view === 'admin') : ''}${item(`/app/status${co ? `?company=${co.id}` : ''}`, 'Status', 'status', ctx.view === 'status')}${item('/app/device', 'App and notifications', 'device', ctx.view === 'device')}`
    + looksMenu(ctx, look)
    + `<form method="post" action="/app/signout"><input type="hidden" name="csrf" value="${e(ctx.csrf)}">`
    + `<button class="nav">${icon('signout')}Sign out</button></form></nav></div></header>${main}</div>${tabs}`
    + `${lang === 'en' ? '' : `<script type="module" src="/app/assets/${lang}.js"></script>`}${working(ctx.here)}</body></html>`;
}

// A page that only leads on: Google starts the navigation back to this site, and a browser sends the session cookie (SameSite=Strict) only with a
// navigation that this site starts itself. Nothing is to be read or pressed (R-224); a link appears after three seconds, in case the browser does not go on
export function onward(to, { lang = 'en', look, link = 'Continue', cookies = [] } = {}) {
  const h = new Headers({ 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-frame-options': 'DENY', 'referrer-policy': 'same-origin', 'x-content-type-options': 'nosniff',
    'content-security-policy': "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'" });
  for (const x of cookies) h.append('set-cookie', x);
  return new Response(`${head('TaxFinanceAI', lookOf(look), lang).replace('</head>', `<meta http-equiv="refresh" content="0;url=${e(to)}"></head>`)}<body class="plain"><p class="slow"><a href="${e(to)}">${e(link)}</a></p></body></html>`, { status: 200, headers: h });
}

export const notice = (text, kind) => (text ? `<p class="notice ${kind}" role="${kind === 'bad' ? 'alert' : 'status'}">${e(text)}</p>` : '');

const HEX = /^[0-9a-f]{40,64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export const wordOf = (k) => {
  const t = k.replace(/_minor$/, '').replace(/_/g, ' ');
  return t ? t[0].toUpperCase() + t.slice(1) : k;
};
// A record in words for the user: names and amounts, without identifiers and hashes (those stay in the technical details)
// `name` also gets the kind of the record a value stands in; `empty` is what stands for a value that was given without content
export function facts(v, name = wordOf, kind = undefined, empty = '') {
  if (v === null || v === undefined || v === '') return empty;
  if (typeof v === 'boolean') return v ? 'Yes' : 'No';
  if (Array.isArray(v)) {
    const xs = v.map((x) => facts(x, name, kind, empty)).filter(Boolean);
    return xs.length ? `<ul>${xs.map((x) => `<li>${x}</li>`).join('')}</ul>` : '';
  }
  if (typeof v !== 'object') {
    const t = String(v);
    if (HEX.test(t) || UUID.test(t)) return '';
    // a code is a word of the page; anything else is data and is never put into another language
    return /^[A-Z][A-Z0-9_]+$/.test(t) ? e(words(t)) : `<span translate="no">${e(/^[0-9]{4}-[0-9]{2}-[0-9]{2}T/.test(t) ? when(t) : t)}</span>`;
  }
  const of = v.kind ?? kind;
  const rows = Object.entries(v).map(([k, x]) => [e(name(k, of)), k.endsWith('_minor') ? (x === null ? '' : e(money(x, v.currency)))
    : /(^|_)currency$/.test(k) && typeof x === 'string' ? `<span translate="no">${e(x)}</span>` : facts(x, name, of, empty)])
    .filter(([, x]) => x);
  return rows.length ? `<dl>${rows.map(([k, x]) => `<dt>${k}</dt><dd>${x}</dd>`).join('')}</dl>` : '';
}
