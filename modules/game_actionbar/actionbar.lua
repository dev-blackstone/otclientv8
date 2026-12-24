local actionBars = {}
local BAR_COUNT = 10
local BUTTON_SIZE = 37
local createdForHud = nil -- the view the bars were built for (nil: not built)
local settings = {}
local settingsFile = ""
local cachedSettings = nil
local window = nil
local mouseGrabberWidget = nil

local TYPE = {
  BLANK = 0,
  TEXT = 1,
  SPELL = 2,
  ITEM = 3
}

local ACTION = {
  BLANK = 0,
  EQUIP = 1,
  USE = 2,
  USE_SELF = 3,
  USE_TARGET = 4,
  USE_CROSS = 5
}

-- What a slot stores for a spell (a copy: the shared SpellInfo entry is never changed).
local function makeSpellData(profile, spellName, param)
  local spell = modules.gamelib.SpellInfo[profile][spellName]
  local groups = {}
  for groupId in pairs(spell.group) do
    table.insert(groups, groupId)
  end
  local icon = type(spell.icon) == "number" and spell.icon or modules.gamelib.SpellIcons[spell.icon][1]
  return {
    words = spell.words,
    cd = spell.exhaustion / 1000,
    mana = spell.mana,
    source = SpelllistSettings[profile].iconFile,
    clip = Spells.getImageClip(icon, profile),
    name = spellName,
    param = spell.parameter and param or "",
    group = groups,
    id = spell.id
  }
end

-- The spell a text casts, as slot data: the words alone, or the words of a spell with a parameter
-- followed by it (exura sio "Name). nil: the text is no spell.
local function spellFromText(text)
  text = text:trim()
  local lower = text:lower()
  local found, foundProfile, foundName
  for _, profile in ipairs(modules.game_spelllist.SpelllistProfiles) do
    for spellName, spell in pairs(modules.gamelib.SpellInfo[profile]) do
      local words = spell.words:lower()
      local match = lower == words
      if not match and spell.parameter and lower:sub(1, #words) == words then
        match = lower:sub(#words + 1, #words + 1):find('[%s"\']') ~= nil
      end
      if match and (not found or #words > #found) then
        found, foundProfile, foundName = words, profile, spellName
      end
    end
  end
  if found then
    return makeSpellData(foundProfile, foundName, (text:sub(#found + 1):gsub('["\']', ''):trim()))
  end
end

function init()
  connect(g_game, {
    onGameStart = online,
    onGameEnd = offline,
    onSpellGroupCooldown = onSpellGroupCooldown,
    onSpellCooldown = onSpellCooldown
  })

  Keybind.new("Misc.", "Quick hotkey mode", "Alt+K", "")
  Keybind.bind("Misc.", "Quick hotkey mode", {{ type = KEY_DOWN, callback = toggleQuickHotkeys }})

  if g_game.isOnline() then
    online()
  end
end

-- taken from game_hotkeys: takes the mouse while an action is held (dragging between slots)
local function createMouseGrabber()
  if mouseGrabberWidget then return end
  mouseGrabberWidget = g_ui.createWidget('UIWidget')
  mouseGrabberWidget:setVisible(false)
  mouseGrabberWidget:setFocusable(false)
  mouseGrabberWidget.onMouseRelease = onDropActionButton
  mouseGrabberWidget.onMouseMove = moveHeldGhost
end

function terminate()
  disconnect(g_game, {
    onGameStart = online,
    onGameEnd = offline,
    onSpellGroupCooldown = onSpellGroupCooldown,
    onSpellCooldown = onSpellCooldown
  })
  Keybind.delete("Misc.", "Quick hotkey mode")
  -- a reloaded module must not leave its bars and hotkeys behind
  if createdForHud ~= nil then
    offline()
  elseif mouseGrabberWidget then
    mouseGrabberWidget:destroy()
    mouseGrabberWidget = nil
  end
end

-- HUD view (desktop): every bar is a free HUD part (game_hudlayout) and can be horizontal
-- or vertical. Classic view: 1-3 bottom, 4-6 left, 7-10 right.
local function isHudView()
  return not g_app.isMobile() and not g_settings.getBoolean("classicView")
end

local function isVertical(n)
  if isHudView() and modules.game_hudlayout then
    return modules.game_hudlayout.getBarVertical(n)
  end
  return n > 3
end

-- where a bar goes the first time it is shown in the HUD view (see game_hudlayout)
local function defaultBarRect(n, vertical)
  return modules.game_hudlayout.defaultBarRect(n, vertical)
end

local function registerHudBar(bar)
  if not isHudView() or not modules.game_hudlayout then return end
  local n = bar.n
  modules.game_hudlayout.registerElement({
    id = bar:getId(), name = tr('Action bar %d', n), widget = bar, bar = n, hideOption = "actionbar"..n,
    w = not bar.vertical, h = bar.vertical, minW = 120, minH = 120,
    defaultRect = function() return defaultBarRect(n, bar.vertical) end,
    actions = {
      { text = tr('Flip'), tooltip = tr('Horizontal / vertical'), onClick = function() flipBar(n) end },
      { text = tr('Hide'), tooltip = tr('Hide this action bar'), onClick = function() modules.game_hudlayout.setPartShown(bar:getId(), false) end },
    }
  })
end

-- tell the HUD layout about the bars again (when game_hudlayout was (re)loaded)
function registerHudBars()
  if createdForHud == nil then return end
  for n = 1, BAR_COUNT do
    if actionBars[n] then registerHudBar(actionBars[n]) end
  end
end

local function createBar(n)
  local vertical = isVertical(n)
  local layout = vertical and 'sideactionbar' or 'actionbar'
  local parent, index
  if isHudView() then
    parent = modules.game_interface.getRootPanel()
  elseif n <= 3 then
    parent, index = modules.game_interface.getBottomActionPanel(), n
  elseif n <= 6 then
    parent, index = modules.game_interface.getLeftActionPanel(), n - 3
  else
    parent, index = modules.game_interface.getRightActionPanel(), n - 6
  end

  local bar = g_ui.loadUI(layout, parent)
  bar:setId("actionbar."..n)
  bar.n = n
  bar.vertical = vertical
  if index then
    parent:moveChildToIndex(bar, index)
  else
    local rect = defaultBarRect(n, vertical)
    bar:setRect(rect)
  end
  actionBars[n] = bar
  bar.onGeometryChange = function() addEvent(function() if actionBars[n] == bar then fitClassicBar(bar) end end) end
  registerHudBar(bar)
  return bar
end

function createActionBars()
  createdForHud = isHudView()
  for n = 1, BAR_COUNT do
    createBar(n)
  end
end

local function unbindBar(actionbar)
  if not actionbar.tabBar then return end
  local gameRootPanel = modules.game_interface.getRootPanel()
  for i, actionButton in ipairs(actionbar.tabBar:getChildren()) do
    local callback = actionButton.callback
    local hotkey = actionButton.hotkey and actionButton.hotkey:len() > 0 and actionButton.hotkey or false
    if callback and hotkey then
      g_keyboard.unbindKeyPress(hotkey, callback, gameRootPanel)
    end
  end
end

local function destroyBar(n)
  local bar = actionBars[n]
  if not bar then return end
  unbindBar(bar)
  if modules.game_hudlayout then modules.game_hudlayout.unregisterElement(bar:getId()) end
  bar:destroy()
  actionBars[n] = nil
end

-- the view changed (classic <-> HUD): build the bars again in their new places
function rebuild()
  if createdForHud == nil or createdForHud == isHudView() then return end
  reload()
end

-- build all bars again (the view or the HUD profile changed)
function reload()
  if createdForHud == nil then return end
  save()
  destroyAssignWindows()
  for n = 1, BAR_COUNT do destroyBar(n) end
  createActionBars()
  show()
end

-- HUD view: turn a bar between horizontal and vertical, keeping its corner in place
function flipBar(n)
  local bar = actionBars[n]
  if not bar or not isHudView() then return end
  local rect = bar:getRect()
  modules.game_hudlayout.beginChange()
  save()
  destroyAssignWindows()
  modules.game_hudlayout.setBarVertical(n, not bar.vertical)
  destroyBar(n)
  bar = createBar(n)
  bar:setOn(g_settings.getBoolean("actionbar"..n, false))
  setupActionBar(n)
  if modules.game_interface.applyHudGlass then
    modules.game_interface.applyHudGlass()
  end
  if modules.game_hudlayout then
    modules.game_hudlayout.setPlace(bar:getId(), { x = rect.x, y = rect.y,
      width = bar.vertical and bar:getWidth() or rect.height, height = bar.vertical and rect.width or bar:getHeight() })
  end
end

-- HUD view: show the next hidden bar
function addBar()
  for n = 1, BAR_COUNT do
    if not g_settings.getBoolean("actionbar"..n, false) then
      modules.client_options.setOption("actionbar"..n, true)
      return true
    end
  end
  return false
end

function offline()
  -- save settings to json
  save()

  -- destroy windows
  destroyAssignWindows()
  stopQuickHotkeys()
  dropHeld()
  if mouseGrabberWidget then
    mouseGrabberWidget:destroy()
    mouseGrabberWidget = nil
  end

  -- remove binds and destroy the bars
  for n = 1, BAR_COUNT do
    destroyBar(n)
  end
  createdForHud = nil
end

function online()
  settingsFile = modules.client_profiles.getSettingsFilePath("actionbar_v2.json")
  -- load settings
  load()
  createMouseGrabber()

  -- create actionbars
  createActionBars()

  -- show & setup actionbars
  show()

  destroyAssignWindows()
end

function show()
  for i = 1, BAR_COUNT do
    local actionbar = actionBars[i]
    if actionbar then
      local enabled = g_settings.getBoolean("actionbar"..i, false)
      actionbar:setOn(enabled)
      setupActionBar(i)
    end
  end
  if modules.game_interface.applyHudGlass then
    modules.game_interface.applyHudGlass()
  end
  if modules.game_hudlayout and modules.game_hudlayout.isEditing() then
    modules.game_hudlayout.refreshFrames()
  end
end

function refresh()
  -- first save
  save()

  -- recheck file
  settingsFile = modules.client_profiles.getSettingsFilePath("actionbar_v2.json")

  -- load settings
  load()

  -- setup actionbars
  show()

  destroyAssignWindows()
end

function translateHotkeyDesc(text)
  -- formatting similar to cip Tibia 12
  if not text then 
    return ""
  end

  local values = {
    {"Shift", "S"},
    {"Ctrl", "C"},
    {"+", ""},
    {"PageUp", "PgUp"},
    {"PageDown", "PgDown"},
    {"Enter", "Return"},
    {"Insert", "Ins"},
    {"Delete", "Del"},
    {"Escape", "Esc"}
  }

  for i, v in pairs(values) do
    text = text:gsub(v[1], v[2])
  end

  if text:len() > 6 then
    text = text:sub(text:len()-3,text:len())
    text = "..."..text
  end

  return text
end

function destroyAssignWindows()
  local windows = {
    'assignItemWindow',
    'assignSpellWindow',
    'assignTextWindow',
    'assignHotkeyWindow'
  }

  local rootWidget = g_ui.getRootWidget()
  for i, id in ipairs(windows) do
    local widget = rootWidget[id]

    if widget then
      widget:destroy()
    end
  end
end

function changeLockState(widget)
  local actionbar = widget:getParent():getParent()

  widget:setOn(not widget:isOn())
  widget.image:setOn(widget:isOn())
  actionbar.locked = not widget:isOn()

  settings[actionbar:getId()] = not widget:isOn() or nil
end

function moveActionButtons(widget)
  local dir = widget:getId()
  local actionBar = widget:getParent():getParent()
  local scroll = actionBar.actionScroll
  local buttons = {actionBar.prevPanel.prev, actionBar.prevPanel.first, actionBar.nextPanel.next, actionBar.nextPanel.last}

  if dir == "next" then
    scroll:increment(37)
  elseif dir == "last" then
    scroll:setValue(scroll:getMaximum())
  elseif dir == "prev" then
    scroll:decrement(37)
  else
    scroll:setValue(scroll:getMinimum())
  end

  local prevEnabled = scroll:getValue() > 0
  local nextEnabled = scroll:getValue() < scroll:getMaximum()
  
  buttons[1]:setOn(prevEnabled)
  buttons[2]:setOn(prevEnabled)
  buttons[3]:setOn(nextEnabled)
  buttons[4]:setOn(nextEnabled)
  buttons[1].image:setOn(prevEnabled)
  buttons[2].image:setOn(prevEnabled)
  buttons[3].image:setOn(nextEnabled)
  buttons[4].image:setOn(nextEnabled)
end

-- Moving actions between slots, as in WoW. Dragging a slot picks its action up (it follows the mouse).
-- Dropping it on a slot that holds an action picks that one up in turn, to be put somewhere else with
-- the next click; Shift while dropping swaps the two instead. A right-click, or a click away from the
-- bars, puts what is held back where it came from (or into the first free slot of that bar).
-- Hotkeys stay with their slot.
local held = nil   -- { action =, from = slot, till =, start =, ghost = widget }
local grabbing = false

local function slotOf(widget)
  while widget do
    if widget.hotkeyLabel and widget:getId():find('^%d+%.%d+$') then
      return widget
    end
    widget = widget:getParent()
  end
end

local function slotAt(mousePosition)
  local rootPanel = modules.game_interface.getRootPanel()
  return slotOf(rootPanel:recursiveGetChildByPos(mousePosition, false))
end

local function isLocked(slot)
  local bar = slot:getParent() and slot:getParent():getParent()
  return bar and bar.locked
end

-- a slot's action without its hotkey, or nil when it is empty
local function slotAction(slot)
  local data = settings[slot:getId()]
  if not data or not data.type or data.type == TYPE.BLANK then return nil end
  local copy = {}
  for k, v in pairs(data) do
    if k ~= 'hotkey' then copy[k] = v end
  end
  return copy
end

local function unbindSlot(slot)
  if slot.callback and slot.hotkey and slot.hotkey:len() > 0 then
    g_keyboard.unbindKeyPress(slot.hotkey, slot.callback, modules.game_interface.getRootPanel())
  end
end

-- puts an action (nil: none) into a slot; the slot keeps its hotkey
local function setSlotAction(slot, action, till, start)
  unbindSlot(slot)
  local hotkey = settings[slot:getId()] and settings[slot:getId()].hotkey
  local data = {}
  for k, v in pairs(action or {}) do data[k] = v end
  if hotkey and hotkey:len() > 0 then data.hotkey = hotkey end
  settings[slot:getId()] = next(data) and data or nil
  slot.cooldownTill, slot.cooldownStart = till or 0, start or 0
  setupButton(slot)
  updateCooldown(slot)
end

-- the held action under the mouse: its icon, item or text
local function createGhost(action)
  local ghost
  if action.type == TYPE.ITEM and action.itemId then
    ghost = g_ui.createWidget('UIItem', rootWidget)
    ghost:setVirtual(true)
    ghost:setItemId(action.itemId)
  else
    ghost = g_ui.createWidget('UIWidget', rootWidget)
    if action.spellData and action.spellData.source then
      ghost:setImageSource(action.spellData.source)
      ghost:setImageClip(action.spellData.clip)
    else
      ghost:setBackgroundColor('#000000aa')
      ghost:setColor('#ffffff')
      ghost:setTextAlign(AlignCenter)
      ghost:setText(tostring(action.sayText or ''):sub(1, 5))
    end
  end
  ghost:setSize({ width = 32, height = 32 })
  ghost:setPhantom(true)
  ghost:setFocusable(false)
  ghost:setOpacity(0.85)
  return ghost
end

function moveHeldGhost(self, mousePosition)
  if held and held.ghost then
    held.ghost:setPosition({ x = mousePosition.x - 16, y = mousePosition.y - 16 })
    held.ghost:raise()
  end
end

local function pickUp(from, action, till, start)
  held = { action = action, from = from, till = till, start = start, ghost = createGhost(action) }
  moveHeldGhost(nil, g_window.getMousePosition())
  if not grabbing then
    grabbing = true
    mouseGrabberWidget:grabMouse()
    g_mouse.pushCursor('target')
  end
end

local function endHold()
  if held and held.ghost then held.ghost:destroy() end
  held = nil
  if grabbing then
    grabbing = false
    g_mouse.popCursor('target')
    if mouseGrabberWidget then mouseGrabberWidget:ungrabMouse() end
  end
end

-- back into its slot, or the first free slot of that bar (a full bar of 50: it is dropped)
local function placeBack(from, action, till, start)
  if not from or from:isDestroyed() then return end
  if not slotAction(from) then
    return setSlotAction(from, action, till, start)
  end
  for _, slot in ipairs(from:getParent():getChildren()) do
    if not slotAction(slot) then
      return setSlotAction(slot, action, till, start)
    end
  end
  modules.game_textmessage.displayFailureMessage(tr('No free slot left on that action bar.'))
end

function dropHeld()
  if not held then return end
  local h = held
  endHold()
  placeBack(h.from, h.action, h.till, h.start)
end

function onDropActionButton(self, mousePosition, mouseButton)
  if not held then
    endHold()
    return true
  end
  local target = mouseButton == MouseLeftButton and slotAt(mousePosition)
  if not target or isLocked(target) then
    dropHeld()
    return true
  end
  local h = held
  local replaced = slotAction(target)
  local rTill, rStart = target.cooldownTill, target.cooldownStart
  setSlotAction(target, h.action, h.till, h.start)
  if h.ghost then h.ghost:destroy() end
  held = nil
  if replaced and g_keyboard.isShiftPressed() then
    endHold()
    placeBack(h.from, replaced, rTill, rStart)   -- swapped
  elseif replaced then
    pickUp(target, replaced, rTill, rStart)       -- the replaced action is held now
  else
    endHold()
  end
  return true
end

-- Quick hotkey mode (Alt+K, or a slot's menu): point at a slot and press a key to bind it, as in WoW.
-- A key moves from the slot that had it; keys the game already uses are refused. Right-click clears
-- a slot's key, Esc or Done ends the mode.
local quickBind = nil

local function quickBindInfo(text, color)
  if quickBind then
    quickBind.info:setText(text)
    quickBind.info:setColor(color or '#c8c8c8')
  end
end

local function eachSlot(callback)
  for _, bar in pairs(actionBars) do
    if bar and bar.tabBar and bar:isVisible() then
      for _, slot in ipairs(bar.tabBar:getChildren()) do
        callback(slot)
      end
    end
  end
end

local function setSlotHotkey(slot, combo)
  eachSlot(function(other)
    if other ~= slot and combo ~= '' and other.hotkey == combo then
      unbindSlot(other)
      settings[other:getId()] = settings[other:getId()] or {}
      settings[other:getId()].hotkey = nil
      if not next(settings[other:getId()]) then settings[other:getId()] = nil end
      setupButton(other)
    end
  end)
  unbindSlot(slot)
  settings[slot:getId()] = settings[slot:getId()] or {}
  settings[slot:getId()].hotkey = combo ~= '' and combo or nil
  if not next(settings[slot:getId()]) then settings[slot:getId()] = nil end
  setupButton(slot)
  if quickBind then slot.item:setBorderColor('#f0c850') end
end

local function onQuickHotkey(self, keyCode, keyboardModifiers)
  if keyCode == KeyEscape and keyboardModifiers == KeyboardNoModifier then
    stopQuickHotkeys()
    return true
  end
  if keyCode == KeyCtrl or keyCode == KeyShift or keyCode == KeyAlt or keyCode == KeyMeta then
    return true
  end
  local slot = slotAt(g_window.getMousePosition())
  if not slot then
    quickBindInfo(tr('Point at an action slot, then press the key.'), '#f0c850')
    return true
  end
  if isLocked(slot) then
    quickBindInfo(tr('That action bar is locked.'), '#ff8080')
    return true
  end
  local combo = determineKeyComboDesc(keyCode, keyboardModifiers)
  if Keybind.isKeyComboUsed(combo) then
    quickBindInfo(tr('%s is already a game key (Options > Hotkeys).', combo), '#ff8080')
    return true
  end
  setSlotHotkey(slot, combo)
  quickBindInfo(tr('%s bound to slot %s.', combo, slot:getId()), '#80e080')
  return true
end

function startQuickHotkeys()
  if quickBind or not g_game.isOnline() then return end
  destroyAssignWindows()
  quickBind = g_ui.createWidget('QuickHotkeyBanner', rootWidget)
  quickBind.done.onClick = stopQuickHotkeys
  quickBind.onKeyDown = onQuickHotkey
  quickBind:grabKeyboard()
  quickBindInfo(tr('Point at a slot and press a key. Right-click a slot to clear its key.'))
  eachSlot(function(slot) slot.item:setBorderColor('#f0c85060') end)
end

function stopQuickHotkeys()
  if not quickBind then return end
  quickBind:ungrabKeyboard()
  quickBind:destroy()
  quickBind = nil
  eachSlot(function(slot) slot.item:setBorderColor('#00000000') end)
  save()
end

function toggleQuickHotkeys()
  if quickBind then stopQuickHotkeys() else startQuickHotkeys() end
end

function isQuickHotkeys()
  return quickBind ~= nil
end

-- Classic view: whole buttons only. What is left over goes evenly to both ends of the bar.
local CLASSIC_STEP = 37
function fitClassicBar(bar)
  if isHudView() or g_app.isMobile() or not bar:isOn() then return end
  local length
  if bar.vertical then
    length = bar.nextPanel:getY() - bar.prevPanel:getY() - bar.prevPanel:getHeight() - 6
  else
    length = bar.nextPanel:getX() - bar.prevPanel:getX() - bar.prevPanel:getWidth() - 8
  end
  if length < CLASSIC_STEP then return end
  local rest = length % CLASSIC_STEP
  local before = math.floor(rest / 2)
  if bar.vertical then
    bar.tabBar:setMarginTop(2 + before)
    bar.tabBar:setMarginBottom(4 + rest - before)
  else
    bar.tabBar:setMarginLeft(4 + before)
    bar.tabBar:setMarginRight(4 + rest - before)
  end
end

function setupActionBar(n)
  local actionbar = actionBars[n]
  local visible = actionbar:isVisible()
  locked = settings[actionbar:getId()]
  actionbar.tabBar.onMouseWheel = nil -- disable scroll wheel

  actionbar.locked = locked
  actionbar.nextPanel.lock:setOn(not locked)
  actionbar.nextPanel.lock.image:setOn(not locked)

  if not visible then
    return actionbar.tabBar:destroyChildren() -- will hopefully lower stress
  else
    actionbar.tabBar:destroyChildren()
    -- HUD view: the button size of the bar (HUD layout editor), classic view: 36
    local size = isHudView() and modules.game_hudlayout and modules.game_hudlayout.getBarSize(n) or 36
    -- after the $on style (40 high / 37 wide) is applied
    addEvent(function()
      if actionBars[n] ~= actionbar or not actionbar:isOn() then return end
      if actionbar.vertical then actionbar:setWidth(size + 1) else actionbar:setHeight(size + 4) end
      fitClassicBar(actionbar)
      if size ~= 36 and modules.game_hudlayout then modules.game_hudlayout.scheduleApply() end
    end)
    for i=1,50 do
      local layout = actionbar.vertical and 'SideActionButton' or 'ActionButton'
      local widget = g_ui.createWidget(layout, actionbar.tabBar)
      widget:setId(actionbar.n.."."..i)
      if actionbar.vertical then widget:setHeight(size) else widget:setWidth(size) end

      setupButton(widget)
    end
  end
end

-- A spell slot saved without its spell (by an old version) becomes the text it says, or loses its action.
local function repairSlot(id)
  local config = settings[id]
  if type(config) ~= 'table' or config.type ~= TYPE.SPELL then return end
  local spell = config.spellData
  if type(spell) == 'table' and spell.words and spell.name and spell.cd and spell.mana and spell.source and spell.clip then return end
  local text = type(config.sayText) == 'string' and config.sayText or ''
  config.spellData = spellFromText(text)
  if config.spellData then
    config.sayText, config.autoSay = nil, nil
  elseif text:trim():len() > 0 then
    config.type = TYPE.TEXT
  else
    settings[id] = config.hotkey and config.hotkey:len() > 0 and { hotkey = config.hotkey } or nil
  end
end

function setupButton(widget)
  local id = widget:getId()
  repairSlot(id)
  local config = settings[id]
  local actionbar = widget:getParent():getParent()

  -- disable count
  widget.item:setShowCount(false)

  -- remove callback to avoid recurrency
  widget.item.onItemChange = nil

  -- clear settings
  widget.type = TYPE.BLANK
  widget.text:setText("")
  widget.parameterText:setText("")
  if widget.item:getItemId() ~= 0 then
    widget.item:setItemId(0)
  end
  widget.item:setOn(false)
  widget.autoSay = nil
  widget.action = ACTION.BLANK
  widget.spellData = nil
  widget.item:setItemVisible(true)
  widget.text:setImageSource('')
  widget.hotkey = config and config.hotkey or ""
  widget.callback = nil
  widget.lastExecution = 0

  -- add new settings
  if config and config.type then
    widget.item:setOn(true)
    widget.type = config.type
    widget.text:setText(config.sayText or "")
    if widget.item:getItemId() ~= (config.itemId and config.itemId > 100 and config.itemId or 0) then
      widget.item:setItem(Item.create(config.itemId, 50))
    end
    widget.sayText = config.sayText
    widget.autoSay = config.autoSay
    widget.action = config.action
    widget.spellData = config.spellData
    if config.type ~= 0 and config.type ~= 3 then
      widget.item:setItemVisible(false)
    end
  end

  -- callback
  setupAction(widget)

  --hotkey
  widget.hotkeyLabel:setText(translateHotkeyDesc(widget.hotkey))
  
  if widget.spellData then
    --image
    widget.text:setImageSource(widget.spellData.source)
    widget.text:setImageClip(widget.spellData.clip)

    --param
    local param = widget.spellData.param
    if param and param:len() > 6 then
      param = param:sub(1,5) .. "..."
    end
    widget.parameterText:setText(param or "")
  else
    widget.text:setImageSource('')
  end

  widget.item.onDragEnter = function(self)
    if g_ui.isMouseGrabbed() or actionbar.locked or held or quickBind or not mouseGrabberWidget then return end
    local action = slotAction(widget)
    if not action then return end
    local till, start = widget.cooldownTill, widget.cooldownStart
    setSlotAction(widget, nil)
    pickUp(widget, action, till, start)
  end

  -- popupmenu & execute action
  widget.onMouseRelease = function(widget, mousePos, mouseButton)
    if quickBind then
      if mouseButton == MouseRightButton and not isLocked(widget) then
        setSlotHotkey(widget, '')
        quickBindInfo(tr('Key cleared on slot %s.', widget:getId()), '#80e080')
      end
      return true
    end
    if mouseButton == MouseRightButton then 

      local menu = g_ui.createWidget('PopupMenu')
      menu:setGameMenu(true)
      menu:addOption(widget.type == TYPE.SPELL and tr('Edit Spell') or tr('Assign Spell'), function() assignSpell(widget) end)
      menu:addOption(widget.item:getItemId() > 100 and tr('Edit Object') or tr('Assign Object'), function() assignItem(widget) end)
      menu:addOption(widget.type == TYPE.TEXT and tr('Edit Text') or tr('Assign Text'), function() assignText(widget) end)
      menu:addOption(widget.hotkey:len() > 0 and tr('Edit Hotkey') or tr('Assign Hotkey'), function() assignHotkey(widget) end)
      local quickKey = Keybind.getKeybindKeys("Misc.", "Quick hotkey mode").primary
      menu:addOption(tr('Quick hotkey mode') .. ((quickKey and quickKey ~= '') and (' (' .. quickKey .. ')') or ''), startQuickHotkeys)

      if widget.type > 0 then
        menu:addSeparator()
        menu:addOption(tr('Clear Action'), function() resetSlot(widget) end)
      end
      menu:display(mousePos)
    elseif mouseButton == MouseLeftButton and widget.callback then 
      widget.callback()
    end
  end

  widget.item.onItemChange = function(widget)
    widget:setOn(true)
    assignItem(widget:getParent())
  end

  -- tooltip
  local itemAction
  if widget.type == TYPE.ITEM then
    if widget.action == ACTION.EQUIP then
      itemAction = "Equip/Unequip this object"
    elseif widget.action == ACTION.USE then
      itemAction = "Use this object"
    elseif widget.action == ACTION.USE_SELF then
      itemAction = "Use this object on Yourself"
    elseif widget.action == ACTION.USE_TARGET then
      itemAction = "Use this object on Attack Target"
    elseif widget.action == ACTION.USE_CROSS then
      itemAction = "Use this object with Crosshair"
    end
  end

  local actionDesc
  local spellData = widget.spellData
  if widget.type == TYPE.BLANK then
    actionDesc = "None"
  elseif widget.type == TYPE.TEXT then
    actionDesc = 'Say: "'..widget.text:getText()..'"\n'
    actionDesc = actionDesc.. "Auto sent:  " .. (widget.autoSay and "Yes" or "No")
  elseif widget.type == TYPE.SPELL then
    local paramText 
    if spellData.param and spellData.param:len() > 0 then
      paramText = ' "'.. spellData.param ..'"' 
    else 
      paramText = ""
    end
    actionDesc = "Cast " .. spellData.name .."\n"
    actionDesc = actionDesc.. "Formula:  ".. spellData.words .. paramText.."\n"
    actionDesc = actionDesc.. "Cooldown:  "..spellData.cd.."s\n"
    actionDesc = actionDesc.. "Mana:  "..spellData.mana
  elseif widget.type == TYPE.ITEM then
    actionDesc = itemAction
  end

  local hotkeyDesc = widget.hotkey and widget.hotkey:len() > 0 and widget.hotkey or "None"
  local tooltip = "Action Button "..id
  tooltip = tooltip.."\n\n\tAction:  ".. actionDesc
  tooltip = tooltip.."\nHotkeys:  ".. hotkeyDesc
  if widget.type ~= TYPE.BLANK then
    tooltip = tooltip.."\n\nDrag to move (picks up what it replaces), Shift+drag to swap."
  end

  widget.item:setTooltip(tooltip)
end

function resetSlot(widget)
  local hotkey = settings[widget:getId()] and settings[widget:getId()].hotkey or nil
  if hotkey and hotkey:len() > 0 and widget.callback then
    local gameRootPanel = modules.game_interface.getRootPanel()
    g_keyboard.unbindKeyPress(widget.hotkey, widget.callback, gameRootPanel)
  end
  
  if hotkey then
    settings[widget:getId()] = {hotkey=hotkey}
  else
    settings[widget:getId()] = nil
  end

  setupButton(widget)
end

function assignItem(widget)
  destroyAssignWindows()
  local radio = UIRadioGroup.create()
  local item = widget.item:getItem()
  local id = widget.item:getItemId()

  -- check if item wasn't cleared
  if id == 0 and widget.item:isOn() then
    return resetSlot(widget) 
  end

  -- create window
  window = g_ui.loadUI('object', g_ui.getRootWidget())
  window:show()
  window:raise()
  window:focus()

  -- basics
  window:setText("Assign Object to Action Button "..widget:getId())
  window:setId("assignItemWindow")

  -- select item
  window.select.onClick = function()
    modules.game_itemselector.show(widget.item)
  end

  -- checks
  window.item:setShowCount(false)
  window.item.onItemChange = function(widget)
    local item = window.item:getItem()

    if item then
      for i, child in ipairs(window.checks:getChildren()) do
        -- add to radio grouo
        radio:addWidget(child)

        -- enabled
        if item:getId() < 100 then
          child:setEnabled(false)
        elseif i < 4 then
          local check = item:isMultiUse()
          child:setEnabled(check)
          if check then
            radio:selectWidget(child)
          end
        elseif g_game.getClientVersion() >= 910 then
          if i == 4 then
  --           local check = item:getClothSlot() > 0
            local check = true -- unfortunately two handed weapons returns cloth 0, so we have to disable this check
            child:setEnabled(check)
            if check then
              radio:selectWidget(child)
            end
          else
            child:setEnabled(true)
            radio:selectWidget(child)
          end
        else
          child:setVisible(false)
        end
      end
    end

    -- validation
    window.buttonOk:setEnabled(item and item:getId() > 100)
    window.buttonApply:setEnabled(item and item:getId() > 100)
  end

  window.item:setItemId(id)

  -- select current action, if exists
  local actionType = widget.action or 0
  if actionType > ACTION.BLANK then
    local id
    if actionType == ACTION.USE_SELF then
      id = "useSelf"
    elseif actionType == ACTION.USE_TARGET then
      id = "useTarget"
    elseif actionType == ACTION.USE_CROSS then
      id = "useCross"
    elseif actionType == ACTION.EQUIP then
      id = "equip"
    elseif actionType == ACTION.USE then
      id = "use"
    end

    for i, child in ipairs(radio.widgets) do
      local childId = child:getId()
      if childId == id then
        radio:selectWidget(child)
        break
      end
    end
  end

  -- functions
  local okFunc = function(destroy)
    local hotkey = settings[widget:getId()] and settings[widget:getId()].hotkey
    if hotkey and hotkey:len() > 0 and widget.callback then
      local gameRootPanel = modules.game_interface.getRootPanel()
      g_keyboard.unbindKeyPress(widget.hotkey, widget.callback, gameRootPanel)
    end

    settings[widget:getId()] = {hotkey=hotkey}
    settings[widget:getId()].itemId = window.item:getItemId()
    settings[widget:getId()].type = TYPE.ITEM

    local selected = radio:getSelectedWidget():getId()
    if selected == "useSelf" then
      settings[widget:getId()].action = ACTION.USE_SELF
    elseif selected == "useTarget" then
      settings[widget:getId()].action = ACTION.USE_TARGET
    elseif selected == "useCross" then
      settings[widget:getId()].action = ACTION.USE_CROSS
    elseif selected == "equip" then
      settings[widget:getId()].action = ACTION.EQUIP
    else
      settings[widget:getId()].action = ACTION.USE
    end

    if destroy then
      window:destroy()
      radio:destroy()
    end
    setupButton(widget)
  end

  local cancelFunc = function()
    setupButton(widget)
    window:destroy()
    radio:destroy()
  end

  -- callbacks
  window.buttonOk.onClick = function() okFunc(true) end
  window.onEnter = function() okFunc(true) end
  window.buttonApply.onClick = function() okFunc(false) end
  window.buttonClose.onClick = cancelFunc
  window.onEscape = cancelFunc

  local actionbar = widget:getParent():getParent()
  if actionbar.locked then
    cancelFunc()
  end
end

function assignText(widget)
  destroyAssignWindows()
  if isLocked(widget) then return end

  window = g_ui.loadUI('text', g_ui.getRootWidget())
  window:show()
  window:raise()
  window:focus()

  window.text.onTextChange = function(self, text)
    local filled = text:trim():len() > 0
    window.buttonOk:setEnabled(filled)
    window.buttonApply:setEnabled(filled)
  end

  -- start with what the slot does now
  local text = ""
  if widget.type == TYPE.TEXT then
    text = widget.sayText or ""
    window.checkPanel.tick:setChecked(widget.autoSay)
  elseif widget.type == TYPE.SPELL then
    local param = widget.spellData.param
    text = widget.spellData.words .. (param and param:len() > 0 and (' "' .. param .. '"') or "")
  end
  window.text:setText(text)
  window.text:setCursorPos(-1)
  window.text:onTextChange(text)
  window.text:focus()

  local okFunc = function(destroy)
    local text = window.text:getText():trim()
    if text:len() == 0 then return end
    local autoSay = window.checkPanel.tick:isChecked()
    -- spell words that are sent at once become a spell slot (icon, cooldown); everything else is said
    local spellData = autoSay and spellFromText(text)
    if destroy then
      window:destroy()
    end
    if spellData then
      setSlotAction(widget, { type = TYPE.SPELL, spellData = spellData })
    else
      setSlotAction(widget, { type = TYPE.TEXT, sayText = text, autoSay = autoSay })
    end
  end
  local cancelFunc = function()
    window:destroy()
  end

  window.buttonOk.onClick = function() okFunc(true) end
  window.buttonApply.onClick = function() okFunc(false) end
  window.buttonClose.onClick = cancelFunc
  window.onEscape = cancelFunc
  window.onEnter = function() okFunc(true) end
end

function assignSpell(widget)
  destroyAssignWindows()
  if isLocked(widget) then return end
  local radio = UIRadioGroup.create()
  local current = widget.type == TYPE.SPELL and widget.spellData or nil

  window = g_ui.loadUI('spell', g_ui.getRootWidget())
  window:show()
  window:raise()
  window:focus()
  window:setText(tr("Assign Spell to Action Button %s", widget:getId()))

  local spells = {}
  for _, profile in ipairs(modules.game_spelllist.SpelllistProfiles) do
    for spellName, spell in pairs(modules.gamelib.SpellInfo[profile]) do
      table.insert(spells, { profile = profile, name = spellName, spell = spell })
    end
  end
  table.sort(spells, function(a, b) return a.name < b.name end)

  for _, entry in ipairs(spells) do
    local row = g_ui.createWidget('SpellPreview', window.spellList)
    radio:addWidget(row)
    row.entry = entry
    row.spellData = makeSpellData(entry.profile, entry.name)
    row:setText(entry.name .. "\n" .. entry.spell.words)
    row.image:setImageSource(row.spellData.source)
    row.image:setImageClip(row.spellData.clip)
    if current and current.words == entry.spell.words then
      radio.current = row
    end
  end

  radio.onSelectionChange = function(group, selected)
    window.buttonOk:setEnabled(selected ~= nil)
    window.buttonApply:setEnabled(selected ~= nil)
    window.preview:setText(selected and selected:getText() or "")
    window.preview.image:setVisible(selected ~= nil)
    local param = selected and selected.entry.spell.parameter and true or false
    window.paramLabel:setOn(param)
    window.paramText:setEnabled(param)
    if not param then
      window.paramText:setText("")
    end
    if selected then
      window.preview.image:setImageSource(selected.spellData.source)
      window.preview.image:setImageClip(selected.spellData.clip)
    end
  end

  -- Ticked: spells the character knows. Unticked: every spell of its class. Gamemasters see all.
  local function filter()
    local learnedOnly = window.checkPanel.tick:isChecked()
    local search = window.searchText:getText():lower():trim()
    local first
    for _, row in ipairs(window.spellList:getChildren()) do
      local spell = row.entry.spell
      local visible
      if search:len() > 0 then
        visible = spell.words:lower():find(search, 1, true) or row.entry.name:lower():find(search, 1, true)
      else
        visible = true
      end
      visible = visible and (modules.z_game_spellbook.isMySpell(spell, learnedOnly) or row == radio.current and search:len() == 0)
      row:setVisible(visible and true or false)
      first = first or visible and row
    end
    local selected = radio:getSelectedWidget()
    if not selected or not selected:isVisible() then
      selected = first
      radio:selectWidget(first or nil)
    end
    if not selected then
      radio:onSelectionChange(nil)
    end
    addEvent(function()
      if window and not window:isDestroyed() and selected and not selected:isDestroyed() then
        window.spellList:ensureChildVisible(selected)
      end
    end)
  end
  window.filter = filter

  window.searchText.onTextChange = filter
  window.checkPanel.tick.onCheckChange = filter
  if radio.current then
    radio:selectWidget(radio.current)
    window.paramText:setText(current.param or "")
  end
  filter()
  modules.z_game_spellbook.request()  -- the answer filters again (onKnownSpells)

  local okFunc = function(destroy)
    local selected = radio:getSelectedWidget()
    if not selected then return end
    local entry = selected.entry
    local spellData = makeSpellData(entry.profile, entry.name, (window.paramText:getText():gsub('"', ''):trim()))
    if destroy then
      window:destroy()
    end
    setSlotAction(widget, { type = TYPE.SPELL, spellData = spellData })
  end
  local cancelFunc = function()
    window:destroy()
  end

  window.buttonOk.onClick = function() okFunc(true) end
  window.buttonApply.onClick = function() okFunc(false) end
  window.buttonClose.onClick = cancelFunc
  window.onEscape = cancelFunc
  window.onEnter = function() okFunc(true) end
end

-- The spell book got the list of known spells from the server.
function onKnownSpells()
  if window and not window:isDestroyed() and window.filter then
    window.filter()
  end
end

function assignHotkey(widget)
  destroyAssignWindows()
  if isLocked(widget) then return end

  -- create window
  window = g_ui.loadUI('hotkey', g_ui.getRootWidget())
  window:show()
  window:raise()
  window:focus()

  local bar = widget:getParent():getParent()
  local barN = bar.n
  local barDesc
  if isHudView() then
    barDesc = "Bar "..barN
  elseif barN < 4 then
    barDesc = "Bottom"
  elseif barN < 7 then
    barDesc = "Left"
  else
    barDesc = "Right"
  end

  -- things
  barDesc = barDesc.." Action Bar: Action Button "..widget:getId()
  window:setText('Edit Hotkey for "'..barDesc)
  window.desc:setText(window.desc:getText()..barDesc..'"')
  window.display:setText(widget.hotkey or "")
  
  -- hotkey
  window:grabKeyboard()
  window.onKeyDown = function(window, keyCode, keyboardModifiers)
    local keyCombo = determineKeyComboDesc(keyCode, keyboardModifiers)
    window.display:setText(keyCombo)
    return true
  end

  local setKey = function(hotkey)
    window:destroy()
    setSlotHotkey(widget, hotkey)
  end

  window.buttonOk.onClick = function() setKey(window.display:getText()) end
  window.buttonClear.onClick = function() setKey('') end
  window.buttonClose.onClick = function() window:destroy() end
end

function isAssigning()
  return window ~= nil and not window:isDestroyed()
end

function checkLastExecution(widget)
  widget.lastExecution = widget.lastExecution or 0
  return widget.lastExecution + g_settings.getNumber("actionbarWidgetDelay") < g_clock.millis()
end

function shouldBlockHotkeys()
  if Keybind.areActionsBlocked() then return true end
  return modules.client_options.getOption('actionbarLock') and modules.game_console.isChatEnabled()
end

function setupAction(widget)
  if widget.type == TYPE.BLANK then 
    return
  end
  if widget.type == TYPE.TEXT then
    widget.callback = function()
      if shouldBlockHotkeys() then return end
      if not checkLastExecution(widget) then return end
      widget.lastExecution = g_clock.millis()

      if modules.game_interface.isChatVisible() then
        if widget.autoSay then
          modules.game_console.sendMessage(widget.sayText)
        else
          modules.game_console.setTextEditText(widget.sayText)
        end
      elseif widget.autoSay then
        g_game.talk(widget.sayText)
      end
    end
  elseif widget.type == TYPE.SPELL then
    widget.callback = function()
      if shouldBlockHotkeys() then return end
      if not checkLastExecution(widget) then return end
      widget.lastExecution = g_clock.millis()

      if g_app.isMobile() then -- turn to direction of targer
        local target = g_game.getAttackingCreature()
        if target then
          local pos = g_game.getLocalPlayer():getPosition()
          local tpos = target:getPosition()
          if pos and tpos then
            local offx = tpos.x - pos.x
            local offy = tpos.y - pos.y
            if offy < 0 and offx <= 0 and math.abs(offx) < math.abs(offy) then
              g_game.turn(Directions.North)
            elseif offy > 0 and offx >= 0 and math.abs(offx) < math.abs(offy) then
              g_game.turn(Directions.South)
            elseif offx < 0 and offy <= 0 and math.abs(offx) > math.abs(offy) then
              g_game.turn(Directions.West)
            elseif offx > 0 and offy >= 0 and math.abs(offx) > math.abs(offy) then
              g_game.turn(Directions.East)
            end
          end
        end
      end
      local paramText 
      if widget.spellData.param and widget.spellData.param:len() > 0 then
        paramText = ' "'.. widget.spellData.param ..'"' 
      else 
        paramText = ""
      end
      g_game.talk(widget.spellData.words..paramText)
    end
  elseif widget.type == TYPE.ITEM then
    widget.callback = function()
      if shouldBlockHotkeys() then return end
      if not checkLastExecution(widget) then return end
      widget.lastExecution = g_clock.millis()

      if widget.action == ACTION.BLANK then
        return
      elseif widget.action == ACTION.EQUIP then
        if g_game.getClientVersion() >= 910 then
          local item = Item.create(widget.item:getItemId())
          return g_game.equipItem(item)
        end
      elseif widget.action == ACTION.USE then
        if g_game.getClientVersion() < 780 then
          local item = g_game.findPlayerItem(widget.item:getItemId(), widget.item:getItemSubType() or -1)
          if item then
            g_game.use(item)
          end
        else
          g_game.useInventoryItem(widget.item:getItemId())
        end
      elseif widget.action == ACTION.USE_SELF then
        if g_game.getClientVersion() < 780 then
          local item = g_game.findPlayerItem(widget.item:getItemId(), widget.item:getItemSubType() or -1)
          if item then
            g_game.useWith(item, g_game.getLocalPlayer())
          end
        else
          g_game.useInventoryItemWith(widget.item:getItemId(), g_game.getLocalPlayer(), widget.item:getItemSubType() or -1)
        end
      elseif widget.action == ACTION.USE_TARGET then
        local attackingCreature = g_game.getAttackingCreature()
        if not attackingCreature then
          local item = Item.create(widget.item:getItemId())
          if g_game.getClientVersion() < 780 then
            local tmpItem = g_game.findPlayerItem(widget.item:getItemId(), widget.item:getItemSubType() or -1)
            if not tmpItem then return end
            item = tmpItem
          end
          modules.game_interface.startUseWith(item, widget.item:getItemSubType() or - 1)
          return
        end
        if not attackingCreature:getTile() then return end
        if g_game.getClientVersion() < 780 then
          local item = g_game.findPlayerItem(widget.item:getItemId(), widget.item:getItemSubType() or -1)
          if item then
            g_game.useWith(item, attackingCreature, widget.item:getItemSubType() or -1)
          end
        else
          g_game.useInventoryItemWith(widget.item:getItemId(), attackingCreature, widget.item:getItemSubType() or -1)
        end
      elseif widget.action == ACTION.USE_CROSS then
        local item = Item.create(widget.item:getItemId())
        if g_game.getClientVersion() < 780 then
          local tmpItem = g_game.findPlayerItem(widget.item:getItemId(), widget.item:getItemSubType() or -1)
          if not tmpItem then return true end
          item = tmpItem
        end
        modules.game_interface.startUseWith(item, widget.item:getItemSubType() or - 1)
      end
    end
  end

  if widget.hotkey and widget.hotkey:len() > 0 and widget.callback then
    local gameRootPanel = modules.game_interface.getRootPanel()
    g_keyboard.bindKeyPress(widget.hotkey, widget.callback, gameRootPanel)
  end
end

function onSpellCooldown(iconId, duration)
  for index, actionbar in ipairs(actionBars) do
    for i, child in ipairs(actionbar.tabBar:getChildren()) do
      if child.type == 2 and child.spellData.id == iconId then
        startCooldown(child, duration)
      end
    end
  end
end

function onSpellGroupCooldown(groupId, duration)
  for index, actionbar in ipairs(actionBars) do
    for i, child in ipairs(actionbar.tabBar:getChildren()) do
      if child.type == 2 and child.spellData.group then
        for i, group in ipairs(child.spellData.group) do
          if groupId == group then
            startCooldown(child, duration)
          end
        end
      end
    end
  end
end

function startCooldown(action, duration)
  if type(action.cooldownTill) == 'number' and action.cooldownTill > g_clock.millis() + duration then
    return -- already has cooldown with greater duration
  end
  action.cooldownStart = g_clock.millis()
  action.cooldownTill = g_clock.millis() + duration
  updateCooldown(action)
end

function updateCooldown(action)
  if not action or not action.cooldownTill then return end
  local timeleft = action.cooldownTill - g_clock.millis()
  if timeleft <= 50 then
    action.cooldown:setPercent(100)
    action.cooldownEvent = nil
    action.cooldown:setText("")
    return
  end
  local duration = action.cooldownTill - action.cooldownStart
  local formattedText
  if timeleft > 60000 then
    formattedText = math.floor(timeleft / 60000) .. "m"
  else
    formattedText = timeleft/1000
    formattedText = math.floor(formattedText * 10) / 10
    formattedText = math.floor(formattedText) .. "." .. math.floor(formattedText * 10) % 10
  end

  local retry
  if timeleft > 60000 then
    retry = math.min(math.floor(timeleft * 0.1), 60 * 1000) -- max 1min
    retry = math.max(retry, 100) -- min 100
  elseif timeleft > 1000 then
    retry = 100
  else
    retry = 30
  end
  action.cooldown:setText(formattedText) 
  action.cooldown:setPercent(100 - math.floor(100 * timeleft / duration))
  action.cooldownEvent = scheduleEvent(function() updateCooldown(action) end, retry)
end

function save()
  local status, result = pcall(function() return json.encode(settings, 2) end)
  if not status then
      return g_logger.error(
                 "Error while saving top bar settings. Data won't be saved. Details: " ..
                     result)
  end

  if result:len() > 100 * 1024 * 1024 then
      return g_logger.error(
                 "Something went wrong, file is above 100MB, won't be saved")
  end

  g_resources.writeFileContents(settingsFile, result)
end

function load()
  if g_resources.fileExists(settingsFile) then
      local status, result = pcall(function()
          return json.decode(g_resources.readFileContents(settingsFile))
      end)
      if not status then
          return g_logger.error(
                     "Error while reading top bar settings file. To fix this problem you can delete storage.json. Details: " ..
                         result)
      end
      settings = result
  else
      settings = {}
  end
end