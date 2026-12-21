-- Free HUD layout (HUD view, desktop only).
-- Every HUD part is placed on its own and can be moved anywhere; parts where it makes sense
-- can also be resized. Positions snap to a grid and to the edges of the window and of the
-- other parts and to the middle of the window, and are saved relative to the nearest window
-- edge (or to the middle), so they stay docked when the window size changes. Free mini-windows
-- save their own position. Everything is saved in the character's client profile.

GRID = 8               -- grid size of the profile (Grid menu of the editor)
local MAGNET = 6
local snapping = true  -- snap to the grid and to edges (Grid menu; Shift turns it off while dragging)

-- id: widget id under gameRootPanel; w/h: may be resized in that direction
local ELEMENTS = {
  { id = 'gameTopBar',           name = 'Status bar',   w = true, hideOption = 'topBar' },
  { id = 'gameBottomActionPanel', name = 'Action bars', w = true },
  { id = 'gameBottomPanel',      name = 'Chat',         w = true, h = true, minW = 240, minH = 80 },
  { id = 'gameRightPanels',      name = 'Right panels', h = true, minH = 120 },
  { id = 'gameLeftPanels',       name = 'Left panels',  h = true, minH = 120 },
  { id = 'gameRightActionPanel', name = 'Right action bars', h = true, minH = 60 },
  { id = 'gameLeftActionPanel',  name = 'Left action bars',  h = true, minH = 60 },
  { id = 'topHealthBar', name = 'Health bar', w = true, minW = 80, hideOption = 'topHealtManaBar',
    get = function() return modules.game_healthinfo and modules.game_healthinfo.topHealthBar end,
    restore = function() modules.game_healthinfo.restoreTopBars() end },
  { id = 'topManaBar', name = 'Mana bar', w = true, minW = 80, hideOption = 'topHealtManaBar',
    get = function() return modules.game_healthinfo and modules.game_healthinfo.topManaBar end,
    restore = function() modules.game_healthinfo.restoreTopBars() end },
  { id = 'fpsBox', name = 'FPS and ping',
    get = function() return modules.game_stats and modules.game_stats.ui end,
    setShown = function(shown) if shown then modules.game_stats.show() else modules.game_stats.hide() end end,
    restore = function() modules.game_stats.restorePlace() end },
}

-- anchors of the classic view (gameinterface.otui, desktop), restored when leaving the HUD view
local CLASSIC_ANCHORS = {
  gameLeftPanels = { { AnchorTop, 'parent', AnchorTop }, { AnchorBottom, 'parent', AnchorBottom }, { AnchorLeft, 'parent', AnchorLeft } },
  gameLeftActionPanel = { { AnchorTop, 'gameTopBar', AnchorBottom }, { AnchorLeft, 'gameLeftPanels', AnchorRight }, { AnchorBottom, 'bottomSplitter', AnchorTop }, marginTop = 3 },
  gameRightPanels = { { AnchorRight, 'parent', AnchorRight }, { AnchorTop, 'parent', AnchorTop }, { AnchorBottom, 'parent', AnchorBottom } },
  gameRightActionPanel = { { AnchorTop, 'gameTopBar', AnchorBottom }, { AnchorRight, 'gameRightPanels', AnchorLeft }, { AnchorBottom, 'bottomSplitter', AnchorTop }, marginTop = 3 },
  gameBottomActionPanel = { { AnchorLeft, 'bottomSplitter', AnchorLeft }, { AnchorRight, 'bottomSplitter', AnchorRight }, { AnchorTop, 'bottomSplitter', AnchorTop }, marginTop = 3 },
  gameBottomPanel = { { AnchorLeft, 'gameBottomActionPanel', AnchorLeft }, { AnchorRight, 'gameBottomActionPanel', AnchorRight }, { AnchorTop, 'gameBottomActionPanel', AnchorBottom }, { AnchorBottom, 'parent', AnchorBottom } },
  gameTopBar = { { AnchorTop, 'parent', AnchorTop }, { AnchorLeft, 'gameBottomActionPanel', AnchorLeft }, { AnchorRight, 'gameBottomActionPanel', AnchorRight } },
}

local active = false     -- the free layout is applied
local editLayer = nil
local frames = {}
local extraElements = {} -- registered by other modules: { id, name, widget, w, h, minW, minH }
local applyEvent = nil
local defaults = {}      -- docked default places of the parts not moved yet (not saved)

local function root() return modules.game_interface.getRootPanel() end

local function isHudView()
  return g_game.isOnline() and not g_app.isMobile() and not g_settings.getBoolean("classicView")
end

-- Everything of the HUD is saved in the client profile of the character (Options > profile;
-- client_profiles remembers which profile each character uses): /settings/profile_<n>/hud.json
--   layout      = { [part id] = place }
--   bars        = { ["<bar number>"] = { on = bool, vertical = bool } }
--   options     = HUD client options (opacity, lock, status bar, health and mana bars)
--   pinned      = { [part id] = true }  parts that cannot be moved or resized
--   hidden      = { [part id] = true }  parts hidden by the HUD (e.g. the FPS box)
--   windows     = { [mini-window id] = place }  free mini-windows (HUD view)
--   grid        = { size, snap, show }  editor grid
--   chatWindows = { [channel] = { width } } (game_console)
local BAR_COUNT = 10
local profile = nil          -- hud.json of the current profile, loaded on demand
local applyingProfile = false
local startEvent = nil

local function profilePath()
  return modules.client_profiles.getSettingsFilePath('hud.json')
end

local function loadProfile()
  profile = {}
  local path = profilePath()
  if g_resources.fileExists(path) then
    local ok, data = pcall(function() return json.decode(g_resources.readFileContents(path)) end)
    if ok and type(data) == 'table' then
      profile = data
    else
      g_logger.error('HUD layout: cannot read ' .. path)
    end
  end
end

function saveProfile()
  if not profile then return end
  local ok, data = pcall(function() return json.encode(profile, 2) end)
  if ok then
    g_resources.writeFileContents(profilePath(), data)
  else
    g_logger.error('HUD layout: cannot save the profile: ' .. tostring(data))
  end
end

function getProfileData(key)
  if not profile then loadProfile() end
  return profile[key]
end

function setProfileData(key, value)
  if not profile then loadProfile() end
  profile[key] = value
  saveProfile()
end

local function loadSaved()
  local layout = getProfileData('layout')
  return type(layout) == 'table' and layout or {}
end

local function storeSaved(layout)
  setProfileData('layout', layout)
end

-- action bars ---------------------------------------------------------------
-- a new profile starts with bars 1-3 stacked in the middle and 4-5 upright on the right

local DEFAULT_BARS_ON = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true }

local function barData(n)
  local bars = getProfileData('bars')
  local b = type(bars) == 'table' and bars[tostring(n)]
  return type(b) == 'table' and b or nil
end

local function setBarData(n, key, value)
  local bars = getProfileData('bars')
  if type(bars) ~= 'table' then bars = {} end
  local b = type(bars[tostring(n)]) == 'table' and bars[tostring(n)] or {}
  b[key] = value
  bars[tostring(n)] = b
  setProfileData('bars', bars)
end

-- button size of a bar in the HUD view: 28, 36 (normal) or 44 pixels
BAR_SIZES = { 28, 36, 44 }

function getBarSize(n)
  local b = barData(n)
  local size = b and tonumber(b.size)
  for _, s in ipairs(BAR_SIZES) do
    if s == size then return s end
  end
  return 36
end

-- HUD view: bars 4-7 stand upright unless the player flipped them
function getBarVertical(n)
  local b = barData(n)
  if b and b.vertical ~= nil then return b.vertical == true end
  return n >= 4 and n <= 7
end

function setBarVertical(n, vertical)
  setBarData(n, 'vertical', vertical == true)
end

-- client options kept in the profile, with the values of a new profile
local PROFILE_OPTIONS = { hudOpacity = 80, hudLocked = false, topBar = true, topHealtManaBar = true }

-- the shown bars and other HUD options are client options; the profile overrides them
local function applyProfileOptions()
  local options = modules.client_options
  local hasBars = type(getProfileData('bars')) == 'table'
  applyingProfile = true
  for n = 1, BAR_COUNT do
    local b = barData(n)
    local on = nil
    if b and b.on ~= nil then
      on = b.on == true
    elseif not hasBars and isHudView() then
      on = DEFAULT_BARS_ON[n] == true
    end
    if on ~= nil and options.getOption('actionbar' .. n) ~= on then
      options.setOption('actionbar' .. n, on)
    end
  end
  local saved = getProfileData('options')
  if type(saved) ~= 'table' then saved = nil end
  for key, default in pairs(PROFILE_OPTIONS) do
    local value = saved and saved[key]
    if value == nil and not saved then value = default end -- a new profile starts with the defaults
    if value ~= nil and options.getOption(key) ~= value then
      options.setOption(key, value)
    end
  end
  applyingProfile = false
  local current = {}
  for key in pairs(PROFILE_OPTIONS) do current[key] = options.getOption(key) end
  profile.options = current
  -- keep the current state, so the profile has it from now on
  local bars = type(getProfileData('bars')) == 'table' and getProfileData('bars') or {}
  for n = 1, BAR_COUNT do
    local b = type(bars[tostring(n)]) == 'table' and bars[tostring(n)] or {}
    b.on = options.getOption('actionbar' .. n) == true
    bars[tostring(n)] = b
  end
  setProfileData('bars', bars)
end

-- client_options tells about changed options
function onOptionChange(key, value)
  if applyingProfile or not g_game.isOnline() then return end
  local n = tonumber(key:match('^actionbar(%d+)$'))
  if n then
    setBarData(n, 'on', value == true)
  elseif PROFILE_OPTIONS[key] ~= nil then
    local saved = getProfileData('options')
    if type(saved) ~= 'table' then saved = {} end
    saved[key] = value
    setProfileData('options', saved)
  end
end

-- default places ------------------------------------------------------------
-- WoW-like: three action bars stacked in the bottom middle with wide health and mana bars
-- above them, two upright bars on the right of the map, the chat in the bottom left corner,
-- level and experience at the top middle, the FPS box in the top left corner

local BAR_BUTTON = 37
local BAR_LENGTH = 12 * BAR_BUTTON + 60
local BAR_THICK = 40
local MARGIN = 8
local RIGHT_SLOTS = { [4] = 1, [5] = 2, [8] = 3, [9] = 4, [10] = 5 }
local LEFT_SLOTS = { [6] = 1, [7] = 2, [1] = 3, [2] = 4, [3] = 5 }

-- side panels count only when something is in them (an empty one shows the map)
local function shownPanel(w)
  if not (w and w:isVisible() and w:getWidth() > 0 and w:getHeight() > 0) then return false end
  for _, column in ipairs(w:getChildren()) do
    if column:isVisible() and column:getChildCount() > 0 then return true end
  end
  return false
end

local function defaultGeometry()
  local panel = root()
  local r = panel:getRect()
  local g = { r = r, bottom = r.y + r.height, cx = r.x + math.floor(r.width / 2) }
  local right = panel:getChildById('gameRightPanels')
  g.mapRight = (shownPanel(right) and right:getWidth() < r.width / 2) and (r.x + r.width - right:getWidth()) or (r.x + r.width)
  local left = panel:getChildById('gameLeftPanels')
  g.mapLeft = (shownPanel(left) and left:getWidth() < r.width / 2) and (r.x + left:getWidth()) or r.x
  g.barsX = g.cx - math.floor(BAR_LENGTH / 2)
  g.rowY = function(row) return g.bottom - MARGIN - row * BAR_THICK - (row - 1) * 2 end
  g.resourceY = g.rowY(3) - 4 - 16
  g.chatH = 168
  g.chatW = math.floor(math.max(240, math.min(400, g.barsX - MARGIN - g.mapLeft - MARGIN)) / GRID) * GRID
  return g
end

function defaultBarRect(n, vertical)
  local g = defaultGeometry()
  if not vertical then
    -- bars above the third one leave room for the health and mana bars
    local y = g.rowY(n)
    if n > 3 then y = y - 24 end
    return { x = g.barsX, y = y, width = BAR_LENGTH, height = BAR_THICK }
  end
  local x, bottom
  local top = g.r.y + 56
  if RIGHT_SLOTS[n] then
    local slot = RIGHT_SLOTS[n]
    x = g.mapRight - MARGIN - slot * BAR_BUTTON - (slot - 1) * 2
    bottom = g.bottom - MARGIN
  else
    local slot = LEFT_SLOTS[n] or 1
    x = g.mapLeft + MARGIN + (slot - 1) * (BAR_BUTTON + 2)
    bottom = g.bottom - MARGIN - g.chatH - MARGIN
  end
  -- small windows: keep clear of the middle bars
  if x < g.barsX + BAR_LENGTH and x + BAR_BUTTON > g.barsX then
    bottom = math.min(bottom, g.resourceY - MARGIN)
  end
  local length = math.max(120, math.min(BAR_LENGTH, bottom - top))
  local y = top + math.floor((bottom - top - length) / 2)
  return { x = x, y = y, width = BAR_BUTTON, height = length }
end

-- default place of a built-in part (nil: where the classic anchors put it)
function defaultPartRect(id, widget)
  local g = defaultGeometry()
  local r = g.r
  local w, h = widget:getWidth(), widget:getHeight()
  if id == 'gameTopBar' then
    return { x = g.cx - 280, y = r.y + 4, width = 560, height = h }
  elseif id == 'gameBottomPanel' then
    return { x = g.mapLeft + MARGIN, y = g.bottom - MARGIN - g.chatH, width = g.chatW, height = g.chatH }
  elseif id == 'gameRightPanels' then
    return { x = r.x + r.width - w, y = r.y, width = w, height = r.height }
  elseif id == 'gameLeftPanels' then
    return { x = r.x, y = r.y, width = w, height = r.height }
  elseif id == 'topHealthBar' then
    return { x = g.barsX, y = g.resourceY, width = math.floor(BAR_LENGTH / 2) - 2, height = h }
  elseif id == 'topManaBar' then
    return { x = g.cx + 2, y = g.resourceY, width = math.floor(BAR_LENGTH / 2) - 2, height = h }
  elseif id == 'fpsBox' then
    return { x = g.mapLeft + MARGIN, y = r.y + MARGIN, width = w, height = h }
  end
  return nil
end

local function getWidget(element)
  if element.widget then return element.widget end
  if element.get then return element.get() end
  return root():getChildById(element.id)
end

local function allElements()
  local list = {}
  for _, e in ipairs(ELEMENTS) do table.insert(list, e) end
  for _, e in ipairs(extraElements) do table.insert(list, e) end
  return list
end

-- a part is shown and laid out when it is visible and has a size
local function isUsable(widget)
  return widget and widget:isVisible() and widget:getWidth() > 0 and widget:getHeight() > 0
end

-- saved form: distance from the nearer window edge per axis, plus the size
local function toSaved(rect)
  local r = root():getRect()
  local s = { w = rect.width, h = rect.height }
  -- parts spanning the whole window height or width keep doing so
  if rect.y - r.y <= 1 and rect.height >= r.height - 1 then s.fh = true end
  if rect.x - r.x <= 1 and rect.width >= r.width - 1 then s.fw = true end
  -- parts in the middle third keep their distance from the middle of the window
  local cx = rect.x + rect.width / 2 - r.x
  if not s.fw and cx > r.width / 3 and cx < r.width * 2 / 3 then
    s.ax, s.x = 'center', rect.x - (r.x + math.floor(r.width / 2))
  elseif cx > r.width / 2 then
    s.ax, s.x = 'right', (r.x + r.width) - (rect.x + rect.width)
  else
    s.ax, s.x = 'left', rect.x - r.x
  end
  local cy = rect.y + rect.height / 2 - r.y
  if not s.fh and cy > r.height / 3 and cy < r.height * 2 / 3 then
    s.ay, s.y = 'middle', rect.y - (r.y + math.floor(r.height / 2))
  elseif cy > r.height / 2 then
    s.ay, s.y = 'bottom', (r.y + r.height) - (rect.y + rect.height)
  else
    s.ay, s.y = 'top', rect.y - r.y
  end
  return s
end

local function clampRect(rect)
  local r = root():getRect()
  rect.width = math.min(rect.width, r.width)
  rect.height = math.min(rect.height, r.height)
  rect.x = math.max(r.x, math.min(rect.x, r.x + r.width - rect.width))
  rect.y = math.max(r.y, math.min(rect.y, r.y + r.height - rect.height))
  return rect
end

local function fromSaved(s, widget, element)
  local r = root():getRect()
  local w = (element.w and s.w) or widget:getWidth()
  local h = (element.h and s.h) or widget:getHeight()
  if s.fh and element.h then h = r.height end
  if s.fw and element.w then w = r.width end
  local x, y
  if s.ax == 'right' then x = r.x + r.width - s.x - w
  elseif s.ax == 'center' then x = r.x + math.floor(r.width / 2) + s.x
  else x = r.x + s.x end
  if s.ay == 'bottom' then y = r.y + r.height - s.y - h
  elseif s.ay == 'middle' then y = r.y + math.floor(r.height / 2) + s.y
  else y = r.y + s.y end
  return clampRect({ x = x, y = y, width = w, height = h })
end

local function placeWidget(widget, element, rect)
  if element.w then widget:setWidth(rect.width) end
  if element.h then widget:setHeight(rect.height) end
  widget:setPosition({ x = rect.x, y = rect.y })
  widget.hudRect = { x = rect.x, y = rect.y, width = widget:getWidth(), height = widget:getHeight() }
end

-- some parts take their classic anchors from style states (e.g. $!mobile in gameinterface.otui),
-- which the client applies again when the state changes (focus, hover...): free them again
local function keepFree(element, widget)
  if widget.hudKeepFree then return end
  widget.hudKeepFree = true
  connect(widget, { onStyleApply = function(w)
    if not active or not w.hudRect or getWidget(element) ~= w then return end
    local rect = w.hudRect
    w:breakAnchors()
    w:setMarginTop(0)
    w:setMarginLeft(0)
    placeWidget(w, element, rect)
  end })
end

-- snap a value to the grid (relative to the window) and to nearby edges
local function snapAxis(pos, size, origin, total, edges)
  local best, bestDist = nil, MAGNET + 1
  for _, e in ipairs(edges) do
    for _, candidate in ipairs({ e, e - size }) do
      local d = math.abs(pos - candidate)
      if d < bestDist then best, bestDist = candidate, d end
    end
  end
  -- centred in the window
  local centered = origin + math.floor(total / 2) - math.floor(size / 2)
  if math.abs(pos - centered) < bestDist then best = centered end
  if best then return best end
  local rel = pos - origin
  rel = math.floor(rel / GRID + 0.5) * GRID
  if math.abs(total - (rel + size)) < GRID then rel = total - size end
  return origin + rel
end

local function collectEdges(except)
  local r = root():getRect()
  local xs, ys = { r.x, r.x + r.width }, { r.y, r.y + r.height }
  for _, element in ipairs(allElements()) do
    local w = getWidget(element)
    if w ~= except and isUsable(w) then
      local wr = w:getRect()
      table.insert(xs, wr.x) table.insert(xs, wr.x + wr.width)
      table.insert(ys, wr.y) table.insert(ys, wr.y + wr.height)
    end
  end
  for _, child in ipairs(root():getChildren()) do
    if child ~= except and child:getClassName() == 'UIMiniWindow' and child:isVisible() then
      local wr = child:getRect()
      table.insert(xs, wr.x) table.insert(xs, wr.x + wr.width)
      table.insert(ys, wr.y) table.insert(ys, wr.y + wr.height)
    end
  end
  return xs, ys
end

function snapRect(rect, widget)
  if g_keyboard.isShiftPressed() or not snapping then return clampRect(rect) end
  local r = root():getRect()
  local xs, ys = collectEdges(widget)
  rect.x = snapAxis(rect.x, rect.width, r.x, r.width, xs)
  rect.y = snapAxis(rect.y, rect.height, r.y, r.height, ys)
  return clampRect(rect)
end

-- used by free mini-windows while they are dragged
function snapWidget(widget)
  if not active then return end
  local rect = snapRect(widget:getRect(), widget)
  widget:setPosition({ x = rect.x, y = rect.y })
end

function init()
  connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
  g_keyboard.bindKeyDown('Ctrl+Shift+L', toggleEditMode)
  editButton = modules.client_topmenu.addRightGameButton('hudLayoutButton', tr('Edit HUD layout') .. ' (Ctrl+Shift+L)',
    '/images/topbuttons/buttons', toggleEditMode)
  if g_game.isOnline() then
    if modules.game_actionbar and modules.game_actionbar.registerHudBars then
      modules.game_actionbar.registerHudBars()
    end
    scheduleApply()
  end
end

function terminate()
  disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
  if startEvent then removeEvent(startEvent) startEvent = nil end
  g_keyboard.unbindKeyDown('Ctrl+Shift+L')
  if editButton then editButton:destroy() editButton = nil end
  if applyEvent then removeEvent(applyEvent) applyEvent = nil end
  setEditMode(false)
  if active then restore() end
end

function onGameStart()
  if startEvent then removeEvent(startEvent) end
  -- after client_profiles chose the character's profile and the other modules went online
  startEvent = scheduleEvent(function()
    startEvent = nil
    reloadProfile()
  end, 50)
end

-- parts the HUD hides itself (the others are hidden with their client option)
function applyHidden()
  local hidden = getProfileData('hidden')
  if type(hidden) ~= 'table' then hidden = {} end
  for _, element in ipairs(allElements()) do
    if element.setShown and getWidget(element) then element.setShown(not hidden[element.id]) end
  end
end

-- free mini-windows (HUD view): their places are kept in the profile like the other parts
local function freeWindows()
  local list = {}
  for _, child in ipairs(root():getChildren()) do
    if child:getClassName() == 'UIMiniWindow' and child:isVisible() then table.insert(list, child) end
  end
  return list
end

local function placeWindow(window)
  local windows = getProfileData('windows')
  local s = type(windows) == 'table' and windows[window:getId()]
  if type(s) ~= 'table' then return end
  local part = { w = window.hudResizeWidth == true, h = window:isResizeable() }
  local rect = fromSaved(s, window, part)
  if part.w then window:setWidth(rect.width) end
  if part.h then window:setHeight(rect.height) end
  window:setPosition({ x = rect.x, y = rect.y })
end

-- UIMiniWindow: a window was opened (setup) or dropped somewhere
function onWindowSetup(window)
  if active and profile and window:getParent() == root() then placeWindow(window) end
end

function onWindowMoved(window)
  if not active or not profile or not isHudView() then return end
  local windows = getProfileData('windows')
  if type(windows) ~= 'table' then windows = {} end
  if window:getParent() == root() then
    windows[window:getId()] = toSaved(window:getRect())
  else
    windows[window:getId()] = nil -- back in a side panel
  end
  setProfileData('windows', windows)
end

function onGameEnd()
  setEditMode(false)
  if startEvent then removeEvent(startEvent) startEvent = nil end
  saveProfile()
  profile = nil
  defaults = {}
end

-- (re)load the HUD of the current profile: at login and when the player switches profiles
function reloadProfile()
  if not g_game.isOnline() then return end
  loadProfile()
  applyProfileOptions()
  applyHidden()
  applyGrid()
  defaults = {}
  if modules.game_actionbar and modules.game_actionbar.reload then
    modules.game_actionbar.reload()
  end
  if modules.game_console and modules.game_console.reloadChatWindows then
    modules.game_console.reloadChatWindows()
  end
  scheduleApply()
end

function scheduleApply()
  if applyEvent then removeEvent(applyEvent) end
  -- after the interface has laid itself out, so the default places are the anchored ones
  applyEvent = scheduleEvent(function()
    applyEvent = nil
    apply()
  end, 50)
end

-- other modules can add their own HUD parts (e.g. the FPS box, free action bars)
function registerElement(element)
  for i, e in ipairs(extraElements) do
    if e.id == element.id then table.remove(extraElements, i) break end
  end
  table.insert(extraElements, element)
  if active then scheduleApply() end
end

function unregisterElement(id)
  for i, e in ipairs(extraElements) do
    if e.id == id then table.remove(extraElements, i) break end
  end
end

function isActive()
  return active
end

-- place every part at its saved position (or keep its current one), HUD view only
function apply()
  if not isHudView() then
    if active then restore() end
    return
  end
  local saved = loadSaved()
  local splitter = root():getChildById('bottomSplitter')
  if splitter then splitter:hide() end
  for _, element in ipairs(allElements()) do
    local widget = getWidget(element)
    if widget then
      local rect = widget:getRect()
      keepFree(element, widget)
      widget:breakAnchors()
      widget:setMarginTop(0)
      widget:setMarginLeft(0)
      if saved[element.id] then
        rect = fromSaved(saved[element.id], widget, element)
      elseif defaults[element.id] then
        rect = fromSaved(defaults[element.id], widget, element)
      else
        if element.defaultRect then
          rect = element.defaultRect()
        else
          rect = defaultPartRect(element.id, widget) or rect
        end
        rect = clampRect(rect)
        if rect.width > 0 and rect.height > 0 then
          defaults[element.id] = toSaved(rect)
        end
      end
      placeWidget(widget, element, rect)
    end
  end
  for _, window in ipairs(freeWindows()) do placeWindow(window) end
  if not active then
    active = true
    connect(root(), { onGeometryChange = onRootResize })
  end
  if editLayer then refreshFrames() end
end

function onRootResize()
  if not active then return end
  -- keep everything docked to its edge and inside the window
  local saved = loadSaved()
  for _, element in ipairs(allElements()) do
    local widget = getWidget(element)
    if widget then
      local rect
      local place = saved[element.id] or defaults[element.id]
      if place then
        rect = fromSaved(place, widget, element)
      else
        rect = clampRect(widget:getRect())
      end
      placeWidget(widget, element, rect)
    end
  end
  for _, window in ipairs(freeWindows()) do placeWindow(window) end
  if editLayer then refreshFrames() end
end

-- back to the anchored classic layout
function restore()
  if not active then return end
  active = false
  disconnect(root(), { onGeometryChange = onRootResize })
  local panel = root()
  for id, anchors in pairs(CLASSIC_ANCHORS) do
    local widget = panel:getChildById(id)
    if widget then
      widget:breakAnchors()
      for _, a in ipairs(anchors) do widget:addAnchor(a[1], a[2], a[3]) end
      widget:setMarginTop(anchors.marginTop or 0)
    end
  end
  local splitter = panel:getChildById('bottomSplitter')
  if splitter then splitter:show() end
  for _, element in ipairs(allElements()) do
    if element.restore and getWidget(element) then element.restore() end
  end
  defaults = {}
end

-- put a part at a place and keep it there (e.g. an action bar that was turned)
function setPlace(id, rect)
  local layout = loadSaved()
  layout[id] = toSaved(clampRect(rect))
  storeSaved(layout)
  if active then apply() end
end

local function savePart(element, widget)
  widget.hudRect = widget:getRect()
  local layout = loadSaved()
  layout[element.id] = toSaved(widget:getRect())
  storeSaved(layout)
end

local function findElement(id)
  for _, element in ipairs(allElements()) do
    if element.id == id then return element end
  end
  return nil
end

-- state of the HUD: undo, cancel, saved layouts, import and export -----------

local history = {}       -- undo steps of this editing session
local editStart = nil    -- state when the editor was opened (Cancel)
local selectedTarget = nil
local lastNudge = 0
local MAX_UNDO = 50
local LAYOUT_DIR = '/settings/hud_layouts/'

local function copy(value)
  if value == nil then return nil end
  return json.decode(json.encode(value))
end

local function currentState()
  return {
    layout = copy(loadSaved()), bars = copy(getProfileData('bars')), options = copy(getProfileData('options')),
    pinned = copy(getProfileData('pinned')), hidden = copy(getProfileData('hidden')), windows = copy(getProfileData('windows'))
  }
end

-- remember the state before a change (Undo)
function beginChange()
  if not editLayer then return end
  table.insert(history, currentState())
  if #history > MAX_UNDO then table.remove(history, 1) end
  updateToolbar()
end

-- put a whole state in place: undo, cancel, reset, a saved, copied or pasted layout
local function applyState(state)
  if not profile then loadProfile() end
  profile.layout = state.layout or {}
  profile.bars = state.bars
  profile.options = state.options
  profile.pinned = state.pinned
  profile.hidden = state.hidden
  profile.windows = state.windows
  saveProfile()
  applyProfileOptions()
  applyHidden()
  defaults = {}
  if modules.game_actionbar and modules.game_actionbar.reload then
    modules.game_actionbar.reload()
  end
  apply()
  updateToolbar()
end

-- layouts come from files and the clipboard: keep only known, well-formed values
local VALID_AX = { left = true, right = true, center = true }
local VALID_AY = { top = true, bottom = true, middle = true }

local function cleanNumber(v)
  v = tonumber(v)
  if v and v == v and math.abs(v) <= 20000 then return math.floor(v) end
  return nil
end

local function cleanId(id)
  return type(id) == 'string' and #id <= 64 and id:match('^[%w%._]+$') ~= nil
end

local function cleanPlaces(t)
  local out, count = {}, 0
  if type(t) ~= 'table' then return out end
  for id, s in pairs(t) do
    if count >= 200 then break end
    if cleanId(id) and type(s) == 'table' and VALID_AX[s.ax] and VALID_AY[s.ay] then
      local p = { ax = s.ax, ay = s.ay, x = cleanNumber(s.x), y = cleanNumber(s.y), w = cleanNumber(s.w), h = cleanNumber(s.h),
                  fw = s.fw == true or nil, fh = s.fh == true or nil }
      if p.x and p.y and p.w and p.h and p.w >= 0 and p.h >= 0 then
        out[id] = p
        count = count + 1
      end
    end
  end
  return out
end

local function cleanFlags(t)
  local out, count = {}, 0
  if type(t) ~= 'table' then return out end
  for id, v in pairs(t) do
    if count >= 200 then break end
    if cleanId(id) and v == true then
      out[id] = true
      count = count + 1
    end
  end
  return out
end

local function cleanState(data)
  if type(data) ~= 'table' then return nil end
  local state = { layout = cleanPlaces(data.layout), windows = cleanPlaces(data.windows),
                  pinned = cleanFlags(data.pinned), hidden = cleanFlags(data.hidden) }
  if type(data.bars) == 'table' then
    state.bars = {}
    for n = 1, BAR_COUNT do
      local b = data.bars[tostring(n)]
      if type(b) == 'table' then
        local size = tonumber(b.size)
        if not table.contains(BAR_SIZES, size) then size = nil end
        state.bars[tostring(n)] = { on = b.on == true, size = size }
        if type(b.vertical) == 'boolean' then state.bars[tostring(n)].vertical = b.vertical end
      end
    end
  end
  if type(data.options) == 'table' then
    state.options = {}
    for key, default in pairs(PROFILE_OPTIONS) do
      local v = data.options[key]
      if type(v) == type(default) then
        if key == 'hudOpacity' then v = math.max(30, math.min(100, math.floor(v))) end
        state.options[key] = v
      end
    end
  end
  return state
end

local function decodeState(text)
  if type(text) ~= 'string' or #text == 0 or #text > 65536 then return nil end
  local ok, data = pcall(function() return json.decode(text) end)
  if not ok then return nil end
  return cleanState(data)
end

local function message(text)
  modules.game_textmessage.displayFailureMessage(text)
end

local function loadState(state, what)
  if not state then
    message(tr('This is not a HUD layout.'))
    return
  end
  beginChange()
  applyState(state)
  if what then modules.game_textmessage.displayStatusMessage(what) end
end

local function layoutPath(name)
  return LAYOUT_DIR .. name .. '.json'
end

local function savedLayoutNames()
  local names = {}
  if not g_resources.directoryExists(LAYOUT_DIR) then return names end
  for _, file in ipairs(g_resources.listDirectoryFiles(LAYOUT_DIR)) do
    local name = file:match('^(.+)%.json$')
    if name then table.insert(names, name) end
  end
  table.sort(names)
  return names
end

function saveLayoutAs(name)
  name = tostring(name or ''):gsub('[^%w %-_]', ''):gsub('^%s+', ''):gsub('%s+$', ''):sub(1, 24)
  if name == '' then
    message(tr('Please give the layout a name (letters, digits, spaces, - and _).'))
    return
  end
  if not g_resources.directoryExists(LAYOUT_DIR) then g_resources.makeDir(LAYOUT_DIR) end
  g_resources.writeFileContents(layoutPath(name), json.encode(currentState(), 2))
  modules.game_textmessage.displayStatusMessage(tr('HUD layout "%s" saved.', name))
end

function loadLayout(name)
  local path = layoutPath(name)
  if not g_resources.fileExists(path) then return end
  loadState(decodeState(g_resources.readFileContents(path)), tr('HUD layout "%s" loaded.', name))
end

function deleteLayout(name)
  local box
  box = displayGeneralBox(tr('Delete HUD layout'), tr('Delete the saved layout "%s"?', name), {
    { text = tr('Delete'), callback = function()
      box:destroy()
      g_resources.deleteFile(layoutPath(name))
    end },
    { text = tr('Keep'), callback = function() box:destroy() end },
    anchor = AnchorHorizontalCenter }, nil, function() box:destroy() end)
end

function copyFromProfile(n)
  local path = '/settings/profile_' .. n .. '/hud.json'
  if not g_resources.fileExists(path) then return end
  loadState(decodeState(g_resources.readFileContents(path)), tr('HUD layout of profile %d copied.', n))
end

function exportLayout()
  g_window.setClipboardText(json.encode(currentState()))
  modules.game_textmessage.displayStatusMessage(tr('HUD layout copied to the clipboard.'))
end

function importLayout()
  loadState(decodeState(g_window.getClipboardText()), tr('HUD layout pasted from the clipboard.'))
end

-- back to the default HUD: default places and the default set of action bars
function reset()
  beginChange()
  local options = copy(getProfileData('options')) or {}
  options.topBar, options.topHealtManaBar = true, true
  applyState({ options = options })
end

function undo()
  local state = table.remove(history)
  if state then applyState(state) end
end

-- grid ------------------------------------------------------------------------

local function gridSettings()
  local grid = getProfileData('grid')
  if type(grid) ~= 'table' then grid = {} end
  local size = tonumber(grid.size)
  if size ~= 4 and size ~= 8 and size ~= 16 then size = 8 end
  return { size = size, snap = grid.snap ~= false, show = grid.show ~= false }
end

function applyGrid()
  local grid = gridSettings()
  GRID = grid.size
  snapping = grid.snap
  if editLayer then
    editLayer:setImageSource(grid.show and ('/modules/game_hudlayout/grid_' .. grid.size) or '')
  end
end

function setGrid(key, value)
  local grid = gridSettings()
  grid[key] = value
  setProfileData('grid', grid)
  applyGrid()
end

-- pin, hide, reset single parts -------------------------------------------------

local function isPinned(id)
  local pinned = getProfileData('pinned')
  return type(pinned) == 'table' and pinned[id] == true
end

function setPinned(id, pinned)
  beginChange()
  local list = getProfileData('pinned')
  if type(list) ~= 'table' then list = {} end
  list[id] = pinned and true or nil
  setProfileData('pinned', list)
  refreshFrames()
end

local function canHide(element)
  return element.hideOption ~= nil or element.setShown ~= nil
end

local function isHidden(element)
  if element.hideOption then return modules.client_options.getOption(element.hideOption) == false end
  local hidden = getProfileData('hidden')
  return element.setShown ~= nil and type(hidden) == 'table' and hidden[element.id] == true
end

function setPartShown(id, shown)
  local element = findElement(id)
  if not element or not canHide(element) then return end
  beginChange()
  if element.hideOption then
    modules.client_options.setOption(element.hideOption, shown)
  else
    local hidden = getProfileData('hidden')
    if type(hidden) ~= 'table' then hidden = {} end
    hidden[id] = (not shown) or nil
    setProfileData('hidden', hidden)
    element.setShown(shown)
  end
  scheduleApply()
end

function resetPart(id)
  beginChange()
  local layout = loadSaved()
  layout[id] = nil
  storeSaved(layout)
  defaults[id] = nil
  apply()
end

function setBarSize(n, size)
  beginChange()
  local bars = getProfileData('bars')
  if type(bars) ~= 'table' then bars = {} end
  local b = type(bars[tostring(n)]) == 'table' and bars[tostring(n)] or {}
  b.size = size
  bars[tostring(n)] = b
  setProfileData('bars', bars)
  if modules.game_actionbar and modules.game_actionbar.reload then modules.game_actionbar.reload() end
  apply()
end

-- edit mode ----------------------------------------------------------------

local function menuCheck(on, text)
  return (on and '> ' or '   ') .. text
end

local function showPartMenu(frame, mousePos)
  local menu = g_ui.createWidget('PopupMenu')
  menu:setGameMenu(true)
  frame.fillMenu(menu)
  menu:display(mousePos)
end

local function selectFrame(frame)
  for _, f in ipairs(frames) do f:setChecked(f == frame) end
  selectedTarget = frame and frame.target or nil
end

local function makeFrame(target, o)
  local frame = g_ui.createWidget('HudEditFrame', editLayer)
  frame.target = target
  frame.pinned = o.pinned == true
  frame.onDone = o.onDone
  frame.fillMenu = o.menu
  frame.label = g_ui.createWidget('HudEditName', editLayer)
  frame.label:setText(frame.pinned and (tr(o.name) .. ' (' .. tr('pinned') .. ')') or tr(o.name))
  frame:setOn(frame.pinned)
  syncFrame(frame)

  frame.onMouseRelease = function(self, mousePos, button)
    if button == MouseRightButton then
      showPartMenu(self, mousePos)
      return true
    end
    if not self.moved then selectFrame(self) end
    self.moved = false
    return false
  end
  frame.onDragEnter = function(self, mousePos)
    if self.pinned then return false end
    local p = self:getPosition()
    self.ref = { x = mousePos.x - p.x, y = mousePos.y - p.y }
    beginChange()
    return true
  end
  frame.onDragMove = function(self, mousePos)
    local rect = target:getRect()
    rect.x = mousePos.x - self.ref.x
    rect.y = mousePos.y - self.ref.y
    rect = snapRect(rect, target)
    target:setPosition({ x = rect.x, y = rect.y })
    syncFrame(self)
    self.moved = true
    return true
  end
  frame.onDragLeave = function(self)
    o.onDone(target)
    selectFrame(self)
    return true
  end

  if (o.w or o.h) and not frame.pinned then
    local grip = g_ui.createWidget('HudResizeGrip', frame)
    grip:setTooltip(tr('Drag to resize'))
    grip.onDragEnter = function(self, mousePos)
      local r = target:getRect()
      self.ref = { x = r.x + r.width - mousePos.x, y = r.y + r.height - mousePos.y }
      beginChange()
      return true
    end
    grip.onDragMove = function(self, mousePos)
      local r = target:getRect()
      local right = mousePos.x + self.ref.x
      local bottom = mousePos.y + self.ref.y
      if snapping and not g_keyboard.isShiftPressed() then
        local rr = root():getRect()
        right = rr.x + math.floor((right - rr.x) / GRID + 0.5) * GRID
        bottom = rr.y + math.floor((bottom - rr.y) / GRID + 0.5) * GRID
      end
      if o.w then target:setWidth(math.max(o.minW or 120, right - r.x)) end
      if o.h then target:setHeight(math.max(o.minH or 40, bottom - r.y)) end
      syncFrame(frame)
      return true
    end
    grip.onDragLeave = function(self)
      o.onDone(target)
      return true
    end
  end
  -- small buttons of the part (e.g. turn or hide an action bar): in a row at the top right,
  -- or stacked at the top of narrow parts
  local narrow = target:getWidth() < 80
  local prev = nil
  local list = o.actions or {}
  for k = 1, #list do
    local i = narrow and k or (#list - k + 1)
    local action = list[i]
    local button = g_ui.createWidget('HudFrameButton', frame)
    button:setId('action' .. i)
    button:setText(action.text)
    if action.tooltip then button:setTooltip(action.tooltip) end
    button.onClick = function() action.onClick() end
    if narrow then
      button:addAnchor(AnchorHorizontalCenter, 'parent', AnchorHorizontalCenter)
      button:addAnchor(AnchorTop, prev and prev:getId() or 'parent', prev and AnchorBottom or AnchorTop)
    else
      button:addAnchor(AnchorTop, 'parent', AnchorTop)
      button:addAnchor(AnchorRight, prev and prev:getId() or 'parent', prev and AnchorLeft or AnchorRight)
    end
    prev = button
  end
  if target == selectedTarget then frame:setChecked(true) end
  table.insert(frames, frame)
  return frame
end

-- the frame covers its part; the name sits just above it so it does not hide small parts
-- (inside, when the part is at the top edge of the window)
function syncFrame(frame)
  local rect = frame.target:getRect()
  frame:setRect(rect)
  local y = rect.y - frame.label:getHeight() - 1
  if y < root():getY() then y = rect.y + 2 end
  frame.label:setPosition({ x = rect.x + 2, y = y })
end

local function destroyFrames()
  for _, f in ipairs(frames) do
    if f.label then f.label:destroy() end
    f:destroy()
  end
  frames = {}
end

local function partMenu(element)
  return function(menu)
    local pinned = isPinned(element.id)
    menu:addOption(pinned and tr('Unpin') or tr('Pin in place'), function() setPinned(element.id, not pinned) end)
    menu:addOption(tr('Back to the default place'), function() resetPart(element.id) end, nil, pinned)
    for _, action in ipairs(element.actions or {}) do
      menu:addOption(action.tooltip or action.text, action.onClick)
    end
    if element.bar then
      menu:addSeparator()
      local size = getBarSize(element.bar)
      for i, s in ipairs(BAR_SIZES) do
        local text = ({ tr('Small buttons'), tr('Normal buttons'), tr('Large buttons') })[i]
        menu:addOption(menuCheck(size == s, text), function() setBarSize(element.bar, s) end)
      end
    end
    if canHide(element) and not element.actions then
      menu:addSeparator()
      menu:addOption(tr('Hide'), function() setPartShown(element.id, false) end)
    end
  end
end

local function windowMenu(window)
  return function(menu)
    local locked = window:getSettings('locked') == true
    menu:addOption(locked and tr('Unpin') or tr('Pin in place'), function()
      if locked then window:unlock() else window:lock() end
      refreshFrames()
    end)
    menu:addSeparator()
    menu:addOption(tr('Close window'), function()
      window:close()
      refreshFrames()
    end)
  end
end

function refreshFrames()
  destroyFrames()
  if not editLayer then return end
  -- parts created later (e.g. a turned action bar) would cover the frames
  editLayer:raise()

  for _, element in ipairs(allElements()) do
    local widget = getWidget(element)
    if isUsable(widget) then
      makeFrame(widget, { name = element.name, w = element.w, h = element.h, minW = element.minW, minH = element.minH,
        pinned = isPinned(element.id), actions = element.actions, menu = partMenu(element),
        onDone = function(w) savePart(element, w) end })
    end
  end
  -- free mini-windows: pinned is the lock of the window
  for _, child in ipairs(freeWindows()) do
    local name = child:getText()
    if not name or name == '' then name = child:getId() end
    -- mini-windows keep their width (except chat windows)
    makeFrame(child, { name = name, w = child.hudResizeWidth == true, h = child:isResizeable(), minW = 180, minH = 60,
      pinned = child:getSettings('locked') == true, menu = windowMenu(child),
      onDone = function(w)
        w:saveParent(w:getParent())
        onWindowMoved(w)
        if w.onHudResized then w.onHudResized() end
      end })
  end
  editLayer:getChildById('toolbar'):raise()
  updateToolbar()
end

-- arrow keys move the selected part by one pixel (Shift: one grid step)
local function nudge(dx, dy, gridStep)
  local frame = nil
  for _, f in ipairs(frames) do
    if f.target == selectedTarget then frame = f end
  end
  if not frame or frame.pinned then return end
  local step = gridStep and GRID or 1
  if g_clock.millis() - lastNudge > 1000 then beginChange() end
  lastNudge = g_clock.millis()
  local t = frame.target
  local p = t:getPosition()
  local rect = clampRect({ x = p.x + dx * step, y = p.y + dy * step, width = t:getWidth(), height = t:getHeight() })
  t:setPosition({ x = rect.x, y = rect.y })
  syncFrame(frame)
  frame.onDone(t)
end

-- toolbar -------------------------------------------------------------------

local function toolbarButton(id)
  return editLayer and editLayer:recursiveGetChildById(id)
end

function updateToolbar()
  if not editLayer then return end
  local hiddenCount = 0
  local seen = {}
  for _, element in ipairs(allElements()) do
    local key = element.hideOption or element.id
    if canHide(element) and isHidden(element) and not seen[key] then
      seen[key] = true
      hiddenCount = hiddenCount + 1
    end
  end
  toolbarButton('hiddenButton'):setText(tr('Hidden (%d)', hiddenCount))
  toolbarButton('hiddenButton'):setEnabled(hiddenCount > 0)
  toolbarButton('undoButton'):setEnabled(#history > 0)
  local locked = modules.client_options.getOption('hudLocked') == true
  toolbarButton('lockButton'):setText(locked and tr('Locked') or tr('Unlocked'))
  toolbarButton('lockButton'):setOn(locked)
end

function showHiddenMenu(widget)
  local menu = g_ui.createWidget('PopupMenu')
  menu:setGameMenu(true)
  local seen = {}
  for _, element in ipairs(allElements()) do
    local key = element.hideOption or element.id
    if canHide(element) and isHidden(element) and not seen[key] then
      seen[key] = true
      local name = tr(element.name)
      if element.hideOption == 'topHealtManaBar' then name = tr('Health and mana bars') end
      menu:addOption(tr('Show %s', name), function() setPartShown(element.id, true) end)
    end
  end
  menu:display({ x = widget:getX(), y = widget:getY() + widget:getHeight() })
end

function showLayoutsMenu(widget)
  local menu = g_ui.createWidget('PopupMenu')
  menu:setGameMenu(true)
  menu:addOption(tr('Save this layout as...'), function()
    modules.client_textedit.singlelineEditor('', saveLayoutAs)
  end)
  local names = savedLayoutNames()
  if #names > 0 then
    menu:addSeparator()
    for _, name in ipairs(names) do
      menu:addOption(tr('Load "%s"', name), function() loadLayout(name) end)
    end
    menu:addSeparator()
    for _, name in ipairs(names) do
      menu:addOption(tr('Delete "%s"', name), function() deleteLayout(name) end)
    end
  end
  local current = g_settings.getNumber('profile')
  local first = true
  for n = 1, 10 do
    if n ~= current and g_resources.fileExists('/settings/profile_' .. n .. '/hud.json') then
      if first then menu:addSeparator() first = false end
      menu:addOption(tr('Copy from profile %d', n), function() copyFromProfile(n) end)
    end
  end
  menu:addSeparator()
  menu:addOption(tr('Copy to clipboard (share)'), exportLayout)
  menu:addOption(tr('Paste from clipboard'), importLayout)
  menu:addSeparator()
  menu:addOption(tr('Default layout'), reset)
  menu:display({ x = widget:getX(), y = widget:getY() + widget:getHeight() })
end

function showGridMenu(widget)
  local grid = gridSettings()
  local menu = g_ui.createWidget('PopupMenu')
  menu:setGameMenu(true)
  for _, size in ipairs({ 4, 8, 16 }) do
    menu:addOption(menuCheck(grid.size == size, tr('Grid %d px', size)), function() setGrid('size', size) end)
  end
  menu:addSeparator()
  menu:addOption(menuCheck(grid.snap, tr('Snap to grid and edges')), function() setGrid('snap', not grid.snap) end)
  menu:addOption(menuCheck(grid.show, tr('Show grid')), function() setGrid('show', not grid.show) end)
  menu:display({ x = widget:getX(), y = widget:getY() + widget:getHeight() })
end

function toggleLock()
  modules.client_options.setOption('hudLocked', not modules.client_options.getOption('hudLocked'))
  updateToolbar()
end

function isLocked()
  return modules.client_options.getOption('hudLocked') == true and not editLayer
end

function cancelEdit()
  if editStart then applyState(editStart) end
  setEditMode(false)
end

function setEditMode(enabled)
  if enabled and not isHudView() then
    if g_game.isOnline() then
      message(tr('The HUD layout can only be edited in the HUD view (Options > Game window).'))
    end
    return
  end
  if enabled then
    if editLayer then return end
    if not active then apply() end
    history = {}
    editStart = currentState()
    selectedTarget = nil
    editLayer = g_ui.loadUI('hudlayout', root())
    editLayer:raise()
    editLayer:recursiveGetChildById('profileLabel'):setText(tr('Profile %d', g_settings.getNumber('profile')))
    applyGrid()
    for key, d in pairs({ Up = { 0, -1 }, Down = { 0, 1 }, Left = { -1, 0 }, Right = { 1, 0 } }) do
      g_keyboard.bindKeyPress(key, function() nudge(d[1], d[2]) return true end, editLayer)
      g_keyboard.bindKeyPress('Shift+' .. key, function() nudge(d[1], d[2], true) return true end, editLayer)
      -- the arrow keys only nudge here: keep them from walking the character
      g_keyboard.bindKeyDown(key, function() return true end, editLayer)
      g_keyboard.bindKeyDown('Shift+' .. key, function() return true end, editLayer)
    end
    g_keyboard.bindKeyDown('Ctrl+Z', function() undo() return true end, editLayer)
    g_keyboard.bindKeyDown('Escape', function() setEditMode(false) return true end, editLayer)
    editLayer:focus()
    refreshFrames()
  else
    if not editLayer then return end
    destroyFrames()
    editLayer:destroy()
    editLayer = nil
    history = {}
    editStart = nil
    selectedTarget = nil
  end
end

function toggleEditMode()
  setEditMode(editLayer == nil)
end

function isEditing()
  return editLayer ~= nil
end

function addActionBar()
  beginChange()
  if not modules.game_actionbar or not modules.game_actionbar.addBar() then
    table.remove(history)
    updateToolbar()
    message(tr('All 10 action bars are shown already.'))
  end
end

-- the toolbar can be dragged out of the way
function onToolbarDragEnter(widget, mousePos)
  local p = widget:getPosition()
  widget.ref = { x = mousePos.x - p.x, y = mousePos.y - p.y }
  widget:breakAnchors()
  return true
end

function onToolbarDragMove(widget, mousePos)
  local rect = clampRect({ x = mousePos.x - widget.ref.x, y = mousePos.y - widget.ref.y,
                           width = widget:getWidth(), height = widget:getHeight() })
  widget:setPosition({ x = rect.x, y = rect.y })
  return true
end
