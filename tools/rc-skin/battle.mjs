// The "hide summons" filter icon of the battle list (data/images/game/battle/battle_summons.png), in
// the style of its neighbours: the figure of the NPC filter, with the summon mask (creaturetype/
// summon_own.png) in grey instead of the speech bubble.
//
// A battle icon is 20x80: off, on, off + hover, on + hover. "On" is pressed in: one pixel lower.
//
//   node tools/rc-skin/battle.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readPng, writePng } from './png.mjs';

const images = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../data/images/game');
const img = readPng(fs.readFileSync(path.join(images, 'battle/battle_npcs.png')));
const mask = readPng(fs.readFileSync(path.join(images, 'creaturetype/summon_own.png')));
const at = (x, y) => (y * img.width + x) * 4;
const grey = (x, y, v) => img.data.set([v, v, v, 255], at(x, y));

for (let state = 0; state < 4; state++) {
  const top = state * 20 + (state % 2);
  const light = img.data[at(12, top + 3)] / 221, outline = img.data[at(11, top + 2)];
  // rub out the speech bubble with the ground above it
  for (let y = top + 2; y < top + 10; y++) {
    for (let x = 10; x < 18; x++) img.data.copyWithin(at(x, y), at(x, top + 1), at(x, top + 1) + 4);
  }
  for (let y = 0; y < mask.height; y++) {
    for (let x = 0; x < mask.width; x++) {
      const p = (y * mask.width + x) * 4;
      if (!mask.data[p + 3]) continue;
      const v = Math.max(mask.data[p], mask.data[p + 1], mask.data[p + 2]);
      grey(8 + x, top + 1 + y, v ? Math.min(255, Math.round(v * light)) : outline);
    }
  }
}
fs.writeFileSync(path.join(images, 'battle/battle_summons.png'), writePng(img));
console.log('wrote data/images/game/battle/battle_summons.png');
