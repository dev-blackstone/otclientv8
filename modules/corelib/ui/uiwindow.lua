-- @docclass
UIWindow = extends(UIWidget, "UIWindow")

function UIWindow.create()
  local window = UIWindow.internalCreate()
  window:setTextAlign(AlignTopCenter)
  window:setDraggable(true)  
  window:setAutoFocusPolicy(AutoFocusFirst)
  return window
end

function UIWindow:onKeyDown(keyCode, keyboardModifiers)
  if keyboardModifiers == KeyboardNoModifier then
    if keyCode == KeyEnter then
      signalcall(self.onEnter, self)
    elseif keyCode == KeyEscape then
      signalcall(self.onEscape, self)
    end
  end
end

-- The up and down keys move through the list of a window: a TextList (the focused entry), or the rows of our own
-- windows (a panel 'list' whose rows have an onClick and a 'mark'; the picked one is on).
local function isListRow(row)
  return row:isVisible() and row.onClick ~= nil and row:getChildById('mark') ~= nil
end

local function moveInRows(list, step)
  local rows, picked = {}, nil
  for _, row in ipairs(list:getChildren()) do
    if isListRow(row) then
      table.insert(rows, row)
      if row:isOn() then picked = #rows end
    end
  end
  local row = rows[picked and picked + step or 1]
  if not row then return false end
  row.onClick(row)
  -- most windows fill their list again after a click and put the scroll position back a moment later
  scheduleEvent(function()
    if list:isDestroyed() then return end
    for _, child in ipairs(list:getChildren()) do
      if isListRow(child) and child:isOn() then list:ensureChildVisible(child) end
    end
  end, 30)
  return true
end

function UIWindow:onKeyPress(keyCode, keyboardModifiers)
  if keyboardModifiers ~= KeyboardNoModifier or (keyCode ~= KeyUp and keyCode ~= KeyDown) then return false end
  if self.boundKeyPressCombos and self.boundKeyPressCombos[KeyCodeDescs[keyCode]] then return false end  -- has its own
  for _, widget in ipairs(self:recursiveGetChildren()) do
    if widget:isExplicitlyVisible() then
      if widget.arrowKeys and widget:getChildCount() > 0 then
        if keyCode == KeyUp then
          widget:focusPreviousChild(KeyboardFocusReason)
        else
          widget:focusNextChild(KeyboardFocusReason)
        end
        return true
      elseif widget:getId() == 'list' and moveInRows(widget, keyCode == KeyUp and -1 or 1) then
        return true
      end
    end
  end
  return false
end

function UIWindow:onFocusChange(focused)
  if focused then self:raise() end
end

function UIWindow:onDragEnter(mousePos)
  if self.static then
    return false
  end
  self:breakAnchors()
  self.movingReference = { x = mousePos.x - self:getX(), y = mousePos.y - self:getY() }
  return true
end

function UIWindow:onDragLeave(droppedWidget, mousePos)
  -- TODO: auto detect and reconnect anchors
end

function UIWindow:onDragMove(mousePos, mouseMoved)
  if self.static then
    return
  end
  local pos = { x = mousePos.x - self.movingReference.x, y = mousePos.y - self.movingReference.y }
  self:setPosition(pos)
  self:bindRectToParent()
end
