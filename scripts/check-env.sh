#!/bin/sh
set -eu

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
unset VIM VIMRUNTIME NVIM NVIM_APPNAME NVIM_LOG_FILE
export XDG_CONFIG_HOME="$scratch/config" XDG_DATA_HOME="$scratch/data"
export XDG_CACHE_HOME="$scratch/cache" XDG_STATE_HOME="$scratch/state"
export XDG_RUNTIME_DIR="$scratch" XDG_CONFIG_DIRS="$scratch/system-config" XDG_DATA_DIRS="$scratch/system-data"
export NEOREX_CHECKOUT="$PWD"

export REX_BIN_DIR="$PWD/tests/bin" PATH="$PWD/tests/bin:$PATH"
export REX_BLOCK="block:00000000-0000-0000-0000-000000000001" REX_SERVER="unix://$scratch/server.sock"
export NEOREX_CALLS="$scratch/calls" NEOREX_PAYLOAD="$scratch/payload"

"$@"
