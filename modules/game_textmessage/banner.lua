-- The banner at the top of the screen (server: data/lib/custom/functions/banner.lua, extended opcode 26): welcomes you in
-- towns and villages and tells you that something is up around you. The server decides when and what. It is a part of
-- the HUD layout, catches no clicks and is gone after a few seconds. Switched off in the options (showBanners), the
-- news still arrive as normal messages; a welcome is dropped.
local OPCODE_BANNER = 26
local SLIDE_MS, FADE_MS, STEP_MS = 280, 450, 16
local MAX_WAITING, MAX_TEXT = 4, 200
local TITLE_COLORS = { place = '#e6c36a', rumour = '#dfdfdf', change = '#e6c36a', danger = '#ef6a54' }

local box, stepEvent
local waiting = {}

local function stop()
  removeEvent(stepEvent)
  stepEvent = nil
  waiting = {}
  if box then box:destroyChildren() end
end

local showNext

-- default place: at the top in the middle. It may cover a window there for these few seconds (user, 2026-12-23)
local function defaultRect()
  local area = messagesPanel:getRect()
  local width, height = box:getWidth(), box:getHeight()
  return { x = area.x + math.floor((area.width - width) / 2), y = area.y + 6, width = width, height = height }
end

-- runs step(0..1) over the given time, then after()
local function animate(duration, step, after)
  local start = g_clock.millis()
  local function tick()
    local share = math.min(1, (g_clock.millis() - start) / duration)
    step(share)
    if share < 1 then
      stepEvent = scheduleEvent(tick, STEP_MS)
    else
      stepEvent = nil
      after()
    end
  end
  tick()
end

showNext = function()
  local banner = table.remove(waiting, 1)
  if not banner or not box then return end
  box:destroyChildren()
  local band = g_ui.createWidget('BannerBand', box)
  band.title:setText(banner.title)
  band.title:setColor(TITLE_COLORS[banner.kind])
  band.text:setText(banner.text)
  local height = band.title:getMarginTop() + band.title:getHeight() + band.text:getHeight() + 8
  band:setHeight(height)
  band:setMarginTop(-height)
  box:raise()
  animate(SLIDE_MS, function(share)
    band:setMarginTop(-math.floor(height * (1 - share) ^ 3))
    band:setOpacity(share)
  end, function()
    stepEvent = scheduleEvent(function()
      animate(FADE_MS, function(share) band:setOpacity(1 - share) end, function()
        band:destroy()
        showNext()
      end)
    end, 3000 + #banner.text * 35)
  end)
end

local function onBannerOpcode(protocol, opcode, data)
  if type(data) == 'table' and data.action == 'run' then return showRunCounter(data) end  -- runcounter.lua
  if type(data) == 'table' and data.action == 'dungeon' then return modules.game_modaldialog.setDungeonInfo(data) end  -- for the question at the way in
  if type(data) ~= 'table' or data.action ~= 'show' or not TITLE_COLORS[data.kind] then return end
  if type(data.title) ~= 'string' or type(data.text) ~= 'string' then return end
  local banner = { kind = data.kind, title = data.title:sub(1, 40), text = data.text:sub(1, MAX_TEXT) }
  if not modules.client_options.getOption('showBanners') then
    if banner.kind ~= 'place' then
      displayGameMessage(banner.text)
    end
    return
  end
  -- the text stays readable in the Server Log
  if banner.kind ~= 'place' then
    modules.game_console.addText(banner.text, MessageSettings.centerWhite, tr('Server Log'))
  end
  if #waiting < MAX_WAITING then
    table.insert(waiting, banner)
    if box and box:getChildCount() == 0 then showNext() end
  end
end

-- classic view: at the top of the map; HUD view: where the layout has it
local function anchorToMap()
  if not box then return end
  box:breakAnchors()
  box:addAnchor(AnchorTop, 'gameMapPanel', AnchorTop)
  box:addAnchor(AnchorHorizontalCenter, 'gameMapPanel', AnchorHorizontalCenter)
  box:setMarginTop(6)
end

local function registerBannerHud()
  if not (modules.game_hudlayout and modules.game_hudlayout.registerElement) then return end
  modules.game_hudlayout.registerElement({
    id = 'bannerBox', name = 'Welcome banner', shortName = 'Banner',
    get = function() return box end,
    keepPlace = true,
    restore = anchorToMap,
    defaultRect = defaultRect
  })
end

local function online()
  stop()
  registerBannerHud()
  clearRunCounter()
  registerRunCounterHud()
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_BANNER, { action = 'hello' })
  end
end

local function offline()
  stop()
  clearRunCounter()
end

function bannerInit()
  g_ui.importStyle('banner')
  box = g_ui.createWidget('BannerBox', modules.game_interface.getRootPanel())
  anchorToMap()
  runCounterInit()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_BANNER, onBannerOpcode)
  connect(g_game, { onGameStart = online, onGameEnd = offline })
  registerBannerHud()
end

function bannerTerminate()
  disconnect(g_game, { onGameStart = online, onGameEnd = offline })
  runCounterTerminate()
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_BANNER)
  if modules.game_hudlayout and modules.game_hudlayout.unregisterElement then
    modules.game_hudlayout.unregisterElement('bannerBox')
  end
  stop()
  if box then box:destroy() box = nil end
end
