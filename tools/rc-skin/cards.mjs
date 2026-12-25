// Draws the reward cards of modules/game_bounty from the design tokens. The white images are tinted by the client in
// the colour of the reward (image-color), so one set serves every quality. Everything
// has its size on the card: the client tiles sliced images, and scaled ones get dark edges.
//
//   node tools/rc-skin/cards.mjs    writes modules/game_bounty/images and data/images/ui/tooltip_shine.png
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from './png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const out = path.resolve(here, '../../modules/game_bounty/images');
const T = JSON.parse(fs.readFileSync(path.join(here, 'tokens.json'), 'utf8')).color;
const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));
const mix = (a, b, t) => a.map((v, i) => Math.round(v + (b[i] - v) * t));

function image(name, width, height, at, dir = out) {
  const data = Buffer.alloc(width * height * 4);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) data.set(at(x, y), (y * width + x) * 4);
  fs.writeFileSync(path.join(dir, name + '.png'), writePng({ width, height, data }));
}
const white = a => [255, 255, 255, Math.max(0, Math.min(255, Math.round(a)))];
fs.mkdirSync(out, { recursive: true });

// Body: stone that darkens downwards, with the bevel of the client's windows.
const top = rgb(T['stone-700']), bottom = rgb(T['stone-900']);
const W = 148;  // the tall card: when a set has two rows of items
for (const [name, H] of [['card', 204], ['card_tall', 228]]) image(name, W, H, (x, y) => {
  if (x === 0 || y === 0 || x === W - 1 || y === H - 1) return [...rgb(T.edge), 255];
  if (x === 1 || y === 1) return [...rgb(T['stone-500']), 255];
  if (x === W - 2 || y === H - 2) return [12, 11, 10, 255];
  return [...mix(top, bottom, y / (H - 1)), 255];
});
// Light from above in the colour of the reward.
image('shine', W - 4, 130, (x, y) => white((1 - y / 130) ** 1.3 * 70));
// Band behind the name of the quality.
image('band', W - 4, 18, (x, y) => white(y === 0 ? 150 : y === 17 ? 120 : 85 - y * 3));
// Glow behind the item, in soft rings.
image('glow', 96, 96, (x, y) => {
  const d = Math.hypot(x - 47.5, y - 47.5) / 48;
  return white(d >= 1 ? 0 : Math.floor((1 - d) ** 1.6 * 16) / 16 * 150);
});
// Rays for the rare qualities; they turn slowly.
image('rays', 108, 108, (x, y) => {
  const dx = x - 53.5, dy = y - 53.5, d = Math.hypot(dx, dy) / 54;
  if (d >= 1 || d < 0.12) return white(0);
  const wave = Math.cos(Math.atan2(dy, dx) * 10);
  return white(Math.max(0, wave - 0.25) / 0.75 * (1 - d) * 105);
});
// Divider: a line that fades to both sides with a small diamond in the middle.
image('divider', 108, 7, (x, y) => {
  const dx = Math.abs(x - 53.5), dy = Math.abs(y - 3);
  if (dx + dy <= 3.5) return white(230);
  return white(y === 3 && dx > 6 ? (1 - dx / 54) * 190 : 0);
});
// The back of a card: a lattice of diamonds in worn gold.
image('back', 32, 32, (x, y) => {
  const a = (x + y) % 16, b = (x - y + 32) % 16, line = a === 0 || b === 0, knot = a === 0 && b === 0;
  return [...rgb(knot ? T.gold : T['gold-deep']), knot ? 170 : line ? 90 : 0];
});
// The same light for the item tooltips (corelib/ui/tooltip.otui), repeated sideways.
image('tooltip_shine', 32, 40, (x, y) => white((1 - y / 40) ** 1.3 * 60), path.resolve(here, '../../data/images/ui'));
