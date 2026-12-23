-- Coloured loot messages (opcode 21, server data/lib/custom/functions/loot_colors.lua). The server sends, right
-- before a loot message, its text and the parts to colour with their category. The message itself still comes as
-- plain text; the screen label and the console lines that show it get the parts coloured. Parts that cannot be
-- found stay in the message colour.

local OPCODE_LOOT_COLORS = 21
local KEEP_MS = 3000   -- the screen, the Server Log and the Loot channel all show the same text shortly after

-- four muted colours that fit the game's warm look, not more, and grey for everything else (user, 2026-12-23)
LOOT_CATEGORY_COLORS = {
  rarity    = '#c9b2ea',  -- any rarity tier
  equipment = '#b0c8e0',  -- steel blue
  valuable  = '#ecd07c',  -- gems, gold, bounties
  product   = '#dcb48a',  -- creature products
  other     = '#bdbdbd',  -- everything else: grey
}

local pending = {}   -- message text -> {parts = {...}, time = ms}

local function prune()
  local now = g_clock.millis()
  for text, entry in pairs(pending) do
    if now - entry.time > KEEP_MS then
      pending[text] = nil
    end
  end
end

local function onLootColors(protocol, opcode, data)
  if type(data) ~= 'table' or data.action ~= 'colors' or type(data.text) ~= 'string' or type(data.parts) ~= 'table' then
    return
  end
  prune()
  local parts = {}
  for _, part in ipairs(data.parts) do
    if type(part) == 'table' and type(part.t) == 'string' and #part.t > 0 and LOOT_CATEGORY_COLORS[part.c] then
      table.insert(parts, {t = part.t, color = LOOT_CATEGORY_COLORS[part.c]})
    end
  end
  if #parts > 0 then
    pending[data.text] = {parts = parts, time = g_clock.millis()}
  end
  if type(data.monster) == 'string' then   -- a monster's drop: the hunt analyzer counts it (game_analyzer)
    signalcall(g_game.onLootDrop, data.monster, data.parts)
  end
end

-- the coloured form of `text` (for setColoredText), or nil when the server sent no colours for it; `text` may
-- start with a console timestamp
function getLootColoredText(text, defaultColor)
  if type(text) ~= 'string' or not next(pending) then
    return nil
  end
  local entry, offset
  for key, value in pairs(pending) do
    if #text >= #key and text:sub(-#key) == key then
      entry, offset = value, #text - #key
      break
    end
  end
  if not entry then
    return nil
  end
  defaultColor = type(defaultColor) == 'string' and defaultColor or '#ffffff'
  -- the items come after the first ':' ("Loot of a wolf: ..."), so a monster name is never coloured
  local start = (text:find(':', offset + 1, true) or offset) + 1
  local ranges = {}
  for _, part in ipairs(entry.parts) do
    local from = start
    while true do
      local s, e = text:find(part.t, from, true)
      if not s then
        break
      end
      local free = true
      for _, r in ipairs(ranges) do
        if s <= r[2] and e >= r[1] then
          free = false
          break
        end
      end
      if free then
        table.insert(ranges, {s, e, part.color})
        break
      end
      from = s + 1
    end
  end
  if #ranges == 0 then
    return nil
  end
  table.sort(ranges, function(a, b) return a[1] < b[1] end)
  local result, pos = {}, 1
  for _, r in ipairs(ranges) do
    if r[1] > pos then
      table.insert(result, text:sub(pos, r[1] - 1))
      table.insert(result, defaultColor)
    end
    table.insert(result, text:sub(r[1], r[2]))
    table.insert(result, r[3])
    pos = r[2] + 1
  end
  if pos <= #text then
    table.insert(result, text:sub(pos))
    table.insert(result, defaultColor)
  end
  return result
end

local function online()
  pending = {}
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_LOOT_COLORS, {action = 'hello'})
  end
end

function lootColorsInit()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_LOOT_COLORS, onLootColors)
  connect(g_game, { onGameStart = online })
  if g_game.isOnline() then
    online()
  end
end

function lootColorsTerminate()
  disconnect(g_game, { onGameStart = online })
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_LOOT_COLORS)
  pending = {}
end
