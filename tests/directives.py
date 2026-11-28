"""Run the directive checker in a checkout containing representative comments."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECK = Path(__file__).resolve().parents[1] / "scripts/check-directives.py"


class Directives(unittest.TestCase):
    def test_reports_tool_directives_in_comments(self):
        samples = {
            "example.lua": (
                'print("---@diagnostic disable: undefined-global")\n'
                "-- ast-grep-ignore: lua-suppression\n"
                "-- stylua: ignore\n"
                "missing() ---@diagnostic disable-line: undefined-global\n"
                "--[=[@diagnostic disable: undefined-global]=]\n"
                "-- stylua: ignore the following example\n"
                "--- stylua: ignore\n"
                "--[[stylua: ignore]]\n"
                "-- @diagnostic disable: undefined-global\n"
            ),
            "example.py": (
                'print("# fmt: off")\n'
                "value    = 4  # fmt: skip  # units\n"
                "# ruff: isort: off\n"
                "# The manual uses '# fmt: off'.\n"
                "value    = 5  # why # fmt:skip # units\n"
                "# fmt: off # units\n"
                "# why # fmt: off\n"
                "# yapf:disable\n"
                "value    = 6  # fmt: skip because of units\n"
                "import sys  # isort:skip\n"
                "# Remove the isort: skipping wording from the release notes.\n"
                "value = 7  # mentions isort: skip in prose\n"
                "from os import (  # describes isort: skipping\n"
                "    path,  # describes isort: skipping\n"
                ")\n"
                "# ruff: isort:skip_file\n"
                "# isort: split\n"
                "# ruff: isort: split\n"
                "# A comment describing '# isort: split'.\n"
                "# isort:split\n"
            ),
            "rex": "cat <<'END'\n# shellcheck disable=all\nEND\n# shellcheck disable=SC2086\n",
        }
        with tempfile.TemporaryDirectory() as directory:
            for file, source in samples.items():
                (Path(directory) / file).write_text(source)
            result = subprocess.run(
                [sys.executable, "-I", str(CHECK)],
                cwd=directory,
                capture_output=True,
                text=True,
                check=False,
            )
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertCountEqual(
            [
                line.removesuffix(": remove the suppression")
                for line in result.stderr.splitlines()
            ],
            [
                "example.lua:3",
                "example.lua:4",
                "example.lua:5",
                "example.lua:8",
                "example.py:2",
                "example.py:3",
                "example.py:5",
                "example.py:8",
                "example.py:10",
                "example.py:13",
                "example.py:16",
                "example.py:17",
                "example.py:18",
                "rex:4",
            ],
        )


if __name__ == "__main__":
    unittest.main()
