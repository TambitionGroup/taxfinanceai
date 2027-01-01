// The charts of the internal reports (TFAI-DEC-NEXT-007; R-272): plain SVG made here, with no script and no style attribute, because the pages allow neither. Widths are in percent, so that text
// keeps its size on every screen. A chart never stands alone: the table below it has the same figures. Costs are hatched and the profit is a line with points, so that nothing depends on a colour.
import { escapeHtml as e } from './util.js';
import { minor } from './invoice_view.js';

const r1 = (n) => Math.round(n * 10) / 10;
const pct = (n) => `${Math.round(n * 1000) / 1000}%`;
// Round steps of an axis that holds every value and zero; whole cents. → { lo, hi, ticks }
export function scale(values, steps = 4) {
  const lo = Math.min(0, ...values);
  const hi = Math.max(0, ...values);
  if (lo === hi) return { lo: 0, hi: 10000, ticks: [0, 10000] };
  const rough = (hi - lo) / steps;
  const p = 10 ** Math.floor(Math.log10(rough));
  const step = Math.max(1, [1, 2, 5, 10].map((x) => x * p).find((x) => x >= rough));
  const first = Math.floor(lo / step);
  const last = Math.ceil(hi / step);
  return { lo: first * step, hi: last * step, ticks: Array.from({ length: last - first + 1 }, (_, i) => (first + i) * step) };
}
const tickText = (v, all) => (all.every((x) => x % 100 === 0) ? minor(v, 'CAD').replace(/\.00$/, '') : minor(v, 'CAD'));

const TOP = 12;
const PLOT = 200;
const LOW = 42;  // the two lines below the plot: the month, and the year where it begins
const hatch = (id) => `<defs><pattern id="${id}" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="6" height="6" class="c2"/><rect width="2" height="6" class="cut"/></pattern></defs>`;
const paint = (s, id) => (s.fill === 2 ? `fill="url(#${id})"` : `class="c${s.fill}"`);
export const legend = (series) => (series.length > 1 ? `<ul class="legend">${series.map((s) => `<li><svg width="16" height="12" aria-hidden="true">${s.line ? `<line x1="0" y1="6" x2="16" y2="6" class="c${s.fill}"/><circle cx="8" cy="6" r="4" class="c${s.fill}"/>` : `<rect width="16" height="12" rx="2" class="c${s.fill}"/>${s.fill === 2 ? '<path d="M2 12 14 0M-4 12 8 0M8 12 20 0" class="cut"/>' : ''}`}</svg>${s.name}</li>`).join('')}</ul>` : '');

// Columns side by side and lines with points over the same axis. rows: [{ mark, under?, says, values }]: the words below a group, those of the second line, and what the browser shows when one points at the group;
// series: [{ name, fill, line? }], the same order as the values, in cents; every: how many groups share one mark. With more than eight marks each second one shows only where there is room (look.js)
export function columns(id, title, rows, series, { every = 1 } = {}) {
  const s = scale(rows.flatMap((r) => r.values));
  const y = (v) => r1(TOP + ((s.hi - v) / (s.hi - s.lo)) * PLOT);
  const zero = y(0);
  const texts = s.ticks.map((t) => tickText(t, s.ticks));
  const side = Math.max(...texts.map((t) => t.length)) * 8 + 10;
  const step = 100 / rows.length;
  const bars = series.map((x, i) => [x, i]).filter(([x]) => !x.line);
  const wide = Math.min(2.8, (step * 0.72) / Math.max(1, bars.length));
  const gap = Math.min(0.3, wide / 6);
  const mid = (n) => step * (n + 0.5);
  const column = (x, left, v) => {
    if (!v) return '';
    const h = Math.max(1, Math.abs(y(v) - zero));
    return `<svg x="${pct(left)}" y="${v > 0 ? r1(zero - h) : zero}" width="${pct(wide - gap)}" height="${r1(h)}"><rect y="${v > 0 ? 0 : -4}" width="100%" height="${r1(h + 4)}" rx="${Math.min(4, r1(h))}" ${paint(x, id)}/></svg>`;  // round at the end of the value, square at zero
  };
  const marks = rows.map((r, n) => bars.map(([x, i], k) => column(x, mid(n) - (bars.length * wide) / 2 + k * wide + gap / 2, r.values[i])).join('')).join('');
  const lines = series.map((x, i) => [x, i]).filter(([x]) => x.line).map(([x, i]) => rows.slice(1).map((r, n) => `<line x1="${pct(mid(n))}" y1="${y(rows[n].values[i])}" x2="${pct(mid(n + 1))}" y2="${y(r.values[i])}" class="c${x.fill}"/>`).join('')
    + rows.map((r, n) => `<circle cx="${pct(mid(n))}" cy="${y(r.values[i])}" r="5" class="c${x.fill}"/>`).join('')).join('');
  const grid = s.ticks.map((t) => `<line x1="0" x2="100%" y1="${y(t)}" y2="${y(t)}" class="${t === 0 ? 'zero' : 'grid'}"/>`).join('');
  const below = rows.map((r, n) => (n % every ? '' : `<text${n % (2 * every) && rows.length > 8 * every ? ' class="wide"' : ''} x="${pct(mid(n))}" y="${TOP + PLOT + 18}">${e(r.mark)}</text>${r.under ? `<text x="${pct(mid(n))}" y="${TOP + PLOT + 35}">${e(r.under)}</text>` : ''}`)).join('');
  const hits = rows.map((r, n) => `<rect x="${pct(step * n)}" y="0" width="${pct(step)}" height="${TOP + PLOT}" class="hit"><title>${e(r.says)}</title></rect>`).join('');
  const tall = TOP + PLOT + LOW;
  return `<figure class="chart"><figcaption><b>${title}</b>${legend(series)}</figcaption><div class="plot" role="img" aria-label="${title}"><svg class="axis" width="${side}" height="${tall}" translate="no">${s.ticks.map((t, i) => `<text x="${side - 8}" y="${r1(y(t) + 4)}">${texts[i]}</text>`).join('')}</svg>`
    + `<svg class="draw" width="100%" height="${tall}">${series.some((x) => x.fill === 2 && !x.line) ? hatch(id) : ''}${grid}${marks}${lines}<g translate="no">${below}</g>${hits}</svg></div></figure>`;
}

// One line for each name with its bars, and the figure of the first one beside it. rows: [{ name (ready), values, shown (ready) }]; a value below zero goes to the left of the line of zero
export function bars(id, title, rows, series) {
  const all = rows.flatMap((r) => r.values.filter((v) => v !== null && v !== undefined));
  const lo = Math.min(0, ...all);
  const span = Math.max(0, ...all) - lo || 1;
  const zero = (-lo / span) * 100;
  const bar = (x, v, top, tall) => {
    if (!v) return '';
    const wide = Math.max(0.4, (Math.abs(v) / span) * 100);
    return `<svg x="${pct(v > 0 ? zero : zero - wide)}" y="${top}" width="${pct(wide)}" height="${tall}"><rect width="100%" height="${tall}" rx="4" ${paint(x, id)}/><rect${v > 0 ? '' : ' x="50%"'} width="50%" height="${tall}" ${paint(x, id)}/></svg>`;
  };
  const tall = series.length > 1 ? 26 : 16;
  const line = (r) => `<li><span class="who">${r.name}</span><svg width="100%" height="${tall}" aria-hidden="true">${series.map((x, i) => bar(x, r.values[i], i ? 18 : 0, i ? 8 : 16)).join('')}${lo < 0 ? `<line x1="${pct(zero)}" x2="${pct(zero)}" y1="0" y2="${tall}" class="zero"/>` : ''}</svg><span class="sum">${r.shown}</span></li>`;
  return `<figure class="chart"><figcaption><b>${title}</b>${legend(series)}</figcaption>${series.some((x) => x.fill === 2) ? `<svg width="0" height="0" class="defs" aria-hidden="true">${hatch(id)}</svg>` : ''}<ol class="bars">${rows.map(line).join('')}</ol></figure>`;
}
