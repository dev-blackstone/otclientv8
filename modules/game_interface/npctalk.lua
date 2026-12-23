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

function npcTalkInit()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_NPC_TALK, onNpcTalkOpcode)
end

function npcTalkTerminate()
  pcall(ProtocolGame.unregisterExtendedJSONOpcode, OPCODE_NPC_TALK)
end
