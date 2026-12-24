// The pictures of the third look, "Autumn town" (OD-083): drawn by this program for this product, no photograph and no
// work of another artist. Five scenes in one vocabulary (sky, clouds, trees, clapboard houses, a chapel, a pickup without
// a maker's name). Output: SVG per scene; render.mjs beside it turns them into worker/src/town_pictures.js.
export const W = 1600, H = 720;
const rng = (s) => () => { s = (s * 1664525 + 1013904223) % 4294967296; return s / 4294967296; };
const f = (n) => Number(n.toFixed(1));
const rect = (x, y, w, h, fill, more = '') => `<rect x="${f(x)}" y="${f(y)}" width="${f(w)}" height="${f(h)}" fill="${fill}" ${more}/>`;
const poly = (pts, fill, more = '') => `<polygon points="${pts.map((p) => p.map(f).join(',')).join(' ')}" fill="${fill}" ${more}/>`;
const path = (d, fill, more = '') => `<path d="${d}" fill="${fill}" ${more}/>`;
const circ = (x, y, r, fill, more = '') => `<circle cx="${f(x)}" cy="${f(y)}" r="${f(r)}" fill="${fill}" ${more}/>`;
const line = (d, stroke, w, more = '') => `<path d="${d}" fill="none" stroke="${stroke}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" ${more}/>`;

const DEFS = `<defs>
<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1f5f9c"/><stop offset=".38" stop-color="#4f9ac4"/><stop offset=".62" stop-color="#f3cf94"/><stop offset=".8" stop-color="#f2a35e"/></linearGradient>
<radialGradient id="sun"><stop offset="0" stop-color="#fff6cf"/><stop offset=".25" stop-color="#ffe39a" stop-opacity=".85"/><stop offset="1" stop-color="#ffb35a" stop-opacity="0"/></radialGradient>
<radialGradient id="glow"><stop offset="0" stop-color="#ffd879" stop-opacity=".95"/><stop offset=".35" stop-color="#ffb347" stop-opacity=".42"/><stop offset="1" stop-color="#ff9a2e" stop-opacity="0"/></radialGradient>
<linearGradient id="pane" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe9a3"/><stop offset="1" stop-color="#f79a34"/></linearGradient>
<linearGradient id="road" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#c99162"/><stop offset=".35" stop-color="#7b5b56"/><stop offset="1" stop-color="#33293a"/></linearGradient>
<linearGradient id="grass" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#a8a13c"/><stop offset="1" stop-color="#2f4a2a"/></linearGradient>
<linearGradient id="water" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#f4c07c"/><stop offset=".3" stop-color="#7fb0b8"/><stop offset="1" stop-color="#17476a"/></linearGradient>
<linearGradient id="teal" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8fe0d2"/><stop offset=".45" stop-color="#46ab9f"/><stop offset="1" stop-color="#1f6b6b"/></linearGradient>
<filter id="leaf" x="-10%" y="-10%" width="120%" height="120%"><feTurbulence type="fractalNoise" baseFrequency=".055" numOctaves="3" seed="4"/><feDisplacementMap in="SourceGraphic" scale="26"/></filter>
<filter id="puff" x="-10%" y="-10%" width="120%" height="120%"><feTurbulence type="fractalNoise" baseFrequency=".018" numOctaves="4" seed="9"/><feDisplacementMap in="SourceGraphic" scale="30" result="d"/><feGaussianBlur in="d" stdDeviation="1.1"/></filter>
<filter id="soft"><feGaussianBlur stdDeviation="7"/></filter>
<filter id="stone"><feTurbulence type="fractalNoise" baseFrequency=".09 .14" numOctaves="2" seed="2" result="n"/><feColorMatrix in="n" values="0 0 0 0 .1  0 0 0 0 .07  0 0 0 0 .06  0 0 0 1.6 -.62"/><feComposite in2="SourceGraphic" operator="in" result="s"/><feMerge><feMergeNode in="SourceGraphic"/><feMergeNode in="s"/></feMerge></filter>
</defs>`;

function clouds(r, list) {
  let out = '';
  for (const [cx, cy, w, h] of list) {
    const b = [];
    for (let i = 0; i < 34; i += 1) {
      const t = r() * 2 - 1;
      const top = Math.sqrt(1 - t * t);
      b.push([cx + t * w, cy - r() * h * top, (0.16 + 0.17 * r() * top) * h + 10]);
    }
    const layer = (dx, dy, k, c, o) => b.map(([x, y, q]) => circ(x + dx * q, y + dy * q, q * k, c, `opacity="${o}"`)).join('');
    out += `<g filter="url(#puff)">${layer(-0.12, 0.2, 1.08, '#6c86ae', 0.75)}${layer(0, 0, 0.98, '#c9b7b4', 0.9)}${layer(0.14, -0.16, 0.8, '#f6d9ab', 0.95)}${layer(0.26, -0.3, 0.52, '#fff3cf', 0.95)}</g>`;
  }
  return out;
}
const sky = (r, list, sun = [1180, 430, 420]) => rect(0, 0, W, H, 'url(#sky)') + circ(...sun, 'url(#sun)') + clouds(r, list);

const LEAF = { red: ['#4d0f1c', '#8f1f27', '#c9382c', '#f0713a'], gold: ['#6b3a10', '#b86a14', '#e8a428', '#ffdb62'],
  orange: ['#5c2210', '#a8431a', '#dd7424', '#fbb04a'], green: ['#12291f', '#25492d', '#4b7136', '#9aa844'], dark: ['#0f2420', '#1a3a2d', '#2c5638', '#5c7c3c'] };
function tree(r, x, base, w, h, kind, trunk = true) {
  const c = LEAF[kind];
  let t = '';
  if (trunk) {
    t = path(`M${x - w * 0.05} ${base}Q${x - w * 0.02} ${base - h * 0.3} ${x - w * 0.02} ${base - h * 0.6}L${x + w * 0.03} ${base - h * 0.6}Q${x + w * 0.03} ${base - h * 0.3} ${x + w * 0.07} ${base}Z`, '#33201c');
  }
  const b = [];
  for (let i = 0; i < 46; i += 1) {
    const a = r() * Math.PI * 2, q = Math.sqrt(r());
    b.push([x + Math.cos(a) * q * w * 0.45, base - h * 0.62 + Math.sin(a) * q * h * 0.36, w * (0.08 + 0.07 * r())]);
  }
  b.sort((m, n) => m[1] - n[1]);
  const lay = (dx, dy, k, col, keep) => b.filter((_, i) => i % keep === 0 || keep === 1).map(([bx, by, q]) => circ(bx + dx * q, by + dy * q, q * k, col)).join('');
  return `<g filter="url(#leaf)">${t}${lay(-0.1, 0.35, 1.25, c[0], 1)}${lay(0, 0, 1, c[1], 1)}${lay(0.3, -0.3, 0.68, c[2], 1)}${lay(0.55, -0.6, 0.36, c[3], 1)}</g>`;
}
const hills = (y, amp, c, seed, step = 160) => {
  const r = rng(seed);
  let d = `M0 ${H}L0 ${y}`;
  for (let x = 0; x < W; x += step) d += `Q${x + step / 2} ${y - amp * r()} ${x + step} ${y + amp * 0.3 * (r() - 0.5)}`;
  return path(`${d}L${W} ${H}Z`, c);
};

function win(x, y, w, h, { arch = false, frame = '#f4e3c1', lit = true } = {}) {
  const shape = (g) => (arch ? `M${x - g} ${y + h + g}V${y + w / 2}A${w / 2 + g} ${w / 2 + g} 0 0 1 ${x + w + g} ${y + w / 2}V${y + h + g}Z`
    : `M${x - g} ${y - g}H${x + w + g}V${y + h + g}H${x - g}Z`);
  return (lit ? circ(x + w / 2, y + h / 2, Math.max(w, h) * 1.1, 'url(#glow)', 'opacity=".55"') : '')
    + path(shape(3.5), frame) + path(shape(0), lit ? 'url(#pane)' : '#30465c')
    + line(`M${x + w / 2} ${y + (arch ? 0 : 1)}V${y + h}M${x} ${y + h * 0.52}H${x + w}`, frame, 2)
    + rect(x - 6, y + h + 3, w + 12, 4, frame) + rect(x - 6, y + h + 7, w + 12, 3, '#0005');
}
const boards = (x, y, w, h, c) => { let d = ''; for (let k = y + 9; k < y + h; k += 9) d += `M${f(x)} ${f(k)}h${f(w)}`; return line(d, c, 1.2, 'opacity=".45"'); };
const brackets = (x, y, w, c) => { let o = ''; for (let k = x + 4; k < x + w - 6; k += 13) o += path(`M${f(k)} ${y}h6v7q-3 5-6 0Z`, c); return o; };

// A clapboard house of the 1880s seen a little from the side: front face, a darker side face, cornice, mansard or gable
function house(x, base, w, h, o) {
  const s = o.side ?? 46, d = o.dir ?? 1;  // the side face lies on the left (1) or on the right (-1)
  const [wall, shade, trim, roof, roofLit] = o.c;
  const top = base - h;
  const sx = d > 0 ? x : x + w;
  let g = poly([[sx, base], [sx, top], [sx - d * s, top + 16], [sx - d * s, base - 10]], shade)
    + rect(x, top, w, h, wall) + boards(x, top, w, h, shade);
  for (let k = 1; k * 9 < h; k += 1) g += line(`M${sx} ${top + k * 9}L${sx - d * s} ${top + 16 + (k * 9 * (h - 26)) / h}`, '#0004', 1);
  g += rect(x - 2, top, 7, h, trim) + rect(x + w - 5, top, 7, h, trim);
  if (o.gable) {
    const pk = top - w * 0.62;
    g += poly([[x - 12, top + 4], [x + w / 2, pk], [x + w + 12, top + 4]], roof) + poly([[x + 4, top + 4], [x + w / 2, pk + 20], [x + w - 4, top + 4]], wall)
      + boards(x + w * 0.24, top - w * 0.24, w * 0.52, w * 0.26, shade)
      + poly([[sx - d * 12, top + 4], [x + w / 2, pk], [x + w / 2 - d * s, pk + 14], [sx - d * (s + 14), top + 22]], roof)
      + line(`M${x - 12} ${top + 4}L${x + w / 2} ${pk}L${x + w + 12} ${top + 4}`, trim, 6)
      + win(x + w / 2 - 12, pk + w * 0.3, 24, 34, { arch: true, frame: trim });
  } else {
    const rh = o.roofH ?? 62;
    g += poly([[x - 12, top], [x + 12, top - rh], [x + w - 12, top - rh], [x + w + 12, top]], roof)
      + poly([[sx - d * 12, top], [sx + d * 12, top - rh], [sx - d * (s - 14), top - rh + 12], [sx - d * (s + 10), top + 14]], '#1c1b26')
      + poly([[x + w * 0.55, top], [x + w * 0.5, top - rh], [x + w - 12, top - rh], [x + w + 12, top]], roofLit, 'opacity=".55"')
      + rect(x - 14, top - 5, w + 28, 11, trim) + brackets(x, top + 6, w, trim) + rect(x + 8, top - rh - 5, w - 16, 7, trim);
    let cr = '';
    for (let k = x + 16; k < x + w - 14; k += 11) cr += `M${f(k)} ${top - rh - 5}v-10m-3 3l3-6 3 6`;
    g += line(cr, '#e0a25a', 1.6);
    const n = o.dormers ?? 2;
    for (let k = 0; k < n; k += 1) {
      const dx = x + (w * (k + 0.5)) / n - 13;
      g += poly([[dx - 6, top - rh * 0.72], [dx + 13, top - rh * 1.02], [dx + 32, top - rh * 0.72]], trim) + win(dx, top - rh * 0.7, 26, rh * 0.5, { frame: trim });
    }
  }
  const cols = o.cols ?? 3, rows = o.rows ?? 2, ph = o.porch ? 88 : 0;
  const rh = (h - ph - 14) / rows;
  for (let j = 0; j < rows; j += 1) {
    for (let i = 0; i < cols; i += 1) {
      g += win(x + (w * (i + 0.5)) / cols - 12, top + 22 + j * rh, 24, Math.min(rh - 26, 50), { arch: j === 0 && o.arch, frame: trim, lit: (i + j * 2 + cols) % 5 !== 1 });
    }
  }
  if (s > 30) g += [0, 1].slice(0, rows).map((j) => poly([[sx - d * s * 0.35, top + 32 + j * rh], [sx - d * s * 0.7, top + 40 + j * rh], [sx - d * s * 0.7, top + 72 + j * rh], [sx - d * s * 0.35, top + 72 + j * rh]], '#f0a445', `stroke="${trim}" stroke-width="3"`)).join('');
  if (o.porch) {
    const y = base - ph;
    g += rect(x, y + 10, w, ph - 10, '#3b1f1a', 'opacity=".6"') + win(x + w * 0.2 - 14, y + 26, 28, 44, { frame: trim })
      + rect(x + w * 0.5 - 16, y + 22, 32, ph - 22, '#7a2a20') + rect(x + w * 0.5 - 10, y + 29, 20, 26, 'url(#pane)') + win(x + w * 0.8 - 14, y + 26, 28, 44, { frame: trim })
      + poly([[x - 26, y + 12], [x - 4, y - 14], [x + w + 4, y - 14], [x + w + 26, y + 12]], roof) + rect(x - 26, y + 10, w + 52, 7, trim);
    const n = Math.max(3, Math.round(w / 62));
    for (let k = 0; k <= n; k += 1) {
      const px = x - 20 + ((w + 34) * k) / n;
      g += rect(px, y + 17, 6, ph - 17, trim) + line(`M${px - 9} ${y + 18}q9 2 9 13M${px + 15} ${y + 18}q-9 2-9 13`, trim, 3);
    }
    let rail = '';
    for (let k = x - 14; k < x + w + 16; k += 8) if (Math.abs(k - x - w / 2) > 26) rail += `M${f(k)} ${base - 24}v20`;
    g += line(rail, trim, 2) + rect(x - 18, base - 27, w / 2 - 8, 4, trim) + rect(x + w / 2 + 26, base - 27, w / 2 - 8, 4, trim) + rect(x - 28, base - 5, w + 56, 9, '#5b3a2c');
  }
  if (o.tower) {
    const tw = 74, tx = x + w * o.tower - tw / 2, th = o.towerH ?? 120, ty = top - th;
    g += rect(tx, ty, tw, th + 6, wall) + boards(tx, ty, tw, th, shade) + rect(tx, ty, 18, th, '#0003') + rect(tx - 2, ty, 6, th, trim) + rect(tx + tw - 4, ty, 6, th, trim)
      + win(tx + 14, ty + 30, 18, 52, { arch: true, frame: trim }) + win(tx + 42, ty + 30, 18, 52, { arch: true, frame: trim })
      + rect(tx - 12, ty - 4, tw + 24, 11, trim) + brackets(tx - 6, ty + 7, tw + 12, '#c25b2c')
      + path(`M${tx - 9} ${ty - 4}Q${tx + 14} ${ty - 34} ${tx + 17} ${ty - 78}H${tx + tw - 17}Q${tx + tw - 14} ${ty - 34} ${tx + tw + 9} ${ty - 4}Z`, roof)
      + path(`M${tx + tw * 0.55} ${ty - 4}Q${tx + tw * 0.58} ${ty - 34} ${tx + tw * 0.56} ${ty - 78}H${tx + tw - 17}Q${tx + tw - 14} ${ty - 34} ${tx + tw + 9} ${ty - 4}Z`, roofLit, 'opacity=".6"')
      + rect(tx + 11, ty - 84, tw - 22, 8, trim) + line(`M${tx + 16} ${ty - 84}v-16M${tx + tw - 16} ${ty - 84}v-16M${tx + tw / 2} ${ty - 84}v-34M${tx + 16} ${ty - 93}H${tx + tw - 16}`, '#e0a25a', 2) + circ(tx + tw / 2, ty - 120, 4, '#ffd27a');
  }
  return `<g>${g}</g>`;
}
const OLIVE = ['#7d8040', '#474c2a', '#f3e2c0', '#4a3430', '#a86a45'], OCHRE = ['#d99136', '#8a4f20', '#fff0cd', '#5b2c26', '#b85c38'],
  ROSE = ['#c2604a', '#7a2f2c', '#ffe9c9', '#33384f', '#7486a8'], BLUE = ['#5f98a8', '#2f5668', '#fff0d2', '#4b2c33', '#a65a4a'], CREAM = ['#ecd3a0', '#a6814f', '#fff7e2', '#39435e', '#8296b5'];

function chapel(x, base, k = 1) {
  const g = rect(-34, -150, 68, 150, '#b7a184', 'filter="url(#stone)"') + rect(-34, -150, 22, 150, '#0003')
    + poly([[34, -70], [150, -70], [150, 0], [34, 0]], '#cbb491', 'filter="url(#stone)"') + poly([[24, -66], [58, -122], [140, -122], [164, -66]], '#5a3436') + poly([[100, -66], [96, -122], [140, -122], [164, -66]], '#b0614a', 'opacity=".6"')
    + [56, 84, 112].map((q) => win(q, -54, 14, 34, { arch: true })).join('')
    + rect(-27, -206, 54, 58, '#f4ead2') + rect(-27, -206, 17, 58, '#0002') + win(-9, -194, 18, 36, { arch: true }) + rect(-38, -154, 76, 8, '#fff6df') + rect(-32, -211, 64, 7, '#fff6df')
    + poly([[-30, -211], [0, -372], [30, -211]], '#27407c') + poly([[4, -211], [0, -372], [30, -211]], '#5c83c9') + line('M0-372v-22M-6-386h12', '#ffd27a', 2.6)
    + win(-12, -112, 24, 52, { arch: true }) + path('M-13 0v-32a13 13 0 0 1 26 0V0Z', '#6b2a20');
  return `<g transform="translate(${x} ${base}) scale(${k})">${g}</g>`;
}
function pumpkin(x, y, q) {
  return `<ellipse cx="${x}" cy="${y + q * 0.7}" rx="${q * 1.2}" ry="${q * 0.2}" fill="#0005"/>` + [-0.55, 0.55, -0.28, 0.28, 0].map((k, i) => `<ellipse cx="${f(x + k * q)}" cy="${y}" rx="${f(q * 0.52)}" ry="${f(q * 0.74)}" fill="${['#b34a10', '#e87a1c', '#d3611a', '#f39429', '#ee8322'][i]}"/>`).join('')
    + `<ellipse cx="${f(x + q * 0.32)}" cy="${f(y - q * 0.3)}" rx="${f(q * 0.16)}" ry="${f(q * 0.28)}" fill="#ffd07a" opacity=".7"/>` + line(`M${x} ${y - q * 0.66}q${q * 0.05} ${-q * 0.3} ${q * 0.3} ${-q * 0.34}`, '#4e5a24', q * 0.16);
}
function flowers(r, x, y, w, h, n) {
  let g = '';
  for (let i = 0; i < n; i += 1) g += circ(x + r() * w, y - r() * h, 5 + r() * 5, ['#2f4a2a', '#3d5a2c'][i % 2]);
  for (let i = 0; i < n; i += 1) { const px = x + r() * w, py = y - h * 0.15 - r() * h, q = 3 + r() * 3.4; g += circ(px, py, q, ['#f7e7c4', '#e0483a', '#f6a733', '#c22f45', '#ffd35c'][Math.floor(r() * 5)]) + circ(px, py, q * 0.35, '#5a2b18'); }
  return g;
}
// A pickup of no make, from the side, with the harvest in its bed
function pickup(r, x, y, k = 1, flip = false) {
  const wheel = (cx) => circ(cx, 0, 31, '#16131a') + circ(cx, 0, 20, '#efe3cb') + circ(cx, 0, 15, '#a8aeb4') + circ(cx, 0, 8, '#c8402e') + circ(cx + 3, -3, 3, '#fff');
  const g = '<ellipse cx="190" cy="30" rx="215" ry="13" fill="#0007"/>' + pumpkin(52, -92, 27) + pumpkin(98, -94, 24) + flowers(r, 112, -76, 58, 34, 42) + flowers(r, 10, -76, 26, 22, 14)
    + path('M4-78H176V-14H4Q-6-14-6-26V-68Q-6-78 4-78Z', 'url(#teal)') + rect(-8, -82, 186, 8, '#bff2e6') + line('M12-50H166', '#1f6b6b', 2) + path('M20-14V-26Q22-60 62-60T104-26V-14Z', '#2f8a83') + path('M24-14V-26Q26-54 62-54T100-26V-14Z', 'url(#teal)')
    + path('M178-14V-84L190-142Q194-156 210-156H262Q276-156 284-142L306-86H352Q386-84 390-54V-14Z', 'url(#teal)') + path('M186-140Q190-160 210-160H264Q280-160 286-140Z', '#fbeed2')
    + path('M196-88L204-136H238V-88Z', '#bfe4ea') + path('M246-88V-136H264Q272-136 276-128L292-88Z', '#d9f0ee') + path('M196-88L200-112L238-88Z', '#ffd68c', 'opacity=".7"') + path('M262-88L276-128L292-88Z', '#ffe2a6', 'opacity=".7"')
    + line('M242-150V-18M242-18H184', '#1f6b6b', 2.4) + rect(222, -76, 16, 4, '#fbeed2') + line('M184-70H384', '#fbeed2', 3) + path('M284-14V-28Q288-62 326-62T370-28V-14Z', '#2f8a83') + path('M289-14V-28Q292-56 326-56T365-28V-14Z', 'url(#teal)')
    + circ(384, -58, 10, '#fff3c2') + circ(392, -58, 46, 'url(#glow)') + rect(378, -26, 20, 10, '#e8e4dc', 'rx="4"') + rect(-16, -26, 18, 10, '#e8e4dc', 'rx="4"') + rect(-9, -50, 6, 12, '#e0342c') + wheel(62) + wheel(326);
  return `<g transform="translate(${flip ? x + 380 * k : x} ${y - 31 * k}) scale(${flip ? -k : k} ${k})">${g}</g>`;
}
const lamp = (x, y, k = 1) => `<g transform="translate(${x} ${y}) scale(${k})">${circ(0, -238, 120, 'url(#glow)')}${rect(-4, -210, 8, 210, '#1d2029')}${path('M-13 0L-8-26H8L13 0Z', '#1d2029')}${rect(-8, -120, 16, 7, '#2c303c')}${line('M-22-200Q0-190 22-200', '#1d2029', 4)}${path('M-17-254L-11-208H11L17-254Z', 'url(#pane)', 'stroke="#1d2029" stroke-width="4"')}${path('M-23-254Q0-262 23-254L8-276H-8Z', '#1d2029')}${circ(0, -281, 5, '#1d2029')}</g>`;
function fence(x, y, w) { let g = rect(x, y - 30, w, 5, '#f1dfbf') + rect(x, y - 13, w, 5, '#f1dfbf'); for (let k = x; k < x + w; k += 13) g += path(`M${f(k)} ${y}v-38l4-6 4 6v38Z`, '#fff1d6', 'stroke="#b08a62" stroke-width=".8"'); return g; }
function birds(r, x, y, n, k = 1) { let d = ''; for (let i = 0; i < n; i += 1) { const a = x + r() * 230 * k, b = y + r() * 110 * k, q = (4 + r() * 6) * k; d += `M${f(a - q)} ${f(b - q * 0.5)}Q${f(a - q * 0.4)} ${f(b - q * 0.6)} ${f(a)} ${f(b)}Q${f(a + q * 0.4)} ${f(b - q * 0.7)} ${f(a + q)} ${f(b - q * 0.6)}`; } return line(d, '#2b2438', 2.2); }
// a maple bough in front, with single leaves
function bough(r, x, y, dir, n = 120) {
  let g = line(`M${x} ${y}q${dir * 130} 40 ${dir * 270} 30M${x + dir * 60} ${y + 16}q${dir * 70} 60 ${dir * 130} 90M${x + dir * 120} ${y + 28}q${dir * 60}-40 ${dir * 130}-46`, '#2a1518', 7);
  for (let i = 0; i < n; i += 1) {
    const t = r(), px = x + dir * (t * 330), py = y - 60 + r() * (190 - t * 90), q = 8 + r() * 11, a = r() * 360;
    g += `<path transform="translate(${f(px)} ${f(py)}) rotate(${f(a)}) scale(${f(q / 10)})" d="M0-10L2.5-4 8-6 6 0 10 4 3 4 0 10-3 4-10 4-6 0-8-6-2.5-4Z" fill="${['#6a1420', '#96202a', '#c23a2c', '#e8622f', '#f58f3c'][Math.floor(r() * 5)]}"/>`;
  }
  return g;
}
function road(y0, x0, x1, spread) { return poly([[x0, y0], [x1, y0], [x1 + spread, H], [x0 - spread, H]], 'url(#road)'); }
function shine(r, x, y, w, h, n) { let g = ''; for (let i = 0; i < n; i += 1) { const t = r(); g += `<ellipse cx="${f(x + r() * w)}" cy="${f(y + t * h)}" rx="${f(12 + 50 * t * r())}" ry="${f(1.4 + 2.4 * t)}" fill="${['#ffcf85', '#ffe3ae', '#f09a4c'][i % 3]}" opacity="${f(0.2 + 0.4 * r())}"/>`; } return g; }
function fallen(r, y, h, n) { let g = ''; for (let i = 0; i < n; i += 1) g += `<ellipse cx="${f(r() * W)}" cy="${f(y + r() * h)}" rx="${f(3 + r() * 5)}" ry="${f(1.6 + r() * 2)}" fill="${['#c23a2c', '#ee8322', '#ffc24b', '#8f1f27'][Math.floor(r() * 4)]}"/>`; return g; }
// the picture of what stands on the shore, upside down in the water below y
const mirror = (y, what, o) => `<svg x="0" y="${y}" width="${W}" height="${H - y}" viewBox="0 ${y} ${W} ${H - y}"><g transform="translate(0 ${2 * y}) scale(1 -1)" opacity="${o}" filter="url(#soft)">${what}</g></svg>`;
const svg = (body) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">${DEFS}${body}</svg>`;

export const SCENES = {
  town() {
    const r = rng(7);
    return svg(sky(r, [[250, 300, 300, 200], [800, 200, 300, 170], [1330, 280, 300, 220]], [560, 440, 400]) + birds(r, 420, 90, 15) + hills(470, 60, '#7ea0b4', 3) + hills(505, 50, '#6f8f5a', 5)
      + tree(r, 250, 560, 200, 260, 'gold') + tree(r, 690, 560, 170, 220, 'red') + tree(r, 860, 560, 170, 200, 'dark') + chapel(470, 566, 0.92) + tree(r, 660, 575, 90, 110, 'orange')
      + rect(0, 560, W, 160, 'url(#grass)') + road(560, 720, 850, 420) + shine(r, 560, 580, 560, 130, 60)
      + house(900, 580, 124, 126, { c: ROSE, gable: true, cols: 2, rows: 1, side: 34, dir: 1 }) + tree(r, 1090, 590, 130, 210, 'gold')
      + tree(r, 1540, 610, 260, 400, 'red') + house(1190, 606, 290, 236, { c: BLUE, tower: 0.5, towerH: 96, porch: true, cols: 5, arch: true, side: 54, dir: 1, dormers: 0 })
      + tree(r, 30, 610, 240, 330, 'dark') + house(110, 604, 210, 170, { c: CREAM, porch: true, cols: 3, rows: 1, arch: true, side: 50, dir: -1, dormers: 3 })
      + tree(r, 1130, 612, 80, 80, 'orange', false) + fence(0, 640, 330) + fence(1260, 640, 340) + lamp(690, 640, 0.66) + lamp(1180, 660, 0.9) + fallen(r, 590, 130, 160)
      + pickup(r, 800, 694, 0.8, true) + pumpkin(380, 662, 20) + pumpkin(422, 670, 15) + bough(r, W + 10, 50, -1, 150));
  },
  harvest() {
    const r = rng(21);
    let rows = '';
    for (let i = -14; i < 30; i += 1) rows += `M${800 + i * 12} 455L${800 + i * 150} 720`;
    let bales = '';
    for (const [x, y, q] of [[330, 560, 34], [480, 520, 22], [1130, 540, 28], [610, 500, 15]]) bales += `<ellipse cx="${x}" cy="${y + q}" rx="${q * 1.5}" ry="${q * 0.25}" fill="#0005"/>` + rect(x - q * 0.2, y - q, q * 1.3, q * 2, '#b9792a', `rx="${q * 0.6}"`) + circ(x - q * 0.1, y, q, '#eab54c') + circ(x - q * 0.1, y, q * 0.68, 'none', 'stroke="#a8691f" stroke-width="2"') + circ(x - q * 0.1, y, q * 0.34, 'none', 'stroke="#a8691f" stroke-width="2"');
    const barn = rect(-90, -110, 180, 110, '#a32f28') + rect(-90, -110, 60, 110, '#0003') + path('M-104-106L-70-168L0-204L70-168L104-106Z', '#3a2f3a') + path('M-88-106L-62-158L0-188L62-158L88-106Z', '#b83a2e') + line('M-90-106L-63-159L0-189L63-159L90-106', '#ffeccb', 5)
      + rect(-34, -76, 68, 76, '#6d1d1d', 'stroke="#ffeccb" stroke-width="4"') + line('M-34-76L34 0M34-76L-34 0M0-76V0', '#ffeccb', 3) + win(-13, -150, 26, 30, {}) + poly([[104, -106], [70, -168], [0, -204], [170, -196], [228, -150], [250, -96]], '#57424c') + rect(90, -104, 150, 104, '#7d2422') + win(120, -72, 24, 32, {}) + win(180, -72, 24, 32, {})
      + rect(252, -210, 54, 210, '#d8c6a4') + rect(252, -210, 18, 210, '#0003') + path('M248-210a31 34 0 0 1 62 0Z', '#5b83a6');
    return svg(sky(r, [[300, 300, 330, 200], [900, 240, 280, 190], [1350, 330, 300, 190]], [640, 440, 430]) + birds(r, 700, 110, 15) + hills(440, 70, '#86a2b3', 8) + hills(462, 40, '#8a9a4c', 11)
      + tree(r, 980, 500, 130, 150, 'gold') + tree(r, 1460, 520, 240, 300, 'orange') + tree(r, 210, 500, 150, 170, 'red') + tree(r, 80, 520, 200, 250, 'green') + rect(0, 466, W, 254, '#c98d33') + line(rows, '#8a5120', 5, 'opacity=".65"') + line(rows.replace(/L/g, 'L'), '#f3c765', 1.5, 'opacity=".5" transform="translate(4 0)"')
      + `<g transform="translate(1200 540) scale(1.05)">${barn}</g>` + bales + pickup(r, 640, 640, 0.8, true) + fence(0, 690, 520) + [[60, 672, 30], [130, 684, 24], [560, 690, 34], [630, 700, 24], [1120, 690, 36], [1190, 700, 26], [1290, 690, 32], [1400, 700, 28], [1500, 688, 34]].map((q) => pumpkin(...q)).join('')
      + flowers(r, 1040, 716, 560, 26, 90) + bough(r, W + 10, 50, -1, 130));
  },
  lake() {
    const r = rng(33);
    const shore = hills(430, 70, '#7596ac', 14) + hills(455, 46, '#66804f', 17) + tree(r, 300, 500, 160, 170, 'gold') + tree(r, 430, 500, 130, 130, 'red') + tree(r, 640, 500, 150, 170, 'green') + tree(r, 1010, 500, 170, 190, 'orange') + tree(r, 1140, 500, 130, 150, 'gold') + tree(r, 1270, 500, 170, 200, 'red') + tree(r, 120, 505, 210, 230, 'dark')
      + chapel(800, 496, 0.74) + house(500, 496, 90, 84, { c: OCHRE, gable: true, cols: 2, rows: 1, side: 26, dir: -1 }) + house(925, 496, 84, 78, { c: ROSE, gable: true, cols: 2, rows: 1, side: 26, dir: 1 }) + rect(0, 492, W, 8, '#4b5a30');
    const boat = `${path('M-60 0H60Q48 22 30 22H-34Q-52 18-60 0Z', '#8f2a24')}${rect(-60, -3, 120, 5, '#ffeccb')}${line('M0 0V-128', '#4a2c22', 4)}${path('M5-122Q58-60 52-10H5Z', '#fff1d0')}${path('M-5-112Q-40-56-44-10H-5Z', '#f3b25a')}`;
    return svg(sky(r, [[260, 320, 300, 210], [760, 220, 280, 180], [1290, 300, 340, 230]], [900, 440, 430]) + birds(r, 440, 130, 13) + shore + mirror(500, shore, 0.55) + rect(0, 500, W, 220, 'url(#water)', 'opacity=".62"') + shine(r, 620, 506, 560, 190, 120) + shine(r, 0, 510, W, 200, 60)
      + `<g transform="translate(1230 560)">${boat}</g><g transform="translate(350 540) scale(.6)">${boat}</g>` + path('M0 720V640Q180 610 330 660T560 720Z', '#3d4a24') + path('M1600 720V630Q1450 610 1330 668T1160 720Z', '#3d4a24') + flowers(r, 0, 700, 360, 50, 90) + flowers(r, 1330, 700, 270, 44, 80) + bough(r, -10, 40, 1, 150) + bough(r, W + 10, 90, -1, 90));
  },
  street() {
    const r = rng(52);
    return svg(sky(r, [[260, 260, 300, 200], [860, 210, 330, 190], [1400, 270, 260, 190]], [1500, 420, 420]) + birds(r, 760, 60, 14) + hills(480, 60, '#7f9fb2', 23) + tree(r, 60, 590, 260, 380, 'dark') + tree(r, 480, 590, 200, 330, 'gold') + tree(r, 880, 590, 220, 330, 'green') + tree(r, 1290, 590, 210, 340, 'orange')
      + rect(0, 580, W, 140, 'url(#grass)') + house(130, 600, 250, 230, { c: BLUE, tower: 0.2, towerH: 84, porch: true, cols: 4, arch: true, side: 0, dormers: 2 }) + house(520, 600, 210, 200, { c: OCHRE, gable: true, porch: true, cols: 3, rows: 1, side: 0 }) + house(850, 600, 290, 250, { c: ROSE, tower: 0.8, towerH: 90, porch: true, cols: 5, arch: true, side: 0, dormers: 3 }) + house(1280, 600, 230, 210, { c: CREAM, porch: true, cols: 3, arch: true, side: 0, dormers: 2 })
      + fence(0, 632, 110) + fence(400, 632, 100) + fence(752, 632, 80) + fence(1160, 632, 100) + rect(0, 634, W, 10, '#d9b98d') + rect(0, 644, W, 80, 'url(#road)') + shine(r, 0, 650, W, 66, 90) + fallen(r, 612, 100, 200) + tree(r, 445, 636, 120, 90, 'red', false) + tree(r, 795, 636, 90, 70, 'gold', false) + tree(r, 1210, 636, 110, 90, 'red', false)
      + lamp(440, 648, 0.95) + lamp(1200, 648, 0.95) + pickup(r, 700, 706, 0.8) + pumpkin(560, 632, 15) + pumpkin(596, 636, 12) + pumpkin(960, 634, 15) + bough(r, W + 10, 30, -1, 150));
  },
  bridge() {
    const r = rng(77);
    const br = rect(-190, -120, 380, 116, '#9c2f28') + boards(-190, -120, 380, 116, '#5c1719') + poly([[-214, -112], [-176, -178], [176, -178], [214, -112]], '#4a3440') + poly([[20, -112], [16, -178], [176, -178], [214, -112]], '#a8604e', 'opacity=".5"') + [-150, -90, -30, 30, 90, 150].map((q) => win(q - 13, -84, 26, 38, {})).join('') + rect(-390, -6, 760, 14, '#6a4434') + rect(-200, -8, 400, 12, '#ffeccb')
      + rect(-260, 0, 60, 96, '#9c8a76', 'filter="url(#stone)"') + rect(200, 0, 60, 96, '#9c8a76', 'filter="url(#stone)"') + rect(-22, 4, 44, 96, '#8a7867', 'filter="url(#stone)"');
    const far = hills(420, 80, '#7c9db2', 41) + hills(456, 50, '#7c8a4a', 44) + tree(r, 140, 540, 240, 300, 'red') + tree(r, 330, 520, 190, 230, 'gold') + tree(r, 520, 510, 170, 210, 'green') + tree(r, 1130, 515, 190, 230, 'orange') + tree(r, 1310, 525, 200, 260, 'gold') + tree(r, 1490, 540, 240, 320, 'dark') + chapel(690, 486, 0.6);
    return svg(sky(r, [[330, 290, 320, 200], [930, 240, 300, 200], [1420, 270, 260, 180]], [780, 420, 420]) + birds(r, 480, 80, 12) + far + rect(0, 520, W, 200, 'url(#water)') + mirror(520, far, 0.35) + shine(r, 500, 560, 640, 150, 130) + path('M0 720V520H420Q500 560 440 610T560 720Z', '#4f5a2a') + path('M1600 720V516H1230Q1120 556 1190 612T1080 720Z', '#4f5a2a')
      + `<g transform="translate(850 540) scale(1.12)">${br}</g>` + flowers(r, 0, 690, 430, 90, 130) + flowers(r, 1240, 690, 360, 90, 120) + pumpkin(420, 650, 24) + pumpkin(1200, 660, 26) + lamp(380, 580, 0.8) + fallen(r, 540, 170, 90) + bough(r, -10, 50, 1, 150));
  },
};
