local M = {}
local keys = { left = "h", down = "j", up = "k", right = "l" }
local block_id = ("^block:xxxxxxxx%-xxxx%-xxxx%-xxxx%-xxxxxxxxxxxx$"):gsub("x", "%%x")
local runner, latest_picker

local function inside_rex()
  return (vim.env.REX_BLOCK or "") ~= "" and (vim.env.REX_SERVER or "") ~= ""
end

local function run(args, stdin)
  local bin_dir = vim.env.REX_BIN_DIR
  local cli = "rex"
  if bin_dir and bin_dir ~= "" then
    cli = vim.fs.joinpath(bin_dir, "rex")
  end

  local argv = { cli, "--autostart=false", "--timeout=750ms" }
  vim.list_extend(argv, args)

  local started, process = pcall(vim.system, argv, { stdin = stdin })
  if not started then
    return nil, tostring(process)
  end

  local result = process:wait(1000)
  if not result or result.code == 124 then
    return nil, "timed out waiting for rex"
  end

  if result.signal ~= 0 then
    return nil, "rex terminated by signal " .. result.signal
  end

  if result.code ~= 0 then
    local detail = vim.trim(result.stderr)
    if detail == "" then
      detail = "rex exited with code " .. result.code
    end

    return nil, detail
  end

  return result.stdout
end

local function request(args, stdin)
  local output, err = run(args, stdin)
  if not output then
    return nil, err
  end

  return true
end

---@param direction "left"|"down"|"up"|"right"
---@return boolean? accepted
---@return string? error
function M.navigate(direction)
  local key = keys[direction]
  if not key then
    return nil, "expected left, down, up, or right"
  end

  if vim.fn.winnr(key) ~= vim.fn.winnr() then
    local moved, err = pcall(vim.cmd.wincmd, key)
    if not moved then
      return nil, tostring(err)
    end

    return true
  end

  if not inside_rex() then
    return false
  end

  return request({ "focus", "-s", vim.env.REX_BLOCK, direction })
end

local function positions(node, path, result)
  if node.block_id and node.block_id ~= vim.NIL then
    assert(type(node.block_id) == "string" and node.block_id:match(block_id))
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

local function terminals(output, editor)
  local window = vim.json.decode(output)
  local choices = {}
  local contains_editor = false
  for i, layer in ipairs(array(window.layers)) do
    local paths = {}
    if layer.state ~= "minimized" and layer.layout ~= vim.NIL then
      positions(layer.layout, layer_position(layer, i), paths)
    end

    for _, block in ipairs(array(layer.blocks)) do
      local id = block.block_id
      if id == editor then
        contains_editor = true
      elseif layer.state ~= "minimized" and id ~= vim.NIL and block.creator_name == "com.superlogical.terminal" then
        local path = assert(paths[id])
        local title = vim.fn.strtrans(block.label or "terminal")
        table.insert(choices, { id = id, label = path == "" and title or path .. " · " .. title })
      end
    end
  end

  -- Rex resolves a detached editor's default window to the session's active one.
  return contains_editor and choices or {}
end

local function terminal_error(source, block)
  local target = vim.json.encode({ block_id = block })
  local output, err = run({ "api", "call", "-s", source, "com.superlogical.terminal.process", target })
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

---@param on_attach? fun(block: string)
---@return boolean? opened
---@return string? error
function M.attach(on_attach)
  if on_attach ~= nil and type(on_attach) ~= "function" then
    return nil, "expected an attachment callback"
  end

  if not inside_rex() then
    return nil, "Neovim is outside Rex"
  end

  local editor = vim.env.REX_BLOCK
  local output, err = run({ "window", "inspect", "-s", editor, "--json" })
  if not output then
    return nil, err
  end

  local ok, choices = pcall(terminals, output, editor)
  if not ok then
    return nil, "invalid Rex window"
  end

  if #choices == 0 then
    return nil, "no other Rex terminals in this window"
  end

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
    if not choice then
      return
    end

    local reason = terminal_error(editor, choice.id)
    if reason then
      vim.notify(reason, vim.log.levels.WARN)
      return
    end

    runner = choice.id
    if on_attach then
      on_attach(runner)
    end
  end)
  return true
end

---@param input {block?: string, text: string}
---@return boolean? accepted
---@return string? error
function M.send(input)
  if not inside_rex() then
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

  local block = input.block
  if block == nil then
    block = runner
    if not block then
      return nil, "attach a Rex terminal first"
    end
  end

  if type(block) ~= "string" or not block:match(block_id) then
    return nil, "expected a full Rex block ID"
  end

  if block:lower() == vim.env.REX_BLOCK:lower() then
    return nil, "choose a terminal other than the editor"
  end

  local source = vim.env.REX_BLOCK
  local err = terminal_error(source, block)
  if err then
    return nil, err
  end

  local payload = vim.json.encode({ block_id = block, event = { type = "paste", payload = { text = input.text } } })
  local pasted, paste_err = request({ "api", "call", "-s", source, "block.event", "-" }, payload)
  if not pasted then
    return nil, paste_err
  end

  local submitted, submit_err = request({ "send-key", "-s", source, "-b", block, "enter" })
  if not submitted then
    return nil, "Rex accepted the paste but did not confirm Enter: " .. tostring(submit_err)
  end

  return true
end

local function characterwise(first, last)
  local lines
  if first[2] == last[2] then
    lines = vim.fn.getregion(first, last)
  else
    -- Interior rows are whole lines. Read each endpoint within its own row
    -- so Neovim resolves partial tabs and virtual spaces in that row.
    lines = vim.fn.getbufline("%", first[2], last[2])
    if first[3] <= #lines[1] then
      local eol = { 0, first[2], vim.v.maxcol, 0 }
      lines[1] = vim.fn.getregion(first, eol, { exclusive = true })[1]
    else
      lines[1] = ""
    end
    local start = { 0, last[2], 1, 0 }
    if vim.o.selection == "exclusive" and vim.deep_equal(start, last) then
      lines[#lines] = ""
    else
      lines[#lines] = vim.fn.getregion(start, last)[1]
    end
  end

  -- A physical end-of-line cell includes the newline when another row follows.
  local includes_end = vim.o.selection == "inclusive" or vim.deep_equal(first, last)
  if
    includes_end
    and vim.o.selection ~= "old"
    and last[2] < vim.fn.line("$")
    and vim.fn.getregion(last, last)[1] == ""
  then
    table.insert(lines, "")
  end
  return lines
end

local function visual_lines(mode)
  local first, last = vim.fn.getpos("v"), vim.fn.getpos(".")
  if first[2] > last[2] or (first[2] == last[2] and vim.fn.virtcol("v") > vim.fn.virtcol(".")) then
    first, last = last, first
  end
  if mode == "v" then
    return characterwise(first, last)
  end

  -- The two corners describe a fixed rectangle. Visual-block $ extends it
  -- to the widest line, including the starting position's virtual offset.
  if mode == "\22" and vim.fn.getcurpos()[5] == vim.v.maxcol then
    local left = math.min(vim.fn.virtcol("v", true)[1], vim.fn.virtcol(".", true)[1])
    local right = left
    for row = first[2], last[2] do
      right = math.max(right, vim.fn.virtcol({ row, "$", first[4] }, true)[2])
    end
    mode = mode .. (right - left + 1)
  end

  return vim.fn.getregion(first, last, { type = mode })
end

---@param block? string
---@return boolean? accepted
---@return string? error
function M.send_selection(block)
  local mode = vim.fn.mode()
  if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
    return nil, "select text in Visual mode first"
  end

  local lines = visual_lines(mode)
  for _, line in ipairs(lines) do
    if line:find("\n", 1, true) then
      return nil, "selection contains a NUL byte"
    end
  end

  return M.send({ block = block, text = table.concat(lines, "\n") })
end

return M
