filename =  nil
loaded = false

function setFileName(name)
  filename = name
end

function isLoaded()
  return loaded
end

function load()
  local version = g_game.getClientVersion()
  local things = g_settings.getNode('things')
  
  local datPath, sprPath
  if things and things["data"] ~= nil and things["sprites"] ~= nil then
    datPath = resolvepath('/things/' .. things["data"])
    sprPath = resolvepath('/things/' .. things["sprites"])
  else
    if filename then
      datPath = resolvepath('/things/' .. filename)
      sprPath = resolvepath('/things/' .. filename)
    else
      datPath = resolvepath('/things/' .. version .. '/Tibia')
      sprPath = resolvepath('/things/' .. version .. '/Tibia')
    end
  end

  local errorMessage = ''
  if not g_things.loadDat(datPath) then
    if not g_game.getFeature(GameSpritesU32) then
      g_game.enableFeature(GameSpritesU32)
      if not g_things.loadDat(datPath) then
        errorMessage = errorMessage .. tr("Unable to load dat file, please place a valid dat in '%s'", datPath) .. '\n'
      end
    else
      errorMessage = errorMessage .. tr("Unable to load dat file, please place a valid dat in '%s'", datPath) .. '\n'
    end
  end
  -- HD sprites option: xBR-upscale the sprites in the client (builds without setUpscale ignore it)
  if g_sprites.setUpscale then
    g_sprites.setUpscale(g_settings.getBoolean('hdSprites'))
  end
  if not g_sprites.loadSpr(sprPath) then
    errorMessage = errorMessage .. tr("Unable to load spr file, please place a valid spr in '%s'", sprPath)
  end

  loaded = (errorMessage:len() == 0)

  if errorMessage:len() > 0 then
    local messageBox = displayErrorBox(tr('Error'), errorMessage)
    addEvent(function() messageBox:raise() messageBox:focus() end)

    g_game.setClientVersion(0)
    g_game.setProtocolVersion(0)
  end
end

-- Client files check: the server says which Tibia.dat/Tibia.spr it expects (opcode 15).
-- Old files would draw new items wrong, so the player is told to update.
local OPCODE_ASSETS = 15

function init()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_ASSETS, function(...) onAssetsOpcode(...) end)
  connect(g_game, { onGameStart = requestAssets })
end

function terminate()
  disconnect(g_game, { onGameStart = requestAssets })
  ProtocolGame.unregisterExtendedJSONOpcode(OPCODE_ASSETS)
end

function requestAssets()
  local protocolGame = g_game.getProtocolGame()
  if protocolGame and g_game.getFeature(GameExtendedOpcode) then
    protocolGame:sendExtendedJSONOpcode(OPCODE_ASSETS, {action = "get"})
  end
end

function onAssetsOpcode(protocol, opcode, data)
  if type(data) ~= "table" or type(data.datSignature) ~= "number" or type(data.sprSignature) ~= "number" then
    return
  end
  if data.datSignature == g_things.getDatSignature() and data.sprSignature == g_sprites.getSprSignature() then
    return
  end
  local version = tonumber(data.version) or 0
  local box = displayErrorBox(tr('Client files outdated'),
    tr('This server uses client files version %d, yours are different.\nItems may look wrong. Please download the current client from the website.', version))
  addEvent(function() box:raise() box:focus() end)
end
