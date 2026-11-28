"""Check source comments for directives that disable a project check."""

import ast
import json
import re
import subprocess
import sys
from pathlib import Path

CONFIG = Path(__file__).resolve().parents[1] / "sgconfig.yml"


def lua_suppression(match):
    comment = match["text"]
    long_comment = re.match(r"--\[(=*)\[", comment)
    if long_comment:
        body = comment[long_comment.end() : -2 - len(long_comment[1])]
        annotation = body.lstrip()
    else:
        body = comment[2:]
        annotation = body[1:].lstrip() if body.startswith("-") else ""

    if any(
        line.strip() in ("stylua: ignore", "stylua: ignore start")
        for line in body.splitlines()
    ):
        return True
    return re.match(
        r"@\s*diagnostic\s+disable(?:-line|-next-line)?(?=[\s:]|$)", annotation
    )


# Ruff accepts fmt: skip as a complete segment of a compound comment.
def python_suppression(match):
    comment = match["text"]
    if re.search(
        r"^#[ \t\f]*(?:fmt:[ \t\f]*off|yapf:[ \t\f]*disable)[ \t\f]*$"
        r"|#[ \t\f]*fmt:[ \t\f]*skip[ \t\f]*(?=#|$)"
        r"|^# (?:ruff: )?isort:(?: off| split| ?skip_file)\s*$",
        comment,
    ):
        return True
    if not re.search(r"isort: ?skip", comment):
        return False
    # Ruff excludes imports that start on a line containing this literal marker.
    line = match["range"]["start"]["line"] + 1
    path = Path(match["file"])
    return any(
        isinstance(node, (ast.Import, ast.ImportFrom)) and node.lineno == line
        for node in ast.walk(ast.parse(path.read_bytes(), filename=str(path)))
    )


DIRECTIVES = {
    "lua": lua_suppression,
    "python": python_suppression,
    "bash": lambda match: re.match(r"^#\s*shellcheck\s+.*\bdisable=", match["text"]),
}


def main():
    failed = False
    for language, directive in DIRECTIVES.items():
        # A raw syntax query includes comments that would silence scan rules.
        result = subprocess.run(
            [
                "ast-grep",
                "run",
                f"--config={CONFIG}",
                f"--lang={language}",
                "--kind=comment",
                "--json=compact",
                "--globs=!.git/**",
                "--no-ignore=hidden",
                "--no-ignore=dot",
                "--no-ignore=vcs",
                "--no-ignore=exclude",
                "--no-ignore=global",
            ],
            stdout=subprocess.PIPE,
            text=True,
            check=False,
        )
        if result.returncode not in (0, 1):
            result.check_returncode()

        for comment in json.loads(result.stdout):
            if directive(comment):
                line = comment["range"]["start"]["line"] + 1
                print(
                    f"{comment['file']}:{line}: remove the suppression", file=sys.stderr
                )
                failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
