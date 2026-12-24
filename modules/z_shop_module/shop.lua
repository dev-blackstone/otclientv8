-- Shop (opcode 10): the offers of SHOP_ITEMS with their RC prices, the player's balance, and buying.
-- The server checks the balance and charges; this window only asks and shows the answer.

MARKET_OPCODE = 10

local COLOR = { gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', bad = '#e05a4e' }
local CATEGORY_ORDER = { 'boosts', 'summons', 'miscellaneous' }
local CATEGORY_COLOR = { boosts = '#43c0c9', summons = '#e0483e', miscellaneous = '#b07ad8' }
local CATEGORY_KIND = { boosts = 'Boost for everyone', summons = 'Boss summon', miscellaneous = 'Character service' }

shopWindow = nil
shopWindowButton = nil

local points = nil      -- balance as the server last sent it
local offers = nil      -- list of {category, name, costs, clientId, duration, count, note}
local group = 'all'
local selectedKey = nil
local pending = nil     -- the offer a buy was sent for, until the server answers

----------------------------------------------------------------------------------------------------
-- Module

function init()
  connect(g_game, { onGameStart = online, onGameEnd = offline })
  shopWindow = g_ui.displayUI('shop')
  shopWindow:hide()
  shopWindowButton = modules.client_topmenu.addRightGameToggleButton('shopButton', tr('Shop'), 'shop', toggle, false, 11)
  shopWindowButton:setOn(false)
  if g_game.isOnline() then
    online()
  end
end

function terminate()
  if g_game.isOnline() then
    offline()
  end
  disconnect(g_game, { onGameStart = online, onGameEnd = offline })
  shopWindow:destroy()
  shopWindowButton:destroy()
  shopWindow, shopWindowButton = nil, nil
end

function online()
  ProtocolGame.registerExtendedJSONOpcode(MARKET_OPCODE, onExtendedOpcode)
  shopWindowButton:show()
end

function offline()
  ProtocolGame.unregisterExtendedJSONOpcode(MARKET_OPCODE, onExtendedOpcode)
  points, offers, group, selectedKey, pending = nil, nil, 'all', nil, nil
  hide()
end

local function send(data)
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(MARKET_OPCODE, data)
  end
end

local function request()
  send({ action = 'getPoints' })
  send({ action = 'readAll' })
end

function show()
  request()
  refresh()
  shopWindow:show()
  shopWindow:raise()
  shopWindow:focus()
  shopWindowButton:setOn(true)
end

function hide()
  shopWindow:hide()
  shopWindowButton:setOn(false)
end

function toggle()
  if shopWindow:isVisible() then
    hide()
  else
    show()
  end
end

----------------------------------------------------------------------------------------------------
-- Data

local function capitalize(text)
  return (tostring(text):gsub('^%l', string.upper))
end

local function keyOf(offer)
  return offer.category .. '/' .. offer.name
end

local function durationText(minutes)
  if not minutes then
    return nil
  end
  if minutes % 60 == 0 then
    local hours = minutes / 60
    return hours .. (hours == 1 and ' hour' or ' hours')
  end
  return minutes .. (minutes == 1 and ' minute' or ' minutes')
end

local function categoryRank(category)
  for index, name in ipairs(CATEGORY_ORDER) do
    if name == category then
      return index
    end
  end
  return #CATEGORY_ORDER + 1
end

-- the server sends category -> name -> details; anything not shaped like that is left out
local function readOffers(items)
  local list = {}
  for category, entries in pairs(items) do
    if type(category) == 'string' and type(entries) == 'table' then
      for name, details in pairs(entries) do
        if type(name) == 'string' and type(details) == 'table' and tonumber(details.costs) then
          list[#list + 1] = {
            category = category,
            name = name,
            costs = tonumber(details.costs),
            clientId = tonumber(details.clientId) or 0,
            duration = tonumber(details.duration),
            count = tonumber(details.count) or tonumber(details.amount) or 1,
            note = type(details.note) == 'string' and details.note or nil,
          }
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local ra, rb = categoryRank(a.category), categoryRank(b.category)
    if ra ~= rb then
      return ra < rb
    end
    if a.costs ~= b.costs then
      return a.costs < b.costs
    end
    return a.name < b.name
  end)
  return list
end

local function selectedOffer()
  for _, offer in ipairs(offers or {}) do
    if keyOf(offer) == selectedKey then
      return offer
    end
  end
end

local function canAfford(offer)
  return points ~= nil and points >= offer.costs
end

----------------------------------------------------------------------------------------------------
-- Drawing

local function setStatus(text, color)
  local status = shopWindow:recursiveGetChildById('status')
  status:setText(text or '')
  status:setColor(color or COLOR.dim)
end

local function setRow(id, key, value, color)
  local row = shopWindow:recursiveGetChildById(id)
  if not value then
    row:hide()
    row:setHeight(0)
    return
  end
  row:show()
  row:setHeight(16)
  row:getChildById('key'):setText(key)
  local label = row:getChildById('value')
  label:setText(value)
  label:setColor(color or COLOR.ink)
end

local function drawSummary()
  shopWindow:recursiveGetChildById('balance'):setText(points and (points .. ' RC') or '...')
  local count = offers and #offers or 0
  shopWindow:recursiveGetChildById('counts'):setText(count .. (count == 1 and ' offer' or ' offers'))
end

local function drawGroups()
  local panel = shopWindow:recursiveGetChildById('groups')
  panel:destroyChildren()
  local names = { { id = 'all', text = 'All', color = COLOR.gold } }
  for _, category in ipairs(CATEGORY_ORDER) do
    names[#names + 1] = { id = category, text = capitalize(category), color = CATEGORY_COLOR[category] }
  end
  -- the buttons share the row's width
  local gap = 4
  local width = math.floor((panel:getWidth() - gap * (#names - 1)) / #names)
  for index, def in ipairs(names) do
    local count = 0
    for _, offer in ipairs(offers or {}) do
      if def.id == 'all' or offer.category == def.id then
        count = count + 1
      end
    end
    local button = g_ui.createWidget('ShopGroup', panel)
    if width > 80 then
      button:setWidth(width)
    end
    if index == #names then
      button:setMarginRight(0)
    end
    button:getChildById('dot'):setBackgroundColor(def.color)
    button:getChildById('name'):setText(def.text)
    button:getChildById('count'):setText(count)
    button:setOn(group == def.id)
    button.onClick = function()
      group = def.id
      refresh()
    end
  end
end

local function drawDetail()
  local detail = shopWindow:recursiveGetChildById('detail')
  local offer = selectedOffer()
  for _, child in ipairs(detail:getChildren()) do
    if child:getId() ~= 'footnote' then
      child:setVisible(offer ~= nil)
    end
  end
  if not offer then
    return
  end
  detail:getChildById('item'):setItemId(offer.clientId)
  detail:getChildById('kind'):setText(CATEGORY_KIND[offer.category] or capitalize(offer.category))
  detail:getChildById('name'):setText(capitalize(offer.name))
  setRow('rowPrice', 'Price', offer.costs .. ' RC', canAfford(offer) and COLOR.gold or COLOR.bad)
  setRow('rowLasts', 'Lasts', durationText(offer.duration))
  setRow('rowAmount', 'Amount', offer.count > 1 and tostring(offer.count) or nil)
  local note = detail:getChildById('note')
  note:setText(offer.note or '')
  note:setVisible(offer.note ~= nil)

  local button = detail:getChildById('buyButton')
  if pending then
    button:setText(tr('Buying...'))
    button:setEnabled(false)
  else
    button:setText(tr('Buy for %d RC', offer.costs))
    button:setEnabled(canAfford(offer))
    local status = detail:getChildById('status')
    if not canAfford(offer) and points and status:getText() == '' then
      setStatus('You need ' .. (offer.costs - points) .. ' RC more.', COLOR.bad)
    end
  end
end

local listGroup = nil

local function drawList()
  local list = shopWindow:recursiveGetChildById('list')
  local restoreScroll = list:rebuildChildren(group ~= listGroup)  -- another category starts at the top
  listGroup = group
  local shown = 0
  for _, offer in ipairs(offers or {}) do
    if group == 'all' or offer.category == group then
      shown = shown + 1
      local row = g_ui.createWidget('ShopRow', list)
      local key = keyOf(offer)
      if not selectedKey then
        selectedKey = key
      end
      local on = key == selectedKey
      row:setOn(on)
      row:getChildById('mark'):setBackgroundColor(on and COLOR.gold or 'alpha')
      row:getChildById('item'):setItemId(offer.clientId)
      local columns = row:getChildById('columns')
      local name = columns:getChildById('name')
      name:setText(capitalize(offer.name))
      name:setColor(on and COLOR.gold or COLOR.ink)
      local category = columns:getChildById('category')
      category:setText(capitalize(offer.category))
      category:setColor(CATEGORY_COLOR[offer.category] or COLOR.dim)
      local price = columns:getChildById('price')
      price:setText(offer.costs .. ' RC')
      price:setColor(canAfford(offer) and COLOR.gold or COLOR.dim)
      row.onClick = function()
        if selectedKey ~= key then
          selectedKey = key
          setStatus('')
          refresh()
        end
      end
    end
  end
  local empty = shopWindow:recursiveGetChildById('empty')
  empty:setText(offers and tr('No offers here.') or tr('Loading the offers...'))
  empty:setVisible(shown == 0)
  restoreScroll()
end

function refresh()
  if not shopWindow then
    return
  end
  local header = shopWindow:recursiveGetChildById('listHeader')
  header:getChildById('name'):setText(tr('Offer'))
  header:getChildById('name'):setColor(COLOR.dim)
  header:getChildById('category'):setText(tr('Category'))
  header:getChildById('price'):setText(tr('Price'))
  header:getChildById('price'):setColor(COLOR.dim)
  -- keep the selection inside the shown category
  local offer = selectedOffer()
  if not offer or (group ~= 'all' and offer.category ~= group) then
    selectedKey = nil
  end
  drawSummary()
  drawGroups()
  drawList()
  drawDetail()
end

----------------------------------------------------------------------------------------------------
-- Buying

function buySelected()
  local offer = selectedOffer()
  if not offer or pending or not canAfford(offer) then
    return
  end
  pending = offer
  setStatus('')
  send({ action = 'buy', item = { category = offer.category, name = offer.name } })
  drawDetail()
end

function onExtendedOpcode(protocol, code, data)
  if type(data) ~= 'table' then
    return
  end
  if data.code then
    local offer = pending
    pending = nil
    if tostring(data.code) == '200' then
      setStatus('Bought ' .. (offer and capitalize(offer.name) or 'it') .. '. The scroll is in your bags.', COLOR.good)
    else
      setStatus('Not bought: too few RC or no room in your bags.', COLOR.bad)
    end
    send({ action = 'getPoints' })
    refresh()
  elseif data.points ~= nil then
    points = tonumber(data.points)
    refresh()
  elseif type(data.items) == 'table' then
    offers = readOffers(data.items)
    refresh()
  end
end
