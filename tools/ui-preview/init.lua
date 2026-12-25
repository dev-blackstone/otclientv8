-- UI PREVIEW HARNESS (dev only, never shipped) ----------------------------
-- start.sh copies this to tools/ui-preview/run/init.lua. It boots the normal
-- client modules offline, then polls /bridge/cmd.lua (written by ui.sh) and
-- runs it with the P.* helpers below. Results and screenshots are written to
-- the write dir %APPDATA%/OTClientV8/rc-ui-preview.
APP_NAME = "rc-ui-preview"
APP_VERSION = 1341
DEFAULT_LAYOUT = "retro"
Services = { website = "", updater = "", stats = "", status = "" }
Servers = { Local = "127.0.0.1:7171:1098" }
ALLOW_CUSTOM_SERVERS = false
g_app.setName("RC UI Preview")

g_logger.info(os.date("== ui preview started at %b %d %Y %X"))
g_configs.loadSettings("/config.otml")
g_resources.setLayout(DEFAULT_LAYOUT)

g_modules.discoverModules()
g_modules.ensureModuleLoaded("corelib")
g_modules.autoLoadModules(99)
g_modules.ensureModuleLoaded("gamelib")
g_modules.autoLoadModules(499)
g_modules.ensureModuleLoaded("client")
g_modules.autoLoadModules(999)
g_modules.ensureModuleLoaded("game_interface")
g_modules.autoLoadModules(9999)

-- silent, unless a check is about sound (user, 2026-12-25): then RC_SOUND = true above, or
-- modules.client_options.setOption("enableAudio", true)
modules.client_options.setOption("enableAudio", RC_SOUND == true, true)

-- ---------------------------------------------------------------------------
P = {}
local BRIDGE = "/bridge"
local WRITE = g_resources.getWriteDir():gsub("\\", "/"):gsub("/$", "")
local lastId, pending, logBuf = nil, 0, {}
local current = nil

-- outputs stay in the write dir (%APPDATA%/OTClientV8/rc-ui-preview)
local function exportFile(name) return true end

local function log(...)
  local t = {}
  for i = 1, select('#', ...) do t[#t + 1] = tostring(select(i, ...)) end
  logBuf[#logBuf + 1] = table.concat(t, "\t")
end
P.log = log

function P.root() return g_ui.getRootWidget() end
-- ids are not unique client-wide: search the previewed widget first
function P.find(id)
  if type(id) ~= "string" then return id end
  if current and not current:isDestroyed() then
    local w = current:getId() == id and current or current:recursiveGetChildById(id)
    if w then return w end
  end
  return g_ui.getRootWidget():recursiveGetChildById(id)
end
-- make an existing (module) window the search scope for P.find
function P.focus(id) current = nil; current = P.find(id); return current end

-- describe a widget subtree (layout review without looking at pixels)
function P.tree(w, depth, all)
  w = P.find(w) or g_ui.getRootWidget()
  depth = depth or 4
  local r = w:getRect()
  local n = {
    id = w:getId(), class = w:getClassName(),
    rect = { r.x, r.y, r.width, r.height },
    visible = w:isVisible(), enabled = w:isEnabled(),
  }
  local ok, text = pcall(function() return w:getText() end)
  if ok and text and text ~= "" then n.text = text end
  if depth > 0 then
    local kids = {}
    for _, c in ipairs(w:getChildren()) do
      if all or c:isVisible() then kids[#kids + 1] = P.tree(c, depth - 1, all) end
    end
    if #kids > 0 then n.children = kids end
  end
  return n
end

-- widgets whose rect leaves their parent's rect (clipping / overflow check)
function P.overflow(w)
  w = P.find(w) or g_ui.getRootWidget()
  local out = {}
  local function walk(x)
    for _, c in ipairs(x:getChildren()) do
      if c:isVisible() then
        local a, b = c:getRect(), x:getRect()
        if a.x < b.x or a.y < b.y or a.x + a.width > b.x + b.width or a.y + a.height > b.y + b.height then
          out[#out + 1] = string.format("%s (%s) in %s: %d,%d %dx%d vs %d,%d %dx%d", c:getId(), c:getClassName(),
            x:getId(), a.x, a.y, a.width, a.height, b.x, b.y, b.width, b.height)
        end
        walk(c)
      end
    end
  end
  walk(w)
  return out
end

-- display an .otui file or an otui string as a fresh top-level widget
function P.show(pathOrOtui, parent)
  if current and not current:isDestroyed() and current.__previewOwned then current:destroy() end
  parent = parent or g_ui.getRootWidget()
  if pathOrOtui:find("\n") then
    current = g_ui.loadUIFromString(pathOrOtui, parent)
  else
    current = g_ui.displayUI(pathOrOtui, parent)
  end
  if current then current.__previewOwned = true; current:show(); current:raise(); current:focus() end
  return current
end

-- switch from login screen to the (offline) game interface
function P.game()
  pcall(function() modules.client_entergame.EnterGame.hide() end)
  pcall(function() modules.client_background.hide() end)
  local root = modules.game_interface.getRootPanel()
  -- the map view needs a live world/framebuffer; offline it must stay hidden
  modules.game_interface.getMapPanel():hide()
  root:show()
  root:lower()
end

-- load the 10.98 sprites so UIItem/UICreature widgets render
function P.things()
  g_game.setClientVersion(1098)
  g_game.setProtocolVersion(1098)
  if not modules.game_things.isLoaded() then modules.game_things.load() end
  return modules.game_things.isLoaded()
end

function P.click(id)
  local w = assert(P.find(id), "no widget " .. tostring(id))
  local pos = w:getPosition()
  signalcall(w.onMousePress, w, pos, MouseLeftButton)
  return signalcall(w.onClick, w, pos)
end
function P.text(id, text) assert(P.find(id)):setText(text) end
function P.reload(name) g_modules.getModule(name):reload() end
-- reload everything from disk (styles, images, all reloadable modules), like the
-- client's Ctrl+Shift+R; open windows are recreated, so call P.game() etc. again
function P.reloadAll()
  g_textures.clearCache()
  g_modules.reloadModules()
end
function P.debug(on) g_ui.setDebugBoxesDrawing(on ~= false) end
function P.size(w, h) g_window.resize({ width = w, height = h }) end

-- feed fake server data into a module's extended opcode handler
function P.opcode(moduleName, code, data)
  return modules[moduleName].onExtendedOpcode(nil, code, data)
end

-- screenshot; with a widget, its rect (+pad) is measured after layout and
-- ui.sh crops the png to it. Returns the png path.
function P.shot(name, delay, widget, pad)
  name = (name or "shot") .. ".png"
  pad = pad or 8
  pending = pending + 1
  scheduleEvent(function()
    local w = widget and P.find(widget)
    if w then
      local r = w:getRect()
      log(string.format("crop: %s %d %d %d %d", WRITE .. "/" .. name,
        math.max(0, r.x - pad), math.max(0, r.y - pad), r.width + 2 * pad, r.height + 2 * pad))
    end
    g_app.doScreenshot("/" .. name)
    scheduleEvent(function() pending = pending - 1 end, 600)
  end, delay or 150)
  return WRITE .. "/" .. name
end

-- hide login window and background art for a neutral backdrop
function P.clean()
  pcall(function() modules.client_entergame.EnterGame.hide() end)
  pcall(function() modules.client_background.hide() end)
end

function P.wait(ms)
  pending = pending + 1
  scheduleEvent(function() pending = pending - 1 end, ms)
end

local function finish(res)
  local function write()
    if pending > 0 then return scheduleEvent(write, 100) end
    res.log = logBuf
    g_resources.writeFileContents("/bridge_out.json", json.encode(res))
    exportFile("bridge_out.json")
  end
  write()
end

local function poll()
  scheduleEvent(poll, 200)
  if BRIDGE == "" or not g_resources.fileExists("/bridge/cmd.lua") then return end
  local src = g_resources.readFileContents("/bridge/cmd.lua")
  local id = src and src:match("^%-%-id:(%S+)")
  if not id or id == lastId then return end
  lastId, logBuf = id, {}
  local fn, err = loadstring(src, "=cmd")
  local res = { id = id }
  if not fn then
    res.ok, res.err = false, err
  else
    setfenv(fn, setmetatable({ print = log }, { __index = _G }))
    local ok, ret = xpcall(fn, debug.traceback)
    res.ok = ok
    if not ok then res.err = ret
    elseif type(ret) == "function" then
      -- returned function runs after layout has settled (rects are final)
      pending = pending + 1
      return scheduleEvent(function()
        local ok2, r2 = xpcall(ret, debug.traceback)
        res.ok = ok2
        if ok2 then res.ret = r2 else res.err = r2 end
        pending = pending - 1
        finish(res)
      end, 150)
    else res.ret = ret end
  end
  finish(res)
end

scheduleEvent(function()
  g_window.resize({ width = 1280, height = 800 })
  poll()
end, 500)
