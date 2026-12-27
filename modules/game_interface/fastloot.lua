-- Quick loot (server: data/lib/custom/functions/fast_loot.lua, extended opcode 20). Not a classic auto loot: the
-- server takes only valuables, creature products, gold and bounties from the player's corpses and says what it
-- took; equipment, food and everything else stays in the corpse. Triggers: Alt+click on a corpse, "Quick loot" in
-- its menu, and a key for all corpses around you. Stock clients use !loot.
-- Ignore list: items the character leaves in the corpse. The server keeps it and says what can be ignored; an item's
-- menu adds or removes it, the window (ignoredloot.otui) shows them all. Stock clients use !loot ignore / ignored.
local OPCODE_FAST_LOOT = 20
local QUICK_LOOT_KEY = "Quick loot around you (valuables, products, gold, bounties)"

local IGNORE_LIST_KEY = "Quick loot ignore list"
local IGNORE_ERRORS = {
  [1] = "Quick loot does not take this item.",
  [2] = "Your quick loot ignore list is full.",
}

local ignoredWindow = nil
local ignoredButton = nil  -- opens the window, with the game buttons
local ignoredItems = {}  -- {id = client item id, name = name, desc = look text}, sorted by the server
local ignoredMax = 0     -- 0 until the server answered: no ignore list on this server
local lootable = {}      -- client item id -> true: what quick loot takes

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

-- Loots what lies there, and opens the container when the server found nothing to loot: a bag, a corpse with only
-- equipment left, one too far away or of another player.
local openInstead = nil
function quickLootOrOpen(thing)
  local position = thing:getPosition()
  openInstead = {id = thing:getId(), position = position}
  send({action = 'loot', x = position.x, y = position.y, z = position.z, quiet = true})
end

local function openClicked()
  local clicked = openInstead
  openInstead = nil
  local tile = clicked and g_map.getTile(clicked.position)
  local thing = tile and tile:getTopUseThing()
  if thing and thing:getId() == clicked.id and thing:isContainer() then g_game.open(thing) end
end

-- chests stand in the way, corpses and bags do not
local function isWalkable(item)
  return not g_things.getThingType(item:getId(), ThingCategoryItem):isNotWalkable()
end

-- option "Quick loot with a right-click": a plain right-click on a corpse on the map loots it instead of opening it.
-- Chests and boxes (not walkable) are never asked for.
function isLootClick(keyboardModifiers, mouseButton, useThing, attackCreature, creatureThing)
  if keyboardModifiers ~= KeyboardNoModifier or mouseButton ~= MouseRightButton or g_mouse.isPressed(MouseLeftButton) then
    return false
  end
  local player = g_game.getLocalPlayer()
  if (attackCreature and attackCreature ~= player) or (creatureThing and creatureThing ~= player) then return false end
  return modules.client_options.getOption('quickLootRightClick') and useThing ~= nil and useThing:isItem()
    and useThing:isContainer() and isWalkable(useThing) and useThing:getPosition().x ~= 0xffff
end

function quickLootAround()
  if g_game.isOnline() and not Keybind.areActionsBlocked() then
    send({action = 'loot'})
  end
end

function hasIgnoredLoot()
  return ignoredMax > 0
end

local function isIgnored(id)
  for _, entry in ipairs(ignoredItems) do
    if entry.id == id then return true end
  end
  return false
end

function setLootIgnored(id, ignore)
  send({action = 'ignore', id = id, on = ignore})
end

-- the menu entries of an item quick loot takes, or that is on the ignore list; at a corpse at least the list
function addIgnoredLootOptions(menu, thing, atCorpse)
  if not hasIgnoredLoot() then return end
  local id = thing and thing:isItem() and thing:getId() or 0
  local ignored = isIgnored(id)
  if not ignored and not lootable[id] and not atCorpse then return end
  menu:addSeparator()
  if ignored then
    menu:addOption(tr('Take with quick loot again'), function() setLootIgnored(id, false) end)
  elseif lootable[id] then
    menu:addOption(tr('Ignore in quick loot'), function() setLootIgnored(id, true) end)
  end
  menu:addOption(tr('Quick loot ignore list'), showIgnoredLoot)
end

-- shows only the items whose name has the text of the search field in it
local function filterIgnoredRows()
  local text = ignoredWindow:getChildById('search'):getText():trim():lower()
  local shown = 0
  for _, row in ipairs(ignoredWindow:getChildById('list'):getChildren()) do
    local matches = row:getChildById('name'):getText():lower():find(text, 1, true) ~= nil
    row:setVisible(matches)
    if matches then shown = shown + 1 end
  end
  local empty = ignoredWindow:getChildById('empty')
  empty:setVisible(shown == 0)
  empty:setText(#ignoredItems == 0
    and tr('The list is empty.\nRight-click an item and choose\n"Ignore in quick loot" to add it.')
    or tr('No ignored item has this name.'))
end

function searchIgnoredLoot()
  if not ignoredWindow then return end
  filterIgnoredRows()
  ignoredWindow:getChildById('listScroll'):setValue(0)
end

local function updateIgnoredWindow()
  if not ignoredWindow then return end
  local list = ignoredWindow:getChildById('list')
  local scroll = ignoredWindow:getChildById('listScroll')
  local offset = scroll:getValue()
  list:destroyChildren()
  for _, entry in ipairs(ignoredItems) do
    local row = g_ui.createWidget('IgnoredLootRow', list)
    row:getChildById('item'):setItemId(entry.id)
    row:getChildById('name'):setText(entry.name)
    row.itemTooltip = true
    row:setTooltip(entry.desc)
    row:getChildById('takeButton').onClick = function() setLootIgnored(entry.id, false) end
  end
  filterIgnoredRows()
  ignoredWindow:getChildById('count'):setText(tr('%d of %d items', #ignoredItems, ignoredMax))
  addEvent(function()
    if not scroll:isDestroyed() then scroll:setValue(math.min(offset, scroll:getMaximum())) end
  end)
end

function hideIgnoredLoot()
  if ignoredWindow then
    ignoredWindow:destroy()
    ignoredWindow = nil
  end
  if ignoredButton then ignoredButton:setOn(false) end
end

function showIgnoredLoot()
  if not g_game.isOnline() then return end
  if not hasIgnoredLoot() then
    modules.game_textmessage.displayFailureMessage(tr('This server has no quick loot ignore list.'))
    return
  end
  if not ignoredWindow then
    ignoredWindow = g_ui.createWidget('IgnoredLootWindow', rootWidget)
  end
  updateIgnoredWindow()
  if ignoredButton then ignoredButton:setOn(true) end
  ignoredWindow:raise()
  ignoredWindow:focus()
end

local function toggleIgnoredLoot()
  if ignoredWindow then hideIgnoredLoot() else showIgnoredLoot() end
end

local function onIgnoredLoot(data)
  if type(data.items) ~= 'table' then return end
  ignoredMax = tonumber(data.max) or 0
  ignoredItems = {}
  for _, entry in ipairs(data.items) do
    if type(entry) == 'table' and tonumber(entry.id) then
      table.insert(ignoredItems, {id = tonumber(entry.id), name = tostring(entry.name or ''),
        desc = type(entry.desc) == 'string' and entry.desc or nil})
    end
  end
  if type(data.lootable) == 'table' then
    lootable = {}
    for _, id in ipairs(data.lootable) do
      lootable[id] = true
    end
  end
  local err = IGNORE_ERRORS[tonumber(data.code) or 0]
  if err and modules.game_textmessage then
    modules.game_textmessage.displayFailureMessage(tr(err))
  end
  updateIgnoredWindow()
end

local function resetIgnoredLoot()
  hideIgnoredLoot()
  ignoredItems, ignoredMax, lootable = {}, 0, {}
end

local function requestIgnoredLoot()
  resetIgnoredLoot()
  send({action = 'list'})
end

local function onFastLootOpcode(protocol, opcode, data)
  if type(data) == 'table' and data.action == 'ignored' then
    onIgnoredLoot(data)
    return
  end
  if type(data) ~= 'table' or data.action ~= 'looted' then return end
  if (tonumber(data.count) or 0) == 0 then
    openClicked()
  else
    openInstead = nil
    if modules.game_sounds and modules.game_sounds.playEvent then
      modules.game_sounds.playEvent('quickLoot')
    end
  end
end

function fastLootInit()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_FAST_LOOT, onFastLootOpcode)
  Keybind.new("Misc", QUICK_LOOT_KEY, "Alt+L", "")
  Keybind.bind("Misc", QUICK_LOOT_KEY, {{ type = KEY_DOWN, callback = quickLootAround }}, gameRootPanel)
  Keybind.new("Misc", IGNORE_LIST_KEY, "", "")
  Keybind.bind("Misc", IGNORE_LIST_KEY, {{ type = KEY_DOWN, callback = toggleIgnoredLoot }}, gameRootPanel)
  g_ui.importStyle('ignoredloot')
  ignoredButton = modules.client_topmenu.addRightGameToggleButton('quickLootButton', tr('Quick loot ignore list'),
    '/images/topbuttons/quickloot', toggleIgnoredLoot, false, 20)
  ignoredButton.tooltipKey = 'Misc|' .. IGNORE_LIST_KEY
  connect(g_game, { onGameStart = requestIgnoredLoot, onGameEnd = resetIgnoredLoot })
  if g_game.isOnline() then requestIgnoredLoot() end
end

function fastLootTerminate()
  disconnect(g_game, { onGameStart = requestIgnoredLoot, onGameEnd = resetIgnoredLoot })
  resetIgnoredLoot()
  if not ignoredButton:isDestroyed() then ignoredButton:destroy() end   -- the top menu may be gone already on exit
  ignoredButton = nil
  Keybind.delete("Misc", IGNORE_LIST_KEY)
  Keybind.delete("Misc", QUICK_LOOT_KEY)
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_FAST_LOOT)
end
