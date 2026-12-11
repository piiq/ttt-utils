local ttt = require("ttt")
local editor = require("ttt.editor")
local events = require("ttt.events")

local function rune_count(text)
  local _, count = text:gsub("[^\128-\191]", "")
  return count
end

local function single_cursor()
  assert(#editor.get_cursors() == 1,
    "Press Escape to collapse cursors first. TTT 2.0.0 does not expose secondary selections to plugins.")
end

local function duplicate()
  single_cursor()
  local selection = editor.selection()
  local text = editor.selection_text()
  if not selection.active or text == "" then
    assert(ttt.exec_command("editor.duplicateLine"), "Duplicate Line command is unavailable")
    return
  end
  local line, col = selection.end_line, selection.end_col
  editor.insert(line, col, text)
  local _, breaks = text:gsub("\n", "")
  local tail = text:match("([^\n]*)$")
  local end_col = breaks == 0 and col + rune_count(text) or rune_count(tail) + 1
  editor.set_selection(line, col, line + breaks, end_col)
end

local function select_line()
  single_cursor()
  local selection, cursor = editor.selection(), editor.cursor()
  local first = selection.active and selection.start_line or cursor.line
  local last = selection.active and selection.end_line or cursor.line
  last = last + 1
  if last > editor.line_count() then
    last = editor.line_count()
    editor.set_selection(first, 1, last, rune_count(editor.get_line(last)) + 1)
  else
    editor.set_selection(first, 1, last, 1)
  end
end

local bindings = {
    { key = "ctrl+shift+d", command = "sublime.duplicate" },
    { key = "ctrl+l", command = "sublime.selectLine" },
    { key = "ctrl+shift+l", command = "editor.splitSelectionToLines" },
    { key = "ctrl+shift+k", command = "editor.deleteLine" },
    { key = "ctrl+shift+enter", command = "editor.insertLineAbove" },
    { key = "ctrl+shift+s", command = "file.saveAs" },
    { key = "ctrl+shift+z", command = "editor.redo" },
    { key = "ctrl+tab", command = "tab.next" },
    { key = "ctrl+shift+tab", command = "tab.prev" },
    { key = "ctrl+shift+t", command = "tab.reopenClosed" },
    { key = "ctrl+alt+up", command = "multicursor.addCursorAbove" },
    { key = "ctrl+alt+down", command = "multicursor.addCursorBelow" },
    { key = "ctrl+k ctrl+u", command = "editor.upperCase" },
    { key = "ctrl+k ctrl+l", command = "editor.lowerCase" },
    { key = "ctrl+k ctrl+j", command = "editor.joinLines" },
    { key = "ctrl+k ctrl+b", command = "sidebar.toggle" },
}
local by_key = {}
for _, binding in ipairs(bindings) do by_key[binding.key] = binding.command end

ttt.register({
  commands = {
    { id = "sublime.duplicate", title = "Sublime: Duplicate selection or line", handler = duplicate },
    { id = "sublime.selectLine", title = "Sublime: Select line", handler = select_line },
  },
  keybindings = bindings,
})

-- TTT's native editing keys run before registered global keybindings.
events.on("key.press", function(event)
  local key = event.key:gsub("^Ctrl%-", ""):lower()
  local modifiers = event.mod or ""
  if key == "backtab" then key = "tab"; modifiers = modifiers == "" and "shift" or modifiers .. "+shift" end
  local command = by_key[(modifiers ~= "" and modifiers .. "+" or "") .. key]
  if command then
    if command == "sublime.duplicate" then duplicate()
    elseif command == "sublime.selectLine" then select_line()
    else assert(ttt.exec_command(command), "Command is unavailable: " .. command) end
    return true
  end
  return false
end)
