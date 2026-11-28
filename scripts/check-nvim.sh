#!/bin/sh
set -eu

export NEOREX_CHECK="$1" NEOREX_REPORT="$XDG_RUNTIME_DIR/report.txt"
nvim --clean -i NONE -n --headless --cmd 'set runtimepath^=.' \
  '+autocmd VimEnter * ++once lua vim.schedule(function() local ok, err = pcall(dofile, vim.env.NEOREX_CHECK); if not ok then print(err) end; vim.cmd(ok and "qa!" or "cquit") end)'

# Neovim can quit successfully before the check reaches its final assertion.
if [ ! -s "$NEOREX_REPORT" ]; then
  echo "Neovim exited before $NEOREX_CHECK produced its report." >&2
  exit 1
fi
cat "$NEOREX_REPORT"
