-- Lever bosses (opcode 28): the leader puts players of the waiting room on the places of the group, everybody else says "Ready".
-- The server (data/lib/custom/functions/boss_runs.lua) checks everything, the window only asks. The lever and !boss open it;
-- other clients get the same as modal windows.

BOSSES_OPCODE = 28

local COLOR = { gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', bad = '#e05a4e' }
local CLASSES = {
  { class = 'Knight', id = 'knights', title = 'Knights', color = '#d9534a' },  -- colours as in the Paths window
  { class = 'Ranger', id = 'rangers', title = 'Rangers', color = '#5fae5a' },
  { class = 'Mage', id = 'mages', title = 'Mages', color = '#5b8def' },
}
local CLASS_COLOR = {}
for _, group in ipairs(CLASSES) do CLASS_COLOR[group.class] = group.color end
local IMAGES = '/modules/z_game_bosses/images/'
local BOSS_LIGHT = '#d9743a'  -- ember behind the boss
local RATES = {
  { id = 'loot', icon = 'rate', title = 'Loot rate', boost = 'boss loot' },
  { id = 'rarity', icon = 'rarity', title = 'Rarity rate', boost = 'rarity' },
}

window = nil

local state = nil       -- the last answer of the server, see validState
local fight = nil       -- level of the boss, rates and drops for the group as it is now, see validFight
local items = {}        -- what the drops of `fight` point to
local selected = nil    -- number of the place the next player goes to
local tab = 'players'
local animationEvent = nil
local message, messageEvent = nil, nil  -- why the last click did nothing

----------------------------------------------------------------------------------------------------
-- Module

function stage(id)
  return window:getChildById('stage'):getChildById(id)
end

function init()
  connect(g_game, { onEnterGame = online, onGameEnd = offline })
  window = g_ui.displayUI('bosses')
  window:hide()
  for _, group in ipairs(CLASSES) do
    local column = window:recursiveGetChildById(group.id)
    column:getChildById('title'):setText(tr(group.title))
    column:getChildById('icon'):setImageSource(IMAGES .. group.class:lower())
    column:getChildById('band'):setBackgroundColor(group.color .. '55')
  end
  for _, id in ipairs({ 'level', 'health', 'damage', 'experience', 'recommended', 'time' }) do
    stage(id):getChildById('icon'):setImageSource(IMAGES .. id)
  end
  for _, rate in ipairs(RATES) do
    local card = window:recursiveGetChildById(rate.id .. 'Rate')
    card:getChildById('icon'):setImageSource(IMAGES .. rate.icon)
    card:getChildById('title'):setText(tr(rate.title))
  end
  stage('light'):setImageColor(BOSS_LIGHT)
  stage('rays'):setImageColor(BOSS_LIGHT)
  stage('glow'):setImageColor(BOSS_LIGHT)
  for id, tabInfo in pairs({ playersTab = { 'players', tr('Players in this room') }, lootTab = { 'loot', tr('Loot') } }) do
    window:getChildById(id):getChildById('icon'):setImageSource(IMAGES .. tabInfo[1])
    window:getChildById(id):getChildById('text'):setText(tabInfo[2])
  end
  if g_game.isOnline() then
    online()
  end
end

function terminate()
  if g_game.isOnline() then
    offline()
  end
  hide()
  disconnect(g_game, { onEnterGame = online, onGameEnd = offline })
  window:destroy()
  window = nil
end

local function send(data)
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(BOSSES_OPCODE, data)
  end
end

function online()
  ProtocolGame.registerExtendedJSONOpcode(BOSSES_OPCODE, onExtendedOpcode)
  send({ action = 'hello' })  -- the lever opens this window instead of modal windows
end

function offline()
  ProtocolGame.unregisterExtendedJSONOpcode(BOSSES_OPCODE, onExtendedOpcode)
  hide()
end

-- Closes only the window; the group stays until somebody leaves it, !boss shows it again
function hide()
  state, fight, selected = nil, nil, nil
  items = {}
  showMessage()
  removeEvent(animationEvent)
  animationEvent = nil
  g_effects.cancelFade(window)
  window:getChildById('places'):destroyChildren()
  window:hide()
end

function showMessage(text)
  removeEvent(messageEvent)
  message = text
  messageEvent = text and scheduleEvent(function() showMessage() end, 6000) or nil
  refreshStatus()
end

----------------------------------------------------------------------------------------------------
-- The group

local function firstEmptyPlace()
  for index, place in ipairs(state.places) do
    if not place.player then
      return index
    end
  end
end

local function placeOf(playerId)
  for index, place in ipairs(state.places) do
    if place.player and place.player.id == playerId then
      return index
    end
  end
end

local function selectPlace(index)
  selected = index
  refresh()
end

local function choosePlayer(entry)
  local index = selected or firstEmptyPlace()
  if not index then
    showMessage(tr('Choose a place first.'))
  elseif placeOf(entry.id) ~= index then
    send({ action = 'place', place = index, player = entry.id })
    selected = nil
  end
end

local function describe(entry)
  return entry.vocation .. ' ' .. entry.level
end

-- What just changed on a place lights up for a moment
local function flash(row, color)
  local light = row:getChildById('flash')
  light:setBackgroundColor(color)
  removeEvent(light.fadeEvent)
  light:setOpacity(0.45)
  local started = g_clock.millis()
  local function fade()
    if light:isDestroyed() then return end
    local left = 1 - (g_clock.millis() - started) / 600
    light:setOpacity(math.max(0, 0.45 * left))
    light.fadeEvent = left > 0 and scheduleEvent(fade, 30) or nil
  end
  fade()
end

local function refreshPlaces()
  local list = window:getChildById('places')
  local fresh = list:getChildCount() ~= #state.places  -- the rows stay, so that only what changed moves
  if fresh then
    list:destroyChildren()
  end
  local target = state.lead and (selected or firstEmptyPlace())
  for index, place in ipairs(state.places) do
    local row = list:getChildByIndex(index) or g_ui.createWidget('BossPlace', list)
    local player = place.player
    local figure, status = row:getChildById('figure'), row:getChildById('status')
    local creature = figure:getChildById('creature')
    local color = player and CLASS_COLOR[player.class] or '#57514a'
    row:getChildById('label'):setText(place.label)
    row:setOn(index == target)
    row:getChildById('frame'):setVisible(index == target)
    row:getChildById('tint'):setBackgroundColor(color)
    row:getChildById('glow'):setVisible(player ~= nil)
    row:getChildById('glow'):setImageColor(color)
    figure:setBorderColor(color)
    figure:getChildById('empty'):setVisible(not player)
    creature:setVisible(player ~= nil)
    status:setVisible(player ~= nil)
    if player then
      if type(player.outfit) == 'table' then
        creature:setOutfit(player.outfit)
      end
      row:getChildById('name'):setText(player.name)
      row:getChildById('name'):setColor('#f0e6d2')
      row:getChildById('detail'):setText(describe(player))
      status:setImageSource(IMAGES .. (player.leader and 'crown' or player.ready and 'ready' or 'waiting'))
      status:setTooltip(player.leader and tr('Leads the group') or player.ready and tr('Ready') or tr('Has not answered yet'))
      if not fresh and row.playerId ~= player.id then
        flash(row, color)
      elseif not fresh and player.ready and not row.ready then
        flash(row, COLOR.good)
      end
    else
      row:getChildById('name'):setText(tr('Empty'))
      row:getChildById('name'):setColor(COLOR.dim)
      row:getChildById('detail'):setText(state.lead and index == target and tr('Click on a player') or '')
    end
    row.playerId, row.ready = player and player.id, player and player.ready
    row.waiting = player ~= nil and not player.ready
    local kick = row:getChildById('kick')
    kick:setVisible(state.lead and player ~= nil and not player.leader)
    kick.onClick = function() send({ action = 'kick', place = index }) end
    row.onClick = state.lead and function() selectPlace(index) end or nil
  end
end

-- Long names end in dots; the tooltip shows them in full
local function setName(label, text, width)
  label:setText(text)
  while label:getTextSize().width > width and #text > 1 do
    text = text:sub(1, -2)
    label:setText(text .. '...')
  end
end

local function refreshPlayers()
  for _, group in ipairs(CLASSES) do
    local column = window:recursiveGetChildById(group.id)
    local list = column:getChildById('list')
    local scrollBar = column:getChildById('scrollBar')
    local scroll = scrollBar:getValue()
    list:destroyChildren()
    for _, entry in ipairs(state.players or {}) do
      if entry.class == group.class then
        local row = g_ui.createWidget('BossPlayer', list)
        local index = placeOf(entry.id)
        local name, detail, tag, creature = row:getChildById('name'), row:getChildById('detail'), row:getChildById('tag'), row:getChildById('creature')
        if type(entry.outfit) == 'table' then
          creature:setOutfit(entry.outfit)
        end
        setName(name, entry.name, 94)  -- up to the mark on the right
        name:setColor(entry.obstacle and COLOR.dim or index and COLOR.gold or COLOR.ink)
        detail:setText(entry.obstacle or describe(entry))
        detail:setColor(entry.obstacle and COLOR.bad or COLOR.dim)
        local icon = entry.id == state.you and 'crown' or entry.tag == 'party' and 'party' or entry.tag == 'friend' and 'friend'
        tag:setVisible(icon and true or false)
        if icon then
          tag:setImageSource(IMAGES .. icon)
        end
        local lines = { entry.name .. ', ' .. describe(entry) }
        if entry.id == state.you then lines[#lines + 1] = tr('You lead the group')
        elseif entry.tag == 'party' then lines[#lines + 1] = tr('In your party')
        elseif entry.tag == 'friend' then lines[#lines + 1] = tr('On your friend list') end
        if index then lines[#lines + 1] = tr('Place: %s', state.places[index].label) end
        if entry.obstacle then lines[#lines + 1] = tr('Cannot come: %s', entry.obstacle) end
        row:setTooltip(table.concat(lines, '\n'))
        row:setOpacity(entry.obstacle and 0.6 or 1)
        row.onClick = not entry.obstacle and function() choosePlayer(entry) end or nil
      end
    end
    local count = list:getChildCount()
    column:getChildById('count'):setText(count > 0 and count or '')
    column:getChildById('empty'):setVisible(count == 0)
    column:getChildById('emptyIcon'):setVisible(count == 0)
    scrollBar:setVisible(count * 44 > list:getHeight())
    scheduleEvent(function()
      if not scrollBar:isDestroyed() then scrollBar:setValue(scroll) end
    end, 1)
  end
end

function selectTab(name)
  tab = name
  refresh()
end

function refreshStatus()
  local label = window:getChildById('status')
  local text, color, icon = '', COLOR.good, 'ready'
  if message then
    text, color, icon = message, COLOR.bad, 'remove'
  elseif state then
    local count, ready = 0, 0
    for _, place in ipairs(state.places) do
      if place.player then
        count = count + 1
        ready = ready + (place.player.ready and 1 or 0)
      end
    end
    if state.starting then
      text, icon = tr('The room is being prepared...'), 'waiting'
    elseif ready < count then
      text, color = tr('%d of %d ready', ready, count), COLOR.gold
      icon = 'waiting'
    elseif count > 1 then
      text = state.lead and tr('Everybody is ready.') or tr('Everybody is ready. %s starts the fight.', state.leader)
    end
  end
  label:setText(text)
  label:setColor(color)
  local statusIcon = window:getChildById('statusIcon')
  statusIcon:setVisible(text ~= '')
  statusIcon:setImageSource(IMAGES .. icon)
end

function refresh()
  if not state then
    return
  end
  local me = state.places[placeOf(state.you) or 0]
  local ready = me and me.player.ready
  local alone = true
  for _, place in ipairs(state.places) do
    alone = alone and (not place.player or place.player.leader)
  end

  stage('name'):setText(state.boss)
  refreshIntro()
  setFact('time', tr('%d minutes', state.minutes))
  stage('rule'):setText(tr('Until these %d minutes are over nobody of you can fight this boss again, win or lose.', state.minutes))

  refreshPlaces()
  local showPlayers = state.lead and tab == 'players'
  window:getChildById('playersTab'):setVisible(state.lead)
  window:getChildById('playersTab'):setOn(showPlayers)
  window:getChildById('lootTab'):setVisible(state.lead)
  window:getChildById('lootTab'):setOn(not showPlayers)
  window:getChildById('lootPanel'):setMarginTop(state.lead and 6 or -26)  -- without tabs up to the first place
  window:getChildById('playersPanel'):setVisible(showPlayers)
  window:getChildById('lootPanel'):setVisible(not showPlayers)
  if showPlayers then
    refreshPlayers()
  end

  local main, leave = window:getChildById('mainButton'), window:getChildById('leaveButton')
  leave:setText(state.lead and tr('End group') or ready and tr('Leave') or tr('Not now'))
  leave:setEnabled(not state.starting)
  if state.lead then
    main:setText(alone and tr('Start alone') or tr('Start'))
    main:setEnabled(state.canStart and not state.starting)
  else
    main:setText(tr('Ready'))
    main:setEnabled(not ready and not state.starting)
  end
  refreshStatus()
end

function pressMain()
  if state then
    send({ action = state.lead and 'start' or 'ready' })
  end
end

function pressLeave()
  send({ action = 'leave' })
  hide()
end

----------------------------------------------------------------------------------------------------
-- What to expect: strength of the boss, rates and drops (action "fight")

function setFact(id, text, color)
  local fact = stage(id)
  local label = fact:getChildById('text')
  label:setText(text)
  label:setColor(color or '#f0e6d2')
  fact:setWidth(label:getTextSize().width + 21)
end

local function number(value, digits)
  local text = string.format('%.' .. (digits or 2) .. 'f', value)
  return text:find('.', 1, true) and (text:gsub('%.?0+$', '')) or text
end

local function percent(value)
  return number(value, value >= 10 and 0 or value >= 1 and 1 or 2) .. '%'
end

local function timeLeft(seconds)
  local minutes = math.ceil(seconds / 60)
  return minutes >= 60 and string.format('%dh %02dm', math.floor(minutes / 60), minutes % 60) or tr('%d min', minutes)
end

-- The parts that make up the own rate, those that change nothing are left out
local function rateParts(parts)
  local lines = {}
  for _, part in ipairs(parts) do
    local factor = tonumber(part[2])
    if factor and math.abs(factor - 1) >= 0.005 then
      lines[#lines + 1] = part[1] .. ': x' .. number(factor)
    end
  end
  return lines
end

local function ownRateText(id, rate)
  local lines
  if id == 'loot' then
    lines = rateParts({
      { tr('General rate'), rate.general }, { tr('Size of your group (%d)', fight.players), rate.size }, { tr('Levels of your group'), rate.group },
      { tr('Levels of your group are far apart'), rate.gap },
      { tr('You are below the average of your group'), rate.member }, { tr('Your luck (bounty, bags)'), rate.luck },
    })
  else
    local pvp = tonumber(rate.pvp) or 0
    lines = rateParts({ { tr('General rate'), rate.general } })
    if pvp > 0 then
      lines[#lines + 1] = tr('Not in peaceful mode') .. ': +' .. number(pvp)
    end
    for _, line in ipairs(rateParts({ { tr('Your level against this boss'), rate.strength }, { tr('Stronger players carry you'), rate.gap }, { tr('Your bonuses'), rate.luck } })) do
      lines[#lines + 1] = line
    end
  end
  if #lines == 0 then
    lines[1] = tr('Nothing changes it at the moment.')
  end
  table.insert(lines, 1, tr('Your rate: x%s', number(rate.own)))
  return table.concat(lines, '\n')
end

-- The two cards above the drops. A running store boost turns its card golden and shows the bonus and the time left.
function refreshRates()
  local now = os.time()
  fight.nextMinute = now + 60
  for _, info in ipairs(RATES) do
    local rate, card = fight[info.id], window:recursiveGetChildById(info.id .. 'Rate')
    local left = rate.endsAt and rate.endsAt - now or 0
    local boosted = left > 0
    card:setOn(boosted)
    card:getChildById('light'):setVisible(boosted)
    local badge = card:getChildById('badge')
    badge:setVisible(boosted)
    if boosted then
      badge:setText(tr('+%d%% boost, %s left', math.floor(rate.boost * 100 + 0.5), timeLeft(left)))
      fight.nextMinute = math.min(fight.nextMinute, now + (left - 1) % 60 + 1)
    end
    local general, own = card:getChildById('general'), card:getChildById('own')
    general:setText('x' .. number(rate.general))
    general:setColor(boosted and COLOR.gold or COLOR.ink)
    own:setText('x' .. number(rate.own))
    own:setColor(rate.own > rate.general + 0.005 and COLOR.good or rate.own < rate.general - 0.005 and COLOR.bad or COLOR.ink)
    local tooltip = ownRateText(info.id, rate)
    if boosted then
      tooltip = tr('The %s boost of the store is active for everybody: +%d%%', info.boost, math.floor(rate.boost * 100 + 0.5)) .. '\n\n' .. tooltip
    end
    card:setTooltip(tooltip)
  end
end

local function rarityText(drop)
  local tiers = type(fight.rarity.tiers) == 'table' and fight.rarity.tiers or {}
  local total = 0
  for i = 1, 3 do total = total + (tonumber(tiers[i]) or 0) end
  local lines = { tr('If this is the item of your bag that can become rare:') }
  if total > 0 then
    for i, name in ipairs({ tr('Rare'), tr('Epic'), tr('Legendary') }) do
      lines[#lines + 1] = name .. ': ' .. percent(drop.rarityOwn * tiers[i] / total)
    end
  end
  lines[#lines + 1] = tr('General: %s', percent(drop.rarityBase))
  return table.concat(lines, '\n')
end

local function refreshDrops()
  local list, scrollBar = window:recursiveGetChildById('dropList'), window:recursiveGetChildById('dropScrollBar')
  local scroll = scrollBar:getValue()
  list:destroyChildren()
  for _, drop in ipairs(fight.drops) do
    local entry = type(drop) == 'table' and items[drop.item]
    if type(entry) == 'table' and type(drop.base) == 'number' and type(drop.own) == 'number' then
      local row = g_ui.createWidget('BossDrop', list)
      row:getChildById('item'):setItemId(tonumber(entry.id) or 0)
      row:getChildById('name'):setText(tostring(entry.name))
      local min, max = tonumber(drop.min) or 1, tonumber(drop.max) or 1
      row:getChildById('amount'):setText(min < max and min .. '-' .. max or max > 1 and max or '')
      row:getChildById('general'):setText(percent(drop.base))
      row:getChildById('own'):setText(percent(drop.own))
      row:getChildById('own'):setColor(drop.own > drop.base + 0.005 and COLOR.good or drop.own < drop.base - 0.005 and COLOR.bad or COLOR.ink)
      row:getChildById('bar'):setWidth(math.max(1, math.floor((list:getWidth() - 16) * math.min(100, drop.own) / 100)))
      local rarity = row:getChildById('rarity')
      local rare = type(drop.rarityOwn) == 'number' and type(drop.rarityBase) == 'number'
      rarity:setText(rare and percent(drop.rarityOwn) or '-')
      rarity:setColor(rare and '#4a90e2' or '#57514a')
      rarity:setTooltip(rare and rarityText(drop) or tr('This item has no rarities.'))
      row.itemTooltip = true
      row:setTooltip(type(entry.desc) == 'string' and entry.desc or nil)
    end
  end
  scheduleEvent(function()
    if not scrollBar:isDestroyed() then scrollBar:setValue(scroll) end
  end, 1)
end

-- What to do now, or a warning when strong players take a weak one along
function refreshIntro()
  local gap = fight and tonumber(fight.loot.gap) or 1
  if gap < 1 then
    stage('intro'):setText(tr('The levels of the group are far apart: the highest one counts more, loot rate x%s for everybody.', number(gap)))
  elseif state then
    stage('intro'):setText(state.lead and tr('Put players of this room on the places. You can start when everybody is ready.')
      or tr('%s wants to fight this boss with you.', state.leader))
  end
  stage('intro'):setColor(gap < 1 and COLOR.bad or COLOR.ink)
end

function refreshFight()
  local weak = fight.average < fight.recommended
  setFact('recommended', tr('Recommended level %d', fight.recommended), weak and COLOR.bad or COLOR.good)
  stage('recommended'):setTooltip(tr('This boss is made for level %d. Your group: level %d on average.', fight.recommended, fight.average) .. '\n'
    .. tr('Lower and smaller groups find more, too strong ones much less.'))
  setFact('level', tr('Level %d', fight.level))
  setFact('health', tr('%s hitpoints', comma_value(fight.health)))
  setFact('damage', tr('+%d%% damage', fight.moreDamage))
  stage('level'):setTooltip(tr('About this strong with the group as it is now (%d of you).', fight.players) .. '\n'
    .. tr('It grows with every player and with levels above the recommended one.'))
  stage('health'):setTooltip(tr('+%d%% because of its level', fight.moreHealth))
  refreshIntro()
  refreshRates()
  refreshDrops()
end

----------------------------------------------------------------------------------------------------
-- Answers of the server

local FIGHT_NUMBERS = { 'recommended', 'average', 'players', 'level', 'health', 'moreHealth', 'moreDamage' }
local RATE_NUMBERS = { 'general', 'own', 'boost' }

function validFight(data)
  for _, key in ipairs(FIGHT_NUMBERS) do
    if type(data[key]) ~= 'number' then return false end
  end
  for _, rate in ipairs(RATES) do
    if type(data[rate.id]) ~= 'table' then return false end
    for _, key in ipairs(RATE_NUMBERS) do
      if type(data[rate.id][key]) ~= 'number' then return false end
    end
  end
  return type(data.drops) == 'table'
end

local function validState(data)
  if type(data.boss) ~= 'string' or type(data.places) ~= 'table' or type(data.minutes) ~= 'number' or type(data.you) ~= 'number' then
    return false
  end
  return data.players == nil or type(data.players) == 'table'
end

local function setStage(data)
  local boss = type(data.monsters) == 'table' and data.monsters[1]
  if type(boss) ~= 'table' then
    return
  end
  if type(boss.outfit) == 'table' then
    stage('creature'):setOutfit(boss.outfit)
  end
  setFact('health', comma_value(tonumber(boss.health) or 0))  -- until the forecast comes
  setFact('experience', tr('%s experience', comma_value(tonumber(boss.experience) or 0)))
end

-- Everything that moves by itself, only while the window is open
local function animate()
  local now = g_clock.millis()
  local breath = 0.5 + 0.5 * math.sin(now / 320)
  stage('rays'):setRotation(now / 70 % 360)
  stage('glow'):setOpacity(0.7 + 0.3 * breath)
  for _, row in ipairs(window:getChildById('places'):getChildren()) do
    row:getChildById('frame'):setOpacity(0.45 + 0.55 * breath)
    row:getChildById('status'):setOpacity(row.waiting and 0.4 + 0.6 * breath or 1)
  end
  for _, rate in ipairs(RATES) do
    window:recursiveGetChildById(rate.id .. 'Rate'):getChildById('light'):setOpacity(0.35 + 0.35 * breath)
  end
  if fight and os.time() >= fight.nextMinute then
    refreshRates()
  end
  local main = window:getChildById('mainButton')
  window:getChildById('mainGlow'):setOpacity(state and main:isEnabled() and 0.7 * breath or 0)
  animationEvent = scheduleEvent(animate, 40)
end

function onExtendedOpcode(protocol, code, data)
  if type(data) ~= 'table' then
    return
  end
  if data.action == 'open' then
    hide()
    tab = 'players'
    items = type(data.items) == 'table' and data.items or {}
    setStage(data)
    window:show()
    window:raise()
    window:focus()
    g_effects.fadeIn(window, 200)
    animate()
  elseif data.action == 'state' then
    if window:isVisible() and validState(data) then
      state = data
      refresh()
    end
  elseif data.action == 'fight' then
    if window:isVisible() and validFight(data) then
      fight = data
      for _, rate in ipairs(RATES) do
        local left = tonumber(data[rate.id].boostLeft) or 0
        data[rate.id].endsAt = left > 0 and os.time() + left or nil
      end
      refreshFight()
    end
  elseif data.action == 'close' then
    hide()
  elseif data.action == 'result' and window:isVisible() then
    if data.code == 200 then
      showMessage()
    else
      showMessage(tostring(data.message))
    end
  end
end
