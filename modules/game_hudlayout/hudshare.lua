-- Import and Export windows of the HUD editor (hudshare.otui): a layout goes to a file or the clipboard, and comes
-- from the clipboard, a saved file or another profile. What comes in is untrusted text: decodeState cleans it.

local shareWindow = nil
local refreshEvent = nil
local rowsShown = nil      -- what the import list was built from
local selectedKey = nil

local function profileState(n)
  local path = '/settings/profile_' .. n .. '/hud.json'
  return g_resources.fileExists(path) and decodeState(g_resources.readFileContents(path)) or nil
end

-- the characters of a profile, at most two by name
local function profileCharacters(n)
  local names = modules.client_profiles.getProfileCharacters(n)
  local text = table.concat(names, ', ', 1, math.min(2, #names))
  if #names > 2 then text = tr('%s and %d more', text, #names - 2) end
  return text
end

local function openShareWindow(style)
  hideShareWindow()
  shareWindow = g_ui.createWidget(style, rootWidget)
  shareWindow:raise()
  shareWindow:focus()
  return shareWindow
end

function hideShareWindow()
  if refreshEvent then removeEvent(refreshEvent) end
  refreshEvent, rowsShown, selectedKey = nil, nil, nil
  if not shareWindow then return end
  shareWindow:destroy()
  shareWindow = nil
  focusEditor()
end

-- import --------------------------------------------------------------------

local function selectRow(key)
  selectedKey = key
  for _, row in ipairs(shareWindow:getChildById('list'):getChildren()) do
    row:setChecked(row.key == key)
  end
  shareWindow:getChildById('importButton'):setEnabled(key ~= nil)
end

local function addRow(key, title, detail, state, what)
  local row = g_ui.createWidget('HudImportRow', shareWindow:getChildById('list'))
  row.key, row.state, row.what = key, state, what
  row:getChildById('title'):setText(title)
  row:getChildById('detail'):setText(detail)
  if #title > 45 then row:setTooltip(title) end
  row:setEnabled(state ~= nil)
  row.onClick = function() selectRow(key) end
  row.onDoubleClick = function() selectRow(key) importSelected() return true end
end

-- also run every second: a layout copied, or a file put in the folder, while the window is open shows up
local function refreshImport()
  local clipboard = g_window.getClipboardText()
  local names = savedLayoutNames()
  local now = clipboard .. '\n' .. table.concat(names, '\n')
  if now == rowsShown then return end
  rowsShown = now

  local keep = selectedKey
  local restoreScroll = shareWindow:getChildById('list'):rebuildChildren()
  local state = decodeState(clipboard)
  addRow('clipboard', tr('Clipboard'), state and tr('A copied layout, ready to import') or tr('No layout in it: copy one first'),
    state, tr('HUD layout pasted from the clipboard.'))
  for _, name in ipairs(names) do
    state = readLayout(name)
    addRow('file ' .. name, name, state and tr('Saved file') or tr('This file is not a HUD layout'), state,
      tr('HUD layout "%s" loaded.', name))
  end
  local current = g_settings.getNumber('profile')
  for n = 1, 10 do
    state = n ~= current and profileState(n)
    if state then
      local characters = profileCharacters(n)
      addRow('profile ' .. n, tr('Profile %d', n), characters ~= '' and characters or tr('No character uses it'), state,
        tr('HUD layout of profile %d copied.', n))
    end
  end

  local found = nil
  for _, row in ipairs(shareWindow:getChildById('list'):getChildren()) do
    if row.key == keep and row.state then found = keep end
  end
  restoreScroll()
  selectRow(found)
end

function showImport()
  openShareWindow('HudImportWindow')
  refreshImport()
  refreshEvent = cycleEvent(refreshImport, 1000)
end

function importSelected()
  if not shareWindow or not selectedKey then return end
  for _, row in ipairs(shareWindow:getChildById('list'):getChildren()) do
    if row.key == selectedKey and row.state then
      local state, what = row.state, row.what
      hideShareWindow()
      loadState(state, what)
      return
    end
  end
end

-- export --------------------------------------------------------------------

-- the picked layout: this one as it is now, or the saved one of another profile
local function exportState()
  local option = shareWindow:getChildById('source'):getCurrentOption()
  if not option or option.data == g_settings.getNumber('profile') then return currentState() end
  return profileState(option.data)
end

function updateExportWindow()
  if not shareWindow then return end
  local name = cleanLayoutName(shareWindow:getChildById('name'):getText())
  local exists = false
  for _, other in ipairs(savedLayoutNames()) do
    if other:lower() == name:lower() then exists = true end
  end
  local save = shareWindow:getChildById('saveButton')
  save:setText(exists and tr('Replace file') or tr('Save file'))
  save:setEnabled(name ~= '')
  shareWindow:getChildById('hint'):setText(name == '' and tr('The name can have letters, digits, spaces, - and _.')
    or exists and tr('"%s" exists already and would be replaced.', name)
    or tr('Holds places, sizes and bars,\nnot your spells or hotkeys.'))
end

function showExport()
  local window = openShareWindow('HudExportWindow')
  local source = window:getChildById('source')
  local current = g_settings.getNumber('profile')
  source:addOption(tr('This layout (profile %d)', current), current)
  for n = 1, 10 do
    if n ~= current and profileState(n) then
      local characters = profileCharacters(n)
      source:addOption(characters ~= '' and tr('Profile %d: %s', n, characters) or tr('Profile %d', n), n)
    end
  end
  local name = window:getChildById('name')
  source.onOptionChange = function(_, _, n) name:setText(tr('Profile %d', n)) end
  name:setText(tr('Profile %d', current))
  name:focus()
  name:selectAll()
  updateExportWindow()
end

function exportToFile()
  if not shareWindow then return end
  local name = shareWindow:getChildById('name'):getText()
  if cleanLayoutName(name) == '' then return end
  saveLayoutAs(name, exportState())
  hideShareWindow()
end

function exportToClipboard()
  if not shareWindow then return end
  exportLayout(exportState())
  hideShareWindow()
end
