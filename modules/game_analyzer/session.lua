-- The numbers of one hunting session, without any UI (todo-plan 4.2). Every function takes the time in ms.
--
-- The session starts with the first experience, kill, loot or hit, and its clock stops after PAUSE_MS without any.
-- Hits at most FIGHT_GAP_MS apart belong to one fight. Damage per second counts only fight time: from a fight's
-- first hit to 1 s after its last one, so walking and looting never lower it.

PAUSE_MS = 5 * 60 * 1000
FIGHT_GAP_MS = 4000
TAIL_MS = 1000
BEST_FIGHT_MS = 5000     -- a fight needs this length to count as the best one (one big hit is no fight)
GRAPH_SMOOTH = 3         -- the graph shows the average of this many seconds

function newSession()
  return {
    active = 0, last = nil,                 -- ms counted so far, time of the last activity
    experience = 0, kills = 0, lootValue = 0, taken = 0, healed = 0,
    monsters = {}, items = {},              -- name -> count; "id:name" -> {id, name, count, value}
    damage = 0, summonDamage = 0, maxHit = 0,
    fightTime = 0, fight = nil, bestDps = 0,
    second = 0, idleSeconds = 0, recent = {},   -- the graph: damage of the running second, quiet seconds held back
  }
end

function touch(s, now)
  if s.last then
    s.active = s.active + math.min(now - s.last, PAUSE_MS)
  end
  s.last = now
end

function activeTime(s, now)
  return s.last and s.active + math.min(now - s.last, PAUSE_MS) or 0
end

function isPaused(s, now)
  return s.last ~= nil and now - s.last >= PAUSE_MS
end

function perHour(s, value, now)
  -- the first minute counts as a whole one, else a single kill shows millions per hour
  local ms = math.max(activeTime(s, now), 60 * 1000)
  return math.floor(value * 3600 * 1000 / ms)
end

function addExperience(s, amount, now)
  touch(s, now)
  s.experience = s.experience + amount
end

-- `parts` as the server sends them (opcode 21): client item id, count n, value of one v, text t
function addDrop(s, monster, parts, now)
  touch(s, now)
  s.kills = s.kills + 1
  s.monsters[monster] = (s.monsters[monster] or 0) + 1
  for _, part in ipairs(parts) do
    local id, count, value = tonumber(part.id), tonumber(part.n), tonumber(part.v)
    if id and count and value and count >= 1 and value >= 0 then
      local name = tostring(part.t):gsub('^%d+ ', ''):gsub('^an? ', '')
      local rarity = part.c == 'rarity'
      local key = rarity and id .. ':' .. name or tostring(id)
      local item = s.items[key]
      if not item then
        item = { id = id, name = name, count = 0, value = value, rarity = rarity }
        s.items[key] = item
      end
      if count == 1 then item.name = name end   -- the singular name, once one dropped alone
      item.count = item.count + count
      item.value = value
      s.lootValue = s.lootValue + count * value
    end
  end
end

local function fightLength(fight)
  return fight.last - fight.first + TAIL_MS
end

function fightDps(s)
  return s.fight and math.floor(s.fight.damage * 1000 / fightLength(s.fight)) or 0
end

function averageDps(s)
  local ms = s.fightTime + (s.fight and fightLength(s.fight) or 0)
  return ms > 0 and math.floor(s.damage * 1000 / ms) or 0
end

function inFight(s, now)
  return s.fight ~= nil and now - s.fight.last <= FIGHT_GAP_MS
end

function addHit(s, amount, summon, now)
  touch(s, now)
  if not inFight(s, now) then
    if s.fight then s.fightTime = s.fightTime + fightLength(s.fight) end
    s.fight = { first = now, last = now, damage = 0 }
    s.idleSeconds = 0
  end
  s.fight.last = now
  s.fight.damage = s.fight.damage + amount
  s.damage = s.damage + amount
  s.second = s.second + amount
  if summon then
    s.summonDamage = s.summonDamage + amount
  else
    s.maxHit = math.max(s.maxHit, amount)
  end
  if fightLength(s.fight) >= BEST_FIGHT_MS then
    s.bestDps = math.max(s.bestDps, fightDps(s))
  end
end

function addTaken(s, amount, now)
  touch(s, now)
  s.taken = s.taken + amount
end

function addHealed(s, amount)
  s.healed = s.healed + amount   -- no activity: healing up in town must not run the clock
end

-- once a second: the new graph values. Quiet seconds are held back and only drawn when the fight goes on.
function graphValues(s, now)
  local values = {}
  local function push(damage)
    table.insert(s.recent, damage)
    if #s.recent > GRAPH_SMOOTH then table.remove(s.recent, 1) end
    local sum = 0
    for _, v in ipairs(s.recent) do sum = sum + v end
    table.insert(values, math.floor(sum / #s.recent))
  end
  if s.second > 0 then
    for _ = 1, s.idleSeconds do push(0) end
    push(s.second)
    s.second, s.idleSeconds = 0, 0
  elseif inFight(s, now) then
    s.idleSeconds = s.idleSeconds + 1
  else
    s.idleSeconds = 0
  end
  return values
end
