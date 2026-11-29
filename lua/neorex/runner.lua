local rex = require("neorex.rex")

local M = {}
local selected
local latest_picker
local selection_revision = 0
local open_unconfirmed = false
local percent = 50
local block_id = ("^block:xxxxxxxx%-xxxx%-xxxx%-xxxx%-xxxxxxxxxxxx$"):gsub("x", "%%x")

local function terminal_status(terminal)
  local target = vim.json.encode({ block_id = terminal.block })
  local output, err = rex.run({ "api", "call", "-s", terminal.source, "com.superlogical.terminal.process", target })
  if not output then
    return nil, err
  end

  local ok, process = pcall(vim.json.decode, output)
  local exit = ok and type(process) == "table" and process.last_exit
  if exit == vim.NIL then
    return process
  end
  if type(exit) == "table" and type(exit.exit_code) == "number" and exit.exit_code % 1 == 0 then
    return process, "the Rex terminal's program has exited"
  end
  return nil, "invalid Rex terminal process"
end

local function valid_block_id(value)
  return type(value) == "string" and value:match(block_id) ~= nil
end

local function select_runner(block)
  selected = block
  selection_revision = selection_revision + 1
  open_unconfirmed = false
end

function M.target()
  if not rex.inside() then
    return nil, "Neovim is outside Rex"
  end

  if not selected then
    return nil, "choose a runner with :Neorex runner attach or open"
  end

  return selected
end

local function positions(node, path, result)
  if node.block_id and node.block_id ~= vim.NIL then
    assert(valid_block_id(node.block_id))
    result[node.block_id] = path
    return
  end

  local split = node.split
  assert(type(split.direction) == "string")
  local vertical = split.direction == "vertical"
  local prefix = path == "" and "" or path .. " / "
  positions(split.before, prefix .. (vertical and "top" or "left"), result)
  positions(split.after, prefix .. (vertical and "bottom" or "right"), result)
end

local function band(center, low, high)
  if center < 1 / 3 then
    return low
  elseif center > 2 / 3 then
    return high
  end

  return ""
end

local function layer_position(layer, index)
  if layer.kind == "tiled" then
    return ""
  end

  local x, y, w, h = unpack(layer.bounds)
  local side = band(x + w / 2, "left", "right")
  local height = band(y + h / 2, "top", "bottom")
  local location = vim.trim(height .. " " .. side)
  return ("float %d (%s)"):format(index - 1, location == "" and "center" or location)
end

local function array(value)
  if value == vim.NIL then
    return {}
  end

  assert(vim.islist(value))
  return value
end

local function optional_block_id(value)
  if value == nil or value == vim.NIL then
    return nil
  end

  assert(valid_block_id(value))
  return value
end

local function terminals(output, editor)
  local window = vim.json.decode(output)
  local tiled_zoom = optional_block_id(window.tiled_zoomed_block_id)
  local zoom = optional_block_id(window.zoomed_block_id)
  -- Rex also reports a focused tiled zoom as zoomed_block_id.
  local floating_zoom = zoom ~= tiled_zoom and zoom
  local choices = {}
  local contains_editor = false
  for i, layer in ipairs(array(window.layers)) do
    local zoomed = floating_zoom or (layer.kind == "tiled" and tiled_zoom)
    local paths = {}
    if layer.state ~= "minimized" and layer.layout ~= vim.NIL then
      positions(layer.layout, layer_position(layer, i), paths)
    end

    for _, block in ipairs(array(layer.blocks)) do
      local id = block.block_id
      if id == editor then
        contains_editor = true
      elseif
        layer.state ~= "minimized"
        and (not zoomed or id == zoomed)
        and id ~= vim.NIL
        and block.creator_name == "com.superlogical.terminal"
      then
        local path = assert(paths[id])
        local title = vim.fn.strtrans(block.label or "terminal")
        table.insert(choices, { id = id, title = title, label = (path == "" and "tiled" or path) .. " · " .. title })
      end
    end
  end

  -- Rex resolves a detached editor's default window to the session's active one.
  return choices, contains_editor
end

local function block_is_absent(editor, id)
  local output, err = rex.run({ "api", "call", "-s", editor, "session.list_blocks" })
  if not output then
    return nil, err
  end

  local ok, result = pcall(vim.json.decode, output)
  if not ok or type(result) ~= "table" or not vim.islist(result.blocks) then
    return nil, "invalid Rex block list"
  end

  for _, block in ipairs(result.blocks) do
    if type(block) ~= "table" or not valid_block_id(block.block_id) then
      return nil, "invalid Rex block list"
    end

    if block.block_id == id then
      return false
    end
  end

  return true
end

local function running_terminal(editor, block)
  local process, reason = terminal_status({ source = editor, block = block })
  if not reason then
    return process
  end

  if process then
    return nil
  end

  local absent, lookup_error = block_is_absent(editor, block)
  if absent then
    return nil
  end

  return nil, lookup_error or reason
end

local function running_terminals(choices, editor)
  local running = {}
  local titles = {}
  for _, choice in ipairs(choices) do
    local process, reason = running_terminal(editor, choice.id)
    if reason then
      return nil, reason
    end

    if process then
      local foreground = process.foreground
      if type(foreground) == "table" and type(foreground.cwd) == "string" and foreground.cwd ~= "" then
        choice.cwd = vim.fn.strtrans(foreground.cwd)
      end
      titles[choice.title] = (titles[choice.title] or 0) + 1
      table.insert(running, choice)
    end
  end

  for _, choice in ipairs(running) do
    if titles[choice.title] > 1 and choice.cwd then
      choice.label = choice.label .. " · " .. choice.cwd
    end
  end
  return running
end

local function window_terminals(editor)
  local output, err = rex.run({ "window", "inspect", "-s", editor, "--json" })
  if not output then
    return nil, err
  end

  local ok, candidates, contains_editor = pcall(terminals, output, editor)
  if not ok then
    return nil, "invalid Rex window"
  end

  return contains_editor and candidates or {}
end

---@param options { suggest_open?: boolean, on_attach?: fun(block: string) }
function M.attach(options)
  local on_attach = options.on_attach
  if on_attach ~= nil and type(on_attach) ~= "function" then
    return nil, "expected an attachment callback"
  end

  if not rex.inside() then
    return nil, "Neovim is outside Rex"
  end

  local editor = vim.env.REX_BLOCK
  local candidates, err = window_terminals(editor)
  if not candidates then
    return nil, err
  end

  local choices, inspect_err = running_terminals(candidates, editor)
  if not choices then
    return nil, inspect_err
  end
  if #choices == 0 then
    local reason = "no other Rex terminals in this window"
    if options.suggest_open then
      reason = reason .. "\nOpen one with :Neorex runner open below."
    end
    return nil, reason
  end

  local function attach_visible_terminal(block)
    local _, reason = terminal_status({ source = editor, block = block })
    if reason then
      return nil, reason
    end

    local current, inspect_reason = window_terminals(editor)
    if not current then
      return nil, inspect_reason
    end

    if not vim.iter(current):any(function(candidate)
      return candidate.id == block
    end) then
      return nil, "the chosen terminal is no longer visible in this Rex window"
    end

    select_runner(block)
    if on_attach then
      on_attach(block)
    end
    return true
  end

  if #choices == 1 then
    latest_picker = nil
    return attach_visible_terminal(choices[1].id)
  end

  local picker_revision = selection_revision
  latest_picker = choices
  vim.ui.select(choices, {
    prompt = "Attach Rex terminal:",
    format_item = function(choice)
      return choice.label
    end,
  }, function(choice)
    if latest_picker ~= choices then
      return
    end

    latest_picker = nil
    if not choice or selection_revision ~= picker_revision then
      return
    end

    local _, reason = attach_visible_terminal(choice.id)
    if reason then
      vim.notify(reason, vim.log.levels.WARN)
    end
  end)
  return true
end

local function submit_text(input)
  local block, source, text = input.block, input.source, input.text
  if block == nil then
    block = selected
    if not block then
      return nil, "attach a Rex terminal first"
    end
  end

  if not valid_block_id(block) then
    return nil, "expected a full Rex block ID"
  end

  if block:lower() == source:lower() then
    return nil, "choose a terminal other than the editor"
  end

  local _, err = terminal_status({ source = source, block = block })
  if err then
    if block == selected then
      err = err .. "\nChoose another runner with :Neorex runner attach or open."
    end
    return nil, err
  end

  local payload = vim.json.encode({ block_id = block, event = { type = "paste", payload = { text = text } } })
  local recovery = "\nCheck the runner before sending again."
  local pasted, paste_err, paste_failure = rex.run({ "api", "call", "-s", source, "block.event", "-" }, payload)
  if not pasted then
    if paste_failure == "unconfirmed" then
      return nil, "Rex did not confirm the paste: " .. paste_err .. recovery
    end

    return nil, paste_err
  end

  local submitted, submit_err = rex.request({ "send-key", "-s", source, "-b", block, "enter" })
  if not submitted then
    return nil, "Rex accepted the paste but did not confirm Enter: " .. submit_err .. recovery
  end

  return true
end

function M.prepare_send(input)
  if not rex.inside() then
    return nil, "Neovim is outside Rex"
  end

  if type(input) ~= "table" or type(input.text) ~= "string" then
    return nil, "expected a table with text"
  end

  local lpeg = vim.lpeg
  local scalar = lpeg.utfR(0, 0xD7FF) + lpeg.utfR(0xE000, 0x10FFFF)
  if not (scalar ^ 0 * -lpeg.P(1)):match(input.text) then
    return nil, "expected UTF-8 text"
  end

  local text, source = input.text, vim.env.REX_BLOCK
  return function(block)
    return submit_text({ block = block, source = source, text = text })
  end
end

local function unconfirmed_open(reason)
  open_unconfirmed = true
  return nil,
    "Rex did not confirm opening the runner: "
      .. reason
      .. "\nCheck Rex before opening again. If the terminal appeared, use :Neorex runner attach."
end

function M.open(side)
  if not rex.inside() then
    return nil, "Neovim is outside Rex"
  end

  local editor = vim.env.REX_BLOCK
  local block = selected
  if block then
    local process, reason = running_terminal(editor, block)
    if reason then
      return nil, reason
    end

    if process then
      return rex.call("session.move_block", {
        block_id = block,
        anchor_block_id = editor,
        direction = side == "below" and "vertical" or "horizontal",
        side = "after",
        ratio = 1 - percent / 100,
      })
    end
  end

  if open_unconfirmed then
    local revision = selection_revision
    local choice = vim.fn.confirm("Check Rex for the earlier runner first. Open another terminal?", "&Open\n&Cancel", 2)
    if choice ~= 1 or revision ~= selection_revision then
      return true
    end
  end

  local output, err, failure = rex.run({
    "split",
    "-b",
    editor,
    "--label=nvim-runner",
    "--focus=false",
    "--split=" .. side,
    "--ratio=" .. percent,
    "--cwd=" .. vim.fn.getcwd(),
    "--json",
  })
  if not output then
    if failure == "unconfirmed" then
      return unconfirmed_open(err)
    end

    return nil, err
  end

  local ok, created = pcall(vim.json.decode, output)
  if
    not ok
    or type(created) ~= "table"
    or not vim.islist(created.block_ids)
    or not valid_block_id(created.block_ids[1])
  then
    return unconfirmed_open("invalid split result")
  end

  select_runner(created.block_ids[1])
  return true
end

function M.clear()
  local block, err = M.target()
  if not block then
    return nil, err
  end

  local cleared, reason = rex.call("com.superlogical.terminal.clear", { block_id = block })
  if not cleared then
    return nil, reason .. "\nIf the runner closed, choose another with :Neorex runner attach or open."
  end

  return true
end

function M.focus()
  local block, err = M.target()
  if not block then
    return nil, err
  end

  return rex.request({ "focus", "-s", vim.env.REX_BLOCK, block })
end

function M.hide()
  local block, err = M.target()
  if not block then
    return nil, err
  end

  return rex.call("session.detach_block", { block_id = block })
end

function M.close()
  local block, err = M.target()
  if not block then
    return nil, err
  end

  local closed, reason = rex.request({ "block", "close", "-s", vim.env.REX_BLOCK, block })
  if closed and selected == block then
    -- Keep the target so the next send cannot silently attach to a different terminal.
    selection_revision = selection_revision + 1
  end

  return closed, reason
end

function M.interrupt()
  local block, err = M.target()
  if not block then
    return nil, err
  end

  return rex.request({ "send-key", "-s", vim.env.REX_BLOCK, "-b", block, "ctrl+c" })
end

local function split_for(node, block)
  local split = node.split
  if not split then
    return
  end

  if split.before.block_id == block then
    return split, true
  end
  if split.after.block_id == block then
    return split, false
  end

  local found, before = split_for(split.before, block)
  if found then
    return found, before
  end
  return split_for(split.after, block)
end

local function first_block(node)
  while node.split do
    node = node.split.before
  end
  return node.block_id
end

local function border(session, block)
  for _, window in ipairs(session.windows) do
    for _, layer in ipairs(window.layers) do
      if layer.state ~= "minimized" and layer.layout ~= vim.NIL then
        local split, before = split_for(layer.layout, block)
        if split then
          local other = first_block(before and split.after or split.before)
          assert(valid_block_id(other))
          assert(split.ratio > 0 and split.ratio < 1)
          assert(split.direction == "horizontal" or split.direction == "vertical")
          return {
            direction = split.direction,
            before_block_id = before and block or other,
            after_block_id = before and other or block,
            ratio = split.ratio,
          },
            before
        end
      end
    end
  end
end

local function current_border(block)
  local output, reason = rex.run({ "api", "call", "-s", vim.env.REX_BLOCK, "session.view" })
  if not output then
    return nil, nil, reason
  end

  local ok, split, before = pcall(function()
    return border(vim.json.decode(output), block)
  end)
  if not ok then
    return nil, nil, "invalid Rex session layout"
  end

  if not split then
    return nil, nil, "open the runner in a visible split first"
  end

  return split, before
end

function M.resize()
  local block, err = M.target()
  if not block then
    return nil, err
  end

  local split, before, layout_err = current_border(block)
  if not split then
    return nil, layout_err
  end

  local ratio = before and split.ratio or 1 - split.ratio
  local input = vim.fn.input("Runner size (1-99%): ", tostring(math.floor(ratio * 100 + 0.5)))
  if input == "" then
    return true
  end

  local size = tonumber(input)
  if not size or size % 1 ~= 0 or size < 1 or size > 99 then
    return nil, "runner size must be an integer from 1 to 99"
  end

  split, before, layout_err = current_border(block)
  if not split then
    return nil, layout_err
  end

  split.ratio = before and size / 100 or 1 - size / 100
  local resized, resize_err = rex.call("session.resize_pane", split)
  if resized then
    percent = size
  end

  return resized, resize_err
end

return M
