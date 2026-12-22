-- One "Bags" window for the bag rack (server docs/inventory-concept.md): the rack in its own slot (sent as
-- slot 11, the 10.98 "purse") holds 2 profession bags and 2 backpacks. The consumable bag sits in the backpack
-- slot and opens as its own container window, so it is not part of this window. This module opens the rack and its bags as ordinary containers, keeps them out of game_containers'
-- windows (see claim), and draws them as one big bag like WoW's combined backpack: a search box, one grid of all
-- slots aligned to the bottom, the money (kept in the bank, opcode 16) and the bag bar below. A free window
-- (HUD view) can be widened for more columns.
-- Every move is an ordinary item move, so the server checks all of it; a stock client simply shows the containers.

-- The rack reuses the pannier backpack's picture (client id 19159), so the client knows it by the worn item
-- and by the container name the server sends.
RACK_CLIENT_ID = 19159
RACK_NAME = 'bag rack'
RACK_SLOTS = 4               -- 2 profession bags, 2 backpacks

bagsWindow = nil
bagsButton = nil

local rack = nil            -- the rack's Container
local bags = {}             -- containerId -> Container, bags of the rack that are open for this window
local pendingOpens = {}     -- item id -> times (g_clock.millis) of bag opens asked for and not yet answered
local OPEN_GAP = 350        -- the server refuses item use more often than this
local OPEN_TIMEOUT = 1500   -- an open without an answer by then is asked again
local syncEvent = nil
local refreshEvent = nil
local openRackEvent = nil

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

  if container:getName():lower() == RACK_NAME and wornRack() then
    rack = container
    scheduleRefresh()
    return true
  end

  -- a bag of the rack: one we asked to open, or one the server opened again after login
  if previousContainer and bags[previousContainer:getId()] then
    bags[previousContainer:getId()] = nil
  end
  if pendingOpens[id] and #pendingOpens[id] > 0 then
    table.remove(pendingOpens[id], 1)
    bags[container:getId()] = container
    scheduleRefresh()
    return true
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

-- Open the rack's bags that are not open yet, and close bags that left the rack.
function syncBags()
  if not rack then return end
  adoptOpenContainers()
  local wanted, open = rackBagIds(), openBagIds()
  for id, container in pairs(bags) do
    local item = container:getContainerItem()
    local itemId = item and item:getId()
    if itemId and (open[itemId] or 0) > (wanted[itemId] or 0) then
      open[itemId] = open[itemId] - 1
      bags[id] = nil
      g_game.close(container)
    end
  end
  -- forget opens the server never answered
  local now = g_clock.millis()
  for id, times in pairs(pendingOpens) do
    for i = #times, 1, -1 do
      if now - times[i] > OPEN_TIMEOUT then table.remove(times, i) end
    end
  end
  -- open one missing bag now, the next one a moment later
  local asked = {}
  for _, item in ipairs(rack:getItems()) do
    local id = item:getId()
    if item:isContainer() then
      asked[id] = (asked[id] or 0) + 1
      local pending = pendingOpens[id] and #pendingOpens[id] or 0
      if asked[id] > (open[id] or 0) + pending then
        pendingOpens[id] = pendingOpens[id] or {}
        table.insert(pendingOpens[id], now)
        g_game.open(item)
        if not syncEvent then
          syncEvent = scheduleEvent(function() syncEvent = nil syncBags() end, OPEN_GAP)
        end
        return
      end
    end
  end
  -- opens still waiting for an answer: look again once they time out
  for _, times in pairs(pendingOpens) do
    if #times > 0 and not syncEvent then
      syncEvent = scheduleEvent(function() syncEvent = nil syncBags() refresh() end, OPEN_TIMEOUT)
      break
    end
  end
end

local function titleOf(container)
  local name = container:getName()
  return name:sub(1, 1):upper() .. name:sub(2)
end

-- bags in rack order (each rack item matched to one open bag of the same id)
local function orderedBags()
  local result, used = {}, {}
  if not rack then return result end
  for _, item in ipairs(rack:getItems()) do
    for cid, container in pairs(bags) do
      local bagItem = container:getContainerItem()
      if not used[cid] and bagItem and bagItem:getId() == item:getId() then
        used[cid] = true
        result[#result + 1] = container
        break
      end
    end
  end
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

local function applySearch()
  local query = searchText:lower()
  for _, cell in ipairs(allCells) do
    local item = cell:getChildById('item'):getItem()
    local match = query == '' or (item ~= nil and item:getTooltip():lower():find(query, 1, true) ~= nil)
    cell:getChildById('shade'):setVisible(not match)
  end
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
local function columnsOf(contents)
  local width = contents:getWidth() - contents:getPaddingLeft() - contents:getPaddingRight()
  return math.max(1, math.floor(width / CELL))
end

-- money ------------------------------------------------------------------------------------------------------

local function formatGold(amount)
  local text = tostring(math.floor(amount))
  local result = text:reverse():gsub('(%d%d%d)', '%1,'):reverse()
  return (result:gsub('^,', ''))
end

local function showBalance()
  if not bagsWindow then return end
  local gold = bagsWindow:recursiveGetChildById('gold')
  gold:getChildById('amount'):setText(balance and formatGold(balance) or '...')
  -- a small pile of coins looks like money; one coin is a dot
  local coin = gold:getChildById('coin')
  if coin:getItem() then coin:getItem():setCount(5) end
end

local DROP_ERRORS = {
  [400] = 'That is not an amount of gold you can drop.',
  [402] = 'You do not have that much gold.',
  [409] = 'You cannot drop gold here.',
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
  end
end

local function sendMoney(data)
  local protocol = g_game.getProtocolGame()
  if protocol then protocol:sendExtendedJSONOpcode(OPCODE_MONEY, data) end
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

function refresh()
  refreshEvent = nil
  if not bagsWindow then return end
  local bar = bagsWindow:recursiveGetChildById('bagBar')
  local sections = bagsWindow:recursiveGetChildById('sections')
  local emptyLabel = bagsWindow:recursiveGetChildById('emptyLabel')
  local gold = bagsWindow:recursiveGetChildById('gold')
  local search = bagsWindow:recursiveGetChildById('search')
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
  search:setVisible(rack ~= nil and not collapsed)
  sections:setVisible(rack ~= nil and not collapsed)

  -- bag bar, as WoW's: always at the bottom, the rack's 4 bags left of the rack itself (the big button at the
  -- right end); empty slots until the rack is open. Hovering a bag lights up its slots.
  local nextBag = 1
  for slot = 0, RACK_SLOTS - 1 do
    local widget = g_ui.createWidget('BagBarSlot', bar)
    local item = rack and slot < rack:getCapacity() and rack:getItem(slot) or nil
    widget:setItem(item)
    widget:setOn(item ~= nil)
    if not item then widget:setTooltip(tr('Empty bag slot: drag a profession bag or a backpack here')) end
    if rack then widget.position = rack:getSlotPosition(slot) end
    -- a right-click would "use" the bag, which closes its container: the bar's bags only drag (in or out)
    widget.onMouseRelease = function(self, mousePos, button)
      if button == MouseRightButton then return true end
      return UIItem.onMouseRelease(self, mousePos, button)
    end
    local container = ordered[nextBag]
    if item and container and container:getContainerItem() and container:getContainerItem():getId() == item:getId() then
      local index = nextBag
      nextBag = nextBag + 1
      widget:setTooltip(string.format('%s  %d/%d', titleOf(container), container:getItemsCount(), container:getCapacity()))
      -- connect, not assign: an assigned onHoverChange replaces the one that shows the tooltip
      connect(widget, { onHoverChange = function(self, hovered) highlightBag(index, hovered) end })
    end
  end
  local rackButton = g_ui.createWidget('BagBarRack', bar)
  rackButton:setItem(worn)
  rackButton:setVirtual(true)   -- the rack stays in its slot: it cannot be dragged anywhere (the server refuses too)
  rackButton:setTooltip(tr('Bag rack: holds 2 profession bags and 2 backpacks') .. '\n'
    .. (collapsed and tr('Click to show the bag slots') or tr('Click to hide the bag slots')))
  rackButton.onMouseRelease = function(self, mousePos, button)
    if button == MouseLeftButton and self:containsPoint(mousePos) then toggleCollapsed() end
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
    lastColumns = columns
    sections:getLayout():setNumColumns(columns)
    local rows = math.ceil(count / columns)
    sections:getLayout():setNumLines(rows)
    sections:setHeight(rows * CELL)
    local gap = (columns - count % columns) % columns
    for _ = 1, gap do g_ui.createWidget('BagGap', sections) end
    for index = #ordered, 1, -1 do
      local container = ordered[index]
      local used, capacity = container:getItemsCount(), container:getCapacity()
      free, total = free + capacity - used, total + capacity
      local tooltip = string.format('%s  %d/%d', titleOf(container), used, capacity)
      cellsOfBag[index] = {}
      for slot = 0, capacity - 1 do
        local cell = g_ui.createWidget('BagCell', sections)
        local widget = cell:getChildById('item')
        local item = container:getItem(slot)
        widget:setItem(item)
        setRarityFrame(item, widget)
        widget.position = container:getSlotPosition(slot)
        if not item then widget:setTooltip(tooltip) end
        table.insert(cellsOfBag[index], cell)
        table.insert(allCells, cell)
      end
    end
    applySearch()
  end
  -- the right edge widens the window only when it is free (HUD view); a side panel sets the width itself
  local resizeBorder = bagsWindow:getChildById('rightResizeBorder')
  local parent = bagsWindow:getParent()
  local isFree = parent ~= nil and parent:getClassName() ~= 'UIMiniWindowContainer'
  resizeBorder:setEnabled(isFree)
  resizeBorder:setVisible(isFree)
  -- everything lines up with the grid: a free window drops the spare width right of the last column, a window in a
  -- side panel (fixed width) keeps it, and the money line and bag bar end where the grid ends
  local contentsPanel = bagsWindow:getChildById('contentsPanel')
  local spare = 0
  if rack and lastColumns > 0 and not collapsed then
    spare = contentsPanel:getWidth() - contentsPanel:getPaddingLeft() - contentsPanel:getPaddingRight() - lastColumns * CELL
    if isFree and spare > 0 then
      bagsWindow:setWidth(bagsWindow:getWidth() - spare)
      spare = 0
    end
  end
  spare = math.max(0, spare)
  gold:setMarginRight(spare)
  bar:setMarginRight(spare)
  search:setMarginRight(spare)

  bagsWindow:setText(rack and string.format('%s  %d/%d', tr('Bags'), total - free, total) or tr('Bags'))
  if modules.game_inventory and modules.game_inventory.setBagSlots then
    modules.game_inventory.setBagSlots(rack and free or nil, total)
  end
  showBalance()

  -- fit the window to its bags: exactly the rows they need, no free space (the heights are set here, not
  -- by fit-children, which only applies a frame later)
  local contents = bagsWindow:getChildById('contentsPanel')
  local gridHeight = sections:isVisible() and (sections:getHeight() + sections:getMarginTop()) or 0
  local height = gridHeight + gold:getHeight() + gold:getMarginTop()
    + bar:getHeight() + bar:getMarginTop()
    + contents:getPaddingTop() + contents:getPaddingBottom()
  if search:isVisible() then height = height + search:getHeight() end
  if emptyLabel:isVisible() then height = height + emptyLabel:getHeight() end
  contents:getLayout():update()
  bagsWindow:setContentMinimumHeight(height)
  bagsWindow:setContentMaximumHeight(height)
  bagsWindow:setContentHeight(height)
  -- the window may still settle its width after this: look again once it has
  scheduleEvent(function()
    if bagsWindow and rack and columnsOf(bagsWindow:getChildById('contentsPanel')) ~= lastColumns then scheduleRefresh() end
  end, 100)
end

function toggleCollapsed()
  g_settings.set('rcBagsCollapsed', not g_settings.getBoolean('rcBagsCollapsed'))
  for _, cell in ipairs(allCells) do cell:setBorderColor('#00000000') end
  refresh()
end

-- a wider or narrower window fits a different number of columns
local function onContentsResize(widget)
  if columnsOf(widget) ~= lastColumns then scheduleRefresh() end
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
  if item then g_game.open(item) end
end

local function onInventoryChange(player, slot, item, oldItem)
  if slot ~= InventorySlotPurse then return end
  if item and item:getId() == RACK_CLIENT_ID then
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

local function onGameStart()
  rack, bags, pendingOpens = nil, {}, {}
  if openRackEvent then removeEvent(openRackEvent) end
  openRackEvent = scheduleEvent(openRack, 1500)
  scheduleRefresh()
  -- the server sends the balance after login; ask too, for a reload of this module while online
  sendMoney({action = 'balance'})
end

local function onGameEnd()
  rack, bags, pendingOpens = nil, {}, {}
  balance = nil
  if dropBox then dropBox:destroy() dropBox = nil end
  if openRackEvent then removeEvent(openRackEvent) openRackEvent = nil end
  if bagsWindow then
    bagsWindow:recursiveGetChildById('bagBar'):destroyChildren()
    bagsWindow:recursiveGetChildById('sections'):destroyChildren()
  end
end

function toggle()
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
  bagsButton = modules.client_topmenu.addRightGameToggleButton('bagsButton', tr('Bags') .. ' (Alt+B)', '/images/topbuttons/inventory', toggle, false, 4)
  bagsButton:setOn(true)
  bagsWindow = g_ui.loadUI('bags', modules.game_interface.getRightPanel())
  bagsWindow:setup()
  connect(bagsWindow:getChildById('contentsPanel'), { onGeometryChange = onContentsResize })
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
  Keybind.delete("Windows", "Toggle bags")
  ProtocolGame.unregisterExtendedJSONOpcode(OPCODE_MONEY)
  if dropBox then dropBox:destroy() dropBox = nil end
  disconnect(Container, { onSizeChange = onContainerChange, onUpdateItem = onContainerChange,
                          onAddItem = onContainerChange, onRemoveItem = onContainerChange,
                          onClose = onContainerClose })
  disconnect(LocalPlayer, { onInventoryChange = onInventoryChange })
  disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
  if refreshEvent then removeEvent(refreshEvent) refreshEvent = nil end
  if syncEvent then removeEvent(syncEvent) syncEvent = nil end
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
