# The wrapper and the real nono together, as every alias and service runs them: a sandboxed
# program reaches no terminal but its own. ./ai-sandbox-run runs the same cases without nono;
# here nono's Landlock domain is inside, which grants /dev/pts and puts a terminal of its own
# between yours and the program. The profile is the shipped `claude-local`: it needs no pack.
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
  pkgs.runCommand "terminal-nono" {nativeBuildInputs = [run pkgs.nono pkgs.python3 pkgs.bubblewrap pkgs.util-linux];} ''
    # beside the home, not around it (./nono-why.nix)
    export HOME=$PWD/home XDG_CONFIG_HOME=$PWD/home/.config XDG_CACHE_HOME=$PWD/home/.cache TMPDIR=$PWD/tmp
    mkdir -p "$XDG_CONFIG_HOME/nono/profiles" "$HOME/.claude-sandbox" "$TMPDIR" project
    cp ${render.tree}/profiles/*.json "$XDG_CONFIG_HOME/nono/profiles/"
    cd project
    python3 ${./ai-sandbox-run/terminals.py} ai-sandbox-run nono run --silent --profile claude-local --allow-cwd --
    touch $out
  ''
