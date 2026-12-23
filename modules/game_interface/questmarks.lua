-- Marks above NPCs (server: data/lib/custom/functions/quest_marks.lua, extended opcode 23): "!" when you can hand in
-- a mission, "?" when a new one waits. The server decides and sends only changes. Stock clients use !quests.
local OPCODE_QUEST_MARKS = 23
local MARK_FONT = 'rc-marks-18px'  -- drawn by tools/rc-skin/marks-font.mjs
local MARK_COLORS = {['!'] = '#e6c36a', ['?'] = '#e6c36a'}

local marks = {}  -- creature id -> mark

local function showMark(creature)
  local mark = marks[creature:getId()]
  if mark then
    creature:setTitle(mark, MARK_FONT, MARK_COLORS[mark])
  else
    creature:clearTitle()
  end
end

local function onCreatureAppear(creature)
  if creature:isNpc() and marks[creature:getId()] then
    showMark(creature)
  end
end

local function onQuestMarksOpcode(protocol, opcode, data)
  if type(data) ~= 'table' or data.action ~= 'marks' or type(data.marks) ~= 'table' then return end
  for _, entry in ipairs(data.marks) do
    local id = type(entry) == 'table' and tonumber(entry.id)
    if id then
      marks[id] = MARK_COLORS[entry.mark] and entry.mark or nil
      local creature = g_map.getCreatureById(id)
      if creature and creature:isNpc() then
        showMark(creature)
      end
    end
  end
end

local function online()
  marks = {}
  local protocol = g_game.getProtocolGame()
  if protocol then
    protocol:sendExtendedJSONOpcode(OPCODE_QUEST_MARKS, {action = 'hello'})
  end
end

function questMarksInit()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_QUEST_MARKS, onQuestMarksOpcode)
  connect(g_game, { onGameStart = online })
  connect(Creature, { onAppear = onCreatureAppear })
end

function questMarksTerminate()
  disconnect(g_game, { onGameStart = online })
  disconnect(Creature, { onAppear = onCreatureAppear })
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_QUEST_MARKS)
end
