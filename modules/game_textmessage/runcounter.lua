-- How many bosses and monsters are still alive in the dungeon run you are in: plain text on the HUD, no panel. The server sends it
-- with the banner (extended opcode 26, action "run") and only for runs where nothing comes back; without a name there is nothing to show.
local LINES = { bosses = 'Bosses alive: %d of %d', monsters = 'Monsters alive: %d of %d' }
local ALIVE, DONE = '#f2e6c9', '#8fbf7f'
local GAP = 6
local NARROW, NARROW_Y = 1024, 184   -- a narrower window has no room next to the battle list: go below it

local box
local hidden, filled = false, false

local function refresh()
  if box then box:setVisible(filled and not hidden) end
end

function clearRunCounter()
  filled = false
  refresh()
end

local function isCount(value)
  return type(value) == 'number' and value >= 0 and value <= 100000 and value % 1 == 0
end

function showRunCounter(data)
  if not box then return end
  if type(data.name) ~= 'string' then return clearRunCounter() end
  if not (isCount(data.bosses) and isCount(data.bossesTotal) and isCount(data.monsters) and isCount(data.monstersTotal)) then return end
  box.title:setText(data.name:sub(1, 40))
  for id, line in pairs(LINES) do
    local alive, total = data[id], data[id .. 'Total']
    local label = box[id]
    label:setText(tr(line, alive, total))
    label:setColor(alive == 0 and DONE or ALIVE)
    label:setVisible(total > 0)
    label:setHeight(total > 0 and 14 or 0)
  end
  filled = true
  refresh()
end

-- default place: top left, below the FPS box
local function defaultRect()
  local area = messagesPanel:getRect()
  local stats = modules.game_stats and modules.game_stats.ui
  local rect = stats and stats:getRect()
  local x, y = area.x + 3, area.y + GAP
  if rect and rect.height > 0 then
    x, y = rect.x + 7, rect.y + rect.height + GAP
  end
  if g_window.getWidth() < NARROW then y = math.max(y, area.y + NARROW_Y) end
  return { x = x, y = y, width = box:getWidth(), height = box:getHeight() }
end

-- classic view: at the top left of the map
local function anchorToMap()
  if not box then return end
  box:breakAnchors()
  box:addAnchor(AnchorTop, 'gameMapPanel', AnchorTop)
  box:addAnchor(AnchorLeft, 'gameMapPanel', AnchorLeft)
  box:setMarginTop(40)
  box:setMarginLeft(9)
end

function registerRunCounterHud()
  if not (modules.game_hudlayout and modules.game_hudlayout.registerElement) then return end
  modules.game_hudlayout.registerElement({
    id = 'runCounterBox', name = 'Dungeon counter', shortName = 'Dungeon',
    get = function() return box end,
    setShown = function(shown) hidden = not shown refresh() end,
    keepPlace = true,
    restore = function() hidden = false refresh() anchorToMap() end,
    defaultRect = defaultRect
  })
end

function runCounterInit()
  g_ui.importStyle('runcounter')
  box = g_ui.createWidget('RunCounterBox', modules.game_interface.getRootPanel())
  anchorToMap()
  refresh()
  registerRunCounterHud()
end

function runCounterTerminate()
  if modules.game_hudlayout and modules.game_hudlayout.unregisterElement then
    modules.game_hudlayout.unregisterElement('runCounterBox')
  end
  if box then box:destroy() box = nil end
end
