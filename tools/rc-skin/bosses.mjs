// Draws the icons of the boss window (modules/z_game_bosses) as 16x16 pixel art with a dark outline.
//
//   node tools/rc-skin/bosses.mjs                writes modules/z_game_bosses/images
//   node tools/rc-skin/bosses.mjs --sheet <file> all of them six times as big on one picture, to look at
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { writePng } from './png.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const out = path.resolve(here, '../../modules/z_game_bosses/images');
// letter -> colour: g gold, G deep gold, l light, s steel, S dark steel, r red, R dark red, n green, N dark green, b blue, B dark blue, w wood, p sand, v lilac, V dark lilac
const COLORS = {
  g: '#e6c36a', G: '#8f6d24', l: '#f0e6d2', s: '#b9b4ab', S: '#7b746a', r: '#d9534a', R: '#8c2f2a',
  n: '#5fae5a', N: '#2f6b2e', b: '#5b8def', B: '#2f4f96', w: '#a8743c', p: '#dcb48a', v: '#b07ad8', V: '#6d4590',
};
const ICONS = {
  // sword in front of a shield
  knight: [
    '............ll',
    'rrrrrrrrr..lsl',
    'rRRRlRRRr.lsl.',
    'rRRRlRRRrlsl..',
    'rRRRlRRRlsl...',
    'rllllllllll...',
    'rRRRlRRlsl....',
    'rRRRlgRsl.....',
    '.rRRlggl......',
    '.rRRlGgg......',
    '..rRGwRgg.....',
    '...Gw.r.......',
    '...w..........',
  ],
  // bow with an arrow
  ranger: [
    '...nnnn.......',
    '.....nnn....ll',
    '...s...nn..sll',
    '...s....nnss..',
    '...s.....ns...',
    '...s....s.n...',
    '...s...s..nn..',
    '...s..s...nn..',
    '...s.s....n...',
    '...ss....nn...',
    '..rs....nn....',
    '.rr....nn.....',
    '.r.nnnnn......',
  ],
  // staff with a star
  mage: [
    '.........b....',
    '.........b....',
    '.......bblbb..',
    '........blb...',
    '.......bb.bb..',
    '.......w......',
    '......ww......',
    '..b..ww....b..',
    '....ww....blb.',
    '...ww......b..',
    '..ww..........',
    '.ww...b.......',
    '.w............',
  ],
  crown: [
    '..............',
    '......l.......',
    '..l...g...l...',
    '..g..ggg..g...',
    '..gg.ggg.gg...',
    '..ggggggggg...',
    '..ggrggbggr...',
    '..ggggggggg...',
    '..GGGGGGGGG...',
    '..............',
  ],
  ready: [
    '...........nn.',
    '..........nnn.',
    '.........nnn..',
    '........nnn...',
    '.nn....nnn....',
    '.nnn..nnn.....',
    '..nnnnnn......',
    '...nnnn.......',
    '....nn........',
  ],
  waiting: [
    '..ggggggggg...',
    '...s.....s....',
    '...sppppps....',
    '....sppps.....',
    '.....sps......',
    '.....sps......',
    '....s.p.s.....',
    '...s..p..s....',
    '...s.ppp.s....',
    '...sppppps....',
    '..ggggggggg...',
  ],
  remove: [
    '..............',
    '..rr.....rr...',
    '..rrr...rrr...',
    '...rrr.rrr....',
    '....rrrrr.....',
    '.....rrr......',
    '....rrrrr.....',
    '...rrr.rrr....',
    '..rrr...rrr...',
    '..rr.....rr...',
  ],
  // somebody could stand here
  empty: [
    '.....SSS......',
    '....SSSSS.....',
    '....SSSSS.....',
    '....SSSSS.....',
    '.....SSS......',
    '...SSSSSSS....',
    '..SSSSSSSSS...',
    '..SSSSSSSSS...',
    '..SS.SSS.SS...',
    '.....SSS......',
    '....SS.SS.....',
    '....SS.SS.....',
  ],
  party: [
    '.....gg.......',
    '....gggg..GG..',
    '....gggg.GGGG.',
    '.....gg..GGGG.',
    '...gggggg.GG..',
    '..gggggggGGGG.',
    '..gggggggGGGGG',
    '..gg.gg.gGG.GG',
    '.....gg...GG..',
    '....g..g.G..G.',
  ],
  friend: [
    '.....l........',
    '.....g........',
    '....ggg.......',
    'lggggggggl....',
    '..ggggggg.....',
    '...ggggg......',
    '..gggGggg.....',
    '..gG...Gg.....',
    '.G.......G....',
  ],
  health: [
    '..rrr...rrr...',
    '.rllrr.rrrrr..',
    '.rlrrrrrrrrr..',
    '.rrrrrrrrrrR..',
    '..rrrrrrrrR...',
    '...rrrrrrR....',
    '....rrrrR.....',
    '.....rrR......',
    '......R.......',
  ],
  experience: [
    '......b.......',
    '.....blb......',
    '....bllbb.....',
    '...bllbbbB....',
    '..bbbbbbbBB...',
    '...bbbbbBB....',
    '....bbbBB.....',
    '.....bBB......',
    '......B.......',
  ],
  time: [
    '....sssss.....',
    '...sllllls....',
    '..sllllllls...',
    '.slllSllllls..',
    '.slllSllllls..',
    '.slllSSSllls..',
    '.slllllllllS..',
    '..sllllllls...',
    '...sllllls....',
    '....sssss.....',
  ],
  players: [
    '....sss.......',
    '...sssss......',
    '...sssss......',
    '....sss.......',
    '..sssssss.....',
    '.sssssssss....',
    '.sssssssss....',
    '.ss.sss.ss....',
    '....sss.......',
    '...ss.ss......',
  ],
  loot: [
    '...wwwwwwww...',
    '..wwwwwwwwww..',
    '.wwwwwwwwwwww.',
    '.GGGGGggGGGGG.',
    '.wwwwwggwwwww.',
    '.wwwwwllwwwww.',
    '.wwwwwwwwwwww.',
    '.wwwwwwwwwwww.',
    '.GGGGGGGGGGGG.',
  ],
  // a horned skull: how strong the boss gets
  level: [
    '.G.........G..',
    '.GG.......GG..',
    '.GGlllllllGG..',
    '..Glllllllg...',
    '..lllllllll...',
    '..lRRlllRRl...',
    '..lRRlllRRl...',
    '..llllSllll...',
    '...lllllll....',
    '...lSlSlSl....',
    '....l.l.l.....',
  ],
  // a flag: the level this boss is made for
  recommended: [
    '..G...........',
    '..Gggggg......',
    '..Ggggggggg...',
    '..Gggggggg....',
    '..Gggggg......',
    '..Gggggggg....',
    '..Ggggggggg...',
    '..G...........',
    '..G...........',
    '..G...........',
    '.GGG..........',
  ],
  damage: [
    '...rr.........',
    '...rrr........',
    '..rrgrr..r....',
    '..rggrr.rr....',
    '.rrgggrrrr....',
    '.rgglggrgrr...',
    '.rglllggggr...',
    '.rglllllggr...',
    '..rglllggr....',
    '...rrrrrr.....',
  ],
  // loot rate: a stack of coins
  rate: [
    '......gggg....',
    '.....gllllg...',
    '.....GggggG...',
    '.gggg.GGGG....',
    'glllgggggg....',
    'GggggGllllg...',
    '.GGGGGggggG...',
    'gllllgGGGG....',
    'GggggGgggg....',
    '.GGGGGggggG...',
    '......GGGG....',
  ],
  // rarity rate: a cut gem
  rarity: [
    '..............',
    '...vvvvvvv....',
    '..vlvvVvvVv...',
    '.vlvvVVVvvVv..',
    '.VVVVVVVVVVV..',
    '..vvvVVVvvV...',
    '...vvvVvvV....',
    '....vvVvV.....',
    '.....vVV......',
    '......V.......',
  ],
};
const SIZE = 16;
const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));

function draw(rows) {
  const w = Math.max(...rows.map(r => r.replace(/\.+$/, '').length));
  const left = Math.min(...rows.filter(r => /[^.]/.test(r)).map(r => r.search(/[^.]/)));
  const ox = Math.floor((SIZE - (w - left)) / 2) - left, oy = Math.floor((SIZE - rows.length) / 2);
  const at = (x, y) => COLORS[(rows[y - oy] || '')[x - ox]];
  const data = Buffer.alloc(SIZE * SIZE * 4);
  for (let y = 0; y < SIZE; y++) for (let x = 0; x < SIZE; x++) {
    const color = at(x, y);
    if (color) data.set([...rgb(color), 255], (y * SIZE + x) * 4);
    else if (at(x - 1, y) || at(x + 1, y) || at(x, y - 1) || at(x, y + 1)) data.set([7, 6, 5, 200], (y * SIZE + x) * 4);
  }
  return data;
}

const sheet = process.argv.indexOf('--sheet');
const names = Object.keys(ICONS);
if (sheet > 0) {
  const Z = 6, width = names.length * (SIZE + 2) * Z, height = SIZE * Z, data = Buffer.alloc(width * height * 4);
  for (let i = 0; i < data.length; i += 4) data.set([32, 30, 27, 255], i);
  names.forEach((name, n) => {
    const icon = draw(ICONS[name]);
    for (let y = 0; y < height; y++) for (let x = 0; x < SIZE * Z; x++) {
      const p = (Math.floor(y / Z) * SIZE + Math.floor(x / Z)) * 4;
      if (icon[p + 3]) data.set([icon[p], icon[p + 1], icon[p + 2], 255], (y * width + n * (SIZE + 2) * Z + x) * 4);
    }
  });
  fs.writeFileSync(process.argv[sheet + 1], writePng({ width, height, data }));
} else {
  fs.mkdirSync(out, { recursive: true });
  for (const name of names) fs.writeFileSync(path.join(out, name + '.png'), writePng({ width: SIZE, height: SIZE, data: draw(ICONS[name]) }));
  console.log('wrote', names.length, 'icons to', path.relative(process.cwd(), out));
}
