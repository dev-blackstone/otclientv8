-- Paths window (opcode 11): the class core and its three path trees, each with Tier I, II, III and Mastery.
-- Clicking an ability selects it; ranks are only planned here (+ in the details panel, or a click on a
-- selected ability; right-click takes one back). Confirm sends the planned ranks once and the server checks
-- and charges everything again (level, path rank, slots, path rules, points). The answer is a result code;
-- the window then reloads the tree. Stock clients use !paths on the server instead.

PATHS_OPCODE = 11

local TILE_COLUMNS = 3
local TILE_HEIGHT = 44
local TILE_SPACING = 4

local WINDOW_HEIGHT = 640

local COLOR = {
  gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', bad = '#ef6a54',
  edge = '#070605', tile = '#24211e', tileOwned = '#353029', lockedTier = '#25221f', tier = '#2c2926',
}

local RESULT_TEXT = {
  [400] = 'The server did not accept that request.',
  [402] = 'Not enough ability points.',
  [403] = 'Your level is too low for that tier.',
  [409] = 'The path rules do not allow that.',
  [410] = 'That ability is coming soon.',
  [423] = 'Not possible during a fight.',
}

-- class colours of the planner page, for servers that don't send classInfo.color
local CLASS_COLOR = { Mage = '#5b8def', Knight = '#d9534a', Ranger = '#5fae5a' }

local KIND_TEXT = { spell = 'Spell', mastery = 'Mastery', passive = 'Passive' }
local KIND_LONG = { spell = 'signature spell', mastery = 'mastery (pick one)', passive = 'passive' }
local ROLE_TEXT = { main = 'Main', side = 'Side', third = 'Tier I' }

window = nil
topButton = nil

passives = nil      -- category -> tier -> {title, maxSlots, levelRequirement, abilities}
categories = {}     -- category -> name ("Core", then the three path names)
paths = {}          -- path index -> {name, color, role, description, rank, standing, tiers = {level, pathRank, ...}}
classInfo = {}      -- {class, vocation, color}
points = 0          -- unspent ability points
resetPrice = 0
plan = {}           -- "category-tier-index" -> planned extra ranks

local selectedCategory = 1
local selected = nil  -- {category, tier, index}
local message, messageGood = nil, false
local STATS_TAB = 'stats'  -- selectedCategory of the Stats tab, which is no tree
local stats = nil  -- {{name, rows = {{name, value, tip}}}}, from the server
local statsEvent = nil
local tabWidgets = {}
local confirmBox = nil

----------------------------------------------------------------------------------------------------
-- Module

function init()
  connect(g_game, { onEnterGame = online, onGameEnd = offline })
  connect(LocalPlayer, { onInventoryChange = requestStats })
  window = g_ui.displayUI('paths')
  window:hide()
  topButton = modules.client_topmenu.addRightGameToggleButton('pathsButton', tr('Paths'), 'paths', toggle, false, 9)
  topButton:setOn(false)
  if g_game.isOnline() then
    online()
  end
end

function terminate()
  if g_game.isOnline() then
    offline()
  end
  disconnect(g_game, { onEnterGame = online, onGameEnd = offline })
  disconnect(LocalPlayer, { onInventoryChange = requestStats })
  closeBox()
  window:destroy()
  topButton:destroy()
  window, topButton = nil, nil
end

function online()
  topButton:show()
  ProtocolGame.registerExtendedJSONOpcode(PATHS_OPCODE, onExtendedOpcode)
  request('getPassiveAbilitities')
end

function offline()
  ProtocolGame.unregisterExtendedJSONOpcode(PATHS_OPCODE, onExtendedOpcode)
  closeBox()
  passives, plan, selected, paths, classInfo = nil, {}, nil, {}, {}
  stats = nil
  removeEvent(statsEvent)
  statsEvent = nil
  selectedCategory = 1
  hide()
end

function request(action, extra)
  local protocolGame = g_game.getProtocolGame()
  if not protocolGame then
    return
  end
  local data = extra or {}
  data.action = action
  protocolGame:sendExtendedJSONOpcode(PATHS_OPCODE, data)
end

-- fresh numbers for the Stats tab, once for several changes in a row (swapping a set)
function requestStats()
  if selectedCategory ~= STATS_TAB or not window or not window:isVisible() or statsEvent then
    return
  end
  statsEvent = scheduleEvent(function()
    statsEvent = nil
    request('getStats')
  end, 300)
end

function toggle()
  if window:isVisible() then
    hide()
  else
    show()
  end
end

function show()
  request('getPassiveAbilitities')
  window:setHeight(math.min(WINDOW_HEIGHT, rootWidget:getHeight()))  -- small game windows: the lists scroll
  window:show()
  window:raise()
  window:focus()
  topButton:setOn(true)
end

function hide()
  plan = {}
  message = nil
  window:hide()
  topButton:setOn(false)
end

----------------------------------------------------------------------------------------------------
-- Rules, as far as the client can tell (the server decides again on Confirm)

local function key(category, tier, index)
  return category .. '-' .. tier .. '-' .. index
end

local function ability(category, tier, index)
  return passives[category][tier].abilities[index]
end

local function planned(category, tier, index)
  return plan[key(category, tier, index)] or 0
end

local function ranks(category, tier, index)
  return (ability(category, tier, index).playerPoints or 0) + planned(category, tier, index)
end

local function eachAbility(callback)
  for category, tiers in ipairs(passives or {}) do
    for tier, details in ipairs(tiers) do
      for index, entry in ipairs(details.abilities) do
        callback(category, tier, index, entry)
      end
    end
  end
end

local function plannedCost()
  local cost = 0
  for k, extra in pairs(plan) do
    local c, t, i = k:match('(%d+)-(%d+)-(%d+)')
    cost = cost + extra * ability(tonumber(c), tonumber(t), tonumber(i)).pointsPerLevel
  end
  return cost
end

local function plannedRanks()
  local count = 0
  for _, extra in pairs(plan) do
    count = count + extra
  end
  return count
end

-- points in one category (owned + planned), optionally only below a tier
local function spentIn(category, belowTier)
  local spent = 0
  for tier, details in ipairs(passives[category]) do
    if not belowTier or tier < belowTier then
      for index, entry in ipairs(details.abilities) do
        spent = spent + ranks(category, tier, index) * entry.pointsPerLevel
      end
    end
  end
  return spent
end

-- highest tier of a path with any rank, owned only or with the plan
local function topTier(category, withPlan)
  local top = 0
  for tier, details in ipairs(passives[category]) do
    for index, entry in ipairs(details.abilities) do
      local r = (entry.playerPoints or 0) + (withPlan and planned(category, tier, index) or 0)
      if r > 0 then
        top = tier
      end
    end
  end
  return top
end

-- points owned in the whole tree (without the plan)
local function ownedPoints()
  local spent = 0
  eachAbility(function(c, t, i, entry) spent = spent + (entry.playerPoints or 0) * entry.pointsPerLevel end)
  return spent
end

local function playerLevel()
  local player = g_game.getLocalPlayer()
  return player and player:getLevel() or 0
end

local function tierLevel(category, tier)
  local path = paths[category - 1]
  local info = path and path.tiers and path.tiers[tier]
  return (info and info.level) or passives[category][tier].levelRequirement or 0
end

local function tierPathRank(category, tier)
  local path = paths[category - 1]
  local info = path and path.tiers and path.tiers[tier]
  return (info and info.pathRank) or 0
end

-- nil when the tier is open with the current plan, otherwise why not
local function tierBlocked(category, tier)
  if playerLevel() < tierLevel(category, tier) then
    return 'Opens at level ' .. tierLevel(category, tier) .. '.'
  end
  if category == 1 then
    return nil
  end
  local need = tierPathRank(category, tier)
  local have = spentIn(category, tier)
  if have < need then
    return 'Needs ' .. need .. ' points in the tiers below (' .. have .. ' so far).'
  end
  if tier >= 3 then
    for other = 2, #passives do
      if other ~= category and topTier(other, true) >= 3 then
        return 'Only your main path, ' .. (categories[other] or '') .. ', goes past Tier II.'
      end
    end
  elseif tier == 2 and topTier(category, true) < 2 then
    local open = {}
    for other = 2, #passives do
      if other ~= category and topTier(other, true) >= 2 then
        open[#open + 1] = categories[other]
      end
    end
    if #open >= 2 then
      return 'Tier II is open in two paths at most (' .. table.concat(open, ', ') .. ').'
    end
  end
  return nil
end

local function usedSlots(category, tier)
  local used = 0
  for index, entry in ipairs(passives[category][tier].abilities) do
    if entry.kind ~= 'spell' and ranks(category, tier, index) > 0 then
      used = used + 1
    end
  end
  return used
end

-- why one more rank can't be planned, or nil
local function cannotRaise(category, tier, index)
  local entry = ability(category, tier, index)
  local r = ranks(category, tier, index)
  if not entry.built then
    return 'This ability is coming soon.'
  end
  if r >= entry.passiveLevels then
    return 'Already at its highest rank.'
  end
  local blocked = tierBlocked(category, tier)
  if blocked then
    return blocked
  end
  local details = passives[category][tier]
  if entry.kind ~= 'spell' and r == 0 and usedSlots(category, tier) >= details.maxSlots then
    return 'You already picked ' .. details.maxSlots .. ' in ' .. details.title .. '.'
  end
  if points - plannedCost() < entry.pointsPerLevel then
    return 'Needs ' .. entry.pointsPerLevel .. ' points; ' .. (points - plannedCost()) .. ' left.'
  end
  return nil
end

-- the path a confirm would commit to (its first Tier III ability while the character is still only its class)
local function committingPath()
  if not passives or classInfo.vocation ~= classInfo.class then
    return nil
  end
  for category = 2, #passives do
    if topTier(category, true) >= 3 and topTier(category, false) < 3 then
      return categories[category], category
    end
  end
  return nil
end

----------------------------------------------------------------------------------------------------
-- Planning

local function setMessage(text, good)
  message, messageGood = text, good
end

local function raise(category, tier, index)
  local reason = cannotRaise(category, tier, index)
  if reason then
    setMessage(reason, false)
  else
    local k = key(category, tier, index)
    plan[k] = (plan[k] or 0) + 1
    setMessage(nil)
  end
  refresh()
end

local function lower(category, tier, index)
  local k = key(category, tier, index)
  if not plan[k] then
    setMessage('Only planned ranks can be taken back. A reset gives back everything.', false)
    refresh()
    return
  end
  local before = plan[k]
  plan[k] = before > 1 and before - 1 or nil
  -- a planned rank higher up may now lack the points below it
  for other in pairs(plan) do
    local c, t = other:match('(%d+)-(%d+)-')
    if tierBlocked(tonumber(c), tonumber(t)) then
      plan[k] = before
      setMessage('Take back the planned ranks in higher tiers first.', false)
      refresh()
      return
    end
  end
  setMessage(nil)
  refresh()
end

local function selectAbility(category, tier, index)
  selected = { category = category, tier = tier, index = index }
  setMessage(nil)
  refresh()
end

function raiseSelected()
  if selected then
    raise(selected.category, selected.tier, selected.index)
  end
end

function lowerSelected()
  if selected then
    lower(selected.category, selected.tier, selected.index)
  end
end

function cancelPlan()
  plan = {}
  setMessage(nil)
  refresh()
end

----------------------------------------------------------------------------------------------------
-- Drawing

local function iconClip(icon)
  icon = math.max(1, tonumber(icon) or 1)
  return (((icon - 1) % 12) * 32) .. ' ' .. ((math.ceil(icon / 12) - 1) * 32) .. ' 32 32'
end

local function categoryColor(category)
  if category == 1 then
    return classInfo.color or CLASS_COLOR[classInfo.class] or COLOR.gold
  end
  local path = paths[category - 1]
  return (path and path.color) or COLOR.gold
end

local function tierTitle(category, tier)
  return passives[category][tier].title or ('Tier ' .. tier)
end

-- the tabs share the row's width
local function newTab(parent, tabWidth, last)
  local tab = g_ui.createWidget('PathTab', parent)
  if tabWidth > 100 then
    tab:setWidth(tabWidth)
  end
  if last then
    tab:setMarginRight(0)
  end
  return tab
end

local function drawTabs()
  local tabs = window:recursiveGetChildById('tabs')
  tabs:destroyChildren()
  tabWidgets = {}
  local gap = 4
  local tabWidth = math.floor((tabs:getWidth() - gap * #passives) / (#passives + 1))
  for category = 1, #passives do
    local tab = newTab(tabs, tabWidth)
    local color = categoryColor(category)
    local on = category == selectedCategory
    tab:setOn(on)
    tab:getChildById('stripe'):setBackgroundColor(on and color or 'alpha')
    tab:getChildById('dot'):setBackgroundColor(color)
    local name = tab:getChildById('name')
    name:setText(categories[category] or ('Path ' .. (category - 1)))
    name:setColor(on and COLOR.gold or COLOR.ink)
    local rank = tab:getChildById('rank')
    local role = tab:getChildById('role')
    if category == 1 then
      rank:setText(spentIn(1) .. (spentIn(1) == 1 and ' point' or ' points'))
      role:hide()
    else
      rank:setText('rank ' .. spentIn(category))
      local top = topTier(category, true)
      local roleText = top >= 3 and 'Main' or top == 2 and 'Side' or top == 1 and 'Tier I' or nil
      if roleText then
        role:setText(roleText)
        role:setBackgroundColor(roleText == 'Main' and COLOR.gold or '#3b3733')
        role:setColor(roleText == 'Main' and '#1a1206' or COLOR.ink)
        role:show()
      else
        role:hide()
      end
    end
    tab.onClick = function()
      selectedCategory = category
      selected = { category = category, tier = 1, index = 1 }
      setMessage(nil)
      refresh()
    end
    tabWidgets[category] = tab
  end
  local tab = newTab(tabs, tabWidth, true)
  local on = selectedCategory == STATS_TAB
  tab:setOn(on)
  tab:getChildById('stripe'):setBackgroundColor(on and COLOR.gold or 'alpha')
  tab:getChildById('dot'):setBackgroundColor(COLOR.ink)  -- no path's colour
  tab:getChildById('name'):setText('Stats')
  tab:getChildById('name'):setColor(on and COLOR.gold or COLOR.ink)
  tab:getChildById('rank'):setText('all together')
  tab:getChildById('role'):hide()
  tab.onClick = function()
    selectedCategory = STATS_TAB
    setMessage(nil)
    refresh()
    request('getStats')
  end
end

-- shows either the tree with its details, or the stats
local function showStatsArea(on)
  for _, id in ipairs({'tree', 'treeScroll', 'detail'}) do
    window:recursiveGetChildById(id):setVisible(not on)
  end
  window:recursiveGetChildById('stats'):setVisible(on)
  window:recursiveGetChildById('statsScroll'):setVisible(on)
end

-- the server's answer, only what has the right shape: at most 3 groups with 60 rows each
local function readStats(data)
  local groups = {}
  for i = 1, 3 do
    local group = data[i]
    if type(group) == 'table' and type(group.rows) == 'table' then
      local rows = {}
      for j = 1, 60 do
        local entry = group.rows[j]
        if type(entry) == 'table' and entry.name and entry.value then
          table.insert(rows, {name = tostring(entry.name), value = tostring(entry.value),
            tip = type(entry.tip) == 'string' and entry.tip or nil})
        end
      end
      table.insert(groups, {name = tostring(group.name), rows = rows})
    end
  end
  return groups
end

local function drawStats()
  window:recursiveGetChildById('blurb'):setText('Items, passives and perks together. Short buffs and special abilities are not included.')
  local area = window:recursiveGetChildById('stats')
  local holder = area:getChildById('statColumns')
  holder:destroyChildren()
  if not stats then
    return
  end
  local width = math.floor((area:getWidth() - 6 * (#stats - 1)) / math.max(1, #stats))
  local height = area:getHeight()
  for _, group in ipairs(stats) do
    local column = g_ui.createWidget('StatColumn', holder)
    column:setWidth(width)
    g_ui.createWidget('StatTitle', column):setText(group.name)
    for _, entry in ipairs(group.rows) do
      local row = g_ui.createWidget('StatRow', column)
      row:getChildById('name'):setText(entry.name)
      row:getChildById('value'):setText(entry.value)
      row:setTooltip(entry.tip)
    end
    height = math.max(height, 20 + 26 + 19 * #group.rows)
  end
  holder:setHeight(height)  -- the columns fill it, all equally long
end

-- Which numbers of a description count per rank when it is not (only) the first one (server: path_abilities.lua)
local SCALED_NUMBERS = {
  ['Arcane Barrier'] = {[2] = true},
  ['Aura of Light'] = {[2] = true},
  ['Consecration'] = {[2] = true},
  ['Fortress'] = {[2] = true},
  ['Momentum'] = {[2] = true},
  ['Provoke'] = {[1] = true, [2] = true},
  ['Volley'] = {[2] = true}
}

-- what an ability does at a rank
local function valueAt(entry, rank)
  local scaled = SCALED_NUMBERS[entry.name] or {[1] = true}
  local index = 0
  local text = (entry.description or ''):gsub('%d+%.?%d*', function(number)
    index = index + 1
    return scaled[index] and string.format('%g', tonumber(number) * rank) or number
  end)
  if rank > 1 then
    text = text:gsub('(%d+ more monster) per rank', '%1s'):gsub('(%d+ tile) further', '%1s further')
  end
  return (text:gsub(' per rank', ''))
end

local function hasRanks(entry)
  return entry.kind ~= 'spell' and (tonumber(entry.passiveLevels) or 1) > 1
end

-- both values of an ability with ranks: what each rank adds, and what it does in all at the player's rank (with the
-- planned ones) and at the highest; other abilities show their description
local function effectText(entry, rank)
  if not hasRanks(entry) then return entry.description or '' end
  local ranks = tonumber(entry.passiveLevels)
  local lines = { tr('Per rank') .. ': ' .. valueAt(entry, 1) }
  if rank > 0 then
    table.insert(lines, tr('Total at rank %d of %d', rank, ranks) .. ': ' .. valueAt(entry, rank))
  end
  if rank < ranks then
    table.insert(lines, tr('Highest rank (%d)', ranks) .. ': ' .. valueAt(entry, ranks))
  end
  return table.concat(lines, '\n')
end

local function drawTile(parent, category, tier, index, locked)
  local entry = ability(category, tier, index)
  local color = categoryColor(category)
  local owned = entry.playerPoints or 0
  local extra = planned(category, tier, index)
  local r = owned + extra
  local isSelected = selected and selected.category == category and selected.tier == tier and selected.index == index

  local tile = g_ui.createWidget('AbilityTile', parent)
  tile:setBackgroundColor(r > 0 and COLOR.tileOwned or COLOR.tile)
  tile:setBorderColor(isSelected and COLOR.gold or (extra > 0 and COLOR.gold) or (owned > 0 and color) or COLOR.edge)
  tile:setBorderWidth(isSelected and 2 or (r > 0 and 2 or 1))

  local icon = tile:getChildById('icon')
  icon:setImageClip(iconClip(entry.icon))
  icon:setBorderColor(color)
  icon:setBorderWidth(entry.kind == 'mastery' and 3 or (r > 0 and 2 or 1))
  icon:setImageColor(r > 0 and 'white' or '#8a8a8a')

  tile:getChildById('name'):setText(entry.name)
  local rank = tile:getChildById('rank')
  if not entry.built then
    rank:setText((KIND_TEXT[entry.kind] or '') .. ' \183 coming soon')
    rank:setColor('#7b746a')
  else
    rank:setText((KIND_TEXT[entry.kind] or '') .. ' \183 ' .. r .. '/' .. entry.passiveLevels .. (extra > 0 and (' (+' .. extra .. ')') or ''))
    rank:setColor(r >= entry.passiveLevels and COLOR.good or (extra > 0 and COLOR.gold) or COLOR.dim)
  end
  if (locked and r == 0) or not entry.built then
    tile:setOpacity(0.45)
  end
  tile:setTooltip(entry.name .. '\n' .. effectText(entry, r))

  tile.onMouseRelease = function(widget, mousePos, mouseButton)
    if not widget:containsPoint(mousePos) then
      return false
    end
    if mouseButton == MouseRightButton then
      selectAbility(category, tier, index)
      lower(category, tier, index)
    elseif isSelected then
      raise(category, tier, index)  -- a click on the selected ability plans a rank
    else
      selectAbility(category, tier, index)
    end
    return true
  end
  tile.onDoubleClick = function() return true end
end

local function drawTree()
  local tree = window:recursiveGetChildById('tree')
  local scroll = window:recursiveGetChildById('treeScroll')
  local keepScroll = scroll:getValue()
  tree:destroyChildren()

  local category = selectedCategory
  local blurb = window:recursiveGetChildById('blurb')
  if category == 1 then
    blurb:setText('Class core: small bonuses every ' .. (classInfo.class or 'class') .. ' can take. They count for no path.')
  else
    local path = paths[category - 1] or {}
    blurb:setText((path.role or '') .. ' \183 ' .. (path.description or ''))
  end

  for tier, details in ipairs(passives[category]) do
    local section = g_ui.createWidget('TierSection', tree)
    local blocked = tierBlocked(category, tier)
    section:getChildById('title'):setText(tierTitle(category, tier))
    local gate = 'Level ' .. tierLevel(category, tier)
    if category > 1 and tierPathRank(category, tier) > 0 then
      gate = gate .. ' \183 ' .. tierPathRank(category, tier) .. ' points below'
    end
    if category > 1 and tier == 3 and classInfo.vocation == classInfo.class then
      gate = gate .. ' \183 commits you to this path'
    end
    section:getChildById('gate'):setText(gate)
    local state = section:getChildById('state')
    if blocked then
      state:setText('Locked')
      state:setColor(COLOR.bad)
      state:setTooltip(blocked)
      section:setBackgroundColor(COLOR.lockedTier)
    else
      local used = usedSlots(category, tier)
      if details.maxSlots == 1 then
        state:setText(used > 0 and 'Chosen' or 'Pick one')
      else
        state:setText(used .. ' of ' .. details.maxSlots .. ' picked')
      end
      state:setColor(COLOR.good)
    end
    local tiles = section:getChildById('tiles')
    for index in ipairs(details.abilities) do
      drawTile(tiles, category, tier, index, blocked ~= nil)
    end
    local rows = math.max(1, math.ceil(#details.abilities / TILE_COLUMNS))
    section:setHeight(12 + 20 + 6 + rows * TILE_HEIGHT + (rows - 1) * TILE_SPACING + 2)
  end
  scheduleEvent(function()
    if scroll and not scroll:isDestroyed() then
      scroll:setValue(keepScroll)
    end
  end, 1)
end

local function setRow(id, keyText, value, color)
  local row = window:recursiveGetChildById(id)
  row:getChildById('key'):setText(keyText)
  local label = row:getChildById('value')
  label:setText(value)
  label:setColor(color or COLOR.ink)
end

local function drawDetail()
  local detail = window:recursiveGetChildById('detail')
  if not selected or not passives[selected.category] or not passives[selected.category][selected.tier]
      or not passives[selected.category][selected.tier].abilities[selected.index] then
    selected = { category = selectedCategory, tier = 1, index = 1 }
  end
  local c, t, i = selected.category, selected.tier, selected.index
  local entry = ability(c, t, i)
  local color = categoryColor(c)
  local r = ranks(c, t, i)
  local extra = planned(c, t, i)

  local icon = detail:getChildById('icon')
  icon:setImageClip(iconClip(entry.icon))
  icon:setBorderColor(color)

  local where = c == 1 and ((classInfo.class or '') .. ' core') or ((categories[c] or '') .. ' ' .. tierTitle(c, t))
  detail:getChildById('kind'):setText(where .. ' \183 ' .. (KIND_LONG[entry.kind] or entry.kind or ''))
  local name = detail:getChildById('name')
  name:setText(entry.name)
  name:setColor(color)
  detail:getChildById('description'):setText(effectText(entry, r))

  setRow('rowRank', 'Rank', r .. ' of ' .. entry.passiveLevels .. (extra > 0 and (' (' .. extra .. ' planned)') or ''),
    r >= entry.passiveLevels and COLOR.good or nil)
  local pointWord = entry.pointsPerLevel == 1 and ' point' or ' points'
  setRow('rowCost', 'Cost', entry.pointsPerLevel .. pointWord .. (entry.passiveLevels > 1 and ' per rank' or ''))
  local opens = 'Level ' .. tierLevel(c, t)
  if c > 1 and tierPathRank(c, t) > 0 then
    opens = opens .. ', ' .. tierPathRank(c, t) .. ' points below'
  end
  setRow('rowOpens', 'Opens', opens)
  local why = cannotRaise(c, t, i)
  if not entry.built then
    setRow('rowState', 'State', 'Coming soon', '#7b746a')
  elseif r >= entry.passiveLevels then
    setRow('rowState', 'State', 'Complete', COLOR.good)
  elseif why then
    setRow('rowState', 'State', 'Locked', COLOR.bad)
  else
    setRow('rowState', 'State', 'Can be raised', COLOR.gold)
  end

  local raiseButton = detail:getChildById('raiseButton')
  raiseButton:setText(entry.kind == 'spell' and r == 0 and ('Plan to learn (+' .. entry.pointsPerLevel .. ')') or ('Plan a rank (+' .. entry.pointsPerLevel .. ')'))
  raiseButton:setEnabled(why == nil)
  detail:getChildById('lowerButton'):setEnabled(extra > 0)

  local msg = detail:getChildById('message')
  if message then
    msg:setText(message)
    msg:setColor(messageGood and COLOR.good or COLOR.bad)
  elseif why and extra == 0 and entry.built and r < entry.passiveLevels then
    msg:setText(why)
    msg:setColor(COLOR.bad)
  else
    msg:setText('')
  end
end

local function drawHeader()
  local color = categoryColor(1)
  local badge = window:recursiveGetChildById('classBadge')
  badge:setBorderColor(color)
  badge:setBackgroundColor('#171513')
  local letter = window:recursiveGetChildById('classLetter')
  letter:setText((classInfo.class or '?'):sub(1, 1))
  letter:setColor(color)

  local mainCategory, sideCategory
  for category = 2, #passives do
    local top = topTier(category, false)
    if top >= 3 then
      mainCategory = category
    elseif top == 2 then
      sideCategory = category
    end
  end
  local vocation = window:recursiveGetChildById('vocationName')
  vocation:setText(classInfo.vocation or classInfo.class or '')
  vocation:setColor(mainCategory and categoryColor(mainCategory) or color)
  window:recursiveGetChildById('levelText'):setText('\183 level ' .. playerLevel())

  local identity
  local committing = committingPath()
  if committing then
    identity = 'Confirming makes you a ' .. committing .. '.'
  elseif mainCategory then
    identity = 'Main path ' .. categories[mainCategory] .. (sideCategory and (', side path ' .. categories[sideCategory]) or '') .. '.'
  else
    identity = 'No path yet: your first Tier III ability commits you to its path.'
  end
  window:recursiveGetChildById('identity'):setText(identity)

  local cost = plannedCost()
  window:recursiveGetChildById('pointsValue'):setText(points - cost)
  window:recursiveGetChildById('pointsOf'):setText('of ' .. (points + ownedPoints()))
  local note
  if cost > 0 then
    note = cost .. ' planned, not yet spent'
  else
    local level = playerLevel()
    if level < 100 then
      note = 'Next point at level ' .. (level + 1)
    elseif level < 200 then
      note = 'Next point at level ' .. (level + ((level % 2 == 0) and 2 or 1))
    else
      note = 'All points earned'
    end
  end
  window:recursiveGetChildById('pointsNote'):setText(note)
  window:recursiveGetChildById('resetButton'):setText('Reset \183 ' .. (resetPrice > 0 and (resetPrice .. ' RC') or 'free'))
end

local function drawPlanBar()
  local count = plannedRanks()
  local text = window:recursiveGetChildById('planText')
  if count > 0 then
    local committing = committingPath()
    text:setText(count .. ' rank' .. (count > 1 and 's' or '') .. ' planned for ' .. plannedCost() .. ' points'
      .. (committing and (' \183 commits you to ' .. committing) or '') .. '. The server checks and charges on Confirm.')
    text:setColor(COLOR.gold)
  else
    text:setText('Nothing planned. Select an ability and plan ranks, then confirm once.')
    text:setColor(COLOR.dim)
  end
  window:recursiveGetChildById('confirmButton'):setEnabled(count > 0)
  window:recursiveGetChildById('cancelButton'):setEnabled(count > 0)
end

function refresh()
  if not window or not passives then
    return
  end
  local statsTab = selectedCategory == STATS_TAB
  if not statsTab and not passives[selectedCategory] then
    selectedCategory = 1
  end
  drawHeader()
  drawTabs()
  showStatsArea(statsTab)
  if statsTab then
    drawStats()
  else
    drawTree()
    drawDetail()
  end
  drawPlanBar()
end

----------------------------------------------------------------------------------------------------
-- Confirm and reset

-- only the planned abilities with their new ranks; keys are strings so every level is a JSON object
local function plannedTree()
  local tree = {}
  for k, extra in pairs(plan) do
    local c, t, i = k:match('(%d+)-(%d+)-(%d+)')
    local entry = ability(tonumber(c), tonumber(t), tonumber(i))
    tree[c] = tree[c] or {}
    tree[c][t] = tree[c][t] or {}
    tree[c][t][i] = (entry.playerPoints or 0) + extra
  end
  return tree
end

function closeBox()
  if confirmBox then
    confirmBox:destroy()
    confirmBox = nil
  end
end

local function askFirst(title, text, yesText, onYes)
  closeBox()
  local yes = function() closeBox() onYes() end
  confirmBox = displayGeneralBox(title, text, {
    { text = yesText, callback = yes },
    { text = tr('Back'), callback = closeBox },
    anchor = AnchorHorizontalCenter }, yes, closeBox)
end

function confirm()
  if not passives or not next(plan) then
    return
  end
  local send = function() request('setPassiveAbilitities', { passives = plannedTree() }) end
  local pathName, category = committingPath()
  if pathName then
    local side
    for other = 2, #passives do
      if other ~= category and topTier(other, true) == 2 then
        side = categories[other]
      end
    end
    askFirst(tr('Choose your path'), 'Confirming makes you a ' .. pathName .. '.\n'
      .. (side and ('Your side path will be ' .. side .. '.') or 'One other path can still reach Tier II as your side path.')
      .. '\n\nChanging this later needs a reset.', tr('Commit'), send)
  else
    send()
  end
end

function askReset()
  if not passives then
    return
  end
  local text = 'All ' .. ownedPoints() .. ' points come back and you become a plain ' .. (classInfo.class or 'class') .. ' again.\n'
    .. 'Path spells you can no longer use are forgotten; their gold is not refunded.\n\nPrice: '
    .. (resetPrice > 0 and (resetPrice .. ' RC.') or 'free (your first reset).')
  askFirst(tr('Reset paths'), text, tr('Reset'), function() request('reset') end)
end

----------------------------------------------------------------------------------------------------
-- Answers

-- every learned passive shows in the cooldown row (game_cooldown), whether it is on cooldown or not
function showPassivesWithCooldowns()
  if not (modules.game_cooldown and modules.game_cooldown.setPassives) or type(passives) ~= 'table' then
    return
  end
  local list = {}
  for _, tiers in ipairs(passives) do
    for _, details in ipairs(type(tiers) == 'table' and tiers or {}) do
      for _, entry in ipairs(type(details) == 'table' and type(details.abilities) == 'table' and details.abilities or {}) do
        -- passives and masteries; mastery spells (entry.spell) show with the spell cooldowns instead
        local isPassive = type(entry) == 'table' and (entry.kind == 'passive' or (entry.kind == 'mastery' and not entry.spell))
        local rank = tonumber(entry.playerPoints) or 0
        if isPassive and rank > 0 then
          table.insert(list, { name = entry.name, icon = entry.icon, cooldown = entry.cooldown, text = effectText(entry, rank) })
        end
      end
    end
  end
  modules.game_cooldown.setPassives(list)
end

function onExtendedOpcode(protocol, code, data)
  if type(data) ~= 'table' then
    return
  end
  local resultCode = tonumber(data.code)  -- the server sends codes as strings ("200")
  if resultCode and not data.passives then
    if resultCode == 200 then
      local spent = plannedCost()
      plan = {}
      setMessage(spent > 0 and ('Saved: ' .. spent .. ' points spent.') or 'Done.', true)
      request('getPassiveAbilitities')
    else
      setMessage(data.message or RESULT_TEXT[resultCode] or ('The server refused (' .. resultCode .. ').'), false)
      modules.game_textmessage.displayFailureMessage(data.message or RESULT_TEXT[resultCode] or ('Error ' .. resultCode))
    end
  end
  if type(data.stats) == 'table' then
    stats = readStats(data.stats)
    if selectedCategory == STATS_TAB then
      refresh()
    end
    return
  end
  if type(data.points) == 'number' then
    points = data.points
  end
  if type(data.resetPrice) == 'number' then
    resetPrice = data.resetPrice
  end
  if type(data.classInfo) == 'table' then
    classInfo = data.classInfo
  end
  if type(data.paths) == 'table' then
    paths = data.paths
  end
  if type(data.categories) == 'table' then
    categories = data.categories
  end
  if type(data.passives) == 'table' then
    passives = data.passives
    plan = {}
    showPassivesWithCooldowns()
    requestStats()  -- after a reset or new ranks
  end
  if passives and window:isVisible() then
    refresh()
  end
  -- passive cooldowns, shown with the spell cooldowns
  if modules.game_cooldown and modules.game_cooldown.onPassiveCooldown then
    if type(data.passiveCooldown) == 'table' then
      modules.game_cooldown.onPassiveCooldown(data.passiveCooldown)
    end
    if type(data.cooldowns) == 'table' then
      for i, cooldown in ipairs(data.cooldowns) do
        if i > 50 then break end
        modules.game_cooldown.onPassiveCooldown(cooldown)
      end
    end
  end
end
