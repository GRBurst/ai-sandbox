"""T1.7, the agent's own /run: of the host's sockets there only the name services are inside,
and one that is not stays out when the host makes it again.

Usage: own_run.py ROOT WRAPPER [COMMAND...]    COMMAND runs the programs inside: `nono run ... --`

ROOT is what stands before /run: the suite's fixture directory, or "" for the real names
(../run-nono.nix). Every socket is one this test makes; the current directory is the project.
"""

import json
import os
import shlex
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
from socket import AF_UNIX, SHUT_RDWR, socket

ROOT, WRAPPER, *INNER = sys.argv[1:]
WRAPPER = shutil.which(WRAPPER)
UID = os.getuid()
RUN = Path(f"{ROOT}/run")
VAR_RUN = Path(f"{ROOT}/var/run")
# /var/run is a link to /run almost everywhere; where it is not, it holds the same names.
RUNS = [r for r in (RUN, VAR_RUN) if r.is_dir() and not r.is_symlink()]
RELAX = "tmp" if ROOT else ""  # the fixture directory is below /tmp

# The sockets the host has, by the token that brings them back; "" is always there.
NAMES = {
    "": """nscd/socket nslcd/socket samba/winbindd/pipe systemd/resolve/io.systemd.Resolve
        systemd/userdb/io.systemd.DynamicUser udev/io.systemd.Udev""",
    "docker": """docker.sock docker/metrics.sock podman/podman.sock containerd/containerd.sock
        k3s/containerd/containerd.sock crio/crio.sock buildkit/buildkitd.sock libvirt/libvirt-sock
        libvirt/virtqemud-sock""",
    "system": """dbus/system_bus_socket avahi-daemon/socket snapd.socket pcscd/pcscd.comm
        systemd/private systemd/notify systemd/io.systemd.Manager systemd/journal/dev-log
        systemd/machine/io.systemd.Machine postgresql/.s.PGSQL.5432 mysqld/mysqld.sock
        tailscale/tailscaled.sock cups/cups.sock polkit/agent-helper.socket greetd-1.sock
        host/run/docker.sock WSL/1_interop .hidden.sock samba/other.sock never-heard-of-it/socket""",
}
KNOWN = {token: {f"{r}/{n}" for r in RUNS for n in names.split()} for token, names in NAMES.items()}
KNOWN["docker"] |= {
    f"{ROOT}/var/{d}/unix.socket" for d in ("lib/incus", "lib/lxd", "snap/lxd/common/lxd")
}
KNOWN["session"] = {f"{RUN}/user/{UID}/{n}" for n in ("bus", "systemd/private")}

# Inside: every socket below /run that can be seen, and every known one that answers; again
# once the file `go` exists. nono denies the listing of /run, so with it only the known ones
# are tried; the runs without nono would notice an unknown one.
PROBE = r"""
import json, os, stat, sys, time
from socket import AF_UNIX, socket
runs, known = map(json.loads, sys.argv[1:])
def answer(path):
    with socket(AF_UNIX) as s:
        s.settimeout(20)
        try:
            s.connect(path)
            return int(s.recv(9))
        except OSError:
            return 0
def look(result):
    names = [os.path.join(top, f) for run in runs for top, _, files in os.walk(run) for f in files]
    found = {n: 0 for n in names if stat.S_ISSOCK(os.lstat(n).st_mode)}
    found |= {path: n for path in {*known, *found} if (n := answer(path))}
    with open(result + ".new", "w") as f: json.dump(found, f)
    os.rename(result + ".new", result)
look("before")
while not os.path.exists("go"): time.sleep(0.05)
look("after")
"""
failures = []


def check(name, good, detail):
    print(f"ok: {name}" if good else f"FAIL: {name}: {detail}", flush=True)
    if not good:
        failures.append(name)


class Host:
    """The host's sockets. Each answers a connection with how many times it was made."""

    def __init__(self):
        self.made = {}
        self.listening = {}

    def serve(self, *paths):
        for path in paths:
            if old := self.listening.pop(path, None):
                old.shutdown(SHUT_RDWR)
                old.close()
            Path(path).parent.mkdir(parents=True, exist_ok=True)
            Path(path).unlink(missing_ok=True)
            self.made[path] = self.made.get(path, 0) + 1
            server = self.listening[path] = socket(AF_UNIX)
            server.bind(path)
            server.listen()
            threading.Thread(target=self.answer, args=(server, self.made[path]), daemon=True).start()

    @staticmethod
    def answer(server, number):
        while True:
            try:
                with server.accept()[0] as client:
                    client.sendall(str(number).encode())
            except OSError:
                return


def environment(relax="", **more):
    tokens = ",".join(t for t in (RELAX, relax) if t)
    return {**os.environ, "AI_SANDBOX_RELAX": tokens, **more}


def session(relax, change, wrapper=WRAPPER):
    """What a sandboxed program finds before and after `change`: {path: the socket's answer}."""
    for name in ("before", "after", "go"):
        Path(name).unlink(missing_ok=True)
    known = sorted(set().union(*KNOWN.values()))
    probe = [sys.executable, "-c", PROBE, json.dumps([str(r) for r in RUNS]), json.dumps(known)]
    run = subprocess.Popen([wrapper, "--", *INNER, *probe], env=environment(relax))
    while not Path("before").exists():
        if run.poll() is not None:
            sys.exit(f"own_run: the program inside did not start (relaxed: {relax or 'nothing'})")
        time.sleep(0.05)
    change()
    Path("go").touch()
    if run.wait() != 0:
        sys.exit("own_run: the program inside failed")
    return [json.loads(Path(name).read_text()) for name in ("before", "after")]


def shell(script, *args, relax="", cwd=None, wrapper=(WRAPPER, "--"), **more):
    """A command inside, without nono: its exit code and what it printed."""
    env = environment(relax, **more) | ({"PWD": str(cwd)} if cwd else {})
    run = subprocess.run([*wrapper, "sh", "-c", script, "sh", *map(str, args)], env=env, cwd=cwd, capture_output=True, text=True)
    return run.returncode, run.stdout, run.stderr


shutil.rmtree(RUN, ignore_errors=True)  # what the suite had there; a mount point itself stays
RUN.mkdir(exist_ok=True)
host = Host()
everything = set().union(*KNOWN.values())
host.serve(*sorted(everything))


# --- the sockets, and what each token brings back
def sockets_again():
    host.serve(*sorted(everything))


for relax in ("", "docker", "system", "session", "docker,system"):
    label = f"relaxed: {relax}" if relax else "default"
    want = KNOWN[""].union(*(KNOWN[t] for t in relax.split(",") if t))
    before, after = session(relax, sockets_again)
    check(f"{label}: exactly the sockets it should have", before.keys() == want and all(before.values()), {
        "too many": sorted(before.keys() - want), "missing": sorted(want - before.keys()), "silent": [p for p, n in before.items() if not n],
    })
    check(f"{label}: made again, a hidden socket stays out", not after.keys() - want, sorted(after.keys() - want))
    # One directly in /run is bound itself, and gone with the old one.
    below = {p for p in want if Path(p).parent not in RUNS}
    lost = {p: after.get(p) for p in below if after.get(p) != host.made[p]}
    check(f"{label}: made again, the others answer", not lost, lost)


def directories_again():
    for run in RUNS:
        for name in ("nscd", "dbus", "podman", "containerd", "libvirt", "avahi-daemon", "postgresql", "host"):
            shutil.rmtree(run / name)
    sockets_again()


_, after = session("", directories_again)
nscd = {f"{r}/nscd/socket" for r in RUNS}  # lost with its directory; files and DNS go on
check("directories made again: nothing hidden comes back", KNOWN[""] - nscd <= after.keys() <= KNOWN[""], sorted(after))

# --- isolation.runPaths: a copy of the wrapper with these, and with these sockets of `docker`
def wrapper_with(*paths, docker=None):
    lines = Path(WRAPPER).read_text().splitlines()
    for name, value in {"run_paths": paths, "docker_sockets": docker}.items():
        [at] = [n for n, line in enumerate(lines) if line.startswith(f"{name}=")]
        if value is not None:
            lines[at] = f"{name}=({shlex.join(value)})"
    copy = Path(os.environ["TMPDIR"], "wrapper-with-paths")
    copy.write_text("\n".join(lines) + "\n")
    copy.chmod(0o755)
    return str(copy)


paths = f"{RUN}/postgresql", f"{RUN}/docker.sock", f"{RUN}/systemd", f"{RUN}/not-there"
before, after = session("", sockets_again, wrapper_with(*paths))
want = KNOWN[""] | {p for p in everything for r in RUNS if p.startswith((f"{r}/postgresql/", f"{r}/docker.sock", f"{r}/systemd/"))}
check("runPaths: these come back, whatever hides them", before.keys() == want, sorted(before.keys() ^ want))
answers = {after.get(f"{r}/postgresql/.s.PGSQL.5432") for r in RUNS}
check("runPaths: made again, a socket in such a directory answers", answers == {host.made[f"{RUN}/postgresql/.s.PGSQL.5432"]}, answers)
for path in "", "/", str(RUN), f"{RUN}/", f"{RUN}/dbus/", f"{RUN}/x/../dbus", f"{RUN}/./dbus", f"{RUN}/user", f"{RUN}/user/{UID}/bus", "/etc", "dbus":
    rc, _, err = shell("true", wrapper=(wrapper_with(path), "--"))
    check(f"runPaths: {path!r} is refused", rc == 1 and f"runPaths: '{path}'" in err, f"{rc} {err}")

# --- the rest of /run
store = Path(sys.executable).resolve().parent.parent
links = {"current-system": store, "opengl-driver": "nowhere", "secrets": f"{RUN}/secrets.d/1", "-odd\nlink": "to\nsomewhere"}
for name, target in links.items():
    (RUN / name).symlink_to(target)
files = {"motd": "hello", "secrets.d/1/key": "dummy", ".containerenv": "engine", "wrappers/bin/x": "x", "log/journal/x": "x", "a b/x": "x"}
for name, text in files.items():
    (RUN / name).parent.mkdir(parents=True, exist_ok=True)
    (RUN / name).write_text(text)
os.mkfifo(RUN / "initctl")
drive = RUN / "media/coder/stick"
drive.mkdir(parents=True)

here = {*links, "motd", ".containerenv", "user", "nscd", "nslcd", "samba", "systemd", "udev", "wrappers", "media", "secrets.d"}
listing = "import json, os, sys; print(json.dumps({n: os.path.islink(sys.argv[1] + '/' + n) and os.readlink(sys.argv[1] + '/' + n) for n in os.listdir(sys.argv[1])}))"
_, out, err = shell('"$1" -c "$2" "$3"', sys.executable, listing, RUN)
seen = json.loads(out or "{}")
check("names: links, plain files and the known directories, no more", seen.keys() == here, f"{sorted(seen.keys() ^ here)} {err}")
check("names: a link stays as it is", all(seen.get(n) == str(t) for n, t in links.items()), seen)
rc, out, err = shell('cd "$1" && cat motd secrets/key && test -x current-system/bin && echo && ls samba && ls systemd', RUN)
check("names: they lead to what they should", out.split() == ["hellodummy", "winbindd", "resolve", "userdb"], out + err)
rc, out, err = shell('! mkdir "$1/new" "$1/systemd/new" 2>/dev/null && echo x >"$1/media/coder/stick/x"', RUN)
check("names: /run is not writable, a drive in it is", rc == 0 and (drive / "x").exists(), err)
rc, out, err = shell('ls "$1/a b" "$1/log" "$1/initctl"', RUN, relax="system")
check("relaxed: system: the other names are back", rc == 0, err)

# --- an own defaults file that names a socket of `docker` below /var/run, the link to /run
if not ROOT and VAR_RUN.is_symlink():
    by_link = wrapper_with(docker=[f"{VAR_RUN}/docker.sock"])
    for relax, want in (("system", 1), ("docker", 0)):
        rc, _, err = shell('test -S "$1"', RUN / "docker.sock", relax=relax, wrapper=(by_link, "--"))
        check(f"docker names /var/run/docker.sock, relaxed: {relax}", rc == want, f"{rc} {err}")

# --- one of the names of `docker` that is a link to a socket elsewhere, as Docker Desktop makes one
elsewhere = Path(f"{ROOT}/var/desktop/docker.sock")
host.serve(str(elsewhere))
(RUN / "docker.sock").unlink()
(RUN / "docker.sock").symlink_to(elsewhere)
for name, want, relax, wrapper in (
    ("hidden there", 1, "", WRAPPER),
    ("relaxed: docker: visible", 0, "docker", WRAPPER),
    ("runPaths: visible", 0, "", wrapper_with(f"{RUN}/docker.sock")),
):
    rc, _, err = shell('test -S "$1"', RUN / "docker.sock", relax=relax, wrapper=(wrapper, "--"))
    # 1 is the wrapper's own code too, which then says why
    check(f"a link to a socket elsewhere, {name}", rc == want and "ai-sandbox-run: cannot" not in err, f"{rc} {err}")

# --- a project and TMPDIR in a directory that does not come back
project, tmpdir = RUN / "work/project", RUN / "agents/tmp"
for d in (project, tmpdir):
    d.mkdir(parents=True)
subprocess.run(["git", "init", "-q", project], check=True)
script = 'touch made "$TMPDIR/made" && ! touch .git/config .git/hooks/x 2>/dev/null && ls "$1" && ! ls "$1/../dbus" 2>/dev/null'
rc, out, err = shell(script, RUN / "work", cwd=project, TMPDIR=str(tmpdir))
made = (project / "made").exists() and (tmpdir / "made").exists()
check("project and TMPDIR below /run: they are there, the git overlays on top", rc == 0 and out == "project\n" and made, f"{rc} {out} {err}")

# --- variables that name what is not there
names = {
    "NOTIFY_SOCKET": "systemd/notify", "DBUS_SYSTEM_BUS_ADDRESS": "dbus/system_bus_socket", "WSL_INTEROP": "WSL/1_interop",
    "LD_LIBRARY_PATH": "opengl-driver/lib", "KEEP_NAMES": "systemd/resolve/x", "XDG_RUNTIME_DIR": f"user/{UID}",
}
values = {k: f"{RUN}/{v}" for k, v in names.items()} | {"KEEP_PROJECT": os.getcwd()}
values["DBUS_SYSTEM_BUS_ADDRESS"] = "unix:path=" + values["DBUS_SYSTEM_BUS_ADDRESS"]
_, out, _ = shell("env", **values)
kept = {line.partition("=")[0] for line in out.splitlines()} & values.keys()
check("variables: those that name a hidden path are unset", kept == {"LD_LIBRARY_PATH", "KEEP_NAMES", "XDG_RUNTIME_DIR", "KEEP_PROJECT"}, kept)


# --- name resolution: /etc/resolv.conf leads below /run, and the resolver writes a new file
def resolver(name, resolv_conf, *ways):
    """`ways` are the links on the way to the file, the first is /etc/resolv.conf."""
    resolv_conf.parent.mkdir(parents=True, exist_ok=True)
    resolv_conf.write_text("old\n")
    for link, target in ways:
        Path(link).parent.mkdir(parents=True, exist_ok=True)
        Path(link).unlink(missing_ok=True)
        Path(link).symlink_to(target)
    for f in ("before", "go"):
        Path(f).unlink(missing_ok=True)
    script = "cat /etc/resolv.conf >before.new; mv before.new before; while [ ! -e go ]; do sleep 0.05; done; cat /etc/resolv.conf"
    run = subprocess.Popen([WRAPPER, "--", "sh", "-c", script], env=environment(), stdout=subprocess.PIPE, text=True)
    while not Path("before").exists() and run.poll() is None:
        time.sleep(0.05)
    new = resolv_conf.with_suffix(".new")
    new.write_text("new\n")
    new.rename(resolv_conf)
    Path("go").touch()
    got = Path("before").read_text() + run.communicate()[0]
    check(f"names resolve, {name}: the file is there, and the new one after it", got == "old\nnew\n", repr(got))


if not ROOT:
    etc = "/etc/resolv.conf"
    resolved = RUN / "systemd/resolve/stub-resolv.conf"
    resolver("systemd-resolved", resolved, (etc, "../run/systemd/resolve/stub-resolv.conf"))
    resolver("NetworkManager", RUN / "NetworkManager/resolv.conf", (etc, "/run/NetworkManager/resolv.conf"))
    # toolbox: the host's whole file system is in /run/host
    outer = RUN / "host/run/systemd/resolve/stub-resolv.conf"
    resolver("toolbox", outer, (etc, "/run/host/etc/resolv.conf"), ("/run/host/etc/resolv.conf", "../run/systemd/resolve/stub-resolv.conf"))
    rc, out, err = shell("ls /run/host && ls /run/host/run /run/host/etc")
    check("toolbox: nothing else of the host's file system", out.split() == ["etc", "run", "/run/host/etc:", "resolv.conf", "/run/host/run:", "systemd"], out + err)
    # a link to a file that is missing must not bring the whole of /run back
    Path(etc).unlink()
    Path(etc).symlink_to("/run/resolv.conf")
    rc, out, err = shell("! ls /run/dbus 2>/dev/null")
    check("resolv.conf leads nowhere: /run stays closed", rc == 0, err)

# --- a /run that is a link cannot be replaced
real = RUN.with_name("run.real")
if ROOT:
    RUN.rename(real)
    RUN.symlink_to("run.real")
    rc, _, err = shell("true", wrapper=(WRAPPER, "--nono-alias", "pi_nono", "--"))
    good = rc == 126 and f"{RUN} is a link" in err and "AI_SANDBOX_RELAX=docker,system" in err and "run 'pi_nono'" in err
    check("/run is a link: refused, with the way out", good, f"{rc} {err}")
    RUN.unlink()
    real.rename(RUN)

if failures:
    sys.exit(f"own_run: {len(failures)} failed")
