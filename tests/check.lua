local neorex
local editor = "block:01a10d99-0c06-7795-bf67-798ce4c36a30"
local runner = "block:01a10d99-0c06-7795-bf67-798ce4c36a33"
local other = "block:01a10d99-0c06-7795-bf67-798ce4c36a32"
local note_block = "block:01a10d99-0c06-7795-bf67-798ce4c36a34"
local minimized_block = "block:01a10d99-0c06-7795-bf67-798ce4c36a35"
local floating_block = "block:01a10d99-0c06-7795-bf67-798ce4c36a36"
local failures = {}
local count = 0

local message_ns = vim.api.nvim_create_namespace("neorex-test-messages")

local function set_picker(select)
  vim.ui.select = select
end

local function record_test(name, ok, err)
  count = count + 1
  if not ok then
    table.insert(failures, name .. "\n" .. err)
  end
end

local function unit_check(name, run)
  local ok, err = xpcall(run, debug.traceback)
  record_test(name, ok, err)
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
  vim.env.NEOREX_SPLIT = nil
  vim.env.NEOREX_MISSING_TERMINAL = nil
  vim.env.NEOREX_PROCESS = '{"last_exit":null}'
  vim.env.NEOREX_PASTE_ERROR = nil
  vim.env.NEOREX_ENTER_ERROR = nil

  -- Removing ext_messages makes headless Neovim sleep 1s after echoed errors.
  vim.ui_attach(message_ns, { ext_messages = true }, function() end)
  local ok, err = xpcall(run, debug.traceback)
  vim.ui_detach(message_ns)
  set_picker(select)
  record_test(name, ok, err)
end

local function make_scope(runner_fn, prefix)
  local scoped = {}

  function scoped.test(name, fn)
    runner_fn(prefix .. " > " .. name, fn)
  end

  function scoped.when(condition, fn)
    fn(make_scope(runner_fn, prefix .. " > when " .. condition))
  end

  function scoped.describe(name, fn)
    fn(make_scope(runner_fn, prefix .. " > " .. name))
  end

  return scoped
end

local function scope(prefix)
  return make_scope(check, prefix)
end

local function unit_scope(prefix)
  return make_scope(unit_check, prefix)
end

local function equal(expected, actual)
  assert(vim.deep_equal(expected, actual), ("expected %s, got %s"):format(vim.inspect(expected), vim.inspect(actual)))
end

local function no_cli()
  equal(0, vim.fn.filereadable(vim.env.NEOREX_CALLS))
end

local function try_cmd(command)
  return pcall(function()
    vim.cmd(command)
  end)
end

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

local function terminal(id)
  return { block_id = id, creator_name = "com.superlogical.terminal", label = "shell" }
end

local function single(block)
  return { kind = "tiled", blocks = { block }, layout = { block_id = block.block_id } }
end

local function floating(block, opts)
  opts = opts or {}
  local layer = single(block)
  layer.kind = "floating"
  layer.state = opts.state
  if opts.state == nil then
    layer.bounds = opts.bounds or { 0.6, 0.1, 0.4, 0.8 }
  else
    layer.bounds = opts.bounds
  end

  return layer
end

local function seed_window(window, extra)
  if extra then
    if extra.layers then
      vim.list_extend(window.layers, extra.layers)
    end
    window.zoomed_block_id = extra.zoomed_block_id
    window.tiled_zoomed_block_id = extra.tiled_zoomed_block_id
  end

  vim.env.NEOREX_VIEW = vim.json.encode(window)
end

local function runner_window_layers()
  local note = { block_id = note_block, creator_name = "note" }
  local split = {
    direction = "horizontal",
    before = { block_id = editor },
    after = { split = { direction = "vertical", before = { block_id = other }, after = { block_id = runner } } },
  }

  return {
    {
      kind = "tiled",
      layout = { split = split },
      blocks = { terminal(editor), terminal(other), terminal(runner) },
    },
    single(note),
    floating(terminal(minimized_block), { state = "minimized" }),
  }
end

local function only_runner_layer(id)
  id = id or runner
  local layout = { split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = id } } }

  return { kind = "tiled", layout = layout, blocks = { terminal(editor), terminal(id) } }
end

local function seed_runner_window(extra)
  seed_window({ layers = runner_window_layers() }, extra)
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

local function seed_only_runner(id, extra)
  seed_window({ layers = { only_runner_layer(id) } }, extra)
  set_picker(function()
    error("opened a one-item picker")
  end)
end

local function host_key(key, process, creator, ctx)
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
  local handled = bindings["ctrl+" .. key](ctx or { block_id = editor })

  return { handled, focus }
end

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

dofile("tests/mappings.lua")

local root = scope("neorex")

root.describe("commands", function(s)
  s.test("lists top-level branches for command completion", function()
    equal({ "focus", "runner" }, vim.fn.getcompletion("Neorex ", "cmdline"))
    no_cli()
  end)

  s.test("lists directions and history for focus completion", function()
    equal({ "back", "down", "left", "right", "up" }, vim.fn.getcompletion("Neorex focus ", "cmdline"))
    no_cli()
  end)

  s.test("completes all runner actions after Neorex runner", function()
    equal(
      { "attach", "clear", "close", "focus", "forget", "hide", "interrupt", "open", "resize", "run", "send" },
      vim.fn.getcompletion("Neorex runner ", "cmdline")
    )
    no_cli()
  end)

  s.test("narrows runner completion by action and position", function()
    equal({ "runner" }, vim.fn.getcompletion("Neorex r", "cmdline"))
    equal({ "open" }, vim.fn.getcompletion("Neorex runner o", "cmdline"))
    equal({ "below", "right" }, vim.fn.getcompletion("Neorex runner open ", "cmdline"))
    equal({ "once" }, vim.fn.getcompletion("Neorex runner run ", "cmdline"))
    equal({ "runner\tforget" }, vim.fn.getcompletion("Neorex runner\tfor", "cmdline"))
    no_cli()
  end)

  for _, case in ipairs({
    { name = "an unknown branch", cmdline = "Neorex bogus " },
    { name = "a zero-arg action", cmdline = "Neorex runner clear " },
    { name = "an extra argument", cmdline = "Neorex runner open below " },
  }) do
    s.test("returns no completions for " .. case.name, function()
      equal({}, vim.fn.getcompletion(case.cmdline, "cmdline"))
      no_cli()
    end)
  end

  s.test("registers :Neorex without a range", function()
    local command = vim.api.nvim_get_commands({}).Neorex

    assert(command ~= nil, "expected :Neorex command to be registered")
    equal(nil, command.range)
  end)

  s.when("arguments or ranges are invalid", function(w)
    for _, case in ipairs({
      { name = "a missing branch", cmd = "Neorex", expected = "Neorex: expected focus|runner" },
      { name = "an unknown branch", cmd = "Neorex bogus", expected = "Neorex: expected focus|runner" },
      {
        name = "an unknown focus action",
        cmd = "Neorex focus bogus",
        expected = "Neorex: expected back|down|left|right|up after focus",
      },
      {
        name = "an unknown runner action",
        cmd = "Neorex runner bogus",
        expected = "Neorex: expected attach|clear|close|focus|forget|hide|interrupt|open|resize|run|send after runner",
      },
      {
        name = "a missing open side",
        cmd = "Neorex runner open",
        expected = "Neorex: expected below|right as the only argument to runner open",
      },
      {
        name = "an invalid open side",
        cmd = "Neorex runner open left",
        expected = "Neorex: expected below|right as the only argument to runner open",
      },
      {
        name = "an extra argument on runner open",
        cmd = "Neorex runner open below extra",
        expected = "Neorex: expected below|right as the only argument to runner open",
      },
      {
        name = "an unexpected argument on focus left",
        cmd = "Neorex focus left extra",
        expected = "Neorex: focus left takes no arguments",
      },
    }) do
      w.test("rejects " .. case.name, function()
        local ok, err = try_cmd(case.cmd)

        assert(not ok and vim.endswith(tostring(err), case.expected), err)
        no_cli()
      end)
    end

    w.test("rejects an unknown run mode without replaying the saved command", function()
      attach_runner()
      vim.api.nvim_feedkeys(vim.keycode("<Leader>xr") .. "pwd\r", "mx", false)
      vim.fn.delete(vim.env.NEOREX_CALLS)

      local ok, err = try_cmd("Neorex runner run typo")

      assert(not ok and vim.endswith(tostring(err), "Neorex: expected once as the only argument to runner run"), err)
      no_cli()
    end)

    w.test("rejects an unexpected target before closing the runner", function()
      attach_runner()

      local ok, err = try_cmd("Neorex runner close sibling")

      assert(not ok and vim.endswith(tostring(err), "Neorex: runner close takes no arguments"), err)
      no_cli()
    end)

    w.test("rejects a typed Visual command range on runner send", function()
      attach_runner()
      vim.api.nvim_set_current_line("make test")
      vim.cmd.normal({ args = { "0wve" }, bang = true })

      vim.api.nvim_feedkeys(vim.keycode(":Neorex runner send<CR>"), "xt", false)

      assert(vim.startswith(vim.v.errmsg, "E481:"), vim.v.errmsg)
      no_cli()
    end)

    w.test("rejects a numeric send range that matches the previous Visual selection", function()
      attach_runner()
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "make test", "make lint" })
      vim.cmd.normal({ args = { "gg0wvj\27" }, bang = true })

      vim.api.nvim_feedkeys(vim.keycode(":1,2Neorex runner send<CR>"), "xt", false)

      assert(vim.startswith(vim.v.errmsg, "E481:"), vim.v.errmsg)
      no_cli()
    end)

    w.test("rejects a line range on runner clear", function()
      attach_runner()

      vim.api.nvim_feedkeys(vim.keycode(":1Neorex runner clear<CR>"), "xt", false)

      assert(vim.startswith(vim.v.errmsg, "E481:"), vim.v.errmsg)
      no_cli()
    end)
  end)
end)

root.describe("navigation", function(s)
  for _, case in ipairs({
    { direction = "left", split = "rightbelow vsplit" },
    { direction = "right", split = "leftabove vsplit" },
    { direction = "up", split = "rightbelow split" },
    { direction = "down", split = "leftabove split" },
  }) do
    s.test("moves " .. case.direction .. " inside Neovim without contacting Rex", function()
      local neighbor = vim.api.nvim_get_current_win()
      vim.cmd(case.split)

      assert(neorex.navigate(case.direction))

      equal(neighbor, vim.api.nvim_get_current_win())
      no_cli()
    end)
  end

  for _, case in ipairs({
    { key = "h", split = "rightbelow vsplit" },
    { key = "l", split = "leftabove vsplit" },
    { key = "j", split = "leftabove split" },
    { key = "k", split = "rightbelow split" },
  }) do
    s.test("moves to the neighbor using the documented Ctrl-" .. case.key .. " mapping", function()
      local neighbor = vim.api.nvim_get_current_win()
      vim.cmd(case.split)

      vim.api.nvim_feedkeys(vim.keycode("<C-" .. case.key .. ">"), "mx", false)

      equal(neighbor, vim.api.nvim_get_current_win())
      no_cli()
    end)
  end

  s.test("returns to the previous Neovim window without contacting Rex", function()
    local previous = vim.api.nvim_get_current_win()
    vim.cmd("rightbelow vsplit")

    vim.api.nvim_feedkeys(vim.keycode("<C-\\>"), "mx", false)

    equal(previous, vim.api.nvim_get_current_win())
    no_cli()
  end)

  s.test("reverses Rex focus history when no previous Neovim window exists", function()
    vim.cmd("Neorex focus back")

    recorded_calls({ "api", "call", "-s", editor, "focus_history.reverse" })
  end)

  s.test("delegates the edge to the editor's Rex session", function()
    assert(neorex.navigate("down"))

    recorded_calls({ "focus", "-s", editor, "down" })
  end)

  s.test("finds the Rex executable on PATH when REX_BIN_DIR is absent", function()
    vim.env.REX_BIN_DIR = nil

    assert(neorex.navigate("down"))

    recorded_calls({ "focus", "-s", editor, "down" })
  end)

  s.when("navigation fails or is invalid", function(w)
    w.test("rejects an invalid direction without contacting Rex", function()
      equal({ nil, "expected left, down, up, or right" }, { neorex.navigate("sideways") })
      no_cli()
    end)

    w.test("reports a failed Rex focus command", function()
      vim.env.NEOREX_REX_ERROR = "no pane in direction"

      equal({ nil, "no pane in direction" }, { neorex.navigate("left") })
      recorded_calls({ "focus", "-s", editor, "left" })
    end)

    w.test("reports a failed Rex focus back command", function()
      vim.env.NEOREX_REX_ERROR = "history empty"

      local ok, err = try_cmd("Neorex focus back")

      assert(not ok and vim.endswith(tostring(err), "Neorex: history empty"), err)
      recorded_calls({ "api", "call", "-s", editor, "focus_history.reverse" })
    end)

    w.test("reports an unavailable editor move", function()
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

    w.test("reports an unavailable editor move on focus back", function()
      local ok, err
      vim.api.nvim_create_autocmd("CmdwinEnter", {
        once = true,
        callback = function()
          ok, err = try_cmd("Neorex focus back")
        end,
      })

      vim.api.nvim_feedkeys("q:\3", "nx", false)

      assert(not ok and tostring(err):find("E11", 1, true), err)
      no_cli()
    end)
  end)

  s.when("outside Rex", function(w)
    w.test("stays local on focus back when no previous Neovim window exists", function()
      vim.env.REX_BLOCK = nil

      vim.cmd("Neorex focus back")

      equal("", vim.v.errmsg)
      no_cli()
    end)
    for _, missing in ipairs({ { "REX_BLOCK" }, { "REX_SERVER" }, { "REX_BLOCK", "REX_SERVER" } }) do
      local label = table.concat(missing, " and ")

      w.test("stays local on navigate without " .. label, function()
        for _, key in ipairs(missing) do
          vim.env[key] = nil
        end
        local right = vim.api.nvim_get_current_win()
        vim.cmd("leftabove vsplit")

        assert(neorex.navigate("right"))

        equal(right, vim.api.nvim_get_current_win())
        equal({ false }, { neorex.navigate("right") })
        no_cli()
      end)

      w.test("rejects attach without " .. label, function()
        for _, key in ipairs(missing) do
          vim.env[key] = nil
        end

        equal({ nil, "Neovim is outside Rex" }, { neorex.attach() })
        no_cli()
      end)

      w.test("rejects send without " .. label, function()
        for _, key in ipairs(missing) do
          vim.env[key] = nil
        end

        equal({ nil, "Neovim is outside Rex" }, { neorex.send({ block = runner, text = "ls" }) })
        no_cli()
      end)
    end

    w.test("reports outside Rex from the documented attach mapping", function()
      vim.env.REX_BLOCK = nil

      vim.api.nvim_feedkeys(vim.keycode("<Leader>xa"), "mx", false)

      equal("Neorex: Neovim is outside Rex", vim.v.errmsg)
      no_cli()
    end)
  end)
end)

unit_scope("neorex").describe("host keybinding", function(s)
  for _, case in ipairs({
    { key = "h", direction = "left" },
    { key = "j", direction = "down" },
    { key = "k", direction = "up" },
    { key = "l", direction = "right" },
  }) do
    s.test("moves Rex focus " .. case.direction .. " from a shell", function()
      equal({ true, case.direction }, host_key(case.key, { foreground = { name = "sh" } }))
    end)
  end

  for _, case in ipairs({
    { name = "neovim", foreground = { name = "nvim" } },
    { name = "lunarvim", foreground = { name = "lvim" } },
    { name = "wrapped", foreground = { name = ".nvim-wrapped" } },
    { name = "symlink", foreground = { name = "build-42", path = "/opt/build-42", invoked_path = "/bin/nvim" } },
    { name = "executable", foreground = { name = "edit", path = "/opt/nvim", argv0 = "work" } },
    { name = "argv0", foreground = { name = "", argv0 = [[C:\Tools\NVIMDIFF.EXE]] } },
    { name = "unidentified", foreground = {} },
  }) do
    s.test("forwards the original Rex chord for " .. case.name, function()
      equal({ false }, host_key("h", { foreground = case.foreground }))
    end)
  end

  for _, case in ipairs({
    { name = "a similar name", foreground = { name = "nvim-lsp" } },
    { name = "another editor", foreground = { name = "vim" } },
    {
      name = "a known executable with a misleading argv0",
      foreground = { name = "sh", path = "/bin/sh", argv0 = "nvim" },
    },
    { name = "a known name with a misleading argv0", foreground = { name = "sh", argv0 = "nvim" } },
    { name = "a script launched by the editor", foreground = { name = "sh", script = "/opt/nvim" } },
  }) do
    s.test("moves Rex focus for " .. case.name, function()
      equal({ true, "left" }, host_key("h", { foreground = case.foreground, ancestors = { { name = "nvim" } } }))
    end)
  end

  s.test("forwards a chord in a terminal without a foreground process", function()
    equal({ false }, host_key("h", {}))
  end)

  s.test("moves Rex focus when the terminal was kept open after exit", function()
    equal({ true, "left" }, host_key("h", { last_exit = { exit_code = 0 } }))
  end)

  s.test("forwards a chord when a terminal process lookup fails", function()
    equal({ false }, host_key("h", nil, "com.superlogical.terminal"))
  end)

  s.test("forwards a chord when Rex cannot identify the block", function()
    equal({ false }, host_key("h", nil, nil))
  end)

  s.test("forwards a chord when Rex provides no block ID", function()
    equal({ false }, host_key("h", nil, nil, {}))
  end)

  s.test("moves Rex focus from a filesystem block", function()
    equal({ true, "left" }, host_key("h", nil, "com.superlogical.fs"))
  end)
end)

root.describe("runner integration", function(s)
  s.describe("attach", function(a)
    a.test("selects the only neighboring terminal without a picker on explicit attach", function()
      seed_only_runner()

      vim.cmd("Neorex runner attach")

      recorded_calls(inspect_window, inspect_process(runner))
      assert(neorex.send({ text = "pwd" }))
      pasted(runner, "pwd")
    end)

    a.test("skips a terminal removed during discovery on attach", function()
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

    local function capture_picker_labels()
      local labels
      set_picker(function(items, opts)
        labels = vim.tbl_map(opts.format_item, items)
      end)

      assert(neorex.attach())

      return labels
    end

    a.test("uses Rex's horizontal presentation for an unknown split direction", function()
      seed_window({
        layers = {
          {
            kind = "tiled",
            layout = { split = { direction = "unknown", before = { block_id = editor }, after = { block_id = other } } },
            blocks = { terminal(editor), terminal(other) },
          },
          floating(terminal(runner)),
        },
      })

      local labels = capture_picker_labels()

      equal({ "right · shell", "float 1 (right) · shell" }, labels)
    end)

    a.test("locates targets above an empty tiled layer", function()
      seed_window({
        layers = {
          { kind = "tiled", blocks = vim.NIL, layout = vim.NIL },
          floating(terminal(runner)),
          floating(terminal(editor), { bounds = { 0, 0, 0.2, 0.2 } }),
          floating(terminal(other), { bounds = { 0, 0.3, 0.3, 0.5 } }),
        },
      })

      local labels = capture_picker_labels()

      equal({ "float 1 (right) · shell", "float 3 (left) · shell" }, labels)
    end)

    a.test("locates same-name floating terminals in the window", function()
      seed_window({
        layers = {
          single(terminal(editor)),
          floating(terminal(runner)),
          floating(terminal(other), { bounds = { 0, 0.1, 0.4, 0.8 } }),
        },
      })

      local labels = capture_picker_labels()

      equal({ "float 1 (right) · shell", "float 2 (left) · shell" }, labels)
    end)

    a.test("includes working directories for duplicate terminal labels", function()
      seed_runner_window()
      vim.env.NEOREX_PROCESS = '{"last_exit":null,"foreground":{"cwd":"/work/project"}}'

      local labels = capture_picker_labels()

      equal({ "right / top · shell · /work/project", "right / bottom · shell · /work/project" }, labels)
    end)

    a.test("labels a terminal occupying the whole tiled layout when the editor floats", function()
      seed_window({
        layers = {
          single(terminal(runner)),
          floating(terminal(editor), { bounds = { 0, 0, 0.2, 0.2 } }),
          floating(terminal(other)),
        },
      })

      local labels = capture_picker_labels()

      equal({ "tiled · shell", "float 2 (right) · shell" }, labels)
    end)

    a.test("hides tiled runners under a tiled zoom while leaving floating runners eligible", function()
      seed_only_runner(other, {
        layers = { floating(terminal(runner)) },
        zoomed_block_id = editor,
        tiled_zoomed_block_id = editor,
      })
      local attached

      assert(neorex.attach(function(id)
        attached = id
      end))

      equal(runner, attached)
    end)

    a.test("offers the zoomed terminal without the other tiled panes", function()
      seed_runner_window({
        zoomed_block_id = runner,
        tiled_zoomed_block_id = runner,
      })
      set_picker(function()
        error("opened a picker for the zoomed terminal")
      end)

      assert(neorex.attach())

      assert(neorex.send({ text = "pwd" }))
      pasted(runner, "pwd")
    end)

    a.test("attaches by position and preserves the selection on cancellation", function()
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

    a.test("allows only the newest open picker to change the runner", function()
      local first = picker()
      local second = picker()

      first("bottom")
      equal({ nil, "attach a Rex terminal first" }, { neorex.send({ text = "ls" }) })
      second("top")

      assert(neorex.send({ text = "ls" }))
      pasted(other, "ls")
    end)

    a.test("ignores an older callback after the new runner is selected", function()
      local first = picker()

      picker()("top")
      first("bottom")

      assert(neorex.send({ text = "ls" }))
      pasted(other, "ls")
    end)

    a.when("the window has no eligible terminals", function(w)
      w.test("reports a window containing only the editor", function()
        seed_window({ layers = { single(terminal(editor)) } })

        equal({ nil, "no other Rex terminals in this window" }, { neorex.attach() })
        local ok, err = try_cmd("Neorex runner attach")

        assert(not ok and tostring(err):find(":Neorex runner open below", 1, true), err)
      end)

      w.test("discards the fallback active window when the editor is detached", function()
        seed_window({ layers = { single(terminal(other)) } })

        equal({ nil, "no other Rex terminals in this window" }, { neorex.attach() })
      end)

      w.test("accepts empty Rex layers", function()
        vim.env.NEOREX_VIEW = '{"layers":null}'

        equal({ nil, "no other Rex terminals in this window" }, { neorex.attach() })
      end)

      w.test("reports a failed Rex window lookup", function()
        vim.env.NEOREX_REX_ERROR = "window not found"

        equal({ nil, "window not found" }, { neorex.attach() })
      end)
    end)

    a.when("the Rex window payload is malformed", function(w)
      for _, case in ipairs({
        { reason = "broken JSON", response = "bad json" },
        { reason = "a missing layers field", response = "{}" },
        { reason = "a malformed layer", response = '{"layers":[false]}' },
        {
          reason = "an invalid terminal ID",
          response = vim.json.encode({ layers = { single(terminal(editor)), single(terminal("bad-id")) } }),
        },
      }) do
        w.test("rejects a Rex window with " .. case.reason, function()
          vim.env.NEOREX_VIEW = case.response

          equal({ nil, "invalid Rex window" }, { neorex.attach() })
        end)
      end
    end)

    a.when("a picked terminal becomes unavailable", function(w)
      for _, failure in ipairs({
        {
          name = "closed",
          variable = "NEOREX_MISSING_TERMINAL",
          value = other,
          warning = "block no longer exists",
        },
        {
          name = "exited",
          variable = "NEOREX_PROCESS",
          value = '{"last_exit":{"exit_code":0}}',
          warning = "the Rex terminal's program has exited",
        },
      }) do
        w.test("keeps the current runner when the chosen terminal has " .. failure.name, function()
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

      w.test("refuses to attach a terminal that left the window", function()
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

      w.test("refuses to attach a terminal hidden behind a floating zoom", function()
        local attached
        local choose = picker(function(id)
          attached = id
        end)
        seed_runner_window({
          layers = { floating(terminal(floating_block)) },
          zoomed_block_id = floating_block,
        })
        vim.cmd.messages("clear")

        choose("bottom")

        equal(nil, attached)
        equal({ nil, "attach a Rex terminal first" }, { neorex.send({ text = "pwd" }) })
        equal(
          "the chosen terminal is no longer visible in this Rex window",
          vim.api.nvim_exec2("messages", { output = true }).output
        )
      end)
    end)
  end)

  s.describe("send", function(sn)
    sn.test("pastes literal text and submits to the same terminal", function()
      local text = [[printf '%s\n' "$HOME"; echo 'λ']]

      assert(neorex.send({ block = runner, text = text }))

      recorded_calls(inspect_process(runner), paste, enter(runner))
      pasted(runner, text)
    end)

    sn.test("submits the current line to the only eligible terminal without a picker", function()
      seed_only_runner()
      vim.api.nvim_set_current_line("pwd")

      vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

      pasted(runner, "pwd")
    end)

    sn.test("honors explicit targets without replacing the attachment", function()
      attach_runner()

      assert(neorex.send({ block = other, text = "pwd" }))

      recorded_calls(inspect_process(other), paste, enter(other))
      pasted(other, "pwd")
      vim.fn.delete(vim.env.NEOREX_CALLS)
      assert(neorex.send({ text = "ls" }))
      recorded_calls(inspect_process(runner), paste, enter(runner))
      pasted(runner, "ls")
    end)

    sn.test("sends the current line with the documented Normal-mode runner mapping", function()
      attach_runner()
      vim.api.nvim_set_current_line("pwd")

      vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

      recorded_calls(inspect_process(runner), paste, enter(runner))
      pasted(runner, "pwd")
    end)

    sn.test("sends the original visual selection after a delayed runner choice", function()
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

    sn.test("submits Visual text with the documented selection mapping", function()
      attach_runner()
      vim.api.nvim_set_current_line("make test")
      vim.cmd.normal({ args = { "0wve" }, bang = true })

      vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

      recorded_calls(inspect_process(runner), paste, enter(runner))
      pasted(runner, "test")
      vim.cmd.normal({ args = { "\27" }, bang = true })
    end)

    sn.when("sending cannot proceed", function(w)
      w.test("requires attachment for implicit sends", function()
        equal({ nil, "attach a Rex terminal first" }, { neorex.send({ text = "ls" }) })
        no_cli()
      end)

      w.test("leaves the remaining terminal alone when sending after closing the runner", function()
        attach_runner()
        vim.cmd("Neorex runner close")
        seed_only_runner(other)
        vim.env.NEOREX_MISSING_TERMINAL = runner
        vim.api.nvim_set_current_line("pwd")

        vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

        no_submission()
        assert(vim.v.errmsg:find("Choose another runner", 1, true))
      end)

      w.test("suggests opening a runner when all other terminals have exited", function()
        seed_runner_window()
        vim.env.NEOREX_PROCESS = '{"last_exit":{"exit_code":0}}'

        vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

        assert(vim.v.errmsg:find(":Neorex runner open below", 1, true))
        no_submission()
      end)

      w.test("rejects invalid UTF-8 before asking for a runner", function()
        seed_runner_window()
        vim.api.nvim_set_current_line(string.char(255))

        vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

        equal("Neorex: expected UTF-8 text", vim.v.errmsg)
        no_cli()
      end)

      w.test("rejects a Normal-mode line containing a NUL byte before asking for a runner", function()
        seed_runner_window()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a\0b" })

        vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

        equal("Neorex: line contains a NUL byte", vim.v.errmsg)
        no_cli()
      end)

      w.test("rejects a Visual selection containing a NUL byte before asking for a runner", function()
        seed_runner_window()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "first line", "a\0b" })
        vim.cmd.normal({ args = { "ggVj" }, bang = true })

        vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)

        equal("Neorex: selection contains a NUL byte", vim.v.errmsg)
        no_cli()
      end)

      w.test("reports a paste failure after a delayed runner choice", function()
        seed_runner_window()
        local choose
        set_picker(function(items, _, on_choice)
          choose = function()
            on_choice(items[1], 1)
          end
        end)
        vim.api.nvim_set_current_line("pwd")
        vim.api.nvim_feedkeys(vim.keycode("<Leader>xl"), "mx", false)
        vim.env.NEOREX_PASTE_ERROR = "paste timed out"

        assert(choose, "runner picker did not open")()

        equal(
          "Neorex: Rex did not confirm the paste: paste timed out\nCheck the runner before sending again.",
          vim.v.errmsg
        )
      end)

      w.test("reports a stale attachment without redirecting or retrying", function()
        attach_runner()
        vim.env.NEOREX_REX_ERROR = "block no longer exists"

        equal(
          { nil, "block no longer exists\nChoose another runner with :Neorex runner attach or open." },
          { neorex.send({ text = "ls" }) }
        )
        recorded_calls(inspect_process(runner))
      end)
    end)
  end)

  s.describe("run", function(r)
    r.test("sends to the only eligible terminal without a picker on run", function()
      seed_only_runner()

      vim.api.nvim_feedkeys(vim.keycode("<Leader>xr") .. "pwd\r", "mx", false)

      pasted(runner, "pwd")
    end)

    r.test("sends to the terminal chosen after the run mapping returns", function()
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

    r.test("uses the chosen runner for a one-off and leaves the repeat command unset", function()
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

    r.test("remembers a command with the documented run mapping until forgotten", function()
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

    r.when("run is canceled or empty", function(w)
      w.test("leaves the command unsent when canceling the picker opened by run", function()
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

      w.test("leaves the runner untouched and unsaved when submitting an empty run prompt", function()
        attach_runner()
        local run = vim.keycode("<Leader>xr")

        vim.api.nvim_feedkeys(run .. "\r", "mx", false)

        equal("", vim.v.errmsg)
        no_cli()
        vim.api.nvim_feedkeys(run .. "pwd\r", "mx", false)
        pasted(runner, "pwd")
      end)

      w.test("leaves the saved command unsent when submitting an empty one-off", function()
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
    end)
  end)

  s.describe("open", function(o)
    for _, side in ipairs({ "below", "right" }) do
      o.test("opens and attaches a runner " .. side, function()
        vim.env.NEOREX_SPLIT = vim.json.encode({ block_ids = { runner } })

        vim.cmd("Neorex runner open " .. side)

        recorded_calls({
          "split",
          "-b",
          editor,
          "--label=nvim-runner",
          "--focus=false",
          "--split=" .. side,
          "--ratio=50",
          "--cwd=" .. vim.fn.getcwd(),
          "--json",
        })
        assert(neorex.send({ text = "pwd" }))
        pasted(runner, "pwd")
      end)
    end

    o.when("opening fails", function(w)
      w.test("explains how to recover from an unconfirmed runner open", function()
        vim.env.NEOREX_REX_ERROR = "timed out waiting for rex"

        local ok, err = try_cmd("Neorex runner open below")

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

      w.test("reports a malformed inventory when it cannot confirm the runner is gone", function()
        attach_runner()
        vim.env.NEOREX_MISSING_TERMINAL = runner
        vim.env.NEOREX_BLOCKS = "bad json"

        vim.api.nvim_feedkeys(vim.keycode("<Leader>x-"), "mx", false)

        equal("Neorex: invalid Rex block list", vim.v.errmsg)
        recorded_calls(inspect_process(runner), { "api", "call", "-s", editor, "session.list_blocks" })
      end)
    end)
  end)

  s.describe("clear", function(c)
    c.when("no live runner is available", function(w)
      w.test("explains how to pick a runner when clearing without one", function()
        vim.api.nvim_feedkeys(vim.keycode("<Leader>xc"), "mx", false)

        equal("Neorex: choose a runner with :Neorex runner attach or open", vim.v.errmsg)
        no_cli()
      end)

      w.test("reports a closed runner on clear without redirecting or retrying", function()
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
    end)
  end)

  s.describe("focus", function(f)
    f.test("focuses the attached runner", function()
      attach_runner()

      vim.cmd("Neorex runner focus")

      recorded_calls({ "focus", "-s", editor, runner })
    end)
  end)

  s.describe("hide", function(h)
    h.test("detaches the attached runner without closing it", function()
      attach_runner()

      vim.cmd("Neorex runner hide")

      recorded_calls({ "api", "call", "-s", editor, "session.detach_block", vim.json.encode({ block_id = runner }) })
    end)
  end)

  s.describe("interrupt", function(i)
    i.test("sends Ctrl-C to the attached runner", function()
      attach_runner()

      vim.cmd("Neorex runner interrupt")

      recorded_calls({ "send-key", "-s", editor, "-b", runner, "ctrl+c" })
    end)
  end)

  s.describe("resize", function(rz)
    rz.test("resizes the attached runner split from the command prompt", function()
      attach_runner()
      seed_window({
        windows = {
          {
            layers = {
              {
                layout = {
                  split = {
                    direction = "horizontal",
                    ratio = 0.5,
                    before = { block_id = editor },
                    after = { block_id = runner },
                  },
                },
              },
            },
          },
        },
      })

      vim.api.nvim_feedkeys(vim.keycode("<Leader>xs") .. vim.keycode("<C-u>") .. "35\r", "mx", false)

      equal("", vim.v.errmsg)
      recorded_calls({ "api", "call", "-s", editor, "session.view" }, { "api", "call", "-s", editor, "session.view" }, {
        "api",
        "call",
        "-s",
        editor,
        "session.resize_pane",
        vim.json.encode({
          direction = "horizontal",
          before_block_id = editor,
          after_block_id = runner,
          ratio = 0.65,
        }),
      })
    end)

    rz.when("Rex omits the split ratio", function(w)
      w.test("rejects the resize", function()
        attach_runner()
        seed_window({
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

        local ok, err = try_cmd("Neorex runner resize")

        assert(not ok and vim.endswith(tostring(err), "Neorex: invalid Rex session layout"), err)
        recorded_calls({ "api", "call", "-s", editor, "session.view" })
      end)
    end)
  end)
end)

root.describe("visual selection", function(s)
  local function selection(name, keys, expected, selection_option, buffer, virtualedit, operator_text)
    s.test(name, function()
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

  local function virtual_selection(name, keys, buffer, selection_option, expected)
    s.test(name, function()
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

  s.test("preserves an empty unnamed register and the active Visual mode", function()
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

  selection("reads a reversed multibyte region", "gg$vh", "αβ")
  selection("reads complete lines", "ggVj", "some αβ\na much longer line")
  selection("includes a selected line break", "gg0v$", "some αβ\n")
  selection("reads a rectangle", "gg0\22jl", "so\na ")
  selection("reads a reversed block entirely in virtual space", "G$5l\22$", " ", "inclusive", { "" }, "all")
  selection("extends a block through the longest line", "gg0\22jj$", table.concat(lines, "\n"))
  selection("includes a line break at an exclusive boundary", "gg0vj0", "some αβ\n", "exclusive")
  selection("respects an exclusive endpoint", "gg0v2l", "so", "exclusive")
  selection("reads a single selected empty line", "gg0v", "\n", "exclusive", { "", "next" })
  selection("reads a multi-line selection starting on an empty line", "gg0vj$", "\nnext", "inclusive", { "", "next" })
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

  s.test("keeps the viewport for a selection longer than the window", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.tbl_map(tostring, vim.fn.range(1, 500)))
    vim.cmd.normal({ args = { "gg0v200Gzt" }, bang = true })
    vim.cmd.redraw()
    local before = place()

    assert(neorex.send_selection(runner))

    vim.cmd.redraw()
    equal(before, place())
    vim.cmd.normal({ args = { "\27" }, bang = true })
  end)

  s.test("leaves the previous edit repeatable after sending a selection", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc", "xyz" })
    vim.cmd.normal({ args = { "gg0r!" }, bang = true })
    vim.cmd.normal({ args = { "j0v$" }, bang = true })

    assert(neorex.send_selection(runner))

    vim.cmd.normal({ args = { "\27gg0l." }, bang = true })
    equal({ "!!c", "xyz" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  s.test("sends a single virtual cell when a block ends back at the line end", function()
    vim.o.virtualedit = "all"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc" })
    vim.cmd.normal({ args = { "gg05l\22$" }, bang = true })

    assert(neorex.send_selection(runner))

    pasted(runner, " ")
    vim.cmd.normal({ args = { "y" }, bang = true })
    equal({ " " }, vim.fn.getreg('"', 1, true))
  end)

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

  s.test("requires an active Visual selection", function()
    equal({ nil, "select text in Visual mode first" }, { neorex.send_selection(runner) })
    no_cli()
  end)

  s.test("rejects binary selections", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a\0b" })
    vim.cmd.normal({ args = { "ggV" }, bang = true })

    equal({ nil, "selection contains a NUL byte" }, { neorex.send_selection(runner) })
    no_cli()
    vim.cmd.normal({ args = { "\27" }, bang = true })
  end)
end)

root.describe("cli boundary", function(s)
  for _, case in ipairs({
    { name = "an invalid lead byte", text = "\255" },
    { name = "an overlong UTF-8 sequence", text = "\192\175" },
    { name = "a UTF-16 surrogate", text = "\237\160\128" },
    { name = "a truncated multibyte sequence", text = "\240\159\152" },
    { name = "a code point above Unicode maximum", text = "\244\144\128\128" },
  }) do
    s.test("rejects " .. case.name .. " before contacting Rex", function()
      equal({ nil, "expected UTF-8 text" }, { neorex.send({ block = runner, text = case.text }) })
      no_cli()
    end)
  end

  for _, case in ipairs({
    { name = "a bare label", target = "build" },
    { name = "a short block ID", target = "block:a" },
    { name = "a block ID with a NUL byte", target = runner .. "\0" },
    { name = "the editor block itself", target = editor },
  }) do
    s.test("rejects " .. case.name .. " as a target", function()
      local ok, err = neorex.send({ block = case.target, text = "ls" })

      assert(ok == nil and err)
      no_cli()
    end)
  end

  s.test("surfaces a closed target without retrying", function()
    vim.env.NEOREX_REX_ERROR = "block no longer exists"

    equal({ nil, "block no longer exists" }, { neorex.send({ block = runner, text = "ls" }) })
    recorded_calls(inspect_process(runner))
  end)

  s.test("rejects a terminal response missing its exit state", function()
    vim.env.NEOREX_PROCESS = "{}"

    equal({ nil, "invalid Rex terminal process" }, { neorex.send({ block = runner, text = "pwd" }) })
    recorded_calls(inspect_process(runner))
  end)

  s.test("rejects a malformed terminal exit state", function()
    vim.env.NEOREX_PROCESS = '{"last_exit":false}'

    equal({ nil, "invalid Rex terminal process" }, { neorex.send({ block = runner, text = "pwd" }) })
    no_submission()
  end)

  s.test("refuses an exited terminal before pasting", function()
    vim.env.NEOREX_PROCESS = '{"last_exit":{"exit_code":0}}'

    equal({ nil, "the Rex terminal's program has exited" }, { neorex.send({ block = runner, text = "pwd" }) })
    recorded_calls(inspect_process(runner))
  end)

  s.test("stops before Enter when the paste fails", function()
    vim.env.NEOREX_PASTE_ERROR = "block closed during paste"

    equal(
      { nil, "Rex did not confirm the paste: block closed during paste\nCheck the runner before sending again." },
      { neorex.send({ block = runner, text = "pwd" }) }
    )
    recorded_calls(inspect_process(runner), paste)
  end)

  s.test("reports a runner lost after the paste without retrying", function()
    attach_runner()
    vim.env.NEOREX_ENTER_ERROR = "block closed"

    local ok, err = neorex.send({ block = runner, text = "pwd" })

    equal(nil, ok)
    equal("Rex accepted the paste but did not confirm Enter: block closed\nCheck the runner before sending again.", err)
    recorded_calls(inspect_process(runner), paste, enter(runner))
  end)

  s.test("reports a terminated CLI", function()
    vim.env.NEOREX_INTERRUPT = "1"

    equal({ nil, "rex terminated by signal 15" }, { neorex.send({ block = runner, text = "ls" }) })
  end)

  s.test("reports a missing CLI", function()
    vim.env.REX_BIN_DIR = vim.fn.tempname()

    local ok, err = neorex.navigate("left")

    assert(ok == nil and type(err) == "string")
    no_cli()
  end)
end)

local suite = { check = check, equal = equal, scope = scope, unit_scope = unit_scope }
dofile("tests/layout.lua")(suite)
dofile("tests/rex.lua")(suite)
dofile("tests/runner.lua")(suite)

assert(#failures == 0, table.concat(failures, "\n"))
assert(count > 0, "no Neorex checks ran")
assert(vim.fn.writefile({ ("%d Neorex checks passed"):format(count) }, vim.env.NEOREX_REPORT) == 0)
