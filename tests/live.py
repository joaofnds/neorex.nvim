"""Exercise the real key dispatcher and terminal writer on a private Rex server."""

import functools
import json
import os
import re
import shlex
import shutil
import statistics
import subprocess
import sys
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
        time.sleep(0.005)


@functools.cache
def nvim_runtime():
    env = {k: v for k, v in os.environ.items() if not k.startswith("REX_")}
    for name in ("VIM", "VIMRUNTIME", "NVIM", "NVIM_APPNAME", "NVIM_LOG_FILE"):
        env.pop(name, None)
    return subprocess.check_output(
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
        stdin=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        timeout=4,
        env=env,
    )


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

REX_FAULT_SHIM = """#!{python}
import os
import subprocess
import sys

REAL_REX = {real_rex!r}
TARGET_COMMAND = {command!r}
TARGET_API_METHOD = {api_method!r}
EXIT_CODE = {exit_code!r}
VALUE_FLAGS = {{
    "-S",
    "--server",
    "-C",
    "--client",
    "--timeout",
    "--color",
    "-s",
    "--session",
    "-b",
    "--block",
}}


def parse_invocation(args):
    index = 0
    positionals = []
    while index < len(args):
        arg = args[index]
        if arg == "--":
            positionals.extend(args[index + 1 :])
            break
        if arg in VALUE_FLAGS:
            index += 2
            continue
        if arg.startswith("-") and arg != "-":
            index += 1
            continue
        positionals.append(arg)
        index += 1

    subcommand = positionals[0] if positionals else None
    method = (
        positionals[2]
        if len(positionals) >= 3 and positionals[0] == "api" and positionals[1] == "call"
        else None
    )
    return subcommand, method


args = sys.argv[1:]
subcommand, method = parse_invocation(args)
matched = True
if TARGET_COMMAND is not None:
    matched = matched and subcommand == TARGET_COMMAND
if TARGET_API_METHOD is not None:
    matched = matched and method == TARGET_API_METHOD

env = dict(os.environ)
env.pop("REX_BIN_DIR", None)
if matched:
    result = subprocess.run([REAL_REX, *args], env=env, stdout=subprocess.DEVNULL)
    sys.exit(result.returncode if result.returncode != 0 else EXIT_CODE)

os.execve(REAL_REX, [REAL_REX, *args], env)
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


def isolated_env(directory, endpoint):
    env = {k: v for k, v in os.environ.items() if not k.startswith("REX_")}
    for name in ("VIM", "VIMRUNTIME", "NVIM", "NVIM_APPNAME", "NVIM_LOG_FILE"):
        env.pop(name, None)
    env.update(REX_SERVER=endpoint, NEOREX_CHECKOUT=str(ROOT))
    for name in ("CONFIG", "CACHE", "DATA", "STATE"):
        env["XDG_" + name + "_HOME"] = str(directory / name.lower())
    env.update(
        HOME=str(directory),
        ENV="/dev/null",
        BASH_ENV="/dev/null",
        HISTFILE="/dev/null",
    )
    env["XDG_CONFIG_DIRS"] = str(directory / "system-config")
    env["XDG_DATA_DIRS"] = str(directory / "system-data")
    env["XDG_RUNTIME_DIR"] = str(directory)
    return env


class RexHarness(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not REX or not NVIM:
            raise AssertionError(
                "Set REX_CLI to the rex executable and put nvim on PATH."
            )
        cls._server_temp = tempfile.TemporaryDirectory(prefix="neorex-", dir="/tmp")
        cls.addClassCleanup(cls._server_temp.cleanup)
        cls.server_directory = Path(cls._server_temp.name)
        socket = cls.server_directory / "server.sock"
        cls.endpoint = "unix://" + str(socket)
        server_env = isolated_env(cls.server_directory, cls.endpoint)
        log = (cls.server_directory / "server.log").open("w")
        cls.addClassCleanup(log.close)
        server = subprocess.Popen(
            [
                REX,
                "server",
                "run",
                "--listen",
                cls.endpoint,
                "--restore=false",
                "--state-dir",
                str(cls.server_directory / "rex-state"),
                "--config",
                str(ROOT / "examples/rex.lua"),
            ],
            env=server_env,
            stdout=log,
            stderr=log,
        )
        cls.addClassCleanup(stop_server, server)
        wrapped = cls.server_directory / ".nvim-wrapped"
        shutil.copy2(Path(NVIM).resolve(), wrapped)
        cls.editor_link = cls.server_directory / "my-editor"
        cls.editor_link.symlink_to(wrapped)
        wait_for(socket.is_socket, True)

    def setUp(self):
        self.directory = Path(
            self.enterContext(tempfile.TemporaryDirectory(prefix="neorex-", dir="/tmp"))
        )
        self.env = isolated_env(self.directory, self.endpoint)

    def close_session(self, session_id, editor_socket=None):
        if editor_socket is not None and editor_socket.is_socket():
            try:
                subprocess.run(
                    [
                        NVIM,
                        "--server",
                        str(editor_socket),
                        "--remote-expr",
                        'luaeval("vim.schedule(function() vim.cmd([[qa!]]) end)")',
                    ],
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    timeout=0.5,
                    env=self.env,
                    check=False,
                )
            except (OSError, subprocess.SubprocessError):
                pass
        result = self.run_rex("kill", session_id)
        if result.returncode not in (0, 3):
            raise subprocess.CalledProcessError(
                result.returncode, result.args, result.stdout, result.stderr
            )

    def rex(self, *args):
        return subprocess.check_output(
            [REX, "--autostart=false", "-S", self.endpoint, *args],
            text=True,
            timeout=5,
            env=self.env,
        )

    def run_rex(self, *args, endpoint=None):
        return subprocess.run(
            [REX, "--autostart=false", "-S", endpoint or self.endpoint, *args],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=5,
            env=self.env,
            check=False,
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
            stdin=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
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
        env_args = [
            f"{key}={self.env[key]}"
            for key in (
                "HOME",
                "XDG_CONFIG_HOME",
                "XDG_CACHE_HOME",
                "XDG_DATA_HOME",
                "XDG_STATE_HOME",
                "XDG_RUNTIME_DIR",
            )
        ]
        session = json.loads(
            self.rex(
                "new",
                "--shell=none",
                "--json",
                "probe",
                "--",
                "env",
                "VIMRUNTIME=" + nvim_runtime(),
                *env_args,
                str(self.editor_link),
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
        self.addCleanup(self.close_session, session["session_id"], address)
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

    def editor_for_commands(self, config=""):
        return self.editor_and_shell('vim.cmd.runtime("plugin/neorex.lua")\n' + config)

    def editor_with_named_picker(self, label, command="ChooseNamedTerminal"):
        return self.editor_for_commands(f"""
vim.ui.select = function(items, options, choose)
  vim.api.nvim_create_user_command({json.dumps(command)}, function()
    for index, item in ipairs(items) do
      if options.format_item(item):find({json.dumps(label)}, 1, true) then
        return choose(item, index)
      end
    end
    error({json.dumps(label + " missing from picker")})
  end, {{}})
end
vim.notify = function(message, level)
  if level == vim.log.levels.WARN then vim.g.warning = message end
end
""")

    def runner_command(self, action):
        return self.lua("vim.fn.execute(_A)", "Neorex runner " + action)

    def try_runner_command(self, action):
        result = json.loads(
            self.lua("vim.json.encode({pcall(vim.cmd, _A)})", "Neorex runner " + action)
        )
        return bool(result[0]), (result[1] if len(result) > 1 else None)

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

    def open_floating_shell(self):
        (floating,) = self.call(
            "session.new_layer",
            bounds=[0.6, 0.1, 0.4, 0.8],
            layout={"block": {"flavor": "com.superlogical.terminal.shell"}},
        )["block_ids"]
        return floating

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

    def test_focus_back_returns_to_previous_window_then_reverses_rex_focus(self):
        nav, shell = self.navigation()
        left = int(self.editor("win_getid()"))
        right = int(self.editor("win_getid(winnr('l'))"))
        nav.move("l", False, nav.source, right, 1)

        self.rex("send-key", "-s", "probe", "-b", nav.source, "ctrl+\\")
        self.assertEqual(nav.position_after_input(), Position(nav.source, left, 2))

        nav.move("l", False, nav.source, right, 3)
        nav.move("l", False, shell, right, 3)
        nav.move("h", True, nav.source, right, 3)
        self.lua("vim.cmd.only()", None)

        self.rex("send-key", "-s", "probe", "-b", nav.source, "ctrl+\\")
        wait_for(self.focus, shell)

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

        release = self.directory / "release"
        self.addCleanup(release.touch)
        self.rex("send-key", "-s", "probe", "-b", nav.source, "f11")
        wait_for((self.directory / "holding").exists, True)
        self.assertEqual(nav.dispatch("l"), [False])
        # Deliberately deliver the return key to the wrong recipient.
        self.rex("send-key", "-s", "probe", "-b", nav.source, "ctrl+h")
        self.assertEqual(self.focus(), nav.source)
        release.touch()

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
        self.assertTrue(
            all("shell" in label for _, label in rows),
            f"expected two shells in the picker, got {rows!r}",
        )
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
    def editor_with_mappings(self):
        return self.editor_for_commands("""
vim.g.mapleader = " "
dofile(vim.env.NEOREX_CHECKOUT .. "/tests/mappings.lua")
""")

    def _restore_rex_bin_dir(self, original):
        if not (self.directory / "editor.sock").is_socket():
            return
        try:
            if original is None:
                self.lua("(function() vim.env.REX_BIN_DIR = nil end)()", None)
            else:
                self.lua("(function() vim.env.REX_BIN_DIR = _A end)()", original)
        except (OSError, subprocess.SubprocessError):
            pass

    def install_rex_fault(self, *, command=None, api_method=None, exit_code=124):
        if command is None and api_method is None:
            raise ValueError("install_rex_fault requires command or api_method")

        if not getattr(self, "_rex_fault_installed", False):
            original = json.loads(
                self.lua(
                    "vim.json.encode({ value = vim.env.REX_BIN_DIR or vim.NIL })", None
                )
            )["value"]
            self._rex_fault_installed = True
            self.addCleanup(self._restore_rex_bin_dir, original)

        shim_dir = self.directory / "fault-bin"
        shim_dir.mkdir(exist_ok=True)
        shim = shim_dir / "rex"
        shim.write_text(
            REX_FAULT_SHIM.format(
                python=sys.executable,
                real_rex=REX,
                command=command,
                api_method=api_method,
                exit_code=exit_code,
            )
        )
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
        _, _, shell = self.editor_with_named_picker("detaching", "ChooseProbeTerminal")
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

        accepted, error = self.try_runner_command("send")

        self.type_terminal(sibling, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"barrier")
        self.assertFalse(accepted)
        self.assertIn(":Neorex runner attach or open", error)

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
        self.install_rex_fault(command="split")
        original = self.block_placements()

        opened, error = self.try_runner_command("open below")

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

    def test_lost_paste_reply_tells_the_user_to_check_the_runner(self):
        _, _, runner = self.editor_for_commands()
        self.install_rex_fault(api_method="block.event")
        captured = self.capture_next_terminal_line(runner)

        response = self.send(block=runner, text="pending-")

        self.type_terminal(runner, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"pending-barrier")
        self.assert_rejected(response)
        self.assertIn("did not confirm the paste", response["error"])
        self.assertIn("Check the runner", response["error"])


class RexContract(RexHarness):
    def start_probe_session(self):
        session = json.loads(
            self.rex("new", "--shell=none", "--json", "probe", "--", "/bin/sh", "-i")
        )
        self.addCleanup(self.close_session, session["session_id"])
        return session["session_id"]

    def test_tiled_zoom_hides_tiled_siblings_and_leaves_floating_shells_eligible(self):
        _, source, _ = self.editor_for_commands(
            'vim.ui.select = function() error("unexpected picker") end\n'
        )
        floating = self.open_floating_shell()
        captured = self.capture_next_terminal_line(floating)

        self.rex("zoom", "-s", "probe", "-b", source, "--on")
        window = json.loads(self.rex("window", "inspect", "-s", "probe", "--json"))
        self.runner_command("attach")
        response = self.send(text="from-tiled-zoom")

        self.assertEqual(window.get("zoomed_block_id"), source)
        self.assertEqual(window.get("tiled_zoomed_block_id"), source)
        self.assertEqual(response, {"accepted": True})
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"from-tiled-zoom")

    def test_floating_zoom_auto_attaches_the_zoomed_floating_shell(self):
        self.editor_for_commands(
            'vim.ui.select = function() error("unexpected picker") end\n'
        )
        floating = self.open_floating_shell()
        captured = self.capture_next_terminal_line(floating)

        self.rex("zoom", "-s", "probe", "-b", floating, "--on")
        window = json.loads(self.rex("window", "inspect", "-s", "probe", "--json"))
        self.runner_command("attach")
        response = self.send(text="from-floating-zoom")

        self.assertEqual(window.get("zoomed_block_id"), floating)
        self.assertIsNone(window.get("tiled_zoomed_block_id"))
        self.assertEqual(response, {"accepted": True})
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"from-floating-zoom")

    def test_picker_refuses_a_tiled_sibling_hidden_behind_a_floating_zoom(self):
        _, _, sibling = self.editor_with_named_picker(
            "tiled-sibling", "ChooseTiledSibling"
        )
        self.rex("block", "rename", "-s", "probe", sibling, "tiled-sibling")
        floating = self.open_floating_shell()
        captured = self.capture_next_terminal_line(sibling)
        self.lua("vim.fn.setline(1, _A)", "unexpected-input")
        self.runner_command("send")
        self.rex("zoom", "-s", "probe", "-b", floating, "--on")

        self.lua("vim.fn.execute(_A)", "ChooseTiledSibling")

        self.type_terminal(sibling, "barrier\r")
        wait_for(captured.is_file, True)
        wait_for(captured.read_bytes, b"barrier")
        self.assertEqual(
            self.editor("get(g:, 'warning', '')"),
            "the chosen terminal is no longer visible in this Rex window",
        )

    def test_missing_terminal_block_exits_with_code_3(self):
        self.start_probe_session()
        missing = "block:01a10d99-0c06-7795-bf67-798ce4c36a99"

        result = self.run_rex(
            "api",
            "call",
            "-s",
            "probe",
            "com.superlogical.terminal.process",
            json.dumps({"block_id": missing}),
        )

        self.assertEqual(result.returncode, 3)

    def test_server_request_error_exits_with_code_1(self):
        self.start_probe_session()

        result = self.run_rex(
            "api",
            "call",
            "-s",
            "probe",
            "com.superlogical.terminal.process",
            "{}",
        )

        self.assertEqual(result.returncode, 1)


class RexCliContract(unittest.TestCase):
    def setUp(self):
        if not REX:
            self.fail("Set REX_CLI to the rex executable.")
        self.directory = Path(
            self.enterContext(tempfile.TemporaryDirectory(prefix="neorex-", dir="/tmp"))
        )
        self.endpoint = "unix://" + str(self.directory / "missing.sock")
        self.env = isolated_env(self.directory, self.endpoint)

    def run_rex(self, *args):
        return subprocess.run(
            [REX, "--autostart=false", "-S", self.endpoint, *args],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=5,
            env=self.env,
            check=False,
        )

    def test_unknown_cli_flag_exits_with_code_2(self):
        result = self.run_rex("--no-such-flag")

        self.assertEqual(result.returncode, 2)

    def test_unreachable_server_socket_exits_with_code_4(self):
        result = self.run_rex("ls")

        self.assertEqual(result.returncode, 4)


if __name__ == "__main__":
    unittest.main(verbosity=2)
