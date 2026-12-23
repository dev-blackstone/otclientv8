-- Quick loot (server: data/lib/custom/functions/fast_loot.lua, extended opcode 20). Not a classic auto loot: the
-- server takes only valuables, creature products, gold and bounties from the player's corpses and says what it
-- took; equipment, food and everything else stays in the corpse. Triggers: Alt+click on a corpse, "Quick loot" in
-- its menu, and a key for all corpses around you. Stock clients use !loot.
local OPCODE_FAST_LOOT = 20
local QUICK_LOOT_KEY = "Quick loot around you (valuables, products, gold, bounties)"

local function send(data)
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_FAST_LOOT, data)
  end
end

-- a corpse (an open-able container) lies on this map tile
function hasCorpseAt(position)
  if not position or position.x == 0xffff then return false end
  local tile = g_map.getTile(position)
  if not tile then return false end
  for _, item in ipairs(tile:getItems()) do
    if item:isContainer() then return true end
  end
  return false
end

function quickLootAt(position)
  send({action = 'loot', x = position.x, y = position.y, z = position.z})
end

function quickLootAround()
  if g_game.isOnline() then
    send({action = 'loot'})
  end
end

local function onFastLootOpcode(protocol, opcode, data)
  if type(data) == 'table' and data.action == 'looted' and tonumber(data.count) and tonumber(data.count) > 0 then
    if modules.game_sounds and modules.game_sounds.playEvent then
      modules.game_sounds.playEvent('quickLoot')
    end
  end
end

function fastLootInit()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_FAST_LOOT, onFastLootOpcode)
  Keybind.new("Misc", QUICK_LOOT_KEY, "Alt+L", "")
  Keybind.bind("Misc", QUICK_LOOT_KEY, {{ type = KEY_DOWN, callback = quickLootAround }}, gameRootPanel)
end

function fastLootTerminate()
  Keybind.delete("Misc", QUICK_LOOT_KEY)
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_FAST_LOOT)
end
