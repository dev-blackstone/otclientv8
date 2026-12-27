-- Talk to one NPC directly (server: data/lib/custom/functions/npc_talk.lua, extended opcode 22): only that NPC answers,
-- also when others stand close by. Triggers: right-click on an NPC (classic control) and "Talk to" in its menu.
-- Stock clients use !talk <name>.
local OPCODE_NPC_TALK = 22
local TALK_DISTANCE = 3  -- only for showing the menu entry; the server checks it again

function canTalkToNpc(creature)
  if not creature or not creature:isNpc() then return false end
  local player = g_game.getLocalPlayer()
  local own, position = player and player:getPosition(), creature:getPosition()
  return own and position and own.z == position.z
    and math.max(math.abs(own.x - position.x), math.abs(own.y - position.y)) <= TALK_DISTANCE
end

function talkToNpc(creature)
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_NPC_TALK, {action = 'talk', id = creature:getId()})
  end
end

local function onNpcTalkOpcode(protocol, opcode, data)
  if type(data) ~= 'table' or data.action ~= 'talk' then return end
  if data.code == '200' then
    modules.game_console.selectNpcTab()
  elseif type(data.message) == 'string' then
    modules.game_textmessage.displayFailureMessage(data.message)
  end
end

-- Answers to click: when an NPC asks something, a check and a cross, or the keywords of its question, float above it
-- until one is clicked, the NPC says something else or the player walks away. A click says the word to the NPC. Only
-- the asked player sees them.
local ANSWER_TIME = 60000
local MAX_ANSWERS = 12
local MAX_ROW_WIDTH = 380  -- more answers go into a second row
local ANSWER_SPACING = 4
local answerPanel = nil
local answerEvent = nil

function hideNpcAnswers()
  removeEvent(answerEvent)
  answerEvent = nil
  if answerPanel then
    answerPanel:destroy()
    answerPanel = nil
  end
end

-- whether the text asks for yes or no (by its words {yes} or {no}, or by its last question); also for the chat
-- (console.lua), which then ends the line with both words to click
function isYesNoQuestion(text)
  local lower = text:lower()
  if lower:find('{yes}', 1, true) or lower:find('{no}', 1, true) then return true end
  local question = lower:match('([^%.!%?:]*)%?[^%?]*$')
  if not question or question:find('{') then return false end  -- its keywords are the answers
  if not question:find('%w%W+%w') then return false end  -- "Huh?"
  -- "something else I can do for you?" is only politeness
  if question:find('something else', 1, true) or question:find('help you', 1, true) then return false end
  return not table.contains({'how', 'who', 'what', 'where', 'which', 'when', 'why', 'whom', 'whose', 'then'}, question:match('^%W*(%w+)'))
end

-- the words that answer the text, or an empty list
local function answersOf(text)
  if isYesNoQuestion(text) then return {'yes', 'no'} end
  local words, known = {}, {}
  if text:find('?', 1, true) then
    for word in text:gmatch('{([^{}]+)}') do
      if not known[word:lower()] and #words < MAX_ANSWERS then
        known[word:lower()] = true
        table.insert(words, word)
      end
    end
  end
  return words
end

-- keeps the answers above the NPC (its name and what it says), inside the map
local function followNpc(npcId, untilMillis)
  local npc = g_map.getCreatureById(npcId)
  if not npc or not canTalkToNpc(npc) or g_clock.millis() > untilMillis then
    hideNpcAnswers()
    return
  end
  local point = gameMapPanel:getPointAbove(npc)
  answerPanel:setVisible(point.x ~= 0)
  if point.x ~= 0 then
    local map = gameMapPanel:getRect()
    answerPanel:setPosition({
      x = math.max(map.x, math.min(map.x + map.width - answerPanel:getWidth(), point.x - math.floor(answerPanel:getWidth() / 2))),
      y = math.max(map.y, point.y - answerPanel:getHeight() - 4)
    })
  end
  answerEvent = scheduleEvent(function() followNpc(npcId, untilMillis) end, 20)
end

local function onNpcSays(name, level, mode, text, channelId, position)
  if mode ~= MessageModes.NpcFrom and mode ~= MessageModes.NpcFromStartBlock then return end
  hideNpcAnswers()
  if not modules.client_options.getOption('npcAnswerIcons') then return end
  local npc = nil
  local tile = position and g_map.getTile(position)
  for _, creature in ipairs(tile and tile:getCreatures() or {}) do
    if creature:isNpc() and creature:getName() == name then npc = creature end
  end
  local words = npc and answersOf(text) or {}
  if #words == 0 then return end
  answerPanel = g_ui.createWidget('NpcAnswers', gameMapPanel)
  local rows, rowHeight, width = {{width = -ANSWER_SPACING}}, 0, 0
  for _, word in ipairs(words) do
    local button
    if word == 'yes' or word == 'no' then
      button = g_ui.createWidget(word == 'yes' and 'NpcAnswerYes' or 'NpcAnswerNo', answerPanel)
      button:setTooltip(word == 'yes' and tr('Yes') or tr('No'))
    else
      button = g_ui.createWidget('NpcAnswerTag', answerPanel)
      button:setText(word)
      button:setWidth(math.max(36, button:getTextSize().width + 14))
    end
    button:addAnchor(AnchorLeft, 'parent', AnchorLeft)
    button:addAnchor(AnchorTop, 'parent', AnchorTop)
    local row = rows[#rows]
    if #row > 0 and row.width + ANSWER_SPACING + button:getWidth() > MAX_ROW_WIDTH then
      row = {width = -ANSWER_SPACING}
      table.insert(rows, row)
    end
    table.insert(row, button)
    row.width = row.width + ANSWER_SPACING + button:getWidth()
    rowHeight = math.max(rowHeight, button:getHeight())
    width = math.max(width, row.width)
    button.onClick = function()
      hideNpcAnswers()
      modules.game_console.onConsoleTextClicked(nil, word)
      focusGame()
    end
  end
  for i, row in ipairs(rows) do
    local x = math.floor((width - row.width) / 2)
    for _, button in ipairs(row) do
      button:setMarginLeft(x)
      button:setMarginTop((i - 1) * (rowHeight + ANSWER_SPACING))
      x = x + button:getWidth() + ANSWER_SPACING
    end
  end
  answerPanel:setSize({width = width, height = #rows * (rowHeight + ANSWER_SPACING) - ANSWER_SPACING})
  followNpc(npc:getId(), g_clock.millis() + ANSWER_TIME)
end

function npcTalkInit()
  g_ui.importStyle('npcanswers')
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_NPC_TALK, onNpcTalkOpcode)
  connect(g_game, { onTalk = onNpcSays, onGameEnd = hideNpcAnswers })
end

function npcTalkTerminate()
  hideNpcAnswers()
  disconnect(g_game, { onTalk = onNpcSays, onGameEnd = hideNpcAnswers })
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_NPC_TALK)
end
