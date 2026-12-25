-- @docclass
g_tooltip = {}

-- private variables
local toolTipLabel  -- the panel of tooltip.otui
local currentHoveredWidget
local onTopEvent

local PADDING = 9
local MAX_WIDTH, MAX_ITEM_WIDTH = 440, 270
local PLAIN_COLOR, DIM_COLOR, TITLE_COLOR, FRAME_COLOR = '#dfdfdf', '#a39c91', '#f0e6d2', '#57514a'
-- the first word of an item's name when it has a rarity; the colours of the reward cards (game_bounty)
local RARITIES = {
  RARE = {'Rare', '#4a90e2'}, EPIC = {'Epic', '#5cc457'}, LEGENDARY = {'Legendary', '#ff8c1a'}, SPECIAL = {'Special', '#b07ad8'},
}
local FACT_NAMES = {Atk = 'Attack', Def = 'Defence', Arm = 'Armor', Vol = 'Slots', ['Atk Spd'] = 'Attack speed'}
local STAT_NAMES = {EXTRADEFENSE = 'Extra defence', LIFELEECH = 'Life leech', MANALEECH = 'Mana leech', CRIT = 'Critical hit'}

-- the readable name of a rarity stat as the server sends it ("EXTRADEFENSE" -> "Extra defence")
function g_tooltip.getStatName(stat)
  stat = tostring(stat)
  return STAT_NAMES[stat:upper()] or (stat:sub(1, 1):upper() .. stat:sub(2):lower())
end

local function capital(text)
  return text:sub(1, 1):upper() .. text:sub(2)
end

-- splits the server's description of an item ("an EPIC terra rod (Atk Spd:1.9s).\n...\n[MANA +5%]") into the parts
-- of the panel; nil when it does not look like one
local function parseItem(text)
  local lines = text:split('\n')
  local first = table.remove(lines, 1) or ''
  local name, facts, rest = first:match('^(.-) %((.*)%)([^()]*)$')
  if not name then
    name, facts, rest = first, '', ''
  end
  if name:find(' that ', 1, true) then  -- "a life ring that will expire in 20 minutes."
    local at = name:find(' that ', 1, true)
    name, rest = name:sub(1, at - 1), name:sub(at) .. rest
  end
  name = name:gsub('%.$', ''):gsub('^[Aa]n? ', '')
  if name == '' or #name > 60 then
    return nil
  end

  local item = {color = TITLE_COLOR, facts = {}, stats = {}, body = {}}
  local count, word, tail = name:match('^(%d* ?)(%u+) (.+)$')
  if word and RARITIES[word] then
    item.rarity = true
    item.color = RARITIES[word][2]
    name = count .. RARITIES[word][1] .. ' ' .. tail
  end
  item.title = capital(name)

  local others = {}
  for _, fact in ipairs(facts ~= '' and facts:split(', ') or {}) do
    local key, value = fact:match('^([%a ]+):(.+)$')
    if key then
      table.insert(item.facts, (FACT_NAMES[key] or key) .. ' ' .. value)
    else
      table.insert(others, fact)
    end
  end
  if #others > 0 then
    table.insert(item.facts, capital(table.concat(others, ', ')))
  end

  rest = rest:gsub('^ that ', ''):gsub('^%.$', '')
  if rest ~= '' then
    table.insert(item.body, capital(rest))
  end
  for _, line in ipairs(lines) do
    local stat, value = line:match('^%[(.+) (%S+)%]$')
    if stat then
      table.insert(item.stats, g_tooltip.getStatName(stat) .. ' ' .. value)
    elseif line ~= '' and not line:find('^%a+ weighs? [%d%.]+ oz%.$') then  -- weight plays no role in this game
      table.insert(item.body, line)
    end
  end
  return item
end

-- whether the tooltip of a widget describes an item: its own item, or marked with itemTooltip
local function describesItem(widget)
  if widget.itemTooltip then
    return true
  end
  local item = widget.getItem and widget:getItem()
  return item ~= nil and item:getTooltip() == widget.tooltip
end

-- the key of the widget's tooltipKey, '' when it has none: 'Category|Action' of a Keybind (the key set in the options
-- right now) or a fixed key ('Ctrl+I')
local function hotkeyOf(widget)
  local key = widget.tooltipKey
  local category, action = (key or ''):match('^(.-)|(.+)$')
  if not category then
    return key or ''
  end
  if not Keybind.currentPreset or not Keybind.getAction(category, action) then
    return ''
  end
  local keys = Keybind.getKeybindKeys(category, action)
  return keys.primary and keys.primary ~= '' and keys.primary or keys.secondary or ''
end

local function textOf(widget)
  local key = hotkeyOf(widget)
  return key == '' and widget.tooltip or widget.tooltip .. ' (' .. key .. ')'
end

-- private functions
local function moveToolTip(first)
  if not first and (not toolTipLabel:isVisible() or toolTipLabel:getOpacity() < 0.1) then return end

  local pos = g_window.getMousePosition()
  local windowSize = g_window.getSize()
  local labelSize = toolTipLabel:getSize()

  pos.x = pos.x + 1
  pos.y = pos.y + 1

  if windowSize.width - (pos.x + labelSize.width) < 10 then
    pos.x = pos.x - labelSize.width - 3
  else
    pos.x = pos.x + 10
  end

  if windowSize.height - (pos.y + labelSize.height) < 10 then
    pos.y = pos.y - labelSize.height - 3
  else
    pos.y = pos.y + 10
  end

  toolTipLabel:setPosition(pos)
end

local function onWidgetHoverChange(widget, hovered)
  if hovered then
    if widget.tooltip and not g_mouse.isPressed() then
      g_tooltip.display(textOf(widget), describesItem(widget))
      currentHoveredWidget = widget
    end
  else
    if widget == currentHoveredWidget then
      g_tooltip.hide()
      currentHoveredWidget = nil
    end
  end
end

local function onWidgetStyleApply(widget, styleName, styleNode)
  if styleNode.tooltip then
    widget.tooltip = styleNode.tooltip
  end
end

-- public functions
function g_tooltip.init()
  connect(UIWidget, {  onStyleApply = onWidgetStyleApply,
                       onHoverChange = onWidgetHoverChange})

  addEvent(function()
    g_ui.importStyle('tooltip')
    toolTipLabel = g_ui.createWidget('TooltipPanel', rootWidget)
  end)
end

function g_tooltip.terminate()
  disconnect(UIWidget, { onStyleApply = onWidgetStyleApply,
                         onHoverChange = onWidgetHoverChange })

  removeEvent(onTopEvent)
  onTopEvent = nil
  currentHoveredWidget = nil
  toolTipLabel:destroy()
  toolTipLabel = nil

  g_tooltip = nil
end

-- fills the parts, top to bottom, and fits the panel around them
local function fill(parts, maxWidth)
  local width = 0
  for _, part in ipairs(parts) do
    if part.text then
      local label = toolTipLabel:getChildById(part.id)
      label:setTextWrap(false)
      label:setText(part.text)
      label:setColor(part.color)
      width = math.max(width, label:getTextSize().width)
    end
  end
  width = math.min(width, maxWidth)

  local y = PADDING - 1
  for _, id in ipairs({'title', 'facts', 'line', 'stats', 'body'}) do
    toolTipLabel:getChildById(id):hide()
  end
  for _, part in ipairs(parts) do
    local label = toolTipLabel:getChildById(part.id)
    y = y + (part.gap or 0)
    label:setMarginTop(y)
    label:setMarginLeft(PADDING)
    label:setWidth(width)
    if part.text then
      label:setTextWrap(true)
      label:setText(part.text)
      label:setHeight(label:getTextSize().height)
    end
    label:show()
    y = y + label:getHeight()
  end
  toolTipLabel:resize(width + 2 * PADDING, y + PADDING - 1)
end

-- help texts are above everything (user, 2026-12-25): a click raises the window under the mouse, so this keeps the
-- panel in front for as long as it shows
local function keepOnTop()
  removeEvent(onTopEvent)
  onTopEvent = cycleEvent(function()
    if toolTipLabel and rootWidget:getLastChild() ~= toolTipLabel then toolTipLabel:raise() end
  end, 30)
end

-- a widget got another text while the mouse is on it: show it right away
function g_tooltip.refresh(widget)
  if widget == currentHoveredWidget and widget.tooltip then
    g_tooltip.display(textOf(widget), describesItem(widget))
  end
end

-- isItem: the text is the server's description of an item
function g_tooltip.display(text, isItem)
  if text == nil or text:len() == 0 then return end
  if not toolTipLabel then return end

  local item = isItem and parseItem(text)
  local frame, shine = toolTipLabel:getChildById('frame'), toolTipLabel:getChildById('shine')
  frame:setBorderColor(item and item.rarity and item.color or FRAME_COLOR)
  shine:setVisible(item and item.rarity or false)
  if item then
    shine:setImageColor(item.color)
    local parts = {{id = 'title', text = item.title, color = item.color}}
    if #item.facts > 0 then
      table.insert(parts, {id = 'facts', text = table.concat(item.facts, '\n'), color = PLAIN_COLOR, gap = 4})
    end
    if #item.stats > 0 then
      table.insert(parts, {id = 'line', gap = 6})
      table.insert(parts, {id = 'stats', text = table.concat(item.stats, '\n'), color = item.color, gap = 5})
    end
    if #item.body > 0 then
      table.insert(parts, {id = 'body', text = table.concat(item.body, '\n'), color = DIM_COLOR, gap = 6})
    end
    fill(parts, MAX_ITEM_WIDTH)
  else
    fill({{id = 'body', text = text, color = PLAIN_COLOR}}, MAX_WIDTH)
  end
  toolTipLabel:show()
  toolTipLabel:raise()
  keepOnTop()
  toolTipLabel:enable()
  g_effects.fadeIn(toolTipLabel, 100)
  moveToolTip(true)
  
  connect(rootWidget, {
    onMouseMove = moveToolTip,
  })  
end

function g_tooltip.hide()
  removeEvent(onTopEvent)
  onTopEvent = nil
  g_effects.fadeOut(toolTipLabel, 100)
  
  disconnect(rootWidget, {
    onMouseMove = moveToolTip,
  })  
end


-- @docclass UIWidget @{

-- UIWidget extensions
function UIWidget:setTooltip(text)
  self.tooltip = text
end

function UIWidget:removeTooltip()
  self.tooltip = nil
end

function UIWidget:getTooltip()
  return self.tooltip
end

-- @}

g_tooltip.init()
connect(g_app, { onTerminate = g_tooltip.terminate })
