-- Bounty: the server sends three choices when a bounty is used ({action = "open", choices = [...]}); the window
-- only shows them and sends the picked index ({action = "pick", index = 1-3}); the server grants it. A chosen card
-- can be replaced ({action = "reroll", index}, answer "rerolled"): it turns over and shows the new reward. Also keeps
-- the rewards of a quest to choose from ("reward", answered with "pickReward": no reroll; a card can hold a set of items,
-- and with `pick` the player takes several cards) and
-- the running Bounty buffs ({action = "buffs"}) for the cooldown window of game_cooldown (next to the passives). Stock clients: modal window.
local OPCODE_BOUNTY = 19
local CARD_WIDTH, CARD_HEIGHT, CARD_GAP = 148, 204, 6
local WINDOW_MIN = 420    -- room for the hint and the buttons
local MAX_CARDS = 5
local SET_ITEM, SET_GAP, SET_ROW = 36, 2, 3  -- items of a set on a card: size, gap and how many side by side
local TALL = 24          -- how much taller cards and window are when a set has two rows
local CHOSEN_COLOR = '#e6c36a'
local CARD_LIFT = 6      -- how far the chosen card rises (its margin-top in bounty.otui)
local RAY_QUALITIES = {Epic = true, Legendary = true}  -- slowly turning rays behind the item
local STAT_LINE = 14     -- height of a line of rolled stats
local TURN_TIME = 320  -- ms for one turn (front to back, or back to front)

window = nil
local picks = {}        -- the numbers of the chosen cards, oldest first
local pickCount = 1     -- how many cards the player takes
local revealEvents = {}
local windowHeight = nil  -- as in bounty.otui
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
  picks = {}
end

local function send(message)
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_BOUNTY, message)
  end
end

local function updateButtons()
  local ready = #picks == pickCount and not turning
  local rerollButton = window:getChildById('rerollButton')
  rerollButton:setText(tr('Reroll') .. ' (' .. rerolls .. ')')
  rerollButton:setEnabled(ready and rerolls > 0)
  window:getChildById('takeButton'):setEnabled(ready)
  window:getChildById('counter'):setText(tr('%d of %d chosen', #picks, pickCount))
end

-- clicking one card too many lets go of the oldest one; with several to take, a second click lets go of a card
local function select(index)
  if turning then return end
  local old = table.find(picks, index)
  if old then
    if pickCount == 1 then return end
    table.remove(picks, old)
  else
    table.insert(picks, index)
    if #picks > pickCount then
      table.remove(picks, 1)
    end
  end
  for i, card in ipairs(window:getChildById('cards'):getChildren()) do
    local chosen = table.find(picks, i) ~= nil
    card:setBorderWidth(chosen and 2 or 1)
    card:setBorderColor(chosen and CHOSEN_COLOR or card.color)
    card:getChildById('face'):setBorderWidth(chosen and 1 or 0)  -- the colour of the rarity stays, inside the gold
    card:setMarginTop(chosen and 0 or CARD_LIFT)
    card:getChildById('face'):getChildById('glow'):setOpacity(chosen and 1 or 0.6)
    g_effects.cancelFade(card)
    card:setOpacity((chosen or #picks < pickCount) and 1 or 0.7)
  end
  updateButtons()
end

function take()
  if #picks ~= pickCount or turning then return end
  if pickCount > 1 then
    send({action = isReward and 'pickReward' or 'pick', indexes = picks})
  else
    send({action = isReward and 'pickReward' or 'pick', index = picks[1]})
  end
  window:getChildById('takeButton'):setEnabled(false)
  window:getChildById('rerollButton'):setEnabled(false)
end

-- the items of a set as small pictures, each with its own tooltip
local function fillSet(card, items)
  local panel = card:getChildById('face'):getChildById('items')
  panel:destroyChildren()
  local rows = math.ceil(#items / SET_ROW)
  local top = math.floor((panel:getHeight() - rows * (SET_ITEM + SET_GAP) + SET_GAP) / 2)
  for i, entry in ipairs(items) do
    local row = math.floor((i - 1) / SET_ROW)
    local inRow = math.min(SET_ROW, #items - row * SET_ROW)
    local left = math.floor((panel:getWidth() - inRow * (SET_ITEM + SET_GAP) + SET_GAP) / 2)
    local slot = g_ui.createWidget('BountySetItem', panel)
    slot:setMarginLeft(left + (i - 1) % SET_ROW * (SET_ITEM + SET_GAP))
    slot:setMarginTop(top + row * (SET_ITEM + SET_GAP))
    if type(entry.color) == 'string' then
      slot:setBorderColor(entry.color)
    end
    local item = slot:getChildById('item')
    item:setItemId(tonumber(entry.itemId) or 0)
    item:setItemCount(tonumber(entry.count) or 1)
    slot.itemTooltip = true
    slot:setTooltip(type(entry.tooltip) == 'string' and entry.tooltip or nil)
    slot.onClick = function() card.onClick() end
  end
end

local function fillCard(card, choice)
  local color = type(choice.color) == 'string' and choice.color or '#d8d8d8'
  local face = card:getChildById('face')
  local item = face:getChildById('item')
  face:setBorderColor(color)
  card.color = color
  card:setBorderColor(table.find(picks, card.index) and CHOSEN_COLOR or color)
  for _, layer in ipairs({'shine', 'band', 'glow', 'rays', 'divider'}) do
    face:getChildById(layer):setImageColor(color)
  end
  face:getChildById('rays'):setVisible(RAY_QUALITIES[choice.quality] == true and not choice.amountOnly)
  face:getChildById('quality'):setText(tostring(choice.quality or '') .. (choice.amountOnly and ' ' .. tr('amount') or ''))
  face:getChildById('quality'):setColor(color)
  local set = type(choice.items) == 'table' and #choice.items > 1 and choice.items or {}
  fillSet(card, set)
  face:getChildById('items'):setVisible(#set > 0)
  item:setVisible(#set == 0)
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
  if #picks == 0 or turning or rerolls <= 0 then return end
  local card = window:getChildById('cards'):getChildByIndex(picks[1])
  g_effects.cancelFade(card)
  card:setOpacity(1)
  turning = {card = card, index = picks[1]}
  updateButtons()
  send({action = 'reroll', index = picks[1]})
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

-- title: of the window; reward: the cards are the rewards of a quest or chest, not of a bounty; pick: how many
-- of them the player takes
local function open(choices, left, title, reward, pick)
  cancelReveal()
  isReward = reward == true
  while #choices > MAX_CARDS do
    table.remove(choices)
  end
  pickCount = math.max(1, math.min(#choices, math.floor(tonumber(pick) or 1)))
  window:setText(title or tr('Bounty'))
  window:getChildById('rerollButton'):setVisible(not isReward)
  local tall = false
  for _, choice in ipairs(choices) do
    tall = tall or type(choice.items) == 'table' and #choice.items > SET_ROW
  end
  if not windowHeight then
    windowHeight = window:getHeight()
  end
  window:setHeight(windowHeight + (tall and TALL or 0))
  window:getChildById('cards'):setHeight(CARD_HEIGHT + CARD_LIFT + (tall and TALL or 0))
  local width = #choices * (CARD_WIDTH + CARD_GAP) - CARD_GAP
  window:getChildById('cards'):setWidth(width)
  window:setWidth(math.max(WINDOW_MIN, width + window:getPaddingLeft() + window:getPaddingRight()))
  window:getChildById('counter'):setVisible(pickCount > 1)
  window:getChildById('hint'):setText(pickCount > 1 and tr('Choose %d of %d rewards. The others are gone once you take them.', pickCount, #choices)
    or tr('Choose one reward. The others are gone once you take one.'))
  window:getChildById('cards'):destroyChildren()
  picks = {}
  rerolls = math.max(0, math.floor(tonumber(left) or 0))
  updateButtons()
  local best = 1
  for i, choice in ipairs(choices) do
    local card = g_ui.createWidget('BountyCard', window:getChildById('cards'))
    card.index = i
    if tall then
      card:setImageSource('/modules/game_bounty/images/card_tall')
      card:setHeight(CARD_HEIGHT + TALL)
      card:getChildById('face'):getChildById('item'):setMarginTop(6 + TALL / 2)
      card:getChildById('face'):getChildById('title'):setMarginTop(5 + TALL / 2)
    end
    setCardWidth(card, 1)
    fillCard(card, choice)
    card.onClick = function() select(i) end
    if pickCount == 1 then
      card.onDoubleClick = function() select(i) take() end
    end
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
    open(data.choices, data.rerolls, type(data.title) == 'string' and data.title or nil, false, data.pick)
  elseif data.action == 'reward' and type(data.choices) == 'table' then
    open(data.choices, 0, tostring(data.title or ''), true, data.pick)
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
