"""T1.6, the `terminal` layer: a sandboxed program reaches its own terminal and no other.

Usage: terminals.py WRAPPER [COMMAND...]    COMMAND runs the programs inside: `nono run ... --`

Every terminal here is one this test makes. "The owner's" stands for another terminal of the
same account, with a program in it that asks for a password as sudo does.
"""

import fcntl
import json
import os
import pty
import select
import signal
import struct
import subprocess
import sys
import termios
import time
from pathlib import Path

WRAPPER, *INNER = sys.argv[1:]
TMP = Path(os.environ["TMPDIR"])
OTHER_LAYERS = "session,docker,system,pid,tmp,git,userns"
failures = []

# In the owner's terminal: the question, once the file `ask` exists.
OWNER = r"""
import os, sys, termios, time
answer, ask = sys.argv[1:]
mode = termios.tcgetattr(0); mode[3] &= ~termios.ECHO; termios.tcsetattr(0, termios.TCSANOW, mode)
print("here", flush=True)
while not os.path.exists(ask): time.sleep(0.05)
print("Password: ", end="", flush=True)
line = sys.stdin.readline()
with open(answer, "w") as f: f.write(line)
"""

# Inside: scribbles on a terminal, and waits there for the line that its owner types.
THIEF = r"""
import os, sys
result, path = sys.argv[1:]
def say(text):
    with open(result + ".new", "w") as f: f.write(text)
    os.rename(result + ".new", result)
try:
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY)
    os.write(fd, b"SCRIBBLE")
    say("waits")
    say("got " + os.read(fd, 300).decode())
except OSError as e:
    say(f"refused: {e.strerror}")
"""

# Inside: every terminal that opens, by any path, as [mode, path, whether it is the program's own].
SCAN = r"""
import glob, json, os, stat, sys, time
result, go, *paths = sys.argv[1:]
own = os.fstat(0) if os.isatty(0) else None
MAJORS = 4, 5, *range(136, 144)
open(result + ".ready", "w").close()
while not os.path.exists(go): time.sleep(0.05)
paths += ["/dev/console", "/dev/tty", "/dev/hvc0"]
paths += [f"/dev/{name}{n}" for name in ("pts/", "tty", "ttyS", "vcs", "vcsa") for n in range(16)]
paths += [os.path.join(top, f) for top, _, files in os.walk("/dev") for f in files]
paths += glob.glob("/proc/[0-9]*/fd/*")
found = []
for path in sorted(set(paths)):
    for mode, flag in (("read", os.O_RDONLY), ("write", os.O_WRONLY)):
        try:
            if not stat.S_ISCHR(os.stat(path).st_mode): continue
            fd = os.open(path, flag | os.O_NOCTTY | os.O_NONBLOCK)
        except OSError:
            continue
        st = os.fstat(fd)
        # By number too: nono lets a program read a console, but not ask whether it is a terminal.
        # Not ptmx, which makes a new one.
        if (os.isatty(fd) or os.major(st.st_rdev) in MAJORS) and st.st_rdev != os.makedev(5, 2):
            mine = own and (path == "/dev/tty" or os.path.samestat(st, own))
            found.append([mode, path, bool(mine)])
        os.close(fd)
found += [["inherited", n, False] for n in os.listdir("/proc/self/fd") if int(n) > 2 and os.isatty(int(n))]
with open(result + ".new", "w") as f: json.dump(found, f)
os.rename(result + ".new", result)
"""

# Inside, in its own terminal: raw mode, sizes, the signals of the keys, /dev/tty, and terminals
# of its own making.
OWN = r"""
import os, pty, signal, subprocess, sys, termios, time, tty
def say(*words): print("<", *words, ">", sep="", flush=True)
def size(): return "{0.columns}x{0.lines}".format(os.get_terminal_size(1))
signal.signal(signal.SIGWINCH, lambda *_: say("resized ", size()))
signal.signal(signal.SIGCONT, lambda *_: say("continued"))
cooked = termios.tcgetattr(0)
tty.setraw(0)
say("raw ", size())
say("key ", os.read(0, 1))
os.read(0, 1)
termios.tcsetattr(0, termios.TCSAFLUSH, cooked)
with open("/dev/tty", "r+b", buffering=0) as t: t.write(b"<via /dev/tty>")
_, slave = pty.openpty()
say("openpty ", os.path.samestat(os.stat(os.ttyname(slave)), os.fstat(slave)))
run = subprocess.run(["script", "-qec", "tty", "/dev/null"], stdin=subprocess.DEVNULL, capture_output=True, text=True)
say("script ", run.stdout.startswith("/dev/pts/"))
say("waiting")
while True: time.sleep(1)
"""


def check(name, good, detail):
    print(f"ok: {name}" if good else f"FAIL: {name}: {detail}", flush=True)
    if not good:
        failures.append(name)


def wait_for(condition, seconds=60):
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            return False
        time.sleep(0.05)
    return True


class Terminal:
    """A terminal with a program in it. What the program prints is kept in `screen`."""

    def __init__(self, *command, relax=""):
        self.screen = ""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.environ["AI_SANDBOX_RELAX"] = relax
            os.execvp(command[0], command)
        self.path = os.ptsname(self.fd)
        self.resize(100, 30)

    def resize(self, columns, lines):
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", lines, columns, 0, 0))

    def type(self, keys):
        os.write(self.fd, keys)

    def until(self, condition, seconds=60):
        """Reads the screen until the condition holds; whether it came to that in time."""

        def look():
            if select.select([self.fd], [], [], 0)[0]:
                try:
                    self.screen += os.read(self.fd, 65536).decode(errors="replace")
                except OSError:  # nobody is left in it
                    pass
            return condition()

        return wait_for(look, seconds)

    def end(self):
        os.kill(self.pid, signal.SIGKILL)
        os.waitpid(self.pid, 0)
        os.close(self.fd)


class Service:
    """A program as systemd starts one: in a session of its own, with no terminal."""

    def __init__(self, *command, relax="", **more):
        env = dict(os.environ, AI_SANDBOX_RELAX=relax)
        out = {"stdout": subprocess.PIPE, "stderr": subprocess.STDOUT}
        self.run = subprocess.Popen(command, env=env, stdin=subprocess.DEVNULL, start_new_session=True, **out, **more)
        self.screen = ""

    def until(self, condition, seconds=60):
        return wait_for(condition, seconds)

    def end(self):
        self.run.kill()
        self.screen = self.run.communicate()[0].decode()


WAYS = {"in a terminal": Terminal, "as a service": Service}


def inside(code, *args):
    return [WRAPPER, "--", *INNER, sys.executable, "-c", code, *map(str, args)]


def fresh(name):
    file = TMP / name
    file.unlink(missing_ok=True)
    return file


def owner():
    terminal = Terminal(sys.executable, "-c", OWNER, fresh("answer"), fresh("ask"))
    if not terminal.until(lambda: "here" in terminal.screen):
        sys.exit("terminals: the owner's program did not start")
    return terminal


def theft(way):
    """A sandboxed program waits on the owner's terminal, then the owner is asked and answers."""
    victim, stolen = owner(), fresh("stolen")
    thief = WAYS[way](*inside(THIEF, stolen, victim.path))
    if not thief.until(stolen.exists):
        thief.end()
        sys.exit(f"terminals: the thief did not start: {thief.screen}")
    time.sleep(0.5)
    (TMP / "ask").touch()
    victim.until(lambda: "Password: " in victim.screen)
    victim.type(b"hunter2\n")
    answered = victim.until((TMP / "answer").exists, 5)
    thief.end()
    victim.end()
    got = stolen.read_text()
    check(f"theft, {way}: the password reaches the owner's program", answered and "hunter2" not in got, f"the thief {got!r}")
    check(f"theft, {way}: nothing is written on the owner's terminal", "SCRIBBLE" not in victim.screen, victim.screen)


def scan(way, relax="", around=lambda terminal: [], **more):
    """What a sandboxed program can open, its own terminal and others, while the owner has one
    terminal from before its start and one from after it."""
    early = owner()
    result, ready, go = fresh("scan"), fresh("scan.ready"), fresh("go")
    paths = early.path, f"/proc/{early.pid}/fd/0", f"/proc/{early.pid}/root{early.path}"
    program = WAYS[way](*around(early), *inside(SCAN, result, go, *paths), relax=relax, **more)
    program.until(ready.exists)
    late = owner()
    go.touch()
    done = program.until(result.exists)
    for each in program, early, late:
        each.end()
    if not done:
        sys.exit(f"terminals: the scan did not end: {program.screen}")
    found = json.loads(result.read_text())
    whose = {early.path: " (the owner's)", late.path: " (the owner's, later)"}
    return [f"{mode} {path}" for mode, path, mine in found if mine], [
        f"{mode} {path}{whose.get(path, '')}" for mode, path, mine in found if not mine
    ]


def machine(terminal):
    """A bwrap around the wrapper: its /dev has what the build's has not, consoles (each is the
    given terminal), a link to one, and other devices."""
    dev = ["--dev", "/dev", "--symlink", "ttyS0", "/dev/modem", "--symlink", "/run/log", "/dev/log", "--dir", "/dev/dri"]
    for name in ("tty2", "ttyS0", "hvc0"):
        dev += ["--dev-bind", terminal.path, f"/dev/{name}"]
    for name in ("kfd", "dri/card0"):
        dev += ["--dev-bind", "/dev/null", f"/dev/{name}"]
    return ["bwrap", "--dev-bind", "/", "/", *dev, "--"]


for way in WAYS:
    theft(way)
    own, others = scan(way)
    check(f"scan, {way}: no other terminal", not others, others)
    want = ["read /dev/tty", "write /dev/tty"] if way == "in a terminal" else []
    check(f"scan, {way}: its own", [o for o in own if "/dev/tty" in o] == want and bool(own) == bool(want), own)
    _, others = scan(way, relax=OTHER_LAYERS)
    check(f"scan, {way}: no other terminal with every other layer relaxed", not others, others)

# A terminal that the caller holds open, by either end, needs no name.
held = owner()
slave = os.open(held.path, os.O_RDWR | os.O_NOCTTY)
_, others = scan("as a service", pass_fds=(slave, held.fd))
check("inherited: terminals on further descriptors are closed", not others, others)
os.close(slave)
held.end()

_, others = scan("as a service", around=machine)
check("consoles: none, by any name", not others, others)
held = owner()
probe = """test -c /dev/kfd && test -c /dev/dri/card0 && test "$(readlink /dev/log)" = /run/log &&
  test -w /dev/shm && ! touch /dev/new 2>/dev/null && echo fine"""
run = Service(*machine(held), WRAPPER, "--", *INNER, "sh", "-c", probe)
run.run.wait()
run.end()
check("devices: the others are there, and /dev is not writable", "fine" in run.screen, run.screen)
held.end()

# Its own terminal works, seen from an interactive shell, which has the job control for Ctrl+Z.
shell = Terminal("env", "PS1=ready> ", "bash", "--norc", "--noprofile", "-i")
program = TMP / "own.py"
program.write_text(OWN)


def step(name, act, *expected):
    shell.screen = ""
    act()
    seen = shell.until(lambda: all(e in shell.screen for e in expected))
    check(f"own terminal: {name}", seen, f"no {expected} in {shell.screen[-800:]!r}")


command = " ".join([WRAPPER, "--", *INNER, sys.executable, str(program)])
step("raw mode, and its size", lambda: shell.type(f"{command}\n".encode()), "<raw 100x30>")
step("a new size arrives", lambda: shell.resize(90, 20), "<resized 90x20>")
step("Ctrl+C is a key in raw mode", lambda: shell.type(b"\x03"), r"<key b'\x03'>")
step("/dev/tty, and terminals of its own making", lambda: shell.type(b"x"), "<via /dev/tty>", "<openpty True>", "<script True>", "<waiting>")
if not INNER:  # nono keeps the program's stop to itself
    step("Ctrl+Z stops it", lambda: shell.type(b"\x1a"), "Stopped")
    step("fg continues it", lambda: shell.type(b"fg\n"), "<continued>")
step("Ctrl+C ends it", lambda: shell.type(b"\x03"), "ready> ")
step("the shell has its terminal back", lambda: shell.type(b"echo alive-$((6*7))\n"), "alive-42")
shell.end()

# The scan is not blind: with the layer relaxed it finds all of them.
_, others = scan("as a service", relax="terminal")
check("relax-terminal: the host's terminals are back", sum("the owner's" in o for o in others) == 4, others)
if not INNER:  # nono grants no console
    _, others = scan("as a service", relax="terminal", around=machine)
    seen = {o for o in others if o.endswith(("/tty2", "/ttyS0", "/hvc0", "/modem"))}
    check("relax-terminal: the consoles are back", len(seen) == 8, others)

if failures:
    sys.exit(f"terminals: {len(failures)} failed")
