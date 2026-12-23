-- Bounty: the server sends three choices when a bounty is used ({action = "open", choices = [...]}); the window
-- only shows them and sends the picked index ({action = "pick", index = 1-3}); the server grants it. Also keeps
-- the running Bounty buffs ({action = "buffs"}) for the cooldown window of game_cooldown (next to the passives). Stock clients: modal window.
local OPCODE_BOUNTY = 19

window = nil
local selected = nil
local revealEvents = {}
buffs = {}          -- {key, name, text, seconds, itemId, endsAt (g_clock.millis)}
local buffEvent = nil

local function play(name)
  if modules.game_sounds and modules.game_sounds.playEvent then
    modules.game_sounds.playEvent(name)
  end
end

local function cancelReveal()
  for _, event in ipairs(revealEvents) do
    removeEvent(event)
  end
  revealEvents = {}
end

function hide()
  cancelReveal()
  if window then
    window:hide()
  end
  selected = nil
end

local function select(index)
  selected = index
  for i, card in ipairs(window:getChildById('cards'):getChildren()) do
    card:setOn(i == index)
    card:setBorderWidth(i == index and 3 or 2)
  end
  window:getChildById('takeButton'):setEnabled(index ~= nil)
end

function take()
  if not selected then return end
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_BOUNTY, {action = 'pick', index = selected})
  end
  window:getChildById('takeButton'):setEnabled(false)
end

local function open(choices)
  cancelReveal()
  window:getChildById('cards'):destroyChildren()
  selected = nil
  window:getChildById('takeButton'):setEnabled(false)
  local best = 1
  for i, choice in ipairs(choices) do
    local card = g_ui.createWidget('BountyCard', window:getChildById('cards'))
    local color = type(choice.color) == 'string' and choice.color or '#d8d8d8'
    card:setBorderColor(color)
    card:getChildById('quality'):setText(tostring(choice.quality or ''))
    card:getChildById('quality'):setColor(color)
    card:getChildById('item'):setItemId(tonumber(choice.itemId) or 0)
    if tonumber(choice.count) then
      card:getChildById('item'):setItemCount(tonumber(choice.count))  -- the picture of a pile, without the number
      card:getChildById('item'):setShowCount(false)
    end
    card:getChildById('title'):setText(tostring(choice.title or ''))
    card:getChildById('text'):setText(tostring(choice.text or ''))
    card.onClick = function() select(i) end
    card.onDoubleClick = function() select(i) take() end
    if choice.quality == 'Legendary' then best = math.max(best, 3)
    elseif choice.quality == 'Epic' then best = math.max(best, 2) end
    -- the cards turn up one after another
    table.insert(revealEvents, scheduleEvent(function()
      if card:isDestroyed() then return end
      g_effects.fadeIn(card, 250)
      play(i == #choices and best >= 2 and 'bountyRare' or 'bountyCard')
    end, 150 + (i - 1) * 260))
  end
  window:show()
  window:raise()
  window:focus()
  play('bountyOpen')
end

-- Buffs ----------------------------------------------------------------------------------------------------------

local function formatLeft(seconds)
  if seconds >= 3600 then
    return string.format('%dh %02dm', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
  elseif seconds >= 60 then
    return string.format('%dm %02ds', math.floor(seconds / 60), seconds % 60)
  end
  return seconds .. 's'
end

-- running buffs with their seconds left now
function getBuffs()
  local now = g_clock.millis()
  local list = {}
  for _, buff in ipairs(buffs) do
    local left = math.floor((buff.endsAt - now) / 1000)
    if left > 0 then
      table.insert(list, {key = buff.key, name = buff.name, text = buff.text, itemId = buff.itemId, seconds = left,
        quality = buff.quality, color = buff.color})
    end
  end
  return list
end

function buffTooltip(key)
  for _, buff in ipairs(getBuffs()) do
    if buff.key == key then
      return buff.name .. ' (' .. buff.quality .. ' ' .. tr('Bounty buff') .. ')\n' .. buff.text .. '\n' .. formatLeft(buff.seconds) .. ' ' .. tr('left')
    end
  end
  return ''
end

local function refreshStrip()
  if modules.game_cooldown and modules.game_cooldown.refreshBountyBuffs then
    modules.game_cooldown.refreshBountyBuffs()
  end
end

local function setBuffs(list)
  buffs = {}
  local now = g_clock.millis()
  local soonest = nil
  for _, buff in ipairs(type(list) == 'table' and list or {}) do
    local seconds = tonumber(buff.seconds)
    if type(buff.key) == 'string' and seconds and seconds > 0 then
      table.insert(buffs, {key = buff.key, name = tostring(buff.name or buff.key), text = tostring(buff.text or ''),
        quality = tostring(buff.quality or ''), color = type(buff.color) == 'string' and buff.color or '#b06ee6',
        itemId = tonumber(buff.itemId) or 0, endsAt = now + seconds * 1000})
      soonest = math.min(soonest or seconds, seconds)
    end
  end
  removeEvent(buffEvent)
  buffEvent = nil
  if soonest then
    -- take the icon away when the first buff ends
    buffEvent = scheduleEvent(function() setBuffs(getBuffs()) end, soonest * 1000 + 200)
  end
  refreshStrip()
end

-- Opcode -----------------------------------------------------------------------------------------------------------

local function onOpcode(protocol, opcode, data)
  if type(data) ~= 'table' then return end
  if data.action == 'open' and type(data.choices) == 'table' then
    open(data.choices)
  elseif data.action == 'picked' then
    if data.ok then
      play('bountyPick')
      hide()
    elseif window:isVisible() then
      window:getChildById('takeButton'):setEnabled(selected ~= nil)
    end
  elseif data.action == 'buffs' then
    setBuffs(data.buffs)
  end
end

local function online()
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_BOUNTY, {action = 'hello'})
  end
end

local function offline()
  hide()
  setBuffs({})
end

function init()
  window = g_ui.displayUI('bounty')
  window:hide()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_BOUNTY, onOpcode)
  connect(g_game, { onGameStart = online, onGameEnd = offline })
  if g_game.isOnline() then
    online()
  end
end

function terminate()
  disconnect(g_game, { onGameStart = online, onGameEnd = offline })
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_BOUNTY)
  removeEvent(buffEvent)
  cancelReveal()
  window:destroy()
  window = nil
end
