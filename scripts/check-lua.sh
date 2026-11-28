#!/bin/sh
set -eu

VIMRUNTIME=$(nvim --clean -i NONE -n --headless '+lua io.write(vim.env.VIMRUNTIME)' '+qa!')
export VIMRUNTIME
test -d "$VIMRUNTIME/lua/vim"

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
for workspace in "$PWD" "$PWD/examples"; do
  lua-language-server --check="$workspace" --checklevel=Hint \
    --logpath="$scratch/log" --metapath="$scratch/meta"
done
