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

hudStrip = nil
effectsPanel = nil

function init()
  connect(g_game, { onGameStart = online,
                    onSpellGroupCooldown = onSpellGroupCooldown,
                    onSpellCooldown = onSpellCooldown })
  connect(LocalPlayer, { onStatesChange = onStatesChange })

  cooldownButton = modules.client_topmenu.addRightGameToggleButton('cooldownButton', 
    tr('Cooldowns'), '/images/topbuttons/cooldowns', toggle, false, 5)
  cooldownButton:setOn(true)
  cooldownButton:hide()

  cooldownWindow = g_ui.loadUI('cooldown', modules.game_interface.getRightPanel())
  cooldownWindow:disableResize()
  cooldownWindow:setup()

  contentsPanel = cooldownWindow:getChildById('contentsPanel')
  cooldownPanel = contentsPanel:getChildById('cooldownPanel')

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
  disconnect(g_game, { onGameStart = online,
                       onSpellGroupCooldown = onSpellGroupCooldown,
                       onSpellCooldown = onSpellCooldown })
  disconnect(LocalPlayer, { onStatesChange = onStatesChange })
  leaveHud()
  if modules.game_hudlayout and modules.game_hudlayout.unregisterElement then
    modules.game_hudlayout.unregisterElement('cooldownHudStrip')
  end
  if hudStrip then hudStrip:destroy() hudStrip = nil end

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
end

-- HUD view -------------------------------------------------------------------
-- The cooldowns move out of their window into a strip without a frame, with the player's
-- effects (conditions) above them. Default place: left of the minimap, as in WoW.

function createHudStrip()
  hudStrip = g_ui.createWidget('CooldownHudStrip', modules.game_interface.getRootPanel())
  hudStrip:hide()
  effectsPanel = hudStrip:getChildById('effectsPanel')
  registerHud()
end

-- game_hudlayout loads after this module: register again at every login
function registerHud()
  if hudStrip and modules.game_hudlayout and modules.game_hudlayout.registerElement then
    modules.game_hudlayout.registerElement({
      id = 'cooldownHudStrip', name = 'Cooldowns and effects', shortName = 'Cooldowns',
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
  end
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
  hudStrip:show()
  hudStrip:raise()
  refreshEffects()
end

function leaveHud()
  if not hudStrip or not hudStrip.inHud then return end
  hudStrip.inHud = false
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
  if not effectsPanel then return end
  effectsPanel:destroyChildren()
  local player = g_game.getLocalPlayer()
  local icons = modules.game_inventory and modules.game_inventory.Icons
  if not player or not icons then return end
  local states = player:getStates()
  for bit, info in pairs(icons) do
    if bit > 0 and bit32.band(states, bit) > 0 then
      local icon = g_ui.createWidget('HudEffectIcon', effectsPanel)
      icon:setId(info.id)
      icon:setImageSource(info.path)
      icon:setTooltip(info.tooltip)
    end
  end
end

-- passive cooldowns (server: opcode 11 "passiveCooldown" and "cooldowns"); shown after the spells
passiveCooldowns = {}

function onPassiveCooldown(data)
  if type(data) ~= 'table' then return end
  local name = type(data.name) == 'string' and data.name:sub(1, 64) or nil
  local icon = tonumber(data.icon)
  local seconds = tonumber(data.seconds)
  local remaining = tonumber(data.remaining) or seconds
  if not name or not icon or not seconds or seconds <= 0 or seconds > 86400 or not remaining or remaining <= 0 then return end
  remaining = math.min(remaining, seconds)
  icon = math.max(1, math.min(144, math.floor(icon)))

  local key = 'passive_' .. name:gsub('[^%w]', '')
  local widget = cooldownPanel:getChildById(key)
  if not widget then
    widget = g_ui.createWidget('PassiveCooldownIcon', cooldownPanel)
    widget:setId(key)
  end
  local clip = (((icon - 1) % 12) * 32) .. ' ' .. ((math.ceil(icon / 12) - 1) * 32) .. ' 32 32'
  widget:setImageClip(clip)

  local progressRect = widget:getChildById('progress')
  if not progressRect then
    progressRect = g_ui.createWidget('SpellProgressRect', widget)
    progressRect:setId('progress')
    progressRect.icon = widget
    progressRect:fill('parent')
  end
  removeEvent(progressRect.event)
  progressRect:setTooltip(name .. ' (' .. tr('passive') .. ')')

  local duration = seconds * 1000
  local updateFunc = function() updateCooldown(progressRect, duration) end
  local finishFunc = function()
    removeCooldown(progressRect)
    passiveCooldowns[key] = nil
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
