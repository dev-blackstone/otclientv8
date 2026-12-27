-- Gameplay sounds, all worked out in the client:
--  * magic effects and missiles the server already sends -> combat sounds, panned and
--    quieter with distance (mapping in /sounds/rc/sounds.json)
--  * the ground under the own character -> footsteps (sounds.json "steps", surfaces in grounds.json)
--  * health drops, low health/mana, level up, private messages, loot -> events
--  * area music and ambience from /sounds/rc/areas.json, cross-faded, with optional battle music
-- Every category has its own on/off switch and volume in the Sound options.

local SOUND_DIR = "/sounds/rc/"
local SOUNDS_FILE = SOUND_DIR .. "sounds.json"
local AREAS_FILE = SOUND_DIR .. "areas.json"
local GROUNDS_FILE = SOUND_DIR .. "grounds.json"  -- surface -> client ids of its grounds (tools/sounds/ground_surfaces.py)

local MAX_VOICES = 16        -- effect sounds playing at once
local MAX_DISTANCE = 15      -- tiles; farther effects are not heard
local DEFAULT_THROTTLE = 70  -- ms between two plays of the same file
local MUSIC_FADE = 3         -- seconds
local BATTLE_LINGER = 10000  -- ms battle music keeps going after the last fight action
local LOW_HEALTH = 0.25
local LOW_MANA = 0.20

local CATEGORIES = {
  music     = { enable = "enableAreaMusic",      volume = "musicVolume", base = 0.95 },
  ambient   = { enable = "enableAmbientSound",   volume = "ambientSoundVolume", base = 0.95 },
  combat    = { enable = "enableCombatSound",    volume = "combatSoundVolume", base = 0.85 },
  damage    = { enable = "enableDamageSound",    volume = "damageSoundVolume", base = 0.85 },
  interface = { enable = "enableInterfaceSound", volume = "interfaceSoundVolume", base = 0.85 },
  work      = { enable = "enableWorkSound",      volume = "workSoundVolume", base = 0.85 },
  step      = { enable = "enableStepSound",      volume = "stepSoundVolume", base = 0.85 },
}

-- every sound belongs to a group that can be switched off on its own (Sound > Individual sounds)
SOUND_GROUPS = {
  { id = "weaponHits",     category = "combat",    label = "Weapon hits" },
  { id = "blood",          category = "combat",    label = "Hits on creatures" },
  { id = "blocks",         category = "combat",    label = "Blocks and misses" },
  { id = "spells",         category = "combat",    label = "Spells and magic" },
  { id = "missiles",       category = "combat",    label = "Arrows and missiles" },
  { id = "damageReceived", category = "damage",    label = "Taking damage" },
  { id = "lowHealth",      category = "damage",    label = "Low health warning" },
  { id = "lowMana",        category = "damage",    label = "Low mana warning" },
  { id = "levelUp",        category = "interface", label = "Level up" },
  { id = "privateMessage", category = "interface", label = "Private messages" },
  { id = "loot",           category = "interface", label = "Loot message (on every kill)", defaultOff = true },
  { id = "grab",           category = "interface", label = "Picking up and moving items" },
  { id = "coins",          category = "interface", label = "Coins" },
  { id = "eating",         category = "interface", label = "Eating" },
  { id = "woodcutting",    category = "work",      label = "Woodcutting" },
  { id = "mining",         category = "work",      label = "Mining" },
  { id = "harvesting",     category = "work",      label = "Harvesting" },
  { id = "toolBreak",      category = "work",      label = "Broken tools" },
  { id = "smithing",       category = "work",      label = "Smithing" },
  { id = "cooking",        category = "work",      label = "Cooking" },
  { id = "alchemy",        category = "work",      label = "Alchemy" },
  { id = "enchanting",     category = "work",      label = "Enchanting" },
  { id = "crafting",       category = "work",      label = "Other crafting" },
}
-- group id -> true (switched off) or false (switched on); groups not in it use their default
local groupsOff = {}
local defaultOff = {}
for _, group in ipairs(SOUND_GROUPS) do
  if group.defaultOff then defaultOff[group.id] = true end
end

function isGroupOn(id)
  if groupsOff[id] ~= nil then return not groupsOff[id] end
  return not defaultOff[id]
end

function setGroupOn(id, on)
  groupsOff[id] = not on
  g_settings.setNode("soundGroupsOff", groupsOff)
end

-- every group back to its default (Options > Reset all settings)
function resetGroups()
  groupsOff = {}
  g_settings.setNode("soundGroupsOff", groupsOff)
  buildGroupOptions()
end

-- the group of a sound when sounds.json does not name one
local function defaultGroup(file)
  if file:find("^combat/hit") then return "weaponHits" end
  if file:find("^combat/flesh") then return "blood" end
  if file:find("^combat/block") or file:find("^combat/poff") then return "blocks" end
  if file:find("^missile/") then return "missiles" end
  if file:find("^work/tool_break") then return "toolBreak" end
  return "spells"
end

-- used until client_options has loaded its values
local DEFAULTS = {
  enableAudio = true, masterVolume = 100, volumeStep = 100,
  enableAreaMusic = true, musicVolume = 60,
  enableAmbientSound = true, ambientSoundVolume = 60,
  enableCombatSound = true, combatSoundVolume = 80, combatSoundOthers = true,
  enableDamageSound = true, damageSoundVolume = 80,
  enableInterfaceSound = true, interfaceSoundVolume = 70,
  enableWorkSound = true, workSoundVolume = 70,
  enableStepSound = true, stepSoundVolume = 50,
  enableBattleMusic = true, muteInBackground = false,
}

local config = { effects = {}, missiles = {}, events = {} }
local areas = { areas = {} }
local surfaces = {}    -- client id of a ground -> surface ("stone", "snow", ...; "none" is silent)
local available = {}   -- file -> true when the .ogg exists
local voices = {}
local lastPlayed = {}
local tracks = { music = {}, ambient = {} }
local currentArea = nil
local lastCombat = 0
local lastHealth, lastMana = nil, nil
local lowHealthWarned, lowManaWarned = false, false
local mutedByFocus = false
local cycle = nil

local function opt(key)
  local value = nil
  if modules.client_options and modules.client_options.getOption then
    value = modules.client_options.getOption(key)
  end
  if value == nil then
    value = DEFAULTS[key]
  end
  return value
end

local function categoryGain(category)
  if not g_sounds or not opt("enableAudio") or mutedByFocus then
    return 0
  end
  local cat = CATEGORIES[category]
  if not cat or not opt(cat.enable) then
    return 0
  end
  return (opt("masterVolume") / 100) * (opt("volumeStep") / 100) * (opt(cat.volume) / 100) * cat.base
end

-- "file" | ["file", ...] | { files = [...], gain, pitch, throttle, category }
local function normalize(entry, category)
  if type(entry) == "string" then
    entry = { files = { entry } }
  elseif type(entry) == "table" and entry[1] ~= nil then
    entry = { files = entry }
  elseif type(entry) ~= "table" or type(entry.files) ~= "table" then
    return nil
  end
  local files = {}
  for _, file in ipairs(entry.files) do
    if type(file) == "string" and available[file] then
      table.insert(files, file)
    end
  end
  if #files == 0 then
    return nil
  end
  return {
    files = files,
    gain = tonumber(entry.gain) or 1,
    pitch = tonumber(entry.pitch) or 0,
    throttle = tonumber(entry.throttle) or DEFAULT_THROTTLE,
    category = CATEGORIES[entry.category] and entry.category or category,
    group = type(entry.group) == "string" and entry.group or nil,
    -- only when it shows on the player's own tile (teleport: monsters spawn with it too)
    onlySelf = entry.onlySelf == true,
  }
end

local function fileExists(file)
  return g_resources.fileExists(SOUND_DIR .. file .. ".ogg")
end

local function collectFiles(entry, into)
  if type(entry) == "string" then
    into[entry] = true
  elseif type(entry) == "table" then
    for _, file in ipairs(entry.files or entry) do
      if type(file) == "string" then
        into[file] = true
      end
    end
  end
end

local function readJson(path)
  if not g_resources.fileExists(path) then
    return nil
  end
  local ok, data = pcall(function() return json.decode(g_resources.readFileContents(path)) end)
  if not ok or type(data) ~= "table" then
    g_logger.warning("game_sounds: cannot read " .. path)
    return nil
  end
  return data
end

local function loadConfig()
  config = { effects = {}, missiles = {}, events = {}, work = {}, steps = {} }
  surfaces = {}
  areas = { areas = {} }
  available = {}

  local raw = readJson(SOUNDS_FILE) or {}
  local rawAreas = readJson(AREAS_FILE) or {}

  -- check which files exist once, so missing sounds stay silent instead of logging errors
  local files = {}
  for _, group in ipairs({ "effects", "missiles", "events", "work", "steps" }) do
    for _, entry in pairs(raw[group] or {}) do
      collectFiles(entry, files)
    end
  end
  for file in pairs(files) do
    if fileExists(file) then
      available[file] = true
      g_sounds.preload(SOUND_DIR .. file)
    end
  end

  local node = g_settings.getNode("soundGroupsOff")
  groupsOff = type(node) == "table" and node or {}

  for id, entry in pairs(raw.effects or {}) do
    local e = normalize(entry, "combat")
    if e then e.group = e.group or defaultGroup(e.files[1]) end
    config.effects[tonumber(id) or -1] = e
  end
  for id, entry in pairs(raw.missiles or {}) do
    local e = normalize(entry, "combat")
    if e then e.group = e.group or "missiles" end
    config.missiles[tonumber(id) or -1] = e
  end
  for name, entry in pairs(raw.events or {}) do
    local e = normalize(entry, "interface")
    if e then e.group = e.group or name end
    config.events[name] = e
  end
  -- "<kind>:<result>" or just "<kind>"
  for name, entry in pairs(raw.work or {}) do
    local e = normalize(entry, "work")
    if e then e.group = e.group or (name:find(":break$") and "toolBreak") or name:match("^[^:]+") end
    config.work[name] = e
  end
  for name, entry in pairs(raw.steps or {}) do
    config.steps[name] = normalize(entry, "step")
  end
  for surface, ids in pairs(readJson(GROUNDS_FILE) or {}) do
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      surfaces[id] = surface
    end
  end

  local function track(value)
    if type(value) == "string" and fileExists(value) then
      return value
    end
    return nil
  end
  local function place(value)
    if type(value) ~= "table" then
      return nil
    end
    return { name = value.name, music = track(value.music), ambient = track(value.ambient),
             battleMusic = value.battleMusic ~= false }
  end
  areas.default = place(rawAreas.default) or {}
  areas.underground = place(rawAreas.underground)
  areas.battle = type(rawAreas.battle) == "table" and track(rawAreas.battle.music) or nil
  for _, value in ipairs(type(rawAreas.areas) == "table" and rawAreas.areas or {}) do
    local area = place(value)
    if area and type(value.rects) == "table" then
      area.rects = {}
      for _, r in ipairs(value.rects) do
        if type(r) == "table" and tonumber(r[1]) and tonumber(r[2]) and tonumber(r[3]) and tonumber(r[4]) then
          table.insert(area.rects, { math.min(r[1], r[3]), math.min(r[2], r[4]), math.max(r[1], r[3]), math.max(r[2], r[4]) })
        end
      end
      local floors = type(value.floors) == "table" and value.floors or { 0, 15 }
      area.minZ = tonumber(floors[1]) or 0
      area.maxZ = tonumber(floors[2]) or area.minZ
      area.priority = tonumber(value.priority) or 0
      if #area.rects > 0 then
        table.insert(areas.areas, area)
      end
    end
  end
end

local function pruneVoices()
  for i = #voices, 1, -1 do
    if not voices[i]:isPlaying() then
      table.remove(voices, i)
    end
  end
end

-- plays one entry; pos (optional) is where it happens on the map
local function playEntry(entry, pos)
  if not entry then
    return nil
  end
  if entry.group and not isGroupOn(entry.group) then
    return nil
  end
  local gain = categoryGain(entry.category) * entry.gain
  if gain <= 0.01 then
    return nil
  end

  local dx, dy = 0, 0
  if pos then
    local player = g_game.getLocalPlayer()
    local ppos = player and player:getPosition()
    if not ppos or ppos.z ~= pos.z then
      return nil
    end
    dx, dy = pos.x - ppos.x, pos.y - ppos.y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > MAX_DISTANCE then
      return nil
    end
    gain = gain / (1 + distance * 0.12)
  end

  local file = entry.files[math.random(#entry.files)]
  local now = g_clock.millis()
  -- an area spell shows its effect on many tiles at once: one sound, not one per variant on top of each other
  local last = math.max(lastPlayed[file] or 0, entry.lastPlayed or 0)
  if last > 0 and now - last < entry.throttle then
    return nil
  end
  pruneVoices()
  if #voices >= MAX_VOICES then
    return nil
  end

  local source = g_sounds.play(SOUND_DIR .. file, 0, gain)
  if not source then
    return nil
  end
  lastPlayed[file] = now
  entry.lastPlayed = now
  if entry.pitch > 0 then
    source:setPitch(1 + (math.random() * 2 - 1) * entry.pitch)
  end
  -- pan only: a point on a unit circle in front of the listener keeps the volume
  local angle = math.max(-1, math.min(1, dx / 8)) * 1.1
  source:setSpatialPosition(math.sin(angle), 0, -math.cos(angle))
  table.insert(voices, source)
  return source
end

local function samePos(a, b)
  return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

-- an effect or missile is "own" when it starts or lands on the player or on the player's target
local function isOwn(pos)
  local player = g_game.getLocalPlayer()
  if player and samePos(player:getPosition(), pos) then
    return true
  end
  local target = g_game.getAttackingCreature()
  return target ~= nil and samePos(target:getPosition(), pos)
end

-- blood and hit-area effects come with any damage, spells included: their weapon sound only plays
-- when no spell effect or missile hits the same tile shortly before or after
local HIT_EFFECTS = { [1] = true, [10] = true }
local SPELL_WINDOW = 400 -- ms
local spellHits = {} -- "x,y,z" -> time of the last spell effect or missile there

local function posKey(pos)
  return pos.x .. "," .. pos.y .. "," .. pos.z
end

local function spellHitNear(pos)
  local t = spellHits[posKey(pos)]
  return t ~= nil and g_clock.millis() - t < SPELL_WINDOW
end

local function markSpellHit(pos)
  local now = g_clock.millis()
  spellHits[posKey(pos)] = now
  for key, t in pairs(spellHits) do
    if now - t > SPELL_WINDOW then spellHits[key] = nil end
  end
end

local function onMagicEffect(pos, id)
  local entry = config.effects[id]
  if not entry then
    return
  end
  if entry.onlySelf then
    local player = g_game.getLocalPlayer()
    if not player or not samePos(player:getPosition(), pos) then
      return
    end
  end
  local own = isOwn(pos)
  if own then
    lastCombat = g_clock.millis()
  elseif not opt("combatSoundOthers") then
    return
  end
  if not HIT_EFFECTS[id] then
    markSpellHit(pos)
    playEntry(entry, pos)
    return
  end
  if spellHitNear(pos) then
    return
  end
  -- the spell effect may follow the damage in the same packet: wait a moment
  local at = { x = pos.x, y = pos.y, z = pos.z }
  scheduleEvent(function()
    if not spellHitNear(at) then
      playEntry(entry, at)
    end
  end, 60)
end

local function onDistanceMissile(fromPos, toPos, id)
  local entry = config.missiles[id]
  if not entry then
    return
  end
  local own = isOwn(fromPos) or isOwn(toPos)
  if own then
    lastCombat = g_clock.millis()
  elseif not opt("combatSoundOthers") then
    return
  end
  markSpellHit(toPos)
  playEntry(entry, fromPos)
end

function playEvent(name, pos)
  return playEntry(config.events[name], pos)
end

-- crafting and gathering (server opcode 14): {work = {kind, result, x, y, z}}
local OPCODE_SOUNDS = 14
local WORK_RESULTS = { hit = true, found = true, ["break"] = true, done = true }

local function onWorkOpcode(protocol, opcode, data)
  onWorkSound(data)
end

function onWorkSound(data)
  local work = type(data) == "table" and data.work
  if type(work) ~= "table" or type(work.kind) ~= "string" or #work.kind > 32 then
    return
  end
  local result = WORK_RESULTS[work.result] and work.result or "done"
  local pos = nil
  if type(work.x) == "number" and type(work.y) == "number" and type(work.z) == "number" then
    pos = { x = work.x, y = work.y, z = work.z }
  end
  local entry = config.work[work.kind .. ":" .. result] or config.work[work.kind]
  if entry then
    playEntry(entry, pos)
  end
end

local function onHealthChange(player, health, maxHealth)
  if maxHealth <= 0 then
    return
  end
  if lastHealth and health < lastHealth then
    lastCombat = g_clock.millis()
    playEvent("damageReceived")
  end
  lastHealth = health
  local low = health / maxHealth < LOW_HEALTH
  if low and not lowHealthWarned then
    playEvent("lowHealth")
  end
  lowHealthWarned = low
end

local function onManaChange(player, mana, maxMana)
  if maxMana <= 0 then
    return
  end
  lastMana = mana
  local low = mana / maxMana < LOW_MANA
  if low and not lowManaWarned then
    playEvent("lowMana")
  end
  lowManaWarned = low
end

local function onLevelChange(player, level, percent, oldLevel)
  if oldLevel and level > oldLevel then
    playEvent("levelUp")
  end
end

-- what food makes a creature say (data/actions/scripts/other/food.lua)
-- and the sound that fits: a crunch, a soft chew (cheese, cake, meat) or a drink
local EATING_WORDS = { ["Crunch."] = "eating", ["Chomp."] = "eating",
                       ["Munch."] = "eating_soft", ["Mmmm."] = "eating_soft", ["Mmmmm!"] = "eating_soft",
                       ["Yum."] = "eating_soft", ["Smack."] = "eating_soft", ["Urgh."] = "eating_soft",
                       ["Gulp."] = "eating_drink", ["Slurp."] = "eating_drink", ["Burp."] = "eating_drink" }

local function onTalk(name, level, mode, text, channelId, pos)
  if mode == MessageModes.PrivateFrom or mode == MessageModes.GamemasterPrivateFrom then
    playEvent("privateMessage")
  elseif (mode == MessageModes.MonsterSay or mode == MessageModes.BarkLow or mode == MessageModes.BarkLoud)
      and EATING_WORDS[text:match("^%S+") or ""] and pos then
    playEvent(EATING_WORDS[text:match("^%S+")], pos)   -- enhanced food adds " So fine."
  end
end

-- the player moves an item (pick up, drop, between bags) or uses gold (changing it): a grab sound, coins
-- clink. Played on the player's own action: a closed bag or a stack that only grows sends no other signal.
local COINS = { [2148] = true, [2152] = true, [2160] = true, [3031] = true, [3035] = true, [3043] = true }
local originalMove, originalUse = nil, nil

local function isCoin(thing)
  return thing and thing.isItem and thing:isItem() and COINS[thing:getId()] == true
end

local function hookItemActions()
  if originalMove then return end
  originalMove, originalUse = g_game.move, g_game.use
  g_game.move = function(thing, ...)
    if thing and thing.isItem and thing:isItem() then
      playEvent(isCoin(thing) and "coins" or "grab")
    end
    return originalMove(thing, ...)
  end
  g_game.use = function(thing, ...)
    if isCoin(thing) then playEvent("coins") end
    return originalUse(thing, ...)
  end
end

local function unhookItemActions()
  if not originalMove then return end
  g_game.move, g_game.use = originalMove, originalUse
  originalMove, originalUse = nil, nil
end

local function onTextMessage(mode, text)
  if mode == MessageModes.Loot then
    playEvent("loot")
  end
end

-- music and ambience --------------------------------------------------------

local function findArea(pos)
  local best = nil
  for _, area in ipairs(areas.areas) do
    if pos.z >= area.minZ and pos.z <= area.maxZ and (not best or area.priority >= best.priority) then
      for _, r in ipairs(area.rects) do
        if pos.x >= r[1] and pos.x <= r[3] and pos.y >= r[2] and pos.y <= r[4] then
          best = area
          break
        end
      end
    end
  end
  if best then
    return best
  end
  if pos.z > 7 and areas.underground then
    return areas.underground
  end
  return areas.default
end

local function setTrack(kind, file)
  local track = tracks[kind]
  local gain = categoryGain(kind)
  if gain <= 0 or not file then
    if track.source then
      track.source:fadeOut(gain <= 0 and 0.5 or MUSIC_FADE)
      track.source = nil
    end
    track.file = file
    return
  end
  if track.source and track.file == file then
    track.source:setGain(gain)
    return
  end
  if track.source then
    track.source:fadeOut(MUSIC_FADE)
  end
  track.file = file
  track.source = g_sounds.play(SOUND_DIR .. file, MUSIC_FADE, gain)
  if track.source then
    track.source:setLooping(true)
  end
end

local function stopTracks(fade)
  for _, track in pairs(tracks) do
    if track.source then
      if fade and fade > 0 then
        track.source:fadeOut(fade)
      else
        track.source:stop()
      end
    end
    track.source = nil
    track.file = nil
  end
end

function isInBattle()
  return g_game.isAttacking() or g_clock.millis() - lastCombat < BATTLE_LINGER
end

function updateMusic()
  if not g_sounds or not g_game.isOnline() then
    return
  end
  local player = g_game.getLocalPlayer()
  if not player then
    return
  end
  local area = findArea(player:getPosition())
  currentArea = area
  local music = area.music
  if areas.battle and area.battleMusic and opt("enableBattleMusic") and isInBattle() then
    music = areas.battle
  end
  setTrack("music", music)
  setTrack("ambient", area.ambient)
end

local function applyGains()
  if not g_sounds then
    return
  end
  updateMusic()
end

local function onCycle()
  local muted = opt("muteInBackground") and not g_window.hasFocus()
  if muted ~= mutedByFocus then
    mutedByFocus = muted
    applyGains()
  else
    updateMusic()
  end
end

-- called by client_options for every sound option
function onOptionChange(key, value)
  if modules.game_inventory and modules.game_inventory.updateVolumeButton then
    modules.game_inventory.updateVolumeButton()
  end
  if key == "enableAudio" and value then
    -- setAudioEnabled(false) stopped every source: start the tracks again
    for _, track in pairs(tracks) do
      track.source = nil
      track.file = nil
    end
  end
  applyGains()
end

-- one step onto a neighbour tile; stairs, teleports and logging in are no steps
local function playStep(newPos, oldPos)
  if not newPos or not oldPos or newPos.z ~= oldPos.z
      or math.max(math.abs(newPos.x - oldPos.x), math.abs(newPos.y - oldPos.y)) ~= 1 then
    return
  end
  local tile = g_map.getTile(newPos)
  local ground = tile and tile:getGround()
  if ground then
    playEntry(config.steps[surfaces[ground:getId()] or "default"])
  end
end

local function onPositionChange(creature, newPos, oldPos)
  if newPos then
    updateMusic()
    playStep(newPos, oldPos)
  end
end

local function onGameStart()
  local player = g_game.getLocalPlayer()
  lastHealth = player and player:getHealth() or nil
  lastMana = player and player:getMana() or nil
  lowHealthWarned = player and player:getMaxHealth() > 0 and player:getHealth() / player:getMaxHealth() < LOW_HEALTH or false
  lowManaWarned = player and player:getMaxMana() > 0 and player:getMana() / player:getMaxMana() < LOW_MANA or false
  lastCombat = 0
  scheduleEvent(applyGains, 500)
  if not cycle then
    cycle = cycleEvent(onCycle, 1000)
  end
end

local function onGameEnd()
  if cycle then
    removeEvent(cycle)
    cycle = nil
  end
  stopTracks(2)
  for _, voice in ipairs(voices) do
    voice:stop()
  end
  voices = {}
  currentArea = nil
end

function getState()
  pruneVoices()
  return {
    area = currentArea and currentArea.name,
    music = tracks.music.file, ambient = tracks.ambient.file,
    musicPlaying = tracks.music.source ~= nil and tracks.music.source:isPlaying(),
    musicGain = tracks.music.source and tracks.music.source:getGain(),
    voices = #voices, battle = isInBattle(), muted = mutedByFocus,
  }
end

function reload()
  loadConfig()
  stopTracks(1)
  applyGains()
end

-- Sound > Individual sounds: a checkbox per group, under a heading per category
local CATEGORY_TITLES = { combat = "Attacks and spells", damage = "Damage", interface = "Interface",
                          work = "Crafting and gathering" }

function buildGroupOptions()
  local panel = modules.client_options and modules.client_options.getSoundGroupsPanel and
                modules.client_options.getSoundGroupsPanel()
  if not panel then
    return
  end
  panel:destroyChildren()
  local note = g_ui.createWidget("Label", panel)
  note:setText(tr("Switch off single kinds of sounds. The volume of each group is in Effects."))
  note:setTextWrap(true)
  note:setHeight(16)
  note:setColor("#a39c91")
  local grid
  local lastCategory
  for _, group in ipairs(SOUND_GROUPS) do
    if group.category ~= lastCategory then
      lastCategory = group.category
      local title = g_ui.createWidget("Label", panel)
      title:setText(tr(CATEGORY_TITLES[group.category] or group.category))
      title:setColor("#dfdfdf")
      title:setMarginTop(4)
      grid = g_ui.createWidget("Panel", panel)
      grid:setLayout(UIGridLayout.create(grid))
      grid:getLayout():setCellSize({ width = 290, height = 18 })
      grid:getLayout():setNumColumns(2)
    end
    local box = g_ui.createWidget("CheckBox", grid)
    box:setId("sound_" .. group.id)
    box:setText(tr(group.label))
    box:setColor("#a39c91")
    box:setChecked(isGroupOn(group.id))
    box.onCheckChange = function(widget, checked) setGroupOn(group.id, checked) end
    grid:setHeight(math.ceil(grid:getChildCount() / 2) * 18)
  end
end

function init()
  if not g_sounds then
    return
  end
  loadConfig()
  buildGroupOptions()
  ProtocolGame.registerExtendedJSONOpcode(OPCODE_SOUNDS, onWorkOpcode)
  connect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd,
                    onMagicEffect = onMagicEffect, onDistanceMissile = onDistanceMissile,
                    onTalk = onTalk, onTextMessage = onTextMessage })
  connect(LocalPlayer, { onHealthChange = onHealthChange, onManaChange = onManaChange,
                         onLevelChange = onLevelChange, onPositionChange = onPositionChange })
  hookItemActions()
  if g_game.isOnline() then
    onGameStart()
  end
end

function terminate()
  if not g_sounds then
    return
  end
  ProtocolGame.unregisterExtendedJSONOpcode(OPCODE_SOUNDS)
  disconnect(g_game, { onGameStart = onGameStart, onGameEnd = onGameEnd,
                       onMagicEffect = onMagicEffect, onDistanceMissile = onDistanceMissile,
                       onTalk = onTalk, onTextMessage = onTextMessage })
  disconnect(LocalPlayer, { onHealthChange = onHealthChange, onManaChange = onManaChange,
                            onLevelChange = onLevelChange, onPositionChange = onPositionChange })
  unhookItemActions()
  onGameEnd()
end
