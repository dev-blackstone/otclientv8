// Rising Continents client skin, generated from the design system tokens (tools/rc-skin/tokens.json).
//
// Frame images (windows, mini-windows, panels, buttons, tabs, fields, slots, bars) are drawn in the
// RC web style: flat warm stone, a 1px edge seam, crisp 1px bevels, gradient title bands and buttons.
// Icon sheets (scrollbar, arrows, miniwindow buttons, spinbox...) keep their shapes and are recoloured.
// Every image keeps the name, size, slice borders and state rows of the retro layout image it
// replaces, so no .otui geometry changes.
//
//   node tools/rc-skin/build.mjs                 write layouts/retro/images/{ui,options}
//   node tools/rc-skin/build.mjs --out <dir>     write the images to <dir> instead (flat)
//   node tools/rc-skin/build.mjs --sheet <png>   also write a before/after contact sheet
//
// tools/rc-skin/source keeps the original grey images: input for recolouring and for the sheet.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readPng, writePng } from './png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '../..');
const T = JSON.parse(fs.readFileSync(path.join(here, 'tokens.json'), 'utf8')).color;
const hex = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));

// Colours: tokens, plus the shades the web components use for bevels and gradients.
const C = {
  edge: T.edge, abyss: T.abyss, s900: T['stone-900'], s800: T['stone-800'], s700: T['stone-700'], s600: T['stone-600'],
  s500: T['stone-500'], ink: T.ink, dim: T['ink-dim'], faint: T['ink-faint'], gold: T.gold, goldDeep: T['gold-deep'],
  shadow: '#0c0b0a',                                   // bevel dark side (inset -1 -1)
  titleTop: '#3a352f', titleBottom: '#27231f', titleLight: '#5d564d',
  btnTop: '#47423c', btnBottom: '#34302b', btnLight: '#6a6259', btnDark: '#1c1a17',
  btnHoverTop: '#544e46', btnHoverBottom: '#3c3732',
  goldTop: '#f0d488', goldBottom: '#c99d3d', goldLight: '#fff0bf', goldDark: '#7d5b17', goldHoverTop: '#f7df9c', goldHoverBottom: '#d6aa48',
  sunkLight: '#34302b', black: '#000000',              // sunken field: #000 top-left, #34302b bottom-right
  sepDark: '#0a0908', sepLight: '#3a3530',
  tabBar: '#1a1816', tabRest: '#2c2926', tabLight: '#48433d', tabHover: '#34302b', selected: '#3a3125',
  barTop: '#2e2a26', barBottom: '#1b1916', barLight: '#3d3832', console: T.console,
};

// ---------- tiny painter ----------
class Img {
  constructor(w, h) { this.width = w; this.height = h; this.data = Buffer.alloc(w * h * 4); }
  px(x, y, c, a = 255) { if (x < 0 || y < 0 || x >= this.width || y >= this.height) return; this.data.set([...hex(c), a], (y * this.width + x) * 4); }
  fill(x, y, w, h, c) { for (let j = y; j < y + h; j++) for (let i = x; i < x + w; i++) this.px(i, j, c); return this; }
  vgrad(x, y, w, h, c0, c1) {
    const a = hex(c0), b = hex(c1);
    for (let j = 0; j < h; j++) {
      const t = h > 1 ? j / (h - 1) : 0, c = '#' + a.map((v, k) => Math.round(v + (b[k] - v) * t).toString(16).padStart(2, '0')).join('');
      this.fill(x, y + j, w, 1, c);
    }
    return this;
  }
  frame(x, y, w, h, c, { top = true, bottom = true } = {}) {
    if (top) this.fill(x, y, w, 1, c);
    if (bottom) this.fill(x, y + h - 1, w, 1, c);
    this.fill(x, y, 1, h, c); this.fill(x + w - 1, y, 1, h, c); return this;
  }
  bevel(x, y, w, h, light, dark, { top = true, bottom = true } = {}) {
    if (top) this.fill(x, y, w - 1, 1, light);
    this.fill(x, y, 1, h - (bottom ? 1 : 0), light);
    if (bottom) this.fill(x + 1, y + h - 1, w - 1, 1, dark);
    this.fill(x + w - 1, y + (top ? 1 : 0), 1, h - (top ? 1 : 0), dark); return this;
  }
  round(x, y, w, h) { for (const [i, j] of [[x, y], [x + w - 1, y], [x, y + h - 1], [x + w - 1, y + h - 1]]) this.data[(j * this.width + i) * 4 + 3] = 0; return this; }
}

// A window: edge seam, raised bevel, stone-800 body and a gradient title band of `band` rows (seam included).
function windowImg(w, h, band) {
  const m = new Img(w, h).fill(0, 0, w, h, C.s800).frame(0, 0, w, h, C.edge).bevel(1, 1, w - 2, h - 2, C.s500, C.shadow);
  if (band) {
    m.vgrad(1, 1, w - 2, band - 2, C.titleTop, C.titleBottom).fill(1, 1, w - 2, 1, C.titleLight).fill(1, 1, 1, band - 2, C.titleLight);
    m.fill(1, band - 1, w - 2, 1, C.edge);
  }
  return m.round(0, 0, w, h);
}
// Sunken field: edge seam, #000 / #34302b inner bevel, flat fill.
function sunken(w, h, fill = C.s900, m = new Img(w, h), y = 0) {
  return m.fill(0, y, w, h, fill).frame(0, y, w, h, C.edge).bevel(1, y + 1, w - 2, h - 2, C.black, C.sunkLight);
}
function flat(w, h, fill) { return new Img(w, h).fill(0, 0, w, h, fill).frame(0, 0, w, h, C.edge); }
// Button states stacked vertically (rest, hover, pressed) or side by side.
function buttonStates(w, h, n, horizontal = false, kind = 'button') {
  const m = new Img(w, h), sw = horizontal ? w / n : w, sh = horizontal ? h : Math.floor(h / n);
  for (let s = 0; s < n; s++) {
    const x = horizontal ? s * sw : 0, y = horizontal ? 0 : s * sh;
    if (kind === 'tab') tabState(m, x, y, sw, sh, ['rest', 'hover', 'on'][s]);
    else buttonState(m, x, y, sw, sh, ['rest', 'hover', 'pressed'][s], kind === 'gold');
  }
  return m;
}
function buttonState(m, x, y, w, h, state, gold = false) {
  const [top, bottom, hTop, hBottom, light, dark] = gold
    ? [C.goldTop, C.goldBottom, C.goldHoverTop, C.goldHoverBottom, C.goldLight, C.goldDark]
    : [C.btnTop, C.btnBottom, C.btnHoverTop, C.btnHoverBottom, C.btnLight, C.btnDark];
  if (state === 'pressed') m.fill(x, y, w, h, bottom).frame(x, y, w, h, C.edge).bevel(x + 1, y + 1, w - 2, h - 2, dark, light);
  else m.vgrad(x, y, w, h, state === 'hover' ? hTop : top, state === 'hover' ? hBottom : bottom)
    .frame(x, y, w, h, C.edge).bevel(x + 1, y + 1, w - 2, h - 2, light, dark);
  m.round(x, y, w, h);
}
function tabState(m, x, y, w, h, state, { open = false } = {}) {
  const fill = state === 'on' ? C.s800 : state === 'hover' ? C.tabHover : C.tabRest;
  m.fill(x, y, w, h, fill).frame(x, y, w, h, state === 'on' ? C.goldDeep : C.edge, { bottom: !open || state !== 'on' });
  m.fill(x + 1, y + 1, w - 2, 1, state === 'on' ? C.s500 : C.tabLight);
  m.round(x, y, w, h);
}
function checkbox(round) {
  const m = new Img(12, 24);
  for (const y of [0, 12]) {
    sunken(12, 12, C.s900, m, y);
    if (round) m.round(0, y, 12, 12).round(1, y + 1, 10, 10);
  }
  // gold check mark / dot in the checked state
  const mark = round ? [[4, 4], [5, 4], [6, 4], [7, 4], [4, 5], [5, 5], [6, 5], [7, 5], [4, 6], [5, 6], [6, 6], [7, 6], [4, 7], [5, 7], [6, 7], [7, 7]]
    : [[2, 6], [3, 7], [4, 8], [5, 7], [6, 6], [7, 5], [8, 4], [9, 3], [2, 5], [3, 6], [4, 7], [5, 6], [6, 5], [7, 4], [8, 3], [9, 2]];
  for (const [x, y] of mark) m.px(x, 12 + y, C.gold);
  return m;
}
// The arrow of a combo box (closed, open) on a see-through ground, so it fits every field.
function comboArrow() {
  const m = new Img(20, 40);
  for (const [y, c] of [[0, C.dim], [20, C.gold]]) for (let i = 0; i < 4; i++) m.fill(6 + i, y + 8 + i, 7 - i * 2, 1, c);
  return m;
}
function separator(w, h) {
  const m = new Img(w, h);
  if (w >= h) m.fill(0, 0, w, 1, C.sepDark).fill(0, 1, w, h - 1, C.sepLight);
  else m.fill(0, 0, 1, h, C.sepDark).fill(1, 0, w - 1, h, C.sepLight);
  return m;
}
// The client draws the bar's colour under this image, so the inside must stay see-through: a light top row and a soft
// shade towards the bottom. The empty part of the bar is progressbar_track.png (modules/corelib/ui/uiprogressbar.lua).
function bar(w, h) {
  const m = new Img(w, h);
  for (let y = 2; y < h - 2; y++) {
    const shade = Math.round(110 * (y - 2) / Math.max(1, h - 5));
    for (let x = 2; x < w - 2; x++) y === 2 ? m.px(x, y, '#ffffff', 46) : m.px(x, y, '#000000', shade);
  }
  return m.frame(0, 0, w, h, C.edge).frame(1, 1, w - 2, h - 2, C.black);
}

// ---------- what is drawn ----------
const RETRO = 'layouts/retro/images/ui', DATA = 'data/images/ui', OPT = 'layouts/retro/images/options';
const DRAW = {
  'window.png': () => windowImg(236, 207, 17),
  'miniwindow.png': () => windowImg(174, 102, 20),
  'minipanel.png': () => windowImg(174, 103, 19),
  'window_headless.png': () => windowImg(45, 30, 0),
  'menubox.png': () => windowImg(121, 116, 0),
  'panel_flat.png': () => flat(68, 68, C.s900),
  'panel_lightflat.png': () => flat(32, 32, C.s700),
  'panel_container.png': () => sunken(61, 61, C.s900),
  'panel_content.png': () => flat(59, 59, C.s800),
  'panel_side.png': () => new Img(96, 97).fill(0, 0, 96, 97, C.abyss).frame(0, 0, 96, 97, C.edge).bevel(1, 1, 94, 95, C.s700, C.shadow),
  'panel_map.png': () => new Img(96, 97).fill(0, 0, 96, 97, C.abyss).frame(0, 0, 96, 97, C.edge).bevel(1, 1, 94, 95, C.s500, C.shadow).frame(2, 2, 92, 93, C.s800).frame(3, 3, 90, 91, C.edge),
  'panel_top.png': () => new Img(43, 31).vgrad(0, 0, 43, 31, C.barTop, C.barBottom).fill(0, 29, 43, 1, C.barLight).fill(0, 30, 43, 1, C.edge),
  'panel_bottom.png': () => { const m = windowImg(165, 160, 0); return m.fill(2, 2, 161, 26, C.tabBar).fill(1, 28, 163, 1, C.edge); },
  'panel_bottom2.png': () => new Img(941, 60).vgrad(0, 0, 941, 60, C.barTop, C.barBottom).fill(0, 0, 941, 1, C.edge).fill(0, 1, 941, 1, C.barLight),
  'dark_background.png': () => flat(51, 25, C.s900),
  'actionbar_background.png': () => flat(37, 19, C.s900),
  'graph_background.png': () => sunken(96, 96, C.console),
  'textedit.png': () => flat(32, 32, C.s900),       // image-border 1: no inner bevel, it would tile
  'item.png': () => sunken(34, 34, C.s900),
  'button.png': () => buttonStates(22, 69, 3),
  'button_rounded.png': () => buttonStates(22, 69, 3),
  'button_square.png': () => buttonStates(22, 69, 3),
  'button_popupmenu.png': () => buttonStates(22, 69, 3),
  'button_top.png': () => buttonStates(78, 26, 3, true),
  'button_topgame.png': () => buttonStates(78, 26, 3, true),
  'tabbutton_rounded.png': () => buttonStates(22, 69, 3, false, 'tab'),
  'tabbutton_square.png': () => { const m = new Img(96, 57); ['rest', 'hover', 'on'].forEach((s, i) => tabState(m, 0, i * 18, 96, i === 2 ? 21 : 18, s, { open: true })); return m; },
  'checkbox.png': () => checkbox(false),
  'checkbox_round.png': () => checkbox(true),
  'combo_bg.png': () => new Img(98, 80).fill(0, 0, 98, 40, C.s900).frame(0, 0, 98, 40, C.edge).fill(0, 40, 98, 40, C.s800).frame(0, 40, 98, 40, C.edge), // image-border 1: no inner bevel, it would tile
  'combo_btn.png': () => comboArrow(),
  'progressbar.png': () => bar(90, 18),
  'progressbarhpmana.png': () => bar(90, 10),
  'progressbarskills.png': () => bar(80, 16),
  'separator_horizontal.png': () => separator(96, 2),
  'separator_vertical.png': () => separator(2, 96),
  'button-textured.png': null, 'button-textured-down.png': null, // options: recoloured below
};
// New RC images with no retro original (drawn only).
const EXTRA = {
  'progressbar_track.png': () => new Img(8, 8).fill(0, 0, 8, 8, C.console), // the empty part of every progress bar
  'button_gold.png': () => buttonStates(22, 69, 3, false, 'gold'), // PrimaryButton: the one gold action per view
};

// Coloured art, logos and stock-on-purpose images: left alone.
const KEEP = new Set(['icon_add.png', 'noimage.png', 'option_button.png', 'colorbox.png', 'discord.png', 'android.png', 'ios.png', 'qauth.png',
  'continue_with_logpass.png', 'rarity_blue.png', 'rarity_gold.png', 'rarity_green.png', 'rarity_purple.png', 'rarity_white.png', 'rarity_frames.png',
  'item-blessed.png', 'broder_panel.png', 'combobox.png', 'tooltip_shine.png']);

// ---------- recolouring for icon sheets ----------
const RAMP = [[0, C.edge], [25, C.abyss], [45, C.s900], [70, C.s800], [86, C.s700], [100, C.s600], [118, C.s500], [170, C.faint], [215, C.dim], [255, C.ink]]
  .map(([l, h]) => [l, hex(h)]);
function ramp(l) {
  for (let i = 1; i < RAMP.length; i++) {
    const [l0, c0] = RAMP[i - 1], [l1, c1] = RAMP[i];
    if (l <= l1) { const t = (l - l0) / (l1 - l0); return c0.map((v, k) => Math.round(v + (c1[k] - v) * t)); }
  }
  return RAMP.at(-1)[1];
}
const flatten = l => { const d = l - 70, a = Math.abs(d); return 70 + Math.sign(d) * (a < 14 ? a * 0.15 : 14 * 0.15 + (a - 14)); };
function recolour(img) {
  const out = Buffer.from(img.data);
  for (let i = 0; i < out.length; i += 4) {
    const [r, g, b] = out.subarray(i, i + 3);
    if (Math.max(r, g, b) - Math.min(r, g, b) >= 24) continue; // coloured pixels stay
    out.set(ramp(Math.max(0, Math.min(255, flatten((r + g + b) / 3)))), i);
  }
  return { ...img, data: out };
}

// ---------- run ----------
function targets() {
  const list = [], retro = new Set(fs.readdirSync(path.join(repo, RETRO)));
  for (const f of retro) if (f.endsWith('.png') && !KEEP.has(f)) list.push({ name: f, from: `${RETRO}/${f}`, to: `${RETRO}/${f}` });
  for (const f of fs.readdirSync(path.join(repo, DATA)))
    if (f.endsWith('.png') && !KEEP.has(f) && !retro.has(f) && !EXTRA[f] && !f.startsWith('hud_glass')) list.push({ name: f, from: `${DATA}/${f}`, to: `${RETRO}/${f}` });
  for (const f of fs.readdirSync(path.join(repo, OPT))) if (f.endsWith('.png')) list.push({ name: f, from: `${OPT}/${f}`, to: `${OPT}/${f}` });
  return list;
}
const arg = k => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : null; };
const outDir = arg('--out'), sheetFile = arg('--sheet');
const sourceDir = path.join(here, 'source'), pairs = [];
for (const { name, from, to } of targets()) {
  const src = path.join(sourceDir, from);
  if (!fs.existsSync(src)) { fs.mkdirSync(path.dirname(src), { recursive: true }); fs.copyFileSync(path.join(repo, from), src); }
  const orig = readPng(fs.readFileSync(src));
  const rc = DRAW[name] ? DRAW[name]() : recolour(orig);
  if (rc.width !== orig.width || rc.height !== orig.height) throw new Error(`${name}: drew ${rc.width}x${rc.height}, retro is ${orig.width}x${orig.height}`);
  const dest = outDir ? path.join(outDir, to.startsWith(OPT) ? `options/${name}` : name) : path.join(repo, to);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.writeFileSync(dest, writePng(rc));
  pairs.push([orig, rc]);
  console.log(`${DRAW[name] ? 'draw   ' : 'recolour'} ${to}`);
}
for (const [name, draw] of Object.entries(EXTRA)) {
  const dest = outDir ? path.join(outDir, name) : path.join(repo, DATA, name); // every layout uses it
  const rc = draw(); fs.writeFileSync(dest, writePng(rc)); pairs.push([rc, rc]); console.log(`draw     ${DATA}/${name} (new)`);
}
if (sheetFile) {
  const pad = 6, sc = 2, maxW = 1400; let x = pad, y = pad, rowH = 0; const boxes = [];
  for (const [a, b] of pairs) {
    const w = Math.min(a.width, 300) * sc, h = Math.min(a.height, 220) * sc, bw = w * 2 + pad;
    if (x + bw > maxW) { x = pad; y += rowH + pad; rowH = 0; }
    boxes.push({ a, b, x, y, w, h }); x += bw + pad * 2; rowH = Math.max(rowH, h);
  }
  const W = maxW, H = y + rowH + pad, data = Buffer.alloc(W * H * 4);
  for (let i = 0; i < data.length; i += 4) data.set([90, 0, 90, 255], i);
  for (const { a, b, x, y, w, h } of boxes) for (const [im, ox] of [[a, x], [b, x + w + pad]])
    for (let py = 0; py < h; py++) for (let px = 0; px < w; px++) {
      const s = ((py / sc | 0) * im.width + (px / sc | 0)) * 4;
      if (im.data[s + 3] > 0) data.set(im.data.subarray(s, s + 4), ((y + py) * W + ox + px) * 4);
    }
  fs.writeFileSync(sheetFile, writePng({ width: W, height: H, data }));
}
