return function(suite)
  local editor = "block:01a10d99-0c06-7795-bf67-798ce4c36a30"
  local runner = "block:01a10d99-0c06-7795-bf67-798ce4c36a33"
  local other = "block:01a10d99-0c06-7795-bf67-798ce4c36a32"

  local function new_fake_system()
    local fake = {
      calls = {},
      responses = {},
      throw_message = nil,
    }

    function fake.reset()
      fake.calls = {}
      fake.responses = {}
      fake.throw_message = nil
    end

    function fake.add_response(response)
      table.insert(fake.responses, { kind = "result", value = response })
    end

    function fake.add_timeout()
      table.insert(fake.responses, { kind = "timeout" })
    end

    function fake.fail_to_start(message)
      fake.throw_message = message
    end

    function fake.run(cmd, opts)
      local call = {
        cmd = vim.deepcopy(cmd),
        stdin = opts and opts.stdin or nil,
      }
      table.insert(fake.calls, call)

      if fake.throw_message ~= nil then
        error(fake.throw_message, 0)
      end

      local entry = table.remove(fake.responses, 1)
      if entry == nil then
        error("unexpected rex call: " .. table.concat(cmd, " "), 0)
      end

      return {
        wait = function(_, timeout)
          call.timeout = timeout
          if entry.kind == "timeout" then
            return nil
          end

          return entry.value
        end,
      }
    end

    return fake
  end

  local function client_with(fake, env)
    local rex = require("neorex.rex")
    return rex.new({
      env = env or { REX_BLOCK = editor, REX_SERVER = "unix:/rex.sock" },
      system = fake.run,
    })
  end

  local function expect_api_call(call, source, method, expected_params)
    local prefix = { "rex", "--autostart=false", "--timeout=750ms", "api", "call", "-s", source, method }
    if expected_params == nil then
      suite.equal(prefix, call.cmd)
      return
    end

    suite.equal(9, #call.cmd)
    suite.equal(prefix, vim.list_slice(call.cmd, 1, 8))
    suite.equal(expected_params, vim.json.decode(call.cmd[9]))
  end

  local root = suite.unit_scope("neorex.rex")
  local boundary_root = suite.scope("neorex.rex")

  root.describe("environment", function(s)
    s.describe("inside", function(d)
      d.test("reports inside when both REX_BLOCK and REX_SERVER are non-empty", function()
        local fake = new_fake_system()
        local client = client_with(fake, { REX_BLOCK = editor, REX_SERVER = "unix:/rex.sock" })

        suite.equal(true, client:inside())
      end)

      d.when("REX_BLOCK or REX_SERVER is missing or empty", function(w)
        local cases = {
          { name = "reports outside with empty REX_BLOCK", env = { REX_BLOCK = "", REX_SERVER = "unix:/rex.sock" } },
          { name = "reports outside with empty REX_SERVER", env = { REX_BLOCK = editor, REX_SERVER = "" } },
          { name = "reports outside with both unset", env = {} },
        }

        for _, case in ipairs(cases) do
          w.test(case.name, function()
            local fake = new_fake_system()
            local client = client_with(fake, case.env)

            suite.equal(false, client:inside())
          end)
        end
      end)
    end)

    s.describe("editor_block", function(d)
      d.test("returns REX_BLOCK when both REX_BLOCK and REX_SERVER are non-empty", function()
        local fake = new_fake_system()
        local client = client_with(fake, { REX_BLOCK = editor, REX_SERVER = "unix:/rex.sock" })

        suite.equal(editor, client:editor_block())
      end)

      d.when("REX_BLOCK or REX_SERVER is missing or empty", function(w)
        local cases = {
          { name = "returns nil for empty REX_BLOCK", env = { REX_BLOCK = "", REX_SERVER = "unix:/rex.sock" } },
          { name = "returns nil for missing REX_BLOCK", env = { REX_SERVER = "unix:/rex.sock" } },
          { name = "returns nil for empty REX_SERVER", env = { REX_BLOCK = editor, REX_SERVER = "" } },
          { name = "returns nil for missing REX_SERVER", env = { REX_BLOCK = editor } },
          { name = "returns nil when both are unset", env = {} },
        }

        for _, case in ipairs(cases) do
          w.test(case.name, function()
            local fake = new_fake_system()
            local client = client_with(fake, case.env)

            suite.equal(nil, client:editor_block())
          end)
        end
      end)
    end)
  end)

  root.describe("exec", function(s)
    s.test("uses REX_BIN_DIR when set and forwards autostart, timeout, args, and stdin", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "ok", stderr = "" })
      local client = client_with(fake, { REX_BIN_DIR = "/opt/rex/bin" })

      local output, err = client:exec({ "focus", "-s", editor, "left" }, "payload")

      suite.equal(nil, err)
      suite.equal("ok", output)
      suite.equal({
        {
          cmd = { "/opt/rex/bin/rex", "--autostart=false", "--timeout=750ms", "focus", "-s", editor, "left" },
          stdin = "payload",
          timeout = 1000,
        },
      }, fake.calls)
    end)

    s.test("falls back to rex on PATH when REX_BIN_DIR is empty", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake, { REX_BIN_DIR = "" })

      local output, err = client:exec({ "version" })

      suite.equal(nil, err)
      suite.equal("", output)
      suite.equal({ "rex", "--autostart=false", "--timeout=750ms", "version" }, fake.calls[1].cmd)
    end)

    s.test("returns an empty string when stdout is nil", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stderr = "" })
      local client = client_with(fake)

      local output, err = client:exec({ "version" })

      suite.equal(nil, err)
      suite.equal("", output)
    end)

    s.test("forwards custom wait_timeout_ms to process wait", function()
      local rex = require("neorex.rex")
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = rex.new({
        env = { REX_BLOCK = editor, REX_SERVER = "unix:/rex.sock" },
        system = fake.run,
        wait_timeout_ms = 250,
      })

      local output, err = client:exec({ "version" })

      suite.equal(nil, err)
      suite.equal("", output)
      suite.equal(250, fake.calls[1].timeout)
    end)

    s.when("the process fails", function(w)
      w.test("classifies a spawn error as not_started", function()
        local fake = new_fake_system()
        fake.fail_to_start("ENOENT: no such file")
        local client = client_with(fake)

        local output, err = client:exec({ "version" })

        suite.equal(nil, output)
        suite.equal({ kind = "not_started", message = "ENOENT: no such file" }, err)
      end)

      w.test("classifies a nil wait result as unconfirmed without retrying", function()
        local fake = new_fake_system()
        fake.add_timeout()
        local client = client_with(fake)

        local output, err = client:exec({ "version" })

        suite.equal(nil, output)
        suite.equal({ kind = "unconfirmed", message = "timed out waiting for rex" }, err)
        suite.equal(1, #fake.calls)
      end)

      w.test("classifies a missing exit code as unconfirmed", function()
        local fake = new_fake_system()
        fake.add_response({ signal = 0, stdout = "", stderr = "" })
        local client = client_with(fake)

        local output, err = client:exec({ "version" })

        suite.equal(nil, output)
        suite.equal({ kind = "unconfirmed", message = "rex exited without a status code" }, err)
      end)

      w.test("classifies exit code 124 as unconfirmed without retrying", function()
        local fake = new_fake_system()
        fake.add_response({ code = 124, signal = 0, stdout = "", stderr = "" })
        local client = client_with(fake)

        local output, err = client:exec({ "version" })

        suite.equal(nil, output)
        suite.equal({ kind = "unconfirmed", message = "timed out waiting for rex", exit_code = 124 }, err)
        suite.equal(1, #fake.calls)
      end)

      w.test("classifies termination by signal as unconfirmed", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 15, stdout = "", stderr = "" })
        local client = client_with(fake)

        local output, err = client:exec({ "version" })

        suite.equal(nil, output)
        suite.equal({ kind = "unconfirmed", message = "rex terminated by signal 15" }, err)
      end)

      local exit_cases = {
        {
          name = "classifies exit code 2 with stderr as rejected",
          response = { code = 2, signal = 0, stdout = "", stderr = "bad args\n" },
          expected = { kind = "rejected", message = "bad args", exit_code = 2 },
        },
        {
          name = "classifies exit code 2 with empty stderr using a fallback message",
          response = { code = 2, signal = 0, stdout = "", stderr = "" },
          expected = { kind = "rejected", message = "rex exited with code 2", exit_code = 2 },
        },
        {
          name = "classifies exit code 3 with stderr as not_found",
          response = { code = 3, signal = 0, stdout = "", stderr = "  block missing \n" },
          expected = { kind = "not_found", message = "block missing", exit_code = 3 },
        },
        {
          name = "classifies exit code 3 with empty stderr using a fallback message",
          response = { code = 3, signal = 0, stdout = "", stderr = "   " },
          expected = { kind = "not_found", message = "rex exited with code 3", exit_code = 3 },
        },
        {
          name = "classifies exit code 4 with stderr as unavailable",
          response = { code = 4, signal = 0, stdout = "", stderr = "server stopped\n" },
          expected = { kind = "unavailable", message = "server stopped", exit_code = 4 },
        },
        {
          name = "classifies exit code 1 with stderr as unconfirmed",
          response = { code = 1, signal = 0, stdout = "", stderr = "request timed out\n" },
          expected = { kind = "unconfirmed", message = "request timed out", exit_code = 1 },
        },
        {
          name = "classifies exit code 1 with empty stderr as unconfirmed",
          response = { code = 1, signal = 0, stdout = "", stderr = "" },
          expected = { kind = "unconfirmed", message = "rex exited with code 1", exit_code = 1 },
        },
      }

      for _, case in ipairs(exit_cases) do
        w.test(case.name, function()
          local fake = new_fake_system()
          fake.add_response(case.response)
          local client = client_with(fake)

          local output, err = client:exec({ "version" })

          suite.equal(nil, output)
          suite.equal(case.expected, err)
        end)
      end
    end)
  end)

  root.describe("window_terminals", function(s)
    s.test("inspects the editor window and returns parsed terminals", function()
      local fake = new_fake_system()
      fake.add_response({
        code = 0,
        signal = 0,
        stdout = vim.json.encode({
          layers = {
            {
              kind = "tiled",
              layout = {
                split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = runner } },
              },
              blocks = {
                { block_id = editor, creator_name = "com.superlogical.terminal", label = "nvim" },
                { block_id = runner, creator_name = "com.superlogical.terminal", label = "shell" },
              },
            },
          },
        }),
        stderr = "",
      })
      local client = client_with(fake)

      local result, err = client:window_terminals(editor)

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = runner, title = "shell", label = "right · shell" },
        },
      }, result)
      suite.equal(
        { "rex", "--autostart=false", "--timeout=750ms", "window", "inspect", "-s", editor, "--json" },
        fake.calls[1].cmd
      )
    end)

    s.when("the window payload is invalid", function(w)
      w.test("returns invalid_response", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 0, stdout = "not json", stderr = "" })
        local client = client_with(fake)

        local result, err = client:window_terminals(editor)

        suite.equal(nil, result)
        suite.equal({ kind = "invalid_response", message = "invalid Rex window" }, err)
      end)
    end)

    s.when("exec fails", function(w)
      w.test("propagates the exec error unchanged", function()
        local fake = new_fake_system()
        fake.add_response({ code = 4, signal = 0, stdout = "", stderr = "server stopped" })
        local client = client_with(fake)

        local result, err = client:window_terminals(editor)

        suite.equal(nil, result)
        suite.equal({ kind = "unavailable", message = "server stopped", exit_code = 4 }, err)
      end)
    end)
  end)

  root.describe("terminal_process", function(s)
    s.test("returns parsed running process details", function()
      local fake = new_fake_system()
      fake.add_response({
        code = 0,
        signal = 0,
        stdout = '{"last_exit":null,"foreground":{"cwd":"/work"}}',
        stderr = "",
      })
      local client = client_with(fake)

      local process, err = client:terminal_process({ editor = editor, block = runner })

      suite.equal(nil, err)
      suite.equal({ state = "running", cwd = "/work" }, process)
      expect_api_call(fake.calls[1], editor, "com.superlogical.terminal.process", { block_id = runner })
    end)

    s.when("the process payload is invalid", function(w)
      w.test("returns invalid_response", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 0, stdout = "{}", stderr = "" })
        local client = client_with(fake)

        local process, err = client:terminal_process({ editor = editor, block = runner })

        suite.equal(nil, process)
        suite.equal({ kind = "invalid_response", message = "invalid Rex terminal process" }, err)
      end)
    end)

    s.when("exec fails", function(w)
      w.test("propagates the exec error unchanged", function()
        local fake = new_fake_system()
        fake.add_response({ code = 3, signal = 0, stdout = "", stderr = "block missing" })
        local client = client_with(fake)

        local process, err = client:terminal_process({ editor = editor, block = runner })

        suite.equal(nil, process)
        suite.equal({ kind = "not_found", message = "block missing", exit_code = 3 }, err)
      end)
    end)
  end)

  root.describe("list_blocks", function(s)
    s.test("returns a set of block IDs", function()
      local fake = new_fake_system()
      fake.add_response({
        code = 0,
        signal = 0,
        stdout = vim.json.encode({ blocks = { { block_id = editor }, { block_id = runner } } }),
        stderr = "",
      })
      local client = client_with(fake)

      local blocks, err = client:list_blocks(editor)

      suite.equal(nil, err)
      suite.equal({ [editor] = true, [runner] = true }, blocks)
      expect_api_call(fake.calls[1], editor, "session.list_blocks")
    end)

    s.when("the block list payload is invalid", function(w)
      w.test("returns invalid_response", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 0, stdout = "bad", stderr = "" })
        local client = client_with(fake)

        local blocks, err = client:list_blocks(editor)

        suite.equal(nil, blocks)
        suite.equal({ kind = "invalid_response", message = "invalid Rex block list" }, err)
      end)
    end)

    s.when("exec fails", function(w)
      w.test("propagates the exec error unchanged", function()
        local fake = new_fake_system()
        fake.add_response({ code = 4, signal = 0, stdout = "", stderr = "server stopped" })
        local client = client_with(fake)

        local blocks, err = client:list_blocks(editor)

        suite.equal(nil, blocks)
        suite.equal({ kind = "unavailable", message = "server stopped", exit_code = 4 }, err)
      end)
    end)
  end)

  root.describe("split", function(s)
    s.test("opens a split and returns its created block ID", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = vim.json.encode({ block_ids = { runner } }), stderr = "" })
      local client = client_with(fake)

      local id, err = client:split({ editor = editor, side = "below", percent = 40, cwd = "/work/proj" })

      suite.equal(nil, err)
      suite.equal(runner, id)
      suite.equal({
        "rex",
        "--autostart=false",
        "--timeout=750ms",
        "split",
        "-b",
        editor,
        "--label=nvim-runner",
        "--focus=false",
        "--split=below",
        "--ratio=40",
        "--cwd=/work/proj",
        "--json",
      }, fake.calls[1].cmd)
    end)

    s.when("the split payload is invalid", function(w)
      w.test("returns invalid_response", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 0, stdout = "{}", stderr = "" })
        local client = client_with(fake)

        local id, err = client:split({ editor = editor, side = "right", percent = 50, cwd = "/work/proj" })

        suite.equal(nil, id)
        suite.equal({ kind = "invalid_response", message = "invalid split result" }, err)
      end)
    end)

    s.when("exec fails", function(w)
      w.test("propagates the exec error unchanged", function()
        local fake = new_fake_system()
        fake.add_response({ code = 1, signal = 0, stdout = "", stderr = "split timed out" })
        local client = client_with(fake)

        local id, err = client:split({ editor = editor, side = "below", percent = 50, cwd = "/work/proj" })

        suite.equal(nil, id)
        suite.equal({ kind = "unconfirmed", message = "split timed out", exit_code = 1 }, err)
      end)
    end)
  end)

  root.describe("session_border", function(s)
    s.test("returns the enclosing split and side for a visible block", function()
      local fake = new_fake_system()
      fake.add_response({
        code = 0,
        signal = 0,
        stdout = vim.json.encode({
          windows = {
            {
              layers = {
                {
                  layout = {
                    split = {
                      direction = "horizontal",
                      ratio = 0.55,
                      before = { block_id = editor },
                      after = { block_id = runner },
                    },
                  },
                },
              },
            },
          },
        }),
        stderr = "",
      })
      local client = client_with(fake)

      local split, is_before, err = client:session_border({ editor = editor, block = runner })

      suite.equal(nil, err)
      suite.equal(false, is_before)
      suite.equal({
        direction = "horizontal",
        before_block_id = editor,
        after_block_id = runner,
        ratio = 0.55,
      }, split)
      expect_api_call(fake.calls[1], editor, "session.view")
    end)

    s.when("the block is not in a visible split", function(w)
      w.test("returns not_found", function()
        local fake = new_fake_system()
        fake.add_response({
          code = 0,
          signal = 0,
          stdout = vim.json.encode({ windows = { { layers = { { layout = { block_id = other } } } } } }),
          stderr = "",
        })
        local client = client_with(fake)

        local split, is_before, err = client:session_border({ editor = editor, block = runner })

        suite.equal(nil, split)
        suite.equal(nil, is_before)
        suite.equal({ kind = "not_found", message = "block is not in a visible split" }, err)
      end)
    end)

    s.when("the session layout is malformed", function(w)
      w.test("returns invalid_response", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 0, stdout = "{}", stderr = "" })
        local client = client_with(fake)

        local split, is_before, err = client:session_border({ editor = editor, block = runner })

        suite.equal(nil, split)
        suite.equal(nil, is_before)
        suite.equal({ kind = "invalid_response", message = "invalid Rex session layout" }, err)
      end)
    end)

    s.when("exec fails", function(w)
      w.test("propagates the exec error unchanged", function()
        local fake = new_fake_system()
        fake.add_response({ code = 4, signal = 0, stdout = "", stderr = "server stopped" })
        local client = client_with(fake)

        local split, is_before, err = client:session_border({ editor = editor, block = runner })

        suite.equal(nil, split)
        suite.equal(nil, is_before)
        suite.equal({ kind = "unavailable", message = "server stopped", exit_code = 4 }, err)
      end)
    end)
  end)

  root.describe("paste", function(s)
    s.test("sends a block.event paste payload on stdin", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:paste({ editor = editor, block = runner, text = "make test" })

      suite.equal(nil, err)
      suite.equal(true, ok)
      suite.equal(
        { "rex", "--autostart=false", "--timeout=750ms", "api", "call", "-s", editor, "block.event", "-" },
        fake.calls[1].cmd
      )
      suite.equal(
        { block_id = runner, event = { type = "paste", payload = { text = "make test" } } },
        vim.json.decode(fake.calls[1].stdin)
      )
    end)

    s.when("exec fails", function(w)
      w.test("propagates the exec error unchanged", function()
        local fake = new_fake_system()
        fake.add_response({ code = 3, signal = 0, stdout = "", stderr = "block missing" })
        local client = client_with(fake)

        local ok, err = client:paste({ editor = editor, block = runner, text = "make test" })

        suite.equal(nil, ok)
        suite.equal({ kind = "not_found", message = "block missing", exit_code = 3 }, err)
      end)
    end)
  end)

  root.describe("send_key", function(s)
    s.test("forwards the key to the target block", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:send_key({ editor = editor, block = runner, key = "ctrl+c" })

      suite.equal(nil, err)
      suite.equal(true, ok)
      suite.equal(
        { "rex", "--autostart=false", "--timeout=750ms", "send-key", "-s", editor, "-b", runner, "ctrl+c" },
        fake.calls[1].cmd
      )
    end)
  end)

  root.describe("move_block", function(s)
    for _, case in ipairs({
      { side = "below", percent = 30, direction = "vertical", ratio = 0.7 },
      { side = "right", percent = 40, direction = "horizontal", ratio = 0.6 },
    }) do
      s.test("maps " .. case.side .. " to " .. case.direction .. " with complement ratio", function()
        local fake = new_fake_system()
        fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
        local client = client_with(fake)

        local ok, err = client:move_block({
          editor = editor,
          block = runner,
          side = case.side,
          percent = case.percent,
        })

        suite.equal(nil, err)
        suite.equal(true, ok)
        expect_api_call(fake.calls[1], editor, "session.move_block", {
          block_id = runner,
          anchor_block_id = editor,
          direction = case.direction,
          side = "after",
          ratio = case.ratio,
        })
      end)
    end
  end)

  root.describe("clear_terminal", function(s)
    s.test("clears the target terminal block", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:clear_terminal({ editor = editor, block = runner })

      suite.equal(nil, err)
      suite.equal(true, ok)
      expect_api_call(fake.calls[1], editor, "com.superlogical.terminal.clear", { block_id = runner })
    end)
  end)

  root.describe("detach_block", function(s)
    s.test("detaches the target block", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:detach_block({ editor = editor, block = runner })

      suite.equal(nil, err)
      suite.equal(true, ok)
      expect_api_call(fake.calls[1], editor, "session.detach_block", { block_id = runner })
    end)
  end)

  root.describe("close_block", function(s)
    s.test("closes the target block", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:close_block({ editor = editor, block = runner })

      suite.equal(nil, err)
      suite.equal(true, ok)
      suite.equal(
        { "rex", "--autostart=false", "--timeout=750ms", "block", "close", "-s", editor, runner },
        fake.calls[1].cmd
      )
    end)
  end)

  root.describe("resize_pane", function(s)
    s.test("sends the split border to session.resize_pane", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)
      local border = {
        direction = "horizontal",
        before_block_id = editor,
        after_block_id = runner,
        ratio = 0.65,
      }

      local ok, err = client:resize_pane({ editor = editor, split = border })

      suite.equal(nil, err)
      suite.equal(true, ok)
      expect_api_call(fake.calls[1], editor, "session.resize_pane", border)
    end)
  end)

  root.describe("focus_direction", function(s)
    s.test("moves Rex focus in the given direction", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:focus_direction({ editor = editor, direction = "left" })

      suite.equal(nil, err)
      suite.equal(true, ok)
      suite.equal({ "rex", "--autostart=false", "--timeout=750ms", "focus", "-s", editor, "left" }, fake.calls[1].cmd)
    end)
  end)

  root.describe("focus_block", function(s)
    s.test("focuses the target block", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:focus_block({ editor = editor, block = runner })

      suite.equal(nil, err)
      suite.equal(true, ok)
      suite.equal({ "rex", "--autostart=false", "--timeout=750ms", "focus", "-s", editor, runner }, fake.calls[1].cmd)
    end)
  end)

  root.describe("focus_previous", function(s)
    s.test("reverses focus history", function()
      local fake = new_fake_system()
      fake.add_response({ code = 0, signal = 0, stdout = "", stderr = "" })
      local client = client_with(fake)

      local ok, err = client:focus_previous(editor)

      suite.equal(nil, err)
      suite.equal(true, ok)
      expect_api_call(fake.calls[1], editor, "focus_history.reverse")
    end)
  end)

  boundary_root.describe("default", function(s)
    s.test("returns the same client instance across calls", function()
      local rex = require("neorex.rex")

      assert(rex.default() == rex.default())
    end)
  end)

  boundary_root.describe("process boundary contract", function(s)
    local exit_cases = {
      {
        name = "classifies exit code 1 with stderr as unconfirmed",
        exit_code = "1",
        stderr = "request timed out",
        expected = { kind = "unconfirmed", message = "request timed out", exit_code = 1 },
      },
      {
        name = "classifies exit code 1 with empty stderr as unconfirmed",
        exit_code = "1",
        stderr = nil,
        expected = { kind = "unconfirmed", message = "rex exited with code 1", exit_code = 1 },
      },
      {
        name = "classifies exit code 2 with stderr as rejected",
        exit_code = "2",
        stderr = "unknown flag",
        expected = { kind = "rejected", message = "unknown flag", exit_code = 2 },
      },
      {
        name = "classifies exit code 3 as not_found",
        exit_code = "3",
        stderr = "block not found",
        expected = { kind = "not_found", message = "block not found", exit_code = 3 },
      },
      {
        name = "classifies exit code 4 as unavailable",
        exit_code = "4",
        stderr = "server unavailable",
        expected = { kind = "unavailable", message = "server unavailable", exit_code = 4 },
      },
      {
        name = "classifies exit code 124 as unconfirmed",
        exit_code = "124",
        stderr = "deadline exceeded",
        expected = { kind = "unconfirmed", message = "timed out waiting for rex", exit_code = 124 },
      },
    }

    for _, case in ipairs(exit_cases) do
      s.test(case.name, function()
        local rex = require("neorex.rex")
        vim.env.NEOREX_REX_EXIT_CODE = case.exit_code
        vim.env.NEOREX_REX_ERROR = case.stderr

        local output, err = rex.new():exec({ "focus", "-s", editor, "left" })

        suite.equal(nil, output)
        suite.equal(case.expected, err)
      end)
    end

    s.test("classifies SIGTERM as unconfirmed", function()
      local rex = require("neorex.rex")
      vim.env.NEOREX_INTERRUPT = "1"

      local output, err = rex.new():exec({ "focus", "-s", editor, "left" })

      suite.equal(nil, output)
      suite.equal({ kind = "unconfirmed", message = "rex terminated by signal 15" }, err)
    end)

    s.test("classifies a missing executable as not_started", function()
      local rex = require("neorex.rex")
      vim.env.REX_BIN_DIR = vim.fn.tempname()

      local output, err = rex.new():exec({ "focus", "-s", editor, "left" })

      suite.equal(nil, output)
      assert(err ~= nil and err.kind == "not_started" and type(err.message) == "string" and err.message ~= "")
      suite.equal(nil, err.exit_code)
    end)

    s.test("times out an unresponsive process", function()
      local rex = require("neorex.rex")
      vim.env.NEOREX_HANG = "1"

      local output, err = rex.new({ wait_timeout_ms = 50 }):exec({ "focus", "-s", editor, "left" })

      suite.equal(nil, output)
      suite.equal({ kind = "unconfirmed", message = "timed out waiting for rex", exit_code = 124 }, err)
    end)
  end)
end
