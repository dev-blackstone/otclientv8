-- Enchanter's prism: the server sends what can be done with an item ({action = "open", item, stats, actions, materials})
-- when the prism is used on it or it is dropped into the window ({action = "select", y, z, id}). The window only shows
-- that and names the chosen option ({action = "apply", kind, stat, slot, tier}); the server checks and charges, answers
-- "applied" and sends the new state, so the window stays open for the next step. Other clients get a modal window.
local OPCODE_RARITY = 24
local WINDOW_HEIGHT = 168     -- without the rows and the preview (rarity.otui)
local PREVIEW_HEIGHT = 44     -- at least three lines
local ROW_HEIGHT, ROW_GAP = 26, 4
local APPLY_PAUSE = 600       -- ms after an answer before the button works again: a double click must not pay twice
local COLOR_TEXT, COLOR_HINT, COLOR_MISSING = '#dfdfdf', '#a39c91', '#d9776c'

window = nil
local state = nil
local chosen = nil      -- the option of the marked row
local message = nil     -- result of the last step, shown until a row is chosen
local pauseEvent = nil
local waiting = false   -- an answer or the pause after it is still to come

local function send(data)
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_RARITY, data)
  end
end

local function play(name)
  if modules.game_sounds and modules.game_sounds.playEvent then
    modules.game_sounds.playEvent(name)
  end
end

local function capital(text)
  text = tostring(text or '')
  return text:sub(1, 1):upper() .. text:sub(2)
end

local function endPause()
  removeEvent(pauseEvent)
  pauseEvent = nil
  waiting = false
end

function hide()
  endPause()
  state, chosen, message = nil, nil, nil
  if window then
    window:hide()
  end
end

local BUTTON_TEXTS = {reroll = 'Reroll', fill = 'Fill', upgrade = 'Upgrade', absorb = 'Take off'}

local function previewText(option)
  local lines = {}
  for _, line in ipairs(type(option.lines) == 'table' and option.lines or {}) do
    table.insert(lines, capital(line))
  end
  return table.concat(lines, '\n')
end

local function update()
  local button = window:getChildById('applyButton')
  local preview = window:getChildById('preview')
  button:setText(tr(chosen and BUTTON_TEXTS[chosen.kind] or 'Upgrade'))
  button:setEnabled(chosen ~= nil and not chosen.missing and state.hasPrism and not waiting)
  for _, row in ipairs(window:getChildById('rows'):getChildren()) do
    row:setChecked(chosen ~= nil and row.option == chosen)
  end
  local text, color = '', COLOR_HINT
  if chosen then
    text = previewText(chosen)
    if chosen.missing then
      text, color = tostring(chosen.missing), COLOR_MISSING
    end
  elseif not state.hasPrism then
    text, color = tr("You need an enchanter's prism for that."), COLOR_MISSING
  elseif state.reason then
    text = tostring(state.reason)
  elseif message then
    text = message
  elseif state.item then
    text = tr('Choose what to do. Nothing is paid before you press the button.')
  else
    text = tr('Drag an item from your bags into the slot, or click the slot and pick one.')
  end
  preview:setText(text)
  preview:setColor(color)
end

local function choose(option)
  chosen = option
  update()
end

local function addRow(text, option, gain)
  local row = g_ui.createWidget('RarityRow', window:getChildById('rows'))
  row:getChildById('text'):setText(text)
  row.option = option
  local price = row:getChildById('price')
  if not option then  -- a stat that can't be rerolled
    price:hide()
    row:setEnabled(false)
    return
  end
  local shard, gem = price:getChildById('shard'), price:getChildById('gem')
  shard:setItemId(state.materials[1].id)
  if option.gem then
    gem:setItemId(option.gem)
  else
    gem:setWidth(1)
    shard:setMarginRight(0)
  end
  local amount = price:getChildById('amount')
  amount:setText((gain and '+' or '') .. tostring(option.shards))
  amount:setColor(option.missing and COLOR_MISSING or COLOR_TEXT)
  row.onClick = function() choose(option) end
end

local function show(data)
  state = data
  chosen = nil
  local item = type(data.item) == 'table' and data.item or nil
  state.item = item
  local slot = window:getChildById('slot')
  local color = item and type(item.color) == 'string' and item.color or nil
  slot:setBorderColor(color or '#57514a')
  slot:getChildById('glow'):setVisible(color ~= nil)
  slot:getChildById('glow'):setImageColor(color or '#ffffff')
  slot:getChildById('item'):setItemId(item and tonumber(item.id) or 0)
  if item then
    slot:getChildById('item'):setItemCount(tonumber(item.count) or 1)
  end
  window:getChildById('name'):setText(item and capital(item.name) or tr('No item yet'))
  window:getChildById('tier'):setText(item and (item.tier ~= '' and item.tier or tr('No rarity')) or '')
  window:getChildById('tier'):setColor(color or COLOR_HINT)

  local materials = window:getChildById('materials')
  materials:destroyChildren()
  for _, material in ipairs(data.materials) do
    local widget = g_ui.createWidget('RarityMaterial', materials)
    widget:getChildById('item'):setItemId(tonumber(material.id) or 0)
    widget:getChildById('count'):setText(tostring(material.count))
    widget:setTooltip(tr('You have %s', material.count .. ' ' .. material.name .. (material.count == 1 and '' or 's')))
  end

  local rows = window:getChildById('rows')
  rows:destroyChildren()
  for _, stat in ipairs(item and type(data.stats) == 'table' and data.stats or {}) do
    addRow(stat.reroll and tr('Reroll %s', stat.text) or capital(stat.text), stat.reroll)
    if stat.reroll and stat.key == data.selected then  -- the new stat of a reroll, ready to be rolled again
      chosen = stat.reroll
    end
  end
  local actions = item and type(data.actions) == 'table' and data.actions or {}
  for _, option in ipairs(actions) do
    if option.kind == 'fill' then  -- where the new stat will be
      addRow(tr('Fill the empty slot'), option)
    end
  end
  for _, option in ipairs(actions) do
    local absorb = option.kind == 'absorb'
    if option.kind ~= 'fill' then
      addRow(absorb and tr('Take the rarity off') or tr('Upgrade to %s', option.tier), option, absorb)
    end
  end
  local count = rows:getChildCount()
  local height = math.max(0, count * (ROW_HEIGHT + ROW_GAP) - ROW_GAP)
  rows:setHeight(height)
  -- room for the longest text of all options, so the window does not jump when another row is chosen
  local preview, room = window:getChildById('preview'), PREVIEW_HEIGHT
  for _, row in ipairs(rows:getChildren()) do
    if row.option then
      preview:setText(previewText(row.option))
      room = math.max(room, preview:getTextSize().height + 4)
    end
  end
  preview:setHeight(room)
  window:setHeight(WINDOW_HEIGHT + height + room)
  update()
  if not window:isVisible() then
    window:show()
    window:raise()
    window:focus()
  end
end

function apply()
  if not chosen or waiting or not state then return end
  waiting = true
  send({action = 'apply', kind = chosen.kind, stat = chosen.stat, slot = chosen.slot, tier = chosen.tier})
  removeEvent(pauseEvent)
  pauseEvent = scheduleEvent(function() endPause() update() end, 3000)  -- no answer (connection trouble)
  update()
end

-- the crosshair of the prism, for the item to change
function pickItem()
  if not state then return end
  local prism = g_game.findPlayerItem(tonumber(state.prism) or 0, -1)
  if prism then
    modules.game_interface.startUseWith(prism)
  end
end

local function onDropItem(self, widget, mousePos)
  local item = widget and widget.currentDragThing
  if not item or not item:isItem() then return false end
  local position = item:getPosition()
  if position.x ~= 65535 then  -- on the map
    if state then
      chosen, state.reason = nil, tr('Take the item into your bags first.')
      update()
    end
    return true
  end
  message = nil
  send({action = 'select', y = position.y, z = position.z, id = item:getId()})
  return true
end

local function onOpcode(protocol, opcode, data)
  if type(data) ~= 'table' then return end
  if data.action == 'open' and type(data.materials) == 'table' and data.materials[1] then
    if not waiting then message = nil end
    show(data)
  elseif data.action == 'applied' then
    message = tostring(data.message or '')
    if data.ok then
      play(data.kind == 'upgrade' and 'bountyRare' or 'bountyPick')
    end
    if window:isVisible() then
      waiting = true
      removeEvent(pauseEvent)
      pauseEvent = scheduleEvent(function() endPause() if state then update() end end, APPLY_PAUSE)
      if state then update() end
    end
  end
end

local function online()
  send({action = 'hello'})
end

function init()
  window = g_ui.displayUI('rarity')
  window:hide()
  window:getChildById('slot').onDrop = onDropItem
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_RARITY, onOpcode)
  connect(g_game, { onGameStart = online, onGameEnd = hide })
  if g_game.isOnline() then
    online()
  end
end

function terminate()
  disconnect(g_game, { onGameStart = online, onGameEnd = hide })
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_RARITY)
  hide()
  window:destroy()
  window = nil
end
