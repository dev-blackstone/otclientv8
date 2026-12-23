// Draws data/fonts/rc-marks-18px: the "!" and "?" above NPCs (modules/game_interface/questmarks.lua) with a dark
// outline like the creature names. White is tinted by the client, "o" is a little darker. Run: node marks-font.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from './png.mjs';

const CELL_W = 16, CELL_H = 18, COLUMNS = 16, FIRST = 32;
const GLYPHS = {
  '!': ['####', '####', '####', '####', '####', '####', '####', '.##.', '.##.', '.oo.', '....', '....', '####', '####', 'oooo'],
  '?': ['..#####..', '.#######.', '#########', '####.####', '###...###', 'ooo...###', '.....####', '....####.', '...####..', '...###...', '...ooo...', '.........', '...###...', '...###...', '...ooo...'],
};

const width = CELL_W * COLUMNS, height = CELL_H * Math.ceil((256 - FIRST) / COLUMNS);
const data = Buffer.alloc(width * height * 4);
const put = (x, y, v) => { const i = (y * width + x) * 4; data[i] = data[i + 1] = data[i + 2] = v; data[i + 3] = 255; };
for (const [char, rows] of Object.entries(GLYPHS)) {
  const index = char.charCodeAt(0) - FIRST;
  const left = (index % COLUMNS) * CELL_W + 1, top = Math.floor(index / COLUMNS) * CELL_H + 1;
  const cells = rows.flatMap((row, y) => [...row].map((c, x) => [x, y, c]).filter(([, , c]) => c !== '.'));
  for (const [x, y] of cells) for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) put(left + x + dx, top + y + dy, 0);
  for (const [x, y, c] of cells) put(left + x, top + y, c === 'o' ? 190 : 255);
}
const fonts = path.join(path.dirname(fileURLToPath(import.meta.url)), '../../data/fonts');
fs.writeFileSync(path.join(fonts, 'rc-marks-18px.png'), writePng({ width, height, data }));
fs.writeFileSync(path.join(fonts, 'rc-marks-18px.otfont'),
  `Font\n  name: rc-marks-18px\n  texture: rc-marks-18px\n  height: ${CELL_H}\n  glyph-size: ${CELL_W} ${CELL_H}\n  space-width: 3\n`);
