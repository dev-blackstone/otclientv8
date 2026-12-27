-- Professions and Crafting windows (opcode 13). The server decides everything: what a recipe needs, the
-- success chance, the profession levels and stages. Learning, advancing and forgetting a profession
-- happen only at a profession trainer NPC. Stock clients use !professions and !craft instead.

CRAFTING_OPCODE = 13

local COLOR = { gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', bad = '#ef6a54' }
local PROFESSION_COLOR = {
  mining = '#b0a49a', woodcutting = '#9a7a4a', herbalism = '#6fbf4f', skinning = '#c98a5a',
  smithing = '#8fa6c0', woodworking = '#c9a15a', leatherworking = '#a8744a', alchemy = '#b07ad8',
  enchanting = '#43c0c9', cooking = '#e0766e', fishing = '#5b8def',
}
local SKILLUP_COLOR = { orange = '#f0a040', yellow = '#e6d24a', green = '#4fbf4f', grey = '#8a8a8a', red = '#ef6a54' }
local QUALITY_COLOR = { normal = '#3ccf3c', fine = '#5b8def', masterwork = '#b07ad8' }
local KIND_TEXT = { gathering = 'Gathering', crafting = 'Crafting', everyone = 'For everyone' }

professionsWindow = nil
craftingWindow = nil
ordersWindow = nil
professionsButton = nil
craftingButton = nil

info = nil       -- getProfessions answer: {professions = {...}, maxMain, mainCount, learnPrice, learnLevel}
recipes = nil    -- getRecipes answer (learned recipes; empty tables stand for unknown ones)
orders = nil     -- getOrders answer: {tokens, reset, near, orders = {...}}
local trainers = {}      -- NPC name -> profession key, for the icon next to a trainer's speech bubble
local selected = nil
local cooldownUntil = 0
local filter = 'all'
local collapsed = {}     -- profession key -> true: its recipes are folded away
local FILTERS = {
  { id = 'all', text = 'All' },
  { id = 'craftable', text = 'Can craft', tooltip = 'Your profession and character level are high enough' },
  { id = 'materials', text = 'Materials', tooltip = 'You can craft it and carry all the materials' },
}
local DIFFICULTY = { safe = { 'Safe', '#a39c91' }, basic = { 'Basic', '#a39c91' }, normal = { 'Normal', '#dfdfdf' }, hard = { 'Hard', '#f0a040' }, masterpiece = { 'Masterpiece', '#b07ad8' } }
local pickedStats = {}   -- recipe name -> the stat picked for gear (nil: the server picks one at random)

----------------------------------------------------------------------------------------------------
-- Module

-- the profession icon of a trainer; drawn by creature.cpp in the slot other creatures use for the summon icon
local function setTrainerIcon(creature)
  local key = creature:isNpc() and trainers[creature:getName()]
  if key then
    creature:setTypeTexture('/images/game/npcicons/profession_' .. key)
  end
end

local function setTrainers(list)
  trainers = {}
  for _, entry in ipairs(list) do
    -- the key becomes a file name: only the ones we have an icon for
    if type(entry) == 'table' and type(entry.trainers) == 'table' and PROFESSION_COLOR[entry.key] and entry.key ~= 'fishing' then
      for _, name in ipairs(entry.trainers) do
        trainers[tostring(name)] = entry.key
      end
    end
  end
  local player = g_game.getLocalPlayer()
  if player and player:getPosition() then
    for _, creature in ipairs(g_map.getSpectators(player:getPosition(), true)) do
      setTrainerIcon(creature)
    end
  end
end

function init()
  connect(g_game, { onEnterGame = online, onGameEnd = offline })
  connect(Creature, { onTypeChange = setTrainerIcon })  -- called whenever the server sends a creature
  professionsWindow = g_ui.displayUI('professions')
  professionsWindow:hide()
  craftingWindow = g_ui.displayUI('crafting')
  craftingWindow:hide()
  ordersWindow = g_ui.displayUI('orders')
  ordersWindow:hide()
  professionsButton = modules.client_topmenu.addRightGameToggleButton('professionsButton', tr('Professions'), 'professions', toggleProfessions, false, 10)
  craftingButton = modules.client_topmenu.addRightGameToggleButton('craftingButton', tr('Crafting'), 'crafting', toggleCrafting, false, 10)
  if g_game.isOnline() then
    online()
  end
end

function terminate()
  if g_game.isOnline() then
    offline()
  end
  disconnect(g_game, { onEnterGame = online, onGameEnd = offline })
  disconnect(Creature, { onTypeChange = setTrainerIcon })
  professionsWindow:destroy()
  craftingWindow:destroy()
  ordersWindow:destroy()
  ordersWindow = nil
  professionsButton:destroy()
  craftingButton:destroy()
  professionsWindow, craftingWindow, professionsButton, craftingButton = nil, nil, nil, nil
end

function online()
  ProtocolGame.registerExtendedJSONOpcode(CRAFTING_OPCODE, onExtendedOpcode)
  professionsButton:show()
  craftingButton:show()
  -- for the Skills window; the server pushes changes later
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(CRAFTING_OPCODE, { action = 'getProfessions' })
  end
end

function offline()
  ProtocolGame.unregisterExtendedJSONOpcode(CRAFTING_OPCODE, onExtendedOpcode)
  info, recipes, selected, orders = nil, nil, nil, nil
  trainers = {}
  hideProfessions()
  hideCrafting()
  hideOrders()
end

local function send(data)
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(CRAFTING_OPCODE, data)
  end
end

local function showWindow(window, button)
  window:show()
  window:raise()
  window:focus()
  button:setOn(true)
end

function showProfessions()
  send({ action = 'getProfessions' })
  showWindow(professionsWindow, professionsButton)
end

function hideProfessions()
  professionsWindow:hide()
  professionsButton:setOn(false)
end

function toggleProfessions()
  if professionsWindow:isVisible() then hideProfessions() else showProfessions() end
end

function showCrafting()
  send({ action = 'getRecipes' })
  showWindow(craftingWindow, craftingButton)
end

function hideCrafting()
  craftingWindow:hide()
  craftingButton:setOn(false)
end

function toggleCrafting()
  if craftingWindow:isVisible() then hideCrafting() else showCrafting() end
end

function showOrders()
  send({ action = 'getOrders' })
  ordersWindow:show()
  ordersWindow:raise()
  ordersWindow:focus()
end

function hideOrders()
  if ordersWindow then
    ordersWindow:hide()
  end
end

----------------------------------------------------------------------------------------------------
-- Professions window

local function professionColor(key)
  return PROFESSION_COLOR[key] or COLOR.gold
end

-- the NPC that teaches a profession; an older server doesn't name one
local function trainerOf(entry)
  return type(entry.trainer) == 'string' and entry.trainer or 'a trainer'
end

local function fillCard(card, entry)
  local color = professionColor(entry.key)
  card:getChildById('stripe'):setBackgroundColor(color)
  local name = card:getChildById('name')
  name:setText(entry.name)
  name:setColor(entry.known and color or COLOR.dim)
  -- the section heading already says "For everyone"
  card:getChildById('kind'):setText(entry.kind ~= 'everyone' and KIND_TEXT[entry.kind] or '')
  local bar = card:getChildById('bar')
  local fill = bar:getChildById('fill')
  local unlocks = {}
  for _, unlock in ipairs(entry.unlocks or {}) do
    unlocks[#unlocks + 1] = 'level ' .. unlock.level .. ': ' .. unlock.text
  end
  local unlockText = #unlocks > 0 and ('Opens ' .. table.concat(unlocks, '; ')) or ''

  if entry.known then
    local level = card:getChildById('level')
    level:setText('Level ' .. (entry.level or 1) .. (entry.cap and (' of ' .. entry.cap) or '') .. ' \183 ' .. (entry.percent or 0) .. '%')
    fill:setBackgroundColor(color)
    card.percent = math.min(100, math.max(0, entry.percent or 0))
    local stageText
    if entry.stage then
      stageText = entry.stage .. (entry.nextStage and (' \183 next: ' .. entry.nextStage.name .. ' for ' .. entry.nextStage.price
        .. ' gold from level ' .. entry.nextStage.characterLevel .. ' at ' .. trainerOf(entry)) or ' \183 highest stage')
    else
      stageText = 'Everyone can do this; it does not count as a profession.'
    end
    if entry.cap and entry.level and entry.level >= entry.cap and entry.nextStage then
      stageText = 'At the ' .. entry.stage .. ' cap: learn ' .. entry.nextStage.name .. ' at ' .. trainerOf(entry) .. ' to advance (' .. entry.nextStage.price .. ' gold).'
    end
    card:getChildById('line1'):setText(stageText)
    -- focus picks (made at a trainer): the picks on the card, every slot with both options in the tooltip
    local picks, focusLines = {}, {}
    for _, focus in ipairs(type(entry.focus) == 'table' and entry.focus or {}) do
      local options = type(focus.options) == 'table' and focus.options or {}
      local picked = focus.picked and options[focus.picked]
      if picked then picks[#picks + 1] = picked.name end
      local optionText = {}
      for i, option in ipairs(options) do
        optionText[i] = (option.name or '') .. ' (' .. (option.text or '') .. ')' .. (focus.picked == i and ' *' or '')
      end
      focusLines[#focusLines + 1] = (focus.specialisation and 'Specialisation' or 'Focus') .. ' at level ' .. (focus.level or 0) .. ': ' .. table.concat(optionText, ' or ')
    end
    local line2 = entry.perk and ('Perk: ' .. entry.perk) or unlockText
    if #picks > 0 then
      line2 = 'Focus: ' .. table.concat(picks, ', ') .. (entry.perk and (' \183 Perk: ' .. entry.perk) or '')
    end
    card:getChildById('line2'):setText(line2)
    if #focusLines > 0 then
      unlockText = unlockText .. (unlockText ~= '' and '\n' or '') .. table.concat(focusLines, '\n') .. '\nPick or change focuses at ' .. trainerOf(entry) .. '.'
    end
  else
    card:getChildById('level'):setText('Not learned')
    card:getChildById('level'):setColor(COLOR.dim)
    fill:setWidth(0)
    card:getChildById('line1'):setText(trainerOf(entry):gsub('^%l', string.upper) .. ' teaches it for ' .. (info.learnPrice or 0) .. ' gold from level ' .. (info.learnLevel or 0) .. '.')
    card:getChildById('line2'):setText(unlockText)
    card:setOpacity(0.75)
  end
  card:setTooltip(unlockText ~= '' and unlockText or nil)
end

function refreshProfessions()
  if not info or not professionsWindow then
    return
  end
  professionsWindow:recursiveGetChildById('count'):setText('Your professions: ' .. (info.mainCount or 0) .. ' of ' .. (info.maxMain or 2)
    .. '  \183  Tokens: ' .. (tonumber(info.tokens) or 0))
  local cards = professionsWindow:recursiveGetChildById('cards')
  local restoreScroll = cards:rebuildChildren()
  local sections = {
    { title = 'Your professions', test = function(e) return e.known and e.kind ~= 'everyone' end },
    { title = 'For everyone', test = function(e) return e.kind == 'everyone' end },
    { title = 'Other professions', test = function(e) return not e.known and e.kind ~= 'everyone' end },
  }
  for _, section in ipairs(sections) do
    local entries = {}
    for _, entry in ipairs(info.professions or {}) do
      if type(entry) == 'table' and section.test(entry) then
        entries[#entries + 1] = entry
      end
    end
    if #entries > 0 then
      g_ui.createWidget('ProfSection', cards):setText(section.title)
      for _, entry in ipairs(entries) do
        local card = g_ui.createWidget('ProfessionCard', cards)
        fillCard(card, entry)
      end
    end
  end
  -- bar widths are only known after layout
  scheduleEvent(function()
    if not professionsWindow then
      return
    end
    for _, card in ipairs(cards:getChildren()) do
      -- wrapped lines make a card taller
      local line2 = card:getChildById('line2')
      if line2 then
        card:setHeight(math.max(78, line2:getY() + line2:getHeight() - card:getY() + 7))
      end
      if card.percent then
        local bar = card:getChildById('bar')
        bar:getChildById('fill'):setWidth(math.floor(math.max(0, bar:getWidth() - 2) * card.percent / 100))
      end
    end
    restoreScroll()
  end, 50)
end

----------------------------------------------------------------------------------------------------
-- Work Orders window

local function waitText(seconds)
  seconds = tonumber(seconds) or 0
  if seconds >= 3600 then
    if seconds >= 86400 then
      return math.floor(seconds / 86400) .. 'd ' .. math.floor(seconds % 86400 / 3600) .. 'h'
    end
    return math.floor(seconds / 3600) .. 'h ' .. math.floor((seconds % 3600) / 60) .. 'min'
  end
  return math.ceil(seconds / 60) .. 'min'
end

-- asks for the three weekly rewards; the server opens them as cards (game_bounty)
function openOrderReward()
  send({ action = 'orderReward' })
end

-- orders.weekly: {filled, needed, rewards = waiting to be chosen, reset}
local function refreshWeekly()
  if orders.novice then  -- the simple orders of Solaris: no tokens, no weekly reward
    ordersWindow:recursiveGetChildById('weeklyTitle'):setText('Small jobs for beginners')
    ordersWindow:recursiveGetChildById('weeklyHint'):setText('Bigger orders with profession tokens wait on the mainland.')
    ordersWindow:recursiveGetChildById('rewardButton'):setVisible(false)
    return
  end
  ordersWindow:recursiveGetChildById('rewardButton'):setVisible(true)
  local weekly = type(orders.weekly) == 'table' and orders.weekly or {}
  local filled, needed, rewards = tonumber(weekly.filled) or 0, tonumber(weekly.needed) or 0, tonumber(weekly.rewards) or 0
  local hint = 'Fill ' .. needed .. ' orders in a week to choose one of three rewards.'
  if rewards > 0 then
    hint = orders.near and 'Your reward is ready.' or 'Your reward is ready. Choose it at a notice board.'
  elseif filled >= needed then
    hint = 'Taken. The next one starts in ' .. waitText(weekly.reset) .. '.'
  end
  ordersWindow:recursiveGetChildById('weeklyTitle'):setText('Weekly reward: ' .. filled .. ' of ' .. needed .. ' orders filled')
  ordersWindow:recursiveGetChildById('weeklyHint'):setText(hint)
  ordersWindow:recursiveGetChildById('rewardButton'):setEnabled(rewards > 0 and orders.near == true)
end

function refreshOrders()
  if not orders or not ordersWindow then
    return
  end
  ordersWindow:recursiveGetChildById('tokens'):setText(orders.novice and '' or 'Profession tokens: ' .. (tonumber(orders.tokens) or 0))
  ordersWindow:recursiveGetChildById('hint'):setText((orders.near and 'Fill orders with the items in your backpack and bags.'
    or 'Stand at a notice board to fill orders.') .. ' New orders in ' .. waitText(orders.reset) .. '.' ..
    (orders.novice and '' or ' Profession trainers teach rare recipes for tokens.'))
  refreshWeekly()
  local rows = ordersWindow:recursiveGetChildById('rows')
  local restoreScroll = rows:rebuildChildren()
  local list = type(orders.orders) == 'table' and orders.orders or {}
  ordersWindow:recursiveGetChildById('empty'):setVisible(#list == 0)
  for _, order in ipairs(list) do
    if type(order) == 'table' then
      local row = g_ui.createWidget('OrderRow', rows)
      row:getChildById('stripe'):setBackgroundColor(professionColor(order.profession))
      row:getChildById('item'):setItemId(tonumber(order.clientId) or 0)
      local count, have = tonumber(order.count) or 0, tonumber(order.have) or 0
      row:getChildById('name'):setText(count .. 'x ' .. tostring(order.name or ''))
      row:getChildById('detail'):setText(tostring(order.professionName or '') .. '  \183  ' ..
        (order.done and 'done' or (have .. ' of ' .. count)) .. '  \183  ' ..
        (type(order.reward) == 'string' and order.reward or (tonumber(order.gold) or 0) .. ' gold') ..
        ((tonumber(order.tokens) or 0) == 0 and '' or ', ' .. order.tokens .. (tonumber(order.tokens) == 1 and ' token' or ' tokens')))
      local fill = row:getChildById('fill')
      if order.done then
        fill:setText(tr('Done'))
        fill:setEnabled(false)
      else
        fill:setEnabled(orders.near == true and have >= count)
        fill.onClick = function()
          send({ action = 'fillOrder', profession = order.profession, slot = order.slot })
        end
      end
    end
  end
  restoreScroll()
end

----------------------------------------------------------------------------------------------------
-- Crafting window

local function recipeTitle(recipe)
  return (recipe.name or ''):gsub('^%l', string.upper)
end

local function setResult(text, color)
  local result = craftingWindow:recursiveGetChildById('result')
  result:setText(text or '')
  result:setColor(color or COLOR.dim)
end

-- the stat picker of gear recipes: "Random" lets the server pick, the others are the recipe's list
local function fillStats(detail, recipe)
  local panel = detail:getChildById('stats')
  panel:destroyChildren()
  local stats = type(recipe.stats) == 'table' and recipe.stats or {}
  detail:getChildById('statsCaption'):setVisible(#stats > 0)
  panel:setVisible(#stats > 0)
  if #stats == 0 then
    return
  end
  local options = { false }
  for _, stat in ipairs(stats) do options[#options + 1] = stat end
  local row, used = nil, 0
  for _, stat in ipairs(options) do
    row = row or g_ui.createWidget('CraftStatRow', panel)
    local button = g_ui.createWidget('CraftStat', row)
    button:setText(stat and g_tooltip.getStatName(stat) or tr('Random'))
    button:setOn((pickedStats[recipe.name] or false) == stat)
    button.onClick = function()
      pickedStats[recipe.name] = stat or nil
      drawDetail()
    end
    -- too many stats for one line go on in the next one
    local width = button:getWidth() + button:getMarginRight()
    if used > 0 and used + button:getWidth() > panel:getWidth() then
      row, used = g_ui.createWidget('CraftStatRow', panel), 0
      button:setParent(row)
    end
    used = used + width
  end
end

local function fillSlots(panel, entries, minimum)
  panel:destroyChildren()
  local count = math.max(minimum or 0, #(entries or {}))
  for i = 1, count do
    local slot = g_ui.createWidget('CraftSlot', panel)
    local entry = entries and entries[i]
    if type(entry) == 'table' and entry.clientId then
      slot:setItemId(entry.clientId)
      slot:setItemCount(entry.count or 1)
      slot:setShowCountAlways((entry.count or 1) > 1)  -- also for materials that do not stack
      slot:setTooltip(entry.name)
    end
  end
end

function drawDetail()
  local detail = craftingWindow:recursiveGetChildById('detail')
  local craftButton = craftingWindow:recursiveGetChildById('craftButton')
  local recipe
  for _, r in ipairs(recipes or {}) do
    if r.name and r.name == selected then recipe = r end
  end
  detail:setVisible(recipe ~= nil)
  if not recipe then
    craftButton:setEnabled(false)
    return
  end
  local item = detail:getChildById('item')
  item:setItemId(recipe.clientId)
  item:setItemCount(recipe.count or 1)
  detail:getChildById('name'):setText(recipeTitle(recipe))
  local professionLine = ''
  if recipe.everyone then
    professionLine = tr('Everyone can make this, without a profession')
  elseif recipe.professionName then
    professionLine = recipe.professionName .. ' level ' .. (recipe.level or 1)
    professionLine = professionLine .. (recipe.skill and (' \183 yours: ' .. recipe.skill) or ' \183 not your profession')
  end
  local professionLabel = detail:getChildById('profession')
  professionLabel:setText(professionLine)
  professionLabel:setColor(recipe.everyone and COLOR.good or recipe.color and SKILLUP_COLOR[recipe.color] or COLOR.dim)
  local difficulty = DIFFICULTY[recipe.difficulty]
  local difficultyLabel = detail:getChildById('difficulty')
  local character = tonumber(recipe.characterLevel)
  difficultyLabel:setText((difficulty and difficulty[1] .. ' recipe' or '') ..
    (character and (difficulty and ' \183 ' or '') .. 'character level ' .. character or ''))
  difficultyLabel:setColor(difficulty and difficulty[2] or COLOR.dim)
  local description = recipe.description or ''
  if recipe.fromGround then
    description = 'Made on the ground.' .. (description ~= '' and '\n' or '') .. description
  end
  detail:getChildById('description'):setText(description)
  local chance = detail:getChildById('chance')
  if recipe.blocked then
    chance:setText(recipe.blocked)
    chance:setColor(COLOR.bad)
  elseif recipe.success and recipe.success < 100 then
    chance:setText('Success ' .. recipe.success .. '% \183 on a failure you lose about ' .. (recipe.loss or 0) .. '% of the materials.')
    chance:setColor(COLOR.gold)
  else
    chance:setText('Always succeeds.')
    chance:setColor(COLOR.good)
  end
  -- gear: the chances of a fine or masterwork result, from the server
  if not recipe.blocked and (recipe.fine or recipe.masterwork) then
    local fine, masterwork = tonumber(recipe.fine) or 0, tonumber(recipe.masterwork) or 0
    if fine + masterwork > 0 then
      chance:setText(chance:getText() .. '\nFine ' .. fine .. '% \183 Masterwork ' .. masterwork .. '% (only on a success)')
    else
      chance:setText(chance:getText() .. '\nNormal quality; fine and masterwork need more levels above the recipe.')
    end
  end
  fillStats(detail, recipe)
  fillSlots(detail:getChildById('resources'), recipe.resources, 9)  -- the 3x3 grid with its empty cells: the shape matters
  fillSlots(detail:getChildById('tools'), recipe.tools, 3)
  fillSlots(detail:getChildById('station'), recipe.craftStation, 3)
  craftButton:setEnabled(not recipe.blocked and os.time() >= cooldownUntil)
end

local function matchesFilter(recipe, search)
  if filter ~= 'all' and recipe.blocked or filter == 'materials' and not recipe.enough then
    return false
  end
  if search == '' or recipe.name:lower():find(search, 1, true) then
    return true
  end
  for _, resource in ipairs(type(recipe.resources) == 'table' and recipe.resources or {}) do
    if type(resource) == 'table' and type(resource.name) == 'string' and resource.name:lower():find(search, 1, true) then
      return true
    end
  end
  return false
end

local function fillFilters()
  local panel = craftingWindow:recursiveGetChildById('filters')
  panel:destroyChildren()
  for _, entry in ipairs(FILTERS) do
    local button = g_ui.createWidget('CraftStat', panel)
    button:setText(tr(entry.text))
    button:setTooltip(entry.tooltip)
    button:setOn(filter == entry.id)
    button.onClick = function()
      filter = entry.id
      refreshCrafting()
    end
  end
end

local listView = nil

local function markRow(row)
  local on = row.recipeName == selected
  row:setOn(on)
  row:getChildById('mark'):setBackgroundColor(on and COLOR.gold or 'alpha')
end

function refreshCrafting()
  if not recipes or not craftingWindow then
    return
  end
  fillFilters()
  local search = craftingWindow:recursiveGetChildById('search'):getText():lower():trim()
  local list = craftingWindow:recursiveGetChildById('list')
  local view = filter .. '/' .. search  -- another filter or search starts at the top
  local restoreScroll = list:rebuildChildren(view ~= listView)
  listView = view
  -- group the learned recipes by profession, in the order the professions appear
  local groups, order, unknown = {}, {}, 0
  for _, recipe in ipairs(recipes) do
    if type(recipe) == 'table' and recipe.name then
      local key = recipe.everyone and 'everyone' or recipe.profession or 'other'
      if not matchesFilter(recipe, search) then
        key = nil
      elseif not groups[key] then
        groups[key] = recipe.everyone and { name = tr('Basics for everyone'), first = true, recipes = {} }
          or { name = recipe.professionName or 'Other', skill = recipe.skill, recipes = {} }
        order[#order + 1] = key
      end
      if key then
        table.insert(groups[key].recipes, recipe)
      end
    else
      unknown = unknown + 1
    end
  end
  -- the basics first, then the player's own professions
  table.sort(order, function(a, b)
    if groups[a].first ~= groups[b].first then return groups[a].first == true end
    return (groups[a].skill and 0 or 1) < (groups[b].skill and 0 or 1) or
    ((groups[a].skill and 0 or 1) == (groups[b].skill and 0 or 1) and groups[a].name < groups[b].name)
  end)
  for _, group in pairs(groups) do
    table.sort(group.recipes, function(a, b)
      local x, y = tonumber(a.level) or 1, tonumber(b.level) or 1
      return x < y or x == y and a.name < b.name
    end)
  end
  -- a filter that hides the selected recipe selects the first one it shows
  local found = false
  for _, key in ipairs(order) do
    for _, recipe in ipairs(groups[key].recipes) do
      found = found or recipe.name == selected
    end
  end
  if not found then
    selected = order[1] and groups[order[1]].recipes[1].name or nil
  end
  for _, key in ipairs(order) do
    local group = groups[key]
    local header = g_ui.createWidget('CraftGroup', list)
    header:setText(group.name .. (group.skill and (' \183 level ' .. group.skill) or ''))
    header:setColor(group.first and COLOR.good or professionColor(key))
    local folded = collapsed[key] and search == ''
    header:setText(header:getText() .. (folded and ' (' .. #group.recipes .. ')' or ''))
    header:setTooltip(folded and tr('Click to show the recipes') or tr('Click to fold the recipes away'))
    header.onClick = function()
      collapsed[key] = not collapsed[key] or nil
      refreshCrafting()
    end
    for _, recipe in ipairs(folded and {} or group.recipes) do
      local row = g_ui.createWidget('CraftRow', list)
      local item = row:getChildById('item')
      item:setItemId(recipe.clientId)
      item:setItemCount(recipe.count or 1)
      row:getChildById('name'):setText(recipeTitle(recipe))
      local infoLabel = row:getChildById('info')
      if recipe.everyone then
        infoLabel:setText(tr('no profession needed'))
        infoLabel:setColor(COLOR.good)
      elseif recipe.blocked then
        if not recipe.skill then
          infoLabel:setText('needs ' .. (recipe.professionName or ''))
        elseif recipe.skill < (recipe.level or 1) then
          infoLabel:setText('needs level ' .. recipe.level)
        else
          infoLabel:setText('needs character level ' .. (recipe.characterLevel or 1))
        end
        infoLabel:setColor(COLOR.bad)
      elseif recipe.success and recipe.success < 100 then
        infoLabel:setText(recipe.success .. '% success')
        infoLabel:setColor(COLOR.dim)
      else
        infoLabel:setText('level ' .. (recipe.level or 1))
        infoLabel:setColor(COLOR.dim)
      end
      row:getChildById('dot'):setBackgroundColor(recipe.color and SKILLUP_COLOR[recipe.color] or 'alpha')
      row:getChildById('dot'):setTooltip(recipe.color and ('Skill-up: ' .. recipe.color) or nil)
      row.recipeName = recipe.name
      row.onClick = function()
        selected = recipe.name
        for _, other in ipairs(list:getChildren()) do
          if other.recipeName then
            markRow(other)
          end
        end
        drawDetail()
      end
      markRow(row)
    end
  end
  if #order == 0 then
    local header = g_ui.createWidget('CraftGroup', list)
    header:setText(tr('No recipe fits'))
    header:setColor(COLOR.dim)
  end
  if unknown > 0 and filter == 'all' and search == '' then
    local header = g_ui.createWidget('CraftGroup', list)
    header:setText(unknown .. ' recipe' .. (unknown == 1 and '' or 's') .. ' not learned yet')
    header:setColor(COLOR.dim)
  end
  restoreScroll()
  drawDetail()
end

function craftSelected()
  if selected and os.time() >= cooldownUntil then
    send({ action = 'craft', name = selected, stat = pickedStats[selected] })
    craftingWindow:recursiveGetChildById('craftButton'):setEnabled(false)
  end
end

-- the server's crafting cooldown, counted down on the button
local function startCooldown(seconds)
  cooldownUntil = os.time() + seconds
  local button = craftingWindow:recursiveGetChildById('craftButton')
  local function tick()
    if not craftingWindow or craftingWindow:isDestroyed() then
      return
    end
    local left = cooldownUntil - os.time()
    if left > 0 then
      button:setText(tr('Craft') .. ' (' .. left .. ')')
      button:setEnabled(false)
      scheduleEvent(tick, 500)
    else
      button:setText(tr('Craft'))
      drawDetail()
    end
  end
  tick()
end

----------------------------------------------------------------------------------------------------
-- Answers

function onExtendedOpcode(protocol, code, data)
  if type(data) ~= 'table' then
    return
  end
  if data.code then
    -- 200: the attempt was made (`failed` when a profession recipe failed); anything else: refused
    if tostring(data.code) == '200' then
      startCooldown(10)
      if data.failed then
        setResult(tr('The attempt failed.'), COLOR.bad)
      elseif type(data.quality) == 'string' then
        local quality = QUALITY_COLOR[data.quality] and data.quality or 'normal'
        setResult('Made a ' .. quality .. ' item' ..
          (data.stat and (' with ' .. g_tooltip.getStatName(data.stat)) or '') .. '.', QUALITY_COLOR[quality])
      else
        setResult(tr('Crafted.'), COLOR.good)
      end
      send({ action = 'getRecipes' })
      if professionsWindow:isVisible() then
        send({ action = 'getProfessions' })
      end
    else
      startCooldown(2)
      setResult(tr('Not crafted.'), COLOR.bad)
    end
  end
  if type(data.recipes) == 'table' then
    recipes = data.recipes
    refreshCrafting()
  end
  if type(data.orders) == 'table' then
    orders = data.orders
    if data.open then  -- a notice board was used
      ordersWindow:show()
      ordersWindow:raise()
      ordersWindow:focus()
    end
    refreshOrders()
    if data.orderResult == 'ok' and professionsWindow:isVisible() then
      send({ action = 'getProfessions' })
    end
  end
  if type(data.professions) == 'table' then
    info = data.professions
    if type(info.professions) == 'table' then
      setTrainers(info.professions)
    end
    refreshProfessions()
    if modules.game_skills and modules.game_skills.setProfessions then
      modules.game_skills.setProfessions(info.professions)
    end
  end
end
