# The options of one profile (the grant fields plus its pack and groups), shared by the harnesses
# and the services' inline `profile`: a profile field added here reaches both.
{lib}:
import ./grants.nix {inherit lib;}
// {
  pack = lib.mkOption {
    type = lib.types.str;
    description = "The nono registry pack the profile extends: its single `extends` entry; `nolabs-ai/claude` is re-based as the ai-sandbox base `ai-sandbox-claude`, which the profile extends instead.";
  };
  include = lib.mkOption {
    type = with lib.types; listOf str;
    default = [];
    description = "groups.include for packs whose own group list is incomplete on NixOS.";
  };
  exclude = lib.mkOption {
    type = with lib.types; listOf str;
    default = [];
    description = "groups.exclude: inherited groups unrelated to what the agent needs.";
  };
  # denyVars is not declared here: it is one of the env/credential override options
  # grants.nix adds (a nullable override, default null: inherit).
  readsSharedSkills = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "The harness scans the shared skills dir and its pack does not grant it: add a read grant.";
  };
}
