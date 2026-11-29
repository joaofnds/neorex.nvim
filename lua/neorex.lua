local rex = require("neorex.rex")
local runner = require("neorex.runner")

local M = {}
local keys = { left = "h", down = "j", up = "k", right = "l" }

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

  if not rex.inside() then
    return false
  end

  return rex.request({ "focus", "-s", vim.env.REX_BLOCK, direction })
end

---@param on_attach? fun(block: string)
---@return boolean? opened
---@return string? error
function M.attach(on_attach)
  return runner.attach({ select_single = false, suggest_open = false, on_attach = on_attach })
end

---@param input {block?: string, text: string}
---@return boolean? accepted
---@return string? error
function M.send(input)
  local submit, err = runner.prepare_send(input)
  if not submit then
    return nil, err
  end
  return submit(input.block)
end

---@param block? string
---@return boolean? accepted
---@return string? error
function M.send_selection(block)
  local text, err = require("neorex.selection").visual_text()
  if not text then
    return nil, err or "select text in Visual mode first"
  end

  return M.send({ block = block, text = text })
end

return M
