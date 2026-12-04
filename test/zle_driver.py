"""Drives a real interactive zsh through a pty for the line-editor tests.

The child loads the plugin from a throwaway home with the stand-in curl. Line state is read through a widget in
the child that writes it to a file; the screen is never parsed.
"""

import json
import os
import pty
import shutil
import subprocess
import signal
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Ctrl-X g: neither byte means anything to the terminal driver, so it is safe to send before the editor is up.
DUMP_KEY = "\x18g"
EDITOR_UP = b"\x1b[?2004h"
STEP_S = 0.02
DUMP_TIMEOUT_S = 5.0
STATE_TIMEOUT_S = 8.0

DUMP_WIDGET = """
typeset -gi _t_dumps=0
_t_dump() {{
  local file={home}/dump
  local -a ours
  ours=(${{(M)region_highlight:#*memo=zsh-ai-autocomplete}})
  {{
    print -r -- "buffer=$BUFFER"
    print -r -- "cursor=$CURSOR"
    print -r -- "selected=$_zac_selected"
    print -r -- "post=${{POSTDISPLAY//$'\\n'/<nl>}}"
    print -r -- "state=$_zac_state"
    print -r -- "verdict=$_zac_verdict"
    print -r -- "highlight=$ours"
    print -r -- "last=${{(j:|:)_zac_last}}"
    print -r -- "tab=$(bindkey -M main '^I')"
    print -r -- "kubectl=$(whence -p kubectl)"
    print -r -- "esc=$(bindkey -M main '^[') timeout=$KEYTIMEOUT"
  }} > $file.tmp
  mv -f $file.tmp $file.$(( ++_t_dumps ))
}}
zle -N _t_dump
bindkey '^Xg' _t_dump
"""

# What a user without any plugin manager starts from; install.sh adds the rest.
PLAIN_ZSHRC = """
PS1='> '
HISTFILE=/dev/null
"""

ZSHRC = """
PS1='> '
HISTFILE=/dev/null
export ZAC_DATA_DIR={home}/data
ZAC_CURL={root}/test/fake-curl
ZAC_MODEL=test-model
ZAC_BASE_URL=https://model.example.test/v1
ZAC_API_KEY=REPLACE_ME_TEST_KEY
ZAC_CONFIRM_HINT=
# Most tests exercise the opt-in mode, where a read-only suggestion runs on confirm.
ZAC_RUN=read-only
# Tests press the confirm key the moment the preview is up.
ZAC_MIN_PREVIEW_MS=0
path=({root}/test/bin {home}/bin $path)
{before}
source {root}/zsh-ai-autocomplete.zsh
{after}
{dump_widget}
"""


class Shell:
    """One interactive zsh with the plugin loaded."""

    def __init__(self, before="", after="", env=None, install=None):
        """install: arguments for install.sh; the startup file is then the one the installer writes."""
        self.home = Path(tempfile.mkdtemp(prefix="zac-test-"))
        self.fake = self.home / "fake"
        self.data = self.home / "data"
        self.fake.mkdir()
        (self.home / "bin").mkdir()
        dump_widget = DUMP_WIDGET.format(home=self.home)
        zshrc = self.home / ".zshrc"
        if install is None:
            zshrc.write_text(
                ZSHRC.format(home=self.home, root=ROOT, before=before, after=after, dump_widget=dump_widget)
            )
        else:
            zshrc.write_text(PLAIN_ZSHRC)
            subprocess.run(
                [str(ROOT / "install.sh"), "--zshrc", str(zshrc), "--yes", "--no-check", "--no-history", *install],
                check=True,
                capture_output=True,
                env={"HOME": str(self.home), "ZDOTDIR": str(self.home), "PATH": os.environ.get("PATH", "/usr/bin:/bin")},
                timeout=30,
            )
            zshrc.write_text(zshrc.read_text() + dump_widget)
        self.dumps = 0
        child_env = {
            "HOME": str(self.home),
            "ZDOTDIR": str(self.home),
            "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8",
            # The stand-in kubectl comes first, so no test reads a real kubeconfig.
            "PATH": f"{ROOT}/test/bin:" + os.environ.get("PATH", "/usr/bin:/bin"),
            "ZAC_FAKE_DIR": str(self.fake),
            "COLUMNS": "100",
            "LINES": "30",
        }
        if install is not None:
            # An installed startup file names no test paths, so the stand-in curl and the data folder come from here.
            child_env["ZAC_CURL"] = f"{ROOT}/test/fake-curl"
            child_env["ZAC_DATA_DIR"] = str(self.data)
            child_env["ZAC_MIN_PREVIEW_MS"] = "0"
        child_env.update(env or {})
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(self.home)
            os.execve("/bin/zsh", ["zsh", "-i"], child_env)
        self.output = bytearray()
        self._reader = threading.Thread(target=self._drain, daemon=True)
        self._reader.start()
        deadline = time.time() + DUMP_TIMEOUT_S
        while EDITOR_UP not in self.output:
            if time.time() > deadline:
                raise AssertionError(f"the child shell showed no prompt: {bytes(self.output[-400:])!r}")
            time.sleep(STEP_S)
        found = self.dump()["kubectl"]
        if found != f"{ROOT}/test/bin/kubectl":
            self.close()
            raise AssertionError(f"refusing to run: kubectl is {found!r}, not the stand-in")

    def _drain(self):
        while True:
            try:
                chunk = os.read(self.fd, 4096)
            except OSError:
                return
            if not chunk:
                return
            self.output.extend(chunk)

    def keys(self, text):
        os.write(self.fd, text.encode())
        time.sleep(STEP_S * 3)

    def dump(self):
        """Returns the child's line state as a dict."""
        self.dumps += 1
        path = self.home / f"dump.{self.dumps}"
        os.write(self.fd, DUMP_KEY.encode())
        deadline = time.time() + DUMP_TIMEOUT_S
        while not path.exists():
            if time.time() > deadline:
                raise AssertionError(f"the child shell did not answer; its output so far: {bytes(self.output[-400:])!r}")
            time.sleep(STEP_S)
        state = {}
        for row in path.read_text().splitlines():
            name, _, value = row.partition("=")
            state[name] = value
        return state

    def until(self, state):
        """Waits for the plugin to reach a state and returns the dump."""
        deadline = time.time() + STATE_TIMEOUT_S
        while True:
            dump = self.dump()
            if dump["state"] == state:
                return dump
            if time.time() > deadline:
                raise AssertionError(f"waited for state {state!r}, still {dump!r}")
            time.sleep(STEP_S * 2)

    def set_fake(self, **files):
        for name in ("response", "status", "exit", "delay"):
            (self.fake / name).unlink(missing_ok=True)
        for name, value in files.items():
            (self.fake / name).write_text(str(value))

    def answer(self, command, risk="read", note=""):
        """Makes the stand-in model reply with this command."""
        content = json.dumps({"command": command, "risk": risk, "note": note})
        self.set_fake(response=json.dumps({"choices": [{"message": {"content": content}}]}))

    def calls(self):
        path = self.fake / "calls"
        return int(path.read_text()) if path.exists() else 0

    def sent(self):
        """The user message of the last request."""
        return json.loads((self.fake / "body").read_text())["messages"][1]["content"]

    def rows(self, name):
        path = self.data / name
        if not path.exists():
            return []
        return [row.split("\t") for row in path.read_text().splitlines()]

    def wait_rows(self, name, count):
        deadline = time.time() + STATE_TIMEOUT_S
        while len(self.rows(name)) < count:
            if time.time() > deadline:
                raise AssertionError(f"{name} has {self.rows(name)!r}, wanted {count} rows")
            time.sleep(STEP_S)
        return self.rows(name)

    def close(self):
        try:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        except OSError:
            pass
        try:
            os.close(self.fd)
        except OSError:
            pass
        shutil.rmtree(self.home, ignore_errors=True)
