-- The icon buttons of the game in two windows (user, 2026-12-27): `buttons` opens things (quest log, crafting, shop...),
-- `panelButtons` shows and hides panels (skills, battle list, bags...). The inventory has a button for each of the two.
buttonsWindow = nil
panelsWindow = nil
contentsPanel = nil

-- everything else opens a window of its own and goes into the first one
local PANEL_BUTTONS = {
  skillsButton = true, battleButton = true, vipListButton = true, bagsButton = true, cooldownButton = true,
  questTrackerButton = true, analyzerButton = true, unjustifiedPointsButton = true, healthInfoButton = true,
  inventoryButton = true, minimapButton = true, preyTrackerButton = true,
}
local PER_ROW, ROW_HEIGHT, HEIGHT = 8, 22, 26

local updateEvent = nil

-- only the retro layout has these windows; in the others the buttons stay in the top menu
local function inUse()
  return contentsPanel and contentsPanel.buttons ~= nil
end

local function isClosed(window)
  return window:getSettings('closed') == true
end

function init()
  buttonsWindow = g_ui.loadUI('buttons', modules.game_interface.getRightPanel())
  panelsWindow = g_ui.createWidget('PanelButtonsWindow', modules.game_interface.getRightPanel())
  contentsPanel = buttonsWindow.contentsPanel
  for _, window in ipairs({ buttonsWindow, panelsWindow }) do
    window:disableResize()
    window:setup()
    if not inUse() then window:close() end
  end
  if inUse() then
    if isClosed(buttonsWindow) then setShown(buttonsWindow, false) end
    if isClosed(panelsWindow) then setShown(panelsWindow, false) end
  end
  updateToggles()
end

function terminate()
  removeEvent(updateEvent)
  updateEvent = nil
  buttonsWindow:destroy()
  panelsWindow:destroy()
  buttonsWindow, panelsWindow, contentsPanel = nil, nil, nil
end

-- the windows have forceOpen, so that a full side panel never closes them; only the player does
function setShown(window, shown)
  if shown then
    window:open()
  else
    window.forceOpen = false
    window:close()
    window.forceOpen = true
  end
  updateToggles()
end

function updateToggles()
  if modules.game_inventory and modules.game_inventory.updatePanelToggles then
    modules.game_inventory.updatePanelToggles()
  end
end

function toggleButtons()
  setShown(buttonsWindow, not buttonsWindow:isExplicitlyVisible())
end

function togglePanelButtons()
  setShown(panelsWindow, not panelsWindow:isExplicitlyVisible())
end

function takeButtons(buttons)
  if not inUse() then return end
  for i, button in ipairs(buttons) do
    takeButton(button, true)
  end
  updateOrder()
end

function takeButton(button, dontUpdateOrder)
  if not inUse() then return end
  local window = PANEL_BUTTONS[button:getId()] and panelsWindow or buttonsWindow
  button:setParent(window.contentsPanel.buttons)
  if not button.countsRows then
    -- some are only there in one view or on some servers: the window then has the right number of rows
    button.countsRows = true
    connect(button, { onVisibilityChange = function()
      if not updateEvent then updateEvent = addEvent(function() updateEvent = nil updateOrder() end) end
    end })
  end
  if not dontUpdateOrder then
    updateOrder()
  end
end

function updateOrder()
  if not inUse() then return end
  for _, window in ipairs({ buttonsWindow, panelsWindow }) do
    local panel = window.contentsPanel.buttons
    local children = panel:getChildren()
    table.sort(children, function(a, b)
      return (a.index or 1000) < (b.index or 1000)
    end)
    panel:reorderChildren(children)
    local count = 0
    for _, child in ipairs(children) do
      if child:isExplicitlyVisible() then count = count + 1 end
    end
    local height = HEIGHT + (math.max(1, math.ceil(count / PER_ROW)) - 1) * ROW_HEIGHT
    if window:getHeight() ~= height then window:setHeight(height) end
  end
end
