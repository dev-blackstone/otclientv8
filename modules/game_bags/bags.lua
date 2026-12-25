-- One "Bags" window for the bag rack (server docs/inventory-concept.md): the rack in its own slot (sent as
-- slot 11, the 10.98 "purse") holds 2 profession bags and 3 backpacks. The consumable bag sits in the backpack
-- slot and opens as its own container window, so it is not part of this window. This module opens the rack and its bags as ordinary containers, keeps them out of game_containers'
-- windows (see claim), and draws them as one big bag like WoW's combined backpack: a search box, one grid of all
-- slots aligned to the bottom, the money (kept in the bank, opcode 16) and the bag bar below. A free window
-- (HUD view) can be widened for more columns.
-- Every move is an ordinary item move, so the server checks all of it; a stock client simply shows the containers.

-- The rack has its own picture (custom/pictures/bag_rack.png in the assets repo), a client object no other item uses;
-- the client knows the rack by it and by the container name the server sends.
RACK_CLIENT_ID = 36562
RACK_NAME = 'bag rack'
-- not bags, although the item files call them containers: using them opens their rewards (bounty, pirate chest)
local USABLE_CONTAINERS = { [6104] = true, [35644] = true }
RACK_SLOTS = 5               -- 2 profession bags, 3 backpacks

bagsWindow = nil
bagsButton = nil

local rack = nil            -- the rack's Container
local bags = {}             -- containerId -> Container, bags of the rack that are open for this window
local refreshEvent = nil
local openRackEvent = nil
local loadingUntil = 0      -- after login the bags open one by one: until all are open (or this time) the window
                            -- shows nothing, so it appears once, in its final shape
local LOAD_TIME = 5000

local function enabled()
  return bagsWindow ~= nil and g_game.isOnline()
end

local function wornRack()
  local player = g_game.getLocalPlayer()
  local item = player and player:getInventoryItem(InventorySlotPurse)
  if item and item:getId() == RACK_CLIENT_ID then return item end
  return nil
end

-- item id -> how many bags of that id the rack holds
local function rackBagIds()
  local ids = {}
  if rack then
    for _, item in ipairs(rack:getItems()) do
      if item:isContainer() then ids[item:getId()] = (ids[item:getId()] or 0) + 1 end
    end
  end
  return ids
end

-- open bags by item id
local function openBagIds()
  local ids = {}
  for _, container in pairs(bags) do
    local item = container:getContainerItem()
    if item then ids[item:getId()] = (ids[item:getId()] or 0) + 1 end
  end
  return ids
end

-- Called by game_containers before it makes a window: true means this module shows the container.
function claim(container, previousContainer)
  if not enabled() then return false end
  local item = container:getContainerItem()
  if not item then return false end
  local id = item:getId()

  -- the rack can only be worn (the server keeps it in its slot), so it is ours even before the slot arrives
  local player = g_game.getLocalPlayer()
  local purse = player and player:getInventoryItem(InventorySlotPurse)
  if container:getName():lower() == RACK_NAME and (wornRack() or not purse) then
    rack = container
    scheduleRefresh()
    return true
  end

  -- a bag of the rack: the server opens them (after login, and when a bag goes into the rack)
  if previousContainer and bags[previousContainer:getId()] then
    bags[previousContainer:getId()] = nil
  end
  if rack and container:hasParent() then
    local wanted, open = rackBagIds(), openBagIds()
    if (wanted[id] or 0) > (open[id] or 0) then
      bags[container:getId()] = container
      scheduleRefresh()
      return true
    end
  end
  return false
end

function isClaimed(container)
  return container == rack or bags[container:getId()] ~= nil
end

-- take over the rack and its bags when they are already open (opened again after login, or this module reloaded):
-- opening an open container again would close it
function adoptOpenContainers()
  local list = g_game.getContainers()
  local function take(container)
    if claim(container) and container.window and modules.game_containers then
      modules.game_containers.destroy(container)
    end
  end
  for _, container in pairs(list) do
    if not rack and container:getName():lower() == RACK_NAME then take(container) end
  end
  for _, container in pairs(list) do
    if rack and not isClaimed(container) then take(container) end
  end
end

-- The server keeps the rack's bags open (it opens a bag that comes into the rack and closes one that leaves it):
-- this only takes over the ones that are open. Opening them from here could pick the wrong one of two equal bags.
function syncBags()
  if not rack then return end
  adoptOpenContainers()
end

local function titleOf(container)
  local name = container:getName()
  return name:sub(1, 1):upper() .. name:sub(2)
end

-- what an item's text says about it, without its weight (that changes with what is inside)
local function textWithoutWeight(item)
  return (item:getTooltip():gsub('It weighs[^\n]*', ''))
end

-- the item's own text for the item tooltip (rarity colours and stats), with the used slots instead of only the size
local function bagTooltip(item, container)
  local slots = string.format('Slots:%d/%d', container:getItemsCount(), container:getCapacity())
  local text, found = item:getTooltip():gsub('Vol:%d+', slots, 1)
  return found > 0 and text or (titleOf(container) .. ' (' .. slots .. ').')
end

-- bags in rack order: each rack item matched to one open bag of the same id, and of the same rarity where two bags
-- share an id
local function orderedBags()
  local result, used = {}, {}
  if not rack then return result end
  local cids = {}
  for cid in pairs(bags) do cids[#cids + 1] = cid end
  table.sort(cids)   -- equal bags always pair the same way
  local items, match = rack:getItems(), {}
  for _, exact in ipairs({true, false}) do
    for index, item in ipairs(items) do
      for _, cid in ipairs(cids) do
        local bagItem = bags[cid]:getContainerItem()
        if not match[index] and not used[cid] and bagItem and bagItem:getId() == item:getId()
          and (not exact or textWithoutWeight(bagItem) == textWithoutWeight(item)) then
          used[cid] = true
          match[index] = bags[cid]
        end
      end
    end
  end
  for index = 1, #items do result[#result + 1] = match[index] end
  return result
end

-- Laid out like WoW's combined backpack: no colours per bag; hovering a bag in the bag bar lights up its slots,
-- and the search box dims every slot whose item does not match.
local CELL = 34                  -- grid cell size (sections layout); the item inside is 32
local HIGHLIGHT = '#f0c850'      -- border of the hovered bag's slots
local OPCODE_MONEY = 16

local cellsOfBag = {}            -- bag index -> its slots (for the hover highlight)
local allCells = {}              -- every slot, for the search
local lastColumns = 0
local searchText = ''
local balance = nil              -- bank balance from the server (opcode 16); nil until it arrives

local function highlightBag(index, on)
  for _, cell in ipairs(cellsOfBag[index] or {}) do
    cell:setBorderColor(on and HIGHLIGHT or '#00000000')
  end
end


-- free placement ------------------------------------------------------------------------------------------------

local pendingDrop = nil          -- {id, cell}: an item dropped on an empty cell from outside, until it arrives
placedCells = {}

local function layoutKey()
  return 'rcBagsLayout_' .. (g_game.getCharacterName() or ''):gsub('[^%w]', '_')
end

-- the saved layout: one entry per cell, "bag:itemId" or empty
function loadLayout(cellCount)
  local layout = {}
  local text = g_settings.getString(layoutKey())
  local cell = 0
  for entry in (text .. ','):gmatch('([^,]*),') do
    cell = cell + 1
    local bag, id = entry:match('^(%d+):(%d+)$')
    if bag and cell <= cellCount then layout[cell] = { bag = tonumber(bag), id = tonumber(id) } end
  end
  return layout
end

function saveLayout(layout, cellCount)
  local parts = {}
  for cell = 1, cellCount do
    local entry = layout[cell]
    parts[cell] = entry and (entry.bag .. ':' .. entry.id) or ''
  end
  g_settings.set(layoutKey(), table.concat(parts, ','))
end

-- A drop on a grid cell. Every cell belongs to one bag, so a bag's slots always stay together.
-- From a cell of the same bag: only the picture moves (the item stays where it is), swapping with what is there.
-- From anywhere else (another bag's cell, another container, the ground, the equipment): a real move into this
-- cell's bag, and on an empty cell the item lands in that cell.
function onCellDrop(self, widget, mousePos, forced)
  if not widget or not widget.currentDragThing then return false end
  local dragged, target = widget.currentDragThing, self:getItem()
  local merge = target and dragged:isStackable() and target:getId() == dragged:getId()   -- stacks still merge
  local fromGrid = widget.bagCell and widget ~= self and widget:getParent()
    and widget:getParent():getParent() == self:getParent():getParent()
  if not merge and fromGrid and widget.homeBag == self.homeBag then
    local layout = loadLayout(#allCells)
    layout[self.bagCell], layout[widget.bagCell] = layout[widget.bagCell], layout[self.bagCell]
    saveLayout(layout, #allCells)
    self:setBorderWidth(0)
    refresh()
    return true
  end
  if not merge then
    -- into this cell's bag, at its end: an item already in the cell keeps its place
    local container = self.homeBag and orderedBags()[self.homeBag]
    if container then
      if container:getItemsCount() >= container:getCapacity() then
        if modules.game_textmessage then
          modules.game_textmessage.displayFailureMessage(tr('There is no room in this bag.'))
        end
        self:setBorderWidth(0)
        return true
      end
      self.position = container:getSlotPosition(container:getItemsCount())
    end
    if not target and dragged:isItem() then
      pendingDrop = { id = dragged:getId(), cell = self.bagCell, time = g_clock.millis() }
    end
  end
  return UIItem.onDrop(self, widget, mousePos, forced)
end


local pendingBarDrop = nil       -- {id, position, time}: a bag dropped on an empty bar slot, until it arrives

local function barKey()
  return 'rcBagsBar_' .. (g_game.getCharacterName() or ''):gsub('[^%w]', '_')
end

function loadBarLayout()
  local layout, position = {}, 0
  for entry in (g_settings.getString(barKey()) .. ','):gmatch('([^,]*),') do
    position = position + 1
    layout[position] = tonumber(entry)
  end
  return layout
end

function saveBarLayout(layout)
  local parts = {}
  for position = 1, RACK_SLOTS do parts[position] = layout[position] and tostring(layout[position]) or '' end
  g_settings.set(barKey(), table.concat(parts, ','))
end

-- A drop on a bag bar slot. From the bar itself: only the pictures swap. From outside: an ordinary move into the
-- rack (the server checks it), and the bag shows in the slot it was dropped on.
function onBarDrop(self, widget, mousePos, forced)
  if not widget or not widget.currentDragThing then return false end
  if widget.barPosition and widget ~= self and widget:getParent() == self:getParent() then
    local layout = loadBarLayout()
    layout[self.barPosition], layout[widget.barPosition] = layout[widget.barPosition], layout[self.barPosition]
    saveBarLayout(layout)
    self:setBorderWidth(0)
    refresh()
    return true
  end
  if not self:getItem() and widget.currentDragThing:isItem() then
    pendingBarDrop = { id = widget.currentDragThing:getId(), position = self.barPosition, time = g_clock.millis() }
  end
  return UIItem.onDrop(self, widget, mousePos, forced)
end

local function applySearch()
  local query = searchText:lower()
  for _, cell in ipairs(allCells) do
    local item = cell:getChildById('item'):getItem()
    local match = query == '' or (item ~= nil and item:getTooltip():lower():find(query, 1, true) ~= nil)
    cell:getChildById('shade'):setVisible(not match)
  end
end

-- The window is not focusable (a click on it must not take the keyboard from the chat line), so the search box
-- alone could never get keys: while it is in use the window becomes focusable. Enter or Escape hand the
-- keyboard back to the chat line.
function focusSearch(widget)
  bagsWindow:setFocusable(true)
  -- focus every parent down to the box, so the keys reach it (focus() alone only sets it inside its parent)
  local chain, w = {}, widget
  while w and w:getParent() do table.insert(chain, 1, w) w = w:getParent() end
  for _, child in ipairs(chain) do child:getParent():focusChild(child, MouseFocusReason) end
  return false   -- let the text edit place the cursor
end

function onSearchFocus(widget)
  if not widget:isFocused() then bagsWindow:setFocusable(false) end
end

local function leaveSearch()
  bagsWindow:setFocusable(false)   -- hands the focus back to where it was (the chat line, or the game)
end

function onSearch(text)
  searchText = text or ''
  applySearch()
end

local function setRarityFrame(item, widget)
  if item and modules.game_containers and modules.game_containers.setRarityFrame then
    modules.game_containers.setRarityFrame(item, widget)
  else
    widget:setImageSource('/images/ui/item')
  end
end

-- columns that fit the window; the grid gets exactly this many, so it never re-flows on its own
local function columnsOf(contents, reserved)
  local width = contents:getWidth() - contents:getPaddingLeft() - contents:getPaddingRight() - (reserved or 0)
  return math.max(1, math.floor(width / CELL))
end

-- slot rows: the window shows bagsWindow.hudSlotRows of them (set by dragging its top edge, saved with the HUD
-- layout; nil: all), and never more than fit on the screen above its bottom edge. The rest scroll.
SCROLL_WIDTH = 14
function slotRowsShown(rows)
  local shown = rows
  local limit = bagsWindow.hudSlotRows
  if limit then shown = math.min(shown, math.max(1, limit)) end
  -- a max height set in the HUD editor
  local maxH = bagsWindow.hudMaxHeight
  if not maxH and modules.game_hudlayout and modules.game_hudlayout.getMaxSize then
    maxH = modules.game_hudlayout.getMaxSize('bagsWindow').h
  end
  if maxH then
    local frame = bagsWindow:recursiveGetChildById('slotFrame')
    local others = bagsWindow:getHeight() - frame:getHeight()
    shown = math.min(shown, math.max(1, math.floor((maxH - others) / CELL)))
  end
  local parent = bagsWindow:getParent()
  if parent and parent:getClassName() ~= 'UIMiniWindowContainer' then
    -- everything but the slots: title, search, money line, bag bar
    local frame = bagsWindow:recursiveGetChildById('slotFrame')
    local others = bagsWindow:getHeight() - frame:getHeight()
    local bottom = bagsWindow:getY() + bagsWindow:getHeight()
    -- up to the screen's top, or to the lowest window above it (the battle list, say), 6 px below that
    local top = parent:getY()
    local left, right = bagsWindow:getX(), bagsWindow:getX() + bagsWindow:getWidth()
    for _, w in ipairs(parent:getChildren()) do
      if w ~= bagsWindow and w:isVisible() and w.getClassName and w:getClassName() == 'UIMiniWindow'
          and w:getX() < right and left < w:getX() + w:getWidth() then
        local wb = w:getY() + w:getHeight()
        if wb < bottom - others and wb + 6 > top then top = wb + 6 end
      end
    end
    local room = bottom - top - others
    shown = math.min(shown, math.max(1, math.floor(room / CELL)))
  elseif parent then  -- classic view: what the side panel has left
    local frame = bagsWindow:recursiveGetChildById('slotFrame')
    local others = bagsWindow:getHeight() - frame:getHeight()
    shown = math.min(shown, math.max(2, math.floor((parent:getFreeHeight(bagsWindow) - others) / CELL)))
  end
  return shown
end

-- money ------------------------------------------------------------------------------------------------------

local function formatGold(amount)
  local text = tostring(math.floor(amount))
  local result = text:reverse():gsub('(%d%d%d)', '%1,'):reverse()
  return (result:gsub('^,', ''))
end

-- the amount and the coins get a little bigger and brighter together, as the rack picture does. The coins grow into
-- their padding and the text to the left, so nothing else moves.
local function setGoldHovered(gold, hovered)
  local amount, coin = gold:getChildById('amount'), gold:getChildById('coin')
  amount:setFont(hovered and 'terminus-15px-bold' or 'terminus-14px-bold')
  amount:setColor(hovered and '#ffe070' or '#f0d070')
  amount:resizeToText()
  coin:setPadding(hovered and 0 or 2)
  coin:setItemColor(hovered and '#ffffff' or '#dcdcdc')
end

local function showBalance()
  if not bagsWindow then return end
  local gold = bagsWindow:recursiveGetChildById('dropGold')
  local amount = gold:getChildById('amount')
  amount:setText(balance and formatGold(balance) or '...')
  amount:resizeToText()
  gold:setWidth(amount:getWidth() + amount:getMarginRight() + gold:getChildById('coin'):getWidth())   -- the button is only as wide as the number
  -- a small pile of coins looks like money; one coin is a dot
  local coin = gold:getChildById('coin')
  coin:setItem(Item.create(3031, 5))
  coin:setShowCount(false)   -- the 5 only picks the pile picture
end

local DROP_ERRORS = {
  [400] = 'That is not an amount of gold you can drop.',
  [402] = 'You do not have that much gold.',
  [409] = 'You cannot drop gold here.',
  [429] = 'You are exhausted.',
}

local SORT_ERRORS = {
  [409] = 'You carry no bags to sort.',
  [429] = 'You are exhausted.',
}

local function onMoneyOpcode(protocol, opcode, data)
  if type(data) ~= 'table' then return end
  if tonumber(data.balance) then
    balance = tonumber(data.balance)
    showBalance()
  end
  local code = tonumber(data.code)
  if data.action == 'drop' and code and code ~= 200 and modules.game_textmessage then
    modules.game_textmessage.displayFailureMessage(tr(DROP_ERRORS[code] or 'You cannot drop gold now.'))
  elseif data.action == 'sort' and code == 200 then
    -- the server's order shows: forget which cell each item was put in
    g_settings.set(layoutKey(), '')
    scheduleRefresh()
  elseif data.action == 'sort' and code and modules.game_textmessage then
    modules.game_textmessage.displayFailureMessage(tr(SORT_ERRORS[code] or 'You cannot sort your bags now.'))
  end
end

local function sendMoney(data)
  local protocol = g_game.getProtocolGame()
  if protocol then protocol:sendExtendedJSONOpcode(OPCODE_MONEY, data) end
end

function sortBags()
  if g_game.isOnline() then sendMoney({action = 'sort'}) end
end

local dropBox = nil
function askDropGold()
  if dropBox or not g_game.isOnline() then return end
  local most = math.min(balance or 0, 1000000)
  if most < 1 then
    if modules.game_textmessage then modules.game_textmessage.displayFailureMessage(tr('You have no gold to drop.')) end
    return
  end
  dropBox = UIInputBox.create(tr('Drop gold'), function(amount)
    dropBox = nil
    amount = tonumber(amount)
    if amount and amount >= 1 then sendMoney({action = 'drop', amount = math.floor(amount)}) end
  end, function() dropBox = nil end)
  local spinBox = dropBox:addSpinBox(tr('Gold to drop at your feet:'), 1, most, math.min(100, most), 1)
  -- a slider under the field: dragging sets the amount, typing moves the slider
  local slider = g_ui.createWidget('HorizontalScrollBar', dropBox)
  slider:setMarginTop(4)
  slider:setMarginBottom(6)
  slider:setMinimum(1)
  slider:setMaximum(most)
  slider:setStep(math.max(1, math.floor(most / 100)))
  slider:setValue(spinBox:getValue())
  local syncing = false
  connect(slider, { onValueChange = function(self, value)
    if syncing then return end
    syncing = true
    spinBox:setValue(value)
    syncing = false
  end })
  connect(spinBox, { onValueChange = function(self, value)
    if syncing then return end
    syncing = true
    slider:setValue(value)
    syncing = false
  end })
  dropBox:display(tr('Drop'), tr('Cancel'))
end

-- window -----------------------------------------------------------------------------------------------------

-- true while the rack or its bags are still opening after login
local function loading()
  if g_clock.millis() >= loadingUntil or not wornRack() then return false end
  if not rack then return true end
  local wanted, open = 0, 0
  for _, count in pairs(rackBagIds()) do wanted = wanted + count end
  for _ in pairs(bags) do open = open + 1 end
  return open < wanted
end

function refresh()
  refreshEvent = nil
  -- offline (logging out) nothing is drawn: a refresh then would shrink the window to "no rack", and it would
  -- show that way for a moment at the next login
  if not bagsWindow or not g_game.isOnline() then return end
  local contentsPanel = bagsWindow:getChildById('contentsPanel')
  if loading() then
    contentsPanel:setVisible(false)
    scheduleRefresh()   -- which also opens the next bag
    return
  end
  loadingUntil = 0
  contentsPanel:setVisible(true)
  local bar = bagsWindow:recursiveGetChildById('bagBar')
  local sections = bagsWindow:recursiveGetChildById('sections')
  local emptyLabel = bagsWindow:recursiveGetChildById('emptyLabel')
  local gold = bagsWindow:recursiveGetChildById('gold')
  local searchRow = bagsWindow:recursiveGetChildById('searchRow')   -- the search box and the sort button
  bar:destroyChildren()
  sections:destroyChildren()
  cellsOfBag, allCells = {}, {}

  local free, total = 0, 0
  local ordered = rack and orderedBags() or {}
  local worn = wornRack()
  -- collapsed: the slots and the search box are hidden, the bag bar and the money stay (click the rack button)
  local collapsed = g_settings.getBoolean('rcBagsCollapsed')
  emptyLabel:setVisible(not rack)
  emptyLabel:setText(worn and tr('Opening your bags...') or tr('No bag rack worn.'))
  searchRow:setVisible(rack ~= nil and not collapsed)
  sections:setVisible(rack ~= nil and not collapsed)

  -- bag bar, as WoW's: always at the bottom, the rack's 4 bags left of the rack itself (the big button at the
  -- right end); empty slots until the rack is open. Hovering a bag lights up its slots.
  -- free placement: each bag keeps the bar slot it was dragged to (only the picture; the rack keeps its order)
  local slotBag, nextBag = {}, 1         -- rack slot -> index in ordered (its open container)
  local rackItems = {}
  for slot = 0, (rack and math.min(rack:getCapacity(), RACK_SLOTS) or 0) - 1 do
    local item = rack:getItem(slot)
    rackItems[slot] = item
    local container = ordered[nextBag]
    if item and container and container:getContainerItem() and container:getContainerItem():getId() == item:getId() then
      slotBag[slot] = nextBag
      nextBag = nextBag + 1
    end
  end
  local saved = loadBarLayout()
  local shown, usedSlot = {}, {}        -- bar position -> rack slot
  for position = 1, RACK_SLOTS do
    for slot, item in pairs(rackItems) do
      if saved[position] and item:getId() == saved[position] and not usedSlot[slot] then
        shown[position], usedSlot[slot] = slot, true
        break
      end
    end
  end
  for slot = 0, RACK_SLOTS - 1 do
    if rackItems[slot] and not usedSlot[slot] then
      local position = pendingBarDrop and g_clock.millis() - pendingBarDrop.time < 3000
        and pendingBarDrop.id == rackItems[slot]:getId() and not shown[pendingBarDrop.position] and pendingBarDrop.position
      if position then pendingBarDrop = nil end
      for free = 1, RACK_SLOTS do
        if position then break end
        if not shown[free] then position = free end
      end
      if position then shown[position], usedSlot[slot] = slot, true end
    end
  end
  -- the bag groups in the grid follow the bar's order (first bar bag at the bottom, next to the bar)
  local gridOrder, inGrid = {}, {}
  for position = 1, RACK_SLOTS do
    local index = shown[position] and slotBag[shown[position]]
    if index then gridOrder[#gridOrder + 1], inGrid[index] = index, true end
  end
  for index = 1, #ordered do if not inGrid[index] then gridOrder[#gridOrder + 1] = index end end
  local newBar = {}
  for position = 1, RACK_SLOTS do
    local widget = g_ui.createWidget('BagBarSlot', bar)
    local slot = shown[position]
    local item = slot and rackItems[slot] or nil
    widget:setItem(item)
    widget:setOn(item ~= nil)
    if item then setRarityFrame(item, widget) end
    widget.barPosition = position
    newBar[position] = item and item:getId() or nil
    if not item then
      widget:setTooltip(tr('Empty bag slot: drag a profession bag or a backpack here.') .. '\n'
        .. tr('Profession bags: Tamsin, the profession trainer, gives you one when you learn a gathering profession and sells more.') .. '\n'
        .. tr('Bigger bags are made by leatherworkers.'))
    end
    if rack then widget.position = rack:getSlotPosition(slot or rack:getItemsCount()) end
    -- a right-click would "use" the bag, which closes its container: the bar's bags only drag (in or out)
    widget.onMouseRelease = function(self, mousePos, button)
      if button == MouseRightButton then return true end
      return UIItem.onMouseRelease(self, mousePos, button)
    end
    widget.onDrop = onBarDrop
    local index = slot and slotBag[slot]
    local container = index and ordered[index]
    if container then
      widget:setTooltip(bagTooltip(item, container))
      widget.itemTooltip = true
      -- connect, not assign: an assigned onHoverChange replaces the one that shows the tooltip
      connect(widget, { onHoverChange = function(self, hovered) highlightBag(index, hovered) end })
    end
  end
  if rack then saveBarLayout(newBar) end
  local rackButton = g_ui.createWidget('BagBarRack', bar)
  rackButton:setItem(worn)
  rackButton:setVirtual(true)   -- the rack stays in its slot: it cannot be dragged anywhere (the server refuses too)
  rackButton:setTooltip(tr('Bag rack: holds 2 profession bags and 3 backpacks') .. '\n'
    .. tr('The stats of all worn bags add up') .. '\n'
    .. (collapsed and tr('Click or right-click to show the bag slots') or tr('Click or right-click to hide the bag slots (the bag bar stays)')))
  -- a left or right click folds the bag slots away; a right click must never "use" the rack (that closes it)
  rackButton.onMouseRelease = function(self, mousePos, button)
    if (button == MouseLeftButton or button == MouseRightButton) and self:containsPoint(mousePos) then toggleCollapsed() end
    return true
  end
  connect(rackButton, { onHoverChange = function(self, hovered)
    for index in pairs(cellsOfBag) do highlightBag(index, hovered) end
  end })

  if rack then

    -- one grid for all bags. The last bag comes first, so the first bag sits at the bottom next to the bar,
    -- and the gap of a partial row goes to the top left: the bottom rows stay full.
    local count = 0
    for _, container in ipairs(ordered) do count = count + container:getCapacity() end
    local columns = columnsOf(bagsWindow:getChildById('contentsPanel'))
    local rows = math.ceil(count / columns)
    -- more rows than the set height: the slots scroll, and the scrollbar takes a column's room on the right
    local shown = slotRowsShown(rows)
    local scrolls = shown < rows
    if scrolls then
      columns = math.max(1, columnsOf(bagsWindow:getChildById('contentsPanel'), SCROLL_WIDTH))
      rows = math.ceil(count / columns)
      shown = slotRowsShown(rows)
      scrolls = shown < rows
    end
    lastColumns = columns
    sections:getLayout():setNumColumns(columns)
    sections:getLayout():setNumLines(rows)
    sections:setHeight(rows * CELL)
    local slotFrame = bagsWindow:recursiveGetChildById('slotFrame')
    slotFrame:setHeight(shown * CELL)
    lastRows, lastShown = rows, shown
    local slotArea = bagsWindow:recursiveGetChildById('slotArea')
    slotArea:setMarginRight(scrolls and SCROLL_WIDTH or 0)
    bagsWindow:recursiveGetChildById('slotScroll'):setVisible(scrolls)
    local gap = (columns - count % columns) % columns
    for _ = 1, gap do g_ui.createWidget('BagGap', sections) end

    -- free placement: each item keeps the cell it was put in (layout, per character). Cell i (from the top
    -- left, after the gap) is by default slot i of the bags, last bag of the bar first.
    local home, real = {}, {}            -- cell -> bag index; bag index -> {slot -> item}
    for position = #gridOrder, 1, -1 do
      local index = gridOrder[position]
      local container = ordered[index]
      local used, capacity = container:getItemsCount(), container:getCapacity()
      free, total = free + capacity - used, total + capacity
      cellsOfBag[index] = {}
      real[index] = {}
      for slot = 0, capacity - 1 do
        home[#home + 1] = index
        real[index][slot] = container:getItem(slot)
      end
    end
    local cellCount = #home
    local layout = loadLayout(cellCount)
    local placed = {}                    -- cell -> {bag, slot}
    local taken = {}                     -- "bag:slot" -> true
    -- Every cell belongs to one bag (home), so each bag's slots stay one block.
    -- 1. items stay in their cell: the first unplaced item with the same id in the cell's bag (only the picture
    -- moves, so which of two equal items sits where does not matter)
    for cell = 1, cellCount do
      local want = layout[cell]
      local index = home[cell]
      if want and want.bag == index then
        for slot = 0, ordered[index]:getCapacity() - 1 do
          local item = real[index][slot]
          if item and item:getId() == want.id and not taken[index .. ':' .. slot] then
            taken[index .. ':' .. slot] = true
            placed[cell] = { bag = index, slot = slot }
            break
          end
        end
      end
    end
    -- 2. new items: the cell they were dropped on (when it is in their bag), else the first free cell of their bag
    -- (a bag has as many cells as slots, so there always is one)
    local function freeCell(bagIndex)
      for cell = 1, cellCount do if not placed[cell] and home[cell] == bagIndex then return cell end end
    end
    for position = #gridOrder, 1, -1 do
      local index = gridOrder[position]
      for slot = 0, ordered[index]:getCapacity() - 1 do
        local item = real[index][slot]
        if item and not taken[index .. ':' .. slot] then
          local cell
          if pendingDrop and g_clock.millis() - pendingDrop.time > 3000 then pendingDrop = nil end
          if pendingDrop and pendingDrop.id == item:getId() and not placed[pendingDrop.cell]
              and home[pendingDrop.cell] == index then
            cell = pendingDrop.cell
            pendingDrop = nil
          else
            cell = freeCell(index)
          end
          if cell then placed[cell] = { bag = index, slot = slot } end
        end
      end
    end
    local newLayout = {}
    for cell = 1, cellCount do
      local where = placed[cell]
      local index = home[cell]
      local container = ordered[index]
      local item = where and real[where.bag][where.slot] or nil
      local widget = g_ui.createWidget('BagCell', sections)
      local itemWidget = widget:getChildById('item')
      itemWidget:setItem(item)
      setRarityFrame(item, itemWidget)
      itemWidget.bagCell = cell
      itemWidget.homeBag = index
      if item then
        itemWidget.position = container:getSlotPosition(where.slot)
        newLayout[cell] = { bag = where.bag, id = item:getId() }
        if item:isContainer() and not USABLE_CONTAINERS[item:getId()] then
          -- a bag inside a bag stays closed (the server refuses too): opening it would take over this bag's place
          itemWidget.onMouseRelease = function(self, mousePos, button)
            if button == MouseRightButton and self:containsPoint(mousePos) then
              if modules.game_textmessage then
                modules.game_textmessage.displayFailureMessage(tr('A bag inside a bag cannot be opened. Put it into your bag rack or take it out.'))
              end
              return true
            end
            return UIItem.onMouseRelease(self, mousePos, button)
          end
        end
      else
        -- an empty cell: an item dropped here from outside goes into this cell's bag (first free slot)
        itemWidget.position = container:getSlotPosition(container:getItemsCount())
        itemWidget:setTooltip(string.format('%s  %d/%d', titleOf(container), container:getItemsCount(), container:getCapacity()))
      end
      itemWidget.onDrop = onCellDrop
      table.insert(cellsOfBag[index], widget)
      table.insert(allCells, widget)
    end
    saveLayout(newLayout, cellCount)
    placedCells = placed
    applySearch()
  end
  -- the right edge widens the window only when it is free (HUD view); a side panel sets the width itself
  local resizeBorder = bagsWindow:getChildById('rightResizeBorder')
  local parent = bagsWindow:getParent()
  local isFree = parent ~= nil and parent:getClassName() ~= 'UIMiniWindowContainer'
  resizeBorder:setEnabled(isFree)
  resizeBorder:setVisible(isFree)
  -- a free window drops the spare width right of the last column; a window in a side panel (fixed width) keeps it.
  -- The search box, money line and bag bar always end at the right edge, whether or not the slots or their scrollbar
  -- show, so folding the slots away never moves the rack (user, 2026-12-23).  (contentsPanel: see the top of refresh)
  local chrome = bagsWindow:getWidth() - contentsPanel:getWidth()   -- the window around its contents
  local spare = 0
  if rack and lastColumns > 0 and not collapsed then
    spare = contentsPanel:getWidth() - contentsPanel:getPaddingLeft() - contentsPanel:getPaddingRight() - lastColumns * CELL
      - (bagsWindow:recursiveGetChildById('slotScroll'):isExplicitlyVisible() and SCROLL_WIDTH or 0)
    -- (not while the HUD layout's links set its width: the slots go in the middle then)
    if isFree and spare > 0 and not bagsWindow.hudWidthLinked then
      bagsWindow:setWidth(bagsWindow:getWidth() - spare)
    end
  end

  -- never narrower than its whole bag bar (the HUD layout's links and fitting keep this room for it)
  local barNeeds = 0
  for _, slot in ipairs(bar:getChildren()) do barNeeds = barNeeds + slot:getWidth() + slot:getMarginLeft() + slot:getMarginRight() end
  -- a side panel is narrower than five bags and the rack: the bags get smaller there instead of being cut off
  local room = contentsPanel:getWidth() - contentsPanel:getPaddingLeft() - contentsPanel:getPaddingRight()
  local bagCount = bar:getChildCount() - 1
  if not isFree and bagCount > 0 and barNeeds > room then
    local size = math.max(20, 34 - math.ceil((barNeeds - room) / bagCount))
    for i = 1, bagCount do
      local slot = bar:getChildByIndex(i)
      slot:setSize({ width = size, height = size })
      -- (the bar stretches its slots to its height: the margins keep them square)
      local above = 3 + math.floor((34 - size) / 2)
      slot:setMarginTop(above)
      slot:setMarginBottom(bar:getHeight() - size - above)
    end
  end
  -- (from fixed sizes only: the widths of the window and its panels may not have caught up yet)
  bagsWindow.hudMinWidth = barNeeds + contentsPanel:getMarginLeft() + contentsPanel:getMarginRight()
    + contentsPanel:getPaddingLeft() + contentsPanel:getPaddingRight()
    + bagsWindow:getPaddingLeft() + bagsWindow:getPaddingRight()
  bagsWindow:recursiveGetChildById('rightResizeBorder'):setMinimum(bagsWindow.hudMinWidth)
  -- (a side panel sets the width itself: widening it for a moment there made the slots too wide for the last column)
  if isFree and bagsWindow:getWidth() < bagsWindow.hudMinWidth then bagsWindow:setWidth(bagsWindow.hudMinWidth) end

  -- a window wider than its columns (its minimum for the bag bar, a link, a side panel) shows the slots in
  -- the middle; the scrollbar's room, when it shows, is left out
  bagsChrome = chrome
  centerSlots(bagsWindow:getWidth())

  bagsWindow:setText(rack and string.format('%s  %d/%d', tr('Bags'), total - free, total) or tr('Bags'))
  if modules.game_inventory and modules.game_inventory.setBagSlots then
    modules.game_inventory.setBagSlots(rack and free or nil, total)
  end
  showBalance()

  -- fit the window to its bags: exactly the rows they need, no free space (the heights are set here, not
  -- by fit-children, which only applies a frame later)
  local contents = bagsWindow:getChildById('contentsPanel')
  local slotFrame = bagsWindow:recursiveGetChildById('slotFrame')
  slotFrame:setVisible(sections:isExplicitlyVisible())
  local gridHeight = sections:isExplicitlyVisible() and (slotFrame:getHeight() + slotFrame:getMarginTop()) or 0
  local height = gridHeight + gold:getHeight() + gold:getMarginTop()
    + bar:getHeight() + bar:getMarginTop()
    + contents:getPaddingTop() + contents:getPaddingBottom()
  if searchRow:isVisible() then height = height + searchRow:getHeight() end
  if emptyLabel:isVisible() then height = height + emptyLabel:getHeight() end
  contents:getLayout():update()
  -- a free window keeps its bottom edge, next to the bag bar: it grows and shrinks at the top (expanding, a new bag)
  local bottom = bagsWindow:getY() + bagsWindow:getHeight()
  local oldHeight = bagsWindow:getHeight()
  bagsWindow:setContentMinimumHeight(height)
  bagsWindow:setContentMaximumHeight(height)
  bagsWindow:setContentHeight(height)
  if isFree and not bagsWindow:isOn() and bagsWindow:getHeight() ~= oldHeight then   -- (on = minimized)
    bagsWindow:breakAnchors()
    bagsWindow:setY(math.max(parent:getY(), bottom - bagsWindow:getHeight()))
  end
  -- the window may still settle its width after this: look again once it has
  scheduleEvent(function()
    if not bagsWindow or not rack then return end
    -- count the scroll bar as the refresh did, or a scrolling window refreshes itself forever (flicker)
    local scrolls = bagsWindow:recursiveGetChildById('slotScroll'):isExplicitlyVisible()
    if columnsOf(bagsWindow:getChildById('contentsPanel'), scrolls and SCROLL_WIDTH or 0) ~= lastColumns then scheduleRefresh() end
  end, 100)
end

function toggleCollapsed()
  g_settings.set('rcBagsCollapsed', not g_settings.getBoolean('rcBagsCollapsed'))
  for _, cell in ipairs(allCells) do cell:setBorderColor('#00000000') end
  refresh()
end

-- a wider or narrower window fits a different number of columns
-- the slots in the middle of a window this wide (see refresh); returns the free width
function centerSlots(width)
  local sections = bagsWindow:recursiveGetChildById('sections')
  local contents = bagsWindow:getChildById('contentsPanel')
  local extra = 0
  if lastColumns > 0 and sections:isExplicitlyVisible() and bagsChrome then
    local scrolls = bagsWindow:recursiveGetChildById('slotScroll'):isExplicitlyVisible()
    local inner = width - bagsChrome - contents:getPaddingLeft() - contents:getPaddingRight()
      - (scrolls and SCROLL_WIDTH or 0)
    -- the slots get wider to fill the row (no strip of empty space at the sides); only the pixels left
    -- over by the division go to the margins
    local cellWidth = math.max(CELL, math.floor(inner / lastColumns))
    sections:getLayout():setCellSize({ width = cellWidth, height = CELL })
    extra = math.max(0, inner - lastColumns * cellWidth)
  else
    sections:getLayout():setCellSize({ width = CELL, height = CELL })
  end
  sections:setMarginLeft(math.floor(extra / 2))
  sections:setMarginRight(extra - math.floor(extra / 2))
  return extra
end

local function onContentsResize(widget)
  local scrolls = bagsWindow:recursiveGetChildById('slotScroll'):isExplicitlyVisible()
  if columnsOf(widget, scrolls and SCROLL_WIDTH or 0) ~= lastColumns then
    scheduleRefresh()
  else
    -- wider or narrower by less than a column (a link, the resize edge): keep the slots in the middle
    centerSlots(bagsWindow:getWidth())
  end
end

function scheduleRefresh()
  if refreshEvent then return end
  refreshEvent = scheduleEvent(function()
    syncBags()
    refresh()
  end, 50)
end

local function onContainerChange(container)
  if isClaimed(container) then scheduleRefresh() end
end

local openRack                -- defined below; onContainerClose opens the rack again

local function onContainerClose(container)
  if container == rack then
    rack = nil
    scheduleRefresh()
    -- the rack is never closed on purpose while worn: after login our open and the server's reopen can cross
    -- (opening an open container closes it), so open it again
    if wornRack() and not openRackEvent then openRackEvent = scheduleEvent(openRack, 500) end
  elseif bags[container:getId()] then
    bags[container:getId()] = nil
    scheduleRefresh()
  end
end

-- after login (or when a rack is put on): open the rack if the server did not open it again
openRack = function()
  openRackEvent = nil
  if not g_game.isOnline() then return end
  adoptOpenContainers()
  if rack then
    scheduleRefresh()
    return
  end
  local item = wornRack()
  if item then
    loadingUntil = g_clock.millis() + LOAD_TIME
    g_game.open(item)
  end
end

local function onInventoryChange(player, slot, item, oldItem)
  if slot ~= InventorySlotPurse then return end
  if item and item:getId() == RACK_CLIENT_ID then
    if not rack then loadingUntil = g_clock.millis() + LOAD_TIME end
    if not rack and not openRackEvent then openRackEvent = scheduleEvent(openRack, 300) end
  elseif rack then
    local old = rack
    rack = nil
    for id, container in pairs(bags) do g_game.close(container) end
    bags = {}
    g_game.close(old)
    scheduleRefresh()
  end
end

-- The Bags button pulses for a while on the first logins after the bag change, so it is found.
local INTRO_LOGINS, INTRO_TIME = 3, 30000
local introEvent = nil
local function stopIntro()
  if introEvent then removeEvent(introEvent) introEvent = nil end
  if bagsButton then bagsButton:setImageColor('#ffffff') end
end
local function startIntro()
  stopIntro()
  local logins = g_settings.getNumber('rcBagsIntroLogins')
  if logins >= INTRO_LOGINS then return end
  g_settings.set('rcBagsIntroLogins', logins + 1)
  local untilTime, lit = g_clock.millis() + INTRO_TIME, false
  introEvent = cycleEvent(function()
    if g_clock.millis() > untilTime or not bagsButton then return stopIntro() end
    lit = not lit
    bagsButton:setImageColor(lit and '#ffd060' or '#ffffff')
  end, 500)
end

local function onGameStart()
  rack, bags = nil, {}
  startIntro()
  loadingUntil = g_clock.millis() + LOAD_TIME
  if openRackEvent then removeEvent(openRackEvent) end
  openRackEvent = scheduleEvent(openRack, 1500)
  scheduleRefresh()
  -- the server sends the balance after login; ask too, for a reload of this module while online
  sendMoney({action = 'balance'})
end

local function onGameEnd()
  rack, bags = nil, {}
  stopIntro()
  balance = nil
  if dropBox then dropBox:destroy() dropBox = nil end
  if openRackEvent then removeEvent(openRackEvent) openRackEvent = nil end
  if bagsWindow then
    bagsWindow:recursiveGetChildById('bagBar'):destroyChildren()
    bagsWindow:recursiveGetChildById('sections'):destroyChildren()
    bagsWindow:getChildById('contentsPanel'):setVisible(false)   -- shown again once the bags are open
  end
end

-- the top edge: drag it up for more slot rows, down for fewer (whole rows; the bottom edge stays). The HUD layout
-- saves the rows with the window's place and gives them back through onHudSlotRows.
function setupSlotGrip()
  local grip = bagsWindow:getChildById('slotGrip')
  bagsWindow.onHudSlotRows = function(rows)
    bagsWindow.hudSlotRows = rows
    scheduleRefresh()
  end
  grip.onHoverChange = function(self, hovered)
    if hovered and not g_mouse.isPressed() then
      g_mouse.pushCursor('vertical')
      self.cursor = true
    elseif not hovered and self.cursor and not self:isPressed() then
      g_mouse.popCursor('vertical')
      self.cursor = false
    end
  end
  grip.onMousePress = function(self, mousePos, button)
    if button ~= MouseLeftButton then return false end
    local frame = bagsWindow:recursiveGetChildById('slotFrame')
    if not frame:isVisible() then return false end
    self.startY = mousePos.y
    self.startRows = math.floor(frame:getHeight() / CELL + 0.5)
    return true
  end
  grip.onMouseMove = function(self, mousePos)
    if not self.startY or not self:isPressed() then return false end
    local rows = math.max(1, self.startRows + math.floor((self.startY - mousePos.y) / CELL + 0.5))
    if rows ~= bagsWindow.hudSlotRows then
      bagsWindow.hudSlotRows = rows
      refresh()
    end
    return true
  end
  grip.onMouseRelease = function(self)
    self.startY = nil
    if self.cursor and not self:isHovered() then
      g_mouse.popCursor('vertical')
      self.cursor = false
    end
    if modules.game_hudlayout and modules.game_hudlayout.onWindowMoved then modules.game_hudlayout.onWindowMoved(bagsWindow) end
    return true
  end
end

function toggle()
  stopIntro()
  if bagsButton:isOn() then
    bagsWindow:close()
    bagsButton:setOn(false)
  else
    bagsWindow:open()
    bagsButton:setOn(true)
  end
end

function onMiniWindowClose()
  if bagsButton then bagsButton:setOn(false) end
end

function init()
  bagsButton = modules.client_topmenu.addRightGameToggleButton('bagsButton', tr('Bags'), 'bags', toggle, false, 4)
  bagsButton.tooltipKey = 'Windows|Toggle bags'
  bagsButton:setOn(true)
  bagsWindow = g_ui.loadUI('bags', modules.game_interface.getRightPanel())
  -- connect, not assign: an assigned onHoverChange replaces the one that shows the tooltip
  connect(bagsWindow:recursiveGetChildById('dropGold'), { onHoverChange = setGoldHovered })
  bagsWindow:setup()
  connect(bagsWindow:getChildById('contentsPanel'), { onGeometryChange = onContentsResize })
  -- moved (a link, a smaller screen): show more or fewer rows if the room above it changed
  connect(bagsWindow, { onGeometryChange = function()
    if lastRows and lastShown and slotRowsShown(lastRows) ~= lastShown then scheduleRefresh() end
  end })
  setupSlotGrip()
  local search = bagsWindow:recursiveGetChildById('search')
  g_keyboard.bindKeyPress('Enter', leaveSearch, search)
  g_keyboard.bindKeyPress('Escape', function() search:setText('') leaveSearch() end, search)
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_MONEY, onMoneyOpcode)

  Keybind.new("Windows", "Toggle bags", "Alt+B", "")
  Keybind.bind("Windows", "Toggle bags", {{ type = KEY_DOWN, callback = toggle }})

  connect(Container, { onSizeChange = onContainerChange, onUpdateItem = onContainerChange,
                       onAddItem = onContainerChange, onRemoveItem = onContainerChange,
                       onClose = onContainerClose })
  connect(LocalPlayer, { onInventoryChange = onInventoryChange })
  connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
  if g_game.isOnline() then onGameStart() end
end

function terminate()
  stopIntro()
  Keybind.delete("Windows", "Toggle bags")
  ProtocolGame.unregisterExtendedJSONOpcode(OPCODE_MONEY)
  if dropBox then dropBox:destroy() dropBox = nil end
  disconnect(Container, { onSizeChange = onContainerChange, onUpdateItem = onContainerChange,
                          onAddItem = onContainerChange, onRemoveItem = onContainerChange,
                          onClose = onContainerClose })
  disconnect(LocalPlayer, { onInventoryChange = onInventoryChange })
  disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
  if refreshEvent then removeEvent(refreshEvent) refreshEvent = nil end
  if openRackEvent then removeEvent(openRackEvent) openRackEvent = nil end
  rack, bags = nil, {}
  if bagsWindow then bagsWindow:destroy() bagsWindow = nil end
  -- hand the containers back to normal windows
  if g_game.isOnline() and modules.game_containers and modules.game_containers.reloadContainers then
    modules.game_containers.reloadContainers()
  end
  if bagsButton then bagsButton:destroy() bagsButton = nil end
  if modules.game_inventory and modules.game_inventory.setBagSlots then
    modules.game_inventory.setBagSlots(nil)
  end
end
