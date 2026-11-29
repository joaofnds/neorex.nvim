---@class NeorexWindowTerminal
---@field id string
---@field title string
---@field label string
---@field cwd? string

---@class NeorexWindowTerminals
---@field contains_editor boolean
---@field terminals NeorexWindowTerminal[]

---@class NeorexRunningProcess
---@field state "running"
---@field cwd? string

---@class NeorexExitedProcess
---@field state "exited"
---@field exit_code integer

---@alias NeorexTerminalProcess NeorexRunningProcess|NeorexExitedProcess

---@class NeorexSplitBorder
---@field direction "horizontal"|"vertical"
---@field before_block_id string
---@field after_block_id string
---@field ratio number

---@class NeorexWindowZoom
---@field zoomed_block_id? string
---@field tiled_zoomed_block_id? string

local M = {}

local block_id_pattern = ("^block:xxxxxxxx%-xxxx%-xxxx%-xxxx%-xxxxxxxxxxxx$"):gsub("x", "%%x")

---@param value any
---@return boolean
function M.valid_block_id(value)
  return type(value) == "string" and value:match(block_id_pattern) ~= nil
end

---@param a string?
---@param b string?
---@return boolean
function M.same_block_id(a, b)
  return type(a) == "string" and type(b) == "string" and a:lower() == b:lower()
end

---@param raw_json any
---@return any?, boolean
local function decode_json(raw_json)
  if type(raw_json) ~= "string" then
    return nil, false
  end

  local ok, decoded = pcall(vim.json.decode, raw_json)
  if not ok then
    return nil, false
  end

  return decoded, true
end

---@param value any
---@return table?, boolean
local function parse_list(value)
  if value == vim.NIL then
    return {}, true
  end

  if type(value) ~= "table" or not vim.islist(value) then
    return nil, false
  end

  return value, true
end

---@param value any
---@return string?, boolean
local function parse_optional_block_id(value)
  if value == nil or value == vim.NIL then
    return nil, true
  end

  if not M.valid_block_id(value) then
    return nil, false
  end

  return value, true
end

---@param window NeorexWindowZoom
---@return string?
local function active_floating_zoom(window)
  if window.zoomed_block_id == nil then
    return nil
  end

  if window.zoomed_block_id == window.tiled_zoomed_block_id then
    return nil
  end

  return window.zoomed_block_id
end

---@param window NeorexWindowZoom
---@param layer table
---@return string?
local function visible_zoom_block(window, layer)
  local floating_zoom = active_floating_zoom(window)
  if floating_zoom ~= nil then
    return floating_zoom
  end

  if layer.kind == "tiled" then
    return window.tiled_zoomed_block_id
  end

  return nil
end

---@param center number
---@param low string
---@param high string
---@return string
local function band(center, low, high)
  if center < 1 / 3 then
    return low
  end

  if center > 2 / 3 then
    return high
  end

  return ""
end

---@param layer table
---@param index integer
---@return string?, boolean
local function layer_position(layer, index)
  if layer.kind == "tiled" then
    return "", true
  end

  local bounds = layer.bounds
  if type(bounds) ~= "table" or not vim.islist(bounds) or #bounds ~= 4 then
    return nil, false
  end

  local x, y, w, h = bounds[1], bounds[2], bounds[3], bounds[4]
  if type(x) ~= "number" or type(y) ~= "number" or type(w) ~= "number" or type(h) ~= "number" then
    return nil, false
  end

  local side = band(x + w / 2, "left", "right")
  local height = band(y + h / 2, "top", "bottom")
  local location = vim.trim(height .. " " .. side)
  if location == "" then
    location = "center"
  end

  return ("float %d (%s)"):format(index - 1, location), true
end

---@param node any
---@param path string
---@param result table<string, string>
---@return boolean
local function collect_positions(node, path, result)
  if type(node) ~= "table" then
    return false
  end

  if node.block_id ~= nil and node.block_id ~= vim.NIL then
    if not M.valid_block_id(node.block_id) then
      return false
    end

    result[node.block_id] = path
    return true
  end

  local split = node.split
  if type(split) ~= "table" or type(split.direction) ~= "string" then
    return false
  end

  local before_label = "left"
  local after_label = "right"
  if split.direction == "vertical" then
    before_label = "top"
    after_label = "bottom"
  end

  local prefix = ""
  if path ~= "" then
    prefix = path .. " / "
  end

  if not collect_positions(split.before, prefix .. before_label, result) then
    return false
  end

  return collect_positions(split.after, prefix .. after_label, result)
end

---@param raw_label any
---@return string?, boolean
local function parse_block_title(raw_label)
  if raw_label == nil or raw_label == vim.NIL then
    return "terminal", true
  end

  if type(raw_label) ~= "string" then
    return nil, false
  end

  return vim.fn.strtrans(raw_label), true
end

---@param opts { raw_json: string, editor: string }
---@return NeorexWindowTerminals?, string?
function M.parse_window_terminals(opts)
  local raw_json = opts.raw_json
  local editor = opts.editor
  local window, decoded_ok = decode_json(raw_json)
  if not decoded_ok or type(window) ~= "table" then
    return nil, "invalid Rex window"
  end

  local layers, layers_ok = parse_list(window.layers)
  if not layers_ok or not layers then
    return nil, "invalid Rex window"
  end

  local zoomed_block_id, zoom_ok = parse_optional_block_id(window.zoomed_block_id)
  if not zoom_ok then
    return nil, "invalid Rex window"
  end

  local tiled_zoomed_block_id, tiled_zoom_ok = parse_optional_block_id(window.tiled_zoomed_block_id)
  if not tiled_zoom_ok then
    return nil, "invalid Rex window"
  end

  local window_zoom = {
    zoomed_block_id = zoomed_block_id,
    tiled_zoomed_block_id = tiled_zoomed_block_id,
  }
  local terminals = {}
  local contains_editor = false

  for index, layer in ipairs(layers) do
    if type(layer) ~= "table" then
      return nil, "invalid Rex window"
    end

    local blocks, blocks_ok = parse_list(layer.blocks)
    if not blocks_ok or not blocks then
      return nil, "invalid Rex window"
    end

    local paths = {}
    if layer.state ~= "minimized" and layer.layout ~= vim.NIL then
      local base_path, pos_ok = layer_position(layer, index)
      if not pos_ok or not base_path then
        return nil, "invalid Rex window"
      end

      if not collect_positions(layer.layout, base_path, paths) then
        return nil, "invalid Rex window"
      end
    end

    local zoomed = visible_zoom_block(window_zoom, layer)
    for _, block in ipairs(blocks) do
      if type(block) ~= "table" then
        return nil, "invalid Rex window"
      end

      local id = block.block_id
      if id ~= vim.NIL then
        if not M.valid_block_id(id) then
          return nil, "invalid Rex window"
        end

        if M.same_block_id(id, editor) then
          contains_editor = true
        elseif
          layer.state ~= "minimized"
          and (zoomed == nil or M.same_block_id(id, zoomed))
          and block.creator_name == "com.superlogical.terminal"
        then
          local path = paths[id]
          if path == nil then
            return nil, "invalid Rex window"
          end

          local title, title_ok = parse_block_title(block.label)
          if not title_ok or not title then
            return nil, "invalid Rex window"
          end

          local location = path
          if location == "" then
            location = "tiled"
          end

          table.insert(terminals, {
            id = id,
            title = title,
            label = location .. " · " .. title,
          })
        end
      end
    end
  end

  return {
    contains_editor = contains_editor,
    terminals = terminals,
  }
end

---@param raw_json string
---@return NeorexTerminalProcess?, string?
function M.parse_terminal_process(raw_json)
  local process, decoded_ok = decode_json(raw_json)
  if not decoded_ok or type(process) ~= "table" then
    return nil, "invalid Rex terminal process"
  end

  local last_exit = process.last_exit
  if last_exit == vim.NIL then
    local cwd
    local foreground = process.foreground
    if type(foreground) == "table" and type(foreground.cwd) == "string" and foreground.cwd ~= "" then
      cwd = vim.fn.strtrans(foreground.cwd)
    end

    return {
      state = "running",
      cwd = cwd,
    }
  end

  if type(last_exit) == "table" and type(last_exit.exit_code) == "number" and last_exit.exit_code % 1 == 0 then
    return {
      state = "exited",
      exit_code = math.floor(last_exit.exit_code),
    }
  end

  return nil, "invalid Rex terminal process"
end

---@param raw_json string
---@return table<string, true>?, string?
function M.parse_block_list(raw_json)
  local result, decoded_ok = decode_json(raw_json)
  if not decoded_ok or type(result) ~= "table" or type(result.blocks) ~= "table" or not vim.islist(result.blocks) then
    return nil, "invalid Rex block list"
  end

  local blocks = {}
  for _, block in ipairs(result.blocks) do
    if type(block) ~= "table" or not M.valid_block_id(block.block_id) then
      return nil, "invalid Rex block list"
    end

    blocks[block.block_id] = true
  end

  return blocks
end

---@param raw_json string
---@return string?, string?
function M.parse_split_result(raw_json)
  local created, decoded_ok = decode_json(raw_json)
  if
    not decoded_ok
    or type(created) ~= "table"
    or type(created.block_ids) ~= "table"
    or not vim.islist(created.block_ids)
    or not M.valid_block_id(created.block_ids[1])
  then
    return nil, "invalid split result"
  end

  return created.block_ids[1]
end

---@param node any
---@return string?
local function first_block(node)
  local current = node
  while type(current) == "table" and current.split ~= nil and current.split ~= vim.NIL do
    if type(current.split) ~= "table" then
      return nil
    end

    current = current.split.before
  end

  if type(current) ~= "table" then
    return nil
  end

  return current.block_id
end

---@param node any
---@param block string
---@return "found"|"not_found"|"invalid", table?, boolean?
local function find_split_for(node, block)
  if type(node) ~= "table" then
    return "invalid"
  end

  local split = node.split
  if split == nil or split == vim.NIL then
    if not M.valid_block_id(node.block_id) then
      return "invalid"
    end

    return "not_found"
  end

  if type(split) ~= "table" or type(split.before) ~= "table" or type(split.after) ~= "table" then
    return "invalid"
  end

  if M.valid_block_id(split.before.block_id) and M.same_block_id(split.before.block_id, block) then
    return "found", split, true
  end

  if M.valid_block_id(split.after.block_id) and M.same_block_id(split.after.block_id, block) then
    return "found", split, false
  end

  local before_status, found_split, found_before = find_split_for(split.before, block)
  if before_status ~= "not_found" then
    return before_status, found_split, found_before
  end

  return find_split_for(split.after, block)
end

---@param opts { raw_json: string, block: string }
---@return NeorexSplitBorder?, boolean?, "not_found"|"invalid"|nil
function M.parse_border(opts)
  local raw_json = opts.raw_json
  local block = opts.block
  local session, decoded_ok = decode_json(raw_json)
  if
    not decoded_ok
    or type(session) ~= "table"
    or type(session.windows) ~= "table"
    or not vim.islist(session.windows)
  then
    return nil, nil, "invalid"
  end

  for _, window in ipairs(session.windows) do
    if type(window) ~= "table" then
      return nil, nil, "invalid"
    end

    local layers, layers_ok = parse_list(window.layers)
    if not layers_ok or not layers then
      return nil, nil, "invalid"
    end

    for _, layer in ipairs(layers) do
      if type(layer) ~= "table" then
        return nil, nil, "invalid"
      end

      if layer.state ~= "minimized" and layer.layout ~= vim.NIL then
        local status, split, is_before = find_split_for(layer.layout, block)
        if status == "invalid" then
          return nil, nil, "invalid"
        end

        if status == "found" and split and is_before ~= nil then
          local matched_id = split.after.block_id
          local sibling = split.before
          if is_before then
            matched_id = split.before.block_id
            sibling = split.after
          end

          local other = first_block(sibling)
          if not M.valid_block_id(other) or not other then
            return nil, nil, "invalid"
          end

          if type(split.ratio) ~= "number" or not (split.ratio > 0 and split.ratio < 1) then
            return nil, nil, "invalid"
          end

          if split.direction ~= "horizontal" and split.direction ~= "vertical" then
            return nil, nil, "invalid"
          end

          local before_block_id = other
          local after_block_id = matched_id
          if is_before then
            before_block_id = matched_id
            after_block_id = other
          end

          return {
            direction = split.direction,
            before_block_id = before_block_id,
            after_block_id = after_block_id,
            ratio = split.ratio,
          },
            is_before,
            nil
        end
      end
    end
  end

  return nil, nil, "not_found"
end

---@param terminals NeorexWindowTerminal[]
---@return NeorexWindowTerminal[]
function M.disambiguate_labels(terminals)
  local title_counts = {}
  for _, terminal in ipairs(terminals) do
    title_counts[terminal.title] = (title_counts[terminal.title] or 0) + 1
  end

  local result = {}
  for _, terminal in ipairs(terminals) do
    local label = terminal.label
    if title_counts[terminal.title] > 1 and terminal.cwd ~= nil and terminal.cwd ~= "" then
      label = label .. " · " .. terminal.cwd
    end

    table.insert(result, {
      id = terminal.id,
      title = terminal.title,
      label = label,
      cwd = terminal.cwd,
    })
  end

  return result
end

return M
