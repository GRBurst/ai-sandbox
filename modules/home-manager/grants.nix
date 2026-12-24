# The grant fields shared by harnesses, packDefaults, variants and the services' profiles (through
# profile-options.nix): one place for the option shapes, so a grant added here reaches every
# consumer. The env-filtering and phantom-token override options (nullable lists, tombstone
# attrsets) come from credential-options.nix, declared here once for all four surfaces.
{lib}:
with lib.types;
  {
    allow = lib.mkOption {
      type = listOf str;
      default = [];
      description = "Read+write paths.";
    };
    allowFile = lib.mkOption {
      type = listOf str;
      default = [];
      description = "Read+write single files.";
    };
    read = lib.mkOption {
      type = listOf str;
      default = [];
      description = "Read-only paths.";
    };
    readFile = lib.mkOption {
      type = listOf str;
      default = [];
      description = "Read-only single files.";
    };
    deny = lib.mkOption {
      type = listOf str;
      default = [];
      description = "Paths denied on top of `profileDefaults.deny`.";
    };
    unixSocketSubtreeBind = lib.mkOption {
      type = listOf str;
      default = [];
      description = "Extra connect+bind socket subtrees under unix mediation.";
    };
  }
  # The ten env/credential override options, including setVars as a tombstone map.
  // (import ./credential-options.nix {inherit lib;}).mkOverrideEnvCredOptions
