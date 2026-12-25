# ai-sandbox

Sandbox for AI coding agents: nono profiles and harness wrappers, with an
isolation layer (bubblewrap) around each agent. Public, MIT licensed (see
`LICENSE`).

The repository works without Nix (`scripts/install.sh install`,
`shell/variant.sh`; see "Without Nix"), and it has first-class Nix support: the
Home Manager and NixOS modules are the source of every generated file.

Status: complete for the first release. The Home Manager and NixOS modules are
the source; the nono profiles, aliases, units and the sysctl file for use without Nix are generated
from them (`profiles/`, `shell/`, `sysctl/`, `services/`, `services-nono/`,
`install/`).

## Outputs

- `homeModules.default`: Home Manager module, key `ai-sandbox#ai-sandbox`.
- `nixosModules.default`: NixOS module, key `ai-sandbox#ai-sandbox-nixos`.
- `packages.<system>.ai-sandbox-run`: the isolation wrapper (bubblewrap around nono).
- `checks.<system>`: `formatting`, `leaks`, `readme-options`, `readme-sections`, `ai-sandbox-run`, `terminal-nono`, `run-nono`, `missing-pack`,
  `shellcheck`, `actionlint`, `run-portable`, `install-sh`, `readme-deps`, `doc-refs`,
  `boundary`, `nixos-output`, `render-profiles`, `render-aliases`, `render-units`, `render-sysctl`, `render-install`, `variant-sh`, `extends-shape`, `packs-pins`, `packs-activation`, `vendored-packs`, `claude-why`, `opencode-why`, `phantom-env`, `phantom-swap`, `nono-services`, `existing-flake-example`;
  the module checks (`checks/module`) `fixtures`, `isolation`, `profiles`, `aliases`,
  `home`, `services`, `variants`, `harnesses`, `profile-unit`, `profile-laws`, `env-creds`, `bases`, `prestart`, `prestart-run`, `nixos`.
- `apps.<system>.render`: `nix run .#render` from the checkout writes the generated files for use
  without Nix (`profiles/`, `shell/aliases.d/`, ...) from this module; the `render-*` checks compare them with its output.
- `legacyPackages.<system>.render-tree`: that output as a store path.
- `formatter.<system>`: Alejandra.

The check list above is kept equal to the flake's checks by `readme-sections`.

The repository imports nothing from the other AI repositories. Its inputs
(`nixpkgs`, `home-manager`) exist for the checks; consumers `follows` their own.

## Install with Nix

Add the flake as an input and let it follow your `nixpkgs` and `home-manager`:

```nix
inputs = {
  nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  home-manager = {
    url = "github:nix-community/home-manager";
    inputs.nixpkgs.follows = "nixpkgs";
  };
  ai-sandbox = {
    url = "github:GRBurst/ai-sandbox";
    inputs.nixpkgs.follows = "nixpkgs";
    inputs.home-manager.follows = "home-manager";
  };
};
```

Import the Home Manager module and switch it on:

```nix
# a Home Manager module of your configuration
{inputs, pkgs, ...}: {
  imports = [inputs.ai-sandbox.homeModules.default];
  programs.aiSandbox.enable = true;
  # optional: install the CLI next to its profile (null, the default, installs nothing)
  programs.aiSandbox.harnesses.opencode.package = pkgs.opencode;
}
```

`inputs` is a module argument only when your flake passes it in:
`extraSpecialArgs = {inherit inputs;};` in `home-manager.lib.homeManagerConfiguration`
(standalone), `home-manager.extraSpecialArgs = {inherit inputs;};` in the NixOS
module of Home Manager, and `specialArgs = {inherit inputs;};` in
`nixpkgs.lib.nixosSystem` for the NixOS module below. Without it the module fails
with "attribute 'inputs' missing". `examples/existing-flake/` avoids it: it
lists `ai-sandbox.homeModules.default` in `modules` straight from the `outputs`
arguments.

What `enable = true` gives you, with every default:

- The four harness presets are **on**: `agy`, `claude`, `opencode` and `pi`.
  Each gets a nono profile and an alias of its own name (`agy`, `claude`,
  `opencode`, `pi`) that runs the command through the isolation and nono, and
  a `_nono` twin (`claude_nono`, ...) that runs it through nono only.
  Switch one off with `programs.aiSandbox.harnesses.<name>.enable = false`.
- GPU twins `claude_gpu` and `opencode_gpu` (and their `_nono` twins), with
  their own `-gpu` profiles; the plain aliases stay without GPU access.
  `programs.aiSandbox.gpu.enable = false` drops them.
- The service preset `opencode-web` exists but is **off**: set
  `programs.aiSandbox.services.opencode-web.enable = true` to run the opencode
  web UI as sandboxed systemd user units behind a compressing proxy that
  listens on `127.0.0.1` only (`proxy.listenAddress`; see "Ports").
  The units' `PATH` (`services.<name>.path`) defaults to the NixOS user
  `PATH` without your writable directories: `/run/wrappers/bin`,
  `/etc/profiles/per-user/<user>/bin` and `/run/current-system/sw/bin`.
  `opencode` is found there only on NixOS with
  `home-manager.useUserPackages = true`. Outside NixOS, or without
  `useUserPackages`, Home Manager puts it in `~/.nix-profile/bin`, the unit
  does not find it and restarts every 5 seconds: set the `PATH` to directories
  the sandbox cannot write that hold what the agent runs, for example store
  paths (read-only, owned by root):
  `programs.aiSandbox.services.opencode-web.path = ["${pkgs.opencode}/bin" "${pkgs.git}/bin" "${pkgs.coreutils}/bin" "/usr/bin" "/bin"];`.
  `--strict-broker-path` refuses a `PATH` entry the sandbox can write;
  `~/.nix-profile/bin` is reached through links you own, so prefer store paths.
  A switch that changes a service's profile, or the ai-sandbox base it
  extends, restarts the service's units: each carries the profiles' hashes as
  `X-Restart-Triggers`, so its unit file changes with them. The units work in
  `projectsDir` (`~/projects`) with read and write, so the `.git` of every
  repository below it is writable from inside, as for any agent you start
  there; list a repository whose hooks and config must stay out of reach (a
  bare repository of your config files, say) in `services.<name>.gitDirs`
  (see [Extra git directories](#extra-git-directories)).
- The profiles extend nono registry packs (`nolabs-ai/claude`, `nolabs-ai/opencode`,
  `nolabs-ai/pi`, `nolabs-ai/antigravity`; the claude and opencode ones
  through the ai-sandbox bases, which load the pack's hook and plugin), which
  nono must have before the first run. Pull each once, at the version
  pinned in `scripts/packs` of this repository (raw:
  `https://raw.githubusercontent.com/GRBurst/ai-sandbox/<ref>/scripts/packs`),
  for example `nono pull nolabs-ai/claude@0.1.4`. Without the pack nono starts
  nothing: it asks its registry whether the pack exists and names a `nono pull`
  line without a version; in a terminal it first offers to install the pack. Both
  give you the newest version, not the pinned one the profiles are tested with.
  `autoInstallPacks = true` (`NONO_AUTO_MIGRATE=1`) lets nono install that newest
  version unasked in your shells; the service units do not set the variable. A
  pack nono already has is left as it is.
  (nono 0.80.0 knows no such offer and fails with "base profile
  'nolabs-ai/claude' not found", whatever the option says.) The Home Manager
  activation only warns when a pack is missing or at another version, or when
  nono's pack list cannot be read, and names the same `nono pull` line; it
  never pulls.
- The sandboxed Claude has its own configuration directory, `~/.claude-sandbox`
  (see "The sandboxed Claude's own directory" under "Isolation"): log in once
  inside the sandbox.
- The sandboxed opencode reaches Claude through a Claude Code directory of its
  own, `~/.local/share/opencode/claude`, and gets nothing of `~/.claude` or
  `~/.codex` (see "opencode's own Claude directory" under "Isolation"): log in
  once inside its sandbox.

A project-directory variant is a harness profile with one more grant, with its
own aliases:

```nix
programs.aiSandbox.variants.pi_notes = {
  harness = "pi";
  suffix = "notes";
  allow = ["$HOME/src/notes"];
};
```

This gives the profile `pi-claude-notes` and the aliases `pi_notes` and
`pi_notes_nono`.

A harness can run shell lines before it starts, outside the sandbox, from every
alias of that harness (`pi`, `pi_nono`, `pi_notes`, `pi_notes_nono`, ...), for
example to start a local service and hand its address to the agent:

```nix
programs.aiSandbox.harnesses.pi.preStart = ''
  my-service-up
  export MY_SERVICE_URL=http://127.0.0.1:8080
'';
```

The lines are POSIX `sh`, written to a file in the store (checked with `dash -n`
at build time) that the alias sources after it creates its `TMPDIR` and before
it `exec`s the sandbox, so what they export reaches the harness. They read
`/dev/null` and their output goes to stderr, so `echo prompt | pi -p | jq` keeps
working; a failing command does not stop the harness, but `exit` does. Do not
leave `set -e` on: whether it stops the harness depends on the shell (`dash`
aborts, `bash` as `sh` ignores it inside `|| :`). The lines run in the alias's own
shell, so `cd` changes the harness's working directory (and its `--allow-cwd`
grant), and `set --` or `shift` clobbers the arguments: do not use them (a
`( ... )` subshell keeps a `cd` to itself, but exports nothing back). A background
process the hook starts must detach stdin, stdout and stderr (`cmd >/dev/null 2>&1 </dev/null &`), or `... 2>&1 | jq`
waits for it. To run a script, source it (`. ${script}`; its exports reach the
harness) or call it (`${script}`; they do not). The hook runs with the harness's `TMPDIR`, which the sandbox can write: give
a long-lived process it starts a `TMPDIR` of its own. `extraAliases` entries and `render.command` carry no hook,
and the files rendered for use without Nix carry none either. Without a hook the
aliases are unchanged.

`examples/existing-flake/` is this as a complete flake (an existing Home Manager
flake with the module added); the check `existing-flake-example` evaluates it.

The NixOS module `nixosModules.default` is separate and has its own
`programs.aiSandbox.enable`: it sets the kernel setting `dev.tty.legacy_tiocsti = 0`
(no TIOCSTI injection into the parent terminal), which the isolation relies on.
Import it in your NixOS configuration (`imports = [inputs.ai-sandbox.nixosModules.default];`
and `programs.aiSandbox.enable = true;`) next to the Home Manager module, which
you use as a Home Manager module of your users, standalone or through the NixOS
module of Home Manager. The two modules share only the option name; each
declares what it needs. With Home Manager outside NixOS there is no NixOS
module: set the kernel setting yourself, with the line "Without Nix" prints
(`printf '%s\n' 'dev.tty.legacy_tiocsti = 0' | sudo tee
/etc/sysctl.d/60-ai-sandbox.conf >/dev/null`, then `sudo sysctl --system`).

## Without Nix

Nix is not needed. Clone the repository
(`git clone https://github.com/GRBurst/ai-sandbox`) and run `scripts/install.sh
install`; `scripts/install.sh uninstall` removes what it wrote. Without Nix the
sandbox needs Linux with Landlock and unprivileged user namespaces, bash or
zsh, and only these tools. `scripts/deps` lists them and the check
`readme-deps` keeps the table and that file equal.

| binary | package | needed when | minimum |
| --- | --- | --- | --- |
| `bash` | `bash` | always | 4.4 |
| `jq` | `jq` | always | - |
| `nono` | `nono` | always | see `profiles/NONO_VERSION` |
| `install` | `coreutils` | always | GNU |
| `sha256sum` | `coreutils` | always | GNU |
| `bwrap` | `bubblewrap` | isolation | - |
| `socat` | `socat` | isolation | - |
| `git` | `git` | isolation | - |
| `setsid` | `util-linux` | isolation | - |
| `caddy` | `caddy` | services | - |
| `xdg-open` | `xdg-utils` | optional | - |

The harness CLIs themselves (`claude`, `opencode`, `pi`, `agy`) are not
installed: install those you select with `HARNESSES` yourself, on your `PATH`;
the aliases run them by name. The services need a systemd user session
(`systemctl --user`).

Install:

```sh
scripts/install.sh install                                   # defaults
HARNESSES=claude,pi GPU=0 scripts/install.sh install         # fewer harnesses, no GPU variants
SERVICES=opencode-web scripts/install.sh install             # also the opencode web UI units
```

Install also runs `nono pull` for each registry pack the installed profiles extend
that nono lacks (network access once; see the paragraph "The profiles extend nono registry packs" below). A pull wires
the pack into your agent's own configuration. For the selected harnesses:

- claude: `~/.claude/settings.json`, `~/.claude/plugins/known_marketplaces.json`,
  `~/.claude/plugins/installed_plugins.json`, the hook scripts under
  `~/.claude/plugins/marketplaces/nolabs-ai/` and a symlink under
  `~/.claude/plugins/cache/nolabs-ai/`;
- pi: `~/.pi/agent/settings.json` (its `packages` list);
- opencode: symlinks `~/.config/opencode/plugins/nono-sandbox.ts` and
  `~/.config/opencode/skills/nono-sandbox`;
- antigravity: `~/.gemini/config/plugins/nono/`, `~/.gemini/config/import_manifest.json`
  and the symlink `~/.agents/skills/nono-sandbox`;
- every pack: a marker file in `~/.config/nono/profile-drafts/`.

The claude wiring serves the `claude` you start without the sandbox; the
sandboxed one has its own directory, `~/.claude-sandbox`, and the sandboxed
opencode reaches Claude through `~/.local/share/opencode/claude`; install
creates each with the profiles that use it (see "The sandboxed Claude's own
directory" and "opencode's own Claude directory" under "Isolation").

`SERVICES=opencode-web` pulls the opencode pack even without `opencode` in
`HARNESSES`. `scripts/install.sh uninstall` runs `nono remove` for the packs it
pulled, which undoes this wiring; one that nono refuses (for example, a wired
file you edited) makes uninstall exit 1 and print the line to run.

Options (environment variables of `scripts/install.sh install`):

- `PREFIX` (default `~/.local`): the wrapper goes to `$PREFIX/bin/ai-sandbox-run`,
  the shell files to `$PREFIX/share/ai-sandbox/shell/`.
- `HARNESSES` (default `claude,opencode,pi,agy`): the harnesses whose profiles
  and aliases are installed; an unknown name is refused.
- `GPU` (default `1`): `0` leaves out the GPU variants (`claude_gpu`, `opencode_gpu`).
- `ISOLATION` (default `1`): `0` installs no wrapper and the `shell/aliases-nono.d/`
  aliases, which run nono only (and `services-nono/` units for services).
- `SERVICES` (default none): comma- or blank-separated web-UI services to install as
  systemd user units, for example `opencode-web`. Their working tree
  (`$HOME/projects`) must exist.
- `SERVICE_PATH` (default `/usr/local/bin:/usr/bin:/bin`): the `PATH` of the service
  units. The unit runs `opencode` with nono's `--strict-broker-path`, which
  refuses a `PATH` directory that a filesystem grant of the sandbox covers or
  that the user can write to. The installer refuses, and names the entry, when
  an entry is missing, writable by you, owned by you (you could make it
  writable again), inside the service's working tree or inside a read-write
  grant of its profile (a layer's, when one installs it; not the profiles it
  extends), or when the command is not found on it, instead of
  installing a unit that never starts. So `~/.local/bin`, an npm prefix of
  yours or a directory under `$HOME/projects` does not work: install the
  command in a directory only root can write, or point `SERVICE_PATH` at such
  directories.
- `PROXY_LISTEN` (default `127.0.0.1`): the address the services' proxies bind,
  as `proxy.listenAddress` with Nix. The default serves this machine only;
  `0.0.0.0` binds every interface (see "Ports"). Anything but an IPv4 or IPv6
  address (no brackets, zone or port) is refused.
- `XDG_CONFIG_HOME`, `XDG_DATA_HOME` and `XDG_CACHE_HOME` are honoured: the nono
  profiles go to `$XDG_CONFIG_HOME/nono/profiles/`, the units to
  `$XDG_CONFIG_HOME/systemd/user/`, the manifest to `$XDG_DATA_HOME/ai-sandbox/`,
  and the per-command cache directories (made `0700`) under `$XDG_CACHE_HOME`;
  the bases' own directories are `$HOME/.claude-sandbox` (claude) and
  `$HOME/.local/share/opencode/claude` (opencode), also `0700`.
  All of them, and `PREFIX`, must be absolute paths of letters, digits and
  `. _ + @ -` only.

The installer records `HARNESSES`, `GPU`, `ISOLATION`, `SERVICES`,
`SERVICE_PATH` and `PROXY_LISTEN` when you set them
(`$XDG_DATA_HOME/ai-sandbox/options`, one `NAME=VALUE` line each, removed by
`scripts/install.sh uninstall`). A later run reuses the recorded value of an option you leave
empty or unset, and prints the ones it reused, so a plain `scripts/install.sh install`
repeats the last install. Set an option to change it, or to `default` to take
the default and drop it from the record (`SERVICES=default` removes the
services). `PREFIX` and the XDG directories are not recorded: give them again
(a run with another `PREFIX` or `XDG_CONFIG_HOME` refuses the manifest of the
old one).

The installer never edits a shell rc file and never runs `sudo`, `systemctl` or
`nix`. It checks everything before it writes the first file, so a refusal (a
missing tool, a file that is not yours, a file or a directory you cannot write
where a directory must go, a bad `SERVICE_PATH`, a value that looks like a
placeholder, `@NAME@`) leaves nothing half installed; the one exception is a
registry pack pull that fails after an earlier pull succeeded (the installer keeps
the packs it pulled, recorded, and names the line to run); a failure it cannot
foresee (a full disk) keeps a partial manifest, so `scripts/install.sh uninstall` still finds
what was written. It prints what is left to you:

- the line to add to `~/.bashrc` or `~/.zshrc`:
  `. $PREFIX/share/ai-sandbox/shell/aliases.sh`;
- with `ISOLATION=1` and `$PREFIX/bin` not on your `PATH`, a hint to add it
  (the aliases run `ai-sandbox-run` from there);
- with `SERVICES`, `systemctl --user daemon-reload` and
  `systemctl --user enable --now <units>`, and the address and port the proxy
  then listens on (`PROXY_LISTEN`; off loopback, with a reminder to keep the
  port closed in your firewall).
  On a reinstall that changed a unit, or the Caddyfile, profile or wrapper it
  uses, also `systemctl --user try-restart
  <units>`: a running unit keeps its old state until it restarts;
- the kernel setting the NixOS module makes, as a line that writes the pinned
  setting itself, so root does not copy a file out of your checkout:
  `printf '%s\n' 'dev.tty.legacy_tiocsti = 0' | sudo tee
  /etc/sysctl.d/60-ai-sandbox.conf >/dev/null`, then `sudo sysctl --system`
  (the installer refuses a `sysctl/60-ai-sandbox.conf` that holds anything
  else).

Files that exist, are not in the manifest and differ are never overwritten (the
install stops and names them); `scripts/install.sh uninstall` removes exactly the files of
the manifest and the nono packs the installer pulled (see below), and leaves directories it created. It refuses, and tells you to
run `systemctl --user disable --now <units>` first, while a service unit it
would remove is enabled (an uninstall, or a reinstall that leaves its service
out, such as `SERVICES=default`; the message then names the `SERVICES` value
that keeps it): removing the file of a running service would leave it running
unseen. Enabled means a link of `systemctl --user enable` under the unit
directory, or of `enable --runtime` under `$XDG_RUNTIME_DIR/systemd/user`. A
unit you started by hand shows nothing the installer can see: stop it yourself.

Layering without Nix: nono's `extends` only adds, so put a profile that extends
a shipped one in a directory of your own (see `examples/without-nix/`, whose
`pi-claude-notes.json` extends `pi-claude`), register the directory as a layer,
and define the alias with `variant.sh`:

```sh
scripts/install.sh install --layer notes=$HOME/ai-layers   # *.json of that directory, later layers win
. ~/.local/share/ai-sandbox/shell/variant.sh
ai_sandbox_variant pi_notes pi pi-claude-notes             # defines pi_notes and pi_notes_nono
```

Layers are recorded like the options, so a plain `scripts/install.sh install` reapplies them; to drop one,
delete its line from `$XDG_DATA_HOME/ai-sandbox/layers` (or uninstall, which
removes the record) and install again. `variant.sh`
(sourced by bash and zsh) builds exactly the alias strings the Nix module does;
put both lines in your rc file. The same
variant with Nix is `programs.aiSandbox.variants.pi_notes` (see above), which
flattens the chain to one `extends`. With `ISOLATION=0` there is no wrapper,
and `pi_notes` would run `ai-sandbox-run` and fail with "not found"; define the
nono-only alias instead:
`alias pi_notes="$(ai_sandbox_alias_string --nono-only pi pi-claude-notes)"`.

The profiles extend nono registry packs. nono itself offers only the newest
version of a missing one, so `scripts/install.sh install` pulls each pack
an installed profile extends that nono does not have, at the version
`scripts/packs` pins (`nono pull <pack>@<version>`: nono checks the pack's
signature and wires it into the agent's own configuration, such as its hooks).
The `claude` and `opencode` profiles extend the shipped bases
`ai-sandbox-claude` and `ai-sandbox-opencode` instead of the packs
(`install/bases.json` maps each shipped base to the pack it re-bases): the
installer installs a base with any profile that extends it (a service's too),
unless a layer provides a profile of that name, and pulls its pack, whose hook
and nono plugin the base uses.
That needs network access once. The pulls come after every check and before
the first file; offline, the install stops and names the `nono pull` line to
run later. A pack nono already has, at any version, is left as it is (a
warning names a version other than the pinned one). The installer records the
packs it pulled (`$XDG_DATA_HOME/ai-sandbox/packs`, also when a later pull
fails), and `scripts/install.sh uninstall` removes exactly those with
`nono remove`, which undoes their wiring; a reinstall with fewer harnesses
keeps them until then. A pack that a layer's profile extends and
`scripts/packs` does not pin is not pulled: a warning names the line.

Trust: nono verifies each pack's Sigstore keyless signature and that its
signer's GitHub owner is the pack's namespace (`nolabs-ai`). `scripts/packs`
pins the version, not a content hash, so a same-version republish or a registry
rollback is not caught. `NONO_REGISTRY` in your environment redirects the pulls
(still signature-checked). A kill between a successful pull and the record
write leaves that pack unrecorded: uninstall keeps it, and `nono remove` it by hand.

What you do not get without Nix:

- No typed options and no assertions at evaluation: the installer preflights its
  inputs, `variant.sh` refuses a bad `TMPDIR` fallback, nothing else is validated.
- No render-time hooks (`editor.*`, `profileDefaults`, `packDefaults`): add
  grants with an `extends` profile. Removing a shipped grant is not possible
  (nono has no removal); copy the profile under a new name and own it.
- No activation: directories are made once at install; re-run `scripts/install.sh install`
  after a `git pull` (it reuses the recorded options and layers; that is also
  how profiles nono rewrote are restored).
- No generations or rollback: `scripts/install.sh uninstall` is the way back.
- Distribution versions of nono, bubblewrap, socat and caddy, with the minimums
  above, instead of a pinned closure.
- The sysctl file is installed by hand (see the printed lines).
- bash and zsh only (fish aliases need Home Manager).
- No pre-start hooks (`harnesses.<name>.preStart`): run the command before the
  alias yourself, or write your own alias around it.

## Options

All under `programs.aiSandbox`. The check `readme-options` keeps this table
and the option tree in step. A `—` in the Default column means the option is
required, no default: you or a preset must set it. The NixOS module
(`nixosModules.default`) has one option of its own, `programs.aiSandbox.enable`,
which sets the kernel setting `dev.tty.legacy_tiocsti = 0`; the table is
the Home Manager module's.

| Option | Default | Meaning |
| --- | --- | --- |
| `autoInstallPacks` | `false` | Set `NONO_AUTO_MIGRATE=1`, so nono installs a missing pack that a profile extends without asking: the newest version, not the pinned one. Off, nothing starts until the pack is there: pull it (see "Install with Nix"); in a terminal nono offers the newest version |
| `editor.appName` | `"nvf"` | The editor's `NVIM_APPNAME`; its XDG dirs are named after it. |
| `editor.enable` | `false` | Grant the editor to every profile: its state and cache dirs and a per-profile runtime dir. |
| `editor.readFile` | `[ ]` | Single files every profile may read while the editor grants are on (e.g. a theme mode file). |
| `enable` | `false` | Run AI agents through the nono sandbox. |
| `extraAliases` | `{ }` | Additional aliases; one overrides the generated alias of the same name (e.g. for extra `nono run` flags). |
| `gpu.args` | `[ "--allow-gpu" ]` | Extra `nono run` flags of the GPU aliases only; `--allow-gpu` belongs here, not in `nonoArgs`. Prefer the `credentials` option to `--credential`; V14 and V16 check `--credential` and `--allow-domain` here. |
| `gpu.display` | `true` | Also grant what a windowed GPU application needs (X11 cookie, POSIX shared memory); `false` for headless compute. X11 has no client isolation. |
| `gpu.enable` | `true` | Generate a GPU twin (`<profile>-gpu`) for each entry of `gpu.variants`, under its own alias; the default aliases stay without GPU. |
| `gpu.variants` | `claude_gpu`, `opencode_gpu` | GPU alias name mapped to the harness it shadows; the twin extends the base's pack (or its ai-sandbox base), not the base profile. |
| `harnessProfiles` | read-only | The command of every enabled harness mapped to its profile name, also while the module is off; twins and variants not included. |
| `harnesses.<name>.allow` | `[ ]` | Read+write paths. |
| `harnesses.<name>.allowDomain`, `packDefaults.<name>.allowDomain`, `profileDefaults.allowDomain`, `services.<name>.profile.allowDomain`, `variants.<name>.allowDomain` | `null` | `network.allow_domain`: the hosts the sandbox may reach (names, `*.example.com` or `*`, never a URL). With no entry at all (`null` or `[ ]`) egress is **unrestricted**; no egress is `denyDomain = [ "*" ]`. |
| `harnesses.<name>.allowFile` | `[ ]` | Read+write single files. |
| `harnesses.<name>.allowVars`, `packDefaults.<name>.allowVars`, `services.<name>.profile.allowVars`, `variants.<name>.allowVars` | `null` | Replace the inherited `allowVars` list whole (`[ ]` included); `null` inherits. A non-empty list is exclusive: only matching variables pass, and `denyVars` still wins. |
| `harnesses.<name>.caseInsensitiveVars`, `packDefaults.<name>.caseInsensitiveVars`, `services.<name>.profile.caseInsensitiveVars`, `variants.<name>.caseInsensitiveVars` | `null` | Replace the inherited case-insensitive matching; `null` inherits. |
| `harnesses.<name>.credentialProviders.<name>.apiHosts`, `packDefaults.<name>.credentialProviders.<name>.apiHosts`, `profileDefaults.credentialProviders.<name>.apiHosts`, `services.<name>.profile.credentialProviders.<name>.apiHosts`, `variants.<name>.credentialProviders.<name>.apiHosts` | — | The origins the captured token is injected for; non-empty, each `https://<host>[:<port>]` without a path, a name and no IP address (V11), and none the origin of a token endpoint (V16). |
| `harnesses.<name>.credentialProviders.<name>.credentialFormat`, `packDefaults.<name>.credentialProviders.<name>.credentialFormat`, `profileDefaults.credentialProviders.<name>.credentialFormat`, `services.<name>.profile.credentialProviders.<name>.credentialFormat`, `variants.<name>.credentialProviders.<name>.credentialFormat` | `null` | Template containing `{}` shaping the token (V8 requires `{}`). |
| `harnesses.<name>.credentialProviders.<name>.extraConfig`, `packDefaults.<name>.credentialProviders.<name>.extraConfig`, `profileDefaults.credentialProviders.<name>.extraConfig`, `services.<name>.profile.credentialProviders.<name>.extraConfig`, `variants.<name>.credentialProviders.<name>.extraConfig` | `{ }` | Pass-through for `credential_store` and `helpers`; a managed key, a key outside that list or `response_body` fails V10. |
| `harnesses.<name>.credentialProviders.<name>.injectHeader`, `packDefaults.<name>.credentialProviders.<name>.injectHeader`, `profileDefaults.credentialProviders.<name>.injectHeader`, `services.<name>.profile.credentialProviders.<name>.injectHeader`, `variants.<name>.credentialProviders.<name>.injectHeader` | `null` | The header the captured token is injected into. |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.host`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.host`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.host`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.host`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.host` | — | The token endpoint's origin, `https://<host>[:<port>]` without a path, a name and no IP address (V11), and not the origin of an API host, an `upstream` or an active built-in service (V16). List every endpoint that returns tokens to the client. |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.path`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.path`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.path`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.path`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.path` | — | The token endpoint's exact path: it starts with `/` and has no wildcard, query or fragment, and the same host and path occur once in the profile (V11). |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.requestBody`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.requestBody`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.requestBody`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.requestBody`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.requestBody` | `null` | The request body shape sent to the token endpoint: `auto`, `json` or `form`. |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.requestNonceFields`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.requestNonceFields`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.requestNonceFields`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.requestNonceFields`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.requestNonceFields` | `[ ]` | The fields of the token request (e.g. `refresh_token`) in which nono replaces a phantom token by the real one before it forwards the request; every other field is forwarded as it is. |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.format`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.format`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.format`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.format`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.format` | `null` | Template containing `{}`; needs `kind = "opaque"` (V11). |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.kind`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.kind`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.kind`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.kind`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.kind` | `"opaque"` | Whether the field is an opaque string or a JWT (`jwt`). |
| `harnesses.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.path`, `packDefaults.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.path`, `profileDefaults.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.path`, `services.<name>.profile.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.path`, `variants.<name>.credentialProviders.<name>.tokenEndpoints.*.responseFields.*.path` | — | The field's dotted path inside the JSON token response; non-empty, and the list itself non-empty (V11). List **every** field that carries a token: an unlisted one reaches the sandbox as the real token (nono refuses the response only for an unlisted `access_token`, `refresh_token` or `id_token`). The same holds for a form-urlencoded response, which nono 0.80.0 refuses altogether. A path cannot run through a JSON array: nono replaces no field there, listed or not, so the real token passes. For an `access_token`, `refresh_token` or `id_token` there nono 0.84.0 refuses the response, 0.80.0 only if the field is not listed. |
| `harnesses.<name>.credentialProviders.<name>.type`, `packDefaults.<name>.credentialProviders.<name>.type`, `profileDefaults.credentialProviders.<name>.type`, `services.<name>.profile.credentialProviders.<name>.type`, `variants.<name>.credentialProviders.<name>.type` | `"oauth_capture"` | The provider type; the only one nono 0.80.0 and 0.84.0 know. |
| `harnesses.<name>.credentialRoutes.<name>.baseUrlEnvVar`, `packDefaults.<name>.credentialRoutes.<name>.baseUrlEnvVar`, `profileDefaults.credentialRoutes.<name>.baseUrlEnvVar`, `services.<name>.profile.credentialRoutes.<name>.baseUrlEnvVar`, `variants.<name>.credentialRoutes.<name>.baseUrlEnvVar` | `null` | The environment variable naming the proxy's base URL on the route. nono captures and swaps no phantom token there. It also answers 407 to a request without its own proxy login, and ordinary clients send that to this address only when some upstream or API host of the profile (in nono 0.84.0 also a token endpoint) is on loopback. So let OAuth clients use the real `https://` address. Do not take the `<NAME>_BASE_URL` of another entry: that is one variable for two addresses, and only one arrives. |
| `harnesses.<name>.credentialRoutes.<name>.envVar`, `packDefaults.<name>.credentialRoutes.<name>.envVar`, `profileDefaults.credentialRoutes.<name>.envVar`, `services.<name>.profile.credentialRoutes.<name>.envVar`, `variants.<name>.credentialRoutes.<name>.envVar` | `null` | No effect: nono 0.80.0 and 0.84.0 set no variable for a route's phantom token; the client gets that token from the token endpoint. The variable of the route's address is `baseUrlEnvVar`. |
| `harnesses.<name>.credentialRoutes.<name>.extraConfig`, `packDefaults.<name>.credentialRoutes.<name>.extraConfig`, `profileDefaults.credentialRoutes.<name>.extraConfig`, `services.<name>.profile.credentialRoutes.<name>.extraConfig`, `variants.<name>.credentialRoutes.<name>.extraConfig` | `{ }` | Pass-through for `endpoint_policy`; a managed key, a key outside that list or `response_body` fails V10. |
| `harnesses.<name>.credentialRoutes.<name>.provider`, `packDefaults.<name>.credentialRoutes.<name>.provider`, `profileDefaults.credentialRoutes.<name>.provider`, `services.<name>.profile.credentialRoutes.<name>.provider`, `variants.<name>.credentialRoutes.<name>.provider` | — | The key of `credentialProviders` this route binds; an unknown key fails V12, a provider without a route fails V13. |
| `harnesses.<name>.credentialRoutes.<name>.upgrades.*.origin`, `packDefaults.<name>.credentialRoutes.<name>.upgrades.*.origin`, `profileDefaults.credentialRoutes.<name>.upgrades.*.origin`, `services.<name>.profile.credentialRoutes.<name>.upgrades.*.origin`, `variants.<name>.credentialRoutes.<name>.upgrades.*.origin` | — | The origin a WebSocket may be opened to; one of the provider's `apiHosts` (V12). `upgrades` is an allowlist: the route lets no other WebSocket through, and none with `[ ]`. |
| `harnesses.<name>.credentialRoutes.<name>.upgrades.*.path`, `packDefaults.<name>.credentialRoutes.<name>.upgrades.*.path`, `profileDefaults.credentialRoutes.<name>.upgrades.*.path`, `services.<name>.profile.credentialRoutes.<name>.upgrades.*.path`, `variants.<name>.credentialRoutes.<name>.upgrades.*.path` | — | The exact path (no wildcards) the WebSocket may be opened on, starting with `/` (V12). |
| `harnesses.<name>.credentials`, `packDefaults.<name>.credentials`, `profileDefaults.credentials`, `services.<name>.profile.credentials`, `variants.<name>.credentials` | `null` | `network.credentials`: `null` inherits (the lower layer's, then the extended profile's), `[ ]` clears it, a non-empty list activates those routes plus every auto-activating `customCredentials` entry; `[ ]` with activating entries fails V2. |
| `harnesses.<name>.customCredentials.<name>.activate`, `packDefaults.<name>.customCredentials.<name>.activate`, `profileDefaults.customCredentials.<name>.activate`, `services.<name>.profile.customCredentials.<name>.activate`, `variants.<name>.customCredentials.<name>.activate` | `true` | Add this credential's route key to `network.credentials` (Nix-only coupling; the key is stripped from the JSON). |
| `harnesses.<name>.customCredentials.<name>.credentialFormat`, `packDefaults.<name>.customCredentials.<name>.credentialFormat`, `profileDefaults.customCredentials.<name>.credentialFormat`, `services.<name>.profile.customCredentials.<name>.credentialFormat`, `variants.<name>.customCredentials.<name>.credentialFormat` | `null` | Template containing `{}` shaping the token (V8 requires `{}`). |
| `harnesses.<name>.customCredentials.<name>.credentialKey`, `packDefaults.<name>.customCredentials.<name>.credentialKey`, `profileDefaults.customCredentials.<name>.credentialKey`, `services.<name>.profile.customCredentials.<name>.credentialKey`, `variants.<name>.customCredentials.<name>.credentialKey` | `null` | Keystore name, or an `env://`, `file://`, `op://`, `bw://`, `keyring://`, `apple-password://` or `cmd://` source. Every source but `env://` needs `envVar` (V7). The variable of an `env://` source, and `BW_SESSION` with a `bw://` one, is denied to the sandbox, whatever `denyVars` says. `cmd://` also needs a `credential_capture` entry the extended profile declares. |
| `harnesses.<name>.customCredentials.<name>.endpointRules.*.method`, `packDefaults.<name>.customCredentials.<name>.endpointRules.*.method`, `profileDefaults.customCredentials.<name>.endpointRules.*.method`, `services.<name>.profile.customCredentials.<name>.endpointRules.*.method`, `variants.<name>.customCredentials.<name>.endpointRules.*.method` | — | The HTTP method the rule allows (`*` is any). Rules limit the credential, **not the traffic**: over HTTPS, a request that matches none still reaches the upstream, without the credential. To refuse it, use `extraConfig.endpoint_policy` instead (V15; example below). |
| `harnesses.<name>.customCredentials.<name>.endpointRules.*.path`, `packDefaults.<name>.customCredentials.<name>.endpointRules.*.path`, `profileDefaults.customCredentials.<name>.endpointRules.*.path`, `services.<name>.profile.customCredentials.<name>.endpointRules.*.path`, `variants.<name>.customCredentials.<name>.endpointRules.*.path` | — | The path the rule allows; `*` matches one segment, `**` any number. |
| `harnesses.<name>.customCredentials.<name>.envVar`, `packDefaults.<name>.customCredentials.<name>.envVar`, `profileDefaults.customCredentials.<name>.envVar`, `services.<name>.profile.customCredentials.<name>.envVar`, `variants.<name>.customCredentials.<name>.envVar` | `null` | The phantom token's environment variable name; required for the `op://`, `bw://`, `apple-password://`, `keyring://`, `file://` and `cmd://` schemes (V7). With an `env://` source and no `envVar` the sandbox gets no variable at all; it may be the source's own name. |
| `harnesses.<name>.customCredentials.<name>.extraConfig`, `packDefaults.<name>.customCredentials.<name>.extraConfig`, `profileDefaults.customCredentials.<name>.extraConfig`, `services.<name>.profile.customCredentials.<name>.extraConfig`, `variants.<name>.customCredentials.<name>.extraConfig` | `{ }` | Pass-through for the niche nono keys (`auth`, `aws_auth`, `spiffe`, `endpoint_policy`, `rate_limit`, `phantom_format`, `proxy`, `tls_ca`, `tls_client_cert`, `tls_client_key`); a managed key, a key outside that list or `response_body` fails V10, an `endpoint_policy` next to `endpointRules` V15. With `aws_auth`, nono signs with its own AWS keys, whose variables are denied to the sandbox; a client that insists on keys gets dummies through `setVars`. Give that AWS key no right to actions whose response holds credentials (see below). nono sends the values of `auth.extra_params` as they are written, so put no secret there. |
| `harnesses.<name>.customCredentials.<name>.injectHeader`, `packDefaults.<name>.customCredentials.<name>.injectHeader`, `profileDefaults.customCredentials.<name>.injectHeader`, `services.<name>.profile.customCredentials.<name>.injectHeader`, `variants.<name>.customCredentials.<name>.injectHeader` | `null` | The header the token is injected into; only with `injectMode = "header"` (V9). |
| `harnesses.<name>.customCredentials.<name>.injectMode`, `packDefaults.<name>.customCredentials.<name>.injectMode`, `profileDefaults.customCredentials.<name>.injectMode`, `services.<name>.profile.customCredentials.<name>.injectMode`, `variants.<name>.customCredentials.<name>.injectMode` | `"header"` | How nono injects the token: `header`, `url_path`, `query_param` or `basic_auth`. |
| `harnesses.<name>.customCredentials.<name>.pathPattern`, `packDefaults.<name>.customCredentials.<name>.pathPattern`, `profileDefaults.customCredentials.<name>.pathPattern`, `services.<name>.profile.customCredentials.<name>.pathPattern`, `variants.<name>.customCredentials.<name>.pathPattern` | `null` | Path pattern containing `{}`; required with `injectMode = "url_path"` (V9). |
| `harnesses.<name>.customCredentials.<name>.pathReplacement`, `packDefaults.<name>.customCredentials.<name>.pathReplacement`, `profileDefaults.customCredentials.<name>.pathReplacement`, `services.<name>.profile.customCredentials.<name>.pathReplacement`, `variants.<name>.customCredentials.<name>.pathReplacement` | `null` | Replacement path; only with `injectMode = "url_path"` (V9). |
| `harnesses.<name>.customCredentials.<name>.queryParamName`, `packDefaults.<name>.customCredentials.<name>.queryParamName`, `profileDefaults.customCredentials.<name>.queryParamName`, `services.<name>.profile.customCredentials.<name>.queryParamName`, `variants.<name>.customCredentials.<name>.queryParamName` | `null` | Query parameter name; required with `injectMode = "query_param"` (V9). |
| `harnesses.<name>.customCredentials.<name>.redeemPhantoms`, `packDefaults.<name>.customCredentials.<name>.redeemPhantoms`, `profileDefaults.customCredentials.<name>.redeemPhantoms`, `services.<name>.profile.customCredentials.<name>.redeemPhantoms`, `variants.<name>.customCredentials.<name>.redeemPhantoms` | `[ ]` | Names of credentials, not tokens: a phantom token of one of them, sent by the caller in a request header, is replaced by the real one on this route. Cannot ride `aws_auth` or `spiffe` (V6). |
| `harnesses.<name>.customCredentials.<name>.upstream`, `packDefaults.<name>.customCredentials.<name>.upstream`, `profileDefaults.customCredentials.<name>.upstream`, `services.<name>.profile.customCredentials.<name>.upstream`, `variants.<name>.customCredentials.<name>.upstream` | — | The upstream the phantom token is injected for: `https://<host>[:<port>][/<path>]`, or `http://` on `127.0.0.1`, `localhost` or `[::1]`; no `user@`, `?`, `#`, backslash or whitespace (V3). A non-loopback IP literal fails V4. |
| `harnesses.<name>.deny` | `[ ]` | Paths denied on top of `profileDefaults.deny`. |
| `harnesses.<name>.denyDomain`, `packDefaults.<name>.denyDomain`, `profileDefaults.denyDomain`, `services.<name>.profile.denyDomain`, `variants.<name>.denyDomain` | `null` | `network.deny_domain`: the hosts the sandbox may not reach, whatever `allowDomain` says; `[ "*" ]` blocks all egress. |
| `harnesses.<name>.denyVars`, `packDefaults.<name>.denyVars`, `services.<name>.profile.denyVars`, `variants.<name>.denyVars` | `null` | Replace the inherited `denyVars` list whole (`[ ]` included), so repeat what must stay denied; `null` inherits. On a variant with `x11`, an inherited list loses `DISPLAY`; an explicit variant list does not. The variables that hold the secrets of `customCredentials` are always added. |
| `harnesses.<name>.enable` | `true` | Generate this harness's profile and aliases. |
| `harnesses.<name>.exclude` | `[ ]` | `groups.exclude`: inherited groups unrelated to what the agent needs. |
| `harnesses.<name>.include` | `[ ]` | `groups.include` for packs whose own group list is incomplete on NixOS. |
| `harnesses.<name>.pack` | — | The nono registry pack the profile extends (its single `extends` entry); the presets set it; `nolabs-ai/claude` and `nolabs-ai/opencode` are re-based as `ai-sandbox-claude` and `ai-sandbox-opencode`, which the profile extends instead. |
| `harnesses.<name>.package` | `null` | The harness's CLI, installed while the harness and the module are on; must provide `bin/<name>`. `null` installs nothing. |
| `harnesses.<name>.preStart` | `""` | POSIX `sh` lines every alias of the harness (`_nono` twin and variants included; not `extraAliases`) sources outside the sandbox before it starts; exports reach the harness, failures do not stop it, `exit` does. Nix only. |
| `harnesses.<name>.profileName` | — | Name of the generated nono profile; the presets set it. |
| `harnesses.<name>.read` | `[ ]` | Read-only paths. |
| `harnesses.<name>.readFile` | `[ ]` | Read-only single files. |
| `harnesses.<name>.readsSharedSkills` | `false` | Add a read grant on `sharedSkillsDir` (the harness scans it and its pack does not grant it). |
| `harnesses.<name>.setVars` | `{ }` | Environment variables set inside the sandbox (nono expands `$XDG_*` and `$HOME`); a `null` value deletes an inherited key. |
| `harnesses.<name>.unixSocketSubtreeBind` | `[ ]` | Extra connect+bind socket subtrees under unix mediation. |
| `isolation.bwrap` | `null` | The bwrap the isolation runs: an absolute path or a package providing `bin/bwrap`; `null` is the store's bubblewrap. For a host where that bwrap fails and another works with the same arguments. |
| `isolation.enable` | `true` | The namespace isolation around nono (`ai-sandbox-run`): hides the runtime dir, the sockets of the system in `/run`, other processes, the host `/tmp` and every terminal but the agent's own; read-only git hooks and config. Adds an `<alias>_nono` twin of every alias but a variant with `gitDirs`. Needs `nono.enable`. |
| `isolation.layers` | all eight | The isolation layers on by default (`session`, `docker`, `system`, `pid`, `tmp`, `git`, `userns`, `terminal`); `AI_SANDBOX_RELAX` turns them off for one run. |
| `isolation.runPaths` | `[ ]` | Further entries of `/run` an agent sees while `docker` or `system` hides the rest, for example `/run/postgresql`: every socket the host has or later makes there. Absolute paths below `/run`, not below `/run/user`; one that does not exist is skipped. |
| `nono.enable` | `true` | Run the generated aliases and `render.command` through nono. `false`, which needs `isolation.enable = false` too, runs every harness without any sandbox (the private `TMPDIR` and `preStart` stay); profiles, services and packages are unchanged. Nix only. |
| `nonoArgs` | `[ "--allow-cwd" ]` | Extra `nono run` flags of every generated alias; path grants belong in the profile, not here. Prefer the `credentials` option to `--credential`; V14 and V16 check `--credential` and `--allow-domain` here. |
| `packDefaults.<name>.allow` | `[ ]` | Read+write paths of every profile of the pack `<name>`. |
| `packDefaults.<name>.allowFile` | `[ ]` | Read+write single files of every profile of the pack. |
| `packDefaults.<name>.deny` | `[ ]` | Paths denied on top of `profileDefaults.deny`. |
| `packDefaults.<name>.read` | `[ ]` | Read-only paths of every profile of the pack. |
| `packDefaults.<name>.readFile` | `[ ]` | Read-only single files of every profile of the pack. |
| `packDefaults.<name>.setVars` | `{ }` | Environment variables set inside the sandbox (nono expands `$XDG_*` and `$HOME`); a `null` value deletes an inherited key. |
| `packDefaults.<name>.unixSocketSubtreeBind` | `[ ]` | Extra connect+bind socket subtrees under unix mediation. |
| `package` | `pkgs.nono` | The nono sandbox CLI, of any version: see [The nono version](#the-nono-version). |
| `profileDefaults.allow` | `[ ]` | Read+write paths every profile is granted. |
| `profileDefaults.allowVars` | `[ ]` | An exclusive allowlist of environment variables (`*` is a wildcard): when non-empty, only matching variables pass, so list `HOME` and `PATH` too, and `denyVars` still wins. `[ ]` is no allowlist (every variable not denied passes). A higher layer's list replaces this one. |
| `profileDefaults.caseInsensitiveVars` | `false` | Match the allow and deny lists case-insensitively. |
| `profileDefaults.deny` | `[ ]` | Paths every profile denies (Landlock cannot deny inside an allow). |
| `profileDefaults.denyVars` | `[ "WAYLAND_DISPLAY" "DISPLAY" ]` | Environment variables stripped from every profile whose higher layers set no `denyVars`: a list set there replaces this one, so repeat what must stay denied. The default makes the harness copy through the terminal (OSC 52). `denyVars` beats `allowVars`. The variables that hold the secrets of `customCredentials` are always added. |
| `profileDefaults.read` | `[ ]` | Read-only paths every profile is granted. |
| `profileDefaults.readFile` | `[ ]` | Read-only single files every profile is granted. |
| `profileDefaults.setVars` | `{ }` | Environment variables set inside every sandbox (nono expands `$XDG_*` and `$HOME`); a higher layer can replace or delete a key. |
| `projectsDir` | `"$HOME/projects"` | The services' static work tree, spelled `$HOME`-relative as nono expands it. |
| `render.command` | read-only | Renders a sandboxed command line (`{command, profile, ...}`) to the string an alias holds; for helpers that run a harness in another harness's profile. |
| `runPackage` | read-only | The `ai-sandbox-run` wrapper built from `package`, `isolation.layers`, `isolation.runPaths` and `isolation.bwrap`; for modules that start a sandboxed command outside the aliases. |
| `serviceUnits` | read-only | Every enabled service mapped to the systemd user units it generates (with the proxy, `<name>-proxy`); for runtime verifiers. |
| `services.<name>.backendPort` | — | Loopback port the backend binds; the profile's only `network.listen_port`. |
| `services.<name>.backendUnit` | `"<name>"` | The unit that binds `backendPort`; the proxy is ordered against it. |
| `services.<name>.dataDirs` | `[ ]` | Absolute dirs created 0700 at activation (nono drops a grant whose path does not exist). |
| `services.<name>.enable` | `false` | Run the service: its sandboxed systemd user units and, with `proxy.enable`, the proxy. |
| `services.<name>.gitDirs` | `[ ]` | Git dirs below the service's grants whose hooks, config and `info/` the isolation holds read-only (`--git-dir`), as a variant's `gitDirs`. Absolute or `$HOME/...`; grants nothing; needs the isolation's `git` layer; a missing one fails the units. See [Extra git directories](#extra-git-directories). |
| `services.<name>.listenPort` | — | Port the proxy listens on, the one a browser connects to; never opened in a firewall by this module. |
| `services.<name>.path` | the NixOS user `PATH` | `PATH` of the sandboxed units; must contain nothing the sandbox can write. |
| `services.<name>.profile.allow` | `[ ]` | Read+write paths. |
| `services.<name>.profile.allowFile` | `[ ]` | Read+write single files. |
| `services.<name>.profile.deny` | `[ ]` | Paths denied on top of `profileDefaults.deny`. |
| `services.<name>.profile.exclude` | `[ ]` | `groups.exclude`: inherited groups unrelated to what the agent needs. |
| `services.<name>.profile.include` | `[ ]` | `groups.include` for packs whose own group list is incomplete on NixOS. |
| `services.<name>.profile.pack` | — | The nono registry pack the service's profile extends (its single `extends` entry); `nolabs-ai/claude` and `nolabs-ai/opencode` are re-based as `ai-sandbox-claude` and `ai-sandbox-opencode`. |
| `services.<name>.profile.read` | `[ ]` | Read-only paths. |
| `services.<name>.profile.readFile` | `[ ]` | Read-only single files. |
| `services.<name>.profile.readsSharedSkills` | `false` | Add a read grant on `sharedSkillsDir`. |
| `services.<name>.profile.setVars` | `{ }` | Environment variables set inside the sandbox (nono expands `$XDG_*` and `$HOME`); a `null` value deletes an inherited key. |
| `services.<name>.profile.unixSocketSubtreeBind` | `[ ]` | Extra connect+bind socket subtrees under unix mediation. |
| `services.<name>.proxy.enable` | `true` | Front the backend with a compressing Caddy proxy on `listenPort`. |
| `services.<name>.proxy.listenAddress` | `"127.0.0.1"` | Address the proxy binds: an IPv4 or IPv6 address; the default serves this machine only, `"0.0.0.0"` (the one spelling of every interface) exposes the agent. |
| `services.<name>.proxy.package` | `pkgs.caddy` | The reverse proxy that terminates the browser connection. |
| `services.<name>.units.<name>.description` | — | The unit's `Description`. |
| `services.<name>.units.<name>.env` | `{ }` | Extra `Environment=` entries (`PATH`, `TMPDIR` and `AI_SANDBOX_RELAX` are set by the module). |
| `services.<name>.units.<name>.exec` | — | The command nono runs inside the sandbox (argv, joined with spaces). |
| `services.<name>.units.<name>.extraService` | `{ }` | Extra `[Service]` settings (`Type`, `Restart`, `ExecStartPre`, ...). |
| `services.<name>.units.<name>.extraUnit` | `{ }` | Extra `[Unit]` settings (ordering against the service's other units). |
| `services.<name>.workdir` | `projectsDir`, expanded | Absolute working tree of the units (`--workdir`); the profile must grant it. |
| `sharedSkillsDir` | `"$HOME/.agents/skills"` | The cross-tool skills tree; read-only everywhere (a writable grant would be a cross-harness injection channel). |
| `tmpdirFallback` | `"/run/user/$UID"` | Root of a sandboxed CLI's `TMPDIR` when the environment sets none (a shell fragment); shared roots (`/`, `/tmp`, `/var/tmp`, `/run/lock`, `/dev/shm`, `/run/user`), however spelled, are rejected. |
| `unixMediation.enable` | `false` | nono's pathname `AF_UNIX` mediation with the socket grant inventory; stacks on the isolation. Off while nono denies granted sockets. |
| `variants.<name>.allow` | `[ ]` | Read+write paths. |
| `variants.<name>.allowFile` | `[ ]` | Read+write single files. |
| `variants.<name>.allowGpu` | `false` | Grant the GPU: `allow_gpu` in the profile and read access to `/run/udev`. |
| `variants.<name>.deny` | `[ ]` | Paths denied on top of `profileDefaults.deny`. |
| `variants.<name>.gitDirs` | `[ ]` | Git dirs besides the project's `.git` this variant writes to (a bare repository): the isolation holds their hooks, config and `info/` read-only. Grants nothing; needs the isolation's `git` layer; no `<alias>_nono` twin. See [Extra git directories](#extra-git-directories). |
| `variants.<name>.harness` | — | The harness (key of `harnesses`) this variant is layered on. |
| `variants.<name>.nonoArgs` | `[ ]` | Extra `nono run` flags of this variant's alias only. Prefer the `credentials` option to `--credential`; V14 and V16 check `--credential` and `--allow-domain` here. |
| `variants.<name>.read` | `[ ]` | Read-only paths. |
| `variants.<name>.readFile` | `[ ]` | Read-only single files. |
| `variants.<name>.setVars` | `{ }` | Environment variables set inside the sandbox (nono expands `$XDG_*` and `$HOME`); a `null` value deletes an inherited key. |
| `variants.<name>.suffix` | — | Appended to the harness's profile name (`<profileName>-<suffix>`); variants of one harness with the same suffix share the profile. |
| `variants.<name>.unixSocketSubtreeBind` | `[ ]` | Extra connect+bind socket subtrees under unix mediation. |
| `variants.<name>.x11` | `false` | A windowed application: X11 cookie, POSIX shared memory, `DISPLAY` kept, the X socket dir bound in (`--x11`). X11 has no client isolation. |

### Environment filtering and phantom tokens

The ten env/credential options (`allowVars`, `denyVars`, `caseInsensitiveVars`,
`setVars`, `credentials`, `allowDomain`, `denyDomain`, `customCredentials`,
`credentialProviders`, `credentialRoutes`) sit on five surfaces: `profileDefaults`,
`packDefaults.<name>`, `harnesses.<name>`, `services.<name>.profile` and
`variants.<name>`. Every emitted harness, service and variant profile resolves them
in one pass, the highest layer winning:

- Lists are replaced whole, never unioned: a higher layer's list (an explicit `[ ]`
  included) replaces the lower one, and `null` inherits. So `profileDefaults` and
  `packDefaults.<name>` are defaults here, not a floor: a harness, service or variant
  with a `denyVars` or `denyDomain` of its own drops theirs. (Their path and socket
  grants are added instead.)
- nono's own `extends` only adds: it joins the `allow_vars`, `deny_vars`,
  `allow_domain`, `deny_domain` and `credentials` of the extended profile (the
  registry pack or its ai-sandbox base) with the module's lists, and keeps its
  credential entries. Where the pack declares such a list, yours is not the whole one.
  Only `credentials = [ ]` clears what the extended profile declares.
- A higher layer cannot return a list to `null`, and rarely needs to: nono treats an
  empty domain list like an absent one. Only `credentials = [ ]` differs (above); to
  keep the extended profile's routes, list them by name.
- Attrsets are tombstone maps: a `null` entry deletes the key inherited from a lower
  layer (`customCredentials.<name> = null`, `setVars.<name> = null`), not one the
  extended profile declares. An entry is replaced whole, not field by field: a variant
  that restates a credential without its `endpointRules` drops them.
- `setVars` resolves over five layers, bottom first: the module's cache vars,
  `profileDefaults.setVars`, `packDefaults.<name>.setVars`, the harness/service
  `setVars`, the variant `setVars`; with the editor grants on, the emitter's
  `XDG_RUNTIME_DIR` wins over all of them.
- `denyVars` beats `allowVars`: a denied variable never passes, however it is
  allowed. On a variant with `x11 = true` and no `denyVars` of its own, `DISPLAY`
  leaves the inherited list; an explicit variant `denyVars` keeps it.
- The variable an `env://<NAME>` credential is read from holds the real secret, and nono
  hands it to the sandbox unless it is denied. So the module adds `<NAME>` to the emitted
  `deny_vars`, for `credentialKey` and for any `env://` string in `extraConfig`, also
  while the credential is inactive and under `denyVars = [ ]`. `envVar` may be the same
  name: the sandbox then finds the phantom token there. A profile that needs the real
  variable deletes the credential (`customCredentials.<name> = null`). nono does the
  same by itself for the active built-in services that read a variable (`anthropic`,
  `github`, `gitlab`).
- Two more kinds of credential read nono's own environment, and the module denies their
  variables in the same way: `extraConfig.aws_auth` (`AWS_ACCESS_KEY_ID`,
  `AWS_SECRET_ACCESS_KEY`, `SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, and for the
  credentials of a container `AWS_CONTAINER_AUTHORIZATION_TOKEN`,
  `AWS_CONTAINER_CREDENTIALS_RELATIVE_URI` and `AWS_CONTAINER_CREDENTIALS_FULL_URI`) and a
  `bw://` source (`BW_SESSION`, which opens the whole vault). nono still signs with the real
  AWS keys. A client that refuses to start without keys gets dummies, because `setVars` wins
  over `denyVars`:
  `setVars = {AWS_ACCESS_KEY_ID = "dummy"; AWS_SECRET_ACCESS_KEY = "dummy";}`.
- **With `extraConfig.aws_auth`, give the AWS key no right to an action whose response holds
  credentials**: `AssumeRole` and `GetSessionToken` of STS, `GetAuthorizationToken` of ECR,
  `CreateAccessKey` of IAM and the like. nono hides its own key, not the response, so the
  sandbox gets credentials that work. A path rule does not help: these services take every
  action as a request to `/`. No rule of this module checks it.
- Not covered, so deny them yourself: the variables of credentials that only the extended
  profile declares, and secrets that nono itself does not need, such as
  `AWS_BEARER_TOKEN_BEDROCK`, `NONO_CONNECT_TOKEN` (the login of nono's own console), or
  `BW_CLIENTSECRET` and `BW_PASSWORD`, which open the same vault. Files (the AWS
  configuration, a vault) are a matter of the path grants, not of variables.
- `allowVars = [ ]` means no allowlist: every variable not denied passes (the
  module emits no `allow_vars` for `[ ]`).
- Egress: with no `allowDomain` entry anywhere (`null` or `[ ]`) every host is
  reachable, so `[ ]` on a higher layer drops the inherited list and opens egress.
  `denyDomain = [ "*" ]` blocks all of it, credential routes included (name lookups
  through the host's resolver still work). Neither option holds back a hostile program that
  can ask the Nix daemon to fetch a URL: the daemon runs outside the sandbox.
- A `credentialRoutes` entry turns the allowlist on: without `allowDomain`, only the
  provider's hosts and the upstreams of active credentials stay reachable. Add
  `allowDomain = [ "*" ]` to keep egress open.
- `allowDomain` takes host names only: nono reads each entry as one, so a URL there matches
  no host and is no path rule. Rules on method and path (L7) can still reach nono through
  an extended profile, or an `--allow-domain https://<host>/<path>` flag in `nonoArgs`. Do
  not put one on the origin of a token endpoint (V16 refuses the flag, but does not see the
  extended profile), nor on a provider's `apiHosts`: nono (0.80.0 and 0.84.0) then sends a
  request that matches the rule with the phantom token unswapped (authentication fails),
  and lets one that does not match through with the real token. Restrict such a host on the
  route instead (this does not cover the token endpoint):

  ```nix
  credentialRoutes.<name>.extraConfig.endpoint_policy = {
    default.decision = "deny";
    allow = [{method = "POST"; path = "/v1/messages";}];
  };
  ```
- Some clients look at the start of a token to choose how they log in. `pi` takes one with
  `sk-ant-oat` for a Claude subscription token, so it needs a phantom that starts like that:

  ```nix
  customCredentials.claude = {
    upstream = "https://api.anthropic.com";
    credentialKey = "env://CLAUDE_TOKEN";
    envVar = "ANTHROPIC_OAUTH_TOKEN";
    injectHeader = "Authorization";
    credentialFormat = "Bearer {}";
    extraConfig.phantom_format = "sk-ant-oat01-{}";
  };
  ```

  `phantom_format` shapes the phantom token, `credentialFormat` the real one on its way out. It
  needs nono 0.82.0 or newer; an older one refuses to start. It makes a client work and
  protects nothing: a phantom in this form may also set off a secret scanner.
- `endpointRules` decide which requests get the credential, not which requests pass. Over
  HTTPS a request that matches no rule goes to the upstream without the credential, body
  included; only through the `<NAME>_BASE_URL` address nono refuses it. A policy with a
  default `deny` refuses it on both ways (403), and takes the place of the rules (V15):

  ```nix
  customCredentials.<name>.extraConfig.endpoint_policy = {
    default.decision = "deny";
    allow = [{method = "GET"; path = "/v1/models";}];
  };
  ```

  Rules and policies see the path the client asks for. Through `<NAME>_BASE_URL` that is
  the part after the upstream's own path: for an upstream `https://<host>/v1`, `/models`.
  So with such an upstream a `deny` rule for `/v1/admin` alone does not hold there: write
  it in both forms, `/v1/admin` and `/admin`, or use a default `deny` as above.

  Path rules, `endpointRules` and `endpoint_policy` alike, limit ordinary clients. They are
  no security boundary against a hostile program in the sandbox: give the credential itself
  no more rights than that program may have.

Fail-closed rules: every violation is a Home Manager assertion naming the emitted
profile and the rule, `ai-sandbox (<profile>): V<n>: <detail>`, and validation runs
while `programs.aiSandbox.enable` is on:

- V1: `setVars` sets neither `PATH` nor a `NONO_*` key; nono reserves them.
- V2: with `credentials = [ ]`, no `customCredentials` entry activates.
- V3: a custom credential's `upstream` is `https://<host>[:<port>][/<path>]`, or the same
  with `http://` on `127.0.0.1`, `localhost` or `[::1]`. The host is a DNS name
  (punycode for an international one) or a plain IP literal, in no other numeric
  spelling; there is no `user@`, `?`, `#`, backslash or whitespace. The message does
  not repeat the rejected value, which may hold a secret (nor does V11's).
- V4: an https `upstream` on an IP literal uses `127.0.0.1` or `[::1]`. A name that
  resolves to another address is not checked.
- V5: at most one auth source (`credentialKey`, `extraConfig.auth`,
  `extraConfig.aws_auth`, `extraConfig.spiffe`) and at least one unless
  `redeemPhantoms` is set; `credentialKey` is non-empty.
- V6: `redeemPhantoms` is not combined with `extraConfig.aws_auth` or
  `extraConfig.spiffe`.
- V7: a `credentialKey` with an `op://`, `bw://`, `apple-password://`, `keyring://`,
  `file://` or `cmd://` scheme needs `envVar`.
- V8: `credentialFormat` contains `{}`.
- V9: the fields fit the `injectMode`: `url_path` needs `pathPattern` with `{}`,
  `query_param` needs `queryParamName`, `injectHeader` is set only with `header`,
  `pathReplacement` only with `url_path`.
- V10: `extraConfig` carries only the keys its table row lists. A managed key (one
  with an option of its own), any other key, and `response_body` (no profile key of nono)
  at any depth fail; `tls_client_cert` and `tls_client_key` are set together.
- V11: provider names match `[A-Za-z0-9_-]+`; `tokenEndpoints`, `apiHosts` and
  `responseFields` are non-empty; `apiHosts` and endpoint hosts are
  `https://<host>[:<port>]` without a path, the host a DNS name as in V3 or `localhost`,
  but no IP address, loopback included: one address has several spellings, which V16
  cannot compare. A response field path is non-empty, and its `format` needs
  `kind = "opaque"` and contains `{}`. An endpoint path starts with `/` and has only the
  characters of a request path: no `*`, `?`, `#`, brace, backslash or whitespace. No host
  and path occur twice, in one provider or in two. nono compares the path as a string and
  uses one endpoint per host and path, so otherwise the sandbox can get the real token.
- V12: route names match `[A-Za-z0-9_-]+`; `provider` is a key of
  `credentialProviders`; upgrade origins are the provider's `apiHosts`; upgrade
  paths start with `/`.
- V13: every `credentialProviders` entry has a `credentialRoutes` entry in the same
  profile. Without one nono 0.80.0 does not capture the provider's tokens, and the sandbox
  gets the real ones; nono 0.84.0 captures them, but every API call fails. A variant that
  deletes a route with `null` therefore deletes its provider too, and a provider in
  `profileDefaults` needs its route there as well: with the route on one harness only,
  every other profile fails.
- V14: nono keeps credentials and routes under one set of names. With a shared name nono
  0.80.0 sends the credential's secret to the provider's host, and 0.84.0 refuses to start.
  So no `credentialRoutes` name is one of the resolved `credentials` (built-in services
  such as `github` included) or a key of `customCredentials`, active or not. A route `r`
  whose provider has several `apiHosts` counts as `r_0`, `r_1`, ..., which no other route
  may be called either. `customCredentials` names match `[A-Za-z0-9_-]+`. Names that only
  the extended profile declares are not checked. Names that differ only in case (`API` and
  `api`) are refused as well, among credentials too: nono names the address of both
  `API_BASE_URL`. A `baseUrlEnvVar` that repeats such a name is not refused: one variable
  then stands for two addresses, and only one arrives. Names that a flag activates count
  too, see below.
- V15: `endpointRules` and `extraConfig.endpoint_policy` are not set together: nono would
  ignore the rules.
- V16: no token endpoint, of any provider, has the origin (host and port) of an `apiHosts`
  entry, of a `customCredentials` `upstream`, active or not, or of one of nono's built-in
  services that the resolved `credentials` activate (`anthropic`, `gemini`, `github`, `gitlab`,
  `google-ai`, `openai`; a custom credential of that name takes its place). nono 0.80.0 and
  0.84.0 capture tokens only on the HTTPS way, not through the `<NAME>_BASE_URL` address it
  gives every route, so the sandbox could get the real token. A provider whose API and token
  endpoint share an origin is therefore not supported for now. Flags count too, see below. Not
  checked: what only the extended profile activates or declares, and two names of one server.

V14 and V16 also read the flags of every alias that runs the profile, in `nonoArgs`,
`variants.<name>.nonoArgs` and `gpu.args` (a service has none of them):

- `--credential <name>` counts like an entry of `credentials`: it fails where V14 or V16
  would refuse the name there, and stays valid otherwise.
- `--allow-domain https://<host>/<path>` makes nono give the host an address of its own, on
  port 443 whatever port the URL has. On the origin of a token endpoint V16 refuses it, for
  any path. So `--allow-domain https://github.com/my-org/**` fails next to a provider with the
  token endpoint `https://github.com/login/oauth/access_token`, although an ordinary client
  would get no real token there: a path rule is no boundary against a hostile program. Allow
  the plain host instead, `allowDomain = [ "github.com" ]`, which gives up the path limit.
  A wildcard host (`https://*.example.com/x`) is not refused: nono cannot connect to the address
  it makes for one.

They do not see:

- a name or host that the shell expands (`--credential "$NAME"`), or a host in another
  spelling, such as an international name not in punycode;
- flags typed by hand, in `extraAliases`, or in the `extraArgs` of `render.command`, and
  `nonoArgs` where `render.command` runs a profile that has no alias, such as a service's;
- the variables `NONO_CREDENTIAL` and `NONO_ALLOW_DOMAIN` in your environment or in the `env`
  of a service unit;
- what only the extended profile activates or declares.

There nono 0.80.0 can send a credential's secret to a provider's host (the case of V14; 0.84.0
refuses to start), or the sandbox can get the real token (the case of V16). So prefer the
`credentials` option.

Consumer notes — four behaviour changes on upgrade:

- On a colliding `setVars` key the harness/service now beats `packDefaults` (the
  order above); an expression that expected `packDefaults.<name>.setVars` to win
  over a harness's value must move to a higher layer.
- `harnesses.<name>.denyVars` and `services.<name>.profile.denyVars` read back as
  `null` (the inherit default) instead of the display list; an expression that
  appended to them must use `profileDefaults.denyVars`.
- `denyVars = lib.mkOptionDefault [ ... ]` on a harness or service, which added to that
  list, is now a type error ("defined both null and not null"): write the whole list, or
  add to `profileDefaults.denyVars`.
- `setVars.PATH` or a `setVars.NONO_*` key fails the whole evaluation (V1). Before, only
  nono refused that one profile, when it was started.

A `cmd://<name>` key needs a `credential_capture` entry in the extended profile;
this module has no option for it, so it works only when the pack's profile declares
one.

## Ports

The module never opens a firewall port by itself. The services' backends bind
loopback only; the proxy in front of a backend binds `127.0.0.1` by default
(`services.<name>.proxy.listenAddress`, `PROXY_LISTEN` without Nix), so only
this machine reaches it. An opencode-web agent has no authentication of its
own and can write your projects: to reach it from other machines, set the
address to one of this machine's (or `"0.0.0.0"`, every interface, IPv4 and
IPv6) and keep the port closed in your firewall to everyone you do not mean to
hand the agent to. The module touches no firewall option. Without Nix the
installer opens nothing either.

| Port | Bound to | Service | Notes |
| --- | --- | --- | --- |
| 15434 (proxy), 15435 (backend) | proxy: `127.0.0.1` (`proxy.listenAddress`); backend: `127.0.0.1` | `opencode-web` | Off by default (`services.opencode-web.enable`); a browser connects to 15434. |

## Isolation

`ai-sandbox-run` puts a bubblewrap namespace around `nono run`; nono's Landlock
domain stays as it is, inside. Landlock does not mediate `connect(2)` on
pathname unix sockets, so without the namespace an agent could reach the
session bus, the GPG agent, the Docker socket and more. The isolation is split
into layers, all on by default, and its name is also its relax token:

- `session`: the user runtime dir is hidden except the agent's own `TMPDIR`;
- `docker`: the sockets of container and virtual machine managers hidden: Docker,
  Podman, containerd, k3s, CRI-O, BuildKit, libvirt, Incus and LXD;
- `system`: every other system socket in `/run` hidden, but for the name services:
  the system D-Bus, avahi, systemd, snapd and so on;
- `pid`: own PID namespace, only the agent's processes are visible;
- `tmp`: a private `/tmp`, readable and writable for the agent (the wrapper
  grants it to nono through `NONO_ALLOW`, which an explicit `--allow` in
  `nonoArgs` overrides);
- `git`: `.git/hooks`, `config`, `config.worktree` and an in-project
  `core.hooksPath` read-only;
- `userns`: no nested user namespaces;
- `terminal`: the agent has its own terminal and those it makes, and no other of
  yours. Without this layer it can open every terminal of your account, read what
  you type there (a password for `sudo`) and write on it. A service has none.

With `docker` or `system` on, the agent has a `/run` of its own, so a socket that is
hidden stays hidden when the host makes it again, as a restart of Docker does. In it
are the links and plain files of the host's `/run`, the directories of the name
services and the one `/etc/resolv.conf` leads to, `udev`, `wrappers`, `binfmt`,
`media`, and the secrets of sops-nix and agenix, which nono decides on. Relaxing
`docker` brings back the sockets of that layer, relaxing `system` everything else,
relaxing both the host's `/run`. The Nix daemon's socket is elsewhere and stays.

Consumer notes on `/run`, for an upgrade from 2.2.0 or older:

- `docker` and `system` hide more than Docker, Podman, the system D-Bus and avahi
  now. The names of the tokens stay, and a relaxed run sees no more than it did
  before.
- Hidden by default are therefore also: the sockets of PostgreSQL and MySQL (a
  connection to `localhost` works as before), CUPS, tailscaled, syslog and smart
  cards; `/run/host` of a toolbox, but for the directories of the files `/etc` leads to there; and
  `/run/WSL`, without which an agent starts no Windows programs.
- `isolation.runPaths = ["/run/postgresql"];` brings such an entry back for every
  agent, whatever layer hides it. An agent then reaches every socket the host makes in
  that directory, and needs a new session once the host makes the directory itself
  again (on NixOS a restart of PostgreSQL does). Without Nix it is the key `runPaths` in
  `packages/ai-sandbox-run/defaults.json`, read at install.
- `/run/current-system`, `/run/opengl-driver` and `/run/secrets` stay those of the
  start. Restart agents and services after a system switch: once the old generation
  is deleted, its programs and secrets are gone for them. sops-nix deletes the old
  secrets during the switch.
- Without Nix: `sockets.system` in a defaults file of your own has no effect any more, and
  the installer says so. A socket outside `/run` that it named is no longer hidden.

Consumer note: `terminal` came later than the other layers. An
`isolation.layers` list of your own does not have it until you add it; the module
warns about such a list.

Three ways to switch it off:

- `<alias>_nono` (for example `claude_nono`): the same command through nono
  only, for one run.
- `AI_SANDBOX_RELAX=<layer>[,<layer>...] <alias>`: switch layers off for one
  run, for example `AI_SANDBOX_RELAX=session claude`; an unknown name is
  refused. `AI_SANDBOX_RELAX=browser` instead enables the URL relay that opens
  allowlisted URLs in your session (an OAuth login).
- With Nix, `programs.aiSandbox.isolation.enable` and `isolation.layers`; without,
  `ISOLATION=0` at install.

The wrapper fails closed: if the isolation cannot be built (a distribution that
restricts unprivileged user namespaces, for example), the agent does not start
and the message names the `_nono` alias. It also refuses to start in `/run`,
`/run/user`, your runtime dir or `/tmp` itself, or with `TMPDIR` set to one of them,
since the agent would see every socket there; a project below them is fine. The design is in
`docs/specs/2026-09-26-sandbox-namespace-isolation-design.md`.

### Extra git directories

A variant that writes to a git directory outside the project, such as a bare
repository whose work tree is your home, lists it in `gitDirs` besides granting
it:

```nix
programs.aiSandbox.variants.claude_cfg = {
  harness = "claude";
  suffix = "cfg";
  allow = [ "$HOME/src/config.git" ];
  gitDirs = [ "$HOME/src/config.git" ];
};
```

Without it a session could write hooks or config (`core.fsmonitor`,
`core.hooksPath`, an alias) that git runs outside the sandbox the next time you
use that repository. With it, the alias passes `--git-dir` to `ai-sandbox-run`,
which binds the directory's `hooks/`, `config`, `config.worktree`, `info/`, the
in-tree includes and hooks directory these name (a relative `core.hooksPath`
counts from `core.worktree` when set), and each linked worktree's
`worktrees/*/config.worktree`, `commondir` and `gitdir` read-only, as the `git`
layer does for the project's `.git`; objects, refs and the worktrees' indexes
stay writable, so commits work. The wrapper refuses to
start if the directory is missing, has no `hooks/` (create it once) or has a
`commondir` file (git would read another directory's config). Such a variant has
no `_nono` twin, the module refuses `gitDirs` without the `git` layer, and
`AI_SANDBOX_RELAX=git` drops the protection for that run. Without Nix,
`shell/variant.sh` has no `gitDirs`; pass `--git-dir DIR` to `ai-sandbox-run`
in an alias of your own.

A service takes the same list, for a repository inside its working tree
(`projectsDir`, which it may write):

```nix
programs.aiSandbox.services.opencode-web.gitDirs = [ "$HOME/projects/config.git" ];
```

Its units then start `ai-sandbox-run --git-dir <dir> -- nono run ...` (`$HOME`
expanded when the unit is built: a unit has no shell). The wrapper's refusals
are the same, and they fail closed: while the directory is missing, has no
`hooks/` or has a `commondir` file, the unit does not start (the opencode-web
preset retries every 5 seconds). The service's environment empties
`AI_SANDBOX_RELAX`, so nothing relaxes it. Without Nix the installed units take
no `gitDirs`; add `--git-dir DIR` before the `--` of their `ExecStart` in a
drop-in of your own.

The sandboxed Claude's own directory: the `claude` profiles (and their GPU
twins and variants) extend `ai-sandbox-claude`, not the `nolabs-ai/claude`
pack. That base is the pack's own profile at the version `scripts/packs` pins,
copied into this repository (a check compares the copy byte for byte), without
the pack's read and write on `~/.claude`, `~/.claude.json` and `~/.claude.lock`.
It sets `CLAUDE_CONFIG_DIR` to `~/.claude-sandbox` (read and write) and loads
the pack's nono plugin read-only from the pack (`CLAUDE_CODE_PLUGIN_DIRS`,
Claude Code 2.1.280 or newer). So a session cannot edit the settings, hooks
and plugins of the `claude` you start without the sandbox. A grant narrower
than the directory does not work: Claude Code renews its login by writing a
temporary file next to the credentials and renaming it, which needs write on the
whole directory, and that write would also let a session replace `settings.json`.

- First run: log in once inside the sandbox (`claude`, then `/login`, or
  `claude auth login`); paste the code the login page shows, or start it with
  `AI_SANDBOX_RELAX=browser` to open the login URL in your session.
- Your sessions, settings, `CLAUDE.md`, skills and plugins in `~/.claude` stay
  outside; copy what you want into `~/.claude-sandbox`.
- Never start `claude` outside the sandbox with `CLAUDE_CONFIG_DIR` pointing at
  `~/.claude-sandbox`: a session can write hooks there, and they would run
  unsandboxed.
- Copy, never symlink: activation and the installer refuse a
  `~/.claude-sandbox` that is a symbolic link, since nono would grant its
  target (`~/.claude`, say).
- One directory for all of them: `claude`, `claude_gpu` and every variant on the
  claude harness share `~/.claude-sandbox`. A session in one can plant hooks,
  settings or plugins there that run in the next session of another, with that
  alias's grants; so the widest claude variant sets the reach of all of them.
- A variant that grants read and write on a git directory (a bare repository of
  your config files, say) lets a session plant hooks or config there that git
  runs outside the sandbox. List that directory in the variant's `gitDirs`
  ([Extra git directories](#extra-git-directories)).

opencode's own Claude directory: the `opencode` profiles (`opencode`,
`opencode_gpu`, every variant on the opencode harness and the `opencode-web`
service) extend `ai-sandbox-opencode`, not the `nolabs-ai/opencode` pack. That
base is the pack's own profile, copied and checked like the claude one, without
the pack's read and write on `~/.claude` and `~/.codex`, the configuration of
Claude Code and of Codex, which run outside the sandbox. So an opencode session
can neither read nor edit their settings, hooks, plugins or credentials, nor
`~/.claude-sandbox`. opencode reaches Claude through Claude Code's login (a
plugin such as `opencode-claude-auth` reads it, renews it and writes it back,
or runs `claude` to renew it): the base sets `CLAUDE_CONFIG_DIR` to
`~/.local/share/opencode/claude`, inside opencode's own data directory, which
the pack grants already.

- First run: log in once inside the opencode sandbox, the way the `opencode`
  alias starts it, with `claude` in place of `opencode` (Claude Code must be on
  the `PATH`):
  `TMPDIR="${TMPDIR:-/run/user/$UID}/opencode/tmp" sh -c 'mkdir -p -m 700 "$TMPDIR" && exec ai-sandbox-run -- nono run --profile opencode-claude --allow-cwd -- claude auth login'`
  (`nono run ...` alone with `ISOLATION=0`), from a new empty directory: like the
  alias it grants its working directory. Open the URL it prints in your
  browser and paste the code the page shows.
- One login for all of them: `opencode`, `opencode_gpu`, the variants and
  `opencode-web` share the directory, and the widest of them sets the reach of
  all (as for claude). It is not the login of your bare `claude`, nor of the
  sandboxed one in `~/.claude-sandbox`.
- Never start `claude` outside the sandbox with `CLAUDE_CONFIG_DIR` pointing at
  `~/.local/share/opencode/claude`, and do not copy your `~/.claude` login into
  it; copy, never symlink (activation and the installer refuse a symbolic link).
- opencode starts without what it reads from `~/.claude` (`CLAUDE.md`, skills,
  the IDE lock files); the shared skills come from `~/.agents/skills`.

### Known limitations

- opencode's own directories (`~/.config/opencode`, `~/.opencode`,
  `~/.local/share/opencode`, `~/.cache/opencode`, `~/.local/state/opencode`)
  stay writable for the opencode profiles, as the pack grants them: plugins,
  MCP servers or commands a session writes there run in the next opencode
  session, and in an opencode you start outside the sandbox. Start opencode
  through its aliases only. `~/.npm` stays writable too (the pack's grant), and
  an `npx` you run outside the sandbox runs what its cache holds.
- A `setVars.CLAUDE_CONFIG_DIR` on an opencode harness, variant or service
  silently replaces the base's directory (child-wins `set_vars`, as below).
- An opencode session can replace `~/.local/share/opencode/claude`, which lies
  in its writable data directory, by a symbolic link (an agent "sharing your
  login" with `ln -s ~/.claude ...`, say) or a file. No grant follows the link
  (the base grants nothing of its own there, and Landlock resolves the link to
  a target it does not grant), but the next activation stops with the
  "symbolic link" message, or fails to make the directory, and the installer
  refuses, as for a linked `~/.claude-sandbox`: one rule for every base's
  directory. Remove the link or file (`rm ~/.local/share/opencode/claude`) and
  switch again; then log in again inside the sandbox.
- A service's working tree (`projectsDir`) is writable for its units, and so is
  the `.git` of every repository below it: a session can write hooks or config
  there that git runs outside the sandbox the next time you use that
  repository. The `git` layer holds only the working tree's own `.git` and the
  service's `gitDirs`; list the repositories you run git in unsandboxed, or
  narrow `projectsDir`.
- A `setVars.CLAUDE_CONFIG_DIR` or `setVars.CLAUDE_CODE_PLUGIN_DIRS` on a claude
  harness or variant silently replaces the base's value (nono's child-wins
  `set_vars`): the first undoes the separate config dir (the grants still deny
  `~/.claude`), the second drops the nono plugin.
- Claude Code's IDE integration (`/ide`) does not work inside: it looks for the
  IDE's lockfiles in `~/.claude/ide`, which the sandbox denies (they carry the
  IDE's token, so do not grant it).
- Starting a `claude` alias from inside `~/.claude`, or an `opencode` alias
  (or the opencode login one-liner) from inside `~/.claude` or `~/.codex`,
  grants it read and write there after all: `--allow-cwd` grants the working
  directory. Start them in a project, or the one-liner in a scratch directory.
- A session can rename the project's `.git` (or a `gitDirs` directory whose
  parent it may write) and put a new one in its place; the read-only binds
  stay on the renamed directory.
- A session can add a `commondir` file to a `gitDirs` directory, which points
  git at config it wrote; the alias then refuses to start, but a git command
  you run on that repository before reading the message follows it. Setting
  `GIT_COMMON_DIR` to the directory itself in the command you use for it
  closes this.
- A linked worktree of a `gitDirs` directory added after the session starts
  is not covered: its `worktrees/<id>/config.worktree` and `commondir` stay
  writable for that session. Likewise, a project whose `.git` is a file (a
  linked worktree) gets no binds from the `git` layer, and that layer leaves
  the project's own `.git/worktrees/` writable; list the repository in
  `gitDirs` to hold them.
- The `_nono` twins, `AI_SANDBOX_RELAX=terminal` and an `isolation.layers` list
  without `terminal` leave every terminal of your account open to the agent: do
  not type a secret in any of them while such a session runs. No other token gives
  terminals back, but the sockets of tmux and Zellij are behind `tmp` and
  `session`: with these relaxed an agent can ask them for your other panes.
- The socket of a tmux or GNU screen server in your home directory
  (`TMUX_TMPDIR` or `SCREENDIR` below it, or `~/.screen`) is behind no layer: an
  agent can ask that server for your other panes, read them and type there. Keep
  such sockets in `/tmp` or the runtime dir.
- The `docker` layer hides no socket in your home directory, where Docker Desktop
  (`~/.docker`) and Colima (`~/.colima`) have theirs: an agent can start containers
  there, and with them reach what your account can. Stop such an engine while an agent
  runs that you do not trust with it.
- With the `terminal` layer the agent still has the terminal you started it in.
  nono puts one of its own in between, unless you redirect stdin, stdout or
  stderr (`claude -p ... | jq`): then the agent reads that terminal directly, so
  do not type a secret there before it ends. With `pid` relaxed as well, a
  process it leaves behind can read on after its end.
- The agent sees the devices that exist when it starts, never a serial port
  (`/dev/ttyUSB0`), even if its profile grants one: `AI_SANDBOX_RELAX=terminal`
  for that run.
- After a restart of nscd on NixOS (which makes its directory in `/run` again) a
  running agent still resolves names through files and DNS, but names that only nscd
  knows (mDNS, LDAP, containers) need a new session. So does Docker with `docker`
  relaxed after `docker.socket` was restarted.
- What a session commits to a `gitDirs` repository lands in its work tree when
  you check it out (for a bare repository of your config files: your shell
  start-up files); review it first.

### The nono version

The profiles, the wrapper and the rules V1 to V16 are tested with the nono of this
repository's `flake.lock`, 0.84.0 (`profiles/NONO_VERSION`). `package` takes any version and
is by default the nono of your own nixpkgs; the module does not check it, and
`scripts/install.sh` only warns about one that is older than the tested one. Use 0.81.0 or
newer: of nono's published security advisories (December 2026) these concern 0.80.0 or later.

| advisory | severity | what it is | closed |
| --- | --- | --- | --- |
| GHSA-p39g-3xw6-83jx | high | `io_uring` gets around the Unix socket mediation (`unixMediation.enable`) | 0.81.0 |
| GHSA-p398-cgqf-c48x | low | the sandbox can crash nono's proxy, and the audit record is lost | 0.81.0 |
| GHSA-vwvh-p2j9-535r | high | a race gets around the Unix socket mediation and the proxy-only network | 0.83.0, in part and only with `linux.isolate` in the profile: `network` closes the network half, `mounts` only hides some of the sockets |
| GHSA-f5g6-w9hv-f5qm | low | one sandbox can use the named sockets of another one's nono | 0.83.0, only with `security.session_socket_auth` in the profile |

The page of GHSA-8r33-hr9m-69wh (high, endpoint policies) names no fixed version; nono's changelog
lists the fix under 0.78.0.

The module has no option for `linux.isolate` and `session_socket_auth`, and `linux.isolate` does
not start inside the default isolation. So with the generated profiles GHSA-vwvh-p2j9-535r and
GHSA-f5g6-w9hv-f5qm stay open on every version:

- GHSA-vwvh-p2j9-535r matters with `unixMediation.enable`, and with every option that sends the
  network through nono's proxy: `allowDomain`, `denyDomain`, an active credential, a credential
  provider or route. All of them are off by default. A hostile program can then reach what the
  option should refuse. With the mediation that is a Unix socket without a grant, as if the
  mediation were off; what remains is that the isolation hides the sockets in the runtime
  dir, in `/tmp` and, but for the name services, in `/run` (see [Isolation](#isolation)); those
  elsewhere stay, such as the one of the Nix daemon. Without the isolation (the `_nono` aliases,
  `isolation.enable = false`, `ISOLATION=0`) nothing hides them. With the proxy it is a direct
  TCP connection past it; what remains, from Linux 6.7 on, is that Landlock allows only the
  port number of the proxy, but at any address.
- GHSA-f5g6-w9hv-f5qm is about the socket through which a session asks nono to open a page in
  your browser. nono opens only pages that the profile allows (`open_urls`, which every pack
  sets), but it also takes the request from another sandbox, and such a page can carry data
  out. This matters for everything that runs without the isolation, and for a session started
  with `AI_SANDBOX_RELAX=browser`; otherwise the isolation opens no page. If an extended profile
  declares `command_policies` or `credential_capture`, nono has more such sockets, and another
  sandbox may use the tools behind them.

With nono 0.80.0 as `package` the first two are open as well, and:

- where the rules V13 and V14 do not see a mistake (see "They do not see" under
  [Environment filtering and phantom tokens](#environment-filtering-and-phantom-tokens)), a real
  secret can reach the sandbox or the wrong host; nono 0.84.0 captures the token or refuses to
  start;
- a listed `access_token`, `refresh_token` or `id_token` inside a JSON array reaches the sandbox
  as the real token; 0.84.0 refuses the response;
- a login whose token endpoint answers form-urlencoded fails with a 502;
- a missing registry pack stops the start without a hint (see "Install with Nix").

The checks run with 0.84.0 only; 0.80.0 was compared with it once, no other version was tested.

From 0.84.0 on, nono lets every sandbox read `~/.local/share/nix`: nix's trusted settings and the
history of `nix repl`. Keep no secret there.

## Checks

Run one at a time, each capped (see `AGENTS.md`):

    nix build .#checks.x86_64-linux.<name>

`leaks` scans the source for personal data and first self-tests the scanner
on `checks/leaks/fixtures/{bad,good}`. The list of checks is in "Outputs".
`scripts/ai-sandbox-smoke.sh` is not a flake check: a live smoke test of the
isolation that you run by hand, outside any sandbox, after a switch (it needs
Nix).

## Licence

MIT, see `LICENSE`. Except the vendored `nolabs-ai/claude` and
`nolabs-ai/opencode` profiles
(`modules/home-manager/vendor/nolabs-ai-{claude,opencode}.policy.json`) and
the bases derived from them (`profiles/ai-sandbox-{claude,opencode}.json`):
Apache-2.0, by nolabs-ai; source, licence text and changes in
`modules/home-manager/vendor/`.
