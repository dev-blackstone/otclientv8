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
  { id = 'topExpBar', name = 'Experience bar', shortName = 'XP', w = true, minW = 80, hideOption = 'topHealtManaBar',
    get = function() return modules.game_healthinfo and modules.game_healthinfo.topExpBar end,
    activate = function()
      local bar = modules.game_healthinfo and modules.game_healthinfo.topExpBar
      if bar then bar:setVisible(modules.client_options.getOption('topHealtManaBar') ~= false) end
    end,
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
  if not g_resources.fileExists(path) then
    -- a new profile starts with the default layout (default_layout.json), its windows open
    profile = defaultLayoutState()
  else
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

-- while the HUD scale changes (Options > Graphics) the interface is briefly at the size of the old scale: nothing
-- is placed or saved then, the layout puts everything back once the new size is in
local function scaleChanging()
  local o = modules.client_options
  return o and o.isHudScaleChanging and o.isHudScaleChanging() or false
end

local function storeSaved(layout)
  if scaleChanging() then return end
  setProfileData('layout', layout)
end

-- action bars ---------------------------------------------------------------
-- a new profile starts with bars 1-2 stacked in the middle and bar 4 upright on the right

local DEFAULT_BARS_ON = { [1] = true, [2] = true, [4] = true }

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
    if active then addEvent(function() if active then apply() end end) end  -- health, mana and experience move along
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
local BAR_LENGTH = 12 * BAR_BUTTON + 54   -- 12 buttons plus the arrow and lock columns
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
  -- free mini-windows docked at a side of the window count like a side panel there
  for _, child in ipairs(panel:getChildren()) do
    if child:getClassName() == 'UIMiniWindow' and child:isVisible() then
      local cr = child:getRect()
      if cr.x + cr.width >= r.x + r.width - 4 then g.mapRight = math.min(g.mapRight, cr.x)
      elseif cr.x <= r.x + 4 then g.mapLeft = math.max(g.mapLeft, cr.x + cr.width) end
    end
  end
  g.barsX = g.cx - math.floor(BAR_LENGTH / 2)
  -- rows 1-3 hold bars 1-3, each as thick as its buttons (larger buttons push the rows above up)
  g.rowY = function(row)
    local y = g.bottom - MARGIN
    for i = 1, row do
      y = y - (i <= 3 and getBarSize(i) + 4 or BAR_THICK) - (i > 1 and 2 or 0)
    end
    return y
  end
  -- above the highest of bars 1-3 that is on: the experience bar, above it health and mana
  local top = 1
  for n = 1, 3 do
    local b = barData(n)
    local on = b and b.on
    if b == nil then on = DEFAULT_BARS_ON[n] end
    if on then top = n end
  end
  g.expY = g.rowY(top) - 3 - 12
  g.resourceY = g.expY - 3 - 16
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
  elseif id == 'topExpBar' then
    return { x = g.barsX, y = g.expY, width = BAR_LENGTH, height = h }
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

-- placed and linked even while hidden (element.keepPlace: the status box, shown only with a message), so it
-- appears in the right place
local function isPlaced(widget, element)
  if isUsable(widget) then return true end
  return element and element.keepPlace and widget and not widget:isDestroyed() and widget:getWidth() > 0 and true or false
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
local keptFree = setmetatable({}, { __mode = 'k' })  -- widgets watched by this load of the module
local function keepFree(element, widget)
  if keptFree[widget] then return end
  keptFree[widget] = true
  local function refree(w)
    if not active or not w.hudRect or w:isDestroyed() or getWidget(element) ~= w then return end
    local rect = w.hudRect
    w:breakAnchors()
    w:setMarginTop(0)
    w:setMarginLeft(0)
    placeWidget(w, element, rect)
  end
  connect(widget, { onStyleApply = function(w)
    refree(w)
    -- state styles can add their anchors after this call: free the part again once they did
    addEvent(function() refree(w) end)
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
  -- a window drags the windows stacked below it along: they are no edges to snap to
  local skip = windowChain and windowChain(except) or {}
  if except then skip[except] = true end
  local xs, ys = { r.x, r.x + r.width }, { r.y, r.y + r.height }
  for _, element in ipairs(allElements()) do
    local w = getWidget(element)
    if not skip[w] and isUsable(w) then
      local wr = w:getRect()
      table.insert(xs, wr.x) table.insert(xs, wr.x + wr.width)
      table.insert(ys, wr.y) table.insert(ys, wr.y + wr.height)
    end
  end
  for _, child in ipairs(root():getChildren()) do
    if not skip[child] and child:getClassName() == 'UIMiniWindow' and child:isVisible() then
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
  g_ui.importStyle('hudhint')
  g_ui.importStyle('hudshare')
  connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd })
  g_keyboard.bindKeyDown('Ctrl+Shift+L', toggleEditMode)
  editButton = modules.client_topmenu.addRightGameButton('hudLayoutButton', tr('Edit HUD layout'),
    '/images/topbuttons/hudlayout', toggleEditMode)
  editButton.tooltipKey = 'Ctrl+Shift+L'
  editButton:setVisible(active)   -- only the HUD view can be edited
  if g_game.isOnline() then
    if modules.game_actionbar and modules.game_actionbar.registerHudBars then
      modules.game_actionbar.registerHudBars()
    end
    -- parts of modules loaded before this one
    if modules.game_cooldown and modules.game_cooldown.registerHud then modules.game_cooldown.registerHud() end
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
  hideSmallHint()
  if active then restore() end
end

-- Small windows: the HUD view stretches its 25x13 tiles over the whole window, so on a small one the tiles
-- get small and the HUD covers much of them. Below SMALL_TILE pixels a tile, a hint offers the Classic view
-- (15x11 tiles at their normal size): once per login, never again after "Don't ask again".
local SMALL_TILE = 40
local smallHint = nil
local smallHintShown = false

function hideSmallHint()
  if smallHint then smallHint:destroy() smallHint = nil end
end

function checkSmallWindow()
  if not active or not g_game.isOnline() or editLayer then return end
  local r = root():getRect()
  local small = r.width / 25 < SMALL_TILE or r.height / 13 < SMALL_TILE
  if not small then
    hideSmallHint()
    return
  end
  if smallHint or smallHintShown or g_settings.getBoolean('rcClassicHintOff') then return end
  smallHintShown = true
  smallHint = g_ui.createWidget('HudSmallHint', root())
  smallHint:getChildById('text'):setText(tr('This window is small for the HUD view: its 25x13 tiles get small and the HUD covers many of them. The Classic view shows 15x11 tiles at their normal size (Options > Game window).'))
  smallHint:addAnchor(AnchorTop, 'parent', AnchorTop)
  smallHint:addAnchor(AnchorHorizontalCenter, 'parent', AnchorHorizontalCenter)
  smallHint:setMarginTop(60)
  smallHint:raise()
  -- as tall as its wrapped text plus the buttons
  local function fit()
    if smallHint then smallHint:setHeight(smallHint:getChildById('text'):getHeight() + 40) end
  end
  fit()
  addEvent(fit)
  smallHint:getChildById('switchButton').onClick = function()
    hideSmallHint()
    modules.client_options.setOption('classicView', true)
  end
  smallHint:getChildById('laterButton').onClick = hideSmallHint
  smallHint:getChildById('neverButton').onClick = function()
    g_settings.set('rcClassicHintOff', true)
    hideSmallHint()
  end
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

-- free mini-windows (HUD view) ------------------------------------------------
-- In the HUD view no window sits in a side panel: every mini-window is free on the HUD and
-- the side panels are hidden. A window dropped with its top on the bottom edge of another
-- one sticks to it (a stack): it hangs below it, moves with it and follows its height
-- (resize, minimize). Dragging the top window of a stack moves the whole stack; dragging
-- any other window takes it out and closes the gap. Places and stacks are kept in the
-- profile (windows[id] = place, plus `under` = the window it hangs below).

local function isMiniWindow(w)
  return w and not w:isDestroyed() and w:getClassName() == 'UIMiniWindow'
end

local function freeWindows()
  local list = {}
  for _, child in ipairs(root():getChildren()) do
    if isMiniWindow(child) and child:isVisible() then table.insert(list, child) end
  end
  return list
end

local function isFree(w)
  return isMiniWindow(w) and w:getParent() == root() and w:isVisible()
end

-- the window hanging directly below w
local function followerOf(w)
  for _, child in ipairs(freeWindows()) do
    if child.hudAbove == w then return child end
  end
  return nil
end

-- w and every window hanging below it
local function chainOf(w)
  local list, seen = {}, {}
  while w and not seen[w] do
    seen[w] = true
    table.insert(list, w)
    w = followerOf(w)
  end
  return list
end

local function tailOf(w)
  local chain = chainOf(w)
  return chain[#chain]
end

local function topOf(w)
  local seen = {}
  while w.hudAbove and isFree(w.hudAbove) and not seen[w] do
    seen[w] = true
    w = w.hudAbove
  end
  return w
end

-- hang w below `above` (only the anchors; no other window changes)
local function hang(w, above)
  w:breakAnchors()
  w:setMarginTop(0)
  w:setMarginLeft(0)
  w.hudBeside, w.hudSide = nil, nil
  w.hudAbove = above
  w:addAnchor(AnchorTop, above:getId(), AnchorBottom)
  w:addAnchor(AnchorLeft, above:getId(), AnchorLeft)
end

-- take w out of its stack where it is; the window below it moves up into its place
local function unhang(w)
  local rect = w:getRect()
  local above = w.hudAbove
  local below = followerOf(w)
  w:breakAnchors()
  w.hudAbove = nil
  w:setPosition({ x = rect.x, y = rect.y })
  if below then
    if above and isFree(above) then
      hang(below, above)
    else
      below:breakAnchors()
      below.hudAbove = nil
      below:setPosition({ x = rect.x, y = rect.y })
    end
  end
end

-- hang w (with the windows below it) below `above`; what hung below `above` goes under w's stack
local function attach(w, above)
  if w == above then return end
  for _, c in ipairs(chainOf(w)) do
    if c == above then return end -- no loops
  end
  local old = followerOf(above)
  local tail = tailOf(w)
  hang(w, above)
  if old and old ~= w then hang(old, tail) end
end

-- Side docks: a stack's top window can sit beside another window, at any height along its side, and moves with
-- it. w.hudBeside is that window, w.hudSide 'right' (w is right of it) or 'left', w.hudOffset how far w's top is
-- below the other's top (negative: above). Level top or bottom edges snap from a little further away.
local SIDE_GAP = 2
local SIDE_EDGE_SNAP = 12

local function besideOf(w)
  local list = {}
  for _, child in ipairs(freeWindows()) do
    if child.hudBeside == w then table.insert(list, child) end
  end
  return list
end

-- w and every window docked beside it, the windows hanging below those, and so on
local function dockGroup(w, set)
  set = set or {}
  for _, c in ipairs(chainOf(w)) do
    if not set[c] then
      set[c] = true
      for _, b in ipairs(besideOf(c)) do dockGroup(b, set) end
    end
  end
  return set
end

local function dockBeside(w, other, side, offset)
  if w == other or dockGroup(w)[other] then return false end   -- no loops
  offset = math.floor(tonumber(offset) or 0)
  w:breakAnchors()
  w:setMarginTop(offset)
  w:setMarginLeft(0)
  w:setMarginRight(0)
  w.hudAbove = nil
  w.hudBeside, w.hudSide, w.hudOffset = other, side, offset
  w:addAnchor(AnchorTop, other:getId(), AnchorTop)
  if side == 'right' then
    w:addAnchor(AnchorLeft, other:getId(), AnchorRight)
    w:setMarginLeft(SIDE_GAP)
  else
    w:addAnchor(AnchorRight, other:getId(), AnchorLeft)
    w:setMarginRight(SIDE_GAP)
  end
  return true
end

-- take w off the side of the window it is docked to, where it is
local function undock(w)
  if not w.hudBeside then return end
  local rect = w:getRect()
  w:breakAnchors()
  w:setMarginTop(0)
  w:setMarginLeft(0)
  w:setMarginRight(0)
  w.hudBeside, w.hudSide, w.hudOffset = nil, nil, nil
  w:setPosition({ x = rect.x, y = rect.y })
end

-- the key a window's place is saved under: its id, or a shared one (all loot windows share one place)
local function windowKey(w)
  return w.hudKey or w:getId()
end

local function windowByKey(key)
  for _, child in ipairs(root():getChildren()) do
    if isMiniWindow(child) and windowKey(child) == key then return child end
  end
  return nil
end

local function windowPart(window)
  return { w = window.hudResizeWidth == true, h = window:isResizeable() }
end

-- remember every shown free window: its place and the window it hangs below
local function saveWindows()
  -- not while logging out: modules close their windows one by one then
  if not profile or not g_game.isOnline() or scaleChanging() then return end
  local windows = getProfileData('windows')
  if type(windows) ~= 'table' then windows = {} end
  for _, w in ipairs(freeWindows()) do
    -- windows sharing a key (loot windows) save the place of the first one only
    local follower = w.hudKey and w.hudAbove and windowKey(w.hudAbove) == windowKey(w)
    if not follower then
      local place = toSaved(w:getRect())
      if w.hudAbove and isFree(w.hudAbove) then place.under = windowKey(w.hudAbove) end
      if w.hudBeside and isFree(w.hudBeside) then
        place.beside, place.side, place.offset = windowKey(w.hudBeside), w.hudSide, w.hudOffset or 0
      end
      -- windows that show a set number of rows (the Bags slots)
      if w.hudSlotRows then place.rows = w.hudSlotRows end
      windows[windowKey(w)] = place
    end
  end
  setProfileData('windows', windows)
end

local function savedWindow(window)
  local windows = getProfileData('windows')
  local s = type(windows) == 'table' and windows[windowKey(window)]
  return type(s) == 'table' and s or nil
end

-- put a window at its saved place, or below the window it was saved under
local function placeWindow(window, s)
  s = s or savedWindow(window)
  if not s then return false end
  local part = windowPart(window)
  local rect = fromSaved(s, window, part)
  if window.onHudSlotRows and s.rows ~= window.hudSlotRows then window.onHudSlotRows(s.rows) end
  if part.w then window:setWidth(rect.width) end
  if part.h then window:setHeight(rect.height) end
  local above = s.under and windowByKey(s.under)
  local beside = s.beside and windowByKey(s.beside)
  if above and isFree(above) and above ~= window then
    attach(window, above)
  elseif beside and isFree(beside) and beside ~= window and (s.side == 'left' or s.side == 'right')
      and dockBeside(window, beside, s.side, s.offset) then
    -- docked beside the window it was saved next to
  else
    undock(window)
    if window.hudAbove then unhang(window) end
    window:breakAnchors()
    window:setPosition({ x = rect.x, y = rect.y })
  end
  return true
end

-- where a window with no saved place goes: below the first stack from the right edge of the
-- HUD that has room for it, else at the top of a new stack left of them
local function defaultWindowPlace(window)
  local r = root():getRect()
  local tops = {}
  for _, w in ipairs(freeWindows()) do
    if w ~= window and not w.hudAbove then table.insert(tops, w) end
  end
  table.sort(tops, function(a, b) return a:getX() + a:getWidth() > b:getX() + b:getWidth() end)
  for _, top in ipairs(tops) do
    local tail = tailOf(top)
    if tail ~= window and tail:getY() + tail:getHeight() + window:getHeight() <= r.y + r.height then
      attach(window, tail)
      return
    end
  end
  window:breakAnchors()
  local last = tops[#tops]
  if last then
    window:setPosition({ x = math.max(r.x, last:getX() - window:getWidth() - 2), y = last:getY() })
  else
    window:setPosition({ x = r.x + r.width - window:getWidth() - MARGIN, y = r.y + 56 })
  end
end

-- take a window out of its side panel onto the HUD (it goes back for the classic view)
local function adoptWindow(window, rect, above)
  local panel = window:getParent()
  window.hudHome = { panel = panel, index = window.hudHomeIndex or panel:getChildIndex(window) }
  panel:removeChild(window)
  root():addChild(window)
  window:breakAnchors()
  window:setMarginTop(0)
  window:setMarginLeft(0)
  if savedWindow(window) then
    placeWindow(window)
  elseif above then
    attach(window, above)
  elseif rect and rect.width > 0 then
    window:setPosition({ x = rect.x, y = rect.y })
  else
    defaultWindowPlace(window)
  end
end

local function sidePanels()
  local list = {}
  for _, id in ipairs({ 'gameRightPanels', 'gameLeftPanels' }) do
    local holder = root():getChildById(id)
    if holder then
      for _, panel in ipairs(holder:getChildren()) do
        if panel:getClassName() == 'UIMiniWindowContainer' then table.insert(list, panel) end
      end
    end
  end
  return list
end

-- every shown window in a side panel comes out; a panel's column becomes one stack
local function adoptAllWindows()
  local r = root():getRect()
  -- remember every window's place in its panel before any of them leaves it
  for _, panel in ipairs(sidePanels()) do
    for i, window in ipairs(panel:getChildren()) do window.hudHomeIndex = i end
  end
  for _, panel in ipairs(sidePanels()) do
    local previous, top = nil, nil
    for _, window in ipairs(panel:getChildren()) do
      if isMiniWindow(window) and window:isExplicitlyVisible() and not window.hudSkip then
        local rect = panel:isVisible() and window:getRect() or nil
        local above = previous
        -- a column taller than the window goes on in a new stack to its left
        if previous and top and previous:getY() + previous:getHeight() + window:getHeight() > r.y + r.height then
          rect = { x = top:getX() - window:getWidth() - 2, y = top:getY(), width = window:getWidth(), height = window:getHeight() }
          above = nil
        end
        adoptWindow(window, rect, above)
        if not window.hudAbove then top = window end
        previous = window
      end
    end
  end
  for _, id in ipairs({ 'gameRightPanels', 'gameLeftPanels' }) do
    local holder = root():getChildById(id)
    if holder then holder:hide() end
  end
end

-- back to the classic view: adopted windows return to their side panel
local function returnWindows()
  local back = {}
  for _, child in ipairs(root():getChildren()) do
    if isMiniWindow(child) then
      child:breakAnchors()
      child.hudAbove = nil
      child.hudBeside, child.hudSide, child.hudOffset = nil, nil, nil
      child:setMarginTop(0)
      child:setMarginLeft(0)
      child:setMarginRight(0)
      if child.hudHome and child.hudHome.panel and not child.hudHome.panel:isDestroyed() then
        table.insert(back, child)
      end
    end
  end
  -- in their old order: the first of a panel first
  table.sort(back, function(a, b) return (a.hudHome.index or 0) < (b.hudHome.index or 0) end)
  for _, child in ipairs(back) do
    local home = child.hudHome
    child.hudHome = nil
    child.hudHomeIndex = nil
    root():removeChild(child)
    home.panel:insertChild(math.min(home.index or 1, home.panel:getChildCount() + 1), child)
    home.panel:fitAll(child)
  end
  for _, id in ipairs({ 'gameRightPanels', 'gameLeftPanels' }) do
    local holder = root():getChildById(id)
    if holder then holder:show() end
  end
end

-- windows must never cover each other: a stack whose top overlaps another stack hangs below that
-- stack's last window (after a window grew, the game window shrank or a saved place got stale).
-- One merge per pass; the next pass runs after the layout has moved the merged windows.
local overlapEvent = nil
local overlapPasses = 0

local function rectsOverlap(a, b)
  return a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height
end

-- Narrow parts: the horizontal action bars (they scroll, so they only lose visible buttons) and the health, mana
-- and experience bars get narrower where they would run into another part or a window column at the screen's side,
-- and stretch back out when there is room again. Each pass starts from the saved place, so nothing narrowed is
-- ever saved; while editing the layout they keep their saved size.
local SHRINK_PARTS = { topHealthBar = true, topManaBar = true, topExpBar = true, statusMessageBox = true }
local function canShrink(element, widget)
  if element.bar then return widget.tabBar ~= nil and not widget.vertical end
  return SHRINK_PARTS[element.id] == true
end

local function sideColumns()
  local r = root():getRect()
  local list = {}
  for _, w in ipairs(freeWindows()) do
    local o = w:getRect()
    if o.x <= r.x + 4 or o.x + o.width >= r.x + r.width - 4 then table.insert(list, o) end
  end
  return list
end

-- Health, mana and experience at their default place belong to the action bars 1-3: right on top of the highest one
-- that is still in the bottom middle, and exactly as wide (it may have been narrowed, moved up by larger buttons or
-- turned off). A bar the player placed or linked stays where it was put.
local RESOURCE_BARS = { topHealthBar = true, topManaBar = true, topExpBar = true }
local BAR_STACK_HEIGHT = 170   -- three bars with the largest buttons
local function attachResourceBars(saved, obstacles)
  local links = getProfileData('links') or {}
  local g = defaultGeometry()
  local top = nil
  local parts = {}
  for _, element in ipairs(allElements()) do
    local widget = getWidget(element)
    if RESOURCE_BARS[element.id] then
      if saved[element.id] or links[element.id] or not isUsable(widget) then return end
      parts[element.id] = { element = element, widget = widget }
    elseif element.bar and element.bar <= 3 and isUsable(widget) and not widget.vertical then
      local rect = widget:getRect()
      if rect.y >= g.bottom - BAR_STACK_HEIGHT and (links[element.id] or (rect.x < g.barsX + BAR_LENGTH and g.barsX < rect.x + rect.width))
          and (not top or rect.y < top.y) then
        top = rect
      end
    end
  end
  local health, mana, exp = parts.topHealthBar, parts.topManaBar, parts.topExpBar
  if not top or not health or not mana or not exp then return end
  local expHeight, height = exp.widget:getHeight(), health.widget:getHeight()
  local expY = top.y - 3 - expHeight
  local area = { x = top.x, y = expY - 3 - height, width = top.width, height = top.y - expY + 3 + height }
  for _, o in ipairs(obstacles) do
    if rectsOverlap(area, o) then return end
  end
  local half = math.floor((top.width - 4) / 2)
  health.rect = { x = top.x, y = area.y, width = half, height = height }
  mana.rect = { x = top.x + half + 4, y = area.y, width = top.width - half - 4, height = height }
  exp.rect = { x = top.x, y = expY, width = top.width, height = expHeight }
  for _, part in pairs(parts) do
    local w, rect = part.widget, part.rect
    if rect.x ~= w:getX() or rect.y ~= w:getY() or rect.width ~= w:getWidth() then placeWidget(w, part.element, rect) end
    w.hudFitWidth = nil
  end
end

function fitPartsToSpace()
  if not active or not profile then return end
  local r = root():getRect()
  local saved = loadSaved()
  local shrinkable, obstacles = {}, {}
  for _, element in ipairs(allElements()) do
    local widget = getWidget(element)
    if isPlaced(widget, element) then
      local l = (getProfileData('links') or {})[element.id]
      local spanned = type(l) == 'table' and type(l.left) == 'table' and type(l.right) == 'table'
      if canShrink(element, widget) and not spanned then   -- linked on both sides: its links set its width
        local place = saved[element.id] or defaults[element.id]
        if place then table.insert(shrinkable, { element = element, widget = widget, place = place, links = l }) end
      elseif not (spanned and canShrink(element, widget)) and element.id ~= 'fpsBox' and isUsable(widget) then
        table.insert(obstacles, widget:getRect())
      end
    end
  end
  do
    for _, o in ipairs(sideColumns()) do table.insert(obstacles, o) end
    -- a window or part linked between a bar and something else keeps its minimum width there
    for _, o in ipairs(linkedRooms()) do table.insert(obstacles, o) end
    -- linked windows where their links put them, for the bars they are not linked to (those decide where
    -- the window goes, so they never make room for it)
    for _, o in ipairs(linkedWindowRects()) do table.insert(obstacles, o) end
  end
  -- whole buttons only: a bar's length for at most `width`
  local function barLength(part, width)
    local size = getBarSize(part.element.bar)
    local extra = part.widget:getWidth() - part.widget.tabBar:getWidth()
    return extra + math.max(2, math.floor((width - extra) / (size + 1))) * (size + 1)
  end
  for _, part in ipairs(shrinkable) do
    part.rect = fromSaved(part.place, part.widget, part.element)
    if part.element.bar then
      part.rect.width = fitBarLength(part.widget, getBarSize(part.element.bar), part.rect.width)
    end
    -- linked up or down: applyLinks set that
    if type(part.links) == 'table' and (part.links.top or part.links.bottom) then part.rect.y = part.widget:getY() end
  end
  -- linked at its left or right edge: that edge follows its link, and the part narrows for the room it has there
  for i = #shrinkable, 1, -1 do
    local part = shrinkable[i]
    local edge = type(part.links) == 'table' and (part.links.left and 'left' or part.links.right and 'right')
    local pos = edge and not linkInCircle(part.element.id, 'x') and linkedEdge(edge, part.links[edge])
    if pos then
      local room = linkRoom(part.element.id, part.widget, part.rect, edge, pos)
      if room < part.rect.width and room >= 30 then
        part.rect.width = part.element.bar and barLength(part, room) or room
      end
      local shift = gapShift(part.links[edge], linkRoom(part.element.id, part.widget, part.rect, edge, pos, true), part.rect.width)
      part.rect.x = edge == 'left' and pos + shift or pos - shift - part.rect.width
      part.linked = true
    end
  end
  -- parts side by side on one row (health and mana) narrow together, each by the same share
  table.sort(shrinkable, function(a, b)
    if a.rect.y ~= b.rect.y then return a.rect.y < b.rect.y end
    return a.rect.x < b.rect.x
  end)
  local rows = {}
  for _, part in ipairs(shrinkable) do
    local row = rows[#rows]
    local last = row and row[#row]
    if last and not part.linked and not last.linked and last.rect.y == part.rect.y and last.rect.height == part.rect.height
        and math.abs(part.rect.x - (last.rect.x + last.rect.width)) <= 8 then
      table.insert(row, part)
    else
      table.insert(rows, { part })
    end
  end
  local others = {}
  for _, o in ipairs(obstacles) do table.insert(others, o) end
  for _, row in ipairs(rows) do
    local first, last = row[1].rect, row[#row].rect
    local span = { x = first.x, y = first.y, width = last.x + last.width - first.x, height = first.height }
    local minWidth = 0
    for _, part in ipairs(row) do minWidth = minWidth + (part.element.minW or 80) end
    if row[1].linked then
      table.insert(obstacles, first)
    else
      local center = span.x + span.width / 2
      local left, right = r.x, r.x + r.width
      local members = {}
      for _, part in ipairs(row) do members[part.element.id] = true end
      for _, o in ipairs(obstacles) do
        local skip = false
        for key in pairs(o.linkedTo or {}) do if members[key] then skip = true end end
        if not skip and o.y < span.y + span.height and span.y < o.y + o.height and o.x < span.x + span.width and span.x < o.x + o.width then
          -- the same gap as linked edges keep
          if o.x + o.width / 2 < center then left = math.max(left, o.x + o.width + 6)
          else right = math.min(right, o.x - 6) end
        end
      end
      local x1, x2 = math.max(span.x, left), math.min(span.x + span.width, right)
      -- narrower than the row's minimum still beats running into another part: down to 30 px a part
      if x2 - x1 >= math.min(minWidth, 30 * #row) and x2 - x1 < span.width then
        local share = (x2 - x1) / span.width
        local gaps = {}
        for i = 2, #row do gaps[i] = row[i].rect.x - (row[i - 1].rect.x + row[i - 1].rect.width) end
        local x = x1
        for i, part in ipairs(row) do
          local gap = gaps[i] or 0
          local width = math.floor(part.rect.width * share)
          if part.element.bar then width = barLength(part, width) end
          x = x + gap
          -- the last part ends at the limit (rounding never takes it past)
          if i == #row and #row > 1 and not part.element.bar then width = x2 - x end
          -- a lone bar pushed in from the left keeps its right end
          if #row == 1 and x1 > span.x and x2 >= span.x + span.width then x = x2 - width end
          part.rect = { x = x, y = part.rect.y, width = width, height = part.rect.height }
          x = x + width
        end
      end
      -- the next rows go around these where they are now
      for _, part in ipairs(row) do table.insert(obstacles, part.rect) end
    end
    for _, part in ipairs(row) do
      local w = part.widget
      if part.rect.width ~= w:getWidth() or part.rect.x ~= w:getX() or part.rect.y ~= w:getY() then
        placeWidget(w, part.element, part.rect)
      end
      -- narrowed for the room it has: moving it in the editor keeps its full width
      local full = fromSaved(part.place, w, part.element).width
      w.hudFitWidth = (w:getWidth() < full) and w:getWidth() or nil
    end
  end
  attachResourceBars(saved, others)
end

-- Edge links ------------------------------------------------------------------
-- In the HUD editor each edge of a part, or of a window heading its stack, can be linked to an edge of another
-- part or window or of the screen: links = { [key] = { left = { to = key or 'screen', edge = 'right' }, ... } },
-- saved with the layout. After every placement the linked edges go back against what they are linked to. With
-- both opposite edges linked a part stretches or shrinks between them (action bars by whole buttons); one that
-- cannot change that size is centred between them. With one edge linked it only moves along. Facing edges keep
-- a small gap, same-side edges line up. Links in a circle are skipped.
local LINK_GAP = 6       -- the space between linked facing edges
local LINK_EDGES = { left = 'x', right = 'x', top = 'y', bottom = 'y' }
local LINK_FACING = { left = 'right', right = 'left', top = 'bottom', bottom = 'top' }

-- the largest size a part or window may stretch to (set in the editor's right-click menu)
function getMaxSize(key)
  local all = getProfileData('maxSize')
  local m = type(all) == 'table' and all[key]
  return type(m) == 'table' and m or {}
end

function setMaxSize(key, axis, value)
  beginChange()
  local all = {}
  for k, v in pairs(getProfileData('maxSize') or {}) do all[k] = { w = v.w, h = v.h } end
  local m = all[key] or {}
  m[axis] = value
  all[key] = (m.w or m.h) and m or nil
  setProfileData('maxSize', all)
  local widget = linkTarget(key)
  if widget then widget.hudMaxHeight = m.h end
  checkOverlaps()
  scheduleEvent(refreshFrames, 150)
end

local function getLinks()
  local links = getProfileData('links')
  return type(links) == 'table' and links or {}
end

function hasLinks(key)
  local l = getLinks()[key]
  return type(l) == 'table' and next(l) ~= nil
end

-- the widget behind a link key (nil while it is hidden or closed) and its HUD part, if it is one
function linkTarget(key)
  if key == 'screen' then return root(), nil end
  for _, element in ipairs(allElements()) do
    if element.id == key then
      local widget = getWidget(element)
      if isPlaced(widget, element) then return widget, element end
      return nil
    end
  end
  local w = windowByKey(key)
  if w and w:isVisible() and w:getParent() == root() then return w, nil end
  return nil
end

-- every edge of a part or of a window heading its stack can be linked. A window hanging in a stack (or docked
-- beside another) sits where its neighbour puts it: only its bottom and right edges can be linked, and only
-- where it can change that size (Skills' bottom to the screen's bottom, say).
function isLinkable(widget, element)
  if element then return true end
  return widget:getParent() == root()
end

function isHung(widget, element)
  return not element and (widget.hudAbove ~= nil or widget.hudBeside ~= nil)
end

function linkableEdges(widget, element)
  if not isHung(widget, element) then return { left = true, right = true, top = true, bottom = true } end
  return { right = canResizeAxis(widget, nil, 'x') or nil, bottom = canResizeAxis(widget, nil, 'y') or nil }
end

local function edgePos(rect, edge)
  if edge == 'left' then return rect.x
  elseif edge == 'right' then return rect.x + rect.width
  elseif edge == 'top' then return rect.y
  end
  return rect.y + rect.height
end

function canResizeAxis(widget, element, axis)
  if element then
    if axis == 'x' then return element.w == true end
    return element.h == true
  end
  if axis == 'x' then return widget.hudResizeWidth == true end
  return widget:isResizeable() and widget:getId() ~= 'bagsWindow'
end

-- do the links of this part lead back to it along this axis?
function linkInCircle(key, axis)
  local links, seen = getLinks(), {}
  local function leadsBack(id)
    for edge, link in pairs(type(links[id]) == 'table' and links[id] or {}) do
      if LINK_EDGES[edge] == axis and type(link) == 'table' and link.to then
        if link.to == key then return true end
        if not seen[link.to] then
          seen[link.to] = true
          if leadsBack(link.to) then return true end
        end
      end
    end
    return false
  end
  return leadsBack(key)
end

-- where a link puts an edge (nil: what it is linked to is not there)
function linkedEdge(edge, link)
  if type(link) ~= 'table' or LINK_EDGES[link.edge] ~= LINK_EDGES[edge] then return nil end
  local other = linkTarget(link.to)
  if not other then return nil end
  local p = edgePos(other:getRect(), link.edge)
  local gap = 0
  if link.to == 'screen' then
    gap = tonumber(link.gap) or 0   -- a set gap to the screen's edge: that far inside
  elseif LINK_FACING[edge] == link.edge then
    gap = tonumber(link.gap) or LINK_GAP   -- a link may keep its own gap
  end
  return p + ((edge == 'left' or edge == 'top') and gap or -gap)
end

-- A gap in percent (link.pct) is a share of the free space: from the linked edge to the next part or window on the
-- other side, or the screen's edge. 50 centres the part in there at any window size.
-- wished: up to where a window linked in between ends at its max size (Bags), not at its minimum
function linkRoom(key, widget, rect, edge, pos, wished)
  local sr = root():getRect()
  local onX = LINK_EDGES[edge] == 'x'
  local axis, size, cross, crossSize = 'x', 'width', 'y', 'height'
  if not onX then axis, size, cross, crossSize = 'y', 'height', 'x', 'width' end
  local forward = edge == 'left' or edge == 'top'
  local limit = forward and sr[axis] + sr[size] or sr[axis]
  local links = getLinks()
  local function add(o)
    if o[cross] >= rect[cross] + rect[crossSize] or rect[cross] >= o[cross] + o[crossSize] then return end
    local middle = o[axis] + o[size] / 2
    if forward and middle > pos then limit = math.min(limit, o[axis] - LINK_GAP)
    elseif not forward and middle < pos then limit = math.max(limit, o[axis] + o[size] + LINK_GAP) end
  end
  -- what is linked to this part moves along with it
  local function follows(id)
    for _, link in pairs(type(links[id]) == 'table' and links[id] or {}) do
      if type(link) == 'table' and link.to == key then return true end
    end
    return false
  end
  for _, element in ipairs(allElements()) do
    local w = getWidget(element)
    if w ~= widget and element.id ~= 'fpsBox' and not RESOURCE_BARS[element.id] and isUsable(w) and not follows(element.id) then
      add(w:getRect())
    end
  end
  local stack = {}
  if widget:getParent() == root() then
    for _, w in ipairs(chainOf(widget)) do stack[w] = true end
  end
  for _, w in ipairs(freeWindows()) do
    if w ~= widget and not stack[w] and not follows(windowKey(w)) then add(w:getRect()) end
  end
  if onX then
    for _, o in ipairs(linkedRooms(wished)) do
      if not o.linkedTo[key] then add(o) end
    end
  end
  return math.max(0, forward and limit - pos or pos - limit)
end

function gapShift(link, room, length)
  local pct = tonumber(link.pct)
  return pct and math.floor(math.max(0, room - length) * pct / 100 + 0.5) or 0
end

function applyLinks()
  if not active or not profile then return end
  local links = getLinks()
  local done, busy = {}, {}
  local applyOne
  local function linkPos(edge, link)
    if type(link) ~= 'table' or LINK_EDGES[link.edge] ~= LINK_EDGES[edge] then return nil end
    if link.to ~= 'screen' then
      if busy[link.to] then return nil end -- a circle
      applyOne(link.to)
    end
    return linkedEdge(edge, link)
  end
  applyOne = function(key)
    if done[key] or busy[key] then return end
    local l = links[key]
    local widget, element = linkTarget(key)
    if type(l) ~= 'table' or not widget or widget == root() or not isLinkable(widget, element) then
      done[key] = true
      return
    end
    busy[key] = true
    local rect = widget:getRect()
    local old = { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
    if isHung(widget, element) then
      -- only its size: its top and left stay with its neighbour
      for axis, sides in pairs({ x = { 'right', 'width', 'minW' }, y = { 'bottom', 'height', 'minH' } }) do
        local b = linkPos(sides[1], l[sides[1]])
        if b and canResizeAxis(widget, nil, axis) then
          local min = axis == 'x' and (widget.hudMinWidth or 180) or 60
          local length = math.max(min, b - rect[axis])
          local max = getMaxSize(key)[axis == 'x' and 'w' or 'h']
          if max then length = math.min(length, math.max(min, max)) end
          if axis == 'x' then widget:setWidth(length) else widget:setHeight(length) end
        end
      end
      busy[key] = nil
      done[key] = true
      return
    end
    for axis, sides in pairs({ x = { 'left', 'right', 'width' }, y = { 'top', 'bottom', 'height' } }) do
      local lo, hi, size = sides[1], sides[2], sides[3]
      local a, b = linkPos(lo, l[lo]), linkPos(hi, l[hi])
      if axis == 'x' then widget.hudWidthLinked = (a and b and canResizeAxis(widget, element, axis)) and true or nil end
      if a and b then
        if canResizeAxis(widget, element, axis) then
          local length = b - a
          if element and element.bar and widget.tabBar then
            local n = getBarSize(element.bar)
            local extra = (axis == 'x' and widget:getWidth() - widget.tabBar:getWidth()) or (widget:getHeight() - widget.tabBar:getHeight())
            length = extra + math.max(2, math.floor((length - extra) / (n + 1))) * (n + 1)
          else
            local min = element and ((axis == 'x' and element.minW) or (axis == 'y' and element.minH))
              or (axis == 'x' and widget.hudMinWidth) or 180
            length = math.max(min or 40, length)
          end
          rect[axis], rect[size] = a, length
          -- no larger than its max size: it keeps to the side nearer the screen's edge (Bags beside the
          -- inventory), so on a big screen it does not float in the middle of the room its links leave
          local max = getMaxSize(key)[axis == 'x' and 'w' or 'h']
          if max and length > max then
            length = max
            rect[size] = length
            local r = root():getRect()
            local middle = axis == 'x' and (r.x + r.width / 2) or (r.y + r.height / 2)
            rect[axis] = ((a + b) / 2 > middle) and (b - length) or a
          end
          -- an upright bar keeps its bottom on its link (above the chat): the part of a button that does not fit
          -- goes to its top
          if axis == 'y' and element and element.bar then rect[axis] = b - length end
        else
          rect[axis] = math.floor((a + b - rect[size]) / 2)
        end
      elseif axis == 'x' and element and canShrink(element, widget) then
        a, b = nil, nil   -- fitPartsToSpace places these along their link
      elseif a then
        rect[axis] = a + (l[lo].pct and gapShift(l[lo], linkRoom(key, widget, rect, lo, a, true), rect[size]) or 0)
      elseif b then
        rect[axis] = b - rect[size] - (l[hi].pct and gapShift(l[hi], linkRoom(key, widget, rect, hi, b, true), rect[size]) or 0)
      end
      -- never off the screen: a part that can change this size gets shorter, any other is pushed back in
      if a or b then
        local sr = root():getRect()
        local first, last = sr[axis], sr[axis] + sr[size]
        if rect[axis] < first or rect[axis] + rect[size] > last then
          if canResizeAxis(widget, element, axis) then
            local start = math.max(first, rect[axis])
            local length = math.min(last, rect[axis] + rect[size]) - start
            if element and element.bar and widget.tabBar then
              local n = getBarSize(element.bar)
              local extra = (axis == 'x' and widget:getWidth() - widget.tabBar:getWidth()) or (widget:getHeight() - widget.tabBar:getHeight())
              length = extra + math.max(2, math.floor((length - extra) / (n + 1))) * (n + 1)
            end
            -- keep the linked end where it is
            if b and not a then start = math.min(last, rect[axis] + rect[size]) - length end
            rect[axis], rect[size] = start, length
          else
            rect[axis] = math.max(first, math.min(rect[axis], last - rect[size]))
          end
        end
      end
    end
    if rect.x ~= old.x or rect.y ~= old.y or rect.width ~= old.width or rect.height ~= old.height then
      if element then
        placeWidget(widget, element, rect)
      else
        widget:breakAnchors()
        if canResizeAxis(widget, nil, 'x') then widget:setWidth(rect.width) end
        if canResizeAxis(widget, nil, 'y') then widget:setHeight(rect.height) end
        widget:setPosition({ x = rect.x, y = rect.y })
      end
    end
    busy[key] = nil
    done[key] = true
  end
  for key in pairs(links) do applyOne(key) end
end

function linkedWindowRects()
  local list = {}
  for key, l in pairs(getLinks()) do
    local widget, element = linkTarget(key)
    if type(l) == 'table' and widget and widget ~= root() and not element then
      local rect = widget:getRect()
      -- a window linked between two side edges owns its whole column: a bar keeps out of it even while the
      -- window is short (folded Bags), so the bars keep their width
      if type(l.left) == 'table' and type(l.right) == 'table' then
        local sr = root():getRect()
        rect.y, rect.height = sr.y, sr.height
      end
      rect.linkedTo = {}
      for _, link in pairs(l) do
        if type(link) == 'table' and link.to then rect.linkedTo[link.to] = true end
      end
      table.insert(list, rect)
    end
  end
  return list
end

-- the space a part or window linked between two horizontal edges needs at least (it stretches, but not below
-- its minimum): next to the edge that does not narrow, as wide as that minimum
function linkedRooms(wished)
  local list = {}
  for key, l in pairs(getLinks()) do
    -- only something linked in between two others (left edge to a right edge, right edge to a left edge), like
    -- Bags between bar 1 and the inventory; a part that only lines up with another (status box over bar 1)
    -- needs no room of its own
    if type(l) == 'table' and type(l.left) == 'table' and type(l.right) == 'table'
        and (l.left.edge == 'right' or l.left.to == 'screen') and (l.right.edge == 'left' or l.right.to == 'screen') then
      local widget, element = linkTarget(key)
      local left, right = linkTarget(l.left.to), linkTarget(l.right.to)
      if widget and widget ~= root() and left and right then
        -- its minimum (the Bags window: its whole bag bar): the bars give up exactly that much
        local min = (element and element.minW) or widget.hudMinWidth or 180
        if wished then min = math.max(min, getMaxSize(key).w or 0) end
        local r = right:getRect()
        local re = l.right.to == 'screen' and edgePos(r, l.right.edge) or edgePos(r, l.right.edge) - LINK_GAP
        local sr = root():getRect()   -- its whole column, as in linkedWindowRects
        table.insert(list, { x = re - min - LINK_GAP, y = sr.y, width = min + LINK_GAP, height = sr.height,
                             linkedTo = { [key] = true } })
      end
    end
  end
  return list
end

local function resolveOverlaps()
  overlapEvent = nil
  if not active or not profile then return end
  if scaleChanging() then return end
  if g_ui.getDraggingWidget and g_ui.getDraggingWidget() then return end
  local tops = {}
  for _, w in ipairs(freeWindows()) do
    -- a linked window stays where its links put it
    if not (w.hudAbove and isFree(w.hudAbove)) and not hasLinks(windowKey(w)) then table.insert(tops, w) end
  end
  table.sort(tops, function(a, b)
    if a:getY() ~= b:getY() then return a:getY() < b:getY() end
    return a:getX() > b:getX()
  end)
  for i, top in ipairs(tops) do
    local r = top:getRect()
    for j = 1, i - 1 do
      for _, w in ipairs(chainOf(tops[j])) do
        if rectsOverlap(r, w:getRect()) then
          attach(top, tailOf(tops[j]))
          overlapPasses = overlapPasses + 1
          if overlapPasses < 20 then
            overlapEvent = addEvent(resolveOverlaps)
          end
          return
        end
      end
    end
  end
  if overlapPasses > 0 then saveWindows() end
  overlapPasses = 0
  fitPartsToSpace()
  applyLinks()
  fitPartsToSpace()   -- again, around the linked windows where they are now
  fitWindowsToScreen()
end

-- Small screens (a notebook): a layout made on a big screen may put a window over the action bars, the health,
-- mana and experience bars or the chat, or run a stack past the bottom edge. Each such window gets shorter so it
-- ends above them (at least FIT_MIN_HEIGHT), or else, if it heads a stack, moves up above them. Only the places
-- change; the bars and the chat stay where they are.
local FIT_MIN_HEIGHT = 70
local FIT_OBSTACLES = { topHealthBar = true, topManaBar = true, topExpBar = true, gameBottomPanel = true }
local function fitObstacles()
  local list = {}
  for _, element in ipairs(allElements()) do
    if FIT_OBSTACLES[element.id] or tostring(element.id):match('^actionbar%.') then
      local widget = getWidget(element)
      if isUsable(widget) then table.insert(list, widget:getRect()) end
    end
  end
  return list
end

function fitWindowsToScreen()
  if not active or not profile then return end
  local r = root():getRect()
  local bottom = r.y + r.height
  local obstacles = fitObstacles()
  for _, w in ipairs(freeWindows()) do
    local rect = w:getRect()
    local canShrink = w:getId() ~= 'bagsWindow'   -- the Bags window sets its own height (its rows)
    if hasLinks(windowKey(w)) then goto nextWindow end   -- its links decide where it goes
    for _, o in ipairs(obstacles) do
      if rectsOverlap(rect, o) then
        if canShrink and rect.y < o.y and o.y - 2 - rect.y >= FIT_MIN_HEIGHT then
          w:setHeight(o.y - 2 - rect.y)
        elseif not (w.hudAbove and isFree(w.hudAbove)) and not w.hudBeside and o.y - 2 - rect.height >= r.y then
          w:breakAnchors()
          w:setPosition({ x = rect.x, y = o.y - 2 - rect.height })
        end
        rect = w:getRect()
      end
    end
    if canShrink and rect.y + rect.height > bottom and bottom - rect.y >= FIT_MIN_HEIGHT then
      w:setHeight(bottom - rect.y)
    end
    ::nextWindow::
  end
end

function checkOverlaps()
  if overlapEvent or not active then return end
  overlapPasses = 0
  overlapEvent = scheduleEvent(resolveOverlaps, 50)
end

-- a window that grows or shrinks (resized, minimized, more items) may now cover the next stack
local watchedWindows = setmetatable({}, { __mode = 'k' })
local function watchWindow(window)
  if watchedWindows[window] then return end
  watchedWindows[window] = true
  local lastHeight, lastWidth = window:getHeight(), window:getWidth()
  local saveEvent = nil
  connect(window, { onGeometryChange = function()
    if window:getHeight() ~= lastHeight then
      lastHeight = window:getHeight()
      if active and window:getParent() == root() then checkOverlaps() end
    end
    -- a window widened by its resize edge (bags, chat windows) keeps that width: save once the drag settles
    if window:getWidth() ~= lastWidth then
      lastWidth = window:getWidth()
      if active and window.hudResizeWidth and window:getParent() == root() and not saveEvent then
        saveEvent = scheduleEvent(function() saveEvent = nil saveWindows() end, 500)
      end
    end
  end })
end

-- UIMiniWindow: a window was set up, opened or closed
function onWindowSetup(window)
  if not active or not profile or window.hudSkip then return end
  if not window:isExplicitlyVisible() then return end
  local parent = window:getParent()
  if parent and parent:getClassName() == 'UIMiniWindowContainer' then
    adoptWindow(window)
  elseif parent == root() then
    -- another window with the same key is open (a second corpse): go below the last of them
    local same = nil
    if window.hudKey then
      for _, w in ipairs(freeWindows()) do
        if w ~= window and windowKey(w) == window.hudKey then same = w end
      end
    end
    if same then
      if window.hudAbove then unhang(window) end
      local last = same
      for _, c in ipairs(chainOf(topOf(same))) do
        if c ~= window and windowKey(c) == window.hudKey then last = c end
      end
      attach(window, last)
    elseif not placeWindow(window) then
      defaultWindowPlace(window)
    end
  end
  watchWindow(window)
  checkOverlaps()
end

function onWindowVisibility(window, visible)
  if not active or not profile or not g_game.isOnline() then return end
  if visible then
    onWindowSetup(window)
    saveWindows()
  elseif window:getParent() == root() then
    -- closed: the window below moves up into its place, windows beside it stay where they are; its own place
    -- stays saved
    for _, b in ipairs(besideOf(window)) do undock(b) end
    unhang(window)
    saveWindows()
  end
end

-- UIMiniWindow: dragging starts; a window in a stack comes out of it (a stack's top takes it along)
function onWindowDragStart(window)
  if not active or window:getParent() ~= root() then return end
  if window.hudAbove then unhang(window) end
  undock(window)
end

-- dropped: stick to the window whose bottom edge it was dropped on (or let one stick below it)
local function stickWindow(window)
  local wr = window:getRect()
  local chain = dockGroup(window)   -- its stack and what is docked beside it: never stick to those
  local tail = tailOf(window)
  local tr = tail:getRect()
  for _, other in ipairs(freeWindows()) do
    if not chain[other] then
      local o = other:getRect()
      if math.abs(wr.x - o.x) <= MAGNET then
        if math.abs(wr.y - (o.y + o.height)) <= MAGNET then
          attach(window, other)
          return
        elseif not other.hudAbove and math.abs((tr.y + tr.height) - o.y) <= MAGNET then
          attach(other, tail)
          return
        end
      end
      -- the sides touching anywhere along their height: dock beside it, keeping the height offset (level top or
      -- bottom edges snap)
      if wr.y < o.y + o.height and o.y < wr.y + wr.height then
        local offset = wr.y - o.y
        if math.abs(offset) <= SIDE_EDGE_SNAP then
          offset = 0
        elseif math.abs((wr.y + wr.height) - (o.y + o.height)) <= SIDE_EDGE_SNAP then
          offset = o.height - wr.height
        end
        if math.abs(wr.x - (o.x + o.width)) <= MAGNET + SIDE_GAP and dockBeside(window, other, 'right', offset) then
          return
        elseif math.abs((wr.x + wr.width) - o.x) <= MAGNET + SIDE_GAP and dockBeside(window, other, 'left', offset) then
          return
        end
      end
    end
  end
end

function onWindowMoved(window)
  if not active or not profile or not isHudView() then return end
  if window:getParent() == root() and not window.hudAbove and not window.hudBeside then stickWindow(window) end
  saveWindows()
end

-- the windows of a stack are dragged with it: they snap as one, so leave them out of the edges
function windowChain(window)
  local set = {}
  if window and window:getParent() == root() then
    set = dockGroup(topOf(window))   -- with the windows docked beside them
  end
  return set
end

function onGameEnd()
  openedThisLogin = false
  setEditMode(false)
  hideSmallHint()
  smallHintShown = false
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
  -- no status bar at the top: health, mana and experience are HUD parts at the bottom
  local topBar = root():getChildById('gameTopBar')
  if topBar then topBar:hide() end
  for _, element in ipairs(allElements()) do
    if element.activate then element.activate() end
    local widget = getWidget(element)
    if widget then
      local rect = widget:getRect()
      keepFree(element, widget)
      widget:breakAnchors()
      widget:setMarginTop(0)
      widget:setMarginLeft(0)
      if saved[element.id] then
        rect = fromSaved(saved[element.id], widget, element)
      elseif defaults[element.id] and not RESOURCE_BARS[element.id] then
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
      -- action bars hold whole buttons, never a cut-off one
      if element.bar and widget.tabBar then
        local size = getBarSize(element.bar)
        if widget.vertical then
          rect.height = fitBarLength(widget, size, rect.height)
        else
          rect.width = fitBarLength(widget, size, rect.width)
        end
      end
      placeWidget(widget, element, rect)
    end
  end
  if not active then
    active = true
    if editButton then editButton:show() end
    connect(root(), { onGeometryChange = onRootResize })
    modules.game_healthinfo.updateTopBarsVisible()  -- the classic view may have hidden them
  end
  adoptAllWindows()
  for _, window in ipairs(freeWindows()) do
    placeWindow(window)
    watchWindow(window)
  end
  saveWindows()
  checkOverlaps()
  if editLayer then refreshFrames() end
  checkSmallWindow()
  -- the layout's windows are open at every login (untick "Open with this layout" in the editor to keep one shut)
  if not openedThisLogin then
    openedThisLogin = true
    openLayoutWindows()
  end
end

function onRootResize()
  if not active then return end
  -- the HUD scale is about to change with this window size: the interface gets its real size in a moment
  -- (placing everything now, for the old scale, would squeeze windows into stacks)
  if scaleChanging() then return end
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
  -- fit and link at once, in this same frame: a resize never shows a step in between
  fitPartsToSpace()
  applyLinks()
  fitPartsToSpace()   -- again, around the linked windows where they are now
  fitWindowsToScreen()
  checkOverlaps()
  if editLayer then refreshFrames() end
  checkSmallWindow()
end

-- back to the anchored classic layout
function restore()
  hideSmallHint()
  if not active then return end
  active = false
  if editButton then editButton:hide() end
  disconnect(root(), { onGeometryChange = onRootResize })
  returnWindows()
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
  local topBar = panel:getChildById('gameTopBar')
  if topBar then topBar:show() end
  for _, element in ipairs(allElements()) do
    if element.restore and getWidget(element) then element.restore() end
  end
  if modules.game_topbar and modules.game_topbar.show then modules.game_topbar.show() end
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
  local old = layout[element.id]
  local place = toSaved(widget:getRect())
  -- only moved (still its narrowed width): it keeps its full width, and narrows again where it lands
  if widget.hudFitWidth and widget:getWidth() == widget.hudFitWidth and old and tonumber(old.w) and old.w > place.w then
    if place.ax == 'right' then place.x = place.x - (old.w - place.w) end
    place.w = old.w
  end
  layout[element.id] = place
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

function currentState()
  return {
    layout = copy(loadSaved()), bars = copy(getProfileData('bars')), options = copy(getProfileData('options')),
    pinned = copy(getProfileData('pinned')), hidden = copy(getProfileData('hidden')), windows = copy(getProfileData('windows')),
    links = copy(getProfileData('links')), open = copy(getProfileData('open')), parts = copy(getProfileData('parts')),
    maxSize = copy(getProfileData('maxSize'))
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
  profile.links = state.links
  profile.open = state.open
  profile.parts = state.parts
  profile.maxSize = state.maxSize
  saveProfile()
  for key, m in pairs(type(state.maxSize) == 'table' and state.maxSize or {}) do
    local w = linkTarget(key)
    if w then w.hudMaxHeight = m.h end
  end
  applyProfileOptions()
  applyHidden()
  defaults = {}
  if modules.game_actionbar and modules.game_actionbar.reload then
    modules.game_actionbar.reload()
  end
  apply()
  updateToolbar()
  openLayoutWindows()
  applyPartOptions()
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
                  fw = s.fw == true or nil, fh = s.fh == true or nil, under = cleanId(s.under) and s.under or nil,
                  beside = cleanId(s.beside) and s.beside or nil,
                  side = (s.side == 'left' or s.side == 'right') and s.side or nil,
                  offset = s.beside and cleanNumber(s.offset) or nil,
                  rows = cleanNumber(s.rows) and math.max(1, math.min(100, cleanNumber(s.rows))) or nil }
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

-- maxSize = { [key] = { w = px, h = px } }
local function cleanMaxSizes(t)
  local out, count = {}, 0
  if type(t) ~= 'table' then return out end
  for id, v in pairs(t) do
    if count >= 200 then break end
    if cleanId(id) and type(v) == 'table' then
      local w, h = tonumber(v.w), tonumber(v.h)
      local e = {}
      if w and w >= 60 and w <= 4000 then e.w = math.floor(w) end
      if h and h >= 40 and h <= 4000 then e.h = math.floor(h) end
      if e.w or e.h then out[id] = e count = count + 1 end
    end
  end
  return out
end

local function cleanLinks(t)
  local out, count = {}, 0
  if type(t) ~= 'table' then return out end
  for id, l in pairs(t) do
    if count >= 200 then break end
    if cleanId(id) and type(l) == 'table' then
      local edges = {}
      for edge, axis in pairs(LINK_EDGES) do
        local link = l[edge]
        if type(link) == 'table' and LINK_EDGES[link.edge] == axis and link.to ~= id
            and (link.to == 'screen' or cleanId(link.to)) then
          local gap, pct = cleanNumber(link.gap), cleanNumber(link.pct)
          edges[edge] = { to = link.to, edge = link.edge, gap = gap and math.max(0, math.min(100, gap)) or nil,
                          pct = pct and math.max(0, math.min(100, pct)) or nil }
        end
      end
      if next(edges) then
        out[id] = edges
        count = count + 1
      end
    end
  end
  return out
end

-- settings of single parts (the status messages' alignment): short words only
function cleanPartOptions(t)
  local out, count = {}, 0
  if type(t) ~= 'table' then return out end
  for id, o in pairs(t) do
    if count >= 100 then break end
    if cleanId(id) and type(o) == 'table' then
      local clean = {}
      for key, value in pairs(o) do
        if type(key) == 'string' and key:match('^%a+$') and #key <= 20 and type(value) == 'string'
            and value:match('^%a+$') and #value <= 12 then
          clean[key] = value
        end
      end
      out[id] = clean
      count = count + 1
    end
  end
  return out
end

local function cleanState(data)
  if type(data) ~= 'table' then return nil end
  local state = { layout = cleanPlaces(data.layout), windows = cleanPlaces(data.windows),
                  pinned = cleanFlags(data.pinned), hidden = cleanFlags(data.hidden), links = cleanLinks(data.links),
                  open = cleanFlags(data.open), parts = cleanPartOptions(data.parts), maxSize = cleanMaxSizes(data.maxSize) }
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

function decodeState(text)
  if type(text) ~= 'string' or #text == 0 or #text > 65536 then return nil end
  local ok, data = pcall(function() return json.decode(text) end)
  if not ok or type(data) ~= 'table' then return nil end
  -- any other JSON would load as an empty layout
  if type(data.layout) ~= 'table' and type(data.windows) ~= 'table' and type(data.bars) ~= 'table' then return nil end
  return cleanState(data)
end

local function message(text)
  modules.game_textmessage.displayFailureMessage(text)
end

function loadState(state, what)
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

function savedLayoutNames()
  local names = {}
  if not g_resources.directoryExists(LAYOUT_DIR) then return names end
  for _, file in ipairs(g_resources.listDirectoryFiles(LAYOUT_DIR)) do
    local name = file:match('^(.+)%.json$')
    if name then table.insert(names, name) end
  end
  table.sort(names)
  return names
end

function readLayout(name)
  local path = layoutPath(name)
  return g_resources.fileExists(path) and decodeState(g_resources.readFileContents(path)) or nil
end

function cleanLayoutName(name)
  return (tostring(name or ''):gsub('[^%w %-_]', ''):gsub('^%s+', ''):sub(1, 24):gsub('%s+$', ''))
end

-- state: the layout to save, this one if left out
function saveLayoutAs(name, state)
  name = cleanLayoutName(name)
  if name == '' then
    message(tr('Please give the layout a name (letters, digits, spaces, - and _).'))
    return
  end
  if not g_resources.directoryExists(LAYOUT_DIR) then g_resources.makeDir(LAYOUT_DIR) end
  g_resources.writeFileContents(layoutPath(name), json.encode(state or currentState(), 2))
  modules.game_textmessage.displayStatusMessage(tr('HUD layout "%s" saved.', name))
end

function loadLayout(name)
  loadState(readLayout(name), tr('HUD layout "%s" loaded.', name))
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

function exportLayout(state)
  g_window.setClipboardText(json.encode(state or currentState()))
  modules.game_textmessage.displayStatusMessage(tr('HUD layout copied to the clipboard.'))
end

-- sharing by file: every saved layout is one .json file in this folder. Players send that file to others, who
-- drop it in their own folder; it then shows under Load and Import (checked and cleaned like a pasted layout)
function openLayoutFolder()
  if not g_resources.directoryExists(LAYOUT_DIR) then g_resources.makeDir(LAYOUT_DIR) end
  local dir = g_resources.getWriteDir() .. LAYOUT_DIR:sub(2)
  g_platform.openDir(dir)
  modules.game_textmessage.displayStatusMessage(tr('Send a layout file to share it; put one you got here, then pick it under Import.'))
end

-- The default HUD (default_layout.json, made with "Layouts > Save as" and trimmed): the right column (minimap,
-- health, inventory, skills), VIP list and buttons top left, battle list top right, the Bags window bottom right
-- with the potion belt beside it, bars 1-2 at the bottom and bar 4 upright on the left. Parts it does not name
-- take the computed default places.
local DEFAULT_LAYOUT = '/modules/game_hudlayout/default_layout.json'
function defaultLayoutState()
  if not g_resources.fileExists(DEFAULT_LAYOUT) then return {} end
  return decodeState(g_resources.readFileContents(DEFAULT_LAYOUT)) or {}
end

-- back to the default HUD: default places and the default set of action bars; the player's options stay
function reset()
  beginChange()
  local state = defaultLayoutState()
  local options = copy(getProfileData('options')) or {}
  options.topBar, options.topHealtManaBar = true, true
  state.options = options
  applyState(state)
end

-- settings a part offers in its editor menu (element.options = { { key, title, choices = { { value, text } },
-- default } }); the part applies them in element.applyOptions
function getPartOption(id, key, default)
  local parts = getProfileData('parts')
  local o = type(parts) == 'table' and parts[id]
  local value = type(o) == 'table' and o[key]
  if value == nil then return default end
  return value
end

function setPartOption(id, key, value)
  beginChange()
  local parts = copy(getProfileData('parts')) or {}
  parts[id] = parts[id] or {}
  parts[id][key] = value
  setProfileData('parts', parts)
  applyPartOptions()
end

function applyPartOptions()
  for _, element in ipairs(allElements()) do
    if element.applyOptions then pcall(element.applyOptions) end
  end
end

-- "Open with this layout" (window menu in the editor): these windows open whenever the layout is put in
-- place (a new profile, Reset, a loaded layout). Windows with a top menu button open through their module,
-- so the button lights up too.
local WINDOW_MODULES = { vipWindow = 'game_viplist', skillWindow = 'game_skills', bagsWindow = 'game_bags',
                         battleWindow = 'game_battle', minimapWindow = 'game_minimap', inventoryWindow = 'game_inventory',
                         healthInfoWindow = 'game_healthinfo', analyzerWindow = 'game_analyzer' }
function openLayoutWindows()
  if not g_game.isOnline() then return end
  local open = getProfileData('open')
  if type(open) ~= 'table' then return end
  for key in pairs(open) do
    local window = rootWidget:recursiveGetChildById(key)
    if window and not window:isVisible() then
      local module = modules[WINDOW_MODULES[key] or '']
      if module and module.toggle then module.toggle() elseif window.open then window:open() end
    end
  end
end

function setOpenWithLayout(key, on)
  beginChange()
  local open = copy(getProfileData('open')) or {}
  open[key] = on or nil
  setProfileData('open', open)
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

-- a bar holds whole buttons only: each button takes size + 1 pixels (its 1px margin),
-- the rest of the bar (scroll and lock buttons) stays the same
function fitBarLength(bar, size, length)
  local tab = bar.tabBar
  if not tab then return length end
  local extra = bar.vertical and (bar:getHeight() - tab:getHeight()) or (bar:getWidth() - tab:getWidth())
  local count = math.max(2, math.floor((length - extra) / (size + 1) + 0.5))
  return extra + count * (size + 1)
end

-- thickness of a bar with buttons of this size (see game_actionbar setupActionBar)
local function barThickness(bar, size)
  return bar.vertical and size + 1 or size + 4
end

local function nearestBarSize(thickness, vertical)
  local best = BAR_SIZES[1]
  for _, s in ipairs(BAR_SIZES) do
    local t = vertical and s + 1 or s + 4
    if math.abs(t - thickness) < math.abs((vertical and best + 1 or best + 4) - thickness) then best = s end
  end
  return best
end

-- keepLength: the bar already has its new length (resized with the grip)
function setBarSize(n, size, keepLength)
  if not keepLength then
    beginChange()
    -- keep the number of buttons: the bar grows or shrinks with its buttons
    local element = findElement('actionbar.' .. n)
    local bar = element and getWidget(element)
    if bar and bar.tabBar then
      local old = getBarSize(n)
      local tab = bar.tabBar
      local extra = bar.vertical and (bar:getHeight() - tab:getHeight()) or (bar:getWidth() - tab:getWidth())
      local count = math.max(2, math.floor((bar.vertical and tab:getHeight() or tab:getWidth()) / (old + 1) + 0.5))
      if bar.vertical then
        bar:setHeight(extra + count * (size + 1))
        bar:setWidth(barThickness(bar, size))
      else
        bar:setWidth(extra + count * (size + 1))
        bar:setHeight(barThickness(bar, size))
      end
      savePart(element, bar)
    end
  end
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
  local target = frame and frame.target or nil
  local changed = target ~= selectedTarget
  selectedTarget = target
  -- the selected part shows its edge handles
  if changed then addEvent(refreshFrames) end
end

-- edge links in the editor: click an edge handle, then the edge it should stick to --------------

local linking = nil        -- { key, edge } while the editor waits for the edge to link to
local screenHandles = {}
local EDGE_NAMES = { left = 'left edge', right = 'right edge', top = 'top edge', bottom = 'bottom edge' }

local function linkName(key)
  if key == 'screen' then return tr('the screen') end
  local widget, element = linkTarget(key)
  if element then return tr(element.name) end
  if widget and widget.getText and widget:getText() ~= '' then return widget:getText() end
  return key
end

local function edgeText(key, edge)
  return tr('the %s of %s', tr(EDGE_NAMES[edge]), linkName(key))
end

local function setLink(key, edge, link)
  beginChange()
  local links = copy(getLinks()) or {}
  links[key] = links[key] or {}
  links[key][edge] = link
  if not next(links[key]) then links[key] = nil end
  setProfileData('links', links)
  checkOverlaps()
  scheduleEvent(refreshFrames, 150)
end

function removeLinks(key)
  beginChange()
  local links = copy(getLinks()) or {}
  links[key] = nil
  setProfileData('links', links)
  checkOverlaps()
  scheduleEvent(refreshFrames, 150)
end

local function onHandleClick(key, edge)
  local status = modules.game_textmessage.displayStatusMessage
  if linking then
    local from = linking
    linking = nil
    if from.key ~= key and LINK_EDGES[from.edge] == LINK_EDGES[edge] then
      setLink(from.key, from.edge, { to = key, edge = edge })
      status(tr('Linked %s to %s.', edgeText(from.key, from.edge), edgeText(key, edge)))
    else
      addEvent(refreshFrames)
    end
    return
  end
  local l = getLinks()[key]
  if l and l[edge] then
    setLink(key, edge, nil)
    status(tr('Removed the link of %s.', edgeText(key, edge)))
    return
  end
  linking = { key = key, edge = edge }
  status(tr('Now click the edge to link %s to: of a part, a window or the screen (Esc cancels).', edgeText(key, edge)))
  addEvent(refreshFrames)
end

function cancelLinking()
  if not linking then return false end
  linking = nil
  refreshFrames()
  return true
end

-- the space a link keeps between facing edges
function showGapMenu(key, edge, link, mousePos)
  local menu = g_ui.createWidget('PopupMenu')
  menu:setGameMenu(true)
  local current = tonumber(link.gap) or LINK_GAP
  for _, gap in ipairs({ 0, 2, 6, 10, 16, 24, 32 }) do
    menu:addOption(menuCheck(not link.pct and current == gap, tr('Gap: %d px', gap)), function()
      setLink(key, edge, { to = link.to, edge = link.edge, gap = gap ~= LINK_GAP and gap or nil })
    end)
  end
  -- a share of the free space; not with both opposite edges linked (it stretches) or edges that line up
  local other = (getLinks()[key] or {})[LINK_FACING[edge]]
  if not other and link.to ~= 'screen' and LINK_FACING[edge] == link.edge then
    menu:addSeparator()
    for pct = 10, 90, 10 do
      local text = pct == 50 and tr('Gap: 50%% of the free space (centred)') or tr('Gap: %d%% of the free space', pct)
      menu:addOption(menuCheck(link.pct == pct, text), function()
        setLink(key, edge, { to = link.to, edge = link.edge, pct = pct })
      end)
    end
  end
  menu:addSeparator()
  menu:addOption(tr('Remove the link'), function() setLink(key, edge, nil) end)
  menu:display(mousePos)
end

-- a handle in the middle of an edge (inside the part, so all of it can be clicked)
local linkHandles = {}
local function makeHandle(frame, key, edge)
  -- in the edit layer above every frame (a neighbour's frame never covers it), centred on the edge
  local vertical = edge == 'left' or edge == 'right'
  local layer = frame:getParent()
  if not frame:getId() or frame:getId() == '' or not frame:getId():find('^hudFrame') then
    frame:setId('hudFrame' .. tostring(#frames + 1) .. '_' .. tostring(math.random(100000)))
  end
  local handle = g_ui.createWidget(vertical and 'HudLinkHandleV' or 'HudLinkHandleH', layer)
  local id = frame:getId()
  if vertical then
    local side = edge == 'left' and AnchorLeft or AnchorRight
    handle:addAnchor(AnchorHorizontalCenter, id, side)
    handle:addAnchor(AnchorVerticalCenter, id, AnchorVerticalCenter)
    -- the screen's edges: just inside it
    if key == 'screen' then
      if edge == 'left' then handle:setMarginLeft(5) else handle:setMarginRight(5) end
    end
  else
    local side = edge == 'top' and AnchorTop or AnchorBottom
    handle:addAnchor(AnchorVerticalCenter, id, side)
    handle:addAnchor(AnchorHorizontalCenter, id, AnchorHorizontalCenter)
    if key == 'screen' then
      if edge == 'top' then handle:setMarginTop(5) else handle:setMarginBottom(5) end
    end
  end
  table.insert(linkHandles, handle)
  handle.onClick = function() onHandleClick(key, edge) return true end
  return handle
end

local function addLinkHandles(frame, key)
  local links = (key ~= 'screen' and getLinks()[key]) or {}
  local widget, element = linkTarget(key)
  local own = widget and linkableEdges(widget, element) or {}
  for edge, axis in pairs(LINK_EDGES) do
    local link = links[edge]
    local isSource = linking and linking.key == key and linking.edge == edge
    local isChoice = linking and linking.key ~= key and LINK_EDGES[linking.edge] == axis
    local show = link or isSource or isChoice or (not linking and frame.target == selectedTarget and own[edge])
    if show then
      local handle = makeHandle(frame, key, edge)
      handle:setOn(link ~= nil or isSource)
      if isChoice then
        handle:setTooltip(tr('Link to %s', edgeText(key, edge)))
      elseif isSource then
        handle:setTooltip(tr('Click again to cancel'))
      elseif link then
        local gap = link.pct and tr('%d%% of the free space', link.pct) or tr('%d px', tonumber(link.gap) or LINK_GAP)
        handle:setTooltip(tr('Linked to %s (gap %s).\nClick to remove the link, right-click to set the gap.',
          edgeText(link.to, link.edge), gap))
      else
        handle:setTooltip(tr('Link this edge: click here, then click the edge it should stick to.\nBoth opposite edges linked: it stretches between them.'))
      end
      if link then
        handle.onMouseRelease = function(self, mousePos, button)
          if button ~= MouseRightButton then return false end
          showGapMenu(key, edge, link, mousePos)
          return true
        end
        -- the linked edge is drawn in gold
        local line = g_ui.createWidget('HudLinkEdge', frame)
        local vertical = axis == 'x'
        line:addAnchor(vertical and AnchorTop or AnchorLeft, 'parent', vertical and AnchorTop or AnchorLeft)
        line:addAnchor(vertical and AnchorBottom or AnchorRight, 'parent', vertical and AnchorBottom or AnchorRight)
        local side = ({ left = AnchorLeft, right = AnchorRight, top = AnchorTop, bottom = AnchorBottom })[edge]
        line:addAnchor(side, 'parent', side)
        if vertical then line:setWidth(2) else line:setHeight(2) end
        handle:raise()
      end
    end
  end
end

-- while linking, the screen's edges can be picked too
local function makeScreenHandles()
  for _, h in ipairs(screenHandles) do h:destroy() end
  screenHandles = {}
  if not linking or not editLayer then return end
  local holder = g_ui.createWidget('UIWidget', editLayer)
  holder:setPhantom(true)
  holder:setRect(root():getRect())
  table.insert(screenHandles, holder)
  for edge, axis in pairs(LINK_EDGES) do
    if axis == LINK_EDGES[linking.edge] then
      local handle = makeHandle(holder, 'screen', edge)
      table.insert(screenHandles, handle)
      handle:setTooltip(tr('Link to %s', edgeText('screen', edge)))
    end
  end
end

local function makeFrame(target, o)
  local frame = g_ui.createWidget('HudEditFrame', editLayer)
  frame.target = target
  frame.pinned = o.pinned == true
  frame.onDone = o.onDone
  frame.fillMenu = o.menu
  frame.label = g_ui.createWidget('HudEditName', editLayer)
  frame.fullName = frame.pinned and (tr(o.name) .. ' (' .. tr('pinned') .. ')') or tr(o.name)
  frame.shortName = o.shortName
  frame.label:setText(frame.fullName)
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
    if o.onStart then o.onStart(target) end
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

  if (o.w or o.h or o.bar) and not frame.pinned then
    local grip = g_ui.createWidget('HudResizeGrip', frame)
    grip:setTooltip(o.bar and tr('Drag to resize: along the bar adds or removes buttons, across it picks the button size') or tr('Drag to resize'))
    grip.onDragEnter = function(self, mousePos)
      local r = target:getRect()
      self.ref = { x = r.x + r.width - mousePos.x, y = r.y + r.height - mousePos.y }
      if o.bar then self.barSize = getBarSize(o.bar) end
      beginChange()
      return true
    end
    grip.onDragMove = function(self, mousePos)
      local r = target:getRect()
      local right = mousePos.x + self.ref.x
      local bottom = mousePos.y + self.ref.y
      if o.bar then
        -- whole buttons along the bar; across it one of the three button sizes
        local vertical = target.vertical
        local size = nearestBarSize(vertical and right - r.x or bottom - r.y, vertical)
        self.barSize = size
        local length = fitBarLength(target, size, vertical and bottom - r.y or right - r.x)
        if vertical then
          target:setHeight(length)
          target:setWidth(barThickness(target, size))
        else
          target:setWidth(length)
          target:setHeight(barThickness(target, size))
        end
        syncFrame(frame)
        return true
      end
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
      if o.bar and self.barSize and self.barSize ~= getBarSize(o.bar) then
        setBarSize(o.bar, self.barSize, true)
      end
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
  -- a label inside a narrow part goes below its stacked buttons
  frame.narrow = narrow
  frame.topInset = narrow and (#list * 18 + 2) or 0
  if target == selectedTarget then frame:setChecked(true) end
  if o.linkKey then addLinkHandles(frame, o.linkKey) end
  table.insert(frames, frame)
  return frame
end

local function overlaps(a, b)
  return a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height
end

-- the name of a part sits just above it, so it does not hide small parts. Where that spot
-- covers another part or name (stacked or side-by-side bars), it goes inside the part, in
-- its short form when the full name does not fit.
local function placeLabel(frame)
  local label = frame.label
  if not label then return end
  local rect = frame.target:getRect()
  local rr = root():getRect()
  local function free(c, inside)
    if c.y < rr.y or c.x + c.width > rr.x + rr.width then return false end
    for _, f in ipairs(frames) do
      if f ~= frame and f.target and not f.target:isDestroyed() then
        if not inside and overlaps(c, f.target:getRect()) then return false end
        if f.labelRect and overlaps(c, f.labelRect) then return false end
      end
    end
    return true
  end
  local function inside(text)
    label:setText(text)
    local w, h = label:getWidth(), label:getHeight()
    -- wide parts: bottom left, clear of the resize grip; narrow ones: below their buttons
    local room = frame.narrow and rect.width - 2 or rect.width - 18
    local y = frame.narrow and rect.y + frame.topInset or rect.y + rect.height - h - 1
    if w > room or y + h > rect.y + rect.height then return nil end
    return { x = rect.x + 1, y = y, width = w, height = h }
  end
  label:setText(frame.fullName)
  local above = { x = rect.x + 2, y = rect.y - label:getHeight() - 1, width = label:getWidth(), height = label:getHeight() }
  local c = free(above, false) and above
  if not c then
    c = inside(frame.fullName)
    if c and not free(c, true) then c = nil end
  end
  if not c and frame.shortName then
    c = inside(frame.shortName)
  end
  if not c then
    label:setText(frame.fullName)
    c = above
    if c.y < rr.y then c.y = rect.y + 2 end
  end
  label:setPosition({ x = c.x, y = c.y })
  frame.labelRect = c
end

-- the frame covers its part
function syncFrame(frame)
  frame:setRect(frame.target:getRect())
  frame.labelRect = nil
  placeLabel(frame)
end

local function destroyFrames()
  for _, f in ipairs(frames) do
    if f.label then f.label:destroy() end
    f:destroy()
  end
  frames = {}
  for _, h in ipairs(screenHandles) do h:destroy() end
  screenHandles = {}
  for _, h in ipairs(linkHandles) do if not h:isDestroyed() then h:destroy() end end
  linkHandles = {}
end

local function partMenu(element)
  return function(menu)
    local pinned = isPinned(element.id)
    menu:addOption(pinned and tr('Unpin') or tr('Pin in place'), function() setPinned(element.id, not pinned) end)
    menu:addOption(tr('Back to the default place'), function() resetPart(element.id) end, nil, pinned)
    if hasLinks(element.id) then
      menu:addOption(tr('Remove its edge links'), function() removeLinks(element.id) end)
    end
    if element.w or element.h then addMaxSizeOptions(menu, element.id) end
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
    for _, option in ipairs(element.options or {}) do
      menu:addSeparator()
      local current = getPartOption(element.id, option.key, option.default)
      for _, choice in ipairs(option.choices) do
        menu:addOption(menuCheck(current == choice[1], tr(option.title) .. ': ' .. tr(choice[2])),
          function() setPartOption(element.id, option.key, choice[1]) end)
      end
    end
    if canHide(element) and not element.actions then
      menu:addSeparator()
      menu:addOption(tr('Hide'), function() setPartShown(element.id, false) end)
    end
  end
end

-- "Max width" / "Max height": how far a linked part or window may stretch
local MAX_CHOICES = { w = { 0, 240, 300, 330, 400, 500, 640 }, h = { 0, 200, 300, 400, 520, 640, 800 } }
function addMaxSizeOptions(menu, key)
  local m = getMaxSize(key)
  menu:addSeparator()
  for _, axis in ipairs({ 'w', 'h' }) do
    local label = axis == 'w' and tr('Max width') or tr('Max height')
    for _, v in ipairs(MAX_CHOICES[axis]) do
      local text = v == 0 and (label .. ': ' .. tr('none')) or (label .. ': ' .. v .. ' px')
      menu:addOption(menuCheck((m[axis] or 0) == v, text), function() setMaxSize(key, axis, v > 0 and v or nil) end)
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
    if hasLinks(windowKey(window)) then
      menu:addOption(tr('Remove its edge links'), function() removeLinks(windowKey(window)) end)
    end
    local key = windowKey(window)
    local open = getProfileData('open')
    local isOpen = type(open) == 'table' and open[key] == true
    menu:addOption(menuCheck(isOpen, tr('Open with this layout')), function() setOpenWithLayout(key, not isOpen) end)
    addMaxSizeOptions(menu, key)
    -- windows that show a set number of rows (the Bags slots)
    if window.onHudSlotRows then
      menu:addSeparator()
      local current = window.hudSlotRows
      for _, rows in ipairs({ 0, 4, 6, 8, 10, 12, 16 }) do
        local text = rows == 0 and tr('All slot rows') or tr('%d slot rows', rows)
        menu:addOption(menuCheck((current or 0) == rows, text), function()
          beginChange()
          window.onHudSlotRows(rows > 0 and rows or nil)
          scheduleEvent(function() onWindowMoved(window) refreshFrames() end, 150)
        end)
      end
    end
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
        bar = element.bar, shortName = element.shortName or (element.bar and tostring(element.bar)),
        pinned = isPinned(element.id), actions = element.actions, menu = partMenu(element), linkKey = element.id,
        onDone = function(w)
          savePart(element, w)
          -- its links (and the parts linked to it) put it right again
          checkOverlaps()
          scheduleEvent(function() for _, f in ipairs(frames) do if not f:isDestroyed() then syncFrame(f) end end end, 120)
        end })
    end
  end
  -- free mini-windows: pinned is the lock of the window
  for _, child in ipairs(freeWindows()) do
    local name = child:getText()
    if not name or name == '' then name = child:getId() end
    -- mini-windows keep their width (except chat windows)
    makeFrame(child, { name = name, w = child.hudResizeWidth == true, h = child:isResizeable(), minW = 180, minH = 60,
      pinned = child:getSettings('locked') == true, menu = windowMenu(child),
      linkKey = isLinkable(child) and windowKey(child) or nil,
      onStart = function(w) onWindowDragStart(w) end,
      onDone = function(w)
        onWindowMoved(w)
        checkOverlaps()
        if w.onHudResized then w.onHudResized() end
        -- windows stacked below moved along
        scheduleEvent(function() for _, f in ipairs(frames) do if not f:isDestroyed() then syncFrame(f) end end end, 120)
      end })
  end
  makeScreenHandles()
  for _, h in ipairs(linkHandles) do h:raise() end
  -- names again now that every frame exists, so they can avoid each other
  for _, f in ipairs(frames) do f.labelRect = nil end
  for _, f in ipairs(frames) do placeLabel(f) end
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
  menu:addOption(tr('Save this layout as...'), showExport)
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
  menu:addSeparator()
  menu:addOption(tr('Open layouts folder (share files)'), openLayoutFolder)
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
    initToolbar()
    applyGrid()
    for key, d in pairs({ Up = { 0, -1 }, Down = { 0, 1 }, Left = { -1, 0 }, Right = { 1, 0 } }) do
      g_keyboard.bindKeyPress(key, function() nudge(d[1], d[2]) return true end, editLayer)
      g_keyboard.bindKeyPress('Shift+' .. key, function() nudge(d[1], d[2], true) return true end, editLayer)
      -- the arrow keys only nudge here: keep them from walking the character
      g_keyboard.bindKeyDown(key, function() return true end, editLayer)
      g_keyboard.bindKeyDown('Shift+' .. key, function() return true end, editLayer)
    end
    g_keyboard.bindKeyDown('Ctrl+Z', function() undo() return true end, editLayer)
    g_keyboard.bindKeyDown('Escape', function()
      if not cancelLinking() then setEditMode(false) end
      return true
    end, editLayer)
    editLayer:focus()
    -- the editor shows exactly what the game shows, so leaving it moves nothing
    resolveOverlaps()
    refreshFrames()
  else
    if not editLayer then return end
    linking = nil
    destroyFrames()
    editLayer:destroy()
    editLayer = nil
    hideShareWindow()
    checkOverlaps()
    history = {}
    editStart = nil
    selectedTarget = nil
  end
end

function toggleEditMode()
  setEditMode(editLayer == nil)
end

-- the keys of the editor (Ctrl+Z, arrows) work again after one of its windows closed
function focusEditor()
  if editLayer then editLayer:focus() end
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

-- the toolbar can be dragged out of the way; its place is kept as a share of the free room, so it fits every window size
local function moveToolbar(toolbar, x, y)
  local rect = clampRect({ x = x, y = y, width = toolbar:getWidth(), height = toolbar:getHeight() })
  toolbar:breakAnchors()
  toolbar:setPosition({ x = rect.x, y = rect.y })
end

function initToolbar()
  local toolbar = editLayer:getChildById('toolbar')
  local area = root():getRect()
  local freeX, freeY = area.width - toolbar:getWidth(), area.height - toolbar:getHeight()

  toolbar.onDragEnter = function(self, mousePos)
    local p = self:getPosition()
    self.ref = { x = mousePos.x - p.x, y = mousePos.y - p.y }
    return true
  end
  toolbar.onDragMove = function(self, mousePos)
    moveToolbar(self, mousePos.x - self.ref.x, mousePos.y - self.ref.y)
    return true
  end
  toolbar.onDragLeave = function(self)
    local now = root():getRect()
    local p = self:getPosition()
    g_settings.setNode('hudToolbar', {
      x = (p.x - now.x) / math.max(1, now.width - self:getWidth()),
      y = (p.y - now.y) / math.max(1, now.height - self:getHeight())
    })
    return true
  end

  local saved = g_settings.getNode('hudToolbar')
  local x, y = tonumber(saved and saved.x), tonumber(saved and saved.y)
  if x and y then
    moveToolbar(toolbar, area.x + math.floor(freeX * x + 0.5), area.y + math.floor(freeY * y + 0.5))
  end
  toolbar:recursiveGetChildById('helpButton'):setTooltip(tr('Profile %d', g_settings.getNumber('profile')) .. '\n\n' ..
    tr('Drag: move\nCorner: resize\nRight-click: options\nArrows: nudge\nShift: no snapping\n\nThis toolbar can be dragged by its left side.'))
end
