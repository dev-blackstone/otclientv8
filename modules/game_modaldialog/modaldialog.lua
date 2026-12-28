modalDialog = nil
lastDialogChoices = 0
lastDialogChoice = 0
lastDialogAnswer = 0

local DUNGEON_WIDTH = 560
local DUNGEON_HEIGHT = 300      -- of the list of monsters, less on a small screen
local DUNGEON_MIN_HEIGHT = 150
local dungeonInfo = nil         -- what lives in a dungeon and drops there, sent right before the question with the number `window`

-- Server: data/lib/custom/functions/instances.lua, opcode 26 action "dungeon" (received in game_textmessage/banner.lua)
function setDungeonInfo(data)
  dungeonInfo = nil
  if type(data.window) == 'number' and type(data.monsters) == 'table' and type(data.items) == 'table' and #data.monsters > 0 then
    dungeonInfo = data
  end
end

local function showDrops(panel, monster, items)
  panel:getChildById('monsterName'):setText(monster.name)
  panel:getChildById('monsterFacts'):setText(tr('%s hitpoints, %s experience', comma_value(tonumber(monster.health) or 0), comma_value(tonumber(monster.experience) or 0)))
  local list = panel:getChildById('dropList')
  list:destroyChildren()
  for _, drop in ipairs(type(monster.loot) == 'table' and monster.loot or {}) do
    local entry = items[drop.item]
    if type(entry) == 'table' then
      local row = g_ui.createWidget('DungeonDrop', list)
      row:getChildById('item'):setItemId(tonumber(entry.id) or 0)
      local count = tonumber(drop.count) or 1
      row:getChildById('name'):setText(tostring(entry.name) .. (count > 1 and ' (1-' .. count .. ')' or ''))
      row:getChildById('chance'):setText(drop.chance and tostring(drop.chance) or '')
      row.itemTooltip = true
      row:setTooltip(type(entry.desc) == 'string' and entry.desc or nil)
    end
  end
  local empty = list:getChildCount() == 0
  panel:getChildById('hint'):setText(empty and tr('It drops nothing.') or monster.boss and tr('The chances depend on the levels of your group.')
    or tr('Your chance per kill. Stronger ones drop more.'))
  panel:getChildById('dropScrollBar'):setValue(0)
end

local function createDungeonPanel(dialog, info)
  local panel = g_ui.createWidget('DungeonPanel', dialog)
  local list = panel:getChildById('monsterList')
  list.onChildFocusChange = function(self, row)
    if row then showDrops(panel, row.monster, info.items) end
  end
  for _, monster in ipairs(info.monsters) do
    local row = g_ui.createWidget('DungeonMonster', list)
    row.monster = monster
    row:getChildById('name'):setText(tostring(monster.name))
    row:getChildById('count'):setText((monster.boss and tr('Boss') .. ', ' or '') .. tr('%d in there', tonumber(monster.count) or 0))
    if monster.boss then
      row:getChildById('name'):setColor('#e6c36a')
    end
    if type(monster.outfit) == 'table' then
      row:getChildById('creature'):setOutfit(monster.outfit)
    end
  end
  list:focusChild(list:getFirstChild())
  return panel
end

function init()
  g_ui.importStyle('modaldialog')

  connect(g_game, { onModalDialog = onModalDialog,
                    onGameEnd = destroyDialog })

  local dialog = rootWidget:recursiveGetChildById('modalDialog')
  if dialog then
    modalDialog = dialog
  end
end

function terminate()
  disconnect(g_game, { onModalDialog = onModalDialog,
                       onGameEnd = destroyDialog })
end

function destroyDialog()
  if modalDialog then
    modalDialog:destroy()
    modalDialog = nil
  end
end

function onModalDialog(id, title, message, buttons, enterButton, escapeButton, choices, priority)
  -- priority parameter is unused, not sure what its use is.
  if modalDialog then
    return
  end

  modalDialog = g_ui.createWidget('ModalDialog', rootWidget)

  local messageLabel = modalDialog:getChildById('messageLabel')
  local choiceList = modalDialog:getChildById('choiceList')
  local choiceScrollbar = modalDialog:getChildById('choiceScrollBar')
  local buttonsPanel = modalDialog:getChildById('buttonsPanel')

  modalDialog:setText(title)
  messageLabel:setText(message)

  local labelHeight
  local choicesWidth = 0  -- the widest choice, so rows are not cut off (up to maximumWidth)
  for i = 1, #choices do
    local choiceId = choices[i][1]
    local choiceName = choices[i][2]

    local label = g_ui.createWidget('ChoiceListLabel', choiceList)
    label.choiceId = choiceId
    label:setText(choiceName)
    label:setPhantom(false)
    if not labelHeight then
      labelHeight = label:getHeight()
    end
    choicesWidth = math.max(choicesWidth, label:getTextSize().width + label:getPaddingLeft() + label:getPaddingRight())
  end
  if #choices > 0 then
    if g_clock.millis() < lastDialogAnswer + 1000 and lastDialogChoices == #choices then
      choiceList:focusChild(choiceList:getChildByIndex(lastDialogChoice))    
    else
      choiceList:focusChild(choiceList:getFirstChild())
    end
  end

  local dungeonPanel
  if dungeonInfo and dungeonInfo.window == id then
    dungeonPanel = createDungeonPanel(modalDialog, dungeonInfo)
  end
  dungeonInfo = nil

  local buttonsWidth = 0
  for i = 1, #buttons do
    local buttonId = buttons[i][1]
    local buttonText = buttons[i][2]

    local button = g_ui.createWidget('ModalButton', buttonsPanel)
    button:setText(buttonText)
    button.onClick = function(self)
                       local focusedChoice = choiceList:getFocusedChild()
                       local choice = 0xFF
                       if focusedChoice then
                         choice = focusedChoice.choiceId
                         lastDialogChoice = choiceList:getChildIndex(focusedChoice)
                         lastDialogAnswer = g_clock.millis()
                       end
                       g_game.answerModalDialog(id, buttonId, choice)
                       destroyDialog()
                     end
    buttonsWidth = buttonsWidth + button:getWidth() + button:getMarginLeft() + button:getMarginRight()
  end

  local additionalHeight = 0
  if #choices > 0 then
    choiceList:setVisible(true)
    choiceScrollbar:setVisible(true)

    additionalHeight = math.min(modalDialog.maximumChoices, math.max(modalDialog.minimumChoices, #choices)) * labelHeight
    additionalHeight = additionalHeight + choiceList:getPaddingTop() + choiceList:getPaddingBottom()
  end

  local horizontalPadding = modalDialog:getPaddingLeft() + modalDialog:getPaddingRight()
  buttonsWidth = buttonsWidth + horizontalPadding
  
  local labelWidth = math.min(600, math.floor(message:len() * 1.5))
  if #choices > 0 then
    -- list padding, the scrollbar and a little air
    choicesWidth = choicesWidth + horizontalPadding + choiceList:getPaddingLeft() + choiceList:getPaddingRight() + choiceScrollbar:getWidth() + 8
  end
  modalDialog:setWidth(dungeonPanel and DUNGEON_WIDTH or math.min(modalDialog.maximumWidth, math.max(buttonsWidth, labelWidth, choicesWidth, modalDialog.minimumWidth)))
  messageLabel:setTextWrap(true)
  if dungeonPanel then
    local room = rootWidget:getHeight() - 90 - messageLabel:getHeight() - 40
    dungeonPanel:setHeight(math.max(DUNGEON_MIN_HEIGHT, math.min(DUNGEON_HEIGHT, room)))
    additionalHeight = additionalHeight + dungeonPanel:getHeight() + dungeonPanel:getMarginTop()
  end
  
  modalDialog:setHeight(90 + additionalHeight + messageLabel:getHeight())

  local enterFunc = function()
    local focusedChoice = choiceList:getFocusedChild()
    local choice = 0xFF
    if focusedChoice then
      choice = focusedChoice.choiceId
      lastDialogChoice = choiceList:getChildIndex(focusedChoice)
      lastDialogAnswer = g_clock.millis()
    end
    g_game.answerModalDialog(id, enterButton, choice)
    destroyDialog()
  end

  local escapeFunc = function()
    local focusedChoice = choiceList:getFocusedChild()
    local choice = 0xFF
    if focusedChoice then
      choice = focusedChoice.choiceId
      lastDialogChoice = choiceList:getChildIndex(focusedChoice)
      lastDialogAnswer = g_clock.millis()
    end
    g_game.answerModalDialog(id, escapeButton, choice)
    destroyDialog()
  end

  choiceList.onDoubleClick = enterFunc

  modalDialog.onEnter = enterFunc
  modalDialog.onEscape = escapeFunc
  
  lastDialogChoices = #choices
end