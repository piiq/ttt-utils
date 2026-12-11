local ttt = require("ttt")
local editor = require("ttt.editor")
local events = require("ttt.events")
local decorations = require("ttt.decorations")
local net = require("ttt.net")
local json = require("ttt.json")
local settings = require("ttt.settings")

local defaults = {
  endpoint = "",
  model = "zeta2.1", automatic = true, debounce_ms = 300, max_tokens = 512,
}
local pending, timer
local generation, requests = 0, 0
local phase, last_result, last_error = "idle", "not requested yet", "none"
local paused = false
local previous = {}

local function config()
  local result = {}
  for key, value in pairs(defaults) do
    local configured = settings.get("zeta." .. key)
    if configured == nil then configured = value end
    result[key] = configured
  end
  return result
end

local function rune_count(text)
  local _, count = text:gsub("[^\128-\191]", "")
  return count
end

local function position(text, offset)
  local prefix = text:sub(1, offset)
  local _, breaks = prefix:gsub("\n", "")
  return breaks + 1, rune_count(prefix:match("([^\n]*)$")) + 1
end

local function byte_offset(lines, cursor)
  local offset = 0
  for row = 1, cursor.line - 1 do offset = offset + #lines[row] + 1 end
  return offset + editor.col_to_byte(lines[cursor.line], cursor.col) - 1
end

local function continuation(byte)
  return byte ~= nil and byte >= 128 and byte < 192
end

local function minimal_edit(before, after)
  local prefix, suffix = 0, 0
  while prefix < #before and prefix < #after and before:byte(prefix + 1) == after:byte(prefix + 1) do
    prefix = prefix + 1
  end
  if prefix == #before and prefix == #after then return nil end
  while continuation(before:byte(prefix + 1)) or continuation(after:byte(prefix + 1)) do prefix = prefix - 1 end
  while suffix < #before - prefix and suffix < #after - prefix and before:byte(#before - suffix) == after:byte(#after - suffix) do
    suffix = suffix + 1
  end
  while suffix > 0 and (continuation(before:byte(#before - suffix + 1)) or continuation(after:byte(#after - suffix + 1))) do
    suffix = suffix - 1
  end
  return { start = prefix, finish = #before - suffix,
    old_text = before:sub(prefix + 1, #before - suffix), new_text = after:sub(prefix + 1, #after - suffix) }
end

local function prompt(text, cursor, path, history)
  local starts = { 1 }
  for index in text:gmatch("()\n") do starts[#starts + 1] = index + 1 end
  local row = 1
  while starts[row + 1] and starts[row + 1] - 1 <= cursor do row = row + 1 end
  local first = starts[math.max(1, row - 3)]
  local finish = starts[row + 5] or #text + 1
  local region = text:sub(first, finish - 1)
  local suffix = text:sub(finish, finish + 11999)
  if suffix:sub(-1) ~= "\n" then suffix = suffix .. "\n" end
  local marked = text:sub(first, cursor) .. "<|user_cursor|>" .. text:sub(cursor + 1, finish - 1)
  local prefix = text:sub(math.max(1, first - 24000), first - 1)
  local result = "<[fim-suffix]>" .. suffix .. "<[fim-prefix]>"
  if history and history ~= "" then result = result .. "<filename>edit_history\n" .. history .. "\n" end
  return result .. "<filename>" .. path:gsub("[\r\n]", " ") .. "\n" .. prefix ..
    "<|marker_1|>" .. marked .. "<|marker_2|>\n<[fim-middle]>", region, first - 1
end

local function history(path, before, after)
  local edit = minimal_edit(before, after)
  if not edit then return "" end
  local line = position(before, edit.start)
  local first = 1
  for index in before:sub(1, edit.start):gmatch("()\n") do first = index + 1 end
  local finish = before:find("\n", edit.finish + 1, true) or #before + 1
  local lead, tail = before:sub(first, edit.start), before:sub(edit.finish + 1, finish - 1)
  local removed, added = lead .. edit.old_text .. tail, lead .. edit.new_text .. tail
  local _, old_breaks = removed:gsub("\n", "")
  local _, new_breaks = added:gsub("\n", "")
  path = path:gsub("^/+", "")
  local result = string.format("--- a/%s\n+++ b/%s\n@@ -%d,%d +%d,%d @@\n-%s\n+%s\n",
    path, path, line, old_breaks + 1, line, new_breaks + 1,
    removed:gsub("\n", "\n-"), added:gsub("\n", "\n+"))
  if #result > 6000 then return "" end
  return result
end

local function parse_prediction(response, region)
  if response.error then error(response.error.message or "Model server returned an error") end
  local choice = response.choices and response.choices[1]
  assert(choice and type(choice.text) == "string", "Response has no choices[1].text")
  assert(choice.finish_reason ~= "length", "Prediction was truncated; increase max_tokens")
  if choice.text:match("^%s*<|marker_1|><|marker_1|>") or choice.text:match("^%s*<|marker_2|><|marker_2|>") then return nil end
  local content = choice.text:match("<|marker_1|>(.-)<|marker_2|>")
  assert(content, "Prediction is missing complete region markers")
  content = content:gsub("<|user_cursor|>", "")
  assert(not content:find("<|marker_%d+|>") and not content:find("<[fim-", 1, true), "Unexpected model control token")
  return minimal_edit(region, content)
end

local function invalidate()
  generation = generation + 1
  if timer then ttt.clear_timeout(timer); timer = nil end
  if pending then last_result = "suggestion dismissed"
  elseif phase == "requesting" then last_result = "request canceled" end
  pending = nil
  decorations.clear()
  phase = paused and "paused" or "idle"
end

local function eligible()
  return editor.file_path() ~= "" and #editor.get_cursors() == 1 and not editor.selection().active and editor.diff() == nil
end

local function show_preview(edit, snapshot, path, cursor)
  local line, col = position(snapshot, edit.start)
  local items = {}
  local first, rest = edit.new_text:match("^([^\n]*)\n(.*)$")
  if not first then first = edit.new_text end
  if first ~= "" then items[#items + 1] = { line = line, col = col, ghost_text = first } end
  if edit.finish > edit.start then
    local end_line, end_col = position(snapshot, edit.finish)
    items[#items + 1] = { line = line, col = col, end_line = end_line, end_col = end_col, style = "reverse" }
  end
  if rest and rest:find("%S") then items[#items + 1] = { line = line, note = rest }
  elseif #items == 0 then items[1] = { line = line, note = edit.new_text == "" and "Delete selected text" or "Insert newline" } end
  decorations.set(path, items)
  pending = { edit = edit, snapshot = snapshot, path = path, line = cursor.line, col = cursor.col }
  phase, last_result = "suggestion", "suggestion ready"
end

local function request(manual)
  local cfg = config()
  if cfg.endpoint == "" then
    phase, last_result, last_error = "unconfigured", "request not sent", "Set zeta.endpoint in settings.json"
    if manual then ttt.notify(last_error, "warning") end
    return
  end
  if not eligible() then
    if manual then ttt.notify("Use one cursor without a selection in a saved file", "warning") end
    return
  end
  local path, cursor = editor.file_path(), editor.cursor()
  local snapshot, lines = editor.buffer_text(), editor.buffer_lines()
  local old = previous[path]
  local body_prompt, region, region_start = prompt(snapshot, byte_offset(lines, cursor), path,
    old and history(path, old, snapshot) or "")
  previous[path] = snapshot
  local token = generation
  phase = "requesting"
  requests = requests + 1
  net.post_async(cfg.endpoint, {
    headers = { ["Content-Type"] = "application/json" },
    body = json.encode({ model = cfg.model, prompt = body_prompt, max_tokens = cfg.max_tokens,
      temperature = 0, stream = false, stop = { "<[end▁of▁sentence]>" } }),
  }, function(response)
    if generation ~= token then return end
    local now = editor.cursor()
    if editor.file_path() ~= path or editor.buffer_text() ~= snapshot or now.line ~= cursor.line or now.col ~= cursor.col or not eligible() then
      invalidate()
      return
    end
    local ok, problem = pcall(function()
      assert(not response.error, response.error)
      assert(response.status >= 200 and response.status < 300, "HTTP " .. response.status .. ": " .. response.body:sub(1, 200))
      local edit = parse_prediction(json.decode(response.body), region)
      last_error = "none"
      if not edit then
        phase, last_result = "idle", "no change suggested by model"
        return
      end
      edit.start, edit.finish = edit.start + region_start, edit.finish + region_start
      show_preview(edit, snapshot, path, cursor)
    end)
    if not ok then
      phase, last_result, last_error = "error", "request failed", tostring(problem)
      ttt.notify(last_error, "error")
    end
  end)
end

local function accept()
  local suggestion = pending
  if not suggestion or not eligible() or editor.file_path() ~= suggestion.path or editor.buffer_text() ~= suggestion.snapshot then
    invalidate()
    ttt.notify("No current suggestion to accept", "warning")
    return
  end
  local edit = suggestion.edit
  local start_line, start_col = position(suggestion.snapshot, edit.start)
  local end_line, end_col = position(suggestion.snapshot, edit.finish)
  local updated = suggestion.snapshot:sub(1, edit.start) .. edit.new_text .. suggestion.snapshot:sub(edit.finish + 1)
  invalidate()
  editor.replace(start_line, start_col, end_line, end_col, edit.new_text)
  assert(editor.buffer_text() == updated, "TTT did not apply the predicted edit")
  local line, col = position(updated, edit.start + #edit.new_text)
  editor.set_cursor(line, col)
  last_result = "accepted"
end

local function status()
  local cfg = config()
  ttt.show_info("Zeta: Status", {
    { key = "State", value = cfg.endpoint == "" and "unconfigured" or phase },
    { key = "Automatic suggestions", value = not paused and cfg.automatic and "on" or "off" },
    { key = "Requests sent", value = tostring(requests) },
    { key = "Last result", value = last_result },
    { key = "Model", value = cfg.model },
    { key = "Endpoint", value = cfg.endpoint == "" and "not configured" or cfg.endpoint },
    { key = "Last error", value = last_error },
  })
end

ttt.register({
  commands = {
    { id = "zeta.request", title = "Zeta: Request suggestion", handler = function() invalidate(); request(true) end },
    { id = "zeta.accept", title = "Zeta: Accept suggestion", handler = accept },
    { id = "zeta.dismiss", title = "Zeta: Dismiss suggestion", handler = invalidate },
    { id = "zeta.status", title = "Zeta: Status", handler = status },
    { id = "zeta.toggle", title = "Zeta: Toggle automatic suggestions", handler = function() paused = not paused; invalidate() end },
  },
})

events.on("editor.change", function()
  invalidate()
  local cfg = config()
  if not paused and cfg.automatic and eligible() then
    timer = ttt.set_timeout(cfg.debounce_ms, function() timer = nil; request(false) end)
  end
end)
events.on("cursor.change", function()
  local cursor = editor.cursor()
  if pending and (cursor.line ~= pending.line or cursor.col ~= pending.col or not eligible()) then invalidate() end
end)
events.on("tab.change", invalidate)
events.on("file.close", function(path) previous[path] = nil; invalidate() end)
events.on("file.open", function(path) if path == editor.file_path() then previous[path] = editor.buffer_text() end end)
events.on("key.press", function(event)
  if event.key == "Tab" and not event.mod and pending then
    accept()
    return true
  end
  if event.key == "Esc" then invalidate() end
  return false
end)
