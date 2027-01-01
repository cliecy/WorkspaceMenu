"""Run the shell steps of .github/workflows/*.yml in tests, with stand-ins for gh and other tools.

The helpers are used by the other release tests; the test here checks that every step is valid shell."""
from pathlib import Path
import os
import re
import shutil
import subprocess
import textwrap
import unittest

project = Path(__file__).resolve().parents[1]


def step(path, name):
    """The `run: |` script of the step called `name`, as the runner would get it (no expressions replaced)."""
    lines = Path(path).read_text(encoding="utf-8").splitlines()
    start = next(i for i, l in enumerate(lines) if l.strip() == f"- name: {name}")
    indent = len(lines[start]) - len(lines[start].lstrip())
    for i in range(start + 1, len(lines)):
        line = lines[i]
        if line.strip() and len(line) - len(line.lstrip()) <= indent:
            break
        if re.fullmatch(r"\s*run: \|", line):
            depth = len(line) - len(line.lstrip())
            body = []
            for l in lines[i + 1:]:
                if l.strip() and len(l) - len(l.lstrip()) <= depth:
                    break
                body.append(l)
            return textwrap.dedent("\n".join(body)).strip() + "\n"
        if line.strip().startswith("run: "):
            return line.split("run: ", 1)[1] + "\n"
    raise AssertionError(f"No run script for step {name!r} in {path}")


def modern_bash():
    """Bash 4 or later, as on GitHub's runners. macOS still ships 3.2."""
    # which() leaves out the ones that are not installed.
    for path in filter(None, map(shutil.which, ["bash", "/opt/homebrew/bin/bash", "/usr/local/bin/bash"])):
        out = subprocess.run([path, "-c", "echo ${BASH_VERSINFO[0]}"], capture_output=True, text=True).stdout
        if out.strip().isdigit() and int(out) >= 4:
            return path
    return None


def tool(folder, name, body):
    """An executable stand-in for `name`; put `folder` first on PATH."""
    path = Path(folder) / name
    path.write_text("#!/bin/bash\n" + textwrap.dedent(body), encoding="utf-8")
    path.chmod(0o755)
    return path


def run(script, cwd, env, bash="/bin/bash"):
    full = {**os.environ, **{k: str(v) for k, v in env.items()}}
    return subprocess.run([bash, "-c", script], cwd=cwd, env=full, capture_output=True, text=True)


class Syntax(unittest.TestCase):
    def test_every_step_parses(self):
        bash = modern_bash() or "/bin/bash"
        for path in sorted((project / ".github/workflows").glob("*.yml")):
            text = path.read_text(encoding="utf-8")
            for name in re.findall(r"^ +- name: (.+)$", text, re.M):
                block = text.split(f"- name: {name}\n", 1)[1].split("\n      - ", 1)[0]
                if not re.search(r"^ +run: ", block, re.M):
                    continue
                script = re.sub(r"\$\{\{.*?\}\}", "x", step(path, name))
                done = subprocess.run([bash, "-n"], input=script, capture_output=True, text=True)
                self.assertEqual(done.returncode, 0, f"{path.name}, {name}: {done.stderr}")


if __name__ == "__main__":
    unittest.main()
