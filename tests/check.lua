local neorex
local editor = "block:01a10d99-0c06-7795-bf67-798ce4c36a30"
local runner = "block:01a10d99-0c06-7795-bf67-798ce4c36a33"
local other = "block:01a10d99-0c06-7795-bf67-798ce4c36a32"
local failures = {}
local count = 0

local function set_picker(select)
  vim.ui.select = select
end

local function check(name, run)
  package.loaded.neorex = nil
  package.loaded["neorex.commands"] = nil
  package.loaded["neorex.layout"] = nil
  package.loaded["neorex.rex"] = nil
  package.loaded["neorex.runner"] = nil
  neorex = require("neorex")
  local select = vim.ui.select
  vim.cmd("silent! only!")
  vim.cmd.enew({ bang = true })
  vim.o.selection = "inclusive"
  vim.o.selectmode = ""
  vim.o.virtualedit = ""
  vim.v.errmsg = ""
  vim.env.REX_BLOCK = editor
  vim.env.REX_SERVER = "unix:/unused-neorex-test"
  vim.env.REX_BIN_DIR = vim.fs.joinpath(vim.fn.getcwd(), "tests", "bin")
  vim.env.NEOREX_CALLS = vim.fn.tempname()
  vim.env.NEOREX_PAYLOAD = vim.fn.tempname()
  vim.env.NEOREX_REX_ERROR = nil
  vim.env.NEOREX_REX_EXIT_CODE = nil
  vim.env.NEOREX_INTERRUPT = nil
  vim.env.NEOREX_HANG = nil
  vim.env.NEOREX_VIEW = nil
  vim.env.NEOREX_BLOCKS = nil
  vim.env.NEOREX_MISSING_TERMINAL = nil
  vim.env.NEOREX_PROCESS = '{"last_exit":null}'
  vim.env.NEOREX_PASTE_ERROR = nil
  vim.env.NEOREX_ENTER_ERROR = nil

  local ok, err = xpcall(run, debug.traceback)
  set_picker(select)
  count = count + 1
  if not ok then
    table.insert(failures, name .. "\n" .. err)
  end
end

local function equal(expected, actual)
  assert(vim.deep_equal(expected, actual), ("expected %s, got %s"):format(vim.inspect(expected), vim.inspect(actual)))
end

local function no_cli()
  equal(0, vim.fn.filereadable(vim.env.NEOREX_CALLS))
end

check("focus completion lists directions and history", function()
  equal({ "back", "down", "left", "right", "up" }, vim.fn.getcompletion("Neorex focus ", "cmdline"))
  no_cli()
end)

check("runner completion narrows by action and position", function()
  equal({ "runner" }, vim.fn.getcompletion("Neorex r", "cmdline"))
  equal({ "open" }, vim.fn.getcompletion("Neorex runner o", "cmdline"))
  equal({ "below", "right" }, vim.fn.getcompletion("Neorex runner open ", "cmdline"))
  equal({ "once" }, vim.fn.getcompletion("Neorex runner run ", "cmdline"))
  equal({ "runner\tforget" }, vim.fn.getcompletion("Neorex runner\tfor", "cmdline"))
  no_cli()
end)

local function recorded_calls(...)
  local calls = {}
  for _, args in ipairs({ ... }) do
    vim.list_extend(calls, { "--autostart=false", "--timeout=750ms" })
    vim.list_extend(calls, args)
  end

  equal(calls, vim.fn.readfile(vim.env.NEOREX_CALLS))
end

local function inspect_process(block)
  return { "api", "call", "-s", editor, "com.superlogical.terminal.process", vim.json.encode({ block_id = block }) }
end

local paste = { "api", "call", "-s", editor, "block.event", "-" }
local inspect_window = { "window", "inspect", "-s", editor, "--json" }

local function enter(block)
  return { "send-key", "-s", editor, "-b", block, "enter" }
end

local function pasted(block, text)
  local payload = vim.json.decode(table.concat(vim.fn.readfile(vim.env.NEOREX_PAYLOAD), "\n"))
  equal({ block_id = block, event = { type = "paste", payload = { text = text } } }, payload)
end

for direction, split in pairs({
  left = "rightbelow vsplit",
  right = "leftabove vsplit",
  up = "rightbelow split",
  down = "leftabove split",
}) do
  check("moves " .. direction .. " inside Neovim without contacting Rex", function()
    local neighbor = vim.api.nvim_get_current_win()
    vim.cmd(split)

    assert(neorex.navigate(direction))
    equal(neighbor, vim.api.nvim_get_current_win())
    no_cli()
  end)
end

dofile("tests/mappings.lua")

for key, split in pairs({
  h = "rightbelow vsplit",
  l = "leftabove vsplit",
  j = "leftabove split",
  k = "rightbelow split",
}) do
  check("moves to the neighbor using the documented Ctrl-" .. key .. " mapping", function()
    local neighbor = vim.api.nvim_get_current_win()
    vim.cmd(split)
    vim.api.nvim_feedkeys(vim.keycode("<C-" .. key .. ">"), "mx", false)
    equal(neighbor, vim.api.nvim_get_current_win())
    no_cli()
  end)
end

check("documented attach mapping reports the error outside Rex", function()
  vim.env.REX_BLOCK = nil

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xa"), "mx", false)
  equal("Neorex: Neovim is outside Rex", vim.v.errmsg)
  no_cli()
end)

check("clear without an attached runner shows how to pick one", function()
  vim.api.nvim_feedkeys(vim.keycode("<Leader>xc"), "mx", false)

  equal("Neorex: choose a runner with :Neorex runner attach or open", vim.v.errmsg)
  no_cli()
end)

check("returns to the previous Neovim window without contacting Rex", function()
  local previous = vim.api.nvim_get_current_win()
  vim.cmd("rightbelow vsplit")

  vim.api.nvim_feedkeys(vim.keycode("<C-\\>"), "mx", false)

  equal(previous, vim.api.nvim_get_current_win())
  no_cli()
end)

for _, missing in ipairs({ { "REX_BLOCK" }, { "REX_SERVER" }, { "REX_BLOCK", "REX_SERVER" } }) do
  check("stays local without " .. table.concat(missing, " and "), function()
    for _, key in ipairs(missing) do
      vim.env[key] = nil
    end
    local right = vim.api.nvim_get_current_win()
    vim.cmd("leftabove vsplit")

    assert(neorex.navigate("right"))
    equal(right, vim.api.nvim_get_current_win())
    equal({ false }, { neorex.navigate("right") })
    equal({ nil, "Neovim is outside Rex" }, { neorex.attach() })
    equal({ nil, "Neovim is outside Rex" }, { neorex.send({ block = runner, text = "ls" }) })
    no_cli()
  end)
end

check("delegates the edge to the editor's Rex session", function()
  assert(neorex.navigate("down"))
  recorded_calls({ "focus", "-s", editor, "down" })
end)

check("finds the Rex executable on PATH when REX_BIN_DIR is absent", function()
  vim.env.REX_BIN_DIR = nil
  assert(neorex.navigate("down"))
  recorded_calls({ "focus", "-s", editor, "down" })
end)

local function host_key(key, process, creator)
  local bindings, focus = {}, nil
  local host = {
    bind = function(chord, callback)
      bindings[chord] = callback
    end,
    block = {
      call = function(name, method, args)
        equal({ "com.superlogical.terminal", "process", { block_id = editor } }, { name, method, args })
        return process
      end,
    },
    session = {
      describe_block = function(args)
        equal(nil, process)
        equal(editor, args.block_id)
        if creator then
          return { block = { creator_name = creator } }
        end
      end,
      focus_direction = function(args)
        focus = args.direction
        return {}
      end,
    },
  }
  local config = assert(loadfile("examples/rex.lua"))
  setfenv(config, setmetatable({ rex = host }, { __index = _G }))()
  local handled = bindings["ctrl+" .. key]({ block_id = editor })
  return { handled, focus }
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  check("moves Rex focus " .. direction .. " from a shell", function()
    equal({ true, direction }, host_key(key, { foreground = { name = "sh" } }))
  end)
end

for name, foreground in pairs({
  neovim = { name = "nvim" },
  lunarvim = { name = "lvim" },
  wrapped = { name = ".nvim-wrapped" },
  symlink = { name = "build-42", path = "/opt/build-42", invoked_path = "/bin/nvim" },
  executable = { name = "edit", path = "/opt/nvim", argv0 = "work" },
  argv0 = { name = "", argv0 = [[C:\Tools\NVIMDIFF.EXE]] },
  unidentified = {},
}) do
  check("forwards the original Rex chord for " .. name, function()
    equal({ false }, host_key("h", { foreground = foreground }))
  end)
end

for name, foreground in pairs({
  ["a similar name"] = { name = "nvim-lsp" },
  ["another editor"] = { name = "vim" },
  ["a known executable with a misleading argv0"] = { name = "sh", path = "/bin/sh", argv0 = "nvim" },
  ["a known name with a misleading argv0"] = { name = "sh", argv0 = "nvim" },
  ["a script launched by the editor"] = { name = "sh", script = "/opt/nvim" },
}) do
  check("moves Rex focus for " .. name, function()
    equal({ true, "left" }, host_key("h", { foreground = foreground, ancestors = { { name = "nvim" } } }))
  end)
end

check("forwards a chord in a terminal without a foreground process", function()
  equal({ false }, host_key("h", {}))
end)

check("moves Rex focus when the terminal was kept open after exit", function()
  equal({ true, "left" }, host_key("h", { last_exit = { exit_code = 0 } }))
end)

check("forwards a chord when a terminal process lookup fails", function()
  equal({ false }, host_key("h", nil, "com.superlogical.terminal"))
end)

check("forwards a chord when Rex cannot identify the block", function()
  equal({ false }, host_key("h", nil, nil))
end)

check("moves Rex focus from a filesystem block", function()
  equal({ true, "left" }, host_key("h", nil, "com.superlogical.fs"))
end)

check("reports an unavailable editor move", function()
  local result
  vim.api.nvim_create_autocmd("CmdwinEnter", {
    once = true,
    callback = function()
      result = { neorex.navigate("up") }
    end,
  })

  vim.api.nvim_feedkeys("q:\3", "nx", false)
  assert(result and result[1] == nil and result[2]:find("E11", 1, true))
  no_cli()
end)

check("pastes literal text and submits to the same terminal", function()
  local text = [[printf '%s\n' "$HOME"; echo 'λ']]
  assert(neorex.send({ block = runner, text = text }))

  recorded_calls(inspect_process(runner), paste, enter(runner))
  pasted(runner, text)
end)

local function terminal(id)
  return { block_id = id, creator_name = "com.superlogical.terminal", label = "shell" }
end

local function single(block)
  return { kind = "tiled", blocks = { block }, layout = { block_id = block.block_id } }
end

local function seed_runner_window()
  local note = { block_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a34", creator_name = "note" }
  local split = {
    direction = "horizontal",
    before = { block_id = editor },
    after = { split = { direction = "vertical", before = { block_id = other }, after = { block_id = runner } } },
  }
  local minimized = single(terminal("block:01a10d99-0c06-7795-bf67-798ce4c36a35"))
  minimized.kind, minimized.state = "floating", "minimized"
  vim.env.NEOREX_VIEW = vim.json.encode({
    layers = {
      {
        kind = "tiled",
        layout = { split = split },
        blocks = { terminal(editor), terminal(other), terminal(runner) },
      },
      single(note),
      minimized,
    },
  })
end

local function no_submission()
  local calls = vim.fn.readfile(vim.env.NEOREX_CALLS)
  assert(not vim.tbl_contains(calls, "block.event"))
  assert(not vim.tbl_contains(calls, "send-key"))
end

local function picker(on_attach)
  seed_runner_window()
  local choose
  set_picker(function(items, opts, on_choice)
    local labels = vim.tbl_map(opts.format_item, items)
    equal({ "right / top · shell", "right / bottom · shell" }, labels)
    choose = function(position)
      if position == nil then
        return on_choice(nil, nil)
      end
      local index = vim.fn.index(labels, "right / " .. position .. " · shell") + 1
      assert(index > 0)
      on_choice(items[index], index)
    end
  end)
  vim.fn.delete(vim.env.NEOREX_CALLS)
  assert(neorex.attach(on_attach))
  no_submission()
  vim.fn.delete(vim.env.NEOREX_CALLS)
  return assert(choose)
end

local function attach_runner()
  picker()("bottom")
  vim.fn.delete(vim.env.NEOREX_CALLS)
end

local function seed_only_runner(id)
  id = id or runner
  local layout = { split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = id } } }
  vim.env.NEOREX_VIEW = vim.json.encode({
    layers = { { kind = "tiled", layout = layout, blocks = { terminal(editor), terminal(id) } } },
  })
  set_picker(function()
    error("opened a one-item picker")
  end)
end

check("explicit attach selects the only neighboring terminal without a picker", function()
  seed_only_runner()

  vim.cmd("Neorex runner attach")

  recorded_calls(inspect_window, inspect_process(runner))
  assert(neorex.send({ text = "pwd" }))
  pasted(runner, "pwd")
end)

check("run sends to the only eligible terminal without a picker", function()
  seed_only_runner()

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xr") .. "pwd\r", "mx", false)

  pasted(runner, "pwd")
end)

check("send submits the current line to the only eligible terminal without a picker", function()
  seed_only_runner()
  vim.api.nvim_set_current_line("pwd")

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

  pasted(runner, "pwd")
end)

check("send leaves the remaining terminal alone after closing the runner", function()
  attach_runner()
  vim.cmd("Neorex runner close")
  seed_only_runner(other)
  vim.env.NEOREX_MISSING_TERMINAL = runner
  vim.api.nvim_set_current_line("pwd")

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

  no_submission()
  assert(vim.v.errmsg:find("Choose another runner", 1, true))
end)

check("attach skips a terminal removed during discovery", function()
  seed_runner_window()
  vim.env.NEOREX_MISSING_TERMINAL = other
  vim.env.NEOREX_BLOCKS = vim.json.encode({ blocks = { terminal(editor), terminal(runner) } })
  set_picker(function()
    error("attach offered a terminal Rex already removed")
  end)

  vim.cmd("Neorex runner attach")

  assert(neorex.send({ text = "pwd" }))
  pasted(runner, "pwd")
end)

check("canceling the picker opened by run leaves the command unsent", function()
  seed_runner_window()
  local choose
  set_picker(function(_, _, on_choice)
    choose = on_choice
  end)

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xr"), "mx", false)
  assert(choose, "runner picker did not open")(nil, nil)

  equal("", vim.v.errmsg)
  no_submission()
end)

check("run sends to the terminal chosen after the mapping returns", function()
  seed_runner_window()
  local choose
  set_picker(function(items, _, on_choice)
    choose = function()
      on_choice(items[2], 2)
    end
  end)

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xr"), "mx", false)
  no_submission()
  vim.fn.delete(vim.env.NEOREX_CALLS)

  assert(choose, "runner picker did not open")
  vim.api.nvim_feedkeys("pwd\r", "n", false)
  choose()

  recorded_calls(inspect_process(runner), inspect_window, inspect_process(runner), paste, enter(runner))
  pasted(runner, "pwd")
end)

check("a one-off uses the chosen runner and leaves the repeat command unset", function()
  seed_runner_window()
  local choose
  set_picker(function(items, opts, on_choice)
    choose = function()
      local index = vim.fn.index(vim.tbl_map(opts.format_item, items), "right / bottom · shell") + 1
      assert(index > 0)
      on_choice(items[index], index)
    end
  end)

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xR"), "mx", false)
  assert(choose, "runner picker did not open")
  no_submission()
  vim.fn.delete(vim.env.NEOREX_CALLS)
  vim.api.nvim_feedkeys("pwd\r", "n", false)
  choose()

  recorded_calls(inspect_process(runner), inspect_window, inspect_process(runner), paste, enter(runner))
  pasted(runner, "pwd")

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xr") .. "ls\r", "mx", false)
  pasted(runner, "ls")
end)

check("submitting an empty one-off leaves the saved command unsent", function()
  attach_runner()
  local run = vim.keycode("<Leader>xr")
  vim.api.nvim_feedkeys(run .. "pwd\r", "mx", false)
  vim.fn.delete(vim.env.NEOREX_CALLS)

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xR") .. "\r", "mx", false)

  equal("", vim.v.errmsg)
  no_cli()
  vim.fn.delete(vim.env.NEOREX_PAYLOAD)
  vim.api.nvim_feedkeys(run, "mx", false)
  pasted(runner, "pwd")
end)

check("rejects an unknown run mode without replaying the saved command", function()
  attach_runner()
  vim.api.nvim_feedkeys(vim.keycode("<Leader>xr") .. "pwd\r", "mx", false)
  vim.fn.delete(vim.env.NEOREX_CALLS)

  local ok, err = pcall(function()
    vim.cmd("Neorex runner run typo")
  end)

  assert(not ok and vim.endswith(tostring(err), "Neorex: expected once as the only argument to runner run"), err)
  no_cli()
end)

check("rejects an unexpected target before closing the runner", function()
  attach_runner()

  local ok, err = pcall(function()
    vim.cmd("Neorex runner close sibling")
  end)

  assert(not ok and vim.endswith(tostring(err), "Neorex: runner close takes no arguments"), err)
  no_cli()
end)

check("rejects a resize when Rex omits the split ratio", function()
  attach_runner()
  vim.env.NEOREX_VIEW = vim.json.encode({
    windows = {
      {
        layers = {
          {
            layout = {
              split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = runner } },
            },
          },
        },
      },
    },
  })

  local ok, err = pcall(function()
    vim.cmd("Neorex runner resize")
  end)

  assert(not ok and vim.endswith(tostring(err), "Neorex: invalid Rex session layout"), err)
  recorded_calls({ "api", "call", "-s", editor, "session.view" })
end)

check("requires attachment for implicit sends", function()
  equal({ nil, "attach a Rex terminal first" }, { neorex.send({ text = "ls" }) })
  no_cli()
end)

check("explains how to recover from an unconfirmed runner open", function()
  vim.env.NEOREX_REX_ERROR = "timed out waiting for rex"

  local ok, err = pcall(function()
    vim.cmd("Neorex runner open below")
  end)

  assert(not ok and tostring(err):find("Rex did not confirm opening the runner", 1, true), err)
  assert(vim.endswith(tostring(err), "If the terminal appeared, use :Neorex runner attach."), err)
  recorded_calls({
    "split",
    "-b",
    editor,
    "--label=nvim-runner",
    "--focus=false",
    "--split=below",
    "--ratio=50",
    "--cwd=" .. vim.fn.getcwd(),
    "--json",
  })
end)

check("reports a malformed inventory when it cannot confirm the runner is gone", function()
  attach_runner()
  vim.env.NEOREX_MISSING_TERMINAL = runner
  vim.env.NEOREX_BLOCKS = "bad json"

  vim.api.nvim_feedkeys(vim.keycode("<Leader>x-"), "mx", false)

  equal("Neorex: invalid Rex block list", vim.v.errmsg)
  equal(0, vim.fn.count(vim.fn.readfile(vim.env.NEOREX_CALLS), "split"))
end)

check("reports a window containing only the editor", function()
  vim.env.NEOREX_VIEW = vim.json.encode({ layers = { single(terminal(editor)) } })
  equal({ nil, "no other Rex terminals in this window" }, { neorex.attach() })

  local ok, err = pcall(function()
    vim.cmd("Neorex runner attach")
  end)

  assert(not ok and tostring(err):find(":Neorex runner open below", 1, true), err)
end)

check("send suggests opening a runner when all other terminals have exited", function()
  seed_runner_window()
  vim.env.NEOREX_PROCESS = '{"last_exit":{"exit_code":0}}'

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

  assert(vim.v.errmsg:find(":Neorex runner open below", 1, true))
  no_submission()
end)

check("discards the fallback active window when the editor is detached", function()
  vim.env.NEOREX_VIEW = vim.json.encode({ layers = { single(terminal(other)) } })
  equal({ nil, "no other Rex terminals in this window" }, { neorex.attach() })
end)

for reason, response in pairs({
  ["broken JSON"] = "bad json",
  ["a missing layers field"] = "{}",
  ["a malformed layer"] = '{"layers":[false]}',
  ["an invalid terminal ID"] = vim.json.encode({ layers = { single(terminal(editor)), single(terminal("bad-id")) } }),
}) do
  check("rejects a Rex window with " .. reason, function()
    vim.env.NEOREX_VIEW = response
    equal({ nil, "invalid Rex window" }, { neorex.attach() })
  end)
end

check("accepts empty Rex layers", function()
  vim.env.NEOREX_VIEW = '{"layers":null}'
  equal({ nil, "no other Rex terminals in this window" }, { neorex.attach() })
end)

check("reports a failed Rex window lookup", function()
  vim.env.NEOREX_REX_ERROR = "window not found"
  equal({ nil, "window not found" }, { neorex.attach() })
end)

check("uses Rex's horizontal presentation for an unknown split direction", function()
  local floating = single(terminal(runner))
  floating.kind, floating.bounds = "floating", { 0.6, 0.1, 0.4, 0.8 }
  vim.env.NEOREX_VIEW = vim.json.encode({
    layers = {
      {
        kind = "tiled",
        layout = { split = { direction = "unknown", before = { block_id = editor }, after = { block_id = other } } },
        blocks = { terminal(editor), terminal(other) },
      },
      floating,
    },
  })
  local labels
  set_picker(function(items, opts)
    labels = vim.tbl_map(opts.format_item, items)
  end)

  assert(neorex.attach())
  equal({ "right · shell", "float 1 (right) · shell" }, labels)
end)

check("locates targets above an empty tiled layer", function()
  local floating = single(terminal(runner))
  floating.kind, floating.bounds = "floating", { 0.6, 0.1, 0.4, 0.8 }
  local origin = single(terminal(editor))
  origin.kind, origin.bounds = "floating", { 0, 0, 0.2, 0.2 }
  local left = single(terminal(other))
  left.kind, left.bounds = "floating", { 0, 0.3, 0.3, 0.5 }
  vim.env.NEOREX_VIEW = vim.json.encode({
    layers = { { kind = "tiled", blocks = vim.NIL, layout = vim.NIL }, floating, origin, left },
  })
  local labels
  set_picker(function(items, opts)
    labels = vim.tbl_map(opts.format_item, items)
  end)

  assert(neorex.attach())
  equal({ "float 1 (right) · shell", "float 3 (left) · shell" }, labels)
end)

check("locates same-name floating terminals in the window", function()
  local left, right = single(terminal(other)), single(terminal(runner))
  left.kind, left.bounds = "floating", { 0, 0.1, 0.4, 0.8 }
  right.kind, right.bounds = "floating", { 0.6, 0.1, 0.4, 0.8 }
  vim.env.NEOREX_VIEW = vim.json.encode({ layers = { single(terminal(editor)), right, left } })
  local labels
  set_picker(function(items, opts)
    labels = vim.tbl_map(opts.format_item, items)
  end)
  assert(neorex.attach())
  equal({ "float 1 (right) · shell", "float 2 (left) · shell" }, labels)
end)

check("includes working directories for duplicate terminal labels", function()
  seed_runner_window()
  vim.env.NEOREX_PROCESS = '{"last_exit":null,"foreground":{"cwd":"/work/project"}}'
  local labels
  set_picker(function(items, opts)
    labels = vim.tbl_map(opts.format_item, items)
  end)

  assert(neorex.attach())

  equal({ "right / top · shell · /work/project", "right / bottom · shell · /work/project" }, labels)
end)

check("labels a terminal occupying the whole tiled layout when the editor floats", function()
  local origin, floating = single(terminal(editor)), single(terminal(other))
  origin.kind, origin.bounds = "floating", { 0, 0, 0.2, 0.2 }
  floating.kind, floating.bounds = "floating", { 0.6, 0.1, 0.4, 0.8 }
  vim.env.NEOREX_VIEW = vim.json.encode({ layers = { single(terminal(runner)), origin, floating } })
  local labels
  set_picker(function(items, opts)
    labels = vim.tbl_map(opts.format_item, items)
  end)

  assert(neorex.attach())

  equal({ "tiled · shell", "float 2 (right) · shell" }, labels)
end)

check("a tiled zoom hides tiled runners and leaves floating runners eligible", function()
  seed_only_runner(other)
  local window = vim.json.decode(vim.env.NEOREX_VIEW)
  local floating = single(terminal(runner))
  floating.kind, floating.bounds = "floating", { 0.6, 0.1, 0.4, 0.8 }
  table.insert(window.layers, floating)
  window.zoomed_block_id = editor
  window.tiled_zoomed_block_id = editor
  vim.env.NEOREX_VIEW = vim.json.encode(window)
  local attached

  assert(neorex.attach(function(id)
    attached = id
  end))

  equal(runner, attached)
end)

check("offers the zoomed terminal without the other tiled panes", function()
  seed_runner_window()
  local window = vim.json.decode(vim.env.NEOREX_VIEW)
  window.zoomed_block_id = runner
  window.tiled_zoomed_block_id = runner
  vim.env.NEOREX_VIEW = vim.json.encode(window)
  set_picker(function()
    error("opened a picker for the zoomed terminal")
  end)

  assert(neorex.attach())

  assert(neorex.send({ text = "pwd" }))
  pasted(runner, "pwd")
end)

check("attaches by position and preserves the selection on cancellation", function()
  local chosen = {}
  local function attached(id)
    table.insert(chosen, id)
  end
  picker(attached)("bottom")
  picker(attached)(nil)
  equal({ runner }, chosen)
  assert(neorex.send({ text = "make" }))
  recorded_calls(inspect_process(runner), paste, enter(runner))
  pasted(runner, "make")
end)

for name, failure in pairs({
  closed = {
    variable = "NEOREX_MISSING_TERMINAL",
    value = other,
    warning = "block no longer exists",
  },
  exited = {
    variable = "NEOREX_PROCESS",
    value = '{"last_exit":{"exit_code":0}}',
    warning = "the Rex terminal's program has exited",
  },
}) do
  check("keeps the current runner when the chosen terminal has " .. name, function()
    local attached = {}
    attach_runner()
    local choose = picker(function(id)
      table.insert(attached, id)
    end)
    local previous = vim.env[failure.variable]
    vim.env[failure.variable] = failure.value
    vim.cmd.messages("clear")

    choose("top")
    recorded_calls(inspect_process(other))
    equal(failure.warning, vim.api.nvim_exec2("messages", { output = true }).output)
    equal({}, attached)

    vim.env[failure.variable] = previous
    assert(neorex.send({ text = "pwd" }))
    pasted(runner, "pwd")
  end)
end

check("only the newest open picker can change the runner", function()
  local first = picker()
  local second = picker()
  first("bottom")
  equal({ nil, "attach a Rex terminal first" }, { neorex.send({ text = "ls" }) })
  second("top")
  assert(neorex.send({ text = "ls" }))
  pasted(other, "ls")
end)

check("a picker cannot attach a terminal that left the window", function()
  local attached
  local choose = picker(function(id)
    attached = id
  end)
  seed_only_runner(other)
  vim.cmd.messages("clear")

  choose("bottom")

  equal(nil, attached)
  equal(
    "the chosen terminal is no longer visible in this Rex window",
    vim.api.nvim_exec2("messages", { output = true }).output
  )
end)

check("a picker cannot attach a terminal hidden behind a floating zoom", function()
  local attached
  local choose = picker(function(id)
    attached = id
  end)
  local id = "block:01a10d99-0c06-7795-bf67-798ce4c36a36"
  local floating = single(terminal(id))
  floating.kind, floating.bounds = "floating", { 0.6, 0.1, 0.4, 0.8 }
  local window = vim.json.decode(vim.env.NEOREX_VIEW)
  table.insert(window.layers, floating)
  window.zoomed_block_id = id
  vim.env.NEOREX_VIEW = vim.json.encode(window)
  vim.cmd.messages("clear")

  choose("bottom")

  equal(nil, attached)
  equal({ nil, "attach a Rex terminal first" }, { neorex.send({ text = "pwd" }) })
  equal(
    "the chosen terminal is no longer visible in this Rex window",
    vim.api.nvim_exec2("messages", { output = true }).output
  )
end)

check("ignores an older callback after the new runner is selected", function()
  local first = picker()
  picker()("top")
  first("bottom")
  assert(neorex.send({ text = "ls" }))
  pasted(other, "ls")
end)

check("honors explicit targets without replacing the attachment", function()
  attach_runner()
  assert(neorex.send({ block = other, text = "pwd" }))
  recorded_calls(inspect_process(other), paste, enter(other))
  pasted(other, "pwd")
  vim.fn.delete(vim.env.NEOREX_CALLS)
  assert(neorex.send({ text = "ls" }))
  recorded_calls(inspect_process(runner), paste, enter(runner))
  pasted(runner, "ls")
end)

check("sends the current line with the documented Normal-mode runner mapping", function()
  attach_runner()
  vim.api.nvim_set_current_line("pwd")

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

  recorded_calls(inspect_process(runner), paste, enter(runner))
  pasted(runner, "pwd")
end)

check("sends the original visual selection after a delayed runner choice", function()
  seed_runner_window()
  local choose
  set_picker(function(items, _, on_choice)
    choose = function()
      on_choice(items[1], 1)
    end
  end)
  vim.api.nvim_set_current_line("make test")
  vim.cmd.normal({ args = { "0wve" }, bang = true })

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)
  no_submission()
  vim.fn.delete(vim.env.NEOREX_CALLS)
  vim.cmd.normal({ args = { "\27" }, bang = true })
  vim.api.nvim_set_current_line("modified buffer")
  assert(choose, "runner picker did not open")()

  recorded_calls(inspect_process(other), inspect_window, inspect_process(other), paste, enter(other))
  pasted(other, "test")
end)

check("rejects invalid UTF-8 before asking for a runner", function()
  seed_runner_window()
  vim.api.nvim_set_current_line(string.char(255))

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

  equal("Neorex: expected UTF-8 text", vim.v.errmsg)
  no_cli()
end)

check("the documented run mapping remembers a command until forgotten", function()
  attach_runner()
  local run = vim.keycode("<Leader>xr")

  vim.api.nvim_feedkeys(run .. "pwd\r", "mx", false)
  pasted(runner, "pwd")

  vim.fn.delete(vim.env.NEOREX_PAYLOAD)
  vim.api.nvim_feedkeys(run .. "\27", "mx", false)
  pasted(runner, "pwd")

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xf"), "mx", false)
  vim.api.nvim_feedkeys(run .. "ls\r", "mx", false)
  pasted(runner, "ls")
end)

check("submits Visual text with the documented selection mapping", function()
  attach_runner()
  vim.api.nvim_set_current_line("make test")
  vim.cmd.normal({ args = { "0wve" }, bang = true })

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

  recorded_calls(inspect_process(runner), paste, enter(runner))
  pasted(runner, "test")
  vim.cmd.normal({ args = { "\27" }, bang = true })
end)

check("registers :Neorex without a range", function()
  local command = vim.api.nvim_get_commands({}).Neorex

  assert(command ~= nil, "expected :Neorex command to be registered")
  equal(nil, command.range)
end)

check("rejects a typed Visual command range on runner send", function()
  attach_runner()
  vim.api.nvim_set_current_line("make test")
  vim.cmd.normal({ args = { "0wve" }, bang = true })

  vim.api.nvim_feedkeys(vim.keycode(":Neorex runner send<CR>"), "xt", false)

  assert(vim.startswith(vim.v.errmsg, "E481:"), vim.v.errmsg)
  no_cli()
end)

check("rejects a numeric send range that matches the previous Visual selection", function()
  attach_runner()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "make test", "make lint" })
  vim.cmd.normal({ args = { "gg0wvj\27" }, bang = true })

  vim.api.nvim_feedkeys(vim.keycode(":1,2Neorex runner send<CR>"), "xt", false)

  assert(vim.startswith(vim.v.errmsg, "E481:"), vim.v.errmsg)
  no_cli()
end)

check("rejects a line range on runner clear", function()
  attach_runner()

  vim.api.nvim_feedkeys(vim.keycode(":1Neorex runner clear<CR>"), "xt", false)

  assert(vim.startswith(vim.v.errmsg, "E481:"), vim.v.errmsg)
  no_cli()
end)

check("reports a stale attachment without redirecting or retrying", function()
  attach_runner()
  vim.env.NEOREX_REX_ERROR = "block no longer exists"
  equal(
    { nil, "block no longer exists\nChoose another runner with :Neorex runner attach or open." },
    { neorex.send({ text = "ls" }) }
  )
  recorded_calls(inspect_process(runner))
end)

check("clear reports a closed runner without redirecting or retrying", function()
  attach_runner()
  vim.env.NEOREX_REX_ERROR = "block no longer exists"

  vim.api.nvim_feedkeys(vim.keycode("<Leader>xc"), "mx", false)

  equal(
    "Neorex: block no longer exists\nIf the runner closed, choose another with :Neorex runner attach or open.",
    vim.v.errmsg
  )
  recorded_calls({
    "api",
    "call",
    "-s",
    editor,
    "com.superlogical.terminal.clear",
    vim.json.encode({ block_id = runner }),
  })
end)

local lines = { "some αβ", "a much longer line", "x" }
local function place()
  return {
    vim.api.nvim_get_current_win(),
    vim.fn.winsaveview(),
    vim.fn.getcurpos(),
    vim.fn.getpos("v"),
    vim.fn.mode(),
    vim.fn.getreginfo("0"),
    vim.fn.getreginfo('"'),
    vim.fn.getpos("'["),
    vim.fn.getpos("']"),
    vim.fn.getpos("'<"),
    vim.fn.getpos("'>"),
  }
end

check("preserves an empty unnamed register and the active Visual mode", function()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "first", "second" })
  vim.cmd.normal({ args = { "ggV\27G0v$" }, bang = true })
  vim.o.selectmode = "cmd"
  vim.fn.setreg("0", "important")
  vim.fn.setreg("z", {})
  vim.fn.setreg('"', { points_to = "z" })
  local before = place()

  assert(neorex.send_selection(runner))
  equal(before, place())
  vim.fn.setreg("z", "changed")
  equal("changed", vim.fn.getreg('"'))
  pasted(runner, "second")
  vim.cmd.normal({ args = { "\27" }, bang = true })
end)

local function selection(name, keys, expected, selection_option, buffer, virtualedit, operator_text)
  check(name, function()
    vim.o.selection = selection_option or "inclusive"
    vim.o.virtualedit = virtualedit or ""
    vim.api.nvim_buf_set_lines(0, 0, -1, false, buffer or lines)
    vim.fn.setreg("0", { "saved yank" }, "V")
    vim.fn.setreg("z", { "saved macro" }, "v")
    vim.fn.setreg('"', { points_to = "z" })
    vim.cmd.normal({ args = { keys }, bang = true })
    local before = place()

    assert(neorex.send_selection(runner))
    equal(before, place())
    recorded_calls(inspect_process(runner), paste, enter(runner))
    vim.cmd.normal({ args = { "y" }, bang = true })
    local yanked = table.concat(vim.fn.getreg('"', 1, true), "\n")
    equal(operator_text or expected, yanked)
    pasted(runner, expected)
  end)
end

selection("reads a reversed multibyte region", "gg$vh", "αβ")
selection("reads complete lines", "ggVj", "some αβ\na much longer line")
selection("includes a selected line break", "gg0v$", "some αβ\n")
selection("reads a rectangle", "gg0\22jl", "so\na ")
selection("reads a reversed block entirely in virtual space", "G$5l\22$", " ", "inclusive", { "" }, "all")
selection("extends a block through the longest line", "gg0\22jj$", table.concat(lines, "\n"))
selection("includes a line break at an exclusive boundary", "gg0vj0", "some αβ\n", "exclusive")
selection("respects an exclusive endpoint", "gg0v2l", "so", "exclusive")
selection("reads a single selected empty line", "gg0v", "\n", "exclusive", { "", "next" })
selection(
  "reads through an empty final row with old selection",
  "gg0vj0",
  "first\n",
  "old",
  { "first", "" },
  nil,
  "first"
)
selection(
  "sends the literal region when an old-selection yank expands to whole lines",
  "gg$vG0",
  "λ\nab12\n",
  "old",
  { "\tλ", "ab12", "" },
  nil,
  "\tλ\nab12"
)
selection(
  "retains tabs and virtual cells in a block extended with dollar",
  "gg0\22j$",
  "    λ        \n             ",
  "inclusive",
  { "\tλ", "ab12", "" },
  "block"
)

check("keeps the viewport for a selection longer than the window", function()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.tbl_map(tostring, vim.fn.range(1, 500)))
  vim.cmd.normal({ args = { "gg0v200Gzt" }, bang = true })
  vim.cmd.redraw()
  local before = place()

  assert(neorex.send_selection(runner))
  vim.cmd.redraw()
  equal(before, place())
  vim.cmd.normal({ args = { "\27" }, bang = true })
end)

check("leaves the previous edit repeatable after sending a selection", function()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc", "xyz" })
  vim.cmd.normal({ args = { "gg0r!" }, bang = true })
  vim.cmd.normal({ args = { "j0v$" }, bang = true })
  assert(neorex.send_selection(runner))
  vim.cmd.normal({ args = { "\27gg0l." }, bang = true })
  equal({ "!!c", "xyz" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
end)

check("sends a single virtual cell when a block ends back at the line end", function()
  vim.o.virtualedit = "all"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc" })
  vim.cmd.normal({ args = { "gg05l\22$" }, bang = true })
  assert(neorex.send_selection(runner))
  pasted(runner, " ")
  vim.cmd.normal({ args = { "y" }, bang = true })
  equal({ " " }, vim.fn.getreg('"', 1, true))
end)

local function virtual_selection(name, keys, buffer, selection_option, expected)
  check(name, function()
    vim.o.virtualedit = "all"
    vim.o.selection = selection_option
    vim.api.nvim_buf_set_lines(0, 0, -1, false, buffer)
    vim.cmd.normal({ args = { keys }, bang = true })
    local before = place()
    assert(neorex.send_selection(runner))
    equal(before, place())
    recorded_calls(inspect_process(runner), paste, enter(runner))
    pasted(runner, expected)
    vim.cmd.normal({ args = { "\27" }, bang = true })
  end)
end

virtual_selection(
  "sends the last row through its virtual endpoint",
  "gg02lvj4l",
  { "abcdef", "ghi" },
  "inclusive",
  "cdef\nghi    "
)
virtual_selection(
  "excludes the last virtual cell in a reversed selection",
  "gg02lvj4lo",
  { "abcdef", "ghi" },
  "exclusive",
  "cdef\nghi   "
)
virtual_selection(
  "sends a partial tab and complete interior rows",
  "gg02lvjj0",
  { "\tstart", "mid", "end" },
  "inclusive",
  "      start\nmid\ne"
)

check("requires an active Visual selection", function()
  equal({ nil, "select text in Visual mode first" }, { neorex.send_selection(runner) })
  no_cli()
end)

check("rejects binary selections", function()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a\0b" })
  vim.cmd.normal({ args = { "ggV" }, bang = true })

  equal({ nil, "selection contains a NUL byte" }, { neorex.send_selection(runner) })
  no_cli()
  vim.cmd.normal({ args = { "\27" }, bang = true })
end)

check("rejects malformed UTF-8 before contacting Rex", function()
  for _, invalid in ipairs({ "\255", "\192\175", "\237\160\128", "\240\159\152", "\244\144\128\128" }) do
    equal({ nil, "expected UTF-8 text" }, { neorex.send({ block = runner, text = invalid }) })
  end
  no_cli()
end)

for _, target in ipairs({ "build", "block:a", runner .. "\0", editor }) do
  check("rejects target " .. target, function()
    local ok, err = neorex.send({ block = target, text = "ls" })
    assert(ok == nil and err)
    no_cli()
  end)
end

check("surfaces a closed target without retrying", function()
  vim.env.NEOREX_REX_ERROR = "block no longer exists"
  equal({ nil, "block no longer exists" }, { neorex.send({ block = runner, text = "ls" }) })
  recorded_calls(inspect_process(runner))
end)

check("rejects a terminal response missing its exit state", function()
  vim.env.NEOREX_PROCESS = "{}"
  equal({ nil, "invalid Rex terminal process" }, { neorex.send({ block = runner, text = "pwd" }) })
  recorded_calls(inspect_process(runner))
end)

check("rejects a malformed terminal exit state", function()
  vim.env.NEOREX_PROCESS = '{"last_exit":false}'

  equal({ nil, "invalid Rex terminal process" }, { neorex.send({ block = runner, text = "pwd" }) })
  no_submission()
end)

check("refuses an exited terminal before pasting", function()
  vim.env.NEOREX_PROCESS = '{"last_exit":{"exit_code":0}}'

  equal({ nil, "the Rex terminal's program has exited" }, { neorex.send({ block = runner, text = "pwd" }) })
  recorded_calls(inspect_process(runner))
end)

check("stops before Enter when the paste fails", function()
  vim.env.NEOREX_PASTE_ERROR = "block closed during paste"
  equal(
    { nil, "Rex did not confirm the paste: block closed during paste\nCheck the runner before sending again." },
    { neorex.send({ block = runner, text = "pwd" }) }
  )
  recorded_calls(inspect_process(runner), paste)
end)

check("reports a runner lost after the paste without retrying", function()
  attach_runner()
  vim.env.NEOREX_ENTER_ERROR = "block closed"

  local ok, err = neorex.send({ block = runner, text = "pwd" })
  equal(nil, ok)
  equal("Rex accepted the paste but did not confirm Enter: block closed\nCheck the runner before sending again.", err)
  recorded_calls(inspect_process(runner), paste, enter(runner))
end)

check("reports a terminated CLI", function()
  vim.env.NEOREX_INTERRUPT = "1"
  equal({ nil, "rex terminated by signal 15" }, { neorex.send({ block = runner, text = "ls" }) })
end)

check("reports a missing CLI", function()
  vim.env.REX_BIN_DIR = vim.fn.tempname()
  local ok, err = neorex.navigate("left")
  assert(ok == nil and type(err) == "string")
  no_cli()
end)

check("times out an unresponsive Rex command without retrying", function()
  vim.env.NEOREX_HANG = "1"

  equal({ nil, "timed out waiting for rex" }, { neorex.navigate("left") })
  recorded_calls({ "focus", "-s", editor, "left" })
end)

local function scope(prefix)
  local scoped = {}

  function scoped.test(name, fn)
    check(prefix .. " > " .. name, fn)
  end

  function scoped.when(condition, fn)
    fn(scope(prefix .. " > when " .. condition))
  end

  function scoped.describe(name, fn)
    fn(scope(prefix .. " > " .. name))
  end

  return scoped
end

local suite = { check = check, equal = equal, scope = scope }
dofile("tests/layout.lua")(suite)
dofile("tests/rex.lua")(suite)
dofile("tests/runner.lua")(suite)

assert(#failures == 0, table.concat(failures, "\n"))
assert(count > 0, "no Neorex checks ran")
assert(vim.fn.writefile({ ("%d Neorex checks passed"):format(count) }, vim.env.NEOREX_REPORT) == 0)
