-- The skull of the player and how many unjustified kills are left until the next one. The server counts all kills in one
-- row, so the day, week and month numbers of the packet are the same (ProtocolGame::sendUnjustifiedPoints).
unjustifiedPointsWindow = nil
unjustifiedPointsButton = nil

local contents = nil

local RULES = 'With a red or black skull the Curse of Death lasts longer and no amulet of loss helps, every unjustified '
  .. 'kill costs you gold (without it you deal less damage), only public dungeon runs are open to you, and bounties and work orders are paused.\n\n'
  .. 'Say !frag for the exact numbers.'

function init()
  connect(g_game, { onGameStart = online,
                    onUnjustifiedPointsChange = refresh })
  connect(LocalPlayer, { onSkullChange = onSkullChange } )

  unjustifiedPointsButton = modules.client_topmenu.addRightGameToggleButton('unjustifiedPointsButton',
    tr('Unjustified Kills'), '/images/topbuttons/unjustifiedpoints', toggle)
  unjustifiedPointsButton:setOn(true)
  unjustifiedPointsButton:hide()

  unjustifiedPointsWindow = g_ui.loadUI('unjustifiedpoints', modules.game_interface.getRightPanel())
  unjustifiedPointsWindow:disableResize()
  unjustifiedPointsWindow:setup()

  contents = unjustifiedPointsWindow:getChildById('contentsPanel')
  contents.killsBar:setTooltip(RULES)

  if g_game.isOnline() then
    online()
  end
end

function terminate()
  disconnect(g_game, { onGameStart = online,
                       onUnjustifiedPointsChange = refresh })
  disconnect(LocalPlayer, { onSkullChange = onSkullChange } )

  unjustifiedPointsWindow:destroy()
  unjustifiedPointsButton:destroy()
  contents = nil
end

function onMiniWindowClose()
  unjustifiedPointsButton:setOn(false)
end

function toggle()
  if unjustifiedPointsButton:isOn() then
    unjustifiedPointsWindow:close()
    unjustifiedPointsButton:setOn(false)
  else
    unjustifiedPointsWindow:open()
    unjustifiedPointsButton:setOn(true)
  end
end

function online()
  if g_game.getFeature(GameUnjustifiedPoints) then
    unjustifiedPointsButton:show()
  else
    unjustifiedPointsButton:hide()
    unjustifiedPointsWindow:close()
  end

  refresh()
end

function onSkullChange(localPlayer, skull)
  if localPlayer:isLocalPlayer() then
    refresh()
  end
end

function refresh()
  local localPlayer = g_game.getLocalPlayer()
  if not localPlayer then return end

  local points = g_game.getUnjustifiedPoints()
  local skull = localPlayer:getSkull()
  local lasting = skull == SkullRed or skull == SkullBlack

  if lasting then
    local days = points.skullTime
    contents.skullIcon:setIcon(getSkullImagePath(skull))
    contents.skullLabel:setText(days == 1 and tr('1 day left') or tr('%d days left', days))
    contents.skullLabel:setTooltip(tr('Your skull goes once every unjustified kill is forgiven. Say !frag for the details.'))
  else
    contents.skullIcon:setIcon('')
    contents.skullLabel:setText(tr('None'))
    contents.skullLabel:setTooltip(tr('You have no red or black skull.'))
  end

  local left = points.killsDayRemaining
  local bar = contents.killsBar
  contents.nextIcon:setIcon(getSkullImagePath(getNextSkullId(skull)))
  bar:setValue(points.killsDay, 0, 100)
  if skull == SkullBlack then
    bar:setText(tr('Black skull'))
  else
    bar:setText(left == 1 and tr('1 kill left') or tr('%d kills left', left))
  end
  bar:setBackgroundColor(skull == SkullBlack and '#7a2a22' or left <= 1 and '#a8642a' or '#5d7a35')
end
