-- Bounty: the server sends three choices when a bounty is used ({action = "open", choices = [...]}); the window
-- only shows them and sends the picked index ({action = "pick", index = 1-3}); the server grants it. A chosen card
-- can be replaced ({action = "reroll", index}, answer "rerolled"): it turns over and shows the new reward. Also keeps
-- the rewards of a quest to choose from ("reward", answered with "pickReward": no reroll) and
-- the running Bounty buffs ({action = "buffs"}) for the cooldown window of game_cooldown (next to the passives). Stock clients: modal window.
local OPCODE_BOUNTY = 19
local CARD_WIDTH, CARD_GAP = 172, 8
local CARD_LIFT = 6      -- how far the chosen card rises (its margin-top in bounty.otui)
local RAY_QUALITIES = {Epic = true, Legendary = true}  -- slowly turning rays behind the item
local STAT_LINE = 14     -- height of a line of rolled stats
local TURN_TIME = 320  -- ms for one turn (front to back, or back to front)

window = nil
local selected = nil
local revealEvents = {}
local rerolls = 0       -- left for the open bounty
local isReward = false  -- the cards are the rewards of a quest, not of a bounty
local turning = nil     -- the card being replaced: {card, index, answer, waiting, timeout}
local turnEvent = nil
local rayEvent = nil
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
  removeEvent(turnEvent)
  turnEvent = nil
  if turning then
    removeEvent(turning.timeout)
    turning = nil
  end
end

function hide()
  cancelReveal()
  removeEvent(rayEvent)
  rayEvent = nil
  if window then
    window:hide()
  end
  selected = nil
end

local function send(message)
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_BOUNTY, message)
  end
end

local function updateButtons()
  local ready = selected ~= nil and not turning
  local rerollButton = window:getChildById('rerollButton')
  rerollButton:setText(tr('Reroll') .. ' (' .. rerolls .. ')')
  rerollButton:setEnabled(ready and rerolls > 0)
  window:getChildById('takeButton'):setEnabled(ready)
end

local function select(index)
  if turning then return end
  selected = index
  for i, card in ipairs(window:getChildById('cards'):getChildren()) do
    local chosen = i == index
    card:setBorderWidth(chosen and 2 or 1)
    card:setMarginTop(chosen and 0 or CARD_LIFT)
    card:getChildById('face'):getChildById('glow'):setOpacity(chosen and 1 or 0.6)
    g_effects.cancelFade(card)
    card:setOpacity(chosen and 1 or 0.7)
  end
  updateButtons()
end

function take()
  if not selected or turning then return end
  send({action = isReward and 'pickReward' or 'pick', index = selected})
  window:getChildById('takeButton'):setEnabled(false)
  window:getChildById('rerollButton'):setEnabled(false)
end

local function fillCard(card, choice)
  local color = type(choice.color) == 'string' and choice.color or '#d8d8d8'
  local face = card:getChildById('face')
  local item = face:getChildById('item')
  card:setBorderColor(color)
  for _, layer in ipairs({'shine', 'band', 'glow', 'rays', 'divider'}) do
    face:getChildById(layer):setImageColor(color)
  end
  face:getChildById('rays'):setVisible(RAY_QUALITIES[choice.quality] == true and not choice.amountOnly)
  face:getChildById('quality'):setText(tostring(choice.quality or '') .. (choice.amountOnly and ' ' .. tr('amount') or ''))
  face:getChildById('quality'):setColor(color)
  item:setItemId(tonumber(choice.itemId) or 0)
  if tonumber(choice.count) then
    item:setItemCount(tonumber(choice.count))  -- the picture of a pile, without the number
    item:setShowCount(false)
  end
  face:getChildById('title'):setText(tostring(choice.title or ''))
  face:getChildById('text'):setText(tostring(choice.text or ''))
  local stats = {}
  for _, line in ipairs(type(choice.stats) == 'table' and choice.stats or {}) do
    table.insert(stats, tostring(line))
  end
  local label = face:getChildById('stats')
  label:setText(table.concat(stats, '\n'))
  label:setColor(color)
  label:setHeight(#stats * STAT_LINE)
  card.itemTooltip = true
  card:setTooltip(type(choice.tooltip) == 'string' and choice.tooltip or nil)
end

-- the rays behind rare rewards turn once in about 20 seconds
local function turnRays()
  removeEvent(rayEvent)
  local angle = g_clock.millis() / 55 % 360
  for _, card in ipairs(window:getChildById('cards'):getChildren()) do
    local rays = card:getChildById('face'):getChildById('rays')
    if rays:isVisible() then
      rays:setRotation(angle)
    end
  end
  rayEvent = scheduleEvent(turnRays, 40)
end

-- Turning a card (reroll) --------------------------------------------------------------------------------------

-- sets how far the card is open (1 = full width, 0 = on its edge); it turns around its own middle
local function setCardWidth(card, open)
  local width = math.max(4, math.floor(CARD_WIDTH * open / 2) * 2)
  card:setWidth(width)
  card:setMarginLeft((card.index - 1) * (CARD_WIDTH + CARD_GAP) + (CARD_WIDTH - width) / 2)
end

-- turns the card to its edge, calls onEdge (which changes what it shows), turns it open again, then calls done
local function turnCard(card, onEdge, done)
  local started, edged = g_clock.millis(), false
  local function step()
    if card:isDestroyed() then return end
    local progress = (g_clock.millis() - started) / TURN_TIME
    if progress >= 0.5 and not edged then
      edged = true
      onEdge()
    end
    if progress >= 1 then
      setCardWidth(card, 1)
      turnEvent = nil
      if done then done() end
      return
    end
    setCardWidth(card, math.abs(math.cos(progress * math.pi)))
    turnEvent = scheduleEvent(step, 15)
  end
  step()
end

local function showBack(card, back)
  card:getChildById('face'):setVisible(not back)
  card:getChildById('back'):setVisible(back)
end

-- second half: shows the answer (or the old card again when the server refused)
local function revealCard()
  local card, answer = turning.card, turning.answer
  removeEvent(turning.timeout)
  turnCard(card, function()
    if answer.choice then
      fillCard(card, answer.choice)
    end
    showBack(card, false)
    if answer.choice then
      local quality = answer.choice.quality
      play((quality == 'Epic' or quality == 'Legendary') and 'bountyRare' or 'bountyCard')
    end
  end, function()
    turning = nil
    updateButtons()
  end)
end

local function answerReroll(answer)
  if not turning or turning.answer then return end
  turning.answer = answer
  if turning.waiting then  -- the back is already shown
    revealCard()
  end
end

function reroll()
  if not selected or turning or rerolls <= 0 then return end
  local card = window:getChildById('cards'):getChildByIndex(selected)
  g_effects.cancelFade(card)
  card:setOpacity(1)
  turning = {card = card, index = selected}
  updateButtons()
  send({action = 'reroll', index = selected})
  play('bountyCard')
  turnCard(card, function() showBack(card, true) end, function()
    turning.waiting = true
    if turning.answer then
      revealCard()
    else  -- no answer (connection trouble): the old card comes back
      turning.timeout = scheduleEvent(function() answerReroll({}) end, 5000)
    end
  end)
end

-- title: of the window; reward: the cards are the rewards of a quest or chest, not of a bounty
local function open(choices, left, title, reward)
  cancelReveal()
  isReward = reward == true
  window:setText(title or tr('Bounty'))
  window:getChildById('rerollButton'):setVisible(not isReward)
  window:getChildById('cards'):setWidth(#choices * (CARD_WIDTH + CARD_GAP) - CARD_GAP)
  window:getChildById('cards'):destroyChildren()
  selected = nil
  rerolls = math.max(0, math.floor(tonumber(left) or 0))
  updateButtons()
  local best = 1
  for i, choice in ipairs(choices) do
    local card = g_ui.createWidget('BountyCard', window:getChildById('cards'))
    card.index = i
    setCardWidth(card, 1)
    fillCard(card, choice)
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
  turnRays()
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
      table.insert(list, {key = buff.key, name = buff.name, text = buff.text, itemId = buff.itemId, icon = buff.icon, seconds = left,
        quality = buff.quality, source = buff.source, color = buff.color})
    end
  end
  return list
end

function buffTooltip(key)
  for _, buff in ipairs(getBuffs()) do
    if buff.key == key then
      local kind = buff.source or (buff.quality .. ' ' .. tr('Bounty buff'))  -- source: "Boss buff"
      return buff.name .. ' (' .. kind .. ')\n' .. buff.text .. '\n' .. formatLeft(buff.seconds) .. ' ' .. tr('left')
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
        quality = tostring(buff.quality or ''), source = type(buff.source) == 'string' and buff.source or nil, color = type(buff.color) == 'string' and buff.color or '#d8d8d8',
        itemId = tonumber(buff.itemId) or 0, icon = tonumber(buff.icon), endsAt = now + seconds * 1000})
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
    open(data.choices, data.rerolls, type(data.title) == 'string' and data.title or nil)
  elseif data.action == 'reward' and type(data.choices) == 'table' then
    open(data.choices, 0, tostring(data.title or ''), true)
  elseif data.action == 'rewardPicked' then
    if isReward and window:isVisible() and not data.ok and data.open then  -- no room: free some and take it again
      updateButtons()
    elseif isReward and window:isVisible() then  -- refused: the player has to talk to the NPC again
      if data.ok then play('bountyPick') end
      hide()
    end
  elseif data.action == 'picked' then
    if data.ok then
      play('bountyPick')
      hide()
    elseif window:isVisible() then
      updateButtons()
    end
  elseif data.action == 'rerolled' then
    if data.ok and turning and data.index == turning.index and type(data.choice) == 'table' then
      rerolls = math.max(0, math.floor(tonumber(data.rerolls) or 0))
      answerReroll({choice = data.choice})
    else
      answerReroll({})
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
