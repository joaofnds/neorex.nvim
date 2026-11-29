return function(suite)
  local layout = require("neorex.layout")

  local editor = "block:01a10d99-0c06-7795-bf67-798ce4c36a30"
  local runner_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a33"
  local other_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a32"
  local third_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a34"
  local created_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a39"

  ---@param id string
  ---@return string
  local function uppercase_uuid(id)
    return "block:" .. id:sub(7):upper()
  end

  ---@param tbl table<string, any>
  ---@param id string
  ---@return string?
  local function find_block_key(tbl, id)
    if tbl[id] ~= nil then
      return id
    end

    for key in pairs(tbl) do
      if layout.same_block_id(key, id) then
        return key
      end
    end

    return nil
  end

  ---@param tbl table<string, any>
  ---@param id string
  local function delete_block_key(tbl, id)
    local key = find_block_key(tbl, id)
    if key ~= nil then
      tbl[key] = nil
    end
  end

  ---@param block_ids string[]
  ---@return table<string, true>
  local function block_set(block_ids)
    local set = {}
    for _, id in ipairs(block_ids) do
      set[id] = true
    end

    return set
  end

  ---@class NeorexFakeRex : NeorexRunnerRex
  ---@field is_inside boolean
  ---@field editor string
  ---@field window NeorexWindowTerminals
  ---@field processes table<string, { ok?: NeorexTerminalProcess, err?: NeorexRexError }>
  ---@field blocks table<string, true>
  ---@field blocks_queue table<string, true>[]
  ---@field borders table<string, { split: NeorexSplitBorder, is_before: boolean }>
  ---@field next_split_id string
  ---@field errors table<string, NeorexRexError>
  ---@field hooks table<string, fun(args: any)>
  ---@field calls { method: string, args: any }[]
  ---@field pasted { editor: string, block: string, text: string }[]
  ---@field keys { editor: string, block: string, key: string }[]
  ---@field moves { editor: string, block: string, side: NeorexSplitSide, percent: integer }[]
  ---@field splits { editor: string, side: NeorexSplitSide, percent: integer, cwd: string }[]
  ---@field resizes { editor: string, split: NeorexSplitBorder }[]
  ---@field cleared { editor: string, block: string }[]
  ---@field focused { editor: string, block: string }[]
  ---@field detached { editor: string, block: string }[]
  ---@field closed { editor: string, block: string }[]
  ---@field reset fun()
  ---@field clear_calls fun()
  ---@field call_count fun(method: string): integer
  ---@field set_outside fun()
  ---@field seed_window fun(window: NeorexWindowTerminals)
  ---@field seed_running fun(block: string, cwd?: string)
  ---@field seed_exited fun(block: string, exit_code?: integer)
  ---@field seed_process_error fun(block: string, err: NeorexRexError)
  ---@field seed_blocks fun(block_ids: string[])
  ---@field enqueue_blocks fun(block_ids: string[])
  ---@field seed_border fun(block: string, split: NeorexSplitBorder, is_before: boolean)
  ---@field seed_next_split fun(block_id: string)
  ---@field fail fun(method: string, err: NeorexRexError)
  ---@field clear_failure fun(method: string)
  ---@field on_next_call fun(method: string, fn: fun(args: any))

  ---@return NeorexFakeRex
  local function new_fake_rex()
    ---@type NeorexFakeRex
    local fake

    local function record(method, args)
      table.insert(fake.calls, { method = method, args = vim.deepcopy(args) })
    end

    local function run_hook(method, args)
      local hook = fake.hooks[method]
      if hook then
        fake.hooks[method] = nil
        hook(args)
      end
    end

    local function remove_from_window(block)
      local remaining = {}
      for _, terminal in ipairs(fake.window.terminals) do
        if not layout.same_block_id(terminal.id, block) then
          table.insert(remaining, terminal)
        end
      end

      fake.window.terminals = remaining
    end

    fake = {
      is_inside = true,
      editor = editor,
      window = { contains_editor = true, terminals = {} },
      processes = {},
      blocks = { [editor] = true },
      blocks_queue = {},
      borders = {},
      next_split_id = created_id,
      errors = {},
      hooks = {},
      calls = {},
      pasted = {},
      keys = {},
      moves = {},
      splits = {},
      resizes = {},
      cleared = {},
      focused = {},
      detached = {},
      closed = {},

      reset = function()
        fake.is_inside = true
        fake.editor = editor
        fake.window = { contains_editor = true, terminals = {} }
        fake.processes = {}
        fake.blocks = { [editor] = true }
        fake.blocks_queue = {}
        fake.borders = {}
        fake.next_split_id = created_id
        fake.errors = {}
        fake.hooks = {}
        fake.calls = {}
        fake.pasted = {}
        fake.keys = {}
        fake.moves = {}
        fake.splits = {}
        fake.resizes = {}
        fake.cleared = {}
        fake.focused = {}
        fake.detached = {}
        fake.closed = {}
      end,

      clear_calls = function()
        fake.calls = {}
      end,

      call_count = function(method)
        local total = 0
        for _, call in ipairs(fake.calls) do
          if call.method == method then
            total = total + 1
          end
        end

        return total
      end,

      set_outside = function()
        fake.is_inside = false
      end,

      seed_window = function(window)
        fake.window = vim.deepcopy(window)
      end,

      seed_running = function(block, cwd)
        fake.processes[block] = { ok = { state = "running", cwd = cwd } }
        fake.blocks[block] = true
      end,

      seed_exited = function(block, exit_code)
        fake.processes[block] = { ok = { state = "exited", exit_code = exit_code or 0 } }
        fake.blocks[block] = true
      end,

      seed_process_error = function(block, err)
        fake.processes[block] = { err = vim.deepcopy(err) }
      end,

      seed_blocks = function(block_ids)
        fake.blocks = block_set(block_ids)
      end,

      enqueue_blocks = function(block_ids)
        table.insert(fake.blocks_queue, block_set(block_ids))
      end,

      seed_border = function(block, split, is_before)
        fake.borders[block] = { split = vim.deepcopy(split), is_before = is_before }
      end,

      seed_next_split = function(block_id)
        fake.next_split_id = block_id
      end,

      fail = function(method, err)
        fake.errors[method] = vim.deepcopy(err)
      end,

      clear_failure = function(method)
        fake.errors[method] = nil
      end,

      on_next_call = function(method, fn)
        fake.hooks[method] = fn
      end,

      editor_block = function()
        if not fake.is_inside then
          return nil
        end

        return fake.editor
      end,

      window_terminals = function(_, source)
        record("window_terminals", source)
        run_hook("window_terminals", source)
        if fake.errors.window_terminals then
          return nil, vim.deepcopy(fake.errors.window_terminals)
        end

        return vim.deepcopy(fake.window)
      end,

      terminal_process = function(_, opts)
        record("terminal_process", opts)
        run_hook("terminal_process", opts)
        if fake.errors.terminal_process then
          return nil, vim.deepcopy(fake.errors.terminal_process)
        end

        local key = find_block_key(fake.processes, opts.block)
        local entry = key and fake.processes[key] or nil
        if not entry then
          return nil, { kind = "not_found", message = "block no longer exists", exit_code = 3 }
        end

        if entry.err then
          return nil, vim.deepcopy(entry.err)
        end

        return vim.deepcopy(entry.ok)
      end,

      list_blocks = function(_, source)
        record("list_blocks", source)
        run_hook("list_blocks", source)
        if fake.errors.list_blocks then
          return nil, vim.deepcopy(fake.errors.list_blocks)
        end

        if #fake.blocks_queue > 0 then
          fake.blocks = table.remove(fake.blocks_queue, 1)
        end

        return vim.deepcopy(fake.blocks)
      end,

      paste = function(_, opts)
        record("paste", opts)
        run_hook("paste", opts)
        if fake.errors.paste then
          return nil, vim.deepcopy(fake.errors.paste)
        end

        table.insert(fake.pasted, vim.deepcopy(opts))
        return true
      end,

      send_key = function(_, opts)
        record("send_key", opts)
        run_hook("send_key", opts)
        if fake.errors.send_key then
          return nil, vim.deepcopy(fake.errors.send_key)
        end

        table.insert(fake.keys, vim.deepcopy(opts))
        return true
      end,

      split = function(_, opts)
        record("split", opts)
        run_hook("split", opts)
        if fake.errors.split then
          return nil, vim.deepcopy(fake.errors.split)
        end

        table.insert(fake.splits, vim.deepcopy(opts))
        local id = fake.next_split_id
        fake.seed_running(id)
        return id
      end,

      move_block = function(_, opts)
        record("move_block", opts)
        run_hook("move_block", opts)
        if fake.errors.move_block then
          return nil, vim.deepcopy(fake.errors.move_block)
        end

        table.insert(fake.moves, vim.deepcopy(opts))
        return true
      end,

      clear_terminal = function(_, opts)
        record("clear_terminal", opts)
        run_hook("clear_terminal", opts)
        if fake.errors.clear_terminal then
          return nil, vim.deepcopy(fake.errors.clear_terminal)
        end

        table.insert(fake.cleared, vim.deepcopy(opts))
        return true
      end,

      detach_block = function(_, opts)
        record("detach_block", opts)
        run_hook("detach_block", opts)
        if fake.errors.detach_block then
          return nil, vim.deepcopy(fake.errors.detach_block)
        end

        remove_from_window(opts.block)
        delete_block_key(fake.borders, opts.block)
        table.insert(fake.detached, vim.deepcopy(opts))
        return true
      end,

      close_block = function(_, opts)
        record("close_block", opts)
        run_hook("close_block", opts)
        if fake.errors.close_block then
          return nil, vim.deepcopy(fake.errors.close_block)
        end

        delete_block_key(fake.blocks, opts.block)
        delete_block_key(fake.processes, opts.block)
        delete_block_key(fake.borders, opts.block)
        remove_from_window(opts.block)
        table.insert(fake.closed, vim.deepcopy(opts))
        return true
      end,

      session_border = function(_, opts)
        record("session_border", opts)
        run_hook("session_border", opts)
        if fake.errors.session_border then
          return nil, nil, vim.deepcopy(fake.errors.session_border)
        end

        local key = find_block_key(fake.borders, opts.block)
        local entry = key and fake.borders[key] or nil
        if not entry then
          return nil, nil, { kind = "not_found", message = "block is not in a visible split" }
        end

        return vim.deepcopy(entry.split), entry.is_before, nil
      end,

      resize_pane = function(_, opts)
        record("resize_pane", opts)
        run_hook("resize_pane", opts)
        if fake.errors.resize_pane then
          return nil, vim.deepcopy(fake.errors.resize_pane)
        end

        for key, entry in pairs(fake.borders) do
          if layout.same_block_id(key, opts.split.before_block_id) then
            entry.split = vim.deepcopy(opts.split)
            entry.is_before = true
          elseif layout.same_block_id(key, opts.split.after_block_id) then
            entry.split = vim.deepcopy(opts.split)
            entry.is_before = false
          end
        end

        table.insert(fake.resizes, vim.deepcopy(opts))
        return true
      end,

      focus_block = function(_, opts)
        record("focus_block", opts)
        run_hook("focus_block", opts)
        if fake.errors.focus_block then
          return nil, vim.deepcopy(fake.errors.focus_block)
        end

        table.insert(fake.focused, vim.deepcopy(opts))
        return true
      end,
    }

    return fake
  end

  ---@class NeorexFakeUI : NeorexRunnerUI
  ---@field pickers { items: any[], labels: string[], prompt: string, choose: fun(index?: integer) }[]
  ---@field confirms { msg: string, choices: string, default: integer }[]
  ---@field inputs { prompt: string, default: string }[]
  ---@field notifications { msg: string, level?: integer }[]
  ---@field confirm_answer integer
  ---@field confirm_hook? fun()
  ---@field input_answer string
  ---@field input_hook? fun()
  ---@field reset fun()
  ---@field set_confirm fun(answer: integer, on_confirm?: fun())
  ---@field set_input fun(answer: string, on_input?: fun())

  ---@return NeorexFakeUI
  local function new_fake_ui()
    ---@type NeorexFakeUI
    local ui

    ui = {
      pickers = {},
      confirms = {},
      inputs = {},
      notifications = {},
      confirm_answer = 2,
      confirm_hook = nil,
      input_answer = "",
      input_hook = nil,

      reset = function()
        ui.pickers = {}
        ui.confirms = {}
        ui.inputs = {}
        ui.notifications = {}
        ui.confirm_answer = 2
        ui.confirm_hook = nil
        ui.input_answer = ""
        ui.input_hook = nil
      end,

      set_confirm = function(answer, on_confirm)
        ui.confirm_answer = answer
        ui.confirm_hook = on_confirm
      end,

      set_input = function(answer, on_input)
        ui.input_answer = answer
        ui.input_hook = on_input
      end,

      select = function(items, opts, on_choice)
        local labels = vim.tbl_map(opts.format_item, items)
        table.insert(ui.pickers, {
          items = items,
          labels = labels,
          prompt = opts.prompt,
          choose = function(index)
            if index == nil then
              on_choice(nil, nil)
              return
            end

            on_choice(items[index], index)
          end,
        })
      end,

      confirm = function(msg, choices, default)
        table.insert(ui.confirms, { msg = msg, choices = choices, default = default })
        local hook = ui.confirm_hook
        if hook then
          ui.confirm_hook = nil
          hook()
        end

        return ui.confirm_answer
      end,

      input = function(prompt, default)
        table.insert(ui.inputs, { prompt = prompt, default = default })
        local hook = ui.input_hook
        if hook then
          ui.input_hook = nil
          hook()
        end

        return ui.input_answer
      end,

      notify = function(msg, level)
        table.insert(ui.notifications, { msg = msg, level = level })
      end,
    }

    return ui
  end

  local function make_controller(cwd)
    local runner_mod = require("neorex.runner")
    local fake_rex = new_fake_rex()
    local fake_ui = new_fake_ui()
    local controller = runner_mod.new({
      rex = fake_rex,
      ui = fake_ui,
      cwd = function()
        return cwd or "/work/project"
      end,
    })

    return controller, fake_rex, fake_ui
  end

  local function seed_single_terminal(fake_rex, id)
    local target = id or runner_id
    fake_rex.seed_window({
      contains_editor = true,
      terminals = {
        { id = target, title = "shell", label = "right · shell" },
      },
    })
    fake_rex.seed_running(target)
  end

  local function seed_two_terminals(fake_rex, first_cwd, second_cwd)
    fake_rex.seed_window({
      contains_editor = true,
      terminals = {
        { id = other_id, title = "shell", label = "right / top · shell" },
        { id = runner_id, title = "shell", label = "right / bottom · shell" },
      },
    })
    fake_rex.seed_running(other_id, first_cwd)
    fake_rex.seed_running(runner_id, second_cwd)
  end

  local function seed_split_border(fake_rex, ratio, is_before)
    local before_block = is_before and runner_id or editor
    local after_block = is_before and editor or runner_id
    fake_rex.seed_border(runner_id, {
      direction = "horizontal",
      before_block_id = before_block,
      after_block_id = after_block,
      ratio = ratio,
    }, is_before)
  end

  local root = suite.unit_scope("neorex.runner")

  root.describe("target", function(s)
    s.test("returns the attached runner block ID", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())

      local block, err = controller:target()

      suite.equal(runner_id, block)
      suite.equal(nil, err)
    end)

    s.when("no runner is attached", function(w)
      w.test("returns guidance to attach or open a runner", function()
        local controller = make_controller()

        local block, err = controller:target()

        suite.equal(nil, block)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
      end)
    end)

    s.when("outside Rex", function(w)
      w.test("reports outside Rex even after a runner was attached", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.set_outside()

        local block, err = controller:target()

        suite.equal(nil, block)
        suite.equal("Neovim is outside Rex", err)
      end)
    end)
  end)

  root.describe("attach", function(s)
    s.test("auto-attaches the only running terminal in a single pass without redundant RPCs", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex)
      local attached

      local ok, err = controller:attach({
        on_attach = function(block)
          attached = block
        end,
      })

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(runner_id, attached)
      suite.equal(runner_id, controller:target())
      suite.equal(0, #fake_ui.pickers)
      suite.equal(1, fake_rex.call_count("window_terminals"))
      suite.equal(1, fake_rex.call_count("terminal_process"))
      suite.equal(0, fake_rex.call_count("list_blocks"))
    end)

    s.test("filters out exited terminals and auto-attaches the only running one", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_two_terminals(fake_rex)
      fake_rex.seed_exited(other_id, 0)

      local ok, err = controller:attach()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(runner_id, controller:target())
      suite.equal(0, #fake_ui.pickers)
    end)

    s.test("disambiguates duplicate terminal titles with working directories in the picker", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_two_terminals(fake_rex, "/work/api", "/work/web")

      local ok, err = controller:attach()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(1, #fake_ui.pickers)
      suite.equal({
        "right / top · shell · /work/api",
        "right / bottom · shell · /work/web",
      }, fake_ui.pickers[1].labels)
    end)

    s.test("re-verifies process state and visibility in the picker callback before committing", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_two_terminals(fake_rex)
      local attached
      assert(controller:attach({
        on_attach = function(block)
          attached = block
        end,
      }))
      fake_rex.clear_calls()

      fake_ui.pickers[1].choose(2)

      suite.equal(runner_id, attached)
      suite.equal(runner_id, controller:target())
      suite.equal(1, fake_rex.call_count("terminal_process"))
      suite.equal(1, fake_rex.call_count("window_terminals"))
      suite.equal({}, fake_ui.notifications)
    end)

    s.when("picking from multiple terminals", function(w)
      w.test("preserves the previous runner when the picker is canceled", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.clear_calls()

        fake_ui.pickers[1].choose(nil)

        suite.equal(nil, attached)
        suite.equal(runner_id, controller:target())
        suite.equal(0, fake_rex.call_count("terminal_process"))
        suite.equal({}, fake_ui.notifications)
      end)

      w.test("ignores an older picker superseded by a newer one", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_two_terminals(fake_rex)
        local first_attached
        assert(controller:attach({
          on_attach = function(block)
            first_attached = block
          end,
        }))
        assert(controller:attach())
        fake_rex.clear_calls()

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, first_attached)
        suite.equal(0, fake_rex.call_count("terminal_process"))
        local target, target_err = controller:target()
        suite.equal(nil, target)
        suite.equal("choose a runner with :Neorex runner attach or open", target_err)
      end)

      w.test("commits the newer picker after an older picker was ignored", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_two_terminals(fake_rex)
        local second_attached
        assert(controller:attach())
        assert(controller:attach({
          on_attach = function(block)
            second_attached = block
          end,
        }))
        fake_ui.pickers[1].choose(1)

        fake_ui.pickers[2].choose(2)

        suite.equal(runner_id, second_attached)
        suite.equal(runner_id, controller:target())
      end)

      w.test("ignores a picker selection when the runner changes during confirmation", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.on_next_call("terminal_process", function()
          assert(controller:open("below"))
        end)

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, attached)
        suite.equal(created_id, controller:target())
        suite.equal({}, fake_ui.notifications)
      end)

      w.test("suppresses stale warnings when the runner changes during a failed confirmation", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_two_terminals(fake_rex)
        assert(controller:attach())
        fake_rex.seed_exited(other_id, 0)
        fake_rex.on_next_call("terminal_process", function()
          assert(controller:open("below"))
        end)

        fake_ui.pickers[1].choose(1)

        suite.equal(created_id, controller:target())
        suite.equal({}, fake_ui.notifications)
      end)
    end)

    s.when("the picked terminal becomes ineligible before selection", function(w)
      w.test("keeps the previous runner when the picked terminal exited", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.seed_exited(other_id, 0)

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, attached)
        suite.equal(runner_id, controller:target())
        suite.equal({
          { msg = "the Rex terminal's program has exited", level = vim.log.levels.WARN },
        }, fake_ui.notifications)
      end)

      w.test("keeps the previous runner when the picked terminal closed", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.seed_process_error(other_id, { kind = "not_found", message = "block no longer exists", exit_code = 3 })

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, attached)
        suite.equal(runner_id, controller:target())
        suite.equal({
          { msg = "block no longer exists", level = vim.log.levels.WARN },
        }, fake_ui.notifications)
      end)

      w.test("keeps the previous runner when the picked terminal is hidden behind zoom", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.seed_window({
          contains_editor = true,
          terminals = {
            { id = runner_id, title = "shell", label = "right / bottom · shell" },
          },
        })

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, attached)
        suite.equal(runner_id, controller:target())
        suite.equal({
          { msg = "the chosen terminal is no longer visible in this Rex window", level = vim.log.levels.WARN },
        }, fake_ui.notifications)
      end)

      w.test("keeps the previous runner when the editor left the window", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.seed_window({
          contains_editor = false,
          terminals = {
            { id = other_id, title = "shell", label = "right / top · shell" },
            { id = runner_id, title = "shell", label = "right / bottom · shell" },
          },
        })

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, attached)
        suite.equal(runner_id, controller:target())
        suite.equal({
          { msg = "the chosen terminal is no longer visible in this Rex window", level = vim.log.levels.WARN },
        }, fake_ui.notifications)
      end)

      w.test("keeps the previous runner when re-checking the window fails", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        local attached
        assert(controller:attach({
          on_attach = function(block)
            attached = block
          end,
        }))
        fake_rex.fail("window_terminals", { kind = "unavailable", message = "server stopped", exit_code = 4 })

        fake_ui.pickers[1].choose(1)

        suite.equal(nil, attached)
        suite.equal(runner_id, controller:target())
        suite.equal({
          { msg = "server stopped", level = vim.log.levels.WARN },
        }, fake_ui.notifications)
      end)
    end)

    s.when("candidates disappear during discovery", function(w)
      w.test("reuses one session block list across multiple already-absent candidates", function()
        local controller, fake_rex = make_controller()
        fake_rex.seed_window({
          contains_editor = true,
          terminals = {
            { id = other_id, title = "shell", label = "right / top · shell" },
            { id = third_id, title = "shell", label = "right / middle · shell" },
            { id = runner_id, title = "shell", label = "right / bottom · shell" },
          },
        })
        fake_rex.seed_process_error(other_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        fake_rex.seed_process_error(third_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        fake_rex.seed_running(runner_id)
        fake_rex.seed_blocks({ editor, runner_id })

        local ok, err = controller:attach()

        suite.equal(true, ok)
        suite.equal(nil, err)
        suite.equal(runner_id, controller:target())
        suite.equal(1, fake_rex.call_count("list_blocks"))
      end)

      w.test("refreshes the session block list when a second candidate closes after the first", function()
        local controller, fake_rex = make_controller()
        fake_rex.seed_window({
          contains_editor = true,
          terminals = {
            { id = other_id, title = "shell", label = "right / top · shell" },
            { id = third_id, title = "shell", label = "right / middle · shell" },
            { id = runner_id, title = "shell", label = "right / bottom · shell" },
          },
        })
        fake_rex.seed_process_error(other_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        fake_rex.seed_process_error(third_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        fake_rex.seed_running(runner_id)
        fake_rex.enqueue_blocks({ editor, third_id, runner_id })
        fake_rex.enqueue_blocks({ editor, runner_id })

        local ok, err = controller:attach()

        suite.equal(true, ok)
        suite.equal(nil, err)
        suite.equal(runner_id, controller:target())
        suite.equal(2, fake_rex.call_count("list_blocks"))
      end)

      w.test("surfaces a malformed block list error", function()
        local controller, fake_rex = make_controller()
        seed_two_terminals(fake_rex)
        fake_rex.seed_process_error(other_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        fake_rex.fail("list_blocks", { kind = "invalid_response", message = "invalid Rex block list" })

        local ok, err = controller:attach()

        suite.equal(nil, ok)
        suite.equal("invalid Rex block list", err)
        suite.equal(1, fake_rex.call_count("list_blocks"))
      end)

      w.test("surfaces the process error when the block is still listed in the session", function()
        local controller, fake_rex = make_controller()
        seed_two_terminals(fake_rex)
        fake_rex.seed_process_error(
          other_id,
          { kind = "not_found", message = "terminal method missing", exit_code = 3 }
        )
        fake_rex.seed_blocks({ editor, uppercase_uuid(other_id), runner_id })

        local ok, err = controller:attach()

        suite.equal(nil, ok)
        suite.equal("terminal method missing", err)
        suite.equal(1, fake_rex.call_count("list_blocks"))
      end)
    end)

    s.when("no running terminals are eligible", function(w)
      w.test("reports no other terminals without open guidance when suggest_open is false", function()
        local controller, fake_rex = make_controller()
        fake_rex.seed_window({ contains_editor = true, terminals = {} })

        local ok, err = controller:attach({ suggest_open = false })

        suite.equal(nil, ok)
        suite.equal("no other Rex terminals in this window", err)
      end)

      w.test("appends open guidance when suggest_open is true", function()
        local controller, fake_rex = make_controller()
        fake_rex.seed_window({ contains_editor = true, terminals = {} })

        local ok, err = controller:attach({ suggest_open = true })

        suite.equal(nil, ok)
        suite.equal("no other Rex terminals in this window\nOpen one with :Neorex runner open below.", err)
      end)

      w.test("discards candidates when the editor is not in the inspected window", function()
        local controller, fake_rex = make_controller()
        fake_rex.seed_window({
          contains_editor = false,
          terminals = {
            { id = runner_id, title = "shell", label = "right · shell" },
          },
        })
        fake_rex.seed_running(runner_id)

        local ok, err = controller:attach()

        suite.equal(nil, ok)
        suite.equal("no other Rex terminals in this window", err)
        suite.equal(0, fake_rex.call_count("terminal_process"))
      end)

      w.test("reports no other terminals when every terminal has exited", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        fake_rex.seed_exited(runner_id, 0)

        local ok, err = controller:attach({ suggest_open = true })

        suite.equal(nil, ok)
        suite.equal("no other Rex terminals in this window\nOpen one with :Neorex runner open below.", err)
      end)
    end)

    s.when("arguments or environment are invalid", function(w)
      w.test("rejects a non-function attachment callback without contacting Rex", function()
        local controller, fake_rex = make_controller()
        ---@type any
        local invalid_opts = { on_attach = "not-a-function" }

        local ok, err = controller:attach(invalid_opts)

        suite.equal(nil, ok)
        suite.equal("expected an attachment callback", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex without contacting Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:attach()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("propagates a window inspection error", function()
        local controller, fake_rex = make_controller()
        fake_rex.fail("window_terminals", { kind = "unavailable", message = "server stopped", exit_code = 4 })

        local ok, err = controller:attach()

        suite.equal(nil, ok)
        suite.equal("server stopped", err)
      end)
    end)

    s.when("terminal_process fails with a non-not_found error during discovery", function(w)
      local cases = {
        { kind = "not_started", message = "ENOENT: rex" },
        { kind = "unconfirmed", message = "timed out waiting for rex" },
        { kind = "unavailable", message = "server stopped", exit_code = 4 },
        { kind = "rejected", message = "invalid arguments", exit_code = 2 },
        { kind = "invalid_response", message = "invalid Rex terminal process" },
      }

      for _, case in ipairs(cases) do
        w.test("fails fast on " .. case.kind .. " without calling list_blocks", function()
          local controller, fake_rex = make_controller()
          seed_two_terminals(fake_rex)
          fake_rex.seed_process_error(other_id, case)

          local ok, err = controller:attach()

          suite.equal(nil, ok)
          suite.equal(case.message, err)
          suite.equal(0, fake_rex.call_count("list_blocks"))
        end)
      end
    end)
  end)

  root.describe("open", function(s)
    s.test("opens a new split when no runner is attached", function()
      local controller, fake_rex = make_controller("/work/app")

      local ok, err = controller:open("below")

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(created_id, controller:target())
      suite.equal({
        { editor = editor, side = "below", percent = 50, cwd = "/work/app" },
      }, fake_rex.splits)
    end)

    s.test("moves an already-selected running runner without opening a new split", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())

      local ok, err = controller:open("below")

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(0, fake_rex.call_count("split"))
      suite.equal({
        { editor = editor, block = runner_id, side = "below", percent = 50 },
      }, fake_rex.moves)
    end)

    s.test("replaces an exited runner with a new split", function()
      local controller, fake_rex = make_controller("/work/app")
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      fake_rex.seed_exited(runner_id, 0)

      local ok, err = controller:open("right")

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(created_id, controller:target())
      suite.equal(0, fake_rex.call_count("list_blocks"))
      suite.equal({
        { editor = editor, side = "right", percent = 50, cwd = "/work/app" },
      }, fake_rex.splits)
    end)

    s.test("replaces an absent runner with a new split", function()
      local controller, fake_rex = make_controller("/work/app")
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      fake_rex.seed_process_error(runner_id, { kind = "not_found", message = "block missing", exit_code = 3 })
      fake_rex.seed_blocks({ editor })

      local ok, err = controller:open("below")

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal(created_id, controller:target())
      suite.equal(1, fake_rex.call_count("list_blocks"))
      suite.equal(1, fake_rex.call_count("split"))
    end)

    s.when("selection changes while inspecting the selected runner", function(w)
      w.test("moves the inspected runner rather than the concurrently attached one", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.on_next_call("terminal_process", function()
          seed_single_terminal(fake_rex, other_id)
          assert(controller:attach())
        end)

        local ok, err = controller:open("below")

        suite.equal(true, ok)
        suite.equal(nil, err)
        suite.equal({
          { editor = editor, block = runner_id, side = "below", percent = 50 },
        }, fake_rex.moves)
      end)
    end)

    s.when("outside Rex", function(w)
      w.test("reports outside Rex without contacting Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:open("below")

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("moving or confirming the selected runner fails", function(w)
      w.test("propagates a move failure without opening a new split", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("move_block", { kind = "unavailable", message = "layout busy", exit_code = 4 })

        local ok, err = controller:open("below")

        suite.equal(nil, ok)
        suite.equal("layout busy", err)
        suite.equal(0, fake_rex.call_count("split"))
      end)

      w.test("surfaces the process error when the selected block is still listed in the session", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_process_error(
          runner_id,
          { kind = "not_found", message = "terminal method missing", exit_code = 3 }
        )
        fake_rex.seed_blocks({ editor, uppercase_uuid(runner_id) })

        local ok, err = controller:open("below")

        suite.equal(nil, ok)
        suite.equal("terminal method missing", err)
        suite.equal(1, fake_rex.call_count("list_blocks"))
        suite.equal(0, fake_rex.call_count("split"))
      end)

      w.test("surfaces a block list error without opening a new split", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_process_error(runner_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        fake_rex.fail("list_blocks", { kind = "invalid_response", message = "invalid Rex block list" })

        local ok, err = controller:open("below")

        suite.equal(nil, ok)
        suite.equal("invalid Rex block list", err)
        suite.equal(0, fake_rex.call_count("split"))
      end)
    end)

    s.when("inspecting the selected runner fails with a non-not_found error", function(w)
      local cases = {
        { kind = "not_started", message = "ENOENT: rex" },
        { kind = "unconfirmed", message = "timed out waiting for rex" },
        { kind = "unavailable", message = "server stopped", exit_code = 4 },
        { kind = "rejected", message = "bad call", exit_code = 2 },
        { kind = "invalid_response", message = "invalid Rex terminal process" },
      }

      for _, case in ipairs(cases) do
        w.test("fails fast on " .. case.kind .. " without calling list_blocks or split", function()
          local controller, fake_rex = make_controller()
          seed_single_terminal(fake_rex, runner_id)
          assert(controller:attach())
          fake_rex.seed_process_error(runner_id, case)

          local ok, err = controller:open("below")

          suite.equal(nil, ok)
          suite.equal(case.message, err)
          suite.equal(0, fake_rex.call_count("list_blocks"))
          suite.equal(0, fake_rex.call_count("split"))
        end)
      end
    end)

    s.when("split fails before mutating Rex state", function(w)
      local cases = {
        { kind = "not_started", message = "ENOENT: rex" },
        { kind = "not_found", message = "editor block not found", exit_code = 3 },
        { kind = "unavailable", message = "server stopped", exit_code = 4 },
        { kind = "rejected", message = "invalid split ratio", exit_code = 2 },
      }

      for _, case in ipairs(cases) do
        w.test("returns the raw error on " .. case.kind, function()
          local controller, fake_rex = make_controller()
          fake_rex.fail("split", case)

          local ok, err = controller:open("below")

          suite.equal(nil, ok)
          suite.equal(case.message, err)
        end)

        w.test("retries without a confirm prompt after " .. case.kind, function()
          local controller, fake_rex, fake_ui = make_controller()
          fake_rex.fail("split", case)
          controller:open("below")
          fake_rex.clear_failure("split")

          local ok, err = controller:open("below")

          suite.equal(true, ok)
          suite.equal(nil, err)
          suite.equal(0, #fake_ui.confirms)
          suite.equal(created_id, controller:target())
        end)
      end
    end)

    s.when("split fails with an unconfirmed or invalid response", function(w)
      local cases = {
        { kind = "unconfirmed", message = "timed out waiting for rex" },
        { kind = "invalid_response", message = "invalid split result" },
      }

      for _, case in ipairs(cases) do
        w.test("returns recovery guidance on " .. case.kind, function()
          local controller, fake_rex = make_controller()
          fake_rex.fail("split", case)

          local ok, err = controller:open("below")

          suite.equal(nil, ok)
          suite.equal(
            "Rex did not confirm opening the runner: "
              .. case.message
              .. "\nCheck Rex before opening again. If the terminal appeared, use :Neorex runner attach.",
            err
          )
        end)

        w.test("cancels a retry without splitting when the confirm prompt is declined after " .. case.kind, function()
          local controller, fake_rex, fake_ui = make_controller()
          fake_rex.fail("split", case)
          controller:open("below")
          fake_rex.clear_failure("split")
          fake_rex.clear_calls()
          fake_ui.set_confirm(2)

          local ok, err = controller:open("below")

          suite.equal(true, ok)
          suite.equal(nil, err)
          suite.equal(1, #fake_ui.confirms)
          suite.equal(0, fake_rex.call_count("split"))
        end)

        w.test("opens a new split when the confirm prompt is accepted after " .. case.kind, function()
          local controller, fake_rex, fake_ui = make_controller()
          fake_rex.fail("split", case)
          controller:open("below")
          fake_rex.clear_failure("split")
          fake_ui.set_confirm(1)

          local ok, err = controller:open("below")

          suite.equal(true, ok)
          suite.equal(nil, err)
          suite.equal(1, #fake_ui.confirms)
          suite.equal(created_id, controller:target())
        end)

        w.test("skips opening when selection changes during the confirm prompt after " .. case.kind, function()
          local controller, fake_rex, fake_ui = make_controller()
          fake_rex.fail("split", case)
          controller:open("below")
          fake_rex.clear_failure("split")
          fake_rex.clear_calls()
          fake_ui.set_confirm(1, function()
            seed_single_terminal(fake_rex, runner_id)
            assert(controller:attach())
          end)

          local ok, err = controller:open("below")

          suite.equal(true, ok)
          suite.equal(nil, err)
          suite.equal(0, fake_rex.call_count("split"))
          suite.equal(runner_id, controller:target())
        end)

        w.test("clears the unconfirmed prompt after recovering by attaching on " .. case.kind, function()
          local controller, fake_rex, fake_ui = make_controller()
          fake_rex.fail("split", case)
          controller:open("below")
          fake_rex.clear_failure("split")
          seed_single_terminal(fake_rex, runner_id)
          assert(controller:attach())
          fake_rex.seed_exited(runner_id)

          local ok, err = controller:open("below")

          suite.equal(true, ok)
          suite.equal(nil, err)
          suite.equal(0, #fake_ui.confirms)
          suite.equal(created_id, controller:target())
        end)
      end
    end)
  end)

  root.describe("prepare_send", function(s)
    s.test("pastes text and submits Enter to the attached runner", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      local submit = assert(controller:prepare_send({ text = "make test" }))

      local ok, err = submit()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = runner_id, text = "make test" } }, fake_rex.pasted)
      suite.equal({ { editor = editor, block = runner_id, key = "enter" } }, fake_rex.keys)
    end)

    s.test("pastes text and submits Enter to an explicit target block", function()
      local controller, fake_rex = make_controller()
      fake_rex.seed_running(other_id)
      local submit = assert(controller:prepare_send({ text = "echo hi" }))

      local ok, err = submit(other_id)

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = other_id, text = "echo hi" } }, fake_rex.pasted)
      suite.equal({ { editor = editor, block = other_id, key = "enter" } }, fake_rex.keys)
    end)

    s.when("arguments or environment are invalid", function(w)
      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local submit, err = controller:prepare_send({ text = "pwd" })

        suite.equal(nil, submit)
        suite.equal("Neovim is outside Rex", err)
      end)

      ---@type { name: string, input: any }[]
      local invalid_inputs = {
        { name = "nil input", input = nil },
        { name = "a string input", input = "pwd" },
        { name = "a missing text field", input = {} },
        { name = "a numeric text field", input = { text = 123 } },
      }

      for _, case in ipairs(invalid_inputs) do
        w.test("rejects " .. case.name, function()
          local controller = make_controller()

          local submit, err = controller:prepare_send(case.input)

          suite.equal(nil, submit)
          suite.equal("expected a table with text", err)
        end)
      end

      local invalid_utf8 = {
        { name = "an invalid byte sequence", text = "\255" },
        { name = "a surrogate code point", text = "\237\160\128" },
      }

      for _, case in ipairs(invalid_utf8) do
        w.test("rejects " .. case.name, function()
          local controller = make_controller()

          local submit, err = controller:prepare_send({ text = case.text })

          suite.equal(nil, submit)
          suite.equal("expected UTF-8 text", err)
        end)
      end

      w.test("requires an attached runner when no explicit block is given", function()
        local controller, fake_rex = make_controller()
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit()

        suite.equal(nil, ok)
        suite.equal("attach a Rex terminal first", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("rejects an invalid explicit block ID", function()
        local controller, fake_rex = make_controller()
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit("not-a-block")

        suite.equal(nil, ok)
        suite.equal("expected a full Rex block ID", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("rejects the editor block ID", function()
        local controller, fake_rex = make_controller()
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit(editor)

        suite.equal(nil, ok)
        suite.equal("choose a terminal other than the editor", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("rejects a mixed-case editor block ID", function()
        local controller, fake_rex = make_controller()
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit(uppercase_uuid(editor))

        suite.equal(nil, ok)
        suite.equal("choose a terminal other than the editor", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("paste fails before reaching Rex", function(w)
      local cases = {
        { kind = "not_started", message = "ENOENT: rex" },
        { kind = "not_found", message = "block missing", exit_code = 3 },
        { kind = "unavailable", message = "server stopped", exit_code = 4 },
        { kind = "rejected", message = "invalid event", exit_code = 2 },
      }

      for _, case in ipairs(cases) do
        w.test("returns the raw error message on " .. case.kind .. " without sending Enter", function()
          local controller, fake_rex = make_controller()
          seed_single_terminal(fake_rex, runner_id)
          assert(controller:attach())
          fake_rex.fail("paste", case)
          local submit = assert(controller:prepare_send({ text = "pwd" }))

          local ok, err = submit()

          suite.equal(nil, ok)
          suite.equal(case.message, err)
          suite.equal(0, fake_rex.call_count("send_key"))
        end)
      end
    end)

    s.when("paste returns unconfirmed", function(w)
      w.test("wraps the error with paste recovery guidance and skips Enter", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("paste", { kind = "unconfirmed", message = "request timed out", exit_code = 1 })
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit()

        suite.equal(nil, ok)
        suite.equal("Rex did not confirm the paste: request timed out\nCheck the runner before sending again.", err)
        suite.equal(0, fake_rex.call_count("send_key"))
      end)
    end)

    s.when("Enter fails after paste succeeded", function(w)
      local cases = {
        { kind = "unconfirmed", message = "timed out waiting for rex" },
        { kind = "not_found", message = "block closed", exit_code = 3 },
        { kind = "unavailable", message = "server stopped", exit_code = 4 },
      }

      for _, case in ipairs(cases) do
        w.test("reports the accepted paste on " .. case.kind, function()
          local controller, fake_rex = make_controller()
          seed_single_terminal(fake_rex, runner_id)
          assert(controller:attach())
          fake_rex.fail("send_key", case)
          local submit = assert(controller:prepare_send({ text = "pwd" }))

          local ok, err = submit()

          suite.equal(nil, ok)
          suite.equal(
            "Rex accepted the paste but did not confirm Enter: "
              .. case.message
              .. "\nCheck the runner before sending again.",
            err
          )
        end)
      end
    end)

    s.when("the target terminal is exited", function(w)
      w.test("includes the runner hint when sending to the attached runner", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_exited(runner_id, 1)
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit()

        suite.equal(nil, ok)
        suite.equal(
          "the Rex terminal's program has exited\nChoose another runner with :Neorex runner attach or open.",
          err
        )
      end)

      w.test("includes the runner hint when sending to a mixed-case ID matching the attached runner", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_exited(runner_id, 1)
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit(uppercase_uuid(runner_id))

        suite.equal(nil, ok)
        suite.equal(
          "the Rex terminal's program has exited\nChoose another runner with :Neorex runner attach or open.",
          err
        )
      end)

      w.test("omits the runner hint when sending to a different explicit block", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_exited(other_id, 1)
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit(other_id)

        suite.equal(nil, ok)
        suite.equal("the Rex terminal's program has exited", err)
      end)
    end)

    s.when("inspecting the target terminal fails", function(w)
      w.test("includes the runner hint when sending to the attached runner", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_process_error(runner_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit()

        suite.equal(nil, ok)
        suite.equal("block missing\nChoose another runner with :Neorex runner attach or open.", err)
      end)

      w.test("includes the runner hint when sending to a mixed-case ID matching the attached runner", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_process_error(runner_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit(uppercase_uuid(runner_id))

        suite.equal(nil, ok)
        suite.equal("block missing\nChoose another runner with :Neorex runner attach or open.", err)
      end)

      w.test("omits the runner hint when sending to a different explicit block", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.seed_process_error(other_id, { kind = "not_found", message = "block missing", exit_code = 3 })
        local submit = assert(controller:prepare_send({ text = "pwd" }))

        local ok, err = submit(other_id)

        suite.equal(nil, ok)
        suite.equal("block missing", err)
      end)
    end)
  end)

  root.describe("resize", function(s)
    s.test("resizes a trailing runner split from the prompted percentage", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      seed_split_border(fake_rex, 0.6, false)
      fake_ui.set_input("30")

      local ok, err = controller:resize()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { prompt = "Runner size (1-99%): ", default = "40" } }, fake_ui.inputs)
      suite.equal({
        {
          editor = editor,
          split = {
            direction = "horizontal",
            before_block_id = editor,
            after_block_id = runner_id,
            ratio = 0.7,
          },
        },
      }, fake_rex.resizes)
      suite.equal(0.7, fake_rex.borders[runner_id].split.ratio)
    end)

    s.test("remembers the resized percentage for subsequent opens", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      seed_split_border(fake_rex, 0.6, false)
      fake_ui.set_input("30")
      assert(controller:resize())

      local ok, err = controller:open("right")

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({
        { editor = editor, block = runner_id, side = "right", percent = 30 },
      }, fake_rex.moves)
    end)

    s.test("resizes a leading runner split using its direct ratio", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      seed_split_border(fake_rex, 0.35, true)
      fake_ui.set_input("25")

      local ok, err = controller:resize()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { prompt = "Runner size (1-99%): ", default = "35" } }, fake_ui.inputs)
      suite.equal({
        {
          editor = editor,
          split = {
            direction = "horizontal",
            before_block_id = runner_id,
            after_block_id = editor,
            ratio = 0.25,
          },
        },
      }, fake_rex.resizes)
      suite.equal(0.25, fake_rex.borders[runner_id].split.ratio)
    end)

    s.test("uses the refreshed border when the split layout changes between prompt and submit", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      seed_split_border(fake_rex, 0.6, false)
      fake_ui.set_input("35", function()
        fake_rex.seed_border(runner_id, {
          direction = "vertical",
          before_block_id = runner_id,
          after_block_id = other_id,
          ratio = 0.5,
        }, true)
      end)

      local ok, err = controller:resize()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { prompt = "Runner size (1-99%): ", default = "40" } }, fake_ui.inputs)
      suite.equal(2, fake_rex.call_count("session_border"))
      suite.equal({
        {
          editor = editor,
          split = {
            direction = "vertical",
            before_block_id = runner_id,
            after_block_id = other_id,
            ratio = 0.35,
          },
        },
      }, fake_rex.resizes)
    end)

    s.when("the user cancels or enters an invalid size", function(w)
      w.test("cancels cleanly on empty input without resizing", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_split_border(fake_rex, 0.5, false)
        fake_ui.set_input("")

        local ok, err = controller:resize()

        suite.equal(true, ok)
        suite.equal(nil, err)
        suite.equal(0, fake_rex.call_count("resize_pane"))
      end)

      for _, invalid in ipairs({ "0", "100", "12.5", "abc" }) do
        w.test("rejects " .. invalid .. " without resizing", function()
          local controller, fake_rex, fake_ui = make_controller()
          seed_single_terminal(fake_rex, runner_id)
          assert(controller:attach())
          seed_split_border(fake_rex, 0.5, false)
          fake_ui.set_input(invalid)

          local ok, err = controller:resize()

          suite.equal(nil, ok)
          suite.equal("runner size must be an integer from 1 to 99", err)
          suite.equal(0, fake_rex.call_count("resize_pane"))
        end)
      end
    end)

    s.when("no runner is attached or outside Rex", function(w)
      w.test("requires an attached runner", function()
        local controller, fake_rex = make_controller()

        local ok, err = controller:resize()

        suite.equal(nil, ok)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:resize()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("session_border or resize_pane fails", function(w)
      w.test("translates not_found to an actionable split message", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())

        local ok, err = controller:resize()

        suite.equal(nil, ok)
        suite.equal("open the runner in a visible split first", err)
      end)

      w.test("preserves invalid_response as invalid Rex session layout", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("session_border", { kind = "invalid_response", message = "invalid Rex session layout" })

        local ok, err = controller:resize()

        suite.equal(nil, ok)
        suite.equal("invalid Rex session layout", err)
      end)

      w.test("translates not_found when the runner detaches while the prompt is open", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_split_border(fake_rex, 0.5, false)
        fake_ui.set_input("30", function()
          assert(controller:hide())
        end)

        local ok, err = controller:resize()

        suite.equal(nil, ok)
        suite.equal("open the runner in a visible split first", err)
        suite.equal(0, fake_rex.call_count("resize_pane"))
      end)

      w.test("propagates a resize_pane failure", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_split_border(fake_rex, 0.5, false)
        fake_ui.set_input("25")
        fake_rex.fail("resize_pane", { kind = "unavailable", message = "server stopped", exit_code = 4 })

        local ok, err = controller:resize()

        suite.equal(nil, ok)
        suite.equal("server stopped", err)
      end)

      w.test("leaves the remembered open percentage unchanged when resize_pane fails", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_split_border(fake_rex, 0.5, false)
        fake_ui.set_input("25")
        fake_rex.fail("resize_pane", { kind = "unavailable", message = "server stopped", exit_code = 4 })
        controller:resize()

        local ok, err = controller:open("right")

        suite.equal(true, ok)
        suite.equal(nil, err)
        suite.equal({
          { editor = editor, block = runner_id, side = "right", percent = 50 },
        }, fake_rex.moves)
      end)
    end)
  end)

  root.describe("clear", function(s)
    s.test("clears the attached terminal block", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())

      local ok, err = controller:clear()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = runner_id } }, fake_rex.cleared)
    end)

    s.when("no runner is attached or outside Rex", function(w)
      w.test("requires an attached runner", function()
        local controller, fake_rex = make_controller()

        local ok, err = controller:clear()

        suite.equal(nil, ok)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:clear()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("clear_terminal fails", function(w)
      w.test("appends recovery guidance", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("clear_terminal", { kind = "not_found", message = "block missing", exit_code = 3 })

        local ok, err = controller:clear()

        suite.equal(nil, ok)
        suite.equal("block missing\nIf the runner closed, choose another with :Neorex runner attach or open.", err)
      end)
    end)
  end)

  root.describe("focus", function(s)
    s.test("focuses the attached terminal block", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())

      local ok, err = controller:focus()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = runner_id } }, fake_rex.focused)
    end)

    s.when("no runner is attached or outside Rex", function(w)
      w.test("requires an attached runner", function()
        local controller, fake_rex = make_controller()

        local ok, err = controller:focus()

        suite.equal(nil, ok)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:focus()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("focus_block fails", function(w)
      w.test("propagates the error", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("focus_block", { kind = "not_found", message = "block missing", exit_code = 3 })

        local ok, err = controller:focus()

        suite.equal(nil, ok)
        suite.equal("block missing", err)
      end)
    end)
  end)

  root.describe("hide", function(s)
    s.test("detaches the attached terminal block while keeping it alive in the session", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      seed_split_border(fake_rex, 0.5, false)
      assert(controller:attach())

      local ok, err = controller:hide()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = runner_id } }, fake_rex.detached)
      suite.equal({}, fake_rex.window.terminals)
      suite.equal(nil, fake_rex.borders[runner_id])
      suite.equal(true, fake_rex.blocks[runner_id])
    end)

    s.when("no runner is attached or outside Rex", function(w)
      w.test("requires an attached runner", function()
        local controller, fake_rex = make_controller()

        local ok, err = controller:hide()

        suite.equal(nil, ok)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:hide()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("detach_block fails", function(w)
      w.test("propagates the error", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("detach_block", { kind = "unavailable", message = "server stopped", exit_code = 4 })

        local ok, err = controller:hide()

        suite.equal(nil, ok)
        suite.equal("server stopped", err)
      end)
    end)
  end)

  root.describe("interrupt", function(s)
    s.test("sends ctrl+c to the attached terminal block", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())

      local ok, err = controller:interrupt()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = runner_id, key = "ctrl+c" } }, fake_rex.keys)
    end)

    s.when("no runner is attached or outside Rex", function(w)
      w.test("requires an attached runner", function()
        local controller, fake_rex = make_controller()

        local ok, err = controller:interrupt()

        suite.equal(nil, ok)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:interrupt()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("send_key fails", function(w)
      w.test("propagates the error", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("send_key", { kind = "not_found", message = "block closed", exit_code = 3 })

        local ok, err = controller:interrupt()

        suite.equal(nil, ok)
        suite.equal("block closed", err)
      end)
    end)
  end)

  root.describe("close", function(s)
    s.test("closes the attached terminal block and keeps it selected", function()
      local controller, fake_rex = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      seed_split_border(fake_rex, 0.5, false)
      assert(controller:attach())

      local ok, err = controller:close()

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({ { editor = editor, block = runner_id } }, fake_rex.closed)
      suite.equal(runner_id, controller:target())
      suite.equal(nil, fake_rex.blocks[runner_id])
      suite.equal(nil, fake_rex.processes[runner_id])
      suite.equal(nil, fake_rex.borders[runner_id])
      suite.equal({}, fake_rex.window.terminals)
    end)

    s.test("invalidates open pickers when closing the selected runner", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      seed_two_terminals(fake_rex)
      assert(controller:attach())
      assert(controller:close())
      fake_rex.clear_calls()

      fake_ui.pickers[1].choose(1)

      suite.equal(runner_id, controller:target())
      suite.equal(0, fake_rex.call_count("terminal_process"))
    end)

    s.test("leaves a picker opened after a concurrent re-attach valid", function()
      local controller, fake_rex, fake_ui = make_controller()
      seed_single_terminal(fake_rex, runner_id)
      assert(controller:attach())
      fake_rex.on_next_call("close_block", function()
        seed_single_terminal(fake_rex, third_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        assert(controller:attach())
      end)

      assert(controller:close())
      fake_ui.pickers[1].choose(1)

      suite.equal(other_id, controller:target())
    end)

    s.when("no runner is attached or outside Rex", function(w)
      w.test("requires an attached runner", function()
        local controller, fake_rex = make_controller()

        local ok, err = controller:close()

        suite.equal(nil, ok)
        suite.equal("choose a runner with :Neorex runner attach or open", err)
        suite.equal(0, #fake_rex.calls)
      end)

      w.test("reports outside Rex", function()
        local controller, fake_rex = make_controller()
        fake_rex.set_outside()

        local ok, err = controller:close()

        suite.equal(nil, ok)
        suite.equal("Neovim is outside Rex", err)
        suite.equal(0, #fake_rex.calls)
      end)
    end)

    s.when("close_block fails", function(w)
      w.test("propagates the error", function()
        local controller, fake_rex = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        fake_rex.fail("close_block", { kind = "unavailable", message = "server stopped", exit_code = 4 })

        local ok, err = controller:close()

        suite.equal(nil, ok)
        suite.equal("server stopped", err)
      end)

      w.test("leaves open pickers valid when closing fails", function()
        local controller, fake_rex, fake_ui = make_controller()
        seed_single_terminal(fake_rex, runner_id)
        assert(controller:attach())
        seed_two_terminals(fake_rex)
        assert(controller:attach())
        fake_rex.fail("close_block", { kind = "unavailable", message = "server stopped", exit_code = 4 })
        controller:close()

        fake_ui.pickers[1].choose(1)

        suite.equal(other_id, controller:target())
      end)
    end)
  end)

  root.describe("new", function(s)
    s.test("keeps selected runner state isolated across independent instances", function()
      local first, first_rex = make_controller()
      local second = make_controller()
      seed_single_terminal(first_rex, runner_id)

      assert(first:attach())

      suite.equal(runner_id, first:target())
      local second_target, second_err = second:target()
      suite.equal(nil, second_target)
      suite.equal("choose a runner with :Neorex runner attach or open", second_err)
    end)

    s.test("keeps remembered resize percentage isolated across independent instances", function()
      local first, first_rex, first_ui = make_controller()
      local second, second_rex = make_controller()
      seed_single_terminal(first_rex, runner_id)
      assert(first:attach())
      seed_split_border(first_rex, 0.6, false)
      first_ui.set_input("25")
      assert(first:resize())

      local ok, err = second:open("below")

      suite.equal(true, ok)
      suite.equal(nil, err)
      suite.equal({
        { editor = editor, side = "below", percent = 50, cwd = "/work/project" },
      }, second_rex.splits)
    end)
  end)
end
