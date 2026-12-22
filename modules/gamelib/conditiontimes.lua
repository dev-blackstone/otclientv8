-- Rising Continents: the time left of a status icon (cursed, poisoned, hasted...) in its tooltip (user, 2026-12-23).
-- Hovering an icon asks the server (extended opcode 18, {action = "get"}); it answers {conditions = {cursed = 12, ...}}
-- with the seconds left per icon id ("condition_" + key). Stock clients: the !status talkaction.
ConditionTimes = {}

local OPCODE_CONDITIONS = 18
local times, timesAt = {}, 0          -- the last answer and when it came (g_clock.millis)
local hovered = nil                   -- the icon under the mouse, refreshed when the answer arrives
local lastAsk = 0

local function secondsLeft(id)
  local seconds = times[id:gsub('^condition_', '')]
  if not seconds then return nil end
  return math.max(0, seconds - math.floor((g_clock.millis() - timesAt) / 1000))
end

local function format(seconds)
  if seconds >= 3600 then
    return string.format('%dh %02dm', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
  elseif seconds >= 60 then
    return string.format('%dm %02ds', math.floor(seconds / 60), seconds % 60)
  end
  return seconds .. 's'
end

local function refresh(widget)
  if not widget or widget:isDestroyed() or not widget.rcBaseTooltip then return end
  local seconds = secondsLeft(widget:getId())
  local text = widget.rcBaseTooltip
  if seconds and seconds > 0 then
    text = text .. ' (' .. format(seconds) .. ' left)'
  end
  widget:setTooltip(text)
  if widget == hovered and widget:isHovered() then
    g_tooltip.display(text)
  end
end

local function ask()
  local protocol = g_game.getProtocolGame()
  if not protocol or g_clock.millis() - lastAsk < 300 then return end
  lastAsk = g_clock.millis()
  protocol:sendExtendedJSONOpcode(OPCODE_CONDITIONS, {action = 'get'})
end

-- call for every status icon widget after its tooltip is set
function ConditionTimes.attach(widget)
  widget.rcBaseTooltip = widget:getTooltip()
  refresh(widget)
  connect(widget, {onHoverChange = function(self, isHovered)
    if isHovered then
      hovered = self
      refresh(self)
      ask()
    elseif hovered == self then
      hovered = nil
    end
  end})
end

pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_CONDITIONS)  -- gamelib can be reloaded
ProtocolGame.registerExtendedJSONOpcode(OPCODE_CONDITIONS, function(protocol, opcode, data)
  if type(data) ~= 'table' or type(data.conditions) ~= 'table' then return end
  times, timesAt = {}, g_clock.millis()
  for key, seconds in pairs(data.conditions) do
    if type(key) == 'string' and type(seconds) == 'number' then
      times[key] = math.floor(seconds)
    end
  end
  refresh(hovered)
end)
