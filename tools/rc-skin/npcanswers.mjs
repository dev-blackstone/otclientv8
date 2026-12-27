// Draws data/images/game/npcicons/answer_*.png: the check, the cross and the tag above an NPC that asks something
// (modules/game_interface/npctalk.lua), and data/images/game/battle/next_target.png, the crosshair of the battle list. Three states side by side: normal, mouse over, pressed. Run: node npcanswers.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from './png.mjs';

const out = path.join(path.dirname(fileURLToPath(import.meta.url)), '../../data/images/game/npcicons');
const GOLD = [[143, 109, 36], [230, 195, 106], [110, 84, 30]], LIFT = [1, 1.3, 0.8], S = 6;

// layers from the bottom up, each {d: distance to its edge (inside < 0), c: colour, a: alpha}
function draw(name, w, h, layers) {
  const data = Buffer.alloc(w * 3 * h * 4);
  for (let s = 0; s < 3; s++) for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    let r = 0, g = 0, b = 0, a = 0;
    for (let i = 0; i < S * S; i++) {
      const px = x + (i % S + 0.5) / S, py = y + (Math.floor(i / S) + 0.5) / S;
      let c = [0, 0, 0], al = 0;
      for (const l of layers(s, px, py)) if (l.d <= 0) {
        const la = l.a ?? 1, na = la + al * (1 - la);
        c = c.map((v, k) => (l.c[k] * la + v * al * (1 - la)) / na); al = na;
      }
      r += c[0] * al; g += c[1] * al; b += c[2] * al; a += al;
    }
    const o = (y * w * 3 + s * w + x) * 4;
    if (a > 0) { data[o] = Math.min(255, r / a); data[o + 1] = Math.min(255, g / a); data[o + 2] = Math.min(255, b / a); data[o + 3] = 255 * a / (S * S); }
  }
  fs.writeFileSync(path.join(out, name), writePng({ width: w * 3, height: h, data }));
}

const seg = (x, y, [ax, ay, bx, by]) => {
  const t = Math.max(0, Math.min(1, ((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2)));
  return Math.hypot(x - ax - t * (bx - ax), y - ay - t * (by - ay));
};
const lift = (c, s) => c.map(v => v * LIFT[s]);
const SIZE = 20;  // the coordinates below are for 32
const badge = (name, colour, mark, lines) => draw(name, SIZE, SIZE, (s, sx, sy) => {
  const x = sx * 32 / SIZE, y = sy * 32 / SIZE;
  const r = Math.hypot(x - 16, y - 16), stroke = dy => Math.min(...lines.map(l => seg(x, y - dy, l))) - 2.1;
  const shade = 1.25 - (y - 4) / 24 * 0.6;  // lighter at the top
  return [{ d: r - 15.5, c: [0, 0, 0], a: 0.5 }, { d: r - 14.5, c: GOLD[s] }, { d: r - 12.8, c: [18, 16, 14] },
    { d: r - 12, c: lift(colour.map(v => v * shade), s) }, { d: stroke(1), c: [0, 0, 0], a: 0.6 }, { d: stroke(0), c: mark }];
});
badge('answer_yes.png', [58, 122, 46], [236, 245, 226], [[10, 16.5, 14.3, 20.8], [14.3, 20.8, 22, 11.5]]);
badge('answer_no.png', [140, 38, 30], [250, 230, 224], [[11.5, 11.5, 20.5, 20.5], [20.5, 11.5, 11.5, 20.5]]);

const W = 36, H = 16, pill = (x, y, inset) => seg(x, y, [H / 2, H / 2, W - H / 2, H / 2]) - H / 2 + inset;
draw('answer_tag.png', W, H, (s, x, y) => [{ d: pill(x, y, 0), c: [0, 0, 0], a: 0.5 }, { d: pill(x, y, 1), c: GOLD[s] },
  { d: pill(x, y, 2.4), c: [[33, 29, 25], [58, 49, 36], [20, 18, 16]][s] }]);

// the crosshair: ring, four ticks and a red dot on a dark square
draw('../battle/next_target.png', 20, 20, (s, x, y) => {
  const cx = Math.abs(x - 10), cy = Math.abs(y - 10), edge = Math.max(cx, cy), r = Math.hypot(cx, cy);
  const tick = Math.min(Math.max(cx - 0.8, Math.abs(cy - 5.7) - 2), Math.max(cy - 0.8, Math.abs(cx - 5.7) - 2));
  return [{ d: edge - 10, c: GOLD[s] }, { d: edge - 9, c: lift([33, 29, 25], s) }, { d: Math.abs(r - 5) - 0.75, c: lift([214, 205, 190], s) },
    { d: tick, c: lift([214, 205, 190], s) }, { d: r - 1.7, c: lift([200, 52, 40], s) }];
});
