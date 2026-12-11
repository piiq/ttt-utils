local ttt = require("ttt")
local settings = require("ttt.settings")

local function apply()
  settings.set("theme", "plugins/ttt-quiet-green/quiet-green")
  settings.set("editor.menuBar", false)
  settings.set("editor.borderStyle", "none")
  settings.set("editor.transparentBackground", true)
  settings.set("explorer.gitStatusColors", true)
  assert(ttt.exec_command("settings.reload"), "Reload Settings command is unavailable")
end

ttt.register({ commands = {
  { id = "quiet-green.apply", title = "Quiet Green: Apply", handler = apply },
} })
