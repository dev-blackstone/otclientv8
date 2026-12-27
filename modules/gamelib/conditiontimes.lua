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

-- "You may not log out during a fight": every blow starts this time anew. While the fight goes on it stands still at its
-- full length instead of jumping, and runs down once the fight is over (user, 2026-12-27).
local FIGHT = 'logout_block'
local FIGHT_RENEWED = 4               -- seconds: this close to the full length a blow has just renewed it
local fightLength = 0                 -- the longest time the server has sent in this fight

-- seconds left of an effect by now, nil when it has no end
local function leftOf(key, effect)
  if not effect.seconds then return nil end
  if key == FIGHT and (g_game.isAttacking() or effect.seconds > fightLength - FIGHT_RENEWED) then return fightLength end
  return effect.seconds - math.floor((g_clock.millis() - effectsAt) / 1000)
end

-- the icon's own text and what the effect does; every effect on its own line when several share the icon
local function describe(widget)
  local base = widget.rcBaseTooltip
  local key = widget:getId():gsub('^condition_', '')
  local lines = {}
  for _, effect in ipairs(effects[key] or {}) do
    local left = leftOf(key, effect)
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

-- the longest time left of an icon's effects ("condition_cursed"), or nil when the server sent none
function ConditionTimes.secondsLeft(iconId)
  local key = iconId:gsub('^condition_', '')
  local longest = nil
  for _, effect in ipairs(effects[key] or {}) do
    local left = leftOf(key, effect)
    if left and left > 0 then longest = math.max(longest or 0, left) end
  end
  return longest
end

-- a fight is on: its time must be asked for more often (keepFresh), or nobody notices that it is over
function ConditionTimes.isInFight()
  return fightLength > 0
end

local function ask()
  local protocol = g_game.getProtocolGame()
  if not protocol or g_clock.millis() - lastAsk < 300 then return end
  lastAsk = g_clock.millis()
  protocol:sendExtendedJSONOpcode(OPCODE_CONDITIONS, {action = 'get'})
end

ConditionTimes.ask = ask

-- "2h", "5m", "45s": the time left written on an icon
function ConditionTimes.short(seconds)
  if seconds >= 3600 then return math.floor(seconds / 3600) .. 'h' end
  if seconds >= 60 then return math.ceil(seconds / 60) .. 'm' end
  return seconds .. 's'
end

-- Whoever shows times calls this once a second: an effect can be renewed without a change of the icons, and a fight renews
-- its own with every blow.
function ConditionTimes.keepFresh()
  if g_clock.millis() - lastAsk >= (ConditionTimes.isInFight() and 2000 or 15000) then ask() end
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
  local fight = effects[FIGHT] and effects[FIGHT][1]
  fightLength = fight and fight.seconds and math.max(fightLength, fight.seconds) or 0
  refresh(hovered)
  signalcall(ConditionTimes.onUpdate)
end)
