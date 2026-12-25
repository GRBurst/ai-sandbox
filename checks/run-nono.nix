# The agent's own /run by its real names, and with the real nono inside. The build has no /run,
# so a bwrap around the test makes a host that has one: with /var/run as a link to it, as almost
# everywhere, and with /var/run as a directory of its own. ./ai-sandbox-run runs the same cases
# in a fixture directory, without nono. The profile is the shipped `claude-local`.
{
  pkgs,
  lib,
  render,
}: let
  run = import ../packages/ai-sandbox-run/sandbox-run.nix {
    inherit pkgs lib;
    inherit (pkgs) nono;
  };
in
  pkgs.runCommand "run-nono" {nativeBuildInputs = [run pkgs.nono pkgs.python3 pkgs.bubblewrap pkgs.git];} ''
    # beside the home, not around it (./nono-why.nix)
    export HOME=$PWD/home XDG_CONFIG_HOME=$PWD/home/.config XDG_CACHE_HOME=$PWD/home/.cache TMPDIR=$PWD/tmp
    mkdir -p "$XDG_CONFIG_HOME/nono/profiles" "$HOME/.claude-sandbox" "$TMPDIR" project
    cp ${render.tree}/profiles/*.json "$XDG_CONFIG_HOME/nono/profiles/"
    host() { # host VAR_RUN...: the test on a host with these arguments for its /var/run
      rm -rf etc && mkdir etc && cp /etc/passwd /etc/group /etc/hosts etc/
      bwrap --unshare-user --die-with-parent --tmpfs / --ro-bind /nix/store /nix/store --ro-bind /bin /bin \
        --bind "$PWD/etc" /etc --dev-bind /dev /dev --bind /proc /proc --tmpfs /tmp --tmpfs /run "$@" \
        --bind "$PWD" "$PWD" --chdir "$PWD/project" \
        python3 ${./ai-sandbox-run/own_run.py} "" ai-sandbox-run nono run --silent --profile claude-local --allow-cwd --
    }
    echo "== /var/run is a link to /run"
    host --dir /var --symlink ../run /var/run
    echo "== /var/run is a directory of its own"
    host --dir /var/run
    touch $out
  ''
