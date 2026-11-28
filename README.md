# Neorex.nvim

Navigate between Neovim windows and [Rex](https://www.superlogical.com/rex) panes with the same keys. Send a command or Visual selection to a Rex terminal without leaving the editor. Inspired by [vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator) and [vim-tmux-runner](https://github.com/christoomey/vim-tmux-runner).

## Installation

Tested on macOS with Neovim 0.12.6 and Rex 0.1.0-preview.25.

Add the checkout to your runtime path.

```lua
vim.opt.runtimepath:prepend(vim.fn.expand("~/code/neorex.nvim"))
```

For lazy.nvim, use the GitHub repository.

```lua
{ "joaofnds/neorex.nvim", lazy = true }
```

The mappings below load Neorex on first use.

## Vim-style navigation

On macOS, Option-Command-Arrows switch Rex panes even when Neovim has another window in that direction. For Ctrl-H/J/K/L to move through both, add the bindings below on each side. [Rex pane shortcuts](https://www.superlogical.com/rex/docs/reference/mac-actions#pane)

**Rex.** Add the bindings and their foreground check from [examples/rex.lua](examples/rex.lua) to the server’s `init.lua`, replacing any existing bindings for those keys. Run `rex config reload`. Rex passes the chord to Neovim when it owns the terminal and moves pane focus itself when you’re in a shell.

**Neovim.** Add these Normal-mode mappings to your `init.lua`.

```lua
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  vim.keymap.set("n", "<C-" .. key .. ">", function()
    local _, err = require("neorex").navigate(direction)
    if err then vim.notify(err, vim.log.levels.WARN) end
  end, { desc = "Move " .. direction })
end
```

If a macro crosses into a Rex pane and immediately returns, wait for Rex to focus the pane before sending the return key. Rex can deliver both queued keys to Neovim while the first focus request is in flight.

Outside Rex, movement stops at the editor edge. If a chord skips an editor window, check the Rex client’s shortcuts first. An alias like `alias v=nvim` needs no configuration. If you renamed the executable itself, add its basename to `editor_names` in the Rex bindings. Over SSH, the local Rex server sees the SSH client. [Rex shortcut resolution](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts)

## Sending commands

Press `<leader>ra` to choose another terminal in the current Rex window. The picker lists terminals by position and label, such as `right / top · shell` and `right / bottom · shell`. It skips minimized panes. Type a number in Neovim’s built-in prompt, or use your configured `vim.ui.select` picker.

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

Use a runner with a ready prompt and one active sender. Two editors sending to the same runner at once can combine their commands because Rex receives the paste and Enter separately. Neorex pastes at the terminal cursor and presses Enter. Any command already on the prompt is submitted with the pasted text. The receiving shell or REPL determines how to execute it.

Neorex remembers the runner for this Neovim instance. Canceling the picker keeps the current runner. If the chosen terminal has closed or its program has exited, the picker warns and keeps the previous runner. Sending to a runner that has since closed or exited returns an error. Use `<leader>ra` to choose its replacement.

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

`mise run live` exercises both workflows using the example bindings on a private Rex server. Set `REX_CLI` if the executable is outside `PATH`. Run `mise run probe:burst` for just the navigation handoff checks. Once the shell has focus, Ctrl-H must return to the same editor window. When Ctrl-L and Ctrl-H are queued together, the probe checks Rex’s routing replies against the focused pane, focus history and editor movement. The [foundation study](STUDY.md) also records a separate run through the Mac app.

## License

Copyright © 2026 João Fernandes. Licensed under the [Apache License, Version 2.0](LICENSE).
