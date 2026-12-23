-- Rarity tab of the market (opcode 17, server data/lib/custom/functions/market.lua): exact item offers,
-- which keep the item's rarity and stats. Buying uses the normal market packet with the offer's
-- timestamp and counter; offering an item asks the server, which checks the depot, the price and the fee.

RarityMarket = {}

RARITY_MARKET_OPCODE = 17

local COLOR = { gold = '#e6c36a', ink = '#dfdfdf', dim = '#a39c91', good = '#3ccf3c', bad = '#e05a4e' }
local LABEL_COLOR = { Legendary = '#ff8c1a', Epic = '#5cc457', Special = '#b07ad8', Rare = '#4a90e2', Handcrafted = '#c9a06a', Enhanced = '#43c0c9', Unique = '#dfdfdf' }
local TIERS = { 'Any', 'Legendary', 'Epic', 'Special', 'Rare', 'Handcrafted', 'Enhanced', 'Unique' }

local panel = nil
local offers = {}
local selectedOfferIndex = nil
local myItems = {}
local selectedHandle = nil
local searchEvent = nil
local enterEvent = nil

local function send(data)
  local protocolGame = g_game.getProtocolGame()
  if protocolGame then
    protocolGame:sendExtendedJSONOpcode(RARITY_MARKET_OPCODE, data)
  end
end

local function formatGold(value)
  local text = tostring(math.floor(value or 0))
  while true do
    local formatted, count = text:gsub('^(%d+)(%d%d%d)', '%1,%2')
    text = formatted
    if count == 0 then
      break
    end
  end
  return text
end

-- the same frames the bags and containers draw, from the item's tooltip
local function setFrame(widget, clientId, description)
  local item = Item.create(clientId)
  item:setTooltip(description or '')
  widget:setItem(item)
  if modules.game_containers and modules.game_containers.setRarityFrame then
    modules.game_containers.setRarityFrame(item, widget)
  end
  -- the item widget is phantom: hovering shows the row's (or box's) tooltip
  widget:getParent():setTooltip(description or '')
end

----------------------------------------------------------------------------------------------------
-- Setup

function RarityMarket.setup(rarityPanel)
  panel = rarityPanel
  local tierBox = panel:getChildById('tierBox')
  for _, tier in ipairs(TIERS) do
    tierBox:addOption(tier)
  end
  ProtocolGame.registerExtendedJSONOpcode(RARITY_MARKET_OPCODE, RarityMarket.onOpcode)
end

function RarityMarket.terminate()
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, RARITY_MARKET_OPCODE, RarityMarket.onOpcode)
  if searchEvent then
    removeEvent(searchEvent)
    searchEvent = nil
  end
  if enterEvent then
    removeEvent(enterEvent)
    enterEvent = nil
  end
  panel, offers, myItems, selectedOfferIndex, selectedHandle = nil, {}, {}, nil, nil
end

-- the market opened (or changed): fresh offers and the items of this depot. The server answers at most one
-- request per 0.3 s, so calls that come together (market enter and a tab change) make one refresh.
function RarityMarket.onEnter()
  if not panel or enterEvent then
    return
  end
  enterEvent = scheduleEvent(function()
    enterEvent = nil
    send({ action = 'items' })
    scheduleEvent(RarityMarket.search, 350)
  end, 100)
end

----------------------------------------------------------------------------------------------------
-- Offers

function RarityMarket.searchSoon()
  if searchEvent then
    removeEvent(searchEvent)
  end
  searchEvent = scheduleEvent(function()
    searchEvent = nil
    RarityMarket.search()
  end, 500)
end

function RarityMarket.search()
  if not panel then
    return
  end
  local request = { action = 'offers' }
  local tier = panel:getChildById('tierBox'):getText()
  if tier ~= 'Any' and tier ~= '' then
    request.label = tier
  end
  local text = panel:getChildById('textEdit'):getText()
  if text:len() > 0 then
    request.text = text:sub(1, 40)
  end
  local maxPrice = tonumber(panel:getChildById('priceEdit'):getText())
  if maxPrice and maxPrice > 0 then
    request.maxPrice = math.floor(maxPrice)
  end
  if panel:getChildById('onlySelected'):isChecked() and selectedItem and selectedItem.item then
    request.clientId = selectedItem.item.marketData.tradeAs
  end
  send(request)
end

local function drawDetail()
  local offer = selectedOfferIndex and offers[selectedOfferIndex]
  local detail = panel:getChildById('detail')
  local buyButton = detail:getChildById('buyButton')
  if not offer then
    detail:getChildById('description'):setText(tr('Select an offer to see the item.'))
    buyButton:setEnabled(false)
    buyButton:setText(tr('Buy'))
    return
  end
  detail:getChildById('description'):setText(offer.description ~= '' and offer.description or offer.name)
  local player = g_game.getLocalPlayer()
  if player and offer.seller == player:getName() then
    -- the server refuses offers of your own account; cancel them in My Offers
    buyButton:setText(tr('Your offer'))
    buyButton:setEnabled(false)
    return
  end
  buyButton:setText(tr('Buy for %s gold', formatGold(offer.price * offer.amount)))
  buyButton:setEnabled(true)
end

local function drawOffers()
  local list = panel:recursiveGetChildById('list')
  list:destroyChildren()
  for index, offer in ipairs(offers) do
    local row = g_ui.createWidget('RarityOfferRow', list)
    setFrame(row:getChildById('item'), offer.clientId, offer.description)
    row:getChildById('name'):setText(offer.name .. (offer.amount > 1 and (' x' .. offer.amount) or ''))
    local label = row:getChildById('label')
    label:setText(offer.label)
    label:setColor(LABEL_COLOR[offer.label] or COLOR.ink)
    row:getChildById('seller'):setText(offer.seller)
    row:getChildById('price'):setText(formatGold(offer.price * offer.amount) .. ' gold')
    row:setOn(index == selectedOfferIndex)
    row.onClick = function()
      selectedOfferIndex = index
      panel:getChildById('detail'):getChildById('buyStatus'):setText('')
      for i, child in ipairs(list:getChildren()) do
        child:setOn(i == index)
      end
      drawDetail()
    end
  end
  panel:recursiveGetChildById('empty'):setVisible(#offers == 0)
  drawDetail()
end

function RarityMarket.buySelected()
  local offer = selectedOfferIndex and offers[selectedOfferIndex]
  if not offer then
    return
  end
  -- an exact item is always bought whole
  MarketProtocol.sendMarketAcceptOffer(offer.timestamp, offer.counter, offer.amount)
  local status = panel:getChildById('detail'):getChildById('buyStatus')
  status:setText(tr('Bought if your balance covered it: look in your inbox.'))
  status:setColor(COLOR.dim)
  selectedOfferIndex = nil
  scheduleEvent(RarityMarket.search, 400)
end

----------------------------------------------------------------------------------------------------
-- Offering your own items

-- the server charges it: 1% of the total, 20 to 1000 gold; crafted goods half (0.5%, 10 to 500)
local function marketFee(total, crafted)
  if crafted then
    return math.min(500, math.max(10, math.floor(total / 200)))
  end
  return math.min(1000, math.max(20, math.floor(total / 100)))
end

function RarityMarket.updateFee()
  if not panel then
    return
  end
  local form = panel:getChildById('sellPanel'):getChildById('sellForm')
  local price = tonumber(form:getChildById('sellPrice'):getText())
  local entry = nil
  for _, item in ipairs(myItems) do
    if item.handle == selectedHandle then
      entry = item
    end
  end
  if price and price >= 1 and entry then
    form:getChildById('fee'):setText(tr(entry.crafted and 'Fee: %s (crafted)' or 'Fee: %s', formatGold(marketFee(price * entry.count, entry.crafted))))
    form:getChildById('sellButton'):setEnabled(true)
  else
    form:getChildById('fee'):setText('')
    form:getChildById('sellButton'):setEnabled(false)
  end
end

local function drawMyItems()
  local sellPanel = panel:getChildById('sellPanel')
  local box = sellPanel:getChildById('myItems')
  box:destroyChildren()
  local found = false
  for _, entry in ipairs(myItems) do
    local button = g_ui.createWidget('RarityItemBox', box)
    setFrame(button:getChildById('item'), entry.clientId, entry.description)
    button:setOn(entry.handle == selectedHandle)
    if entry.handle == selectedHandle then
      found = true
    end
    button.onClick = function()
      selectedHandle = entry.handle
      drawMyItems()
    end
  end
  if not found then
    selectedHandle = nil
  end
  sellPanel:getChildById('myItemsEmpty'):setVisible(#myItems == 0)
  local text = ''
  for _, entry in ipairs(myItems) do
    if entry.handle == selectedHandle then
      text = entry.name .. (entry.count > 1 and (' x' .. entry.count) or '') .. ' (' .. entry.label .. ')'
    end
  end
  sellPanel:getChildById('myItemText'):setText(text ~= '' and text or (#myItems > 0 and tr('Pick an item to offer it.') or ''))
  RarityMarket.updateFee()
end

function RarityMarket.sellSelected()
  local entry = nil
  for _, item in ipairs(myItems) do
    if item.handle == selectedHandle then
      entry = item
    end
  end
  local form = panel:getChildById('sellPanel'):getChildById('sellForm')
  local price = tonumber(form:getChildById('sellPrice'):getText())
  if not entry or not price or price < 1 then
    return
  end
  form:getChildById('sellButton'):setEnabled(false)
  send({ action = 'sell', handle = entry.handle, description = entry.description, price = math.floor(price),
         anonymous = form:getChildById('anonymous'):isChecked() })
end

----------------------------------------------------------------------------------------------------
-- Answers

local function validOffer(offer)
  return type(offer) == 'table' and tonumber(offer.clientId) and tonumber(offer.price) and tonumber(offer.timestamp)
    and tonumber(offer.counter) and tonumber(offer.amount)
end

function RarityMarket.onOpcode(protocol, code, data)
  if not panel or type(data) ~= 'table' then
    return
  end
  -- too soon after the last request: nothing changed, ask again
  if data.code == 'busy' then
    if data.action == 'items' then
      scheduleEvent(function() send({ action = 'items' }) end, 400)
    elseif data.action == 'offers' then
      scheduleEvent(RarityMarket.search, 400)
    elseif data.action == 'sell' then
      RarityMarket.updateFee()
    end
    return
  end
  if data.action == 'offers' then
    offers = {}
    for _, offer in ipairs(type(data.offers) == 'table' and data.offers or {}) do
      if validOffer(offer) then
        offers[#offers + 1] = {
          clientId = tonumber(offer.clientId), name = tostring(offer.name or ''), amount = tonumber(offer.amount),
          price = tonumber(offer.price), timestamp = tonumber(offer.timestamp), counter = tonumber(offer.counter),
          label = tostring(offer.label or ''), description = tostring(offer.description or ''),
          seller = tostring(offer.seller or ''),
        }
      end
    end
    selectedOfferIndex = nil
    drawOffers()
  elseif data.action == 'items' then
    myItems = {}
    for _, entry in ipairs(type(data.items) == 'table' and data.items or {}) do
      if type(entry) == 'table' and tonumber(entry.handle) and tonumber(entry.clientId) then
        myItems[#myItems + 1] = {
          handle = tonumber(entry.handle), clientId = tonumber(entry.clientId), name = tostring(entry.name or ''),
          count = tonumber(entry.count) or 1, label = tostring(entry.label or ''), description = tostring(entry.description or ''),
          crafted = entry.crafted == true,
        }
      end
    end
    drawMyItems()
  elseif data.action == 'sell' then
    local form = panel:getChildById('sellPanel'):getChildById('sellForm')
    if data.code == 'ok' then
      form:getChildById('sellPrice'):setText('')
      selectedHandle = nil
      RarityMarket.search()
    end
    if type(data.message) == 'string' then
      Market.displayMessage(data.message, data.code == 'ok' and tr('Market') or tr('Not offered'))
    end
    RarityMarket.updateFee()
  end
end
