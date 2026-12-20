// HD sprites without redrawing: upscales every 32x32 sprite of a Tibia.spr to 64x64 with a
// pixel-art scaler and writes an OTCv8 HD sprite pack (.cwm: one PNG per sprite id).
//
//   node tools/hd-sprites/build.mjs --algo xbr|scale2x|nearest --out <file.cwm> [--spr <Tibia.spr>]
//   node tools/hd-sprites/build.mjs --sheet <png> --ids 1,2,3 | --sample <n> [--zoom 2] [--per-row 3]   comparison sheet
//
// Algorithms: nearest (plain 2x), scale2x (EPX: sharp, keeps the pixel look, rounds stairs),
// xbr (2xBR level 1: detects edges over a 5x5 window and blends along them, smoother).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from '../rc-skin/png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '../..');
const arg = (k, d) => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : d; };

// ---------- .spr reader (extended, no alpha channel: protocol 10.98) ----------
export function openSpr(file) {
  const fd = fs.openSync(file, 'r'), head = Buffer.alloc(8);
  fs.readSync(fd, head, 0, 8, 0);
  const count = head.readUInt32LE(4), offsets = Buffer.alloc(count * 4);
  fs.readSync(fd, offsets, 0, count * 4, 8);
  const buf = Buffer.alloc(32 * 32 * 3 * 2 + 1024);
  return {
    count,
    get(id) { // RGBA 32x32 or null
      const at = offsets.readUInt32LE((id - 1) * 4);
      if (!at) return null;
      fs.readSync(fd, buf, 0, 5, at);
      const size = buf.readUInt16LE(3);
      fs.readSync(fd, buf, 0, size, at + 5);
      const px = new Uint8Array(32 * 32 * 4);
      let r = 0, w = 0;
      while (r < size && w < px.length) {
        const skip = buf.readUInt16LE(r), n = buf.readUInt16LE(r + 2); r += 4; w += skip * 4;
        for (let i = 0; i < n && w < px.length; i++) { px[w] = buf[r]; px[w + 1] = buf[r + 1]; px[w + 2] = buf[r + 2]; px[w + 3] = 255; r += 3; w += 4; }
      }
      return px;
    },
  };
}

// ---------- scalers: 32x32 RGBA in, 64x64 RGBA out ----------
const S = 32;
const at = (p, x, y) => { x = x < 0 ? 0 : x >= S ? S - 1 : x; y = y < 0 ? 0 : y >= S ? S - 1 : y; return (y * S + x) * 4; };
const key = (p, i) => p[i + 3] ? (p[i] << 16 | p[i + 1] << 8 | p[i + 2]) + 1 : 0; // 0 = transparent
function put(o, x, y, p, i) { const j = (y * 64 + x) * 4; o[j] = p[i]; o[j + 1] = p[i + 1]; o[j + 2] = p[i + 2]; o[j + 3] = p[i + 3]; }

function nearest(p) {
  const o = new Uint8Array(64 * 64 * 4);
  for (let y = 0; y < S; y++) for (let x = 0; x < S; x++) { const i = at(p, x, y); put(o, 2 * x, 2 * y, p, i); put(o, 2 * x + 1, 2 * y, p, i); put(o, 2 * x, 2 * y + 1, p, i); put(o, 2 * x + 1, 2 * y + 1, p, i); }
  return o;
}

function scale2x(p) {
  const o = new Uint8Array(64 * 64 * 4);
  for (let y = 0; y < S; y++) for (let x = 0; x < S; x++) {
    const e = at(p, x, y), b = at(p, x, y - 1), d = at(p, x - 1, y), f = at(p, x + 1, y), h = at(p, x, y + 1);
    const B = key(p, b), D = key(p, d), F = key(p, f), H = key(p, h);
    let e0 = e, e1 = e, e2 = e, e3 = e;
    if (B !== H && D !== F) {
      if (D === B) e0 = d; if (B === F) e1 = f; if (D === H) e2 = d; if (H === F) e3 = f;
    }
    put(o, 2 * x, 2 * y, p, e0); put(o, 2 * x + 1, 2 * y, p, e1); put(o, 2 * x, 2 * y + 1, p, e2); put(o, 2 * x + 1, 2 * y + 1, p, e3);
  }
  return o;
}

// colour distance in YUV (+ alpha), as the xBR shaders weigh it
function dist(p, i, j) {
  const r = p[i] - p[j], g = p[i + 1] - p[j + 1], b = p[i + 2] - p[j + 2];
  const yy = Math.abs(0.299 * r + 0.587 * g + 0.114 * b), u = Math.abs(-0.169 * r - 0.331 * g + 0.5 * b), v = Math.abs(0.5 * r - 0.419 * g - 0.081 * b);
  return 48 * yy + 7 * u + 6 * v + 48 * Math.abs(p[i + 3] - p[j + 3]);
}
function xbr(p) {
  const o = nearest(p);
  for (let y = 0; y < S; y++) for (let x = 0; x < S; x++) {
    for (const [sx, sy] of [[1, 1], [-1, 1], [1, -1], [-1, -1]]) { // the four output corners, by reflection
      const g = (dx, dy) => at(p, x + dx * sx, y + dy * sy);
      const E = g(0, 0), F = g(1, 0), H = g(0, 1), I = g(1, 1), C = g(1, -1), G = g(-1, 1), D = g(-1, 0), B = g(0, -1);
      const F4 = g(2, 0), H5 = g(0, 2), I4 = g(2, 1), I5 = g(1, 2);
      if (key(p, E) === key(p, F) || key(p, E) === key(p, H)) continue;
      const e = dist(p, E, C) + dist(p, E, G) + dist(p, I, F4) + dist(p, I, H5) + 4 * dist(p, H, F);
      const i = dist(p, H, D) + dist(p, H, I5) + dist(p, F, I4) + dist(p, F, B) + 4 * dist(p, E, I);
      if (e >= i) continue;
      const px = dist(p, E, F) <= dist(p, E, H) ? F : H;
      const ox = 2 * x + (sx > 0 ? 1 : 0), oy = 2 * y + (sy > 0 ? 1 : 0), j = (oy * 64 + ox) * 4;
      // 50 % blend, alpha-aware so edges against transparency stay clean
      const a0 = p[E + 3], a1 = p[px + 3], a = (a0 + a1) / 2;
      for (let k = 0; k < 3; k++) o[j + k] = a ? Math.round((p[E + k] * a0 + p[px + k] * a1) / (a0 + a1)) : 0;
      o[j + 3] = Math.round(a);
    }
  }
  return o;
}
export const ALGOS = { nearest, scale2x, xbr };

// ---------- .cwm writer: u8 version 1, u16 sprite size, u32 n, n x (u32 offset, u32 size, u16 len + id), PNG data ----------
function writeCwm(file, entries) {
  const meta = [], blobs = []; let off = 0;
  for (const [id, png] of entries) {
    const name = Buffer.from(String(id)), m = Buffer.alloc(10 + name.length);
    m.writeUInt32LE(off, 0); m.writeUInt32LE(png.length, 4); m.writeUInt16LE(name.length, 8); name.copy(m, 10);
    meta.push(m); blobs.push(png); off += png.length;
  }
  const head = Buffer.alloc(7); head[0] = 1; head.writeUInt16LE(64, 1); head.writeUInt32LE(entries.length, 3);
  const fd = fs.openSync(file, 'w');
  for (const b of [head, ...meta, ...blobs]) fs.writeSync(fd, b);
  fs.closeSync(fd);
}

// ---------- run ----------
const spr = openSpr(arg('--spr', path.join(repo, 'data/things/1098/Tibia.spr')));
const out = arg('--out'), sheet = arg('--sheet');
if (out) {
  const algo = ALGOS[arg('--algo', 'xbr')], entries = [], t = Date.now();
  for (let id = 1; id <= spr.count; id++) {
    const p = spr.get(id);
    if (!p) continue;
    entries.push([id, writePng({ width: 64, height: 64, data: Buffer.from(algo(p).buffer) })]);
    if (id % 50000 === 0) console.log(`${id}/${spr.count} ${((Date.now() - t) / 1000) | 0}s`);
  }
  writeCwm(out, entries);
  console.log(`wrote ${entries.length} sprites to ${out} (${(fs.statSync(out).size / 1048576).toFixed(0)} MB) in ${((Date.now() - t) / 1000) | 0}s`);
}
if (sheet) {
  let ids = (arg('--ids') || '').split(',').filter(Boolean).map(Number);
  if (!ids.length) { const n = +arg('--sample', 40); for (let k = 0; ids.length < n; k++) { const id = 1 + ((k * 7919) % spr.count); if (spr.get(id)) ids.push(id); } }
  const names = ['nearest', 'scale2x', 'xbr'], cell = 64 * +arg('--zoom', 2), gap = 6, cols = 3, perRow = +arg('--per-row', 3);
  const W = perRow * (cols * cell + (cols - 1) * 2 + gap * 3), rows = Math.ceil(ids.length / perRow), H = rows * (cell + gap) + gap;
  const data = Buffer.alloc(W * H * 4); for (let i = 0; i < data.length; i += 4) data.set([40, 38, 34, 255], i);
  ids.forEach((id, n) => {
    const p = spr.get(id), bx = (n % perRow) * (cols * cell + (cols - 1) * 2 + gap * 3) + gap, by = Math.floor(n / perRow) * (cell + gap) + gap;
    names.forEach((a, c) => {
      const img = ALGOS[a](p), ox = bx + c * (cell + 2);
      for (let y = 0; y < cell; y++) for (let x = 0; x < cell; x++) {
        const s = ((y * 64 / cell | 0) * 64 + (x * 64 / cell | 0)) * 4, d = ((by + y) * W + ox + x) * 4, al = img[s + 3] / 255;
        const bg = ((x >> 3) + (y >> 3)) & 1 ? 70 : 55;
        for (let k = 0; k < 3; k++) data[d + k] = Math.round(img[s + k] * al + bg * (1 - al));
        data[d + 3] = 255;
      }
    });
  });
  fs.writeFileSync(sheet, writePng({ width: W, height: H, data }));
  console.log(`sheet: ${ids.length} sprites, columns nearest | scale2x | xbr`);
}
