-- TODO: find another hotkey for this. Ctrl+Z will be reserved to undo on textedits.
HOTKEY = 'Ctrl+Z'

bugReportWindow = nil
bugTextEdit = nil

function init()
  g_ui.importStyle('bugreport')

  bugReportWindow = g_ui.createWidget('BugReportWindow', rootWidget)
  bugReportWindow:hide()

  bugTextEdit = bugReportWindow:getChildById('bugTextEdit')
  -- a report belongs to the character's session: close it on logout
  connect(g_game, { onGameEnd = hideOnLogout })

  Keybind.new("Dialogs", "Open Bugreport", HOTKEY, "")
  Keybind.bind("Dialogs", "Open Bugreport", {
    {
      type = KEY_DOWN,
      callback = show,
    }
  }, modules.game_interface.getRootPanel())
end

function hideOnLogout()
  bugReportWindow:hide()
end

function terminate()
  disconnect(g_game, { onGameEnd = hideOnLogout })
  Keybind.delete("Dialogs", "Open Bugreport")

  bugReportWindow:destroy()
end

function doReport()
  g_game.reportBug(bugTextEdit:getText())
  bugReportWindow:hide()
  modules.game_textmessage.displayGameMessage(tr('Bug report sent.'))
end

function show()
  if g_game.isOnline() then
    bugTextEdit:setText('')
    bugReportWindow:show()
    bugReportWindow:raise()
    bugReportWindow:focus()
  end
end
