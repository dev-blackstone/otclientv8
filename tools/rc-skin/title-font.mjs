// Draws data/fonts/rc-title-<n>px from the design system's title font Jersey 10 (OFL, the web portal's copy) with a dark
// outline: big titles such as the welcome banner. Jersey 10 is made of squares, so every pixel is read straight from the
// outlines and stays sharp. White is tinted by the client. Run: node title-font.mjs [path to Jersey10-Regular.ttf]
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from './png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const ttf = fs.readFileSync(process.argv[2] || path.join(here, '../../../rising-continents-web/portal/static/portal/fonts/Jersey10-Regular.ttf'));
const DOT = 3;           // screen pixels per square of the font
const COLUMNS = 16, FIRST = 32, OUTLINE = 1;

const tables = {};
for (let i = 0, n = ttf.readUInt16BE(4); i < n; i++) tables[ttf.toString('latin1', 12 + i * 16, 16 + i * 16)] = ttf.readUInt32BE(20 + i * 16);
const unitsPerEm = ttf.readUInt16BE(tables.head + 18), longLoca = ttf.readInt16BE(tables.head + 50) === 1;
const loca = (g) => tables.glyf + (longLoca ? ttf.readUInt32BE(tables.loca + g * 4) : ttf.readUInt16BE(tables.loca + g * 2) * 2);

function glyphIndex(code) {
  for (let i = 0, n = ttf.readUInt16BE(tables.cmap + 2); i < n; i++) {
    const t = tables.cmap + ttf.readUInt32BE(tables.cmap + 8 + i * 8);
    if (ttf.readUInt16BE(t) !== 4) continue;
    const seg2 = ttf.readUInt16BE(t + 6);
    for (let s = 0; s < seg2; s += 2) {
      if (code > ttf.readUInt16BE(t + 14 + s)) continue;
      const start = ttf.readUInt16BE(t + 16 + seg2 + s), delta = ttf.readUInt16BE(t + 16 + seg2 * 2 + s);
      const at = t + 16 + seg2 * 3 + s, range = ttf.readUInt16BE(at);
      if (code < start) return 0;
      if (!range) return (code + delta) & 0xffff;
      const g = ttf.readUInt16BE(at + range + (code - start) * 2);
      return g && (g + delta) & 0xffff;
    }
  }
  return 0;
}

function contours(g, dx = 0, dy = 0) {
  let p = loca(g);
  if (p === loca(g + 1)) return [];
  const count = ttf.readInt16BE(p);
  p += 10;
  const out = [];
  if (count < 0) {  // composite: letters with accents
    for (let flags = 0x20; flags & 0x20;) {
      flags = ttf.readUInt16BE(p);
      const part = ttf.readUInt16BE(p + 2), words = flags & 1;
      const x = words ? ttf.readInt16BE(p + 4) : ttf.readInt8(p + 4), y = words ? ttf.readInt16BE(p + 6) : ttf.readInt8(p + 5);
      p += (words ? 8 : 6) + (flags & 8 ? 2 : flags & 0x40 ? 4 : flags & 0x80 ? 8 : 0);
      out.push(...contours(part, dx + x, dy + y));
    }
    return out;
  }
  const ends = Array.from({ length: count }, (_, i) => ttf.readUInt16BE(p + i * 2)), total = ends[count - 1] + 1;
  p += count * 2;
  p += 2 + ttf.readUInt16BE(p);
  const flags = [];
  while (flags.length < total) { const f = ttf[p++]; flags.push(f); if (f & 8) for (let r = ttf[p++]; r > 0; r--) flags.push(f); }
  const axis = (short, same, v) => flags.map((f) => {
    if (f & short) v += f & same ? ttf[p++] : -ttf[p++]; else if (!(f & same)) { v += ttf.readInt16BE(p); p += 2; }
    return v;
  });
  const xs = axis(2, 16, dx), ys = axis(4, 32, dy);
  ends.forEach((end, i) => { const from = i ? ends[i - 1] + 1 : 0; out.push(xs.slice(from, end + 1).map((x, k) => [x, ys[from + k]])); });
  return out;
}

function inside(shape, x, y) {  // non-zero winding
  let wind = 0;
  for (const points of shape) points.forEach(([ax, ay], i) => {
    const [bx, by] = points[(i + 1) % points.length];
    if ((ay <= y) !== (by <= y) && x < ax + ((y - ay) / (by - ay)) * (bx - ax)) wind += by > ay ? 1 : -1;
  });
  return wind !== 0;
}

const shapes = new Map();
for (let c = FIRST + 1; c < 256; c++) {
  if (c >= 127 && c < 161) continue;
  const g = glyphIndex(c);
  if (g) shapes.set(c, contours(g));
}
// the size of one square: the greatest common step of the capital letters
const gcd = (a, b) => (b ? gcd(b, a % b) : a);
const unit = [...'EFHLT'].flatMap((c) => shapes.get(c.charCodeAt(0)).flat()).reduce((d, [, y]) => gcd(d, Math.abs(y)), 0);
const all = [...shapes.values()].flat(2);
const top = Math.ceil(Math.max(...all.map(([, y]) => y)) / unit), bottom = Math.floor(Math.min(...all.map(([, y]) => y)) / unit);
const cols = Math.ceil(Math.max(...[...shapes.values()].map((s) => Math.max(...s.flat().map(([x]) => x)) - Math.min(...s.flat().map(([x]) => x)))) / unit);
const cellW = cols * DOT + OUTLINE * 2 + 1, cellH = (top - bottom) * DOT + OUTLINE * 2;
const width = cellW * COLUMNS, height = cellH * Math.ceil((256 - FIRST) / COLUMNS), data = Buffer.alloc(width * height * 4);
const put = (x, y, v) => { const i = (y * width + x) * 4; data[i] = data[i + 1] = data[i + 2] = v; data[i + 3] = 255; };
for (const [c, shape] of shapes) {
  const left = ((c - FIRST) % COLUMNS) * cellW + OUTLINE, upper = Math.floor((c - FIRST) / COLUMNS) * cellH + OUTLINE;
  const minX = Math.min(...shape.flat().map(([x]) => x)), cells = [];
  for (let y = 0; y < (top - bottom) * DOT; y++) for (let x = 0; x < cols * DOT; x++) {
    if (inside(shape, minX + ((x + 0.5) / DOT) * unit, (top - (y + 0.5) / DOT) * unit)) cells.push([left + x, upper + y]);
  }
  for (const [x, y] of cells) for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) put(x + dx, y + dy, 0);
  for (const [x, y] of cells) put(x, y, 255);
}
const name = `rc-title-${cellH}px`, fonts = path.join(here, '../../data/fonts');
fs.writeFileSync(path.join(fonts, `${name}.png`), writePng({ width, height, data }));
fs.writeFileSync(path.join(fonts, `${name}.otfont`),
  `Font\n  name: ${name}\n  texture: ${name}\n  height: ${cellH}\n  glyph-size: ${cellW} ${cellH}\n  space-width: ${DOT * 3}\n`);
console.log(name, { unitsPerEm, unit, top, bottom, cols, cellW, cellH });
