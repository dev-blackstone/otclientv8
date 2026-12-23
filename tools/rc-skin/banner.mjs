// Draws data/images/ui/banner.png, the band behind the banner at the top of the screen (modules/game_textmessage/
// banner.lua): dark glass that fades out to both sides between two gold lines. Slice borders: 6 px top and bottom, so
// the band grows with its text. Run: node banner.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from './png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const { color } = JSON.parse(fs.readFileSync(path.join(here, 'tokens.json')));
const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
const W = 480, H = 40, data = Buffer.alloc(W * H * 4);
const put = (x, y, c, a) => data.set([...c, Math.round(255 * Math.max(0, Math.min(1, a)))], (y * W + x) * 4);
const abyss = rgb(color.abyss), gold = rgb(color.gold), deep = rgb(color['gold-deep']), edge = rgb(color.edge);
for (let x = 0; x < W; x++) {
  const side = Math.min(x, W - 1 - x) / (W / 2);          // 0 at the ends, 1 in the middle
  const band = Math.min(1, side / 0.45), line = Math.min(1, side / 0.8);
  for (let y = 2; y < H - 2; y++) put(x, y, abyss, 0.82 * band);
  for (const [y, c, a] of [[1, edge, band], [2, gold, line], [3, deep, line * 0.7], [H - 4, deep, line * 0.7], [H - 3, gold, line], [H - 2, edge, band]]) put(x, y, c, a);
}
// a small diamond in the middle of each line
for (const middle of [2, H - 3]) for (let dy = -2; dy <= 2; dy++) for (let dx = -3; dx <= 2; dx++) {
  const far = Math.abs(dx + 0.5) - 0.5 + Math.abs(dy);
  if (middle + dy >= 0 && middle + dy < H && far <= 2) put(W / 2 + dx, middle + dy, far === 2 ? edge : gold, 1);
}
fs.writeFileSync(path.join(here, '../../data/images/ui/banner.png'), writePng({ width: W, height: H, data }));
