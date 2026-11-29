local neorex = require("neorex")
local rex = require("neorex.rex")
local runner = require("neorex.runner")

local M = {}
local remembered_command

local function report(message)
  vim.api.nvim_echo({ { "Neorex: " .. message } }, true, { err = true })
end

local function focus_back()
  local previous = vim.fn.winnr("#")
  if previous > 0 and previous ~= vim.fn.winnr() then
    local moved, err = pcall(vim.cmd.wincmd, "p")
    if not moved then
      return nil, tostring(err)
    end

    return true
  end

  local client = rex.default()
  local editor = client:editor_block()
  if not editor then
    return false
  end

  local reversed, err = client:focus_previous(editor)
  if not reversed then
    assert(err ~= nil)
    return nil, err.message
  end

  return true
end

local function run_in(block, once)
  local text = remembered_command
  if once or not text then
    text = vim.fn.input(once and "Run once: " or "Runner command: ")
    if text == "" then
      return true
    end

    if not once then
      remembered_command = text
    end
  end

  return neorex.send({ block = block, text = text })
end

local function with_runner(action)
  local block = runner.target()
  if block then
    return action(block)
  end

  return runner.attach({
    suggest_open = true,
    on_attach = function(chosen)
      local _, err = action(chosen)
      if err then
        report(err)
      end
    end,
  })
end

local function run(mode)
  return with_runner(function(block)
    return run_in(block, mode == "once")
  end)
end

local function forget()
  remembered_command = nil
  return true
end

local function send()
  local text, err = require("neorex.selection").visual_text()
  if err then
    return nil, err
  end

  if not text then
    text = vim.api.nvim_get_current_line()
    if text:find("\0", 1, true) then
      return nil, "line contains a NUL byte"
    end
  end

  local submit, reason = runner.prepare_send({ text = text })
  if not submit then
    return nil, reason
  end
  return with_runner(submit)
end

local branches = {
  focus = {
    back = { run = focus_back },
    left = {
      run = function()
        return neorex.navigate("left")
      end,
    },
    down = {
      run = function()
        return neorex.navigate("down")
      end,
    },
    up = {
      run = function()
        return neorex.navigate("up")
      end,
    },
    right = {
      run = function()
        return neorex.navigate("right")
      end,
    },
  },
  runner = {
    attach = {
      run = function()
        return runner.attach({ suggest_open = true })
      end,
    },
    clear = { run = runner.clear },
    close = { run = runner.close },
    focus = { run = runner.focus },
    forget = { run = forget },
    hide = { run = runner.hide },
    interrupt = { run = runner.interrupt },
    open = { run = runner.open, choices = { below = true, right = true } },
    resize = { run = runner.resize },
    run = { run = run, choices = { once = true }, optional_argument = true },
    send = { run = send },
  },
}

local function matching(items, prefix, preceding)
  local result = {}
  for name in pairs(items) do
    if vim.startswith(name, prefix) then
      table.insert(result, (preceding or "") .. name)
    end
  end
  table.sort(result)
  return result
end

local function names(items)
  return table.concat(matching(items, ""), "|")
end

function M.execute(args, has_range)
  local branch, action, argument = unpack(args)
  if has_range then
    if branch == "runner" and action == "send" then
      return report("use a Visual mapping with <Cmd>Neorex runner send<CR> to send the selection")
    end

    return report("this command does not accept a line range")
  end

  local actions = branches[branch]
  if not actions then
    return report("expected " .. names(branches))
  end

  local command = actions[action]
  if not command then
    return report("expected " .. names(actions) .. " after " .. branch)
  end

  if command.choices then
    local valid = (#args == 2 and command.optional_argument) or (#args == 3 and command.choices[argument])
    if not valid then
      return report("expected " .. names(command.choices) .. " as the only argument to " .. branch .. " " .. action)
    end
  elseif #args ~= 2 then
    return report(branch .. " " .. action .. " takes no arguments")
  end

  local _, err = command.run(argument)
  if err then
    report(err)
  end
end

function M.complete(lead, line, cursor)
  -- Completion can replace multiple tab-separated arguments at once.
  local preceding, suffix = lead:match("^(.*%s)(%S*)$")
  local prefix = suffix or lead
  local ok, parsed = pcall(vim.api.nvim_parse_cmd, line:sub(1, cursor - #prefix), {})
  if not ok then
    return {}
  end

  local args = parsed.args or {}
  local branch, action = args[1], args[2]
  if not branch then
    return matching(branches, prefix, preceding)
  end

  local actions = branches[branch]
  if not actions or args[3] then
    return {}
  end

  if not action then
    return matching(actions, prefix, preceding)
  end

  local command = actions[action]
  if command and command.choices then
    return matching(command.choices, prefix, preceding)
  end
  return {}
end

return M
