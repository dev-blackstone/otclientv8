// Top menu icons in the stone style of the retro layout, for buttons whose icon does not fit it
// (coloured stock icons and the custom modules' icons).
//
// A top menu icon is 20x40: the button at rest (rows 0-19) and pressed or on (rows 20-39, bevel
// turned around and the glyph one pixel down and right). The stone ground and bevel are taken from
// an existing icon (options.png) with its glyph rubbed out; the glyph is drawn from the pixel maps
// below in the same flat grey as the stock glyphs.
//
//   node tools/rc-skin/icons.mjs                write the icons into the repository
//   node tools/rc-skin/icons.mjs --out <dir>    write them flat into <dir> instead
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readPng, writePng } from './png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '../..');
const TOP = 'layouts/retro/images/topbuttons';

// 14x14 glyphs, '#' = glyph. Drawn at (3,3) at rest and (4,4) pressed.
const GLYPHS = {
  // a tied coin pouch
  shop: [
    '.....####.....',
    '......##......',
    '.....####.....',
    '....#....#....',
    '...#......#...',
    '..#...##...#..',
    '.#...#..#...#.',
    '.#....#.....#.',
    '.#.....#....#.',
    '.#...#..#...#.',
    '.#....##....#.',
    '..#........#..',
    '...########...',
    '..............',
  ],
  // a heart
  healthinfo: [
    '..............',
    '..###....###..',
    '.#####..#####.',
    '##############',
    '##############',
    '##############',
    '.############.',
    '..##########..',
    '...########...',
    '....######....',
    '.....####.....',
    '......##......',
    '..............',
    '..............',
  ],
  // a hammer over an anvil
  crafting: [
    '...######.....',
    '...######.....',
    '.....##.......',
    '.....##.......',
    '.....##.......',
    '..............',
    '##########....',
    '.###########..',
    '...#######....',
    '....#####.....',
    '....#####.....',
    '...#######....',
    '..#########...',
    '..............',
  ],
  // a skill tree: one node branching into two, each with a node below
  passives: [
    '.....####.....',
    '.....####.....',
    '.....####.....',
    '......##......',
    '......##......',
    '..##########..',
    '..##......##..',
    '..##......##..',
    '.####....####.',
    '.####....####.',
    '.####....####.',
    '..##......##..',
    '.####....####.',
    '.####....####.',
  ],
  // a pickaxe: the professions (gathering and crafting trades)
  professions: [
    '...######.....',
    '.##########...',
    '##....##..##..',
    '#.....##...##.',
    '......##....#.',
    '......##......',
    '......##......',
    '......##......',
    '......##......',
    '......##......',
    '......##......',
    '......##......',
    '.....####.....',
    '..............',
  ],
  // a backpack with a flap and a pocket: the Bags window
  bags: [
    '.....####.....',
    '....#....#....',
    '..##########..',
    '.############.',
    '.#..........#.',
    '.############.',
    '.############.',
    '.###......###.',
    '.###.####.###.',
    '.###......###.',
    '.############.',
    '.############.',
    '..##########..',
    '..............',
  ],
  // quick loot: an arrow into an open chest
  quickloot: [
    '......##......',
    '......##......',
    '......##......',
    '...########...',
    '....######....',
    '.....####.....',
    '##....##....##',
    '##..........##',
    '##############',
    '#.....##.....#',
    '#.....##.....#',
    '#............#',
    '##############',
    '..............',
  ],
  // a house with a door
  houses: [
    '......##......',
    '.....####.....',
    '....##..##....',
    '...##....##...',
    '..##......##..',
    '.##........##.',
    '##..........##',
    '.#..........#.',
    '.#...####...#.',
    '.#...#..#...#.',
    '.#...#..#...#.',
    '.#...#..#...#.',
    '.#####..#####.',
    '..............',
  ],
  // the HUD layout editor: a screen split into panes
  hudlayout: [
    '##############',
    '#....#.......#',
    '#....#.......#',
    '#....#.......#',
    '######.......#',
    '#....#.......#',
    '#....#########',
    '#....#...#...#',
    '#....#...#...#',
    '##############',
    '..............',
    '..............',
    '..............',
    '..............',
  ].map((row, i, all) => all[(i + 12) % 14]),
};

// where each icon goes
const TARGETS = {
  shop: [`${TOP}/shop.png`, 'modules/z_shop_module/shop.png'],
  healthinfo: [`${TOP}/healthinfo.png`],
  crafting: ['modules/z_game_professions/crafting.png'],
  professions: ['modules/z_game_professions/professions.png'],
  bags: ['modules/game_bags/bags.png'],
  passives: ['modules/z_game_paths/paths.png'],  // the Paths window
  quickloot: [`${TOP}/quickloot.png`, 'data/images/topbuttons/quickloot.png'],
  houses: ['modules/z_game_houses/houses.png'],
  hudlayout: [`${TOP}/hudlayout.png`, 'data/images/topbuttons/hudlayout.png'],
};

function ground() {
  // options.png: the stock stone button; rub its glyph out with the stone next to it
  const src = readPng(fs.readFileSync(path.join(repo, TOP, 'options.png')));
  const img = { width: 20, height: 40, data: Buffer.from(src.data) };
  const isGlyph = (x, y) => img.data[(y * 20 + x) * 4] > 0x90;
  let glyph = null;
  for (let half = 0; half < 2; half++) {
    for (let y = 1 + half * 20; y < 19 + half * 20; y++) {
      for (let x = 1; x < 19; x++) {
        const p = (y * 20 + x) * 4;
        if (!isGlyph(x, y)) continue;
        if (!glyph) glyph = [...img.data.subarray(p, p + 4)];
        // nearest stone pixel to the left (or right) in the same row
        let sx = x - 1;
        while (sx > 0 && isGlyph(sx, y)) sx--;
        if (sx <= 0) { sx = x + 1; while (sx < 19 && isGlyph(sx, y)) sx++; }
        img.data.copyWithin(p, (y * 20 + sx) * 4, (y * 20 + sx) * 4 + 4);
      }
    }
  }
  return { img, glyph };
}

function draw(name) {
  const { img, glyph } = ground();
  const map = GLYPHS[name];
  for (const [ox, oy] of [[3, 3], [4, 24]]) {
    map.forEach((row, y) => [...row].forEach((c, x) => {
      if (c === '#') img.data.set(glyph, ((oy + y) * 20 + ox + x) * 4);
    }));
  }
  return writePng(img);
}

const args = process.argv.slice(2);
const outIdx = args.indexOf('--out');
const out = outIdx >= 0 ? path.resolve(args[outIdx + 1]) : null;
for (const name of Object.keys(GLYPHS)) {
  const png = draw(name);
  for (const target of out ? [name + '.png'] : TARGETS[name]) {
    const file = out ? path.join(out, target) : path.join(repo, target);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, png);
    console.log('wrote', path.relative(repo, file));
  }
}
