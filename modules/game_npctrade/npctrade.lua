BUY = 1
SELL = 2
CURRENCY = 'gold'
CURRENCY_DECIMAL = false
WEIGHT_UNIT = 'oz'
LAST_INVENTORY = 10

npcWindow = nil
itemsPanel = nil
radioTabs = nil
radioItems = nil
searchText = nil
setupPanel = nil
quantity = nil
quantityScroll = nil
idLabel = nil
nameLabel = nil
priceLabel = nil
moneyLabel = nil
weightDesc = nil
weightLabel = nil
capacityDesc = nil
capacityLabel = nil
tradeButton = nil
buyTab = nil
sellTab = nil
initialized = false

showWeight = false  -- Rising Continents: no carrying weight, so no item weights or capacity
buyWithBackpack = nil
ignoreCapacity = nil
ignoreEquipped = nil
showAllItems = nil
sellAllButton = nil
sellAllWithDelayButton = nil
playerFreeCapacity = 0
playerMoney = 0
tradeItems = {}
playerItems = {}
selectedItem = nil

cancelNextRelease = nil

sellAllWithDelayEvent = nil

-- Rising Continents: items with a rarity are only listed and sold with the flag "Include rarities", off at every trade.
-- The server sends the ones really in the bags with their prices (opcode 25) and sells the entries of its last list.
local OPCODE_RARITY_TRADE = 25
local MAX_CONFIRM_LINES = 10  -- rare items listed in the question of "Sell all"
includeRarities = nil
local rareItems = {}
local rareList = nil       -- number of the server's list
local rareRequest = nil    -- event: ask for a new list
local rareConfirm = nil    -- the open "are you sure?"

local function sendRarityTrade(data)
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_RARITY_TRADE, data)
  end
end

local function closeRareConfirm()
  if rareConfirm then
    rareConfirm:destroy()
    rareConfirm = nil
  end
end

local function sayHello()
  sendRarityTrade({action = 'hello'})
end

local function raritiesShown()
  return includeRarities:isChecked() and getCurrentTradeType() == SELL
end

function init()
  npcWindow = g_ui.displayUI('npctrade')
  npcWindow:setVisible(false)

  itemsPanel = npcWindow:recursiveGetChildById('itemsPanel')
  searchText = npcWindow:recursiveGetChildById('searchText')

  setupPanel = npcWindow:recursiveGetChildById('setupPanel')
  quantityScroll = setupPanel:getChildById('quantityScroll')
  idLabel = setupPanel:getChildById('id')
  nameLabel = setupPanel:getChildById('name')
  priceLabel = setupPanel:getChildById('price')
  moneyLabel = setupPanel:getChildById('money')
  weightDesc = setupPanel:getChildById('weightDesc')
  weightLabel = setupPanel:getChildById('weight')
  capacityDesc = setupPanel:getChildById('capacityDesc')
  capacityLabel = setupPanel:getChildById('capacity')
  tradeButton = npcWindow:recursiveGetChildById('tradeButton')

  buyWithBackpack = npcWindow:recursiveGetChildById('buyWithBackpack')
  ignoreCapacity = npcWindow:recursiveGetChildById('ignoreCapacity')
  ignoreCapacity:setChecked(true)
  setShowWeight(false)
  setShowYourCapacity(false)
  ignoreEquipped = npcWindow:recursiveGetChildById('ignoreEquipped')
  showAllItems = npcWindow:recursiveGetChildById('showAllItems')
  sellAllButton = npcWindow:recursiveGetChildById('sellAllButton')
  sellAllWithDelayButton = npcWindow:recursiveGetChildById('sellAllWithDelayButton')
  includeRarities = npcWindow:recursiveGetChildById('includeRarities')
  buyTab = npcWindow:getChildById('buyTab')
  sellTab = npcWindow:getChildById('sellTab')

  radioTabs = UIRadioGroup.create()
  radioTabs:addWidget(buyTab)
  radioTabs:addWidget(sellTab)
  radioTabs:selectWidget(buyTab)
  radioTabs.onSelectionChange = onTradeTypeChange

  cancelNextRelease = false

  if g_game.isOnline() then
    playerFreeCapacity = g_game.getLocalPlayer():getFreeCapacity()
  end

  connect(g_game, { onGameEnd = hide,
                    onOpenNpcTrade = onOpenNpcTrade,
                    onCloseNpcTrade = onCloseNpcTrade,
                    onPlayerGoods = onPlayerGoods } )

  connect(LocalPlayer, { onFreeCapacityChange = onFreeCapacityChange,
                         onInventoryChange = onInventoryChange } )

  ProtocolGame.registerExtendedJSONOpcode(OPCODE_RARITY_TRADE, onRarityTrade)
  connect(g_game, { onGameStart = sayHello })
  if g_game.isOnline() then
    sayHello()
  end

  initialized = true
end

function terminate()
  initialized = false
  disconnect(g_game, { onGameStart = sayHello })
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_RARITY_TRADE)
  removeEvent(rareRequest)
  closeRareConfirm()
  npcWindow:destroy()
  removeEvent(sellAllWithDelayEvent)
  
  disconnect(g_game, {  onGameEnd = hide,
                        onOpenNpcTrade = onOpenNpcTrade,
                        onCloseNpcTrade = onCloseNpcTrade,
                        onPlayerGoods = onPlayerGoods } )

  disconnect(LocalPlayer, { onFreeCapacityChange = onFreeCapacityChange,
                            onInventoryChange = onInventoryChange } )
end

function show()
  if g_game.isOnline() then
    if #tradeItems[BUY] > 0 then
      radioTabs:selectWidget(buyTab)
    else
      radioTabs:selectWidget(sellTab)
    end
    radioTabs:getSelectedWidget():raise()  -- also when it was selected already: its whole gold border shows

    npcWindow:show()
    npcWindow:raise()
    npcWindow:focus()
  end
end

function hide()
  removeEvent(sellAllWithDelayEvent)
  resetRarities()

  npcWindow:hide()

  local layout = itemsPanel:getLayout()
  layout:disableUpdates()

  clearSelectedItem()

  searchText:clearText()
  setupPanel:disable()
  itemsPanel:destroyChildren()

  if radioItems then
    radioItems:destroy()
    radioItems = nil
  end

  layout:enableUpdates()
  layout:update()  
end

function onItemBoxChecked(widget)
  if widget:isChecked() then
    local item = widget.item
    selectedItem = item
    refreshItem(item)
    tradeButton:enable()

    if getCurrentTradeType() == SELL then
      quantityScroll:setValue(quantityScroll:getMaximum())
    end
  end
end

function onQuantityValueChange(quantity)
  if selectedItem then
    weightLabel:setText(string.format('%.2f', selectedItem.weight*quantity) .. ' ' .. WEIGHT_UNIT)
    priceLabel:setText(formatCurrency(getItemPrice(selectedItem)))
  end
end

function onTradeTypeChange(radioTabs, selected, deselected)
  tradeButton:setText(selected:getText())
  selected:setOn(true)
  selected:raise()  -- drawn above its neighbour, so its whole gold border shows
  deselected:setOn(false)

  local currentTradeType = getCurrentTradeType()
  buyWithBackpack:setVisible(currentTradeType == BUY)
  ignoreCapacity:setVisible(false)  -- always checked: capacity never limits a purchase
  ignoreEquipped:setVisible(currentTradeType == SELL)
  showAllItems:setVisible(currentTradeType == SELL)
  includeRarities:setVisible(currentTradeType == SELL)
  sellAllButton:setVisible(currentTradeType == SELL)
  sellAllWithDelayButton:setVisible(currentTradeType == SELL)
  
  refreshTradeItems()
  refreshPlayerGoods()
end

function onTradeClick()
  removeEvent(sellAllWithDelayEvent)
  if selectedItem.rare then
    local item = selectedItem
    confirmRarities(tr('Sell this %s for %s?', item.fullName, formatCurrency(item.price)) .. '\n\n' .. (item.stats:gsub(', ', '\n')), {item.rare})
  elseif getCurrentTradeType() == BUY then
    g_game.buyItem(selectedItem.ptr, quantityScroll:getValue(), ignoreCapacity:isChecked(), buyWithBackpack:isChecked())
  else
    g_game.sellItem(selectedItem.ptr, quantityScroll:getValue(), ignoreEquipped:isChecked())
  end
end

function onSearchTextChange()
  refreshPlayerGoods()
end

function itemPopup(self, mousePosition, mouseButton)
  if cancelNextRelease then
    cancelNextRelease = false
    return false
  end

  if self:getParent().item.rare then  -- its tooltip says it all; the server only knows the normal item here
    return false
  end

  if mouseButton == MouseRightButton then
    local menu = g_ui.createWidget('PopupMenu')
    menu:setGameMenu(true)
    menu:addOption(tr('Look'), function() return g_game.inspectNpcTrade(self:getItem()) end)
    menu:display(mousePosition)
    return true
  elseif ((g_mouse.isPressed(MouseLeftButton) and mouseButton == MouseRightButton)
    or (g_mouse.isPressed(MouseRightButton) and mouseButton == MouseLeftButton)) then
    cancelNextRelease = true
    g_game.inspectNpcTrade(self:getItem())
    return true
  end
  return false
end

function onBuyWithBackpackChange()
  if selectedItem then
    refreshItem(selectedItem)
  end
end

function onIgnoreCapacityChange()
  refreshPlayerGoods()
end

function onIgnoreEquippedChange()
  refreshPlayerGoods()
end

function onShowAllItemsChange()
  refreshPlayerGoods()
end

function setCurrency(currency, decimal)
  CURRENCY = currency
  CURRENCY_DECIMAL = decimal
end

function setShowWeight(state)
  showWeight = state
  weightDesc:setVisible(state)
  weightLabel:setVisible(state)
end

function setShowYourCapacity(state)
  capacityDesc:setVisible(state)
  capacityLabel:setVisible(state)
  ignoreCapacity:setVisible(state)
end

function clearSelectedItem()
  idLabel:clearText()
  nameLabel:clearText()
  weightLabel:clearText()
  priceLabel:clearText()
  tradeButton:disable()
  quantityScroll:setMinimum(0)
  quantityScroll:setMaximum(0)
  if selectedItem then
    radioItems:selectWidget(nil)
    selectedItem = nil
  end
end

function getCurrentTradeType()
  if tradeButton:getText() == tr('Buy') then
    return BUY
  else
    return SELL
  end
end

function getItemPrice(item, single)
  if item.rare then
    return item.price  -- of the whole stack
  end
  local amount = 1
  local single = single or false
  if not single then
    amount = quantityScroll:getValue()
  end
  if getCurrentTradeType() == BUY then
    if buyWithBackpack:isChecked() then
      if item.ptr:isStackable() then
          return item.price*amount + 20
      else
        return item.price*amount + math.ceil(amount/20)*20
      end
    end
  end
  return item.price*amount
end

function getSellQuantity(item)
  if not item or not playerItems[item:getId()] then return 0 end
  local removeAmount = 0
  if ignoreEquipped:isChecked() then
    local localPlayer = g_game.getLocalPlayer()
    for i=1,LAST_INVENTORY do
      local inventoryItem = localPlayer:getInventoryItem(i)
      if inventoryItem and inventoryItem:getId() == item:getId() then
    	local description = inventoryItem:getTooltip()
		local hasRarity = false
		for _, rarity in ipairs({"LEGENDARY", "EPIC", "RARE", "SPECIAL"}) do
			if string.find(description:lower(), rarity:lower()) then
				hasRarity = true
				break
			end
		end
		if not hasRarity then
			removeAmount = removeAmount + inventoryItem:getCount()
		end
      end
    end
  end
  return playerItems[item:getId()] - removeAmount
end

function canTradeItem(item)
  if item.rare then
    return true
  end
  if getCurrentTradeType() == BUY then
    return (ignoreCapacity:isChecked() or (not ignoreCapacity:isChecked() and playerFreeCapacity >= item.weight)) and playerMoney >= getItemPrice(item, true)
  else
    return getSellQuantity(item.ptr) > 0
  end
end

function refreshItem(item)
  idLabel:setText(item.ptr:getId())
  nameLabel:setText(item.tier and item.tier .. ' ' .. item.name or item.name)
  weightLabel:setText(string.format('%.2f', item.weight) .. ' ' .. WEIGHT_UNIT)
  priceLabel:setText(formatCurrency(getItemPrice(item)))

  if item.rare then  -- only as a whole
    quantityScroll:setMaximum(item.count)
    quantityScroll:setMinimum(item.count)
  elseif getCurrentTradeType() == BUY then
    local capacityMaxCount = math.floor(playerFreeCapacity / item.weight)
    if ignoreCapacity:isChecked() then
      capacityMaxCount = 65535
    end
    local priceMaxCount = math.floor(playerMoney / getItemPrice(item, true))
    local finalCount = math.max(0, math.min(getMaxAmount(), math.min(priceMaxCount, capacityMaxCount)))
    quantityScroll:setMinimum(1)
    quantityScroll:setMaximum(finalCount)
  else
    quantityScroll:setMinimum(1)
    quantityScroll:setMaximum(math.max(0, math.min(getMaxAmount(), getSellQuantity(item.ptr))))
  end

  setupPanel:enable()
end

function refreshTradeItems()
  local layout = itemsPanel:getLayout()
  layout:disableUpdates()

  clearSelectedItem()

  searchText:clearText()
  setupPanel:disable()
  itemsPanel:destroyChildren()

  if radioItems then
    radioItems:destroy()
  end
  radioItems = UIRadioGroup.create()

  local currentTradeItems = tradeItems[getCurrentTradeType()]
  for key,item in pairs(currentTradeItems) do
    local itemBox = g_ui.createWidget('NPCItemBox', itemsPanel)
    itemBox.item = item

    local text = ''
    local name = item.name
    text = text .. name
    if showWeight then
      local weight = string.format('%.2f', item.weight) .. ' ' .. WEIGHT_UNIT
      text = text .. '\n' .. weight
    end
    local price = formatCurrency(item.price)
    text = text .. '\n' .. price
    itemBox:setText(text)

    local itemWidget = itemBox:getChildById('item')
    itemWidget:setItem(item.ptr)
    itemWidget.onMouseRelease = itemPopup

    radioItems:addWidget(itemBox)
  end
  addRareBoxes()

  layout:enableUpdates()
  layout:update()
end

function refreshPlayerGoods()
  if not initialized then return end

  checkSellAllTooltip()

  moneyLabel:setText(formatCurrency(playerMoney))
  capacityLabel:setText(string.format('%.2f', playerFreeCapacity) .. ' ' .. WEIGHT_UNIT)

  local currentTradeType = getCurrentTradeType()
  local searchFilter = searchText:getText():lower()
  local foundSelectedItem = false

  local items = itemsPanel:getChildCount()
  for i=1,items do
    local itemWidget = itemsPanel:getChildByIndex(i)
    local item = itemWidget.item

    local canTrade = canTradeItem(item)
    itemWidget:setOn(canTrade)
    itemWidget:setEnabled(canTrade)

    local searchCondition = (searchFilter == '') or (searchFilter ~= '' and string.find(((item.tier and item.tier .. ' ' or '') .. item.name):lower(), searchFilter, 1, true) ~= nil)
    local showAllItemsCondition = (currentTradeType == BUY) or (showAllItems:isChecked()) or (currentTradeType == SELL and not showAllItems:isChecked() and canTrade)
    itemWidget:setVisible(searchCondition and showAllItemsCondition)

    if selectedItem == item and itemWidget:isEnabled() and itemWidget:isVisible() then
      foundSelectedItem = true
    end
  end

  if not foundSelectedItem then
    clearSelectedItem()
  end

  if selectedItem then
    refreshItem(selectedItem)
  end
end

function onOpenNpcTrade(items)
  tradeItems[BUY] = {}
  tradeItems[SELL] = {}
  for key,item in pairs(items) do
    if item[4] > 0 then
      local newItem = {}
      newItem.ptr = item[1]
      newItem.name = item[2]
      newItem.weight = item[3] / 100
      newItem.price = item[4]
      table.insert(tradeItems[BUY], newItem)
    end
    
    if item[5] > 0 then
      local newItem = {}
      newItem.ptr = item[1]
      newItem.name = item[2]
      newItem.weight = item[3] / 100
      newItem.price = item[5]
      table.insert(tradeItems[SELL], newItem)
    end
  end

  resetRarities()
  refreshTradeItems()
  addEvent(show) -- player goods has not been parsed yet
end

function closeNpcTrade()
  g_game.closeNpcTrade()
  addEvent(hide)
end

function onCloseNpcTrade()
  addEvent(hide)
end

function onPlayerGoods(money, items)
  playerMoney = money

  playerItems = {}
  for key,item in pairs(items) do
    local id = item[1]:getId()
    if not playerItems[id] then
      playerItems[id] = item[2]
    else
      playerItems[id] = playerItems[id] + item[2]
    end
  end

  refreshPlayerGoods()
  requestRarities(250)  -- the bags have changed
end

function onFreeCapacityChange(localPlayer, freeCapacity, oldFreeCapacity)
  playerFreeCapacity = freeCapacity

  if npcWindow:isVisible() then
    refreshPlayerGoods()
  end
end

function onInventoryChange(inventory, item, oldItem)
  refreshPlayerGoods()
end

function getTradeItemData(id, type)
  if table.empty(tradeItems[type]) then
    return false
  end

  if type then
    for key,item in pairs(tradeItems[type]) do
      if item.ptr and item.ptr:getId() == id then
        return item
      end
    end
  else
    for _,items in pairs(tradeItems) do
      for key,item in pairs(items) do
        if item.ptr and item.ptr:getId() == id then
          return item
        end
      end
    end
  end
  return false
end

function checkSellAllTooltip()
  sellAllButton:setEnabled(true)
  sellAllButton:removeTooltip()
  sellAllWithDelayButton:setEnabled(true)
  sellAllWithDelayButton:removeTooltip()

  local total = 0
  local info = ''
  local first = true

  for key, amount in pairs(playerItems) do
    local data = getTradeItemData(key, SELL)
    if data then
      amount = getSellQuantity(data.ptr)
      if amount > 0 then
        if data and amount > 0 then
          info = info..(not first and "\n" or "")..
                 amount.." "..
                 data.name.." ("..
                 data.price*amount.." gold)"

          total = total+(data.price*amount)
          if first then first = false end
        end
      end
    end
  end
  if raritiesShown() then
    for _, item in ipairs(rareItems) do
      info = info .. (info ~= '' and '\n' or '') .. item.fullName .. ' (' .. item.price .. ' gold)'
      total = total + item.price
    end
  end
  if info ~= '' then
    info = info.."\nTotal: "..total.." gold"
    sellAllButton:setTooltip(info)
    sellAllWithDelayButton:setTooltip(info)
  else
    sellAllButton:setEnabled(false)
    sellAllWithDelayButton:setEnabled(false)
  end
end

function formatCurrency(amount)
  if CURRENCY_DECIMAL then
    return string.format("%.02f", amount/100.0) .. ' ' .. CURRENCY
  else
    return amount .. ' ' .. CURRENCY
  end
end

function getMaxAmount()
  if getCurrentTradeType() == SELL and g_game.getFeature(GameDoubleShopSellAmount) then
    return 10000
  end
  return 100
end

function sellAll(delayed, exceptions, rareSold)
  -- backward support
  if type(delayed) == "table" then
    exceptions = delayed
    delayed = false
  end
  exceptions = exceptions or {}
  if raritiesShown() and #rareItems > 0 and not rareSold then
    local indexes, gold, lines = {}, 0, {}
    for index, item in ipairs(rareItems) do
      indexes[index] = item.rare
      gold = gold + item.price
      if index <= MAX_CONFIRM_LINES then
        lines[index] = item.fullName .. ': ' .. item.stats
      end
    end
    local text = #rareItems == 1 and tr('Sell all, also this item for %s?', formatCurrency(gold))
      or tr('Sell all, also %d items with a rarity for %s?', #rareItems, formatCurrency(gold))
    if #rareItems > MAX_CONFIRM_LINES then
      table.insert(lines, tr('and %d more', #rareItems - MAX_CONFIRM_LINES))
    end
    confirmRarities(text .. '\n\n' .. table.concat(lines, '\n'), indexes, function() sellAll(delayed, exceptions, true) end)
    return
  end
  removeEvent(sellAllWithDelayEvent)
  local queue = {}
  for _,entry in ipairs(tradeItems[SELL]) do
    local id = entry.ptr:getId()
    if not table.find(exceptions, id) then
      local sellQuantity = getSellQuantity(entry.ptr)
      while sellQuantity > 0 do
        local maxAmount = math.min(sellQuantity, getMaxAmount())
        if delayed then
          g_game.sellItem(entry.ptr, maxAmount, ignoreEquipped:isChecked())
          sellAllWithDelayEvent = scheduleEvent(function() sellAll(true, exceptions, true) end, 1100)
          return
        end
        table.insert(queue, {entry.ptr, maxAmount, ignoreEquipped:isChecked()})
        sellQuantity = sellQuantity - maxAmount
      end
    end
  end
  for _, entry in ipairs(queue) do
    g_game.sellItem(entry[1], entry[2], entry[3])
  end
end

-- Rising Continents: items with a rarity ----------------------------------------------------------------------------

function resetRarities()  -- off at every trade
  removeEvent(rareRequest)
  rareRequest = nil
  closeRareConfirm()
  rareItems, rareList = {}, nil
  includeRarities:setChecked(false)
end

function requestRarities(delay)
  removeEvent(rareRequest)
  rareRequest = nil
  if includeRarities:isChecked() then
    rareRequest = scheduleEvent(function()
      rareRequest = nil
      sendRarityTrade({action = 'include', on = true})
    end, delay)
  end
end

function onIncludeRaritiesChange()
  if not initialized then return end
  if includeRarities:isChecked() then
    requestRarities(1)
  else
    requestRarities(0)
    rareItems, rareList = {}, nil
    sendRarityTrade({action = 'include', on = false})
    refreshRareBoxes()
  end
end

function confirmRarities(text, indexes, after)
  closeRareConfirm()
  local list = rareList
  local function yes()
    closeRareConfirm()
    if list ~= rareList then
      modules.game_textmessage.displayFailureMessage(tr('Your items have changed. Please try again.'))
      return
    end
    sendRarityTrade({action = 'sell', list = list, items = indexes})
    if after then after() end
  end
  rareConfirm = displayGeneralBox(tr('Sell a rarity'), text, {
    { text = tr('Sell'), callback = yes },
    { text = tr('Keep'), callback = closeRareConfirm },
    anchor = AnchorHorizontalCenter }, yes, closeRareConfirm)
end

-- the boxes of the rare items, before the normal ones
function addRareBoxes()
  if not raritiesShown() then return end
  for index, item in ipairs(rareItems) do
    local itemBox = g_ui.createWidget('NPCRareItemBox')
    itemsPanel:insertChild(index, itemBox)
    itemBox.item = item
    itemBox:setText(formatCurrency(item.price))
    local rareName = itemBox:getChildById('rareName')
    rareName:setText(item.tier .. '\n' .. item.name)
    rareName:setColor(item.color)
    itemBox:setTooltip(item.description)
    itemBox.itemTooltip = true  -- the same panel as in the bags
    local itemWidget = itemBox:getChildById('item')
    itemWidget:setItem(item.ptr)
    itemWidget:setBorderWidth(1)
    itemWidget:setBorderColor(item.color)
    itemWidget.onMouseRelease = itemPopup
    radioItems:addWidget(itemBox)
  end
end

function refreshRareBoxes()
  if not radioItems then return end
  if selectedItem and selectedItem.rare then
    clearSelectedItem()
  end
  local layout = itemsPanel:getLayout()
  layout:disableUpdates()
  for _, itemBox in ipairs(itemsPanel:getChildren()) do
    if itemBox.item.rare then
      radioItems:removeWidget(itemBox)
      itemBox:destroy()
    end
  end
  addRareBoxes()
  layout:enableUpdates()
  layout:update()
  refreshPlayerGoods()
end

function onRarityTrade(protocol, opcode, data)
  if type(data) ~= 'table' or not initialized then return end
  if data.action == 'goods' and type(data.items) == 'table' then
    if not includeRarities:isChecked() then return end
    rareItems, rareList = {}, data.list
    for index, entry in ipairs(data.items) do
      local count = tonumber(entry.count) or 1
      local tier = tostring(entry.tier)
      table.insert(rareItems, {rare = index, ptr = Item.create(tonumber(entry.id) or 0, count), count = count, weight = 0,
        name = tostring(entry.name), tier = tier, fullName = (count > 1 and count .. ' ' or '') .. tier .. ' ' .. tostring(entry.name),
        price = tonumber(entry.price) or 0, color = tostring(entry.color), stats = tostring(entry.stats),
        description = tostring(entry.description)})
    end
    refreshRareBoxes()
  elseif data.action == 'closed' then
    resetRarities()
  end
end
