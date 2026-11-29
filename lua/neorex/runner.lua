local layout = require("neorex.layout")
local rex = require("neorex.rex")

---@class NeorexRunnerRex
---@field editor_block fun(self: NeorexRunnerRex): string?
---@field window_terminals fun(self: NeorexRunnerRex, editor: string): NeorexWindowTerminals?, NeorexRexError?
---@field terminal_process fun(self: NeorexRunnerRex, opts: { editor: string, block: string }): NeorexTerminalProcess?, NeorexRexError?
---@field list_blocks fun(self: NeorexRunnerRex, editor: string): table<string, true>?, NeorexRexError?
---@field paste fun(self: NeorexRunnerRex, opts: { editor: string, block: string, text: string }): boolean?, NeorexRexError?
---@field send_key fun(self: NeorexRunnerRex, opts: { editor: string, block: string, key: string }): boolean?, NeorexRexError?
---@field split fun(self: NeorexRunnerRex, opts: { editor: string, side: NeorexSplitSide, percent: integer, cwd: string }): string?, NeorexRexError?
---@field move_block fun(self: NeorexRunnerRex, opts: { editor: string, block: string, side: NeorexSplitSide, percent: integer }): boolean?, NeorexRexError?
---@field clear_terminal fun(self: NeorexRunnerRex, opts: { editor: string, block: string }): boolean?, NeorexRexError?
---@field detach_block fun(self: NeorexRunnerRex, opts: { editor: string, block: string }): boolean?, NeorexRexError?
---@field close_block fun(self: NeorexRunnerRex, opts: { editor: string, block: string }): boolean?, NeorexRexError?
---@field session_border fun(self: NeorexRunnerRex, opts: { editor: string, block: string }): NeorexSplitBorder?, boolean?, NeorexRexError?
---@field resize_pane fun(self: NeorexRunnerRex, opts: { editor: string, split: NeorexSplitBorder }): boolean?, NeorexRexError?
---@field focus_block fun(self: NeorexRunnerRex, opts: { editor: string, block: string }): boolean?, NeorexRexError?

---@class NeorexRunnerUI
---@field select fun(items: any[], opts: table, on_choice: fun(item: any?, idx: integer?))
---@field confirm fun(msg: string, choices: string, default: integer): integer
---@field input fun(prompt: string, default: string): string
---@field notify fun(msg: string, level?: integer)

---@class NeorexRunnerDeps
---@field rex? NeorexRunnerRex
---@field ui? NeorexRunnerUI
---@field cwd? fun(): string

---@class NeorexAttachOptions
---@field suggest_open? boolean
---@field on_attach? fun(block: string)

---@class NeorexAbsentProcess
---@field state "absent"

---@alias NeorexTerminalStatus NeorexTerminalProcess|NeorexAbsentProcess

---@class NeorexBlocksCache
---@field loaded boolean
---@field blocks? table<string, true>

---@class NeorexRunner
---@field package _rex NeorexRunnerRex
---@field package _ui NeorexRunnerUI
---@field package _cwd fun(): string
---@field package _selected? string
---@field package _latest_picker? NeorexWindowTerminal[]
---@field package _selection_revision integer
---@field package _open_unconfirmed boolean
---@field package _percent integer
local Runner = {}
Runner.__index = Runner

local M = {}
local default_runner

---@type NeorexRunnerUI
local default_ui = {
  select = function(items, opts, on_choice)
    vim.ui.select(items, opts, on_choice)
  end,
  confirm = function(msg, choices, default)
    return vim.fn.confirm(msg, choices, default)
  end,
  input = function(prompt, default)
    return vim.fn.input(prompt, default)
  end,
  notify = function(msg, level)
    vim.notify(msg, level)
  end,
}

---@return string
local function default_cwd()
  return vim.fn.getcwd()
end

---@param err NeorexRexError?
---@return string
local function error_message(err)
  assert(err ~= nil)
  return err.message
end

---@param blocks table<string, true>
---@param block string
---@return boolean
local function has_block(blocks, block)
  if blocks[block] then
    return true
  end

  for id in pairs(blocks) do
    if layout.same_block_id(id, block) then
      return true
    end
  end

  return false
end

---@param self NeorexRunner
---@return string?, string?
local function editor_block(self)
  local editor = self._rex:editor_block()
  if not editor then
    return nil, "Neovim is outside Rex"
  end

  return editor
end

---@param self NeorexRunner
---@return string?, string?, string?
local function target_in_editor(self)
  local editor, err = editor_block(self)
  if not editor then
    return nil, nil, err
  end

  if not self._selected then
    return nil, nil, "choose a runner with :Neorex runner attach or open"
  end

  return self._selected, editor
end

---@param self NeorexRunner
---@param block string
local function select_runner(self, block)
  self._selected = block
  self._selection_revision = self._selection_revision + 1
  self._open_unconfirmed = false
end

---@param self NeorexRunner
---@param block string
---@param on_attach? fun(block: string)
local function complete_attach(self, block, on_attach)
  select_runner(self, block)
  if on_attach then
    on_attach(block)
  end
end

---@param ratio number
---@param is_before boolean?
---@return number
local function orient_ratio(ratio, is_before)
  if is_before then
    return ratio
  end

  return 1 - ratio
end

---@param self NeorexRunner
---@param opts { editor: string, block: string, side: NeorexSplitSide }
---@return boolean?, string?
local function move_runner(self, opts)
  local moved, move_err = self._rex:move_block({
    editor = opts.editor,
    block = opts.block,
    side = opts.side,
    percent = self._percent,
  })
  if not moved then
    return nil, error_message(move_err)
  end

  return true
end

---@param self NeorexRunner
---@param opts { editor: string, block: string, blocks_cache?: NeorexBlocksCache }
---@return NeorexTerminalStatus?, NeorexRexError?
local function inspect_terminal(self, opts)
  local process, err = self._rex:terminal_process({ editor = opts.editor, block = opts.block })
  if process then
    return process
  end

  if not err or err.kind ~= "not_found" then
    return nil, err
  end

  local cache = opts.blocks_cache
  if cache and cache.loaded and cache.blocks and not has_block(cache.blocks, opts.block) then
    return { state = "absent" }
  end

  local blocks, list_err = self._rex:list_blocks(opts.editor)
  if not blocks then
    return nil, list_err
  end

  if cache then
    cache.loaded = true
    cache.blocks = blocks
  end

  if not has_block(blocks, opts.block) then
    return { state = "absent" }
  end

  return nil, err
end

---@param self NeorexRunner
---@param editor string
---@return NeorexWindowTerminal[]?, string?
local function discover_running_terminals(self, editor)
  local window, err = self._rex:window_terminals(editor)
  if not window then
    return nil, error_message(err)
  end

  if not window.contains_editor then
    return {}
  end

  local running = {}
  local blocks_cache = { loaded = false }
  for _, candidate in ipairs(window.terminals) do
    local status, inspect_err = inspect_terminal(self, {
      editor = editor,
      block = candidate.id,
      blocks_cache = blocks_cache,
    })
    if not status then
      return nil, error_message(inspect_err)
    end

    if status.state == "running" then
      table.insert(running, {
        id = candidate.id,
        title = candidate.title,
        label = candidate.label,
        cwd = status.cwd,
      })
    end
  end

  return layout.disambiguate_labels(running)
end

---@param self NeorexRunner
---@param opts { editor: string, block: string }
---@return boolean?, string?
local function confirm_picked_terminal(self, opts)
  local process, err = self._rex:terminal_process({ editor = opts.editor, block = opts.block })
  if not process then
    return nil, error_message(err)
  end

  if process.state == "exited" then
    return nil, "the Rex terminal's program has exited"
  end

  local window, window_err = self._rex:window_terminals(opts.editor)
  if not window then
    return nil, error_message(window_err)
  end

  if not window.contains_editor then
    return nil, "the chosen terminal is no longer visible in this Rex window"
  end

  for _, candidate in ipairs(window.terminals) do
    if layout.same_block_id(candidate.id, opts.block) then
      return true
    end
  end

  return nil, "the chosen terminal is no longer visible in this Rex window"
end

---@param message string
---@param is_selected boolean
---@return string
local function with_runner_hint(message, is_selected)
  if is_selected then
    return message .. "\nChoose another runner with :Neorex runner attach or open."
  end

  return message
end

---@param self NeorexRunner
---@param input { block?: string, source: string, text: string }
---@return boolean?, string?
local function submit_text(self, input)
  local block = input.block
  if block == nil then
    block = self._selected
  end

  if block == nil then
    return nil, "attach a Rex terminal first"
  end

  if not layout.valid_block_id(block) then
    return nil, "expected a full Rex block ID"
  end

  if layout.same_block_id(block, input.source) then
    return nil, "choose a terminal other than the editor"
  end

  local is_selected = self._selected ~= nil and layout.same_block_id(block, self._selected)
  local process, err = self._rex:terminal_process({ editor = input.source, block = block })
  if not process then
    return nil, with_runner_hint(error_message(err), is_selected)
  end

  if process.state == "exited" then
    return nil, with_runner_hint("the Rex terminal's program has exited", is_selected)
  end

  local recovery = "\nCheck the runner before sending again."
  local pasted, paste_err = self._rex:paste({ editor = input.source, block = block, text = input.text })
  if not pasted then
    local paste_message = error_message(paste_err)
    if paste_err and paste_err.kind == "unconfirmed" then
      return nil, "Rex did not confirm the paste: " .. paste_message .. recovery
    end

    return nil, paste_message
  end

  local submitted, submit_err = self._rex:send_key({ editor = input.source, block = block, key = "enter" })
  if not submitted then
    return nil, "Rex accepted the paste but did not confirm Enter: " .. error_message(submit_err) .. recovery
  end

  return true
end

---@param self NeorexRunner
---@param reason string
---@return nil, string
local function unconfirmed_open(self, reason)
  self._open_unconfirmed = true
  return nil,
    "Rex did not confirm opening the runner: "
      .. reason
      .. "\nCheck Rex before opening again. If the terminal appeared, use :Neorex runner attach."
end

---@param self NeorexRunner
---@param opts { editor: string, block: string }
---@return NeorexSplitBorder?, boolean?, string?
local function current_border(self, opts)
  local split, is_before, err = self._rex:session_border(opts)
  if split then
    return split, is_before
  end

  if err and err.kind == "not_found" then
    return nil, nil, "open the runner in a visible split first"
  end

  return nil, nil, error_message(err)
end

---@return string?, string?
function Runner:target()
  local block, _, err = target_in_editor(self)
  if not block then
    return nil, err
  end

  return block
end

---@param options? NeorexAttachOptions
---@return boolean?, string?
function Runner:attach(options)
  local opts = options or {}
  local on_attach = opts.on_attach
  if on_attach ~= nil and type(on_attach) ~= "function" then
    return nil, "expected an attachment callback"
  end

  local editor, err = editor_block(self)
  if not editor then
    return nil, err
  end

  local choices, discover_err = discover_running_terminals(self, editor)
  if not choices then
    return nil, discover_err
  end

  if #choices == 0 then
    local reason = "no other Rex terminals in this window"
    if opts.suggest_open then
      reason = reason .. "\nOpen one with :Neorex runner open below."
    end

    return nil, reason
  end

  if #choices == 1 then
    self._latest_picker = nil
    complete_attach(self, choices[1].id, on_attach)

    return true
  end

  local picker_revision = self._selection_revision
  self._latest_picker = choices
  self._ui.select(choices, {
    prompt = "Attach Rex terminal:",
    format_item = function(choice)
      return choice.label
    end,
  }, function(choice)
    if self._latest_picker ~= choices then
      return
    end

    self._latest_picker = nil
    if not choice or self._selection_revision ~= picker_revision then
      return
    end

    local confirmed, reason = confirm_picked_terminal(self, { editor = editor, block = choice.id })
    if self._selection_revision ~= picker_revision then
      return
    end

    if not confirmed then
      self._ui.notify(assert(reason), vim.log.levels.WARN)
      return
    end

    complete_attach(self, choice.id, on_attach)
  end)

  return true
end

---@param input { text: string }
---@return (fun(block?: string): boolean?, string?)?, string?
function Runner:prepare_send(input)
  local source, err = editor_block(self)
  if not source then
    return nil, err
  end

  if type(input) ~= "table" or type(input.text) ~= "string" then
    return nil, "expected a table with text"
  end

  local lpeg = vim.lpeg
  local scalar = lpeg.utfR(0, 0xD7FF) + lpeg.utfR(0xE000, 0x10FFFF)
  if not (scalar ^ 0 * -lpeg.P(1)):match(input.text) then
    return nil, "expected UTF-8 text"
  end

  local text = input.text
  return function(block)
    return submit_text(self, { block = block, source = source, text = text })
  end
end

---@param side NeorexSplitSide
---@return boolean?, string?
function Runner:open(side)
  local editor, err = editor_block(self)
  if not editor then
    return nil, err
  end

  local block = self._selected
  if block then
    local status, inspect_err = inspect_terminal(self, { editor = editor, block = block })
    if not status then
      return nil, error_message(inspect_err)
    end

    if status.state == "running" then
      return move_runner(self, { editor = editor, block = block, side = side })
    end
  end

  if self._open_unconfirmed then
    local revision = self._selection_revision
    local choice =
      self._ui.confirm("Check Rex for the earlier runner first. Open another terminal?", "&Open\n&Cancel", 2)
    if choice ~= 1 or revision ~= self._selection_revision then
      return true
    end
  end

  local created, split_err = self._rex:split({
    editor = editor,
    side = side,
    percent = self._percent,
    cwd = self._cwd(),
  })
  if created then
    select_runner(self, created)
    return true
  end

  local message = error_message(split_err)
  if split_err and (split_err.kind == "unconfirmed" or split_err.kind == "invalid_response") then
    return unconfirmed_open(self, message)
  end

  return nil, message
end

---@return boolean?, string?
function Runner:clear()
  local block, editor, err = target_in_editor(self)
  if not block or not editor then
    return nil, err
  end

  local cleared, reason = self._rex:clear_terminal({ editor = editor, block = block })
  if not cleared then
    return nil, error_message(reason) .. "\nIf the runner closed, choose another with :Neorex runner attach or open."
  end

  return true
end

---@return boolean?, string?
function Runner:focus()
  local block, editor, err = target_in_editor(self)
  if not block or not editor then
    return nil, err
  end

  local focused, focus_err = self._rex:focus_block({ editor = editor, block = block })
  if not focused then
    return nil, error_message(focus_err)
  end

  return true
end

---@return boolean?, string?
function Runner:hide()
  local block, editor, err = target_in_editor(self)
  if not block or not editor then
    return nil, err
  end

  local hidden, hide_err = self._rex:detach_block({ editor = editor, block = block })
  if not hidden then
    return nil, error_message(hide_err)
  end

  return true
end

---@return boolean?, string?
function Runner:close()
  local block, editor, err = target_in_editor(self)
  if not block or not editor then
    return nil, err
  end

  local closed, close_err = self._rex:close_block({ editor = editor, block = block })
  if not closed then
    return nil, error_message(close_err)
  end

  if self._selected == block then
    -- Keep the target so the next send cannot silently attach to a different terminal.
    self._selection_revision = self._selection_revision + 1
  end

  return true
end

---@return boolean?, string?
function Runner:interrupt()
  local block, editor, err = target_in_editor(self)
  if not block or not editor then
    return nil, err
  end

  local interrupted, interrupt_err = self._rex:send_key({ editor = editor, block = block, key = "ctrl+c" })
  if not interrupted then
    return nil, error_message(interrupt_err)
  end

  return true
end

---@return boolean?, string?
function Runner:resize()
  local block, editor, err = target_in_editor(self)
  if not block or not editor then
    return nil, err
  end

  local split, is_before, border_err = current_border(self, { editor = editor, block = block })
  if not split then
    return nil, border_err
  end

  local ratio = orient_ratio(split.ratio, is_before)
  local input = self._ui.input("Runner size (1-99%): ", tostring(math.floor(ratio * 100 + 0.5)))
  if input == "" then
    return true
  end

  local size = tonumber(input)
  if not size or size % 1 ~= 0 or size < 1 or size > 99 then
    return nil, "runner size must be an integer from 1 to 99"
  end

  split, is_before, border_err = current_border(self, { editor = editor, block = block })
  if not split then
    return nil, border_err
  end

  local updated_split = {
    direction = split.direction,
    before_block_id = split.before_block_id,
    after_block_id = split.after_block_id,
    ratio = orient_ratio(size / 100, is_before),
  }
  local resized, resize_err = self._rex:resize_pane({ editor = editor, split = updated_split })
  if not resized then
    return nil, error_message(resize_err)
  end

  self._percent = math.floor(size)
  return true
end

---@param deps? NeorexRunnerDeps
---@return NeorexRunner
function M.new(deps)
  local options = deps or {}
  local runner = {
    _rex = options.rex or rex.default(),
    _ui = options.ui or default_ui,
    _cwd = options.cwd or default_cwd,
    _selected = nil,
    _latest_picker = nil,
    _selection_revision = 0,
    _open_unconfirmed = false,
    _percent = 50,
  }

  return setmetatable(runner, Runner)
end

---@return NeorexRunner
function M.default()
  if not default_runner then
    default_runner = M.new()
  end

  return default_runner
end

---@return string?, string?
function M.target()
  return M.default():target()
end

---@param options? NeorexAttachOptions
---@return boolean?, string?
function M.attach(options)
  return M.default():attach(options)
end

---@param input { text: string }
---@return (fun(block?: string): boolean?, string?)?, string?
function M.prepare_send(input)
  return M.default():prepare_send(input)
end

---@param side NeorexSplitSide
---@return boolean?, string?
function M.open(side)
  return M.default():open(side)
end

---@return boolean?, string?
function M.clear()
  return M.default():clear()
end

---@return boolean?, string?
function M.focus()
  return M.default():focus()
end

---@return boolean?, string?
function M.hide()
  return M.default():hide()
end

---@return boolean?, string?
function M.close()
  return M.default():close()
end

---@return boolean?, string?
function M.interrupt()
  return M.default():interrupt()
end

---@return boolean?, string?
function M.resize()
  return M.default():resize()
end

return M
