# Neorex.nvim

Navigate between Neovim windows and [Rex](https://www.superlogical.com/rex) panes with the same keys. Send a command or Visual selection to a Rex terminal without leaving the editor. Inspired by [vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator) and [vim-tmux-runner](https://github.com/christoomey/vim-tmux-runner).

## Installation

Tested on macOS with Neovim 0.12.6 and Rex 0.1.0-preview.25.

Add this to your `init.lua` to install with Neovim's package manager.

```lua
vim.pack.add({ "https://github.com/joaofnds/neorex.nvim" })
```

For lazy.nvim, add this spec.

```lua
{ "joaofnds/neorex.nvim", lazy = true }
```

The mappings below load Neorex on first use.

## Vim-style navigation

On macOS, Option-Command-Arrows switch Rex panes even when Neovim has another window in that direction. For Ctrl-H/J/K/L to move through both, add the bindings below on each side. [Rex pane shortcuts](https://www.superlogical.com/rex/docs/reference/mac-actions#pane)

**Rex.** Add the code from [examples/rex.lua](examples/rex.lua) to the server’s `init.lua`, replacing any existing bindings for those keys. Run `rex config reload`. The bindings forward the keys to Neovim when it owns the terminal and move Rex focus directly from a shell.

**Neovim.** Add these Normal-mode mappings to your `init.lua`.

```lua
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  vim.keymap.set("n", "<C-" .. key .. ">", function()
    local _, err = require("neorex").navigate(direction)
    if err then vim.notify(err, vim.log.levels.WARN) end
  end, { desc = "Move " .. direction })
end
```

For macros that cross a pane boundary, wait for Rex focus to change before sending the next key.

Outside Rex, movement stops at the editor edge. If a chord skips an editor window, check the Rex client’s shortcuts first. An alias like `alias v=nvim` needs no configuration. If you renamed the executable itself, add its basename to `editor_names` in the Rex bindings. Over SSH, the local Rex server sees the SSH client. [Rex shortcut resolution](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts)

## Sending commands

Press `<leader>ra` to choose a runner with `vim.ui.select`. The picker skips minimized panes and lists terminals in the current Rex window by position and label, such as `right / bottom · shell`.

```lua
vim.keymap.set("n", "<leader>ra", function()
  local _, err = require("neorex").attach()
  if err then vim.notify(err, vim.log.levels.WARN) end
end, { desc = "Attach Rex runner" })

vim.keymap.set("n", "<leader>rr", function()
  local _, err = require("neorex").send({ text = "pwd" })
  if err then vim.notify(err, vim.log.levels.WARN) end
end, { desc = "Run pwd in Rex" })

vim.keymap.set("x", "<leader>rs", function()
  local _, err = require("neorex").send_selection()
  if err then vim.notify(err, vim.log.levels.WARN) end
end, { desc = "Run selection in Rex" })
```

Start with an empty prompt. Neorex pastes at the terminal cursor and presses Enter, so any text already at the prompt goes with it. Use one sender per runner to keep simultaneous commands from mixing.

Each Neovim instance remembers its runner. Canceling the picker or choosing an unavailable terminal keeps the previous runner. If the runner closes or its program exits, use `<leader>ra` to pick another.

## Lua API

The functions on `require("neorex")` return `nil, message` for invalid input and Rex errors. Errors in a custom picker or attachment callback propagate to its caller.

| Function | Behavior |
| --- | --- |
| `navigate(direction)` | Accepts `"left"`, `"down"`, `"up"`, or `"right"`. Returns `true` when Neovim accepts the window command or Rex accepts the focus request, even at the outer Rex edge. Returns `false` at an editor edge outside Rex. |
| `attach([on_attach])` | Shows the runner picker. The optional callback receives the chosen block ID after Neorex checks that the terminal is available. Canceling or selecting an unavailable terminal skips the callback. Returns `true` after `vim.ui.select` returns, which can be before the choice arrives. |
| `send({ text = command })` | Pastes UTF-8 text and then sends Enter to the attached runner. Returns `true` when Rex accepts both. Pass `block = id` to target a specific block for this call. |
| `send_selection([id])` | Sends the active characterwise, linewise, or blockwise Visual region to the runner or the supplied block ID. A selection containing NUL returns an error. |

`send_selection` reads the selection in place, including partial tabs and virtual spaces. Your registers, Visual marks, and `.` stay intact. With `selection=old`, a characterwise selection sends the literal region even when a yank would expand it to whole lines.

If Rex accepts the paste and Enter fails, check the runner before submitting again. Neorex never retries terminal input.

Call `navigate` while the editor has focus. Rex starts a move from the session’s focused block. Neorex gets the editor’s context from `REX_BLOCK` and `REX_SERVER` and uses `$REX_BIN_DIR/rex` when set, otherwise `rex` on `PATH`.

## Development

Run `mise install`, then `mise run check` for formatting, lint, headless tests, and a navigation profile. Use `mise run format` to apply formatting.

GitHub Actions runs `mise run check` on Linux and macOS for pull requests and pushes to `main`.

`mise run live` tests navigation and sending on a private Rex server. If `rex` is outside `PATH`, set `REX_CLI` to its executable path. `mise run probe:burst` runs just the focus handoff tests.

## License

Copyright © 2026 João Fernandes. Licensed under the [Apache License, Version 2.0](LICENSE).
