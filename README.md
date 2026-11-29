# Neorex.nvim

Navigate between Neovim windows and [Rex](https://www.superlogical.com/rex) panes with the same keys. Send a command or Visual selection to a Rex terminal without leaving the editor. Inspired by [vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator) and [vim-tmux-runner](https://github.com/christoomey/vim-tmux-runner).

## Installation

Tested on macOS with Neovim 0.12.6 and Rex 0.1.0-preview.25.

Add this to your `init.lua` to install with Neovim's package manager.

```lua
vim.pack.add({ "https://github.com/joaofnds/neorex.nvim" })
```

Use `:Neorex` directly or bind its commands with `vim.keymap.set`.

The lazy.nvim example maps every command. Runner keys share the `<leader>x` prefix.

```lua
return {
  "joaofnds/neorex.nvim",
  cmd = "Neorex",
  keys = {
    { "<C-h>", "<cmd>Neorex focus left<cr>" },
    { "<C-j>", "<cmd>Neorex focus down<cr>" },
    { "<C-k>", "<cmd>Neorex focus up<cr>" },
    { "<C-l>", "<cmd>Neorex focus right<cr>" },
    { "<C-\\>", "<cmd>Neorex focus back<cr>" },

    { "<leader>xa", "<cmd>Neorex runner attach<cr>", desc = "Pick Rex runner" },
    { "<leader>x-", "<cmd>Neorex runner open below<cr>", desc = "Open runner below" },
    { "<leader>x=", "<cmd>Neorex runner open right<cr>", desc = "Open runner right" },
    { "<leader>xg", "<cmd>Neorex runner focus<cr>", desc = "Focus Rex runner" },
    { "<leader>xs", "<cmd>Neorex runner resize<cr>", desc = "Resize Rex runner" },
    { "<leader>xh", "<cmd>Neorex runner hide<cr>", desc = "Hide Rex runner" },
    { "<leader>xq", "<cmd>Neorex runner close<cr>", desc = "Close Rex runner" },

    { "<leader>xr", "<cmd>Neorex runner run<cr>", desc = "Run command in Rex" },
    { "<leader>xR", "<cmd>Neorex runner run once<cr>", desc = "Run a one-off command in Rex" },
    { "<leader>xf", "<cmd>Neorex runner forget<cr>", desc = "Forget Rex runner command" },
    { "<leader>xl", "<cmd>Neorex runner send<cr>", mode = { "n", "x" }, desc = "Send to Rex" },
    { "<leader>xc", "<cmd>Neorex runner clear<cr>", desc = "Clear Rex runner screen" },
    { "<leader>xi", "<cmd>Neorex runner interrupt<cr>", desc = "Interrupt Rex runner" },
  },
}
```

## Navigation

Ctrl-H/J/K/L need mappings in Neovim and Rex. Add [the Rex bindings](examples/rex.lua) to the server’s `init.lua`, replacing any bindings for those keys, then run `rex config reload`. Rex forwards the keys when Neovim is the foreground process. From a shell, Rex moves focus itself.

On macOS, the default Option-Command-Arrows switch Rex panes directly. An alias like `alias v=nvim` works with the Rex bindings. If you renamed the executable itself, add its basename to `editor_names`. Over SSH, the local Rex server sees the SSH client. [Rex shortcut resolution](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts)

| Command | Behavior |
| --- | --- |
| `:Neorex focus {left\|down\|up\|right}` | Focus the next Neovim split or Rex pane in that direction. |
| `:Neorex focus back` | Focus the alternate Neovim window if one exists. Otherwise, in Rex, go back in Rex focus history. |

Outside Rex, movement stays inside Neovim. When crossing into Rex, wait for focus to change before sending the next key. Keys queued before the change can still go to Neovim.

## Runner

Use `:Neorex runner attach` to choose a running terminal in the current Rex window, or `:Neorex runner open below` to start one. Tab completes actions after `:Neorex runner`.

When a command needs to choose a runner, Neorex attaches immediately if there’s one eligible terminal. With several, the picker shows their positions and labels. For duplicate labels it also shows the working directory when Rex reports it. On selection, Neorex checks that the chosen pane is still visible in that window and the terminal is running.

| Command | Behavior |
| --- | --- |
| `:Neorex runner attach` | Choose a runner. Canceling the picker keeps the current runner. |
| `:Neorex runner open {below\|right}` | Open a terminal beside Neovim or place the current runner there. |
| `:Neorex runner run` | Pick a runner if needed. Prompt for a command on first use, then repeat it. |
| `:Neorex runner run once` | Pick a runner if needed and prompt for a one-off. Keep the remembered command. |
| `:Neorex runner forget` | Clear the remembered command. |
| `:Neorex runner send` | Pick a runner if needed and send the current line or exact Visual selection. |
| `:Neorex runner clear` | Clear the attached terminal's screen and scrollback, keeping its current line. Has no effect in a full-screen program. |
| `:Neorex runner focus` | Focus the runner pane. |
| `:Neorex runner hide` | Take the runner out of the layout and keep it running. Use `open` to show it again. |
| `:Neorex runner close` | Close the runner terminal. |
| `:Neorex runner resize` | Set the runner’s share of its current split to a percentage. |
| `:Neorex runner interrupt` | Send Ctrl-C to the runner. |

`run` and `send` paste at the terminal cursor and press Enter without changing focus. Start with a ready, empty shell prompt. Each Neovim instance remembers its runner. After it closes, `run` and `send` require you to `open` a new runner or `attach` an existing terminal.

If Rex did not confirm an `open`, look for the new terminal. Use `attach` if it appeared. Neorex asks before opening another.

When `open` moves a runner that held focus in another Rex window, Rex keeps focus on the runner.

## Lua API

The functions on `require("neorex")` return `nil, message` for invalid input and Rex errors. Errors in a custom picker or attachment callback propagate to its caller.

| Function | Behavior |
| --- | --- |
| `navigate(direction)` | Accepts `"left"`, `"down"`, `"up"`, or `"right"`. Returns `true` when Neovim accepts the window command or Rex accepts the focus request, even at the outer Rex edge. Returns `false` at an editor edge outside Rex. |
| `attach([on_attach])` | Attaches the only eligible terminal or opens the picker for several. The optional callback receives the block ID after attachment. Canceling or selecting an unavailable terminal skips the callback. Returns `true` after immediate attachment or after `vim.ui.select` returns, which can be before the choice arrives. |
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
