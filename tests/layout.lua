return function(suite)
  local editor = "block:01a10d99-0c06-7795-bf67-798ce4c36a30"
  local runner = "block:01a10d99-0c06-7795-bf67-798ce4c36a33"
  local other = "block:01a10d99-0c06-7795-bf67-798ce4c36a32"
  local floating_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a36"
  local minimized_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a35"
  local note_id = "block:01a10d99-0c06-7795-bf67-798ce4c36a34"

  local function terminal_block(id, label)
    return {
      block_id = id,
      creator_name = "com.superlogical.terminal",
      label = label or "shell",
    }
  end

  local function tiled_layer(blocks, layout_tree)
    return {
      kind = "tiled",
      blocks = blocks,
      layout = layout_tree,
    }
  end

  local function floating_layer(blocks, layout_tree, bounds, state)
    return {
      kind = "floating",
      state = state,
      bounds = bounds,
      blocks = blocks,
      layout = layout_tree,
    }
  end

  local root = suite.unit_scope("neorex.layout")

  root.describe("valid_block_id", function(s)
    s.test("accepts lowercase and uppercase UUID block IDs", function()
      local layout = require("neorex.layout")

      suite.equal(true, layout.valid_block_id(editor))
      suite.equal(true, layout.valid_block_id("block:01A10D99-0C06-7795-BF67-798CE4C36A30"))
    end)

    s.when("the value is not a full Rex block ID", function(w)
      local invalid_ids = {
        { name = "rejects nil", value = nil },
        { name = "rejects vim.NIL", value = vim.NIL },
        { name = "rejects a number", value = 42 },
        { name = "rejects a table", value = {} },
        { name = "rejects a missing prefix", value = "01a10d99-0c06-7795-bf67-798ce4c36a30" },
        { name = "rejects a short UUID", value = "block:01a10d99" },
        { name = "rejects non-hex characters", value = "block:01a10d99-0c06-7795-bf67-798ce4c36a3z" },
        { name = "rejects a trailing NUL byte", value = editor .. "\0" },
        { name = "rejects extra trailing characters", value = editor .. "a" },
      }

      for _, case in ipairs(invalid_ids) do
        w.test(case.name, function()
          local layout = require("neorex.layout")

          suite.equal(false, layout.valid_block_id(case.value))
        end)
      end
    end)
  end)

  root.describe("same_block_id", function(s)
    s.test("matches identical block IDs case-insensitively", function()
      local layout = require("neorex.layout")

      suite.equal(true, layout.same_block_id(editor, "block:" .. editor:sub(7):upper()))
    end)

    s.test("rejects distinct block IDs", function()
      local layout = require("neorex.layout")

      suite.equal(false, layout.same_block_id(editor, runner))
    end)

    s.when("either argument is nil", function(w)
      w.test("returns false when the first argument is nil", function()
        local layout = require("neorex.layout")

        suite.equal(false, layout.same_block_id(nil, editor))
      end)

      w.test("returns false when the second argument is nil", function()
        local layout = require("neorex.layout")

        suite.equal(false, layout.same_block_id(editor, nil))
      end)
    end)
  end)

  root.describe("parse_window_terminals", function(s)
    s.test("parses nested tiled splits and excludes editor, non-terminals, and minimized layers", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({ terminal_block(editor), terminal_block(other), terminal_block(runner) }, {
            split = {
              direction = "horizontal",
              before = { block_id = editor },
              after = {
                split = {
                  direction = "vertical",
                  before = { block_id = other },
                  after = { block_id = runner },
                },
              },
            },
          }),
          tiled_layer({ { block_id = note_id, creator_name = "note" } }, { block_id = note_id }),
          floating_layer({ terminal_block(minimized_id) }, { block_id = minimized_id }, nil, "minimized"),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = other, title = "shell", label = "right / top · shell" },
          { id = runner, title = "shell", label = "right / bottom · shell" },
        },
      }, parsed)
    end)

    s.test("labels a single tiled terminal and floating quadrants including center", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({ terminal_block(runner) }, { block_id = runner }),
          floating_layer({ terminal_block(editor) }, { block_id = editor }, { 0.0, 0.0, 0.2, 0.2 }),
          floating_layer({ terminal_block(other) }, { block_id = other }, { 0.6, 0.1, 0.4, 0.8 }),
          floating_layer({ terminal_block(floating_id) }, { block_id = floating_id }, { 0.25, 0.25, 0.5, 0.5 }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = runner, title = "shell", label = "tiled · shell" },
          { id = other, title = "shell", label = "float 2 (right) · shell" },
          { id = floating_id, title = "shell", label = "float 3 (center) · shell" },
        },
      }, parsed)
    end)

    s.test("labels floating layers across all nine grid quadrants", function()
      local layout = require("neorex.layout")
      local cases = {
        { id = other, bounds = { 0.0, 0.0, 0.2, 0.2 }, label = "float 1 (top left) · shell" },
        { id = runner, bounds = { 0.4, 0.0, 0.2, 0.2 }, label = "float 2 (top) · shell" },
        { id = floating_id, bounds = { 0.8, 0.0, 0.2, 0.2 }, label = "float 3 (top right) · shell" },
        { id = minimized_id, bounds = { 0.0, 0.8, 0.2, 0.2 }, label = "float 4 (bottom left) · shell" },
        { id = note_id, bounds = { 0.4, 0.8, 0.2, 0.2 }, label = "float 5 (bottom) · shell" },
      }
      local layers = { tiled_layer({ terminal_block(editor) }, { block_id = editor }) }
      local expected = {}
      for _, case in ipairs(cases) do
        table.insert(layers, floating_layer({ terminal_block(case.id) }, { block_id = case.id }, case.bounds))
        table.insert(expected, { id = case.id, title = "shell", label = case.label })
      end

      local parsed, err =
        layout.parse_window_terminals({ raw_json = vim.json.encode({ layers = layers }), editor = editor })

      suite.equal(nil, err)
      suite.equal({ contains_editor = true, terminals = expected }, parsed)
    end)

    s.test("labels splits inside a floating layer with corner bounds", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({ terminal_block(editor) }, { block_id = editor }),
          floating_layer({ terminal_block(other), terminal_block(runner) }, {
            split = {
              direction = "horizontal",
              before = { block_id = other },
              after = { block_id = runner },
            },
          }, { 0.7, 0.7, 0.3, 0.3 }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = other, title = "shell", label = "float 1 (bottom right) / left · shell" },
          { id = runner, title = "shell", label = "float 1 (bottom right) / right · shell" },
        },
      }, parsed)
    end)

    s.test("defaults missing or null labels to terminal and escapes control characters", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({
            terminal_block(editor),
            { block_id = other, creator_name = "com.superlogical.terminal" },
            { block_id = runner, creator_name = "com.superlogical.terminal", label = vim.NIL },
            { block_id = floating_id, creator_name = "com.superlogical.terminal", label = "a\nb" },
          }, {
            split = {
              direction = "horizontal",
              before = { block_id = editor },
              after = {
                split = {
                  direction = "vertical",
                  before = { block_id = other },
                  after = {
                    split = {
                      direction = "horizontal",
                      before = { block_id = runner },
                      after = { block_id = floating_id },
                    },
                  },
                },
              },
            },
          }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = other, title = "terminal", label = "right / top · terminal" },
          { id = runner, title = "terminal", label = "right / bottom / left · terminal" },
          {
            id = floating_id,
            title = "a^@b",
            label = "right / bottom / right · a^@b",
          },
        },
      }, parsed)
    end)

    s.test("skips block entries whose block_id is null", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({
            terminal_block(editor),
            { block_id = vim.NIL, creator_name = "com.superlogical.terminal", label = "ghost" },
            terminal_block(runner),
          }, {
            split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = runner } },
          }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = runner, title = "shell", label = "right · shell" },
        },
      }, parsed)
    end)

    s.test("matches an uppercase editor ID against lowercase block IDs", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({ terminal_block(editor), terminal_block(runner) }, {
            split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = runner } },
          }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor:upper() })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = runner, title = "shell", label = "right · shell" },
        },
      }, parsed)
    end)

    s.test("treats an unknown split direction as horizontal", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({ terminal_block(editor), terminal_block(other) }, {
            split = { direction = "unknown", before = { block_id = editor }, after = { block_id = other } },
          }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = other, title = "shell", label = "right · shell" },
        },
      }, parsed)
    end)

    s.test("accepts null layers as an empty window", function()
      local layout = require("neorex.layout")

      local parsed, err = layout.parse_window_terminals({ raw_json = '{"layers":null}', editor = editor })

      suite.equal(nil, err)
      suite.equal({ contains_editor = false, terminals = {} }, parsed)
    end)

    s.test("accepts null blocks and null layout on an empty layer", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer(vim.NIL, vim.NIL),
          floating_layer({ terminal_block(editor) }, { block_id = editor }, { 0, 0, 0.2, 0.2 }),
          floating_layer({ terminal_block(runner) }, { block_id = runner }, { 0.6, 0.1, 0.4, 0.8 }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = true,
        terminals = {
          { id = runner, title = "shell", label = "float 2 (right) · shell" },
        },
      }, parsed)
    end)

    s.test("marks contains_editor false when the editor is absent", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        layers = {
          tiled_layer({ terminal_block(other) }, { block_id = other }),
        },
      })

      local parsed, err = layout.parse_window_terminals({ raw_json = raw, editor = editor })

      suite.equal(nil, err)
      suite.equal({
        contains_editor = false,
        terminals = {
          { id = other, title = "shell", label = "tiled · shell" },
        },
      }, parsed)
    end)

    local function zoomed_window_json(zoomed_block_id, tiled_zoomed_block_id)
      return vim.json.encode({
        zoomed_block_id = zoomed_block_id,
        tiled_zoomed_block_id = tiled_zoomed_block_id,
        layers = {
          tiled_layer({ terminal_block(editor), terminal_block(other), terminal_block(runner) }, {
            split = {
              direction = "horizontal",
              before = { block_id = editor },
              after = {
                split = {
                  direction = "vertical",
                  before = { block_id = other },
                  after = { block_id = runner },
                },
              },
            },
          }),
          floating_layer({ terminal_block(floating_id) }, { block_id = floating_id }, { 0.6, 0.1, 0.4, 0.8 }),
        },
      })
    end

    s.when("no block is zoomed", function(w)
      w.test("includes all non-minimized tiled and floating terminals", function()
        local layout = require("neorex.layout")

        local parsed, err = layout.parse_window_terminals({
          raw_json = zoomed_window_json(vim.NIL, vim.NIL),
          editor = editor,
        })

        suite.equal(nil, err)
        suite.equal({
          contains_editor = true,
          terminals = {
            { id = other, title = "shell", label = "right / top · shell" },
            { id = runner, title = "shell", label = "right / bottom · shell" },
            { id = floating_id, title = "shell", label = "float 1 (right) · shell" },
          },
        }, parsed)
      end)
    end)

    s.when("a tiled block is zoomed and focused", function(w)
      w.test("includes only that tiled block and keeps floating terminals visible", function()
        local layout = require("neorex.layout")

        local parsed, err = layout.parse_window_terminals({
          raw_json = zoomed_window_json(runner, runner),
          editor = editor,
        })

        suite.equal(nil, err)
        suite.equal({
          contains_editor = true,
          terminals = {
            { id = runner, title = "shell", label = "right / bottom · shell" },
            { id = floating_id, title = "shell", label = "float 1 (right) · shell" },
          },
        }, parsed)
      end)
    end)

    s.when("a tiled block is zoomed but unfocused", function(w)
      w.test("includes only that tiled block and keeps floating terminals visible", function()
        local layout = require("neorex.layout")

        local parsed, err = layout.parse_window_terminals({
          raw_json = zoomed_window_json(vim.NIL, runner),
          editor = editor,
        })

        suite.equal(nil, err)
        suite.equal({
          contains_editor = true,
          terminals = {
            { id = runner, title = "shell", label = "right / bottom · shell" },
            { id = floating_id, title = "shell", label = "float 1 (right) · shell" },
          },
        }, parsed)
      end)
    end)

    s.when("a floating block is zoomed", function(w)
      w.test("includes only that floating block when no tiled zoom is set", function()
        local layout = require("neorex.layout")

        local parsed, err = layout.parse_window_terminals({
          raw_json = zoomed_window_json(floating_id, vim.NIL),
          editor = editor,
        })

        suite.equal(nil, err)
        suite.equal({
          contains_editor = true,
          terminals = {
            { id = floating_id, title = "shell", label = "float 1 (right) · shell" },
          },
        }, parsed)
      end)

      w.test("includes only that floating block even when a tiled zoom is also set", function()
        local layout = require("neorex.layout")

        local parsed, err = layout.parse_window_terminals({
          raw_json = zoomed_window_json(floating_id, runner),
          editor = editor,
        })

        suite.equal(nil, err)
        suite.equal({
          contains_editor = true,
          terminals = {
            { id = floating_id, title = "shell", label = "float 1 (right) · shell" },
          },
        }, parsed)
      end)
    end)

    s.when("the window payload is malformed", function(w)
      local invalid_windows = {
        { name = "rejects broken JSON", raw = "not json" },
        { name = "rejects a non-table root", raw = "42" },
        { name = "rejects a missing layers field", raw = "{}" },
        { name = "rejects a non-list layers field", raw = '{"layers":{"a":1}}' },
        { name = "rejects a non-table layer", raw = '{"layers":[false]}' },
        {
          name = "rejects an invalid zoomed_block_id",
          raw = vim.json.encode({ zoomed_block_id = "bad-id", layers = {} }),
        },
        {
          name = "rejects an invalid tiled_zoomed_block_id",
          raw = vim.json.encode({ tiled_zoomed_block_id = "bad-id", layers = {} }),
        },
        {
          name = "rejects an invalid block ID in layout",
          raw = vim.json.encode({
            layers = { tiled_layer({ terminal_block(editor) }, { block_id = "bad-id" }) },
          }),
        },
        {
          name = "rejects an invalid block ID in layer blocks",
          raw = vim.json.encode({
            layers = {
              tiled_layer({ terminal_block(editor), terminal_block("bad-id") }, { block_id = editor }),
            },
          }),
        },
        {
          name = "rejects a non-table block entry",
          raw = vim.json.encode({
            layers = { tiled_layer({ "bad" }, { block_id = editor }) },
          }),
        },
        {
          name = "rejects a missing layout on a visible layer",
          raw = vim.json.encode({
            layers = { { kind = "tiled", blocks = { terminal_block(editor) } } },
          }),
        },
        {
          name = "rejects a missing split direction",
          raw = vim.json.encode({
            layers = {
              tiled_layer({ terminal_block(editor), terminal_block(runner) }, {
                split = { before = { block_id = editor }, after = { block_id = runner } },
              }),
            },
          }),
        },
        {
          name = "rejects a malformed split child",
          raw = vim.json.encode({
            layers = {
              tiled_layer({ terminal_block(editor) }, {
                split = { direction = "horizontal", before = { block_id = editor }, after = "bad" },
              }),
            },
          }),
        },
        {
          name = "rejects missing floating bounds on a visible layer",
          raw = vim.json.encode({
            layers = { floating_layer({ terminal_block(runner) }, { block_id = runner }, nil) },
          }),
        },
        {
          name = "rejects incomplete floating bounds",
          raw = vim.json.encode({
            layers = { floating_layer({ terminal_block(runner) }, { block_id = runner }, { 0.1, 0.2 }) },
          }),
        },
        {
          name = "rejects non-numeric floating bounds",
          raw = vim.json.encode({
            layers = { floating_layer({ terminal_block(runner) }, { block_id = runner }, { "0.1", 0.2, 0.4, 0.4 }) },
          }),
        },
        {
          name = "rejects a visible terminal missing from layout paths",
          raw = vim.json.encode({
            layers = {
              tiled_layer({ terminal_block(editor), terminal_block(runner) }, { block_id = editor }),
            },
          }),
        },
        {
          name = "rejects a non-string terminal label",
          raw = vim.json.encode({
            layers = {
              tiled_layer({
                terminal_block(editor),
                { block_id = runner, creator_name = "com.superlogical.terminal", label = 123 },
              }, {
                split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = runner } },
              }),
            },
          }),
        },
      }

      for _, case in ipairs(invalid_windows) do
        w.test(case.name, function()
          local layout = require("neorex.layout")

          local parsed, err = layout.parse_window_terminals({ raw_json = case.raw, editor = editor })

          suite.equal(nil, parsed)
          suite.equal("invalid Rex window", err)
        end)
      end
    end)
  end)

  root.describe("parse_terminal_process", function(s)
    s.test("parses a running terminal without foreground cwd", function()
      local layout = require("neorex.layout")

      local process, err = layout.parse_terminal_process('{"last_exit":null}')

      suite.equal(nil, err)
      suite.equal({ state = "running" }, process)
    end)

    s.test("parses a running terminal with foreground cwd and escapes control characters", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({ last_exit = vim.NIL, foreground = { cwd = "/work/\nproj" } })

      local process, err = layout.parse_terminal_process(raw)

      suite.equal(nil, err)
      suite.equal({ state = "running", cwd = "/work/^@proj" }, process)
    end)

    s.test("omits an empty foreground cwd on a running terminal", function()
      local layout = require("neorex.layout")

      local process, err = layout.parse_terminal_process('{"last_exit":null,"foreground":{"cwd":""}}')

      suite.equal(nil, err)
      suite.equal({ state = "running" }, process)
    end)

    for _, exit_code in ipairs({ 0, 130 }) do
      s.test("parses an exited terminal with exit code " .. exit_code, function()
        local layout = require("neorex.layout")
        local raw = vim.json.encode({ last_exit = { exit_code = exit_code } })

        local process, err = layout.parse_terminal_process(raw)

        suite.equal(nil, err)
        suite.equal({ state = "exited", exit_code = exit_code }, process)
      end)
    end

    s.when("the terminal process payload is malformed", function(w)
      local invalid_processes = {
        { name = "rejects broken JSON", raw = "bad" },
        { name = "rejects a non-table root", raw = "null" },
        { name = "rejects a missing last_exit field", raw = "{}" },
        { name = "rejects a boolean last_exit", raw = '{"last_exit":false}' },
        { name = "rejects a missing exit_code", raw = '{"last_exit":{}}' },
        { name = "rejects a string exit_code", raw = '{"last_exit":{"exit_code":"0"}}' },
        { name = "rejects a fractional exit_code", raw = '{"last_exit":{"exit_code":1.5}}' },
      }

      for _, case in ipairs(invalid_processes) do
        w.test(case.name, function()
          local layout = require("neorex.layout")

          local process, err = layout.parse_terminal_process(case.raw)

          suite.equal(nil, process)
          suite.equal("invalid Rex terminal process", err)
        end)
      end
    end)
  end)

  root.describe("parse_block_list", function(s)
    s.test("returns a set of valid block IDs", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({ blocks = { { block_id = editor }, { block_id = runner } } })

      local blocks, err = layout.parse_block_list(raw)

      suite.equal(nil, err)
      suite.equal({ [editor] = true, [runner] = true }, blocks)
    end)

    s.test("returns an empty set for an empty block list", function()
      local layout = require("neorex.layout")

      local blocks, err = layout.parse_block_list('{"blocks":[]}')

      suite.equal(nil, err)
      suite.equal({}, blocks)
    end)

    s.when("the block list payload is malformed", function(w)
      local invalid_lists = {
        { name = "rejects broken JSON", raw = "bad json" },
        { name = "rejects a non-table root", raw = "[]" },
        { name = "rejects missing blocks", raw = "{}" },
        { name = "rejects null blocks", raw = '{"blocks":null}' },
        { name = "rejects a non-table block entry", raw = '{"blocks":["x"]}' },
        { name = "rejects an invalid block ID", raw = '{"blocks":[{"block_id":"bad"}]}' },
      }

      for _, case in ipairs(invalid_lists) do
        w.test(case.name, function()
          local layout = require("neorex.layout")

          local blocks, err = layout.parse_block_list(case.raw)

          suite.equal(nil, blocks)
          suite.equal("invalid Rex block list", err)
        end)
      end
    end)
  end)

  root.describe("parse_split_result", function(s)
    s.test("returns the first created block ID", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({ block_ids = { runner, other } })

      local id, err = layout.parse_split_result(raw)

      suite.equal(nil, err)
      suite.equal(runner, id)
    end)

    s.when("the split result payload is malformed", function(w)
      local invalid_results = {
        { name = "rejects broken JSON", raw = "bad" },
        { name = "rejects a non-table root", raw = "123" },
        { name = "rejects missing block_ids", raw = "{}" },
        { name = "rejects an empty block_ids list", raw = '{"block_ids":[]}' },
        { name = "rejects an invalid first block ID", raw = '{"block_ids":["bad"]}' },
      }

      for _, case in ipairs(invalid_results) do
        w.test(case.name, function()
          local layout = require("neorex.layout")

          local id, err = layout.parse_split_result(case.raw)

          suite.equal(nil, id)
          suite.equal("invalid split result", err)
        end)
      end
    end)
  end)

  root.describe("parse_border", function(s)
    local function session_json(layers)
      return vim.json.encode({ windows = { { layers = layers } } })
    end

    s.test("returns split details when the block is on the after side", function()
      local layout = require("neorex.layout")
      local raw = session_json({
        {
          layout = {
            split = {
              direction = "horizontal",
              ratio = 0.6,
              before = { block_id = editor },
              after = { block_id = runner },
            },
          },
        },
      })

      local split, is_before, err = layout.parse_border({ raw_json = raw, block = runner })

      suite.equal(nil, err)
      suite.equal(false, is_before)
      suite.equal({
        direction = "horizontal",
        before_block_id = editor,
        after_block_id = runner,
        ratio = 0.6,
      }, split)
    end)

    s.test("returns split details using the sibling subtree's first block when the block is before", function()
      local layout = require("neorex.layout")
      local raw = session_json({
        {
          layout = {
            split = {
              direction = "vertical",
              ratio = 0.4,
              before = { block_id = runner },
              after = {
                split = {
                  direction = "horizontal",
                  ratio = 0.5,
                  before = { block_id = other },
                  after = { block_id = editor },
                },
              },
            },
          },
        },
      })

      local split, is_before, err = layout.parse_border({ raw_json = raw, block = runner })

      suite.equal(nil, err)
      suite.equal(true, is_before)
      suite.equal({
        direction = "vertical",
        before_block_id = runner,
        after_block_id = other,
        ratio = 0.4,
      }, split)
    end)

    s.test("finds a split nested inside the after subtree and matches uppercase block IDs", function()
      local layout = require("neorex.layout")
      local raw = session_json({
        {
          layout = {
            split = {
              direction = "horizontal",
              ratio = 0.5,
              before = { block_id = editor },
              after = {
                split = {
                  direction = "vertical",
                  ratio = 0.35,
                  before = {
                    split = {
                      direction = "horizontal",
                      ratio = 0.5,
                      before = { block_id = floating_id },
                      after = { block_id = other },
                    },
                  },
                  after = { block_id = runner },
                },
              },
            },
          },
        },
      })

      local split, is_before, err = layout.parse_border({ raw_json = raw, block = "block:" .. runner:sub(7):upper() })

      suite.equal(nil, err)
      suite.equal(false, is_before)
      suite.equal({
        direction = "vertical",
        before_block_id = floating_id,
        after_block_id = runner,
        ratio = 0.35,
      }, split)
    end)

    s.test("skips a window with null layers and finds the split in a later window", function()
      local layout = require("neorex.layout")
      local raw = vim.json.encode({
        windows = {
          { layers = vim.NIL },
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

      local split, is_before, err = layout.parse_border({ raw_json = raw, block = runner })

      suite.equal(nil, err)
      suite.equal(false, is_before)
      suite.equal({
        direction = "horizontal",
        before_block_id = editor,
        after_block_id = runner,
        ratio = 0.5,
      }, split)
    end)

    s.when("the block is not in a visible split", function(w)
      w.test("reports not_found for a single-pane layout", function()
        local layout = require("neorex.layout")
        local raw = session_json({ { layout = { block_id = runner } } })

        local split, is_before, err = layout.parse_border({ raw_json = raw, block = runner })

        suite.equal(nil, split)
        suite.equal(nil, is_before)
        suite.equal("not_found", err)
      end)

      w.test("skips minimized layers and null layouts", function()
        local layout = require("neorex.layout")
        local raw = session_json({
          { layout = vim.NIL },
          {
            state = "minimized",
            layout = {
              split = {
                direction = "horizontal",
                ratio = 0.5,
                before = { block_id = editor },
                after = { block_id = runner },
              },
            },
          },
        })

        local split, is_before, err = layout.parse_border({ raw_json = raw, block = runner })

        suite.equal(nil, split)
        suite.equal(nil, is_before)
        suite.equal("not_found", err)
      end)

      w.test("does not match a nested split node when block is nil", function()
        local layout = require("neorex.layout")
        local raw = session_json({
          {
            layout = {
              split = {
                direction = "horizontal",
                ratio = 0.5,
                before = {
                  split = {
                    direction = "vertical",
                    ratio = 0.5,
                    before = { block_id = editor },
                    after = { block_id = other },
                  },
                },
                after = { block_id = runner },
              },
            },
          },
        })

        local missing_block
        local split, is_before, err = layout.parse_border({ raw_json = raw, block = missing_block })

        suite.equal(nil, split)
        suite.equal(nil, is_before)
        suite.equal("not_found", err)
      end)
    end)

    s.when("the session layout payload is malformed", function(w)
      local invalid_sessions = {
        { name = "rejects broken JSON", raw = "bad" },
        { name = "rejects missing windows", raw = "{}" },
        { name = "rejects a non-table window", raw = '{"windows":[false]}' },
        { name = "rejects missing layers", raw = '{"windows":[{}]}' },
        { name = "rejects a non-table layer", raw = '{"windows":[{"layers":[false]}]}' },
        {
          name = "rejects an empty layout node",
          raw = session_json({ { layout = {} } }),
        },
        {
          name = "rejects a missing ratio",
          raw = session_json({
            {
              layout = {
                split = { direction = "horizontal", before = { block_id = editor }, after = { block_id = runner } },
              },
            },
          }),
        },
        {
          name = "rejects a ratio equal to 0",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = 0,
                  before = { block_id = editor },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects a ratio equal to 1",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = 1,
                  before = { block_id = editor },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects a negative ratio",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = -0.25,
                  before = { block_id = editor },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects a ratio greater than 1",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = 1.25,
                  before = { block_id = editor },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects a non-numeric ratio",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = "0.5",
                  before = { block_id = editor },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects a malformed nested split inside the sibling subtree",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = 0.5,
                  before = { split = "bad" },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects an unknown split direction",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "diagonal",
                  ratio = 0.5,
                  before = { block_id = editor },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects an invalid neighbor block ID",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = 0.5,
                  before = { block_id = "bad-id" },
                  after = { block_id = runner },
                },
              },
            },
          }),
        },
        {
          name = "rejects an invalid target block ID matching a malformed leaf",
          raw = session_json({
            {
              layout = {
                split = {
                  direction = "horizontal",
                  ratio = 0.5,
                  before = { block_id = "bad-id" },
                  after = { block_id = editor },
                },
              },
            },
          }),
          block = "bad-id",
        },
      }

      for _, case in ipairs(invalid_sessions) do
        w.test(case.name, function()
          local layout = require("neorex.layout")

          local split, is_before, err = layout.parse_border({ raw_json = case.raw, block = case.block or runner })

          suite.equal(nil, split)
          suite.equal(nil, is_before)
          suite.equal("invalid", err)
        end)
      end
    end)
  end)

  root.describe("disambiguate_labels", function(s)
    s.test("appends cwd only for duplicate titles with a non-empty cwd and does not mutate inputs", function()
      local layout = require("neorex.layout")
      local input = {
        { id = other, title = "shell", label = "right / top · shell", cwd = "/work/a" },
        { id = runner, title = "shell", label = "right / bottom · shell" },
        { id = minimized_id, title = "shell", label = "float 2 (left) · shell", cwd = "" },
        { id = floating_id, title = "tests", label = "float 1 (right) · tests", cwd = "/work/b" },
      }
      local snapshot = vim.deepcopy(input)

      local output = layout.disambiguate_labels(input)

      suite.equal({
        { id = other, title = "shell", label = "right / top · shell · /work/a", cwd = "/work/a" },
        { id = runner, title = "shell", label = "right / bottom · shell" },
        { id = minimized_id, title = "shell", label = "float 2 (left) · shell", cwd = "" },
        { id = floating_id, title = "tests", label = "float 1 (right) · tests", cwd = "/work/b" },
      }, output)
      suite.equal(snapshot, input)
      assert(output ~= input)
      assert(output[1] ~= input[1])
    end)
  end)
end
