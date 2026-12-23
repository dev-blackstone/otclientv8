MessageSettings = {
  none            = {},
  consoleRed      = { color = TextColors.red,    consoleTab='Default' },
  consoleOrange   = { color = TextColors.orange, consoleTab='Default' },
  consoleBlue     = { color = TextColors.blue,   consoleTab='Default' },
  centerRed       = { color = TextColors.red,    consoleTab='Server Log', screenTarget='lowCenterLabel' },
  centerGreen     = { color = TextColors.green,  consoleTab='Server Log', screenTarget='highCenterLabel',   consoleOption='showInfoMessagesInConsole' },
  centerWhite     = { color = TextColors.white,  consoleTab='Server Log', screenTarget='middleCenterLabel', consoleOption='showEventMessagesInConsole' },
  bottomWhite     = { color = TextColors.white,  consoleTab='Server Log', screenTarget='statusLabel',       consoleOption='showEventMessagesInConsole' },
  status          = { color = TextColors.white,  consoleTab='Server Log', screenTarget='statusLabel',       consoleOption='showStatusMessagesInConsole' },
  statusSmall     = { color = TextColors.white,                           screenTarget='statusLabel' },
  private         = { color = TextColors.lightblue,                       screenTarget='privateLabel' }
}

MessageTypes = {
  [MessageModes.MonsterSay] = MessageSettings.consoleOrange,
  [MessageModes.MonsterYell] = MessageSettings.consoleOrange,
  [MessageModes.BarkLow] = MessageSettings.consoleOrange,
  [MessageModes.BarkLoud] = MessageSettings.consoleOrange,
  [MessageModes.Failure] = MessageSettings.statusSmall,
  [MessageModes.Login] = MessageSettings.bottomWhite,
  [MessageModes.Game] = MessageSettings.centerWhite,
  [MessageModes.Status] = MessageSettings.status,
  [MessageModes.Warning] = MessageSettings.centerRed,
  [MessageModes.Look] = MessageSettings.centerGreen,
  [MessageModes.Loot] = MessageSettings.centerGreen,
  [MessageModes.Red] = MessageSettings.consoleRed,
  [MessageModes.Blue] = MessageSettings.consoleBlue,
  [MessageModes.PrivateFrom] = MessageSettings.consoleBlue,

  [MessageModes.GamemasterBroadcast] = MessageSettings.consoleRed,

  [MessageModes.DamageDealed] = MessageSettings.status,
  [MessageModes.DamageReceived] = MessageSettings.status,
  [MessageModes.Heal] = MessageSettings.status,
  [MessageModes.Exp] = MessageSettings.status,

  [MessageModes.DamageOthers] = MessageSettings.none,
  [MessageModes.HealOthers] = MessageSettings.none,
  [MessageModes.ExpOthers] = MessageSettings.none,

  [MessageModes.TradeNpc] = MessageSettings.centerWhite,
  [MessageModes.Guild] = MessageSettings.centerWhite,
  [MessageModes.Party] = MessageSettings.centerGreen,
  [MessageModes.PartyManagement] = MessageSettings.centerWhite,
  [MessageModes.TutorialHint] = MessageSettings.centerWhite,
  [MessageModes.BeyondLast] = MessageSettings.centerWhite,
  [MessageModes.Report] = MessageSettings.consoleRed,
  [MessageModes.HotkeyUse] = MessageSettings.centerGreen,

  [254] = MessageSettings.private
}

messagesPanel = nil

function init()
  for messageMode, _ in pairs(MessageTypes) do
    registerMessageMode(messageMode, displayMessage)
  end

  connect(g_game, 'onGameEnd', clearMessages)
  messagesPanel = g_ui.loadUI('textmessage', modules.game_interface.getRootPanel())
  connect(g_game, { onGameStart = registerHud })
  registerHud()
  lootColorsInit()
  bannerInit()
end

function terminate()
  for messageMode, _ in pairs(MessageTypes) do
    unregisterMessageMode(messageMode, displayMessage)
  end

  disconnect(g_game, 'onGameEnd', clearMessages)
  disconnect(g_game, { onGameStart = registerHud })
  lootColorsTerminate()
  bannerTerminate()
  clearMessages()
  if modules.game_hudlayout and modules.game_hudlayout.unregisterElement then
    modules.game_hudlayout.unregisterElement('statusMessageBox')
  end
  leaveHud()
  if statusBox then statusBox:destroy() statusBox = nil end
  messagesPanel:destroy()
end

function calculateVisibleTime(text)
  return math.max(#text * 50, 3000)
end

-- the bottom status line rises above HUD parts (action bars, health and mana bars) that cover it
local function freeMargin(left, width, height)
  local area = messagesPanel:getRect()
  local bottom = area.y + area.height
  -- HUD parts: small visible widgets on the root panel or inside full-screen layers on it
  local parts = {}
  local function collect(parent, depth)
    for _, w in ipairs(parent:getChildren()) do
      if w ~= messagesPanel and w ~= statusBox and w:isVisible() then
        if w:getHeight() < area.height / 2 then
          table.insert(parts, w:getRect())
        elseif depth < 3 then
          collect(w, depth + 1)
        end
      end
    end
  end
  collect(modules.game_interface.getRootPanel(), 1)
  local margin = 0
  for _ = 1, 8 do
    local moved = false
    for _, r in ipairs(parts) do
      local top = bottom - margin - height
      if r.x < left + width and left < r.x + r.width
         and r.y < bottom - margin and top < r.y + r.height and r.y > area.y then
        margin = bottom - r.y + 2
        moved = true
      end
    end
    if not moved then break end
  end
  return margin
end

local function placeStatusLabel(label)
  local area = messagesPanel:getRect()
  local width = math.min(area.width, label:getTextSize().width + 16)
  label:setMarginBottom(freeMargin(area.x + math.floor((area.width - width) / 2), width, label:getHeight()))
end

-- HUD view: the status line lives in a box players can move and snap like the other HUD parts
statusBox = nil
local STATUS_BOX_W, STATUS_BOX_H = 440, 30

local function statusLabel()
  return messagesPanel and messagesPanel:recursiveGetChildById('statusLabel')
end

local function enterHud()
  local label = statusLabel()
  if not label then return end
  if not statusBox then
    statusBox = g_ui.createWidget('UIWidget', modules.game_interface.getRootPanel())
    statusBox:setId('statusMessageBox')
    statusBox:setPhantom(true)
    statusBox:setFocusable(false)
    statusBox:resize(STATUS_BOX_W, STATUS_BOX_H)
  end
  statusBox:show()
  if label:getParent() ~= statusBox then
    label:setParent(statusBox)
  end
  alignStatus()
end

-- the box's alignment (HUD editor, right-click the part): by default the text sits at the bottom of the box
-- and long messages wrap onto more lines upward
function alignStatus()
  local label = statusBox and statusBox:recursiveGetChildById('statusLabel')
  if not label or label:getParent() ~= statusBox then return end
  local hud = modules.game_hudlayout
  local valign = hud and hud.getPartOption and hud.getPartOption('statusMessageBox', 'valign', 'bottom') or 'bottom'
  local halign = hud and hud.getPartOption and hud.getPartOption('statusMessageBox', 'halign', 'center') or 'center'
  label:breakAnchors()
  label:setMarginBottom(0)
  label:addAnchor(AnchorLeft, 'parent', AnchorLeft)
  label:addAnchor(AnchorRight, 'parent', AnchorRight)
  if valign == 'top' then
    label:addAnchor(AnchorTop, 'parent', AnchorTop)
  elseif valign == 'middle' then
    label:addAnchor(AnchorVerticalCenter, 'parent', AnchorVerticalCenter)
  else
    label:addAnchor(AnchorBottom, 'parent', AnchorBottom)
  end
  label:setTextAlign(({ left = AlignLeft, right = AlignRight })[halign] or AlignCenter)
end

-- a module function, not local: terminate() above calls it
function leaveHud()
  local label = statusBox and statusBox:recursiveGetChildById('statusLabel')
  if label then
    label:setParent(messagesPanel)
    label:breakAnchors()
    label:addAnchor(AnchorBottom, 'parent', AnchorBottom)
    label:addAnchor(AnchorLeft, 'parent', AnchorLeft)
    label:addAnchor(AnchorRight, 'parent', AnchorRight)
    label:setMarginBottom(0)
  end
  if statusBox then statusBox:hide() end
end

function registerHud()
  if not (modules.game_hudlayout and modules.game_hudlayout.registerElement) then return end
  modules.game_hudlayout.registerElement({
    id = 'statusMessageBox', name = 'Status messages', shortName = 'Status',
    get = function() return statusBox end,
    -- resizable: a narrow box wraps long messages onto more lines
    w = true, h = true, minW = 100, minH = 14, keepPlace = true,
    options = {
      { key = 'valign', title = 'Lines', default = 'bottom',
        choices = { { 'bottom', 'at the bottom, growing upward' }, { 'top', 'at the top, growing downward' }, { 'middle', 'in the middle' } } },
      { key = 'halign', title = 'Text', default = 'center',
        choices = { { 'left', 'left' }, { 'center', 'centered' }, { 'right', 'right' } } },
    },
    applyOptions = alignStatus,
    activate = enterHud,
    restore = leaveHud,
    -- default: centred over the map, just above the bars at the bottom
    defaultRect = function()
      local area = messagesPanel:getRect()
      local left = area.x + math.floor((area.width - STATUS_BOX_W) / 2)
      local y = area.y + area.height - freeMargin(left, STATUS_BOX_W, STATUS_BOX_H) - STATUS_BOX_H
      return { x = left, y = y, width = STATUS_BOX_W, height = STATUS_BOX_H }
    end
  })
end

function displayMessage(mode, text)
  if not g_game.isOnline() then return end

  local msgtype = MessageTypes[mode]
  if not msgtype then
    return
  end

  if msgtype == MessageSettings.none then return end

  if msgtype.consoleTab ~= nil and (msgtype.consoleOption == nil or modules.client_options.getOption(msgtype.consoleOption)) then
    modules.game_console.addText(text, msgtype, tr(msgtype.consoleTab))
    --TODO move to game_console
  end

  if msgtype.screenTarget then
    local label = messagesPanel:recursiveGetChildById(msgtype.screenTarget)
      or (statusBox and statusBox:recursiveGetChildById(msgtype.screenTarget))
    label:setText(text)
    label:setColor(msgtype.color)
    local colored = mode == MessageModes.Loot and getLootColoredText(text, msgtype.color)  -- lootcolors.lua
    if colored then
      label:setColoredText(colored)
    end
    label:setVisible(true)
    if label:getId() == 'statusLabel' and label:getParent() == messagesPanel then placeStatusLabel(label) end
    removeEvent(label.hideEvent)
    label.hideEvent = scheduleEvent(function() label:setVisible(false) end, calculateVisibleTime(text))
  end
end

function displayPrivateMessage(text)
  displayMessage(254, text)
end

function displayStatusMessage(text)
  displayMessage(MessageModes.Status, text)
end

function displayFailureMessage(text)
  displayMessage(MessageModes.Failure, text)
end

function displayGameMessage(text)
  displayMessage(MessageModes.Game, text)
end

function displayBroadcastMessage(text)
  displayMessage(MessageModes.Warning, text)
end

function clearMessages()
  for _, panel in ipairs({ messagesPanel, statusBox }) do
    for _i,child in pairs(panel:recursiveGetChildren()) do
      if child:getId():match('Label') then
        child:hide()
        removeEvent(child.hideEvent)
      end
    end
  end
end

function LocalPlayer:onAutoWalkFail(player)
  modules.game_textmessage.displayFailureMessage(tr('There is no way.'))
end
