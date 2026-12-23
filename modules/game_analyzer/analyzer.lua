-- Hunt analyzer window (todo-plan 4.2): the tabs Hunt, Loot and Damage of the running session (session.lua).
-- Experience, damage and healing come from the server's text messages, kills and loot from the loot message data
-- (opcode 21, passed on by game_textmessage as g_game.onLootDrop). In a party the loot is the whole party's.

local TABS = { 'hunt', 'loot', 'damage' }
local GRAPH_COLOR = '#e6c36a'

local window, button, ticker, session, graphTip
local GRAPH_POINTS = 60          -- as `capacity` in analyzer.otui
local graphPoints = {}           -- the values the graph shows, for the box under the mouse
local currentTab = 'hunt'
local ownSummons = {}          -- lower case names of the player's summons in sight ("weak dragon")
local summonsUntil = 0         -- when ownSummons is looked up again

local function now()
  return g_clock.millis()
end

local function number(value)
  return comma_value(tostring(math.floor(value)))
end

-- 123,456 up to six digits, then 1.23M, so a value always fits next to its name
local function short(value)
  if value >= 1000000000 then return string.format('%.2fB', value / 1000000000) end
  if value >= 1000000 then return string.format('%.2fM', value / 1000000) end
  return number(value)
end

local function duration(ms)
  local seconds = math.floor(ms / 1000)
  return string.format('%02d:%02d:%02d', math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
end

local function find(id)
  return window:recursiveGetChildById(id)
end

local function setRow(id, name, value, tooltip)
  local row = find(id)
  row:getChildById('name'):setText(name)
  row:getChildById('value'):setText(short(value))
  row:setTooltip(tooltip or (value >= 1000000 and number(value) or ''))
end

-- fills a list with one row per entry, reusing its rows; a long name wraps and makes its row higher
local function fillList(list, style, entries, height, fill)
  for i, entry in ipairs(entries) do
    local row = list:getChildByIndex(i) or g_ui.createWidget(style, list)
    fill(row, entry)
    local name = row:getChildById('name')
    local textHeight = name:getTextSize().height
    if name:getHeight() ~= textHeight then name:setHeight(textHeight) end
    local rowHeight = math.max(height, textHeight + 4)
    if row:getHeight() ~= rowHeight then row:setHeight(rowHeight) end
  end
  for i = list:getChildCount(), #entries + 1, -1 do
    list:getChildByIndex(i):destroy()
  end
end

local function refreshHunt(time)
  setRow('experience', tr('Experience'), session.experience)
  setRow('experienceHour', tr('Experience / h'), perHour(session, session.experience, time))
  setRow('huntLoot', tr('Loot / h'), perHour(session, session.lootValue, time))
  setRow('kills', tr('Kills'), session.kills)
  local monsters = {}
  for name, count in pairs(session.monsters) do table.insert(monsters, { name = name, count = count }) end
  table.sort(monsters, function(a, b) if a.count ~= b.count then return a.count > b.count end return a.name < b.name end)
  fillList(find('monsterList'), 'AnalyzerRow', monsters, 16, function(row, entry)
    row:getChildById('name'):setText(entry.name)
    row:getChildById('value'):setText(number(entry.count))
    row:setTooltip(entry.name)
  end)
end

local function refreshLoot(time)
  local hint = tr('What the best paying NPC gives for everything that dropped, taken or not.')
  setRow('lootValue', tr('Loot value'), session.lootValue, number(session.lootValue) .. ' gold\n' .. hint)
  setRow('lootHour', tr('Loot / h'), perHour(session, session.lootValue, time))
  local items = {}
  for _, item in pairs(session.items) do table.insert(items, item) end
  table.sort(items, function(a, b)
    local va, vb = a.count * a.value, b.count * b.value
    if va ~= vb then return va > vb end
    if a.count ~= b.count then return a.count > b.count end
    return a.name < b.name
  end)
  fillList(find('itemList'), 'AnalyzerItemRow', items, 24, function(row, entry)
    row:getChildById('item'):setItemId(entry.id)
    row:getChildById('name'):setText(number(entry.count) .. ' ' .. entry.name)
    row:getChildById('name'):setColor(entry.rarity and '#c9b2ea' or '#dfdfdf')
    row:getChildById('value'):setText(entry.value > 0 and short(entry.count * entry.value) or '-')
    row:setTooltip(string.format('%s %s\n%s', number(entry.count), entry.name,
      entry.value > 0 and tr('%s gold each', number(entry.value)) or tr('No NPC buys this')))
  end)
end

local function refreshDamage(time)
  setRow('dps', inFight(session, time) and tr('This fight') or tr('Last fight'), fightDps(session),
    tr('Damage per second. Only fighting counts: hits up to 4 seconds apart are one fight.'))
  setRow('averageDps', tr('Average'), averageDps(session), tr('Damage per second over all fights of the session.'))
  setRow('bestDps', tr('Best fight'), session.bestDps, tr('Damage per second of the best fight of at least 5 seconds.'))
  setRow('damage', tr('Damage dealt'), session.damage)
  setRow('summonDamage', tr('By summons'), session.summonDamage)
  setRow('maxHit', tr('Biggest hit'), session.maxHit)
  setRow('taken', tr('Damage taken'), session.taken)
  setRow('healed', tr('Healing done'), session.healed)
end

local REFRESH = { hunt = refreshHunt, loot = refreshLoot, damage = refreshDamage }

function refresh()
  if not window or not window:isVisible() then return end
  local time = now()
  local text = duration(activeTime(session, time))
  if isPaused(session, time) then text = text .. ' ' .. tr('(paused)') end
  find('sessionTime'):setText(text)
  REFRESH[currentTab](time)
end

local function clearGraph()
  local graph = find('graph')
  graph:clear()
  graph:createGraph()
  graph:setLineColor(1, GRAPH_COLOR)
  graphPoints = {}
  hideGraphTip()
end

function hideGraphTip()
  if graphTip then graphTip:hide() end
  local graph = find('graph')
  graph:getChildById('marker'):hide()
  graph:getChildById('dot'):hide()
end

-- the value under the mouse: a line and a dot in the graph, and the number in a box above them, on top of every
-- window (the graph's own box is held inside its edges and cut off by the panel; user, 2026-12-23)
local function showGraphTip()
  local graph = find('graph')
  if #graphPoints == 0 or not graph:isHovered() or not graph:isVisible() then
    return hideGraphTip()
  end
  local area = graph:getPaddingRect()
  local spacing = area.width / math.max(#graphPoints - 1, 1)
  local index = math.floor((g_window.getMousePosition().x - area.x) / spacing + 0.5) + 1
  index = math.max(1, math.min(#graphPoints, index))
  local low, high = math.huge, 0
  for _, value in ipairs(graphPoints) do low, high = math.min(low, value), math.max(high, value) end
  local x = math.floor((index - 1) * spacing)
  local y = math.floor(area.height - (graphPoints[index] - low) / math.max(high - low, 1) * area.height)
  local marker, dot = graph:getChildById('marker'), graph:getChildById('dot')
  marker:setMarginLeft(x)
  marker:show()
  dot:setMarginLeft(x - 2)
  dot:setMarginTop(y - 2)
  dot:show()
  graphTip:setText(tr('%s damage per second', number(graphPoints[index])))
  graphTip:resizeToText()
  graphTip:resize(graphTip:getWidth() + 8, graphTip:getHeight() + 6)
  local left = area.x + x - math.floor(graphTip:getWidth() / 2)
  left = math.max(0, math.min(left, rootWidget:getWidth() - graphTip:getWidth()))
  graphTip:setPosition({ x = left, y = math.max(0, area.y + y - graphTip:getHeight() - 8) })
  graphTip:show()
  graphTip:raise()
end

local function tick()
  local graph = find('graph')
  for _, value in ipairs(graphValues(session, now())) do
    graph:addValue(1, value)
    table.insert(graphPoints, value)
    if #graphPoints > GRAPH_POINTS then table.remove(graphPoints, 1) end
  end
  showGraphTip()
  refresh()
end

function reset()
  session = newSession()
  clearGraph()
  refresh()
end

function selectTab(tab)
  if not REFRESH[tab] then tab = 'hunt' end
  currentTab = tab
  for _, name in ipairs(TABS) do
    find(name .. 'Tab'):setOn(name == tab)
    find(name .. 'Page'):setVisible(name == tab)
  end
  g_settings.set('analyzerTab', tab)
  hideGraphTip()
  local scroll = window:getChildById('miniwindowScrollBar')
  if scroll then scroll:setValue(0) end
  refresh()
end

-- messages ---------------------------------------------------------------------

local function onExperience(mode, text)
  local amount = text:match('^You gained (%d+) experience point')
  if amount then addExperience(session, tonumber(amount), now()) end
end

local function onDamageDealt(mode, text)
  local amount = text:match(' loses (%d+) hitpoints? due to your attack%.$')
  if amount then addHit(session, tonumber(amount), false, now()) end
end

local function onDamageTaken(mode, text)
  local amount = text:match('^You lose (%d+) hitpoint')
  if amount then addTaken(session, tonumber(amount), now()) end
end

local function onHeal(mode, text)
  if not text:find('^You heal') then return end   -- "You heal X for", "You healed yourself for"
  local amount = text:match(' for (%d+) hitpoints?%.$')
  if amount then addHealed(session, tonumber(amount)) end
end

-- damage of others: only that of the player's own summons counts, known by their name in sight
local function onDamageOthers(mode, text)
  local amount, attacker = text:match(' loses (%d+) hitpoints? due to an attack by (.+)%.$')
  if not amount then return end
  local time = now()
  if time >= summonsUntil then
    summonsUntil = time + 1000
    ownSummons = {}
    local player = g_game.getLocalPlayer()
    if player then
      for _, creature in ipairs(g_map.getSpectators(player:getPosition(), false)) do
        if creature:getType() == CreatureTypeSummonOwn then table.insert(ownSummons, creature:getName():lower()) end
      end
    end
  end
  -- the message says "a dragon" where the name in sight can have a level word ("Weak Dragon")
  attacker = ' ' .. attacker:lower():gsub('^an? ', '')
  for _, name in ipairs(ownSummons) do
    if (' ' .. name):sub(-#attacker) == attacker then
      addHit(session, tonumber(amount), true, time)
      return
    end
  end
end

local function onLootDrop(monster, parts)
  addDrop(session, monster, parts, now())
end

local MESSAGES = {
  { MessageModes.Exp, onExperience },
  { MessageModes.DamageDealed, onDamageDealt },
  { MessageModes.DamageReceived, onDamageTaken },
  { MessageModes.DamageOthers, onDamageOthers },
  { MessageModes.Heal, onHeal },
}

-- window -----------------------------------------------------------------------

function toggle()
  if button:isOn() then
    window:close()
    button:setOn(false)
  else
    window:open()
    button:setOn(true)
    refresh()
  end
end

function onMiniWindowClose()
  hideGraphTip()
  if button then button:setOn(false) end
end

local function online()
  reset()
  button:setOn(window:isVisible())
end

function init()
  session = newSession()
  button = modules.client_topmenu.addRightGameToggleButton('analyzerButton', tr('Hunt Analyzer'),
    '/images/topbuttons/analyzers', toggle, false, 10)
  window = g_ui.loadUI('analyzer', modules.game_interface.getRightPanel())
  window:setup()
  graphTip = g_ui.createWidget('AnalyzerGraphTip', rootWidget)
  find('graph').onMouseMove = showGraphTip
  find('graph').onHoverChange = showGraphTip
  clearGraph()
  selectTab(g_settings.getString('analyzerTab', 'hunt'))
  button:setOn(window:isVisible())
  for _, entry in ipairs(MESSAGES) do registerMessageMode(entry[1], entry[2]) end
  connect(g_game, { onGameStart = online, onLootDrop = onLootDrop })
  ticker = cycleEvent(tick, 1000)
end

function terminate()
  removeEvent(ticker)
  disconnect(g_game, { onGameStart = online, onLootDrop = onLootDrop })
  for _, entry in ipairs(MESSAGES) do unregisterMessageMode(entry[1], entry[2]) end
  graphTip:destroy()
  window:destroy()
  button:destroy()
  window, button, ticker, graphTip = nil, nil, nil, nil
end
