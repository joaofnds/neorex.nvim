# Neorex.nvim

Move between Neovim splits and [Rex](https://www.superlogical.com/rex) panes with the same keys. Rerun a test command, run a one-off, or send a selection to a terminal without leaving the editor.

Inspired by [vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator) and [vim-tmux-runner](https://github.com/christoomey/vim-tmux-runner).

## Install

Tested on macOS with Neovim 0.12.6 and Rex 0.1.0-preview.25.

### vim.pack

```lua
vim.pack.add({ "https://github.com/joaofnds/neorex.nvim" })
```

Use `:Neorex` directly or map the commands from the spec below.

### lazy.nvim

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

## Rex bindings

Pair the Ctrl-H/J/K/L mappings above with [the Rex bindings](examples/rex.lua) in your Rex server’s `init.lua`, then run `rex config reload`. If a macro crosses into Rex, wait for the new pane to get focus before sending the next key.

## Runner

In a Rex pane, `:Neorex runner run` remembers a command. Use `run once` for a one-off, `:Neorex runner send` for the current line, or the `<leader>xl` mapping above for a Visual selection.

Use `:Neorex runner open below`, or let `run` and `send` pick a terminal in the current Rex window. With just one choice, they attach right away. Both press Enter, so start with an empty shell prompt. If your runner closes, use `attach` or `open` before sending again.

`:Neorex` has Tab completion. For Lua, see [`require("neorex")`](lua/neorex.lua).

## Development

Run `mise install` and `mise run check`. Use `mise run live` to test with a private Rex server.

## License

Copyright © 2026 João Fernandes. Licensed under the [Apache License, Version 2.0](LICENSE).
