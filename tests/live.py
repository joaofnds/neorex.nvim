"""Exercise the real key dispatcher and terminal writer on a private Rex server."""

import json
import os
import re
import shlex
import shutil
import statistics
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
REX = os.environ.get("REX_CLI") or shutil.which("rex")
NVIM = shutil.which("nvim")


def wait_for(read, expected):
    deadline = time.monotonic() + 4
    while True:
        value = read()
        if value == expected:
            return
        if time.monotonic() >= deadline:
            raise AssertionError(f"expected {expected!r}, last observed {value!r}")
        time.sleep(0.02)


SIDE_BY_SIDE = 'vim.cmd("rightbelow vsplit")\nvim.cmd.wincmd("h")'
STACKED = 'vim.cmd("belowright split")\nvim.cmd.wincmd("k")'

NAVIGATION = """
local notify = vim.notify
vim.notify = function(message, level, ...)
  if level and level >= vim.log.levels.WARN then vim.g.navigation_diagnostic = message end
  return notify(message, level, ...)
end
vim.g.entries = 0
vim.api.nvim_create_autocmd("WinEnter", { callback = function() vim.g.entries = vim.g.entries + 1 end })
vim.g.checkpoint = { 0, 0, 0 }
vim.keymap.set("n", "<F12>", function()
  vim.g.checkpoint = {
    vim.g.checkpoint[1] + 1, vim.api.nvim_get_current_win(), vim.g.entries,
    vim.g.navigation_diagnostic or "", vim.v.errmsg,
  }
end)
vim.cmd.runtime("plugin/neorex.lua")
dofile(vim.env.NEOREX_CHECKOUT .. "/tests/mappings.lua")
"""

RUNNER = """
vim.keymap.set("n", "A", function() assert(require("neorex").attach()) end)
vim.keymap.set("x", "Q", function() assert(require("neorex").send_selection()); vim.g.selection_sent = true end)
"""


def stop_server(server):
    server.terminate()
    try:
        server.wait(timeout=5)
    except subprocess.TimeoutExpired:
        server.kill()
        server.wait()


class Position(NamedTuple):
    block: str
    window: int
    entries: int


class Navigation:
    def __init__(self, harness, session_id, source):
        self.harness = harness
        self.session_id = session_id
        self.source = source
        self.checkpoints = 0

    def dispatch(self, keys):
        # One connection per sequence. Do not insert an observation between its keys.
        script = """
local handled = {}
for ch in rex.args.keys:gmatch(".") do
  local key = {key = "key_" .. ch, mods = "ctrl", consumed_mods = "", text = "",
               unshifted_codepoint = string.byte(ch), composing = false, action = "press"}
  local result, err = rex.call("client.key", {session_id = rex.session_id, key = key})
  assert(result, err)
  table.insert(handled, result.handled)
end
return handled
"""
        return json.loads(
            self.harness.rex(
                "do", "-s", self.session_id, "--json", "-e", script, "keys=" + keys
            )
        )

    def position_after_input(self):
        # Target the editor even after Rex has focused the shell. An RPC read alone
        # can overtake keys in the editor's PTY.
        self.checkpoints += 1
        self.harness.rex("send-key", "-s", "probe", "-b", self.source, "f12")
        wait_for(lambda: int(self.harness.editor("g:checkpoint[0]")), self.checkpoints)
        _, window, entries, diagnostic, error = json.loads(
            self.harness.editor("json_encode(g:checkpoint)")
        )
        self.harness.assertEqual(
            (diagnostic, error), ("", ""), "Neovim navigation diagnostics"
        )
        return Position(self.harness.focus(), window, entries)

    def move(self, key, handled, block, window, entries):
        self.harness.assertEqual(self.dispatch(key), [handled], f"Ctrl-{key} routing")
        self.harness.assertEqual(
            self.position_after_input(),
            Position(block, window, entries),
            f"after Ctrl-{key}",
        )


class RexHarness(unittest.TestCase):
    def setUp(self):
        if not REX or not NVIM:
            self.fail("Set REX_CLI to the rex executable and put nvim on PATH.")
        self.directory = Path(
            self.enterContext(tempfile.TemporaryDirectory(prefix="neorex-", dir="/tmp"))
        )
        socket = self.directory / "server.sock"
        self.endpoint = "unix://" + str(socket)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("REX_")}
        for name in ("VIM", "VIMRUNTIME", "NVIM", "NVIM_APPNAME", "NVIM_LOG_FILE"):
            self.env.pop(name, None)
        self.env.update(REX_SERVER=self.endpoint, NEOREX_CHECKOUT=str(ROOT))
        for name in ("CONFIG", "CACHE", "DATA", "STATE"):
            self.env["XDG_" + name + "_HOME"] = str(self.directory / name.lower())
        self.env.update(
            HOME=str(self.directory),
            ENV="/dev/null",
            BASH_ENV="/dev/null",
            HISTFILE="/dev/null",
        )
        self.env["XDG_CONFIG_DIRS"] = str(self.directory / "system-config")
        self.env["XDG_DATA_DIRS"] = str(self.directory / "system-data")
        self.env["XDG_RUNTIME_DIR"] = str(self.directory)
        log = self.enterContext((self.directory / "server.log").open("w"))
        server = subprocess.Popen(
            [
                REX,
                "server",
                "run",
                "--listen",
                self.endpoint,
                "--restore=false",
                "--state-dir",
                str(self.directory / "rex-state"),
                "--config",
                str(ROOT / "examples/rex.lua"),
            ],
            env=self.env,
            stdout=log,
            stderr=log,
        )
        self.addCleanup(stop_server, server)
        wait_for(socket.is_socket, True)

    def rex(self, *args):
        return subprocess.check_output(
            [REX, "--autostart=false", "-S", self.endpoint, *args],
            text=True,
            timeout=5,
            env=self.env,
        )

    def editor(self, expr):
        return subprocess.check_output(
            [
                NVIM,
                "--server",
                str(self.directory / "editor.sock"),
                "--remote-expr",
                expr,
            ],
            text=True,
            timeout=4,
            env=self.env,
        ).strip()

    def lua(self, expression, argument):
        expression = expression.replace("'", "''")
        payload = json.dumps(argument).replace("'", "''")
        return self.editor(f"luaeval('{expression}', json_decode('{payload}'))")

    def send(self, **command):
        result = self.lua(
            '(function() local ok, err = require("neorex").send(_A); '
            "return vim.json.encode({accepted=ok, error=err}) end)()",
            command,
        )
        return json.loads(result)

    def assert_rejected(self, response):
        self.assertEqual(set(response), {"error"})
        self.assertIsInstance(response["error"], str)
        self.assertTrue(response["error"])

    def call(self, method, **args):
        return json.loads(
            self.rex("api", "call", "-s", "probe", method, json.dumps(args))
        )

    def focus(self):
        view = self.call("session.view")
        return next(
            window["focused_block_id"]
            for window in view["windows"]
            if window["window_id"] == view["active_window_id"]
        )

    def editor_and_shell(self, config, shell_side="right"):
        address = self.directory / "editor.sock"
        init = self.directory / "editor.lua"
        init.write_text(
            "vim.opt.runtimepath:prepend(vim.env.NEOREX_CHECKOUT)\n"
            + config
            + "\nvim.g.probe_ready = true\n"
        )
        wrapped = self.directory / ".nvim-wrapped"
        shutil.copy2(Path(NVIM).resolve(), wrapped)
        editor_link = self.directory / "my-editor"
        editor_link.symlink_to(wrapped)
        runtime = subprocess.check_output(
            [
                NVIM,
                "--clean",
                "-i",
                "NONE",
                "-n",
                "--headless",
                "+lua io.write(vim.env.VIMRUNTIME)",
                "+qa",
            ],
            text=True,
            timeout=4,
            env=self.env,
        )
        session = json.loads(
            self.rex(
                "new",
                "--shell=none",
                "--json",
                "probe",
                "--",
                "env",
                "VIMRUNTIME=" + runtime,
                str(editor_link),
                "--clean",
                "-n",
                "-i",
                "NONE",
                "--listen",
                str(address),
                "-S",
                str(init),
            )
        )
        self.addCleanup(self.rex, "kill", session["session_id"])
        source = session["initial_windows"][0]["block_ids"][0]
        upper_shell = json.loads(
            self.rex(
                "split",
                "-s",
                "probe",
                "--focus=false",
                "--label=shell",
                "--split=" + shell_side,
                "--shell=none",
                "--json",
                "--",
                "/bin/sh",
                "-i",
            )
        )["block_ids"][0]
        wait_for(address.is_socket, True)
        wait_for(lambda: self.editor("exists('g:probe_ready')"), "1")
        return session["session_id"], source, upper_shell

    def filesystem_next_to(self, source):
        return self.call(
            "session.new_split",
            anchor_id=source,
            direction="horizontal",
            side="before",
            layout={"block": {"flavor": "com.superlogical.fs.fs"}},
        )["block_ids"][0]

    def exited_terminal_next_to(self, source):
        exited = json.loads(
            self.rex(
                "split",
                "-b",
                source,
                "--split=left",
                "--keep-open",
                "--shell=none",
                "--json",
                "--",
                "/usr/bin/true",
            )
        )["block_ids"][0]
        wait_for(
            lambda: self.call("com.superlogical.terminal.process", block_id=exited).get(
                "last_exit", {}
            ),
            {"exit_code": 0},
        )
        return exited

    def navigation(self, layout=SIDE_BY_SIDE, shell_side="right", extra=""):
        session_id, source, shell = self.editor_and_shell(
            layout + "\n" + NAVIGATION + extra, shell_side
        )
        return Navigation(self, session_id, source), shell


class NavigationHandoff(RexHarness):
    def test_queued_keys_reach_their_reported_destinations(self):
        nav, shell = self.navigation()
        left = int(self.editor("win_getid()"))
        right = int(self.editor("win_getid(winnr('l'))"))
        self.assertNotEqual(left, right)
        self.assertEqual(nav.dispatch("l"), [False])
        start = Position(nav.source, right, 1)
        self.assertEqual(nav.position_after_input(), start)

        handled = nav.dispatch("lh")
        finish = nav.position_after_input()
        previous = self.call("focus_history.reverse").get("block_id")

        if handled == [False, False]:
            self.assertEqual((finish, previous), (Position(shell, left, 2), nav.source))
            print(
                "Private Rex forwarded both queued keys. Neovim moved left and Rex focused the shell."
            )
        else:
            self.assertEqual(handled, [False, True])
            self.assertEqual((finish, previous), (start, shell))
            print(
                "Private Rex handled the queued return key after the shell gained focus."
            )

    def test_grid_navigation_returns_to_the_same_window_after_shell_focus(self):
        nav, shell = self.navigation("""
vim.cmd("rightbelow vsplit")
vim.cmd("belowright split")
vim.cmd.wincmd("h")
vim.cmd("belowright split")
vim.cmd.wincmd("k")
""")
        windows = json.loads(
            self.editor(
                "json_encode(map(getwininfo(), {_, w -> [w.winrow, w.wincol, w.winid]}))"
            )
        )
        top_left, top_right, bottom_left, bottom_right = [w[2] for w in sorted(windows)]
        self.assertEqual(nav.position_after_input(), Position(nav.source, top_left, 0))
        nav.move("l", False, nav.source, top_right, 1)
        nav.move("l", False, shell, top_right, 1)
        nav.move("h", True, nav.source, top_right, 1)
        nav.move("j", False, nav.source, bottom_right, 2)
        nav.move("h", False, nav.source, bottom_left, 3)
        nav.move("k", False, nav.source, top_left, 4)


class RexWorkflows(RexHarness):
    def test_keys_cross_editor_and_rex_panes(self):
        nav, shell = self.navigation()
        ready = self.directory / "reading"
        received = self.directory / "shell-input"
        reader = (
            f"stty raw -echo && touch {shlex.quote(str(ready))} && IFS= read -r keys && "
            f'printf %s "$keys" > {shlex.quote(str(received))}; stty sane\r'
        )
        self.rex("send", "-s", "probe", "-b", shell, reader)
        wait_for(ready.is_file, True)
        left = int(self.editor("win_getid()"))
        right = int(self.editor("win_getid(winnr('l'))"))
        self.assertNotEqual(left, right)
        self.assertEqual(nav.position_after_input(), Position(nav.source, left, 0))

        nav.move("l", False, nav.source, right, 1)
        nav.move("l", False, shell, right, 1)
        nav.move("l", True, shell, right, 1)
        nav.move("h", True, nav.source, right, 1)
        nav.move("h", False, nav.source, left, 2)
        self.rex("send", "-s", "probe", "-b", shell, "end\n")
        wait_for(received.is_file, True)
        wait_for(received.read_bytes, b"end")

        filesystem = self.filesystem_next_to(nav.source)
        nav.move("h", False, filesystem, left, 2)
        nav.move("l", True, nav.source, left, 2)
        self.rex("block", "close", "-s", "probe", filesystem)

        exited = self.exited_terminal_next_to(nav.source)
        self.assertEqual(self.focus(), exited)
        nav.move("l", True, nav.source, left, 2)

    def test_vertical_keys_cross_into_the_shell_below_and_back(self):
        nav, shell = self.navigation(STACKED, "below")
        top = int(self.editor("win_getid()"))
        bottom = int(self.editor("win_getid(winnr('j'))"))
        self.assertNotEqual(top, bottom)
        nav.move("j", False, nav.source, bottom, 1)
        nav.move("j", False, shell, bottom, 1)
        nav.move("k", True, nav.source, bottom, 1)
        nav.move("k", False, nav.source, top, 2)

    def test_vertical_keys_cross_into_the_shell_above_and_back(self):
        nav, shell = self.navigation(STACKED, "above")
        top = int(self.editor("win_getid()"))
        nav.move("k", False, shell, top, 0)
        nav.move("j", True, nav.source, top, 0)

    def test_observer_detects_a_return_key_delivered_to_the_busy_editor(self):
        nav, shell = self.navigation(
            extra="""
vim.keymap.set("n", "<F11>", function()
  vim.fn.writefile({}, vim.env.HOME .. "/holding")
  vim.g.released = vim.wait(10000, function()
    return vim.uv.fs_stat(vim.env.HOME .. "/release") ~= nil
  end, 10, true)
end)
"""
        )
        left = int(self.editor("win_getid()"))
        self.assertEqual(nav.dispatch("l"), [False])
        before = nav.position_after_input()
        self.assertEqual(before.entries, 1)

        self.rex("send-key", "-s", "probe", "-b", nav.source, "f11")
        try:
            wait_for((self.directory / "holding").exists, True)
            self.assertEqual(nav.dispatch("l"), [False])
            # Deliberately deliver the return key to the wrong recipient.
            self.rex("send-key", "-s", "probe", "-b", nav.source, "ctrl+h")
            self.assertEqual(self.focus(), nav.source)
        finally:
            (self.directory / "release").touch()

        self.assertEqual(nav.position_after_input(), Position(shell, left, 2))
        self.assertEqual(self.editor("g:released"), "true")

    def test_repeated_keys_move_inside_the_editor(self):
        nav, _ = self.navigation()
        left = int(self.editor("win_getid()"))
        keys = "lh" * 50
        samples = []
        for batch in range(1, 6):
            start = time.monotonic_ns()
            self.assertEqual(nav.dispatch(keys), [False] * len(keys))
            self.assertEqual(
                nav.position_after_input(),
                Position(nav.source, left, batch * len(keys)),
            )
            samples.append((time.monotonic_ns() - start) / 1e6 / len(keys))
        print(
            f"5 x 100 host-routed keys, median {statistics.median(samples):.3f} ms/key"
        )

    def picker_rows(self, source):
        screen = self.rex("capture", "-s", "probe", "-b", source)
        return re.findall(r"^\s*(\d+):\s*([^\n]+)", screen, re.MULTILINE)

    def test_runner_survives_a_choice_that_exits_while_the_picker_is_open(self):
        _, source, runner = self.editor_and_shell("""
vim.keymap.set("n", "A", function()
  assert(require("neorex").attach(function(id) vim.g.attached = id end))
end)
vim.notify = function(message, level)
  if level == vim.log.levels.WARN then vim.g.warning = message end
end
""")
        self.rex("send-key", "-s", "probe", "-b", source, "shift+a")
        wait_for(lambda: self.editor("get(g:, 'attached', '')"), runner)

        ending = json.loads(
            self.rex(
                "split",
                "-b",
                runner,
                "--keep-open",
                "--focus=false",
                "--label=ending",
                "--shell=none",
                "--json",
                "--",
                "/bin/sh",
                "-i",
            )
        )["block_ids"][0]
        self.rex("send-key", "-s", "probe", "-b", source, "shift+a")
        wait_for(lambda: len(self.picker_rows(source)), 2)
        (choice,) = [n for n, label in self.picker_rows(source) if "ending" in label]
        self.rex("send", "-s", "probe", "-b", ending, "exit\r")
        wait_for(
            lambda: self.call("com.superlogical.terminal.process", block_id=ending)[
                "last_exit"
            ],
            {"exit_code": 0},
        )

        self.rex("send-key", "-s", "probe", "-b", source, choice, "enter")
        wait_for(
            lambda: self.editor("get(g:, 'warning', '')"),
            "the Rex terminal's program has exited",
        )
        self.assertEqual(self.editor("g:attached"), runner)
        marker = self.directory / "previous-runner"
        self.assertEqual(
            self.send(text="touch " + shlex.quote(str(marker))), {"accepted": True}
        )
        wait_for(marker.is_file, True)
        self.assertEqual(self.focus(), source)

    def test_runner_receives_commands_and_selections_without_focus(self):
        _, source, upper_shell = self.editor_and_shell(RUNNER)

        def place():
            return self.editor(
                'string([win_getid(), getcurpos(), mode(), getpos("v"), getreg(nr2char(34))])'
            )

        runner = json.loads(
            self.rex(
                "split",
                "-b",
                upper_shell,
                "--split=below",
                "--focus=false",
                "--label=shell",
                "--shell=none",
                "--json",
                "--",
                "env",
                "NEOREX_PROBE_TARGET=bottom",
                "/bin/sh",
                "-i",
            )
        )["block_ids"][0]
        other_window = json.loads(
            self.rex(
                "window",
                "new",
                "-s",
                "probe",
                "--json",
                "--shell=none",
                "--",
                "/bin/cat",
            )
        )
        self.assertEqual(self.focus(), other_window["block_ids"][0])
        before = place()
        self.rex("send-key", "-s", "probe", "-b", source, "shift+a")

        wait_for(lambda: len(self.picker_rows(source)), 2)
        rows = self.picker_rows(source)
        if not all("shell" in label for _, label in rows):
            raise AssertionError(f"expected two shells in the picker, got {rows!r}")
        (choice,) = [number for number, label in rows if "bottom" in label.lower()]
        self.rex("send-key", "-s", "probe", "-b", source, choice, "enter")
        wait_for(place, before)
        self.assertEqual(self.focus(), other_window["block_ids"][0])
        self.rex("window", "close", "-s", "probe", other_window["window_id"])
        self.assertEqual(self.focus(), source)
        marker = self.directory / "command"
        command = 'printf %s "$NEOREX_PROBE_TARGET" > ' + shlex.quote(str(marker))

        before = place()
        self.assertEqual(self.send(text=command), {"accepted": True})
        wait_for(marker.exists, True)
        wait_for(marker.read_text, "bottom")
        self.assertEqual(place(), before)
        self.assertEqual(self.focus(), source)

        # In raw mode the receiver observes Rex's paste framing and the independent Enter.
        received = self.directory / "received"
        ready = self.directory / "ready"
        selection = ["first", "\tsecond λ"]
        expected = b"\x1b[200~" + "\n".join(selection).encode() + b"\x1b[201~\r!"
        reader = (
            r"stty raw -echo && printf '\033[?2004h' && "
            f"touch {shlex.quote(str(ready))} && dd bs=1 count={len(expected)} "
            f"of={shlex.quote(str(received))} 2>/dev/null; stty sane"
        )
        self.assertEqual(self.send(text=reader), {"accepted": True})
        wait_for(ready.exists, True)
        self.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, _A)", selection)
        self.rex("send-key", "-s", "probe", "-b", source, "g", "g", "shift+v", "j")
        wait_for(lambda: self.editor("mode()"), "V")
        before = place()
        self.rex("send-key", "-s", "probe", "-b", source, "shift+q")
        wait_for(lambda: self.editor("exists('g:selection_sent')"), "1")
        self.rex("send", "-s", "probe", "-b", runner, "!")
        wait_for(received.exists, True)
        wait_for(received.read_bytes, expected)
        self.assertEqual(place(), before)
        self.assertEqual(self.focus(), source)

        sibling_ready = self.directory / "sibling-ready"
        sibling_input = self.directory / "sibling-input"
        self.rex(
            "send",
            "-s",
            "probe",
            "-b",
            upper_shell,
            f"touch {shlex.quote(str(sibling_ready))} && IFS= read -r line && "
            f'printf %s "$line" > {shlex.quote(str(sibling_input))}\r',
        )
        wait_for(sibling_ready.exists, True)
        self.rex("block", "close", "-s", "probe", runner)
        self.rex("block", "rename", "-s", "probe", upper_shell, runner)
        self.assert_rejected(self.send(text="unexpected-input"))

        self.rex("send", "-s", "probe", "-b", upper_shell, "barrier\r")
        wait_for(sibling_input.exists, True)
        wait_for(sibling_input.read_bytes, b"barrier")
        self.assertEqual(self.focus(), source)
        filesystem = self.filesystem_next_to(source)
        self.assert_rejected(self.send(text="probe", block=filesystem))
        exited = self.exited_terminal_next_to(source)
        self.assertEqual(
            self.send(text="probe", block=exited),
            {"error": "the Rex terminal's program has exited"},
        )
        print("Runner command, bracketed selection and closed-target check passed")


class CommandWorkflows(RexHarness):
    def editor_for_commands(self, config=""):
        return self.editor_and_shell('vim.cmd.runtime("plugin/neorex.lua")\n' + config)

    def editor_with_mappings(self):
        return self.editor_for_commands("""
vim.g.mapleader = " "
dofile(vim.env.NEOREX_CHECKOUT .. "/tests/mappings.lua")
""")

    def runner_command(self, action):
        return self.lua("vim.fn.execute(_A)", "Neorex runner " + action)

    def install_rex_fault(self, script):
        shim_dir = self.directory / "fault-bin"
        shim_dir.mkdir()
        shim = shim_dir / "rex"
        shim.write_text(f"""#!/bin/sh
unset REX_BIN_DIR
real_rex={shlex.quote(REX)}
{script}
exec "$real_rex" "$@"
""")
        shim.chmod(0o700)
        self.lua("vim.fn.setenv('REX_BIN_DIR', _A)", str(shim_dir))

    def open_keep_open_shell(self, anchor):
        result = self.rex(
            "split",
            "-b",
            anchor,
            "--focus=false",
            "--keep-open",
            "--shell=none",
            "--json",
            "--",
            "/bin/sh",
            "-i",
        )
        (shell,) = json.loads(result)["block_ids"]
        return shell

    def type_terminal(self, block, text):
        self.rex("send", "-s", "probe", "-b", block, text)

    def press_terminal(self, block, *keys):
        self.rex("send-key", "-s", "probe", "-b", block, *keys)

    def terminal_screen(self, block):
        return self.rex("capture", "-s", "probe", "-b", block)

    def capture_next_terminal_line(self, block):
        ready = self.directory / "terminal-ready"
        captured = self.directory / "terminal-input"
        self.type_terminal(
            block,
            f"touch {shlex.quote(str(ready))} && IFS= read -r line && "
            f'printf %s "$line" > {shlex.quote(str(captured))}\r',
        )
        wait_for(ready.is_file, True)
        return captured

    def start_resize(self, source):
        self.press_terminal(source, "space", "x", "s")
        wait_for(lambda: "Runner size" in self.terminal_screen(source), True)

    def submit_size(self, source, percent):
        self.press_terminal(source, "ctrl+u", *str(percent), "enter")

    def block_placements(self):
        return {
            block["block_id"]: block["placement"]
            for block in self.call("session.list_blocks")["blocks"]
        }

    def split_beside_editor(self):
        window = json.loads(self.rex("window", "inspect", "-s", "probe", "--json"))
        layout = window["layers"][0]["layout"]
        split = layout["split"]["before"]["split"]
        return (
            split["direction"],
            split["before"]["block_id"],
            split["after"]["block_id"],
            split["ratio"],
        )

    def test_run_auto_attaches_the_only_runner(self):
        _, source, _ = self.editor_with_mappings()
        marker = self.directory / "first-run"

        self.press_terminal(source, "space", "x", "r")
        wait_for(lambda: "Runner command:" in self.terminal_screen(source), True)
        self.type_terminal(source, f"touch {shlex.quote(str(marker))}")
        self.press_terminal(source, "enter")

        wait_for(marker.is_file, True)
        self.assertEqual(self.focus(), source)

    def test_send_auto_attaches_the_only_runner_and_keeps_editor_focus(self):
        _, source, _ = self.editor_with_mappings()
        marker = self.directory / "sent-line"
        self.lua("vim.fn.setline(1, _A)", f"touch {shlex.quote(str(marker))}")

        self.press_terminal(source, "space", "x", "l")

        wait_for(marker.is_file, True)
        self.assertEqual(self.focus(), source)

    def test_send_rejects_the_only_terminal_detached_during_discovery(self):
        _, _, shell = self.editor_for_commands()
        captured = self.capture_next_terminal_line(shell)
        detached = shlex.quote(str(self.directory / "detached"))
        target = shlex.quote(json.dumps({"block_id": shell}))
        self.install_rex_fault(f"""
if [ "$7" = com.superlogical.terminal.process ] && [ ! -f {detached} ]; then
  process=$("$real_rex" "$@") || exit "$?"
  "$real_rex" --autostart=false api call -s probe session.detach_block {target} >/dev/null || exit "$?"
  touch {detached}
  printf '%s\\n' "$process"
  exit
fi
""")
        self.lua("vim.fn.setline(1, _A)", "unexpected-input")

        attached, *_ = json.loads(
            self.lua("vim.json.encode({pcall(vim.cmd, _A)})", "Neorex runner send")
        )

        self.assertEqual(self.block_placements()[shell], "detached")
        self.assertFalse(attached)
        self.assert_rejected(self.send(text="unexpected-follow-up"))
        self.type_terminal(shell, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"barrier")

    def test_attach_rejects_the_only_terminal_that_exits_during_discovery(self):
        _, source, sibling = self.editor_for_commands()
        self.call("session.detach_block", block_id=sibling)
        shell = self.open_keep_open_shell(source)
        exited = shlex.quote(str(self.directory / "exited"))
        block = shlex.quote(shell)
        self.install_rex_fault(f"""
if [ "$7" = com.superlogical.terminal.process ] && [ ! -f {exited} ]; then
  process=$("$real_rex" "$@") || exit "$?"
  "$real_rex" --autostart=false send-key -s probe -b {block} e x i t enter || exit "$?"
  "$real_rex" --autostart=false wait -s probe --for 750ms {block} >/dev/null || exit "$?"
  touch {exited}
  printf '%s\\n' "$process"
  exit
fi
""")

        attached, *errors = json.loads(
            self.lua("vim.json.encode({pcall(vim.cmd, _A)})", "Neorex runner attach")
        )

        self.assertEqual(self.block_placements()[shell], "placed")
        self.assertEqual(
            self.call("com.superlogical.terminal.process", block_id=shell)["last_exit"],
            {"exit_code": 0},
        )
        self.assertFalse(attached)
        self.assertIn("program has exited", errors[0])
        self.assertEqual(
            self.send(text="pwd"), {"error": "attach a Rex terminal first"}
        )

    def test_explicit_attach_skips_a_terminal_whose_program_exited(self):
        _, source, runner = self.editor_with_mappings()
        self.exited_terminal_next_to(source)
        self.rex("focus", "-s", "probe", source)
        self.assertEqual(self.focus(), source)
        self.press_terminal(source, "space", "x", "a", "space", "x", "g")

        wait_for(self.focus, runner)

    def test_a_one_off_preserves_the_remembered_command(self):
        _, source, _ = self.editor_with_mappings()
        output = self.directory / "commands"
        destination = shlex.quote(str(output))
        self.runner_command("open below")
        self.press_terminal(source, "space", "x", "r")
        wait_for(lambda: "Runner command:" in self.terminal_screen(source), True)
        self.type_terminal(source, f"echo test >> {destination}")
        self.press_terminal(source, "enter")
        wait_for(output.is_file, True)

        self.press_terminal(source, "space", "x", "shift+r")
        wait_for(lambda: "Run once:" in self.terminal_screen(source), True)
        self.type_terminal(
            source, r"printf '%s\n' 'one  off' escaped\ space | cat >> " + destination
        )
        self.press_terminal(source, "enter")
        wait_for(output.read_text, "test\none  off\nescaped space\n")
        self.press_terminal(source, "space", "x", "r")

        wait_for(output.read_text, "test\none  off\nescaped space\ntest\n")
        self.assertEqual(self.focus(), source)

    def test_clear_removes_runner_output_and_keeps_the_current_line_and_focus(self):
        _, source, runner = self.editor_with_mappings()
        self.runner_command("attach")
        rows = self.call("com.superlogical.terminal.size", block_id=runner)["rows"]
        output = r"scrollback-marker\n" + r"\n" * rows + r"screen-marker\n"
        self.type_terminal(runner, f"printf '{output}'\r")
        wait_for(
            lambda: "screen-marker" in self.terminal_screen(runner).splitlines(),
            True,
        )
        self.assertIn("scrollback-marker", self.terminal_screen(runner).splitlines())
        pending = "printf '%s\\n'"
        self.type_terminal(runner, pending)
        wait_for(lambda: pending in self.terminal_screen(runner), True)

        self.press_terminal(source, "space", "x", "c")

        wait_for(lambda: "scrollback-marker" in self.terminal_screen(runner), False)
        screen = self.terminal_screen(runner)
        self.assertNotIn("screen-marker", screen)
        self.assertIn(pending, screen)
        self.assertEqual(self.focus(), source)
        self.type_terminal(runner, " after-clear-output\r")
        wait_for(
            lambda: "after-clear-output" in self.terminal_screen(runner).splitlines(),
            True,
        )

    def test_focus_goes_to_the_attached_runner(self):
        _, source, runner = self.editor_with_mappings()
        self.runner_command("attach")
        self.assertEqual(self.focus(), source)

        self.press_terminal(source, "space", "x", "g")

        wait_for(self.focus, runner)

    def test_interrupt_stops_the_runner_foreground_process(self):
        _, source, runner = self.editor_with_mappings()
        self.runner_command("attach")

        def foreground():
            process = self.call("com.superlogical.terminal.process", block_id=runner)
            return process.get("foreground") or {}

        shell_pid = foreground()["pid"]
        self.type_terminal(runner, "/bin/sleep 15\r")
        wait_for(lambda: foreground().get("name"), "sleep")

        self.press_terminal(source, "space", "x", "i")

        wait_for(lambda: foreground().get("pid"), shell_pid)
        self.assertEqual(self.focus(), source)

    def test_a_delayed_picker_keeps_a_runner_opened_after_the_picker(self):
        _, source, sibling = self.editor_for_commands("""
vim.ui.select = function(items, _, choose)
  vim.api.nvim_create_user_command("ChooseProbeTerminal", function()
    choose(items[1], 1)
  end, {})
end
""")
        (neighbor,) = self.call(
            "session.new_split",
            anchor_id=sibling,
            direction="vertical",
            side="after",
            layout={"block": {"flavor": "com.superlogical.terminal.shell"}},
        )["block_ids"]
        original = self.block_placements()
        self.assertEqual(set(original), {source, sibling, neighbor})
        self.runner_command("attach")
        self.runner_command("open below")
        (runner,) = self.block_placements().keys() - original.keys()

        self.lua("vim.fn.execute(_A)", "ChooseProbeTerminal")
        self.runner_command("hide")

        self.assertEqual(self.block_placements(), {**original, runner: "detached"})

    def test_send_picker_rejects_a_terminal_detached_after_listing(self):
        _, _, shell = self.editor_for_commands("""
vim.ui.select = function(items, options, choose)
  vim.api.nvim_create_user_command("ChooseProbeTerminal", function()
    for index, item in ipairs(items) do
      if options.format_item(item):find("detaching", 1, true) then
        return choose(item, index)
      end
    end
    error("detaching terminal missing from picker")
  end, {})
end
vim.notify = function(message, level)
  if level == vim.log.levels.WARN then vim.g.warning = message end
end
""")
        (detaching,) = self.call(
            "session.new_split",
            anchor_id=shell,
            direction="vertical",
            side="after",
            layout={"block": {"flavor": "com.superlogical.terminal.shell"}},
        )["block_ids"]
        self.rex("block", "rename", "-s", "probe", detaching, "detaching")
        captured = self.capture_next_terminal_line(detaching)
        self.lua("vim.fn.setline(1, _A)", "unexpected-input")
        self.runner_command("send")
        self.call("session.detach_block", block_id=detaching)

        self.lua("vim.fn.execute(_A)", "ChooseProbeTerminal")

        self.type_terminal(detaching, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"barrier")
        self.assertNotEqual(self.editor("get(g:, 'warning', '')"), "")

    def test_hidden_runner_reopens_and_receives_input_in_the_same_terminal(self):
        _, source, sibling = self.editor_with_mappings()
        self.assertEqual(self.editor("exists(':Neorex')"), "2")
        original = self.block_placements()
        self.assertEqual(set(original), {source, sibling})
        window = self.editor("win_getid()")

        self.press_terminal(source, "space", "x", "-")

        wait_for(lambda: len(self.block_placements().keys() - original.keys()), 1)
        (runner,) = self.block_placements().keys() - original.keys()
        self.assertEqual(self.split_beside_editor(), ("vertical", source, runner, 0.5))
        self.assertEqual(self.focus(), source)

        ready = self.directory / "runner-ready"
        self.type_terminal(
            runner, f"neorex_probe=chosen; touch {shlex.quote(str(ready))}\r"
        )
        wait_for(ready.is_file, True)

        self.press_terminal(source, "space", "x", "h")

        wait_for(self.block_placements, {**original, runner: "detached"})

        self.press_terminal(source, "space", "x", "=")

        wait_for(self.block_placements, {**original, runner: "placed"})
        self.assertEqual(
            self.split_beside_editor(), ("horizontal", source, runner, 0.5)
        )
        marker = self.directory / "runner-command"
        self.lua(
            "vim.fn.setline(1, _A)",
            'printf %s "$neorex_probe" > ' + shlex.quote(str(marker)),
        )

        self.runner_command("send")

        wait_for(marker.is_file, True)
        wait_for(marker.read_text, "chosen")
        self.assertEqual(self.focus(), source)
        self.assertEqual(self.editor("win_getid()"), window)
        self.assertEqual(self.editor("v:errmsg"), "")

    def test_open_replaces_a_selected_terminal_whose_program_exited(self):
        _, source, sibling = self.editor_for_commands()
        self.call("session.detach_block", block_id=sibling)
        runner = self.open_keep_open_shell(source)
        self.runner_command("attach")
        self.runner_command("focus")
        wait_for(self.focus, runner)
        self.rex("focus", "-s", "probe", source)
        self.type_terminal(runner, "exit\r")
        wait_for(
            lambda: self.call("com.superlogical.terminal.process", block_id=runner)[
                "last_exit"
            ],
            {"exit_code": 0},
        )
        original = self.block_placements()

        self.runner_command("open below")

        after = self.block_placements()
        (replacement,) = after.keys() - original.keys()
        self.assertEqual({block: after[block] for block in original}, original)
        captured = self.capture_next_terminal_line(replacement)
        self.assertEqual(self.send(text="recovered"), {"accepted": True})
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"recovered")
        self.assertEqual(self.focus(), source)

    def test_close_removes_only_the_selected_runner(self):
        _, source, _ = self.editor_with_mappings()
        original = self.block_placements()
        self.runner_command("open below")
        self.assertEqual(len(self.block_placements().keys() - original.keys()), 1)

        self.press_terminal(source, "space", "x", "q")

        wait_for(self.block_placements, original)

    def test_send_after_closing_a_runner_requires_explicit_attach(self):
        _, _, sibling = self.editor_for_commands()
        original = self.block_placements()
        self.runner_command("open below")
        captured = self.capture_next_terminal_line(sibling)
        self.runner_command("close")
        self.assertEqual(self.block_placements(), original)
        self.lua("vim.fn.setline(1, _A)", "unexpected-input")

        accepted, *error = json.loads(
            self.lua("vim.json.encode({pcall(vim.cmd, _A)})", "Neorex runner send")
        )

        self.type_terminal(sibling, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"barrier")
        self.assertFalse(accepted)
        self.assertIn(":Neorex runner attach or open", error[0])

        self.runner_command("attach")
        marker = self.directory / "sent-after-attaching"
        self.lua("vim.fn.setline(1, _A)", f"touch {shlex.quote(str(marker))}")
        self.runner_command("send")
        wait_for(marker.is_file, True)

    def test_sending_to_a_closed_runner_keeps_the_other_shell_untouched(self):
        _, source, sibling = self.editor_for_commands("""
vim.keymap.set("n", "Q", "<cmd>Neorex runner send<cr>")
""")
        self.assertEqual(self.editor("exists(':Neorex')"), "2")
        original = self.block_placements()
        self.runner_command("open below")
        (runner,) = self.block_placements().keys() - original.keys()
        input_file = self.capture_next_terminal_line(sibling)
        self.rex("block", "close", "-s", "probe", runner)
        self.rex("block", "rename", "-s", "probe", sibling, runner)
        self.lua("vim.fn.setline(1, _A)", "unexpected-input")
        self.assertEqual(self.editor("v:errmsg"), "")

        self.press_terminal(source, "shift+q")

        wait_for(lambda: "Choose another runner" in self.terminal_screen(source), True)
        self.assertEqual(self.block_placements(), original)
        self.assertEqual(self.focus(), source)
        self.type_terminal(sibling, "barrier\r")
        wait_for(input_file.is_file, True)
        wait_for(input_file.read_bytes, b"barrier")

        self.press_terminal(source, "enter")
        self.runner_command("open below")

        (replacement,) = self.block_placements().keys() - original.keys()
        self.assertNotEqual(replacement, runner)
        self.assertEqual(self.focus(), source)

    def test_resize_changes_the_runner_split_in_another_window(self):
        _, source, _ = self.editor_with_mappings()
        original = self.block_placements()
        self.runner_command("open below")
        (runner,) = self.block_placements().keys() - original.keys()
        other = json.loads(
            self.rex(
                "window",
                "new",
                "-s",
                "probe",
                "--json",
                "--shell=none",
                "--",
                "/bin/sh",
                "-i",
            )
        )
        (anchor,) = other["block_ids"]
        moved = self.call("session.move_block", block_id=runner, anchor_block_id=anchor)
        self.rex("focus", "-s", "probe", source)

        self.start_resize(source)
        self.submit_size(source, 25)

        def current_split():
            window = json.loads(
                self.rex(
                    "window", "inspect", "-s", "probe", other["window_id"], "--json"
                )
            )
            split = window["layers"][0]["layout"]["split"]
            return split["split_id"], split["ratio"], split["after"]["block_id"]

        wait_for(current_split, (moved["created_split_id"], 0.75, runner))
        self.assertEqual(self.focus(), source)

    def test_resize_uses_the_split_at_submission(self):
        _, source, _ = self.editor_with_mappings()
        original = self.block_placements()
        self.runner_command("open below")
        (runner,) = self.block_placements().keys() - original.keys()
        self.start_resize(source)
        created = self.call(
            "session.new_split",
            anchor_id=runner,
            direction="vertical",
            side="after",
            layout={"block": {"flavor": "com.superlogical.terminal.shell"}},
        )
        (neighbor,) = created["block_ids"]

        self.submit_size(source, 35)

        def borders():
            window = json.loads(self.rex("window", "inspect", "-s", "probe", "--json"))
            outer = window["layers"][0]["layout"]["split"]["before"]["split"]
            inner = outer["after"]["split"]
            return (
                outer["ratio"],
                inner["ratio"],
                inner["before"]["block_id"],
                inner["after"]["block_id"],
            )

        wait_for(borders, (0.5, 0.35, runner, neighbor))

    def test_an_unconfirmed_open_can_recover_the_created_runner(self):
        self.editor_for_commands("""
vim.keymap.set("n", "O", "<cmd>Neorex runner open below<cr>")
vim.ui.select = function(items, _, choose)
  for i, item in ipairs(items) do
    if item.label:find("nvim-runner", 1, true) then return choose(item, i) end
  end
  error("runner missing from picker")
end
""")
        self.install_rex_fault("""
if [ "$3" = split ]; then
  "$real_rex" "$@" > /dev/null || exit "$?"
  exit 124
fi
""")
        original = self.block_placements()
        opened, error = json.loads(
            self.lua(
                "vim.json.encode({pcall(vim.cmd, _A)})", "Neorex runner open below"
            )
        )
        self.assertFalse(opened)
        self.assertIn("Rex did not confirm opening the runner", error)
        after = self.block_placements()
        self.assertEqual(len(after.keys() - original.keys()), 1)

        self.lua('vim.api.nvim_feedkeys(vim.keycode(_A), "mx", false)', "O<Esc>")
        self.assertEqual(self.block_placements(), after)
        self.runner_command("attach")
        marker = self.directory / "recovered"
        self.lua("vim.fn.setline(1, _A)", f"touch {shlex.quote(str(marker))}")
        self.runner_command("send")

        wait_for(marker.is_file, True)
        self.assertEqual(self.block_placements(), after)

    def test_open_can_retry_after_rex_fails_to_start(self):
        self.editor_for_commands(
            'vim.keymap.set("n", "O", "<cmd>Neorex runner open below<cr>")'
        )
        original = self.block_placements()
        self.lua(
            "(function() vim.g.rex_bin_dir = vim.env.REX_BIN_DIR; vim.env.REX_BIN_DIR = _A end)()",
            str(self.directory / "missing-bin"),
        )
        opened, reason = json.loads(
            self.lua(
                "vim.json.encode({pcall(vim.cmd, _A)})", "Neorex runner open below"
            )
        )
        self.assertFalse(opened)
        self.assertIn("ENOENT", reason)
        self.assertEqual(self.block_placements(), original)
        self.lua("(function() vim.env.REX_BIN_DIR = vim.g.rex_bin_dir end)()", None)

        self.lua('vim.api.nvim_feedkeys(vim.keycode(_A), "mx", false)', "O<Esc>")

        self.assertEqual(len(self.block_placements().keys() - original.keys()), 1)

    def test_lost_paste_reply_tells_the_user_to_check_the_runner(self):
        _, _, runner = self.editor_for_commands()
        self.install_rex_fault("""
if [ "$7" = "block.event" ]; then
  "$real_rex" "$@" > /dev/null || exit "$?"
  exit 124
fi
""")
        captured = self.capture_next_terminal_line(runner)

        response = self.send(block=runner, text="pending-")

        self.type_terminal(runner, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"pending-barrier")
        self.assert_rejected(response)
        self.assertIn("did not confirm the paste", response["error"])
        self.assertIn("Check the runner", response["error"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
