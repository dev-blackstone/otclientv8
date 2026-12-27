local ProgressCallback = {
  update = 1,
  finish = 2
}

cooldownWindow = nil
cooldownButton = nil
contentsPanel = nil
cooldownPanel = nil
lastPlayer = nil

cooldown = {}
cooldowns = {}
groupCooldown = {}
conditionEvent = nil

hudStrip = nil
statusStrip = nil      -- the status effects are no spells: their own part of the HUD (user, 2026-12-27)
conditionPanel = nil   -- the same in the window view: a row of their own

function init()
  connect(g_game, { onGameStart = online,
                    onSpellGroupCooldown = onSpellGroupCooldown,
                    onSpellCooldown = onSpellCooldown })
  connect(LocalPlayer, { onStatesChange = onStatesChange })
  connect(ConditionTimes, { onUpdate = refreshConditionIcons })

  cooldownButton = modules.client_topmenu.addRightGameToggleButton('cooldownButton', 
    tr('Cooldowns'), '/images/topbuttons/cooldowns', toggle, false, 5)
  cooldownButton:setOn(true)
  cooldownButton:hide()

  cooldownWindow = g_ui.loadUI('cooldown', modules.game_interface.getRightPanel())
  cooldownWindow:disableResize()
  cooldownWindow:setup()

  contentsPanel = cooldownWindow:getChildById('contentsPanel')
  cooldownPanel = contentsPanel:getChildById('cooldownPanel')
  conditionPanel = contentsPanel:getChildById('conditionPanel')

  -- preload cooldown images
  for k,v in pairs(SpelllistSettings) do
    g_textures.preload(v.iconFile)
  end

  createHudStrip()

  if g_game.isOnline() then
    online()
  end
end

function terminate()
  removeEvent(buffEvent)
  disconnect(g_game, { onGameStart = online,
                       onSpellGroupCooldown = onSpellGroupCooldown,
                       onSpellCooldown = onSpellCooldown })
  disconnect(LocalPlayer, { onStatesChange = onStatesChange })
  disconnect(ConditionTimes, { onUpdate = refreshConditionIcons })
  removeEvent(conditionEvent)
  leaveHud()
  leaveStatusHud()
  if modules.game_hudlayout and modules.game_hudlayout.unregisterElement then
    modules.game_hudlayout.unregisterElement('cooldownHudStrip')
    modules.game_hudlayout.unregisterElement('statusHudStrip')
  end
  if hudStrip then hudStrip:destroy() hudStrip = nil end
  if statusStrip then statusStrip:destroy() statusStrip = nil end

  for key, val in pairs(cooldowns) do
    removeCooldown(key)
  end
  cooldowns = {}

  cooldownWindow:destroy()
  cooldownButton:destroy()
end

function loadIcon(iconId)
  local spell, profile, spellName = Spells.getSpellByIcon(iconId)
  if not spellName then return end
  if not profile then return end

  clientIconId = Spells.getClientId(spellName)
  if not clientIconId then return end

  local icon = cooldownPanel:getChildById(iconId)
  if not icon then
    icon = g_ui.createWidget('SpellIcon')
    icon:setId(iconId)
  end

  local spellSettings = SpelllistSettings[profile]
  if spellSettings then
    icon:setImageSource(spellSettings.iconFile)
    icon:setImageClip(Spells.getImageClip(clientIconId, profile))
  else
    icon = nil
  end
  return icon
end

function onMiniWindowClose()
  cooldownButton:setOn(false)
end

function toggle()
  -- HUD view: the button shows or hides the strip
  if hudStrip and hudStrip.inHud then
    hudStrip:setVisible(not hudStrip:isVisible())
    cooldownButton:setOn(hudStrip:isVisible())
    return
  end
  if cooldownButton:isOn() then
    cooldownWindow:close()
    cooldownButton:setOn(false)
  else
    cooldownWindow:open()
    cooldownButton:setOn(true)
  end
end

function online()
  registerHud()
  if g_game.getFeature(GameSpellList) then
    cooldownButton:show()
  else
    cooldownButton:hide()
    cooldownWindow:close()
  end

  if not lastPlayer or lastPlayer ~= g_game.getCharacterName() then
    refresh()
    lastPlayer = g_game.getCharacterName()
  end
end

function refresh()
  cooldownPanel:destroyChildren()
  passiveCooldowns = {}
  passivesShown = {}
end

-- HUD view -------------------------------------------------------------------
-- The cooldowns move out of their window into a strip without a frame, the status effects (conditions)
-- into another one. Default place: left of the minimap, as in WoW, the effects below the cooldowns.

function createHudStrip()
  hudStrip = g_ui.createWidget('CooldownHudStrip', modules.game_interface.getRootPanel())
  hudStrip:hide()
  statusStrip = g_ui.createWidget('StatusHudStrip', modules.game_interface.getRootPanel())
  statusStrip:hide()
  -- the box in the inventory shows the effects only while this place is closed
  for _, panel in ipairs({statusStrip, conditionPanel}) do
    connect(panel, {onVisibilityChange = function()
      if modules.game_inventory and modules.game_inventory.fitConditions then modules.game_inventory.fitConditions() end
    end})
  end
  registerHud()
end

-- game_hudlayout loads after this module: register again at every login
function registerHud()
  if hudStrip and modules.game_hudlayout and modules.game_hudlayout.registerElement then
    modules.game_hudlayout.registerElement({
      id = 'cooldownHudStrip', name = 'Cooldowns', shortName = 'Cooldowns',
      get = function() return hudStrip end,
      activate = enterHud,
      restore = leaveHud,
      setShown = function(shown) if hudStrip.inHud then hudStrip:setVisible(shown) end end,
      defaultRect = function()
        local root = modules.game_interface.getRootPanel():getRect()
        local minimap = modules.game_minimap and modules.game_minimap.minimapWindow
        local w, h = hudStrip:getWidth(), hudStrip:getHeight()
        local rect = { x = root.x + root.width - w - 210, y = root.y + 4, width = w, height = h }
        if minimap and minimap:isVisible() and minimap:getParent() == modules.game_interface.getRootPanel() then
          local r = minimap:getRect()
          rect.x, rect.y = math.max(root.x, r.x - w - 6), r.y + 4
        end
        -- below the status bar where they would overlap (narrow windows)
        local topBar = modules.game_interface.getTopBar()
        if topBar and topBar:isVisible() then
          local t = topBar:getRect()
          if rect.x < t.x + t.width and t.x < rect.x + w and rect.y < t.y + t.height and t.y < rect.y + h then
            rect.y = t.y + t.height + 4
          end
        end
        return rect
      end
    })
    modules.game_hudlayout.registerElement({
      id = 'statusHudStrip', name = 'Status effects', shortName = 'Status',
      get = function() return statusStrip end,
      activate = enterStatusHud,
      restore = leaveStatusHud,
      setShown = function(shown) if statusStrip.inHud then statusStrip:setVisible(shown) end end,
      defaultRect = function()  -- below the cooldowns, wherever the player put them; above them without room there
        local root = modules.game_interface.getRootPanel():getRect()
        local above = hudStrip:getRect()
        local rect = { x = above.x, y = above.y + above.height + 4, width = statusStrip:getWidth(), height = statusStrip:getHeight() }
        if rect.y + rect.height > root.y + root.height then rect.y = above.y - rect.height - 4 end
        return rect
      end
    })
  end
end

function enterStatusHud()
  if not statusStrip or statusStrip.inHud then return end
  statusStrip.inHud = true
  statusStrip:show()
  statusStrip:raise()
  refreshEffects()
end

function leaveStatusHud()
  if not statusStrip or not statusStrip.inHud then return end
  statusStrip.inHud = false
  statusStrip:hide()
  refreshConditionIcons()
end

function enterHud()
  if not hudStrip or hudStrip.inHud then return end
  hudStrip.inHud = true
  cooldownWindow.hudSkip = true
  local slot = hudStrip:getChildById('cooldownSlot')
  contentsPanel.windowMargins = { contentsPanel:getMarginTop(), contentsPanel:getMarginRight(), contentsPanel:getMarginBottom(), contentsPanel:getMarginLeft() }
  contentsPanel:setParent(slot)
  contentsPanel:breakAnchors()
  contentsPanel:fill('parent')
  contentsPanel:setMargin(0)
  -- no dark backing behind the cooldown row: only the icons show over the map
  local row = contentsPanel:getChildById('cooldownPanel')
  if row then
    row.windowBackground = row.windowBackground or row:getBackgroundColor()
    row:setBackgroundColor('#00000000')
  end
  if cooldownWindow:isVisible() then cooldownWindow:hide() end
  conditionPanel:hide()
  hudStrip:show()
  hudStrip:raise()
end

function leaveHud()
  if not hudStrip or not hudStrip.inHud then return end
  hudStrip.inHud = false
  conditionPanel:show()
  cooldownWindow.hudSkip = nil
  hudStrip:hide()
  contentsPanel:setParent(cooldownWindow)
  contentsPanel:breakAnchors()
  contentsPanel:fill('parent')
  contentsPanel:addAnchor(AnchorRight, 'miniwindowScrollBar', AnchorLeft)
  local m = contentsPanel.windowMargins or { 18, 1, 3, 3 }
  contentsPanel:setMarginTop(m[1]) contentsPanel:setMarginRight(m[2]) contentsPanel:setMarginBottom(m[3]) contentsPanel:setMarginLeft(m[4])
  local row = contentsPanel:getChildById('cooldownPanel')
  if row and row.windowBackground then row:setBackgroundColor(row.windowBackground) end
  if cooldownButton:isOn() then cooldownWindow:show() end
end

-- effects: the player's conditions, newest on the left like in the inventory
function onStatesChange(localPlayer, now, old)
  if localPlayer ~= g_game.getLocalPlayer() then return end
  refreshEffects()
end

function refreshEffects()
  ConditionTimes.ask()
  refreshConditionIcons()
end

-- Passives: every learned passive shows in front of the spell cooldowns, in the order of the tree
-- (z_game_paths sends the list: setPassives). Bright while it is ready or always on, dark with the
-- seconds left while it is on cooldown (server: opcode 11 "passiveCooldown" and "cooldowns").
passiveCooldowns = {}   -- key -> true while on cooldown
passivesShown = {}      -- key -> true for the player's learned passives

local function passiveKey(name)
  return 'passive_' .. (name:gsub('[^%w]', ''))
end

local function passiveClip(icon)
  icon = math.max(1, math.floor(tonumber(icon) or 1))
  return (((icon - 1) % 12) * 32) .. ' ' .. ((math.ceil(icon / 12) - 1) * 32) .. ' 32 32'
end

-- name and what it does, the first lines of every tooltip of a passive
local function passiveTitle(widget)
  return widget.passiveName .. ' (' .. tr('passive') .. ')' .. (widget.passiveText and '\n' .. widget.passiveText or '')
end

local function readyTooltip(widget)
  local text = passiveTitle(widget)
  if widget.passiveCooldown then
    text = text .. '\n' .. tr('Ready') .. ' \183 ' .. tr('cooldown %d s', widget.passiveCooldown)
  else
    text = text .. '\n' .. tr('Always on')
  end
  widget:setTooltip(text)
end

local function getPassiveIcon(name, icon)
  local key = passiveKey(name)
  local widget = cooldownPanel:getChildById(key)
  if not widget then
    widget = g_ui.createWidget('PassiveCooldownIcon', cooldownPanel)
    widget:setId(key)
  end
  widget.passiveName = name
  widget:setImageClip(passiveClip(icon))
  return widget, key
end

local function countPassives()
  local n = 0
  for _ in pairs(passivesShown) do n = n + 1 end
  return n
end

-- list: { {name =, icon =, text = what it does, cooldown = seconds or nil}, ... } of the learned passives
function setPassives(list)
  if type(list) ~= 'table' or not cooldownPanel then return end
  local keep = {}
  for i, passive in ipairs(list) do
    if i > 32 then break end
    if type(passive) == 'table' and type(passive.name) == 'string' then
      local name = passive.name:sub(1, 64)
      local widget, key = getPassiveIcon(name, passive.icon)
      local seconds = tonumber(passive.cooldown)
      widget.passiveText = type(passive.text) == 'string' and passive.text ~= '' and passive.text or nil
      widget.passiveCooldown = seconds and seconds > 0 and math.floor(seconds) or nil
      cooldownPanel:moveChildToIndex(widget, i)
      keep[key] = true
      if not passiveCooldowns[key] then readyTooltip(widget) end
    end
  end
  -- passives no longer learned go, unless their cooldown still runs (they go when it ends)
  for _, child in ipairs(cooldownPanel:getChildren()) do
    local id = child:getId()
    if id:sub(1, 8) == 'passive_' and not keep[id] and not passiveCooldowns[id] then
      child:destroy()
    end
  end
  passivesShown = keep
end

local function shortTime(seconds)
  if seconds >= 3600 then return math.floor(seconds / 3600) .. 'h' end
  if seconds >= 60 then return math.ceil(seconds / 60) .. 'm' end
  return seconds .. 's'
end

-- The status effects (curse, poison, fight...) with their time left, the newest first: their own part of the HUD, or the
-- last row of the window. The times come from the server (conditiontimes.lua).
local CONDITION_ASK_SECONDS = 15  -- a condition can be renewed without a change of the icons
local FIGHT_ASK_SECONDS = 2       -- a fight renews its own with every blow
local conditionTicks = 0

local STATUS_PER_ROW, STATUS_ROW = 9, 20  -- 196 px wide: nine icons of 18 px with 2 px between them

-- the effects can be seen here (window open, or the part of the HUD shown)
function showsStatusEffects()
  local panel = statusStrip and (statusStrip.inHud and statusStrip or conditionPanel)
  return panel ~= nil and panel:isVisible()
end

-- more than one row of effects: the part of the HUD, or the window, grows
local function fitStatusRows(panel)
  local height = 18 + math.max(0, math.ceil(panel:getChildCount() / STATUS_PER_ROW) - 1) * STATUS_ROW
  local change = height - panel:getHeight()
  if change == 0 then return end
  panel:setHeight(height)
  if panel == conditionPanel then
    cooldownWindow:growBy(change)
  end
end

function refreshConditionIcons()
  removeEvent(conditionEvent)
  conditionEvent = nil
  if not conditionPanel or not statusStrip then return end
  local panel = statusStrip.inHud and statusStrip or conditionPanel
  local other = statusStrip.inHud and conditionPanel or statusStrip
  other:destroyChildren()
  local player = g_game.getLocalPlayer()
  local icons = modules.game_inventory and modules.game_inventory.Icons
  local keep, timed = {}, false
  if player and icons then
    local states = player:getStates()
    for bit, info in pairs(icons) do
      if bit > 0 and bit32.band(states, bit) > 0 then
        local icon = panel:getChildById(info.id)
        if not icon then
          icon = g_ui.createWidget('StatusEffectIcon', panel)
          icon:setId(info.id)
          icon:setImageSource(info.path)
          icon:setTooltip(info.tooltip)
          ConditionTimes.attach(icon)
          panel:moveChildToIndex(icon, 1)
        end
        local seconds = ConditionTimes.secondsLeft(info.id)
        icon:getChildById('time'):setText(seconds and shortTime(seconds) or '')
        keep[info.id] = true
        timed = timed or seconds ~= nil
      end
    end
  end
  for _, child in ipairs(panel:getChildren()) do
    if not keep[child:getId()] then child:destroy() end
  end
  fitStatusRows(panel)
  if timed then
    conditionTicks = conditionTicks + 1
    if conditionTicks % (ConditionTimes.isInFight() and FIGHT_ASK_SECONDS or CONDITION_ASK_SECONDS) == 0 then ConditionTimes.ask() end
    conditionEvent = scheduleEvent(refreshConditionIcons, 1000)
  end
end

-- Bounty buffs (game_bounty, opcode 19): after the passives, and only while they run. They are not cooldowns:
-- the icon stays bright because the buff works, and the time on it counts down until the buff wears off.
local buffEvent = nil

function refreshBountyBuffs()
  removeEvent(buffEvent)
  buffEvent = nil
  if not cooldownPanel then return end
  local bounty = modules.game_bounty
  local list = bounty and bounty.getBuffs and bounty.getBuffs() or {}
  local keep = {}
  for i, buff in ipairs(list) do
    local id = 'bountybuff_' .. buff.key
    local icon = cooldownPanel:getChildById(id)
    if not icon then
      icon = g_ui.createWidget('BountyBuffIcon', cooldownPanel)
      icon:setId(id)
    end
    icon:getChildById('item'):setItemId(buff.itemId)
    local spell = icon:getChildById('spell')
    spell:setVisible(buff.icon ~= nil)  -- a buff spell shows the spell's icon instead of an item
    if buff.icon then
      spell:setImageClip(passiveClip(buff.icon))
    end
    icon:setBorderColor(buff.color)  -- the tier's colour
    icon:getChildById('time'):setText(shortTime(buff.seconds))
    icon:setTooltip(bounty.buffTooltip(buff.key))
    cooldownPanel:moveChildToIndex(icon, math.min(cooldownPanel:getChildCount(), countPassives() + i))
    keep[id] = true
  end
  for _, child in ipairs(cooldownPanel:getChildren()) do
    local id = child:getId()
    if id:sub(1, 11) == 'bountybuff_' and not keep[id] then
      child:destroy()
    end
  end
  if #list > 0 then
    buffEvent = scheduleEvent(refreshBountyBuffs, 1000)
  end
end

function onPassiveCooldown(data)
  if type(data) ~= 'table' then return end
  local name = type(data.name) == 'string' and data.name:sub(1, 64) or nil
  local seconds = tonumber(data.seconds)
  local remaining = tonumber(data.remaining) or seconds
  if not name or not tonumber(data.icon) or not seconds or seconds <= 0 or seconds > 86400 or not remaining or remaining <= 0 then return end
  remaining = math.min(remaining, seconds)

  local widget, key = getPassiveIcon(name, data.icon)
  if not passivesShown[key] then
    cooldownPanel:moveChildToIndex(widget, math.min(cooldownPanel:getChildCount(), countPassives() + 1))
  end

  local progressRect = widget:getChildById('progress')
  if not progressRect then
    progressRect = g_ui.createWidget('PassiveProgressRect', widget)
    progressRect:setId('progress')
    progressRect:fill('parent')
  end
  removeEvent(progressRect.event)

  -- only the dark sweep on the icon (like the group cooldowns); the time left is in the tooltip
  local duration = seconds * 1000
  local updateFunc = function()
    -- the time left first: the update may end the cooldown and destroy the overlay
    local left = math.ceil(seconds * (100 - progressRect:getPercent()) / 100 - 0.05)
    progressRect:setTooltip(passiveTitle(widget) .. '\n' .. tr('On cooldown') .. ' (' .. ConditionTimes.format(left) .. ' ' .. tr('left') .. ')')
    updateCooldown(progressRect, duration)
  end
  local finishFunc = function()
    removeEvent(progressRect.event)
    cooldowns[progressRect] = nil
    passiveCooldowns[key] = nil
    if passivesShown[key] then
      progressRect:destroy()   -- the passive stays, ready again
      readyTooltip(widget)
    else
      widget:destroy()
    end
  end
  initCooldown(progressRect, updateFunc, finishFunc)
  progressRect:setPercent(100 * (seconds - remaining) / seconds)
  passiveCooldowns[key] = true
  cooldowns[progressRect] = true
end

function removeCooldown(progressRect)
  removeEvent(progressRect.event)
  if progressRect.icon then
    progressRect.icon:destroy()
    progressRect.icon = nil
  end
  cooldowns[progressRect] = nil
  progressRect = nil
end

function turnOffCooldown(progressRect)
  removeEvent(progressRect.event)
  if progressRect.icon then
    progressRect.icon:setOn(false)
    progressRect.icon = nil
  end

  -- create particles
  --[[local particle = g_ui.createWidget('GroupCooldownParticles', progressRect)
  particle:fill('parent')
  scheduleEvent(function() particle:destroy() end, 1000) -- hack until onEffectEnd]]

  cooldowns[progressRect] = nil
  progressRect = nil
end

function initCooldown(progressRect, updateCallback, finishCallback)
  progressRect:setPercent(0)

  progressRect.callback = {}
  progressRect.callback[ProgressCallback.update] = updateCallback
  progressRect.callback[ProgressCallback.finish] = finishCallback

  updateCallback()
end

function updateCooldown(progressRect, duration)
  progressRect:setPercent(progressRect:getPercent() + 10000/duration)

  if progressRect:getPercent() < 100 then
    removeEvent(progressRect.event)

    progressRect.event = scheduleEvent(function() 
      if not progressRect.callback then return end
      progressRect.callback[ProgressCallback.update]() 
    end, 100)
  else
    progressRect.callback[ProgressCallback.finish]()
  end
end

function isGroupCooldownIconActive(groupId)
  return groupCooldown[groupId]
end

function isCooldownIconActive(iconId)
  return cooldown[iconId]
end

function onSpellCooldown(iconId, duration)
  local icon = loadIcon(iconId)
  if not icon then
    return
  end
  icon:setParent(cooldownPanel)

  local progressRect = icon:getChildById(iconId)
  if not progressRect then
    progressRect = g_ui.createWidget('SpellProgressRect', icon)
    progressRect:setId(iconId)
    progressRect.icon = icon
    progressRect:fill('parent')
  else
    progressRect:setPercent(0)
  end
  local spell, profile, spellName = Spells.getSpellByIcon(iconId)
  progressRect:setTooltip(spellName)

  local updateFunc = function()
    updateCooldown(progressRect, duration)
  end
  local finishFunc = function()
    removeCooldown(progressRect)
    cooldown[iconId] = false
  end
  initCooldown(progressRect, updateFunc, finishFunc)
  cooldown[iconId] = true
  cooldowns[progressRect] = true
end

function onSpellGroupCooldown(groupId, duration)
  if not SpellGroups[groupId] then return end

  local icon = contentsPanel:getChildById('groupIcon' .. SpellGroups[groupId])
  local progressRect = contentsPanel:getChildById('progressRect' .. SpellGroups[groupId])
  if icon then
    icon:setOn(true)
    removeEvent(icon.event)
  end

  progressRect.icon = icon
  if progressRect then
    removeEvent(progressRect.event)
    local updateFunc = function()
      updateCooldown(progressRect, duration)
    end
    local finishFunc = function()
      turnOffCooldown(progressRect)
      groupCooldown[groupId] = false
    end
    initCooldown(progressRect, updateFunc, finishFunc)
    groupCooldown[groupId] = true
  end
end
