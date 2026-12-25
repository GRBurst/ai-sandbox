# The real nono on a shipped profile whose registry pack is not installed, against a registry
# on this machine: with the session variables of the module nono pulls nothing, however it is
# started, and names the `nono pull` line; with `autoInstallPacks` it pulls the newest version.
{
  pkgs,
  lib,
  render,
  home-manager,
}: let
  helpers = import ./module/lib.nix {inherit pkgs lib home-manager;};
  nonoVars = lib.filterAttrs (n: _: lib.hasPrefix "NONO_" n);
  sessions = pkgs.writeText "sessions.json" (builtins.toJSON {
    default = nonoVars render.fs.home.sessionVariables;
    autoInstallPacks = nonoVars (helpers.aiFixtureWith {programs.aiSandbox.autoInstallPacks = true;}).config.home.sessionVariables;
  });
in
  pkgs.runCommand "missing-pack" {nativeBuildInputs = [pkgs.nono pkgs.python3 pkgs.coreutils];} ''
    python3 ${./missing-pack.py} ${render.tree}/profiles/pi-claude.json ${sessions}
    touch $out
  ''
