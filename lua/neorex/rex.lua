local layout = require("neorex.layout")

---@alias NeorexRexErrorKind "not_started"|"unconfirmed"|"not_found"|"unavailable"|"rejected"|"invalid_response"
---@alias NeorexSplitSide "below"|"right"
---@alias NeorexFocusDirection "left"|"down"|"up"|"right"

---@class NeorexRexError
---@field kind NeorexRexErrorKind
---@field message string
---@field exit_code? integer

---@class NeorexRexDeps
---@field env? table
---@field system? fun(cmd: string[], opts?: table): table
---@field wait_timeout_ms? integer

---@class NeorexRexClient : NeorexRunnerRex
---@field private _env table
---@field private _system fun(cmd: string[], opts?: table): table
---@field private _wait_timeout_ms integer
local Client = {}
Client.__index = Client

local M = {}
local default_client

---@type table<integer, NeorexRexErrorKind>
local exit_kinds = {
  [2] = "rejected",
  [3] = "not_found",
  [4] = "unavailable",
}

---@param result table?
---@return NeorexRexError?
local function classify_exit(result)
  if not result then
    return {
      kind = "unconfirmed",
      message = "timed out waiting for rex",
    }
  end

  if result.code == 124 then
    return {
      kind = "unconfirmed",
      message = "timed out waiting for rex",
      exit_code = 124,
    }
  end

  if result.signal and result.signal ~= 0 then
    return {
      kind = "unconfirmed",
      message = "rex terminated by signal " .. result.signal,
    }
  end

  if result.code == nil then
    return {
      kind = "unconfirmed",
      message = "rex exited without a status code",
    }
  end

  if result.code == 0 then
    return nil
  end

  local detail = vim.trim(result.stderr or "")
  if detail == "" then
    detail = "rex exited with code " .. tostring(result.code)
  end

  return {
    kind = exit_kinds[result.code] or "unconfirmed",
    message = detail,
    exit_code = result.code,
  }
end

---@param self NeorexRexClient
---@param args string[]
---@param stdin? string
---@return boolean?, NeorexRexError?
local function request(self, args, stdin)
  local output, err = self:exec(args, stdin)
  if not output then
    return nil, err
  end

  return true
end

---@param self NeorexRexClient
---@param source string
---@param method string
---@param params? table
---@return boolean?, NeorexRexError?
local function api_call(self, source, method, params)
  local command = { "api", "call", "-s", source, method }
  if params ~= nil then
    table.insert(command, vim.json.encode(params))
  end

  return request(self, command)
end

---@return boolean
function Client:inside()
  return (self._env.REX_BLOCK or "") ~= "" and (self._env.REX_SERVER or "") ~= ""
end

---@return string?
function Client:editor_block()
  if not self:inside() then
    return nil
  end

  return self._env.REX_BLOCK
end

---@param args string[]
---@param stdin? string
---@return string?, NeorexRexError?
function Client:exec(args, stdin)
  local bin_dir = self._env.REX_BIN_DIR
  local cli = "rex"
  if bin_dir and bin_dir ~= "" then
    cli = vim.fs.joinpath(bin_dir, "rex")
  end

  local argv = { cli, "--autostart=false", "--timeout=750ms" }
  vim.list_extend(argv, args)

  local started, process = pcall(self._system, argv, { stdin = stdin })
  if not started then
    return nil, {
      kind = "not_started",
      message = tostring(process),
    }
  end

  local result = process:wait(self._wait_timeout_ms)
  local err = classify_exit(result)
  if err then
    return nil, err
  end

  return result.stdout or ""
end

---@param editor string
---@return NeorexWindowTerminals?, NeorexRexError?
function Client:window_terminals(editor)
  local output, err = self:exec({ "window", "inspect", "-s", editor, "--json" })
  if not output then
    return nil, err
  end

  local parsed, parse_err = layout.parse_window_terminals({ raw_json = output, editor = editor })
  if not parsed then
    return nil, {
      kind = "invalid_response",
      message = parse_err or "invalid Rex window",
    }
  end

  return parsed
end

---@param opts { editor: string, block: string }
---@return NeorexTerminalProcess?, NeorexRexError?
function Client:terminal_process(opts)
  local target = vim.json.encode({ block_id = opts.block })
  local output, err = self:exec({ "api", "call", "-s", opts.editor, "com.superlogical.terminal.process", target })
  if not output then
    return nil, err
  end

  local parsed, parse_err = layout.parse_terminal_process(output)
  if not parsed then
    return nil, {
      kind = "invalid_response",
      message = parse_err or "invalid Rex terminal process",
    }
  end

  return parsed
end

---@param editor string
---@return table<string, true>?, NeorexRexError?
function Client:list_blocks(editor)
  local output, err = self:exec({ "api", "call", "-s", editor, "session.list_blocks" })
  if not output then
    return nil, err
  end

  local blocks, parse_err = layout.parse_block_list(output)
  if not blocks then
    return nil, {
      kind = "invalid_response",
      message = parse_err or "invalid Rex block list",
    }
  end

  return blocks
end

---@param opts { editor: string, block: string, text: string }
---@return boolean?, NeorexRexError?
function Client:paste(opts)
  local payload = vim.json.encode({
    block_id = opts.block,
    event = {
      type = "paste",
      payload = { text = opts.text },
    },
  })

  return request(self, { "api", "call", "-s", opts.editor, "block.event", "-" }, payload)
end

---@param opts { editor: string, block: string, key: string }
---@return boolean?, NeorexRexError?
function Client:send_key(opts)
  return request(self, { "send-key", "-s", opts.editor, "-b", opts.block, opts.key })
end

---@param opts { editor: string, side: NeorexSplitSide, percent: integer, cwd: string }
---@return string?, NeorexRexError?
function Client:split(opts)
  local output, err = self:exec({
    "split",
    "-b",
    opts.editor,
    "--label=nvim-runner",
    "--focus=false",
    "--split=" .. opts.side,
    "--ratio=" .. opts.percent,
    "--cwd=" .. opts.cwd,
    "--json",
  })
  if not output then
    return nil, err
  end

  local block_id, parse_err = layout.parse_split_result(output)
  if not block_id then
    return nil, {
      kind = "invalid_response",
      message = parse_err or "invalid split result",
    }
  end

  return block_id
end

---@type table<NeorexSplitSide, "horizontal"|"vertical">
local split_directions = {
  below = "vertical",
  right = "horizontal",
}

---@param opts { editor: string, block: string, side: NeorexSplitSide, percent: integer }
---@return boolean?, NeorexRexError?
function Client:move_block(opts)
  return api_call(self, opts.editor, "session.move_block", {
    block_id = opts.block,
    anchor_block_id = opts.editor,
    direction = split_directions[opts.side] or "horizontal",
    side = "after",
    ratio = 1 - opts.percent / 100,
  })
end

---@param opts { editor: string, block: string }
---@return boolean?, NeorexRexError?
function Client:clear_terminal(opts)
  return api_call(self, opts.editor, "com.superlogical.terminal.clear", { block_id = opts.block })
end

---@param opts { editor: string, block: string }
---@return boolean?, NeorexRexError?
function Client:detach_block(opts)
  return api_call(self, opts.editor, "session.detach_block", { block_id = opts.block })
end

---@param opts { editor: string, block: string }
---@return boolean?, NeorexRexError?
function Client:close_block(opts)
  return request(self, { "block", "close", "-s", opts.editor, opts.block })
end

---@param opts { editor: string, block: string }
---@return NeorexSplitBorder?, boolean?, NeorexRexError?
function Client:session_border(opts)
  local output, err = self:exec({ "api", "call", "-s", opts.editor, "session.view" })
  if not output then
    return nil, nil, err
  end

  local split, is_before, parse_err = layout.parse_border({ raw_json = output, block = opts.block })
  if split then
    return split, is_before, nil
  end

  if parse_err == "not_found" then
    return nil, nil, {
      kind = "not_found",
      message = "block is not in a visible split",
    }
  end

  return nil, nil, {
    kind = "invalid_response",
    message = "invalid Rex session layout",
  }
end

---@param opts { editor: string, split: NeorexSplitBorder }
---@return boolean?, NeorexRexError?
function Client:resize_pane(opts)
  return api_call(self, opts.editor, "session.resize_pane", opts.split)
end

---@param opts { editor: string, direction: NeorexFocusDirection }
---@return boolean?, NeorexRexError?
function Client:focus_direction(opts)
  return request(self, { "focus", "-s", opts.editor, opts.direction })
end

---@param opts { editor: string, block: string }
---@return boolean?, NeorexRexError?
function Client:focus_block(opts)
  return request(self, { "focus", "-s", opts.editor, opts.block })
end

---@param editor string
---@return boolean?, NeorexRexError?
function Client:focus_previous(editor)
  return api_call(self, editor, "focus_history.reverse")
end

---@param deps? NeorexRexDeps
---@return NeorexRexClient
function M.new(deps)
  local options = deps or {}
  local client = {
    _env = options.env or vim.env,
    _system = options.system or vim.system,
    _wait_timeout_ms = options.wait_timeout_ms or 1000,
  }

  return setmetatable(client, Client)
end

---@return NeorexRexClient
function M.default()
  if not default_client then
    default_client = M.new()
  end

  return default_client
end

return M
