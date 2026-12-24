# The pure nono profile emitter: arguments in, one profile attrset out (the caller renders
# it with `builtins.toJSON`, as `.text`, so evaluation-time checks can `fromJSON` it
# without import-from-derivation). No host knowledge: everything the host decides arrives
# as an argument (`deny`, `mediation`, `editor`).
{lib}: {
  name,
  pack,
  exclude ? [],
  include ? [],
  allow ? [],
  allowFile ? [],
  read ? [],
  readFile ? [],
  setVars ? {},
  denyVars ? [],
  # Typed env filtering and proxy-side credentials, resolved over the four layers in
  # profile-merge.nix and validated in profile-validate.nix: the emitter writes exactly
  # what it is given.
  allowVars ? [],
  caseInsensitiveVars ? false,
  credentials ? null,
  allowDomain ? null,
  denyDomain ? null,
  customCredentials ? {},
  credentialProviders ? {},
  credentialRoutes ? {},
  allowGpu ? false,
  # Paths the profile denies (defence in depth, see the caller's reasons); always emitted.
  deny ? [],
  # Service-profile delta. Defaults to "omit the key entirely" so the interactive CLI
  # profiles keep exactly the JSON they had before this argument existed.
  listenPorts ? [],
  # nono's pathname AF_UNIX mediation, emitted only when on: extra connect+bind
  # subtrees beyond $TMPDIR, and connect-only socket dirs.
  mediation ? false,
  unixSocketSubtreeBind ? [],
  unixSocketDirs ? [],
  # null = no editor grants; otherwise the editor's own state and cache dirs are granted,
  # its XDG_RUNTIME_DIR is redirected to one dir PER PROFILE under its state dir (a shared
  # dir would be an agent-to-agent channel through nvim's listen socket), and its
  # `readFile` (e.g. a theme mode file) is read-only.
  editor ? null,
}: let
  editorOn = editor != null;
  appName =
    (
      if editorOn
      then editor
      else {}
    ).appName or "nvf";
  nvfRunDir = "$XDG_STATE_HOME/${appName}/run-${name}";

  # When on, exactly the socket inventory: the Nix daemon and nscd (connect), everything
  # below $TMPDIR and the editor runtime dir (connect+bind).
  mediationTop = lib.optionalAttrs mediation {linux.af_unix_mediation = "pathname";};
  mediationFs = lib.optionalAttrs mediation ({
      unix_socket = ["/nix/var/nix/daemon-socket/socket" "/run/nscd/socket"];
      unix_socket_subtree_bind =
        ["$TMPDIR"]
        ++ lib.optional editorOn nvfRunDir
        ++ unixSocketSubtreeBind;
    }
    // lib.optionalAttrs (unixSocketDirs != []) {unix_socket_dir = unixSocketDirs;});

  readFiles = lib.optionals editorOn (editor.readFile or []) ++ readFile;

  # nono expands $XDG_* in set_vars values. XDG_RUNTIME_DIR is editor-gated; the other
  # vars are not.
  envVars =
    setVars
    // lib.optionalAttrs editorOn {XDG_RUNTIME_DIR = nvfRunDir;};

  # Each environment key appears only when there is something to say; the whole object
  # is omitted when all four are absent. case_insensitive_vars never appears with false.
  environment =
    lib.optionalAttrs (allowVars != []) {allow_vars = allowVars;}
    // lib.optionalAttrs (denyVars != []) {deny_vars = denyVars;}
    // lib.optionalAttrs caseInsensitiveVars {case_insensitive_vars = true;}
    // lib.optionalAttrs (envVars != {}) {set_vars = envVars;};

  # One network attrset: listen_port, the three-state credentials ([] included), the
  # egress filters ([] included) and the custom credentials; absent when all five are
  # absent. The packs ship `network.listen_port = []`; declaring the port makes the
  # capability explicit and assertable instead of dependent on an upstream default.
  network =
    lib.optionalAttrs (listenPorts != []) {listen_port = listenPorts;}
    // lib.optionalAttrs (credentials != null) {inherit credentials;}
    // lib.optionalAttrs (allowDomain != null) {allow_domain = allowDomain;}
    // lib.optionalAttrs (denyDomain != null) {deny_domain = denyDomain;}
    // lib.optionalAttrs (customCredentials != {}) {
      custom_credentials = lib.mapAttrs (_: customCredentialOut) customCredentials;
    };

  # One custom_credentials entry: its extraConfig (null entries count as unset) overlaid
  # with the managed snake_case keys; the Nix-only `activate` and the camelCase option
  # names never appear.
  customCredentialOut = c:
    lib.filterAttrs (_: v: v != null) (c.extraConfig or {})
    // {inherit (c) upstream;}
    // lib.optionalAttrs ((c.credentialKey or null) != null) {credential_key = c.credentialKey;}
    // lib.optionalAttrs ((c.envVar or null) != null) {env_var = c.envVar;}
    // lib.optionalAttrs ((c.injectMode or "header") != "header") {inject_mode = c.injectMode;}
    // lib.optionalAttrs ((c.injectHeader or null) != null) {inject_header = c.injectHeader;}
    // lib.optionalAttrs ((c.credentialFormat or null) != null)
    {credential_format = c.credentialFormat;}
    // lib.optionalAttrs ((c.pathPattern or null) != null) {path_pattern = c.pathPattern;}
    // lib.optionalAttrs ((c.pathReplacement or null) != null)
    {path_replacement = c.pathReplacement;}
    // lib.optionalAttrs ((c.queryParamName or null) != null)
    {query_param_name = c.queryParamName;}
    // lib.optionalAttrs ((c.endpointRules or []) != []) {
      endpoint_rules = map (r: {inherit (r) method path;}) (c.endpointRules or []);
    }
    // lib.optionalAttrs ((c.redeemPhantoms or []) != []) {redeem_phantoms = c.redeemPhantoms;};

  # One provider: its extraConfig (null entries unset) overlaid with type, token_endpoints
  # and api_hosts always, inject_header and credential_format when non-null. One token
  # endpoint: host, path and response_fields always, request_body when non-null,
  # request_nonce_fields when non-empty. One response field: path and kind always,
  # format when non-null.
  credentialProvidersOut =
    lib.mapAttrs
    (
      _: p:
        lib.filterAttrs (_: v: v != null) (p.extraConfig or {})
        // {
          type = p.type;
          token_endpoints = map (
            e:
              {
                inherit (e) host path;
                response_fields = map (
                  f:
                    {
                      path = f.path;
                      kind = f.kind;
                    }
                    // lib.optionalAttrs ((f.format or null) != null) {format = f.format;}
                ) (e.responseFields or []);
              }
              // lib.optionalAttrs ((e.requestBody or null) != null) {request_body = e.requestBody;}
              // lib.optionalAttrs ((e.requestNonceFields or []) != [])
              {request_nonce_fields = e.requestNonceFields;}
          ) (p.tokenEndpoints or []);
          api_hosts = p.apiHosts;
        }
        // lib.optionalAttrs ((p.injectHeader or null) != null) {inject_header = p.injectHeader;}
        // lib.optionalAttrs ((p.credentialFormat or null) != null)
        {credential_format = p.credentialFormat;}
    )
    credentialProviders;

  # Routes are keyed in Nix and emitted as an array sorted by route name; each element is
  # its extraConfig (null entries unset) overlaid with name and provider always, env_var
  # and base_url_env_var when non-null, upgrades when non-empty.
  credentialRoutesOut =
    map
    (n: let
      r = credentialRoutes.${n};
    in
      lib.filterAttrs (_: v: v != null) (r.extraConfig or {})
      // {
        name = n;
        provider = r.provider;
      }
      // lib.optionalAttrs ((r.envVar or null) != null) {env_var = r.envVar;}
      // lib.optionalAttrs ((r.baseUrlEnvVar or null) != null)
      {base_url_env_var = r.baseUrlEnvVar;}
      // lib.optionalAttrs ((r.upgrades or []) != []) {
        upgrades = map (u: {inherit (u) origin path;}) (r.upgrades or []);
      })
    (lib.sort lib.lessThan (builtins.attrNames credentialRoutes));
in
  {
    "$schema" = "https://nono.sh/schemas/nono-profile.schema.json";

    # Exactly one base. nono's `extends` only ever ADDS: the schema has no mechanism to
    # remove an inherited filesystem path, and on Linux Landlock is strictly allow-list,
    # so `filesystem.deny` cannot claw one back either. A second base is therefore
    # permanent -- this single-element list IS the isolation boundary between the agents.
    extends = [pack];

    meta = {inherit name;};

    # exclude: inherited from the packs and unrelated to what the agent needs.
    # include: for packs whose own group list is incomplete on NixOS; emitted only when
    # non-empty, so pack-complete profiles keep exactly the JSON they always had.
    groups =
      {inherit exclude;}
      // lib.optionalAttrs (include != []) {inherit include;};

    filesystem =
      {
        allow =
          allow
          ++ lib.optionals editorOn ["$XDG_STATE_HOME/${appName}" "$XDG_CACHE_HOME/${appName}"];
        allow_file = allowFile;
        inherit deny;
      }
      // lib.optionalAttrs (read != []) {inherit read;}
      // lib.optionalAttrs (readFiles != []) {read_file = readFiles;}
      // mediationFs;
  }
  // mediationTop
  // lib.optionalAttrs (environment != {}) {inherit environment;}
  // lib.optionalAttrs allowGpu {
    # nono fails closed: `--allow-gpu` on the command line is refused unless the resolved
    # profile also opts in here, and this key alone grants nothing without the flag.
    allow_gpu = true;
  }
  // lib.optionalAttrs (network != {}) {inherit network;}
  // lib.optionalAttrs (credentialProviders != {}) {
    credential_providers = credentialProvidersOut;
  }
  // lib.optionalAttrs (credentialRoutes != {}) {credential_routes = credentialRoutesOut;}
# NO `interactive` key, deliberately: nono 0.78.0 rejects it as an unknown field.

