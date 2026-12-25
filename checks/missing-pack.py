"""What nono does with a profile that extends a registry pack it does not have.

Usage: missing-pack.py PROFILE SESSIONS    SESSIONS: the variables the module exports, per case
"""

import http.server
import json
import os
import pty
import select
import shutil
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

PROFILE = Path(sys.argv[1])
SESSIONS = json.loads(Path(sys.argv[2]).read_text())
PACK = json.loads(PROFILE.read_text())["extends"]
if isinstance(PACK, list):
    [PACK] = [p for p in PACK if "/" in p]
STATUS, PULL = (f"/api/v1/packages/{PACK}/{what}" for what in ("status", "versions/latest/pull"))
RAN = "THE-PROGRAM-RAN"
requests = []
failures = []


class Registry(http.server.BaseHTTPRequestHandler):
    """Knows the pack and gives it to nobody."""

    def do_GET(self):
        requests.append(self.path)
        body = json.dumps({"schema_version": 1, "latest": "9.9.9"}).encode()
        self.send_response(200 if self.path == STATUS else 404)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def in_terminal(command, answer, env, cwd):
    """Runs the command in a terminal of its own and answers nono's question."""
    pid, ours = pty.fork()
    if pid == 0:
        os.chdir(cwd)
        os.execvpe(command[0], command, env)
    screen, answered, end = "", False, time.monotonic() + 60
    while time.monotonic() < end:
        if not select.select([ours], [], [], 1)[0]:
            continue
        try:
            screen += os.read(ours, 65536).decode(errors="replace")
        except OSError:  # the program has ended
            break
        if "[y/N]" in screen and not answered:
            os.write(ours, answer)
            answered = True
    os.kill(pid, signal.SIGKILL)  # not reaped yet, so the number is still its own
    os.close(ours)
    return os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), screen, answered


def start(session, flags=(), answer=None):
    """Starts a program under the profile in a home without packs."""
    shutil.rmtree("case", ignore_errors=True)
    home = Path("case/home").absolute()
    project = Path("case/project").absolute()
    for made in (home / ".config/nono/profiles", project, home.parent / "tmp"):
        made.mkdir(parents=True)
    shutil.copy(PROFILE, home / ".config/nono/profiles")
    env = {
        "PATH": os.environ["PATH"],
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_CACHE_HOME": str(home / ".cache"),
        "TMPDIR": str(home.parent / "tmp"),
        "TERM": "xterm",
        "NONO_REGISTRY": f"http://127.0.0.1:{registry.server_port}",
        **session,
    }
    command = ["nono", "run", *flags, "--profile", PROFILE.stem, "--workdir", str(project), "--allow-cwd", "--", "echo", RAN]
    requests.clear()
    if answer is not None:
        return in_terminal(command, answer, env=env, cwd=project)
    out = {"stdout": subprocess.PIPE, "stderr": subprocess.STDOUT, "text": True}
    run = subprocess.run(command, stdin=subprocess.DEVNULL, start_new_session=True, env=env, cwd=project, timeout=60, **out)
    return run.returncode, run.stdout, False


def check(case, want_requests, want_text, code, screen, asked, want_asked=False):
    good = code != 0 and RAN not in screen and requests == want_requests and want_text in screen and asked == want_asked
    print(f"{'ok' if good else 'FAIL'}: {case}", flush=True)
    if not good:
        print(f"  exit {code}, asked {asked}, requests {requests} (want {want_requests}), wanted text: {want_text}\n{screen}", flush=True)
        failures.append(case)


registry = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Registry)
threading.Thread(target=registry.serve_forever, daemon=True).start()

module, automatic = SESSIONS["default"], SESSIONS["autoInstallPacks"]
hint = f"nono pull {PACK}"
check("no terminal", [STATUS], hint, *start(module))
check("the flags of a service unit", [STATUS], hint, *start(module, ["--strict-broker-path", "--silent"]))
check("a terminal: nono asks, no", [STATUS], hint, *start(module, answer=b"n\n"), want_asked=True)
check("a terminal: nono asks, Enter", [STATUS], hint, *start(module, answer=b"\n"), want_asked=True)
# The registry does see a pull, and `autoInstallPacks` asks for the newest version, not the pinned one.
check("autoInstallPacks", [STATUS, PULL], "", *start(automatic))
sys.exit(1 if failures else 0)
