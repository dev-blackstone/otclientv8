-- House auctions (opcode 27): every house with its town, place, walkable sqm, beds, rent and bids.
-- The server decides and charges everything, the window only asks. !buyhouse opens it too; other clients
-- get the same things as modal windows from !buyhouse.

HOUSES_OPCODE = 27

local COLOR = { gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', bad = '#e05a4e' }
local FILTERS = {
  { id = 'sale', text = 'For sale' }, { id = 'bids', text = 'With bids' }, { id = 'owned', text = 'Owned' },
  { id = 'mine', text = 'Mine' }, { id = 'all', text = 'All' },
}
local REFRESH_MS = 20 * 1000  -- while the window is open
local ALL_TOWNS = 'All towns'

window = nil
topButton = nil

local houses = {}      -- the server's list, see validHouse
local info = {}        -- gold, minLevel, hours, lastMinutes, maxBid
local receivedAt = 0   -- g_clock.seconds() of the answer, for the time left
local town, filter, selectedId = ALL_TOWNS, 'sale', nil
local amountFor = nil  -- "id:lowest" the amount field was filled for
local message = nil    -- {text, good, house}: answer to the last bid
local refreshEvent = nil

----------------------------------------------------------------------------------------------------
-- Module

function init()
  connect(g_game, { onEnterGame = online, onGameEnd = offline })
  window = g_ui.displayUI('houses')
  window:hide()
  topButton = modules.client_topmenu.addRightGameToggleButton('housesButton', tr('House auctions'), 'houses', toggle, false, 12)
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

local function send(data)
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(HOUSES_OPCODE, data)
  end
end

function online()
  ProtocolGame.registerExtendedJSONOpcode(HOUSES_OPCODE, onExtendedOpcode)
  topButton:show()
  send({ action = 'hello' })  -- !buyhouse opens this window instead of modal windows
end

function offline()
  ProtocolGame.unregisterExtendedJSONOpcode(HOUSES_OPCODE, onExtendedOpcode)
  houses, info, town, filter, selectedId, amountFor, message = {}, {}, ALL_TOWNS, 'sale', nil, nil, nil
  hide()
end

function toggle()
  if window:isVisible() then
    hide()
  else
    send({ action = 'list' })
    show()
  end
end

local function keepFresh()
  removeEvent(refreshEvent)
  refreshEvent = scheduleEvent(function()
    send({ action = 'list' })
    keepFresh()
  end, REFRESH_MS)
end

function show()
  window:show()
  window:raise()
  window:focus()
  topButton:setOn(true)
  keepFresh()
  refresh()
end

function hide()
  removeEvent(refreshEvent)
  refreshEvent, message = nil, nil
  window:hide()
  topButton:setOn(false)
end

----------------------------------------------------------------------------------------------------
-- Data

local function formatGold(amount)
  local text = tostring(math.floor(amount))
  local count
  repeat
    text, count = text:gsub('^(%d+)(%d%d%d)', '%1,%2')
  until count == 0
  return text
end

local function timeLeft(house)
  return math.max(0, house.left - (g_clock.seconds() - receivedAt))
end

local function formatTime(seconds)
  if seconds < 60 then
    return 'under 1 min'
  elseif seconds < 3600 then
    return math.floor(seconds / 60) .. ' min'
  end
  return string.format('%d h %d min', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

local function selected()
  for _, house in ipairs(houses) do
    if house.id == selectedId then
      return house
    end
  end
end

local function inFilter(house, id)
  if id == 'sale' then return not house.owner
  elseif id == 'bids' then return house.bid ~= nil
  elseif id == 'owned' then return house.owner ~= nil
  elseif id == 'mine' then return house.mine ~= nil end
  return true
end

local function stateOf(house)
  if house.mine == 'house' then
    return tr('Yours'), COLOR.good
  elseif house.owner then
    return tr('Owned'), COLOR.dim
  elseif house.bid then
    local left = timeLeft(house)
    local text = left >= 3600 and math.floor(left / 3600) .. ' h left' or left >= 60 and math.floor(left / 60) .. ' min left' or 'ending'
    return text, house.mine and COLOR.good or COLOR.gold
  end
  return tr('No bids'), COLOR.ink
end

----------------------------------------------------------------------------------------------------
-- Drawing

local function drawTowns()
  local panel = window:getChildById('towns')
  panel:destroyChildren()
  local names, count = { ALL_TOWNS }, { [ALL_TOWNS] = 0 }
  for _, house in ipairs(houses) do
    if not count[house.town] then
      names[#names + 1] = house.town
      count[house.town] = 0
    end
    if inFilter(house, filter) then
      count[house.town] = count[house.town] + 1
      count[ALL_TOWNS] = count[ALL_TOWNS] + 1
    end
  end
  for _, name in ipairs(names) do
    local button = g_ui.createWidget('HouseTown', panel)
    button:getChildById('name'):setText(name)
    button:getChildById('count'):setText(count[name])
    button:setWidth(button:getChildById('name'):getWidth() + button:getChildById('count'):getWidth() + 21)
    button:setOn(name == town)
    button.onClick = function()
      town = name
      refresh()
    end
  end
end

local function drawFilters()
  local panel = window:getChildById('filters')
  panel:destroyChildren()
  for _, entry in ipairs(FILTERS) do
    local button = g_ui.createWidget('HouseFilter', panel)
    button:setText(tr(entry.text))
    button:setOn(entry.id == filter)
    button.onClick = function()
      filter = entry.id
      refresh()
    end
  end
end

local function setRow(detail, id, key, value, color)
  local row = detail:getChildById(id)
  row:getChildById('key'):setText(key)
  row:getChildById('value'):setText(value)
  row:getChildById('value'):setColor(color or COLOR.ink)
end

local function canBid(house)
  return house and not house.owner and not house.mine
end

local function drawDetail()
  local detail = window:getChildById('detail')
  local house = selected()
  detail:setVisible(house ~= nil)
  if not house then
    return
  end
  detail:getChildById('name'):setText(house.name)
  detail:getChildById('place'):setText(house.town .. ', ' .. house.place)
  setRow(detail, 'rowSize', tr('Walkable'), house.sqm .. ' sqm')
  setRow(detail, 'rowFloors', tr('Floors'), house.floors)
  setRow(detail, 'rowBeds', tr('Beds'), house.beds)
  setRow(detail, 'rowRent', tr('Rent'), formatGold(house.rent) .. ' gold a week')
  setRow(detail, 'rowBase', tr('Base price'), formatGold(house.base) .. ' gold')
  if house.owner then
    setRow(detail, 'rowBid', tr('Owner'), house.mine and tr('You') or house.owner, house.mine and COLOR.good)
    setRow(detail, 'rowBidder', '', '')
    setRow(detail, 'rowEnds', '', '')
  elseif house.bid then
    setRow(detail, 'rowBid', tr('Highest bid'), formatGold(house.bid) .. ' gold', COLOR.gold)
    setRow(detail, 'rowBidder', tr('Bidder'), house.mine and tr('You') or house.bidder, house.mine and COLOR.good)
    setRow(detail, 'rowEnds', tr('Ends in'), formatTime(timeLeft(house)))
  else
    setRow(detail, 'rowBid', tr('Highest bid'), tr('none yet'), COLOR.dim)
    setRow(detail, 'rowBidder', '', '')
    setRow(detail, 'rowEnds', '', '')
  end

  local open = canBid(house)
  for _, id in ipairs({ 'amount', 'amountCaption', 'bidButton' }) do
    detail:getChildById(id):setVisible(open)
  end
  local fill = house.id .. ':' .. house.lowest
  if open and amountFor ~= fill then
    local amount = detail:getChildById('amount')
    local typed = tonumber(amount:getText())
    -- a new lowest bid only replaces what is too low now, not a higher amount being typed for this house
    if not (amountFor and amountFor:match('^%d+') == tostring(house.id) and typed and typed >= house.lowest) then
      amount:setText(tostring(house.lowest))
    end
    amountFor = fill
  end
  refreshBid()
end

-- The note, and the button with the amount on it
function refreshBid()
  local house = selected()
  if not house then
    return
  end
  local detail = window:getChildById('detail')
  local field, button, note = detail:getChildById('amount'), detail:getChildById('bidButton'), detail:getChildById('note')
  local digits = field:getText():gsub('%D', '')
  if digits ~= field:getText() then
    field:setText(digits)  -- comes back here
    return
  end
  local amount = tonumber(digits) or 0
  local text, color, enabled = nil, COLOR.dim, false
  if house.mine == 'house' then
    text = tr('The rent is taken from your bank every week.')
  elseif house.mine == 'bid' then
    text = tr('You get the house if nobody bids more.')
  elseif house.owner then
    text = tr('This house is not for sale.')
  elseif amount < house.lowest then
    text = tr('The lowest possible bid is %s gold.', formatGold(house.lowest))
    color = COLOR.bad
  elseif amount > (info.maxBid or amount) then
    text = tr('The highest possible bid is %s gold.', formatGold(info.maxBid))
    color = COLOR.bad
  elseif info.level and info.level < info.minLevel then
    text = tr('You need level %d to bid on a house.', info.minLevel)
    color = COLOR.bad
  elseif amount > info.gold then
    text = tr('You need %s more gold.', formatGold(amount - info.gold))
    color = COLOR.bad
  else
    text = tr('The gold is taken now. You get it back if someone bids more.')
    enabled = true
  end
  if message and message.house == house.id then
    text, color = message.text, message.good and COLOR.good or COLOR.bad
  end
  note:setText(text)
  note:setColor(color)
  button:setText(tr('Bid %s gold', formatGold(amount)))
  button:setEnabled(enabled)
end

local function fillColumns(columns, house)
  local state, color = stateOf(house)
  columns:getChildById('name'):setText(house.name)
  columns:getChildById('town'):setText(house.town)
  columns:getChildById('sqm'):setText(house.sqm)
  columns:getChildById('beds'):setText(house.beds)
  columns:getChildById('price'):setText(formatGold(house.bid or house.base))
  columns:getChildById('state'):setText(state)
  columns:getChildById('state'):setColor(color)
end

function refreshList()
  local list = window:recursiveGetChildById('list')
  local scroll = window:recursiveGetChildById('listScroll')
  local scrolled = scroll:getValue()
  list:destroyChildren()
  local query = window:getChildById('search'):getText():lower():trim()
  local visible, selectedVisible = {}, false
  for _, house in ipairs(houses) do
    local names = (house.name .. '\n' .. (house.owner or '') .. '\n' .. (house.bidder or '')):lower()
    if (town == ALL_TOWNS or house.town == town) and inFilter(house, filter) and names:find(query, 1, true) then
      visible[#visible + 1] = house
      selectedVisible = selectedVisible or house.id == selectedId
    end
  end
  if not selectedVisible then
    selectedId = visible[1] and visible[1].id
  end
  for _, house in ipairs(visible) do
    local row = g_ui.createWidget('HouseRow', list)
    local on = house.id == selectedId
    row:setOn(on)
    row:getChildById('mark'):setBackgroundColor(on and COLOR.gold or 'alpha')
    fillColumns(row:getChildById('columns'), house)
    row.onClick = function()
      selectedId, message = house.id, nil
      refreshList()
    end
  end
  window:recursiveGetChildById('empty'):setVisible(#visible == 0)
  addEvent(function()
    if window then
      scroll:setValue(math.min(scrolled, scroll:getMaximum()))
    end
  end)
  drawDetail()
end

function refresh()
  if not window or not info.gold then
    return
  end
  window:recursiveGetChildById('rules'):setText(tr('The first bid starts an auction of %d hours. The highest bid gets the house. One house per character.', info.hours))
  window:recursiveGetChildById('gold'):setText(tr('Your gold: %s', formatGold(info.gold)))
  local header = window:recursiveGetChildById('listHeader')
  for id, text in pairs({ name = 'House', town = 'Town', sqm = 'Sqm', beds = 'Beds', price = 'Price', state = 'Auction' }) do
    header:getChildById(id):setText(tr(text))
    header:getChildById(id):setColor(COLOR.dim)
  end
  drawTowns()
  drawFilters()
  refreshList()
end

----------------------------------------------------------------------------------------------------
-- Actions

function bid()
  local house = selected()
  local amount = tonumber(window:recursiveGetChildById('amount'):getText())
  if canBid(house) and amount then
    window:recursiveGetChildById('bidButton'):setEnabled(false)  -- until the answer
    send({ action = 'bid', house = house.id, amount = amount })
  end
end

function showOnMap()
  local house = selected()
  local minimap = modules.game_minimap and modules.game_minimap.minimapWidget
  if house and minimap then
    local pos = { x = house.x, y = house.y, z = house.z }
    minimap:addFlag(pos, 9, house.name)
    minimap:setCameraPosition(pos)
  end
end

----------------------------------------------------------------------------------------------------
-- Answers

local NUMBERS = { 'id', 'sqm', 'floors', 'beds', 'rent', 'base', 'lowest', 'x', 'y', 'z' }

local function validHouse(house)
  if type(house) ~= 'table' or type(house.name) ~= 'string' or type(house.town) ~= 'string' or type(house.place) ~= 'string' then
    return false
  end
  for _, key in ipairs(NUMBERS) do
    if type(house[key]) ~= 'number' then
      return false
    end
  end
  return house.bid == nil or (type(house.bid) == 'number' and type(house.bidder) == 'string' and type(house.left) == 'number')
end

function onExtendedOpcode(protocol, code, data)
  if type(data) ~= 'table' then
    return
  end
  if type(data.houses) == 'table' and type(data.gold) == 'number' and type(data.hours) == 'number' and type(data.minLevel) == 'number' then
    houses = {}
    for _, house in ipairs(data.houses) do
      if validHouse(house) then
        houses[#houses + 1] = house
      end
    end
    info = { gold = data.gold, hours = data.hours, minLevel = data.minLevel, maxBid = tonumber(data.maxBid), level = g_game.getLocalPlayer():getLevel() }
    receivedAt = g_clock.seconds()
  end
  if data.action == 'bid' then
    message = { text = tostring(data.message or ''), good = data.code == 0, house = tonumber(data.house) or selectedId }
  elseif data.action == 'open' then
    town, filter = ALL_TOWNS, 'sale'
    window:getChildById('search'):clearText()
    if tonumber(data.house) then
      selectedId, filter = tonumber(data.house), 'all'
    end
    show()
    return
  end
  if window:isVisible() then
    refresh()
  end
end
