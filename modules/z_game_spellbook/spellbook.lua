-- Spell book (opcode 12): every gold spell of the player's class (class spells and the spells of its
-- three paths) with its price and state, and the free buff spells of the paths, as the server decides it.
-- Nothing is bought here: the class's spell teacher (`teacher` in the answer: Eryn, Soya or Tyoric) teaches
-- spells for gold, signature spells are learned in the Paths window. Stock clients use !spells instead.

SPELLBOOK_OPCODE = 12

local COLOR = { gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', path = '#ef9a8a' }
local CLASS_COLOR = { Mage = '#5b8def', Knight = '#d9534a', Ranger = '#5fae5a' }
local PATH_COLOR = {  -- the planner page's path colours, if the Paths window has not loaded them yet
  Wizard = '#f0743a', Sage = '#43c0c9', Shaman = '#b07ad8', Warrior = '#e0483e', Guardian = '#5d8fc0',
  Templar = '#e3c14b', Hunter = '#6fbf4f', Assassin = '#9acd32', Rogue = '#a9aed0',
}
local STANDING_TEXT = { main = '(main path)', side = '(side path)', third = 'Tier I' }
local TIER_NAMES = { 'Tier I', 'Tier II', 'Tier III' }
local STATE_COLOR = { known = COLOR.good, buyable = COLOR.gold, level = COLOR.dim, path = COLOR.path }
local FILTERS = { { id = 'all', text = 'All' }, { id = 'known', text = 'Known' }, { id = 'buyable', text = 'Can buy' }, { id = 'locked', text = 'Locked' } }

window = nil
topButton = nil

book = nil        -- list of {name, words, level, price, path, tier, state, quest, text, free, how}
known = nil       -- words -> true: the spells the character can cast, from the server (gamemasters: all)
teacher = nil     -- the spell teacher of the class, from the answer (nil on servers that don't send it)
local group = 'All'
local filter = 'all'
local selectedName = nil
local iconByWords = nil

----------------------------------------------------------------------------------------------------
-- Module

function init()
  connect(g_game, { onEnterGame = online, onGameEnd = offline })
  window = g_ui.displayUI('spellbook')
  window:hide()
  topButton = modules.client_topmenu.addRightGameToggleButton('spellBookButton', tr('Spell book'), '/images/topbuttons/spelllist', toggle, false, 4)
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
  window:destroy()
  topButton:destroy()
  window, topButton = nil, nil
end

function online()
  ProtocolGame.registerExtendedJSONOpcode(SPELLBOOK_OPCODE, onExtendedOpcode)
  topButton:show()
end

function offline()
  ProtocolGame.unregisterExtendedJSONOpcode(SPELLBOOK_OPCODE, onExtendedOpcode)
  book, known, selectedName, group, filter = nil, nil, nil, 'All', 'all'
  hide()
end

-- Is this spell (a SpellInfo entry) one of the character's? learnedOnly: it can cast it now, otherwise
-- every spell of its class counts. Servers that don't send the lists: the vocations of the entry.
function isMySpell(spell, learnedOnly)
  if known then
    local words = spell.words:lower()
    if known[words] or learnedOnly then
      return known[words] == true
    end
    for _, entry in ipairs(book or {}) do
      if entry.words:lower() == words then return true end
    end
    return false
  end
  local player = g_game.getLocalPlayer()
  local vocation = player and VocationClientToServer[player:getVocation()] or 0
  return vocation == 0 or table.contains(spell.vocations, vocation)
end

function request()
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(SPELLBOOK_OPCODE, { action = 'getKnownSpells' })
  end
end

function toggle()
  if window:isVisible() then
    hide()
  else
    show()
  end
end

function show()
  request()
  window:show()
  window:raise()
  window:focus()
  topButton:setOn(true)
end

function hide()
  window:hide()
  topButton:setOn(false)
end

function openPaths()
  if modules.z_game_paths then
    modules.z_game_paths.show()
  end
end

----------------------------------------------------------------------------------------------------
-- Data

local function paths()
  return modules.z_game_paths and modules.z_game_paths.paths or {}
end

local function classInfo()
  return modules.z_game_paths and modules.z_game_paths.classInfo or {}
end

local function pathColor(name)
  for _, path in ipairs(paths()) do
    if path.name == name and path.color then
      return path.color
    end
  end
  return PATH_COLOR[name] or COLOR.gold
end

local function classColor()
  local info = classInfo()
  return info.color or CLASS_COLOR[info.class] or COLOR.gold
end

local function entryColor(entry)
  return entry.path and pathColor(entry.path) or classColor()
end

local function isLocked(entry)
  return entry.state == 'level' or entry.state == 'path'
end

local function stateText(entry)
  if entry.state == 'known' then
    return 'Known'
  elseif entry.state == 'buyable' then
    return 'Can buy'
  elseif entry.state == 'level' then
    return 'Needs level ' .. entry.level
  elseif entry.free then
    return 'Needs ' .. (entry.path or 'path')
  elseif entry.state == 'path' then
    return 'Needs ' .. (entry.path or '') .. ' ' .. (TIER_NAMES[entry.tier] or '')
  end
  return entry.state or ''
end

local function howText(entry)
  if entry.state == 'known' then
    return 'You know this spell.'
  elseif entry.free then
    return entry.how or ''
  elseif entry.state == 'buyable' then
    return 'Ask ' .. (teacher or 'your spell teacher') .. ' to teach it to you for ' .. entry.price .. ' gold.'
  elseif entry.state == 'level' then
    return 'You can buy it from level ' .. entry.level .. '.'
  elseif entry.state == 'path' then
    return 'Own any ability in ' .. entry.path .. ' ' .. (TIER_NAMES[entry.tier] or '') .. ' (Paths window) to buy it.'
      .. (entry.tier == 3 and ' Only your main path reaches Tier III.' or '')
  end
  return ''
end

local function formatGold(n)
  local text = tostring(math.floor(tonumber(n) or 0))
  while true do
    local changed
    text, changed = text:gsub('^(-?%d+)(%d%d%d)', '%1,%2')
    if changed == 0 then
      return text
    end
  end
end

local function iconFor(words)
  if not iconByWords then
    iconByWords = {}
    for name, info in pairs(SpellInfo and SpellInfo['Default'] or {}) do
      if info.words then
        local ok, id = pcall(Spells.getClientId, name)
        if ok and id then
          iconByWords[info.words:lower()] = id
        end
      end
    end
  end
  return words and iconByWords[words:lower()]
end

local function setIcon(widget, words, color)
  local id = iconFor(words)
  if id then
    widget:setImageSource(SpelllistSettings['Default'].iconFile)
    widget:setImageClip(Spells.getImageClip(id, 'Default'))
    widget:setBackgroundColor('alpha')
    widget:setText('')
  else
    -- runes and spells without a client icon: a small coloured badge
    widget:setImageSource('')
    widget:setBackgroundColor('#24211e')
    widget:setBorderWidth(1)
    widget:setBorderColor(color)
  end
end

local function priceText(entry)
  return entry.free and 'Free' or formatGold(entry.price)
end

local function groupOf(entry)
  return entry.path or 'Class'
end

local function matches(entry, query)
  if group ~= 'All' and groupOf(entry) ~= group then
    return false
  end
  if filter == 'locked' then
    if not isLocked(entry) then return false end
  elseif filter ~= 'all' and entry.state ~= filter then
    return false
  end
  if query ~= '' then
    return entry.name:lower():find(query, 1, true) or (entry.words or ''):lower():find(query, 1, true)
  end
  return true
end

----------------------------------------------------------------------------------------------------
-- Drawing

local function fillColumns(columns, entry)
  local name = columns:getChildById('name')
  name:setText(entry.name)
  name:setColor(entryColor(entry))
  columns:getChildById('words'):setText(entry.words or '')
  columns:getChildById('level'):setText(entry.level)
  columns:getChildById('gold'):setText(priceText(entry))
  local state = columns:getChildById('state')
  -- the column is narrow: "Guardian Tier II" there, "Needs Guardian Tier II" in the details
  state:setText(stateText(entry):gsub('^Needs (%u)', '%1') .. ((entry.quest and entry.state ~= 'known') and ' \183 quest' or ''))
  state:setColor(STATE_COLOR[entry.state] or COLOR.dim)
end

local function drawSummary()
  local info = classInfo()
  local className = window:recursiveGetChildById('className')
  className:setText(info.vocation or info.class or 'Spell book')
  className:setColor(classColor())
  local player = g_game.getLocalPlayer()
  local parts = { 'level ' .. (player and player:getLevel() or 0) }
  for _, path in ipairs(paths()) do
    if path.standing and path.standing ~= 'none' then
      parts[#parts + 1] = path.name .. ' ' .. (STANDING_TEXT[path.standing] or path.standing)
    end
  end
  window:recursiveGetChildById('classLine'):setText('\183 ' .. table.concat(parts, ', '))
  local known, buyable, locked = 0, 0, 0
  for _, entry in ipairs(book or {}) do
    if entry.state == 'known' then known = known + 1
    elseif entry.state == 'buyable' then buyable = buyable + 1
    else locked = locked + 1 end
  end
  window:recursiveGetChildById('counts'):setText(known .. ' known  \183  ' .. buyable .. ' to buy  \183  ' .. locked .. ' locked')
end

local function drawGroups()
  local panel = window:recursiveGetChildById('groups')
  panel:destroyChildren()
  local names = { { 'All', COLOR.gold }, { 'Class', classColor() } }
  local seen = {}
  for _, entry in ipairs(book or {}) do
    if entry.path and not seen[entry.path] then
      seen[entry.path] = true
      names[#names + 1] = { entry.path, pathColor(entry.path) }
    end
  end
  -- the group buttons share the row's width
  local gap = 4
  local buttonWidth = math.floor((panel:getWidth() - gap * (#names - 1)) / math.max(1, #names))
  for index, def in ipairs(names) do
    local name, color = def[1], def[2]
    local count = 0
    for _, entry in ipairs(book or {}) do
      if name == 'All' or groupOf(entry) == name then count = count + 1 end
    end
    local button = g_ui.createWidget('BookGroup', panel)
    if buttonWidth > 80 then
      button:setWidth(buttonWidth)
    end
    if index == #names then
      button:setMarginRight(0)
    end
    button:getChildById('dot'):setBackgroundColor(color)
    button:getChildById('name'):setText(name)
    button:getChildById('count'):setText(count)
    button:setOn(group == name)
    button.onClick = function()
      group = name
      drawGroups()
      refreshList()
    end
  end
end

local function drawFilters()
  local panel = window:recursiveGetChildById('filters')
  panel:destroyChildren()
  for _, def in ipairs(FILTERS) do
    local button = g_ui.createWidget('BookFilter', panel)
    button:setText(def.text)
    button:setOn(filter == def.id)
    button:setColor(filter == def.id and COLOR.gold or COLOR.ink)
    button.onClick = function()
      filter = def.id
      drawFilters()
      refreshList()
    end
  end
end

local function drawDetail()
  local detail = window:recursiveGetChildById('detail')
  local entry
  for _, e in ipairs(book or {}) do
    if e.name == selectedName then entry = e end
  end
  detail:setVisible(entry ~= nil)
  if not entry then
    return
  end
  local color = entryColor(entry)
  setIcon(detail:getChildById('icon'), entry.words, color)
  local kind = entry.path and (entry.path .. ' path spell \183 ' .. (TIER_NAMES[entry.tier] or '')) or ((classInfo().class or 'Class') .. ' class spell')
  detail:getChildById('kind'):setText(kind)
  local name = detail:getChildById('name')
  name:setText(entry.name)
  name:setColor(color)
  detail:getChildById('words'):setText(entry.words or '')
  local function row(id, key, value, valueColor)
    local widget = detail:getChildById(id)
    widget:getChildById('key'):setText(key)
    widget:getChildById('value'):setText(value)
    widget:getChildById('value'):setColor(valueColor or COLOR.ink)
  end
  row('rowLevel', 'Level', tostring(entry.level))
  row('rowPrice', 'Price', priceText(entry) .. (entry.free and '' or ' gold'), COLOR.gold)
  row('rowState', 'State', stateText(entry), STATE_COLOR[entry.state])
  detail:getChildById('how'):setText((entry.text and entry.text:gsub('^%l', string.upper) .. '.\n\n' or '') .. howText(entry))
  detail:getChildById('quest'):setVisible(entry.quest == true)
end

local listView = nil

function refreshList()
  if not window then
    return
  end
  local list = window:recursiveGetChildById('list')
  local query = window:recursiveGetChildById('search'):getText():lower():trim()
  local view = tostring(group) .. '/' .. tostring(filter) .. '/' .. query  -- another choice or search starts at the top
  local restoreScroll = list:rebuildChildren(view ~= listView)
  listView = view
  local visible = {}
  for _, entry in ipairs(book or {}) do
    if matches(entry, query) then
      visible[#visible + 1] = entry
    end
  end
  local selectedVisible = false
  for _, entry in ipairs(visible) do
    selectedVisible = selectedVisible or entry.name == selectedName
  end
  if not selectedVisible and visible[1] then
    selectedName = visible[1].name  -- keep the details on a spell the list shows
  end
  local shown = 0
  for _, entry in ipairs(visible) do
    do
      shown = shown + 1
      local row = g_ui.createWidget('BookRow', list)
      local on = entry.name == selectedName
      row:setOn(on)
      row:getChildById('mark'):setBackgroundColor(on and COLOR.gold or 'alpha')
      setIcon(row:getChildById('icon'), entry.words, entryColor(entry))
      fillColumns(row:getChildById('columns'), entry)
      if isLocked(entry) then
        row:getChildById('columns'):setOpacity(0.7)
      end
      row.onClick = function()
        selectedName = entry.name
        refreshList()
      end
    end
  end
  local empty = window:recursiveGetChildById('empty')
  empty:setText(#(book or {}) == 0 and tr('Choose a class first: the spell book shows the spells of your class.') or tr('No spell matches.'))
  empty:setVisible(shown == 0)
  restoreScroll()
  drawDetail()
end

function refresh()
  if not window or not book then
    return
  end
  local footnote = window:recursiveGetChildById('footnote')
  if footnote and teacher then
    footnote:setText(tr('Spells are taught for gold by %s, not here. Signature spells are learned in the Paths window; your path teaches its buff spells for free.', teacher))
  end
  if not selectedName and book[1] then
    selectedName = book[1].name
  end
  local header = window:recursiveGetChildById('listHeader')
  local labels = { name = 'Spell', words = 'Words', level = 'Level', gold = 'Gold', state = 'State' }
  for id, text in pairs(labels) do
    local label = header:getChildById(id)
    label:setText(text)
    label:setColor(COLOR.dim)
  end
  drawSummary()
  drawGroups()
  drawFilters()
  refreshList()
end

----------------------------------------------------------------------------------------------------
-- Answers

local function validEntry(entry)
  return type(entry) == 'table' and type(entry.name) == 'string' and type(entry.level) == 'number'
    and type(entry.price) == 'number' and type(entry.state) == 'string'
    and (entry.text == nil or type(entry.text) == 'string') and (entry.how == nil or type(entry.how) == 'string')
end

function onExtendedOpcode(protocol, code, data)
  if type(data) ~= 'table' then
    return
  end
  if tonumber(data.code) == 405 then
    modules.game_textmessage.displayFailureMessage(data.message or ('Spells are learned in the Paths window and from ' .. (teacher or 'your spell teacher') .. '.'))
  end
  if type(data.teacher) == 'string' then
    teacher = data.teacher
  end
  if type(data.known_spells) == 'table' then
    known = {}
    for _, words in ipairs(data.known_spells) do
      if type(words) == 'string' then known[words:lower()] = true end
    end
  end
  if type(data.spell_book) == 'table' then
    book = {}
    for _, entry in ipairs(data.spell_book) do
      if validEntry(entry) then
        book[#book + 1] = entry
      end
    end
    if selectedName then
      local still = false
      for _, entry in ipairs(book) do still = still or entry.name == selectedName end
      if not still then selectedName = nil end
    end
    if window:isVisible() then
      refresh()
    end
  end
  modules.game_actionbar.onKnownSpells()
  modules.client_options.onKnownSpells()
end
