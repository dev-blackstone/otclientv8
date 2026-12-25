-- Rising Continents: what a status icon (cursed, poisoned, hasted...) does, with its real values and the time left in brackets
-- (user, 2026-12-25). Hovering an icon asks the server (extended opcode 18, {action = "get"}); it answers {conditions = {cursed = 12},
-- effects = {cursed = {{text = "20% less damage", seconds = 12}}}} per icon id ("condition_" + key). Stock clients: !status.
ConditionTimes = {}

local OPCODE_CONDITIONS = 18
local effects, effectsAt = {}, 0      -- the last answer and when it came (g_clock.millis)
local hovered = nil                   -- the icon under the mouse, refreshed when the answer arrives
local lastAsk = 0

-- "1h 05m", "18m 20s", "45s": the time left in every tooltip of an effect or buff
function ConditionTimes.format(seconds)
  seconds = math.max(0, math.floor(seconds))
  if seconds >= 3600 then
    return string.format('%dh %02dm', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
  elseif seconds >= 60 then
    return string.format('%dm %02ds', math.floor(seconds / 60), seconds % 60)
  end
  return seconds .. 's'
end

-- the icon's own text and what the effect does; every effect on its own line when several share the icon
local function describe(widget)
  local base = widget.rcBaseTooltip
  local passed = math.floor((g_clock.millis() - effectsAt) / 1000)
  local lines = {}
  for _, effect in ipairs(effects[(widget:getId():gsub('^condition_', ''))] or {}) do
    local left = effect.seconds and effect.seconds - passed
    if not left or left > 0 then
      local text = effect.text or ''
      if left then
        text = text .. (text ~= '' and ' ' or '') .. '(' .. ConditionTimes.format(left) .. ' ' .. tr('left') .. ')'
      end
      if text ~= '' then table.insert(lines, {text = text, value = effect.text ~= nil}) end
    end
  end
  if #lines == 0 then return base end
  if #lines == 1 then return base .. (lines[1].value and ': ' or ' ') .. lines[1].text end
  local text = base .. ':'
  for _, line in ipairs(lines) do text = text .. '\n' .. line.text end
  return text
end

local function refresh(widget)
  if not widget or widget:isDestroyed() or not widget.rcBaseTooltip then return end
  widget:setTooltip(describe(widget))
  g_tooltip.refresh(widget)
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
  effects, effectsAt = {}, g_clock.millis()
  for key, seconds in pairs(data.conditions) do
    if type(key) == 'string' and type(seconds) == 'number' then
      effects[key] = {{seconds = math.floor(seconds)}}
    end
  end
  for key, list in pairs(type(data.effects) == 'table' and data.effects or {}) do
    if type(key) == 'string' and type(list) == 'table' then
      effects[key] = {}
      for _, effect in ipairs(list) do
        if type(effect) == 'table' then
          local seconds = tonumber(effect.seconds)
          table.insert(effects[key], {text = type(effect.text) == 'string' and effect.text or nil, seconds = seconds and math.floor(seconds)})
        end
      end
    end
  end
  refresh(hovered)
end)
