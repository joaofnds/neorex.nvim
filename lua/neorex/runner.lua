local rex = require("neorex.rex")

local M = {}
local selected
local selection_revision = 0
local open_unconfirmed = false
local percent = 50
local block_id = ("^block:xxxxxxxx%-xxxx%-xxxx%-xxxx%-xxxxxxxxxxxx$"):gsub("x", "%%x")

function M.terminal_error(terminal)
  local target = vim.json.encode({ block_id = terminal.block })
  local output, err = rex.run({ "api", "call", "-s", terminal.source, "com.superlogical.terminal.process", target })
  if not output then
    return err
  end

  local ok, process = pcall(vim.json.decode, output)
  if not ok or type(process) ~= "table" or process.last_exit == nil then
    return "invalid Rex terminal process"
  end

  if process.last_exit ~= vim.NIL then
    return "the Rex terminal's program has exited"
  end

  return nil
end

function M.valid_id(value)
  return type(value) == "string" and value:match(block_id) ~= nil
end

function M.selected()
  return selected, selection_revision
end

function M.select(block)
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

local function block_exists(editor, id)
  if not id then
    return false
  end

  local output, err = rex.run({ "api", "call", "-s", editor, "session.list_blocks" })
  if not output then
    return nil, err
  end

  local ok, result = pcall(vim.json.decode, output)
  if not ok or type(result) ~= "table" or not vim.islist(result.blocks) then
    return nil, "invalid Rex block list"
  end

  for _, block in ipairs(result.blocks) do
    if type(block) ~= "table" or not M.valid_id(block.block_id) then
      return nil, "invalid Rex block list"
    end

    if block.block_id == id then
      return true
    end
  end

  return false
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
  local exists, lookup_err = block_exists(editor, block)
  if exists == nil then
    return nil, lookup_err
  end

  if exists then
    return rex.call("session.move_block", {
      block_id = block,
      anchor_block_id = editor,
      direction = side == "below" and "vertical" or "horizontal",
      side = "after",
      ratio = 1 - percent / 100,
    })
  end

  if open_unconfirmed then
    local revision = selection_revision
    local choice = vim.fn.confirm("Check Rex for the earlier runner first. Open another terminal?", "&Open\n&Cancel", 2)
    if choice ~= 1 or revision ~= selection_revision then
      return true
    end
  end

  local output, err = rex.run({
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
    return unconfirmed_open(err)
  end

  local ok, created = pcall(vim.json.decode, output)
  if
    not ok
    or type(created) ~= "table"
    or not vim.islist(created.block_ids)
    or not M.valid_id(created.block_ids[1])
  then
    return unconfirmed_open("invalid split result")
  end

  M.select(created.block_ids[1])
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
    M.select(nil)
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
          assert(M.valid_id(other))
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
