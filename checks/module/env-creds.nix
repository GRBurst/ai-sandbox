# The Home Manager integration laws of the typed env filtering and phantom-token
# options: the four-layer single-pass resolution over the emitted profiles, the
# setVars order and the tombstones, the x11 DISPLAY rule, the denied sources of `env://`
# credentials, the option types, the
# fail-closed V rules as Home Manager assertions on harnesses, services and
# variants, and the bases' immunity. Over the standalone fixtures of ./lib.nix.
# Wired by ./default.nix as env-creds.
{
  lib,
  helpers,
}: let
  inherit
    (helpers)
    aiAllProfileNames
    aiBasePack
    aiEmittedProfiles
    aiFailedWith
    aiFailsWith
    aiFixtureWith
    aiNoNvf
    mkAssertionCheck
    ;

  # One emitted profile of a fixture, parsed.
  prof = h: n: builtins.fromJSON h.config.xdg.configFile."nono/profiles/${n}.json".text;

  # The smallest valid custom credential, token endpoint and provider.
  credential = {
    upstream = "https://api.example.com/v1";
    credentialKey = "SHARED_TOKEN";
  };
  endpoint = {
    host = "https://auth.example.com";
    path = "/token";
    responseFields = [{path = "access_token";}];
  };
  provider = {
    tokenEndpoints = [endpoint];
    apiHosts = ["https://api.example.com"];
  };

  # The ten override options of one layer, all at their defaults (a null
  # inherit, an empty tombstone map). The same option set reaches all four surfaces
  # through grants.nix; a duplicate or a missing declaration fails to evaluate.
  allInherit = o:
    o.allowVars
    == null
    && o.denyVars == null
    && o.caseInsensitiveVars == null
    && o.credentials == null
    && o.allowDomain == null
    && o.denyDomain == null
    && o.setVars == {}
    && o.customCredentials == {}
    && o.credentialProviders == {}
    && o.credentialRoutes == {};

  # A fixture with a packDefaults entry and a generic variant, so every layer is
  # readable; and a credential-shaped harness whose options sit at their defaults.
  wired = aiFixtureWith {
    programs.aiSandbox = {
      packDefaults."nolabs-ai/pi" = {};
      variants.v = {
        harness = "pi";
        suffix = "v";
      };
    };
  };
  cred = aiFixtureWith {
    programs.aiSandbox.harnesses.cred = {
      profileName = "cred-local";
      pack = "nolabs-ai/claude";
      customCredentials.k = credential;
      credentialProviders.p = provider;
      credentialRoutes.r = {provider = "p";};
    };
  };

  # The option set, and the fields the resolver returns.
  credentialOptions = import ../../modules/home-manager/credential-options.nix {inherit lib;};
  resolvedNames = lib.attrNames (removeAttrs
    ((import ../../modules/home-manager/profile-merge.nix {inherit lib;}).resolveLayerEnvCreds {defaults = {};})
    ["errors"]);

  # Does a harness option, as the evaluated module declares it, accept `value`? The
  # type alone decides: no assertion runs, and every field is forced.
  harnessOptions = wired.options.programs.aiSandbox.harnesses.type.getSubOptions [];
  accepts = option: value: let
    evaluated = lib.evalModules {
      modules = [
        {options.value = lib.mkOption {inherit (harnessOptions.${option}) type;};}
        {inherit value;}
      ];
    };
  in
    (builtins.tryEval (builtins.deepSeq evaluated.config.value true)).success;

  # Per option a valid entry, and entries the type rejects: a value outside an enum, or
  # a missing required field. A list without a default is not among them: the module
  # system reads it as [ ], and V11 rejects that (the `emptyLists` row).
  typeCases = {
    customCredentials = rec {
      good =
        credential
        // {
          injectMode = "header";
          endpointRules = [
            {
              method = "GET";
              path = "/v1/models";
            }
          ];
        };
      bad = {
        "an unknown injectMode" = good // {injectMode = "cookie";};
        "no upstream" = removeAttrs good ["upstream"];
        "an endpoint rule without method" = good // {endpointRules = [{path = "/v1/models";}];};
        "an endpoint rule without path" = good // {endpointRules = [{method = "GET";}];};
      };
    };
    credentialProviders = let
      withEndpoint = e: provider // {tokenEndpoints = [e];};
      withField = f: withEndpoint (endpoint // {responseFields = [f];});
    in {
      good =
        withEndpoint (endpoint
          // {
            requestBody = "json";
            responseFields = [
              {
                path = "access_token";
                kind = "opaque";
              }
            ];
          })
        // {type = "oauth_capture";};
      bad = {
        "an unknown type" = provider // {type = "oauth_device";};
        "a token endpoint without host" = withEndpoint (removeAttrs endpoint ["host"]);
        "a token endpoint without path" = withEndpoint (removeAttrs endpoint ["path"]);
        "an unknown requestBody" = withEndpoint (endpoint // {requestBody = "xml";});
        "a response field without path" = withField {kind = "opaque";};
        "an unknown response field kind" = withField {
          path = "access_token";
          kind = "bearer";
        };
      };
    };
    credentialRoutes = rec {
      good = {
        provider = "p";
        upgrades = [
          {
            origin = "https://api.example.com";
            path = "/ws";
          }
        ];
      };
      bad = {
        "no provider" = removeAttrs good ["provider"];
        "an upgrade without origin" = good // {upgrades = [{path = "/ws";}];};
        "an upgrade without path" = good // {upgrades = [{origin = "https://api.example.com";}];};
      };
    };
  };

  # What the types get wrong: a rejected valid entry, or an accepted bad one.
  wronglyTyped = lib.concatLists (lib.mapAttrsToList (option: {
      good,
      bad,
    }:
      lib.optional (!(accepts option {x = good;})) "${option}: the valid entry is rejected"
      ++ map (n: "${option}: ${n} is accepted")
      (lib.attrNames (lib.filterAttrs (_: entry: accepts option {x = entry;}) bad)))
    typeCases);

  # Every value of every enum, on one harness.
  requestBodies = ["auto" "json" "form"];
  fieldKinds = ["opaque" "jwt"];
  enums = aiFixtureWith {
    programs.aiSandbox.harnesses.pi = {
      customCredentials = lib.mapAttrs (injectMode: fields: credential // {inherit injectMode;} // fields) {
        header = {};
        url_path = {pathPattern = "/bot{}/";};
        query_param = {queryParamName = "key";};
        basic_auth = {};
      };
      credentialProviders.p =
        provider
        // {
          type = "oauth_capture";
          tokenEndpoints =
            map (requestBody:
              endpoint
              // {
                path = "/token/${requestBody}";
                inherit requestBody;
                responseFields =
                  map (kind: {
                    path = "${kind}_token";
                    inherit kind;
                  })
                  fieldKinds;
              })
            requestBodies;
        };
      credentialRoutes.r.provider = "p";
    };
  };

  # The five setVars layers. E, F and A each have a value in a lower layer that a
  # null of the pack, the harness and the variant deletes.
  ordered = aiFixtureWith {
    programs.aiSandbox = {
      profileDefaults.setVars = {
        A = "pd";
        B = "pd";
        C = "pd";
        E = "pd";
      };
      packDefaults."nolabs-ai/pi".setVars = {
        B = "pack";
        D = "pack";
        E = null;
        F = "pack";
      };
      harnesses.pi.setVars = {
        C = "h";
        F = null;
      };
      variants.v = {
        harness = "pi";
        suffix = "v";
        setVars = {
          A = null;
          D = "var";
          G = "var";
        };
      };
    };
  };
  wantBase = {
    JITI_FS_CACHE = "$XDG_CACHE_HOME/pi/jiti";
    NODE_COMPILE_CACHE = "$XDG_CACHE_HOME/pi/node-compile-cache";
    A = "pd";
    B = "pack";
    C = "h";
    D = "pack";
  };
  wantVariant =
    removeAttrs wantBase ["A"]
    // {
      D = "var";
      G = "var";
    };

  # With the editor grants on, the emitter's XDG_RUNTIME_DIR wins.
  editorSet = aiFixtureWith {
    programs.aiSandbox = {
      editor.enable = true;
      harnesses.pi.setVars.XDG_RUNTIME_DIR = "mine";
    };
  };

  # Distinct values of the list and bool options on all four layers. The claude preset
  # sets nothing and its pack has no defaults, so it shows profileDefaults; `plain` sets
  # nothing, so the pack is its highest layer; `clear` and the variant `c` clear the
  # inherited denyVars with [].
  layer = tag: {
    allowVars = ["ALLOW_${tag}"];
    denyVars = ["DENY_${tag}"];
    credentials = ["cred_${tag}"];
    allowDomain = ["allow-${tag}.example.com"];
    denyDomain = ["deny-${tag}.example.com"];
  };
  layered = aiFixtureWith {
    programs.aiSandbox = {
      profileDefaults = layer "defaults" // {caseInsensitiveVars = true;};
      packDefaults."nolabs-ai/pi" = layer "pack" // {caseInsensitiveVars = false;};
      harnesses.pi = layer "harness" // {caseInsensitiveVars = true;};
      harnesses.plain = {
        profileName = "plain-local";
        pack = "nolabs-ai/pi";
      };
      harnesses.clear = {
        profileName = "clear-local";
        pack = "nolabs-ai/pi";
        denyVars = [];
      };
      variants.v =
        layer "variant"
        // {
          harness = "pi";
          suffix = "v";
          caseInsensitiveVars = false;
        };
      variants.c = {
        harness = "pi";
        suffix = "c";
        denyVars = [];
      };
    };
  };
  # The filtering keys of one emitted profile, set_vars aside (it has rows of its own).
  filtering = n: let
    p = prof layered n;
  in {
    environment = removeAttrs p.environment ["set_vars"];
    network = p.network or {};
  };
  wantFiltering = tag: caseInsensitive: {
    environment =
      {
        allow_vars = ["ALLOW_${tag}"];
        deny_vars = ["DENY_${tag}"];
      }
      // lib.optionalAttrs caseInsensitive {case_insensitive_vars = true;};
    network = {
      credentials = ["cred_${tag}"];
      allow_domain = ["allow-${tag}.example.com"];
      deny_domain = ["deny-${tag}.example.com"];
    };
  };

  # The x11 rule, inherited and explicit.
  x11Inherited = aiFixtureWith {
    programs.aiSandbox.profileDefaults.denyVars = ["WAYLAND_DISPLAY" "DISPLAY" "API_KEY"];
  };
  x11Explicit = aiFixtureWith {
    programs.aiSandbox.variants.claude_gpu.denyVars = ["WAYLAND_DISPLAY"];
  };

  # An auto-activating custom credential, a provider and its route, inherited from
  # profileDefaults and tombstoned by a variant.
  tombstoned = aiFixtureWith {
    programs.aiSandbox = {
      profileDefaults = {
        customCredentials.shared = credential;
        credentialProviders.p = provider;
        credentialRoutes.r.provider = "p";
      };
      variants.t = {
        harness = "pi";
        suffix = "t";
        customCredentials.shared = null;
        credentialProviders.p = null;
        credentialRoutes.r = null;
      };
    };
  };

  # `env://` credentials: one from profileDefaults, one of a harness, and one of a variant
  # that clears the inherited denyVars and deletes the harness's credential.
  envSourced = aiFixtureWith {
    programs.aiSandbox = {
      profileDefaults.customCredentials.shared = credential // {credentialKey = "env://SHARED_KEY";};
      harnesses.pi.customCredentials.own =
        credential
        // {
          activate = false;
          credentialKey = "env://HARNESS_KEY";
          envVar = "HARNESS_KEY";
        };
      variants.v = {
        harness = "pi";
        suffix = "v";
        denyVars = [];
        customCredentials = {
          own = null;
          client = {
            inherit (credential) upstream;
            extraConfig.auth = {
              token_url = "https://auth.example.com/token";
              client_id = "public-id";
              client_secret = "env://CLIENT_SECRET";
            };
          };
        };
      };
      services.opencode-web = {
        enable = true;
        profile.denyVars = ["MINE"];
      };
    };
  };

  # Credentials for which nono reads its own environment without an env:// source.
  ambient = aiFixtureWith {
    programs.aiSandbox = {
      harnesses.pi.customCredentials.s3 = {
        inherit (credential) upstream;
        extraConfig.aws_auth = {};
      };
      variants.v = {
        harness = "pi";
        suffix = "v";
        denyVars = [];
        customCredentials = {
          s3 = null;
          vault =
            credential
            // {
              credentialKey = "bw://item/password";
              envVar = "VAULT_KEY";
            };
        };
      };
    };
  };

  # One rule of a custom credential.
  endpointRules = [
    {
      method = "GET";
      path = "/v1/models";
    }
  ];

  # A service profile's listen port together with credentials.
  serviceCredentials = aiFixtureWith {
    programs.aiSandbox.services.opencode-web = {
      enable = true;
      profile.credentials = ["my_api"];
    };
  };

  # `credentials = [ ]` against an activating custom credential, for every profile.
  v2 = aiFailedWith {
    programs.aiSandbox.profileDefaults = {
      credentials = [];
      customCredentials.k = credential;
    };
  };

  # The required lists of a provider, each left out once; every provider has its route.
  emptyLists = aiFailedWith {
    programs.aiSandbox.harnesses.pi = rec {
      credentialProviders = {
        no-endpoints = removeAttrs provider ["tokenEndpoints"];
        no-fields = provider // {tokenEndpoints = [(removeAttrs endpoint ["responseFields"] // {path = "/other";})];};
        no-hosts = removeAttrs provider ["apiHosts"];
      };
      credentialRoutes = lib.mapAttrs (name: _: {provider = name;}) credentialProviders;
    };
  };

  # The valid credential configuration: no failing assertion at all.
  valid = aiFailedWith {
    programs.aiSandbox.harnesses.pi = {
      setVars = {MY_VAR = "x";};
      allowVars = ["MY_VAR" "PATH"];
      denyVars = ["SECRET"];
      customCredentials.k =
        credential
        // {
          credentialKey = "env://MY_TOKEN";
          envVar = "MY_TOKEN";
        };
      credentialProviders.p = provider;
      credentialRoutes.r = {
        provider = "p";
        envVar = "P_TOKEN";
      };
    };
  };

  # pi with a route named `github` and a token endpoint on gitlab.com, so the flags
  # `--credential github` and `--credential gitlab` each meet one rule on its profiles.
  flagged = extra:
    aiFailedWith {
      imports = [extra];
      programs.aiSandbox.harnesses.pi = {
        credentialProviders.p = provider // {tokenEndpoints = [(endpoint // {host = "https://gitlab.com";})];};
        credentialRoutes.github.provider = "p";
      };
    };
  # Exactly these assertions, each given by its start.
  failWith = starts: failed:
    lib.length failed == lib.length starts && lib.all (start: lib.count (lib.hasPrefix start) failed == 1) starts;
  piVariant = suffix: nonoArgs: {
    harness = "pi";
    inherit suffix nonoArgs;
  };

  # The bases never pass through the resolver.
  basesUnderDefaults = aiFixtureWith {
    programs.aiSandbox.profileDefaults = {
      credentials = ["c1"];
      allowVars = ["A"];
      customCredentials.shared = credential;
    };
  };
in
  mkAssertionCheck "ai-sandbox-env-creds" [
    {
      # All four surfaces carry the ten override options at their defaults.
      condition = let
        c = wired.config.programs.aiSandbox;
      in
        allInherit c.harnesses.pi
        && allInherit c.packDefaults."nolabs-ai/pi"
        && allInherit c.variants.v
        && allInherit c.services.opencode-web.profile;
      message = "env-creds: harnesses, packDefaults, variants and services all carry the ten override options at their defaults (null / { })";
    }
    {
      # profileDefaults keeps its four path options and adds the ten
      # default-layer options with the resolved defaults.
      condition = let
        d = wired.config.programs.aiSandbox.profileDefaults;
      in
        d.denyVars
        == ["WAYLAND_DISPLAY" "DISPLAY"]
        && d.allowVars == []
        && d.caseInsensitiveVars == false
        && d.setVars == {}
        && d.credentials == null
        && d.allowDomain == null
        && d.denyDomain == null
        && d.customCredentials == {}
        && d.credentialProviders == {}
        && d.credentialRoutes == {}
        && d.deny == []
        && d.allow == []
        && d.read == []
        && d.readFile == [];
      message = "env-creds: profileDefaults keeps deny/allow/read/readFile and adds the ten default-layer options";
    }
    {
      # The credential submodule fields sit at their documented defaults (activate
      # true, injectMode header, kind opaque, and the nulls).
      condition = let
        c = cred.config.programs.aiSandbox.harnesses.cred;
        k = c.customCredentials.k;
        p = c.credentialProviders.p;
        r = c.credentialRoutes.r;
        ep = builtins.head p.tokenEndpoints;
        f = builtins.head ep.responseFields;
      in
        k.activate
        == true
        && k.upstream == "https://api.example.com/v1"
        && k.credentialKey == "SHARED_TOKEN"
        && k.envVar == null
        && k.injectMode == "header"
        && k.injectHeader == null
        && k.credentialFormat == null
        && k.pathPattern == null
        && k.pathReplacement == null
        && k.queryParamName == null
        && k.endpointRules == []
        && k.redeemPhantoms == []
        && k.extraConfig == {}
        && p.type == "oauth_capture"
        && ep.requestBody == null
        && ep.requestNonceFields == []
        && f.kind == "opaque"
        && f.format == null
        && p.injectHeader == null
        && p.credentialFormat == null
        && p.extraConfig == {}
        && r.provider == "p"
        && r.envVar == null
        && r.baseUrlEnvVar == null
        && r.upgrades == []
        && r.extraConfig == {};
      message = "env-creds: the credential submodule fields sit at their documented defaults";
    }
    {
      # At defaults no harness, service or variant profile carries any of
      # the new keys (the bases keep the ones their pack declares).
      condition = let
        ps = removeAttrs (aiEmittedProfiles aiNoNvf.config) (lib.attrNames aiBasePack);
        forbidden = p: let
          net = p.network or {};
        in
          !(p.environment or {} ? allow_vars)
          && !(p.environment or {} ? case_insensitive_vars)
          && !(net ? credentials)
          && !(net ? allow_domain)
          && !(net ? deny_domain)
          && !(net ? custom_credentials)
          && !(p ? credential_providers)
          && !(p ? credential_routes);
      in
        ps != {} && lib.all forbidden (lib.attrValues ps);
      message = "env-creds: at defaults no harness, service or variant profile carries the new env or credential keys";
    }
    {
      # response_body, which is no profile key of nono, is emitted nowhere.
      condition = lib.all (f: !(lib.hasInfix "response_body" f.text)) (lib.attrValues (lib.filterAttrs (k: _: lib.hasPrefix "nono/profiles/" k) aiNoNvf.config.xdg.configFile));
      message = "env-creds: no emitted profile carries the key response_body";
    }
    {
      # The profiles stay builtins.toJSON literals: every entry carries a
      # `.text` string the checks parse with builtins.fromJSON. Home Manager
      # mirrors a `.text` entry into a `.source` writeText derivation of its own
      # (modules/lib/file-type.nix), so the presence of `.source` proves nothing;
      # what pkgs.formats.json would do is leave `.text` null and force every
      # parse through import-from-derivation.
      condition =
        lib.all (v: builtins.isString (v.text or null))
        (lib.attrValues (lib.filterAttrs (k: _: lib.hasPrefix "nono/profiles/" k) aiNoNvf.config.xdg.configFile));
      message = "env-creds: the profiles stay .text literals (a formats.json emitter would leave .text null)";
    }
    {
      # The setVars order cacheVars < profileDefaults < packDefaults <
      # harness/service < variant; a null deletes the value of a lower layer.
      condition =
        (prof ordered "pi-claude").environment.set_vars
        == wantBase
        && (prof ordered "pi-claude-v").environment.set_vars == wantVariant;
      message = "env-creds: setVars resolves over the five layers in order, and a null deletes the inherited key";
    }
    {
      # With the editor grants the emitter's XDG_RUNTIME_DIR wins over a setVars
      # entry of the same name.
      condition = (prof editorSet "pi-claude").environment.set_vars.XDG_RUNTIME_DIR == "$XDG_STATE_HOME/nvf/run-pi-claude";
      message = "env-creds: with the editor grants the emitter's XDG_RUNTIME_DIR wins over a setVars entry of the same name";
    }
    {
      # The four-layer override through the Home Manager options: a profile with no
      # layer of its own inherits profileDefaults, and each higher layer replaces the
      # lower lists and bool whole.
      condition =
        filtering "claude-local"
        == wantFiltering "defaults" true
        && filtering "plain-local" == wantFiltering "pack" false
        && filtering "pi-claude" == wantFiltering "harness" true
        && filtering "pi-claude-v" == wantFiltering "variant" false;
      message = "env-creds: the list and bool options resolve over profileDefaults, packDefaults, harness and variant, replaced whole";
    }
    {
      # [] on a harness or a variant clears the inherited denyVars.
      condition =
        !((prof layered "clear-local").environment ? deny_vars)
        && !((prof layered "pi-claude-c").environment ? deny_vars);
      message = "env-creds: denyVars = [ ] on a harness and on a variant clears the inherited list";
    }
    {
      # The x11 rule removes DISPLAY from the inherited denyVars only; an
      # explicit variant denyVars is emitted verbatim.
      condition =
        (prof x11Inherited "claude-local").environment.deny_vars
        == ["WAYLAND_DISPLAY" "DISPLAY" "API_KEY"]
        && (prof x11Inherited "claude-local-gpu").environment.deny_vars == ["WAYLAND_DISPLAY" "API_KEY"]
        && (prof x11Explicit "claude-local-gpu").environment.deny_vars == ["WAYLAND_DISPLAY"];
      message = "env-creds: x11 removes DISPLAY from the inherited denyVars only; an explicit variant denyVars is emitted verbatim";
    }
    {
      # A variant tombstones an auto-activating custom credential out of both
      # network.custom_credentials and network.credentials; its harness keeps both.
      condition = let
        baseNet = (prof tombstoned "pi-claude").network or {};
        varNet = (prof tombstoned "pi-claude-t").network or {};
      in
        (baseNet.credentials or null)
        == ["shared"]
        && builtins.hasAttr "shared" (baseNet.custom_credentials or {})
        && !(varNet ? credentials)
        && !(varNet ? custom_credentials);
      message = "env-creds: a variant tombstone removes an auto-activated custom credential from both network keys; its harness emits both";
    }
    {
      # The same for a provider and its route.
      condition = let
        base = prof tombstoned "pi-claude";
        variant = prof tombstoned "pi-claude-t";
      in
        lib.attrNames (base.credential_providers or {})
        == ["p"]
        && map (r: r.name) (base.credential_routes or []) == ["r"]
        && !(variant ? credential_providers)
        && !(variant ? credential_routes);
      message = "env-creds: null on a variant deletes the credential provider and route inherited from profileDefaults; its harness emits both";
    }
    {
      # The variable an env:// credential is read from is denied on every profile that
      # resolves the credential, after the list the layers give.
      condition = let
        deny = n: (prof envSourced n).environment.deny_vars or [];
      in
        deny "claude-local"
        == ["WAYLAND_DISPLAY" "DISPLAY" "SHARED_KEY"]
        && deny "claude-local-gpu" == ["WAYLAND_DISPLAY" "SHARED_KEY"]
        && deny "pi-claude" == ["WAYLAND_DISPLAY" "DISPLAY" "HARNESS_KEY" "SHARED_KEY"]
        && deny "pi-claude-v" == ["CLIENT_SECRET" "SHARED_KEY"]
        && deny "opencode-web" == ["MINE" "SHARED_KEY"];
      message = "env-creds: the source variable of an env:// credential is denied on a harness, a GPU twin, a variant with denyVars = [ ] and a service";
    }
    {
      condition = let
        deny = n: (prof ambient n).environment.deny_vars or [];
      in
        deny "pi-claude"
        == ["WAYLAND_DISPLAY" "DISPLAY" "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "SECRET_ACCESS_KEY" "AWS_SESSION_TOKEN" "AWS_CONTAINER_AUTHORIZATION_TOKEN" "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI" "AWS_CONTAINER_CREDENTIALS_FULL_URI"]
        && deny "pi-claude-v" == ["BW_SESSION"];
      message = "env-creds: aws_auth denies the AWS key variables on a harness, and a bw:// source BW_SESSION on a variant with denyVars = [ ]";
    }
    {
      # A service profile carries network.listen_port and network.credentials in one
      # network object.
      condition = let
        net = (prof serviceCredentials "opencode-web").network or {};
      in
        (net.listen_port or null)
        == [15435]
        && (net.credentials or null) == ["my_api"];
      message = "env-creds: a service profile carries listen_port and credentials in one network object";
    }
    {
      # An option in one set only, or one the resolver does not return, would be
      # accepted and ignored.
      condition =
        credentialOptions.envCredNames
        == lib.attrNames credentialOptions.mkDefaultEnvCredOptions
        && credentialOptions.envCredNames == lib.attrNames credentialOptions.mkOverrideEnvCredOptions
        && credentialOptions.envCredNames == resolvedNames;
      message = "env-creds: the default options, the override options, the names profiles.nix reads and the resolved fields are the same set";
    }
    {
      # Each enum value is accepted and reaches the JSON (`header`, nono's default, as
      # an absent inject_mode).
      condition = let
        p = prof enums "pi-claude";
        endpoints = p.credential_providers.p.token_endpoints;
      in
        lib.mapAttrs (_: c: c.inject_mode or null) p.network.custom_credentials
        == {
          header = null;
          url_path = "url_path";
          query_param = "query_param";
          basic_auth = "basic_auth";
        }
        && p.credential_providers.p.type == "oauth_capture"
        && map (e: e.request_body) endpoints == requestBodies
        && lib.all (e: map (f: f.kind) e.response_fields == fieldKinds) endpoints;
      message = "env-creds: every value of injectMode, type, requestBody and kind is accepted and emitted";
    }
    {
      # The option types themselves: every wrongly accepted entry is named.
      condition = wronglyTyped == [];
      message = "env-creds: the credential option types take a valid entry and reject unknown enum values and missing required fields; wrong: ${lib.concatStringsSep "; " wronglyTyped}";
    }
    {
      # The required lists have no default, but the module system reads an unset list as
      # [ ]: V11 is what rejects them.
      condition = let
        failed = option: lib.any (lib.hasPrefix "ai-sandbox (pi-claude): V11: credentialProviders.${option} ") emptyLists;
      in
        lib.length emptyLists
        == 3
        && failed "no-endpoints.tokenEndpoints"
        && failed "no-fields.tokenEndpoints[0].responseFields"
        && failed "no-hosts.apiHosts";
      message = "env-creds: a provider without tokenEndpoints, responseFields or apiHosts fails V11";
    }
    {
      # A reserved setVars key on a harness: exactly one assertion, naming the emitted
      # profile and the rule.
      condition = aiFailsWith "ai-sandbox (pi-claude): V1: " {
        programs.aiSandbox.harnesses.pi.setVars.PATH = "/bin";
      };
      message = "env-creds: a reserved setVars.PATH on a harness fails with exactly one ai-sandbox (<profile>): V1: assertion";
    }
    {
      # The same on a service only: service profiles are validated too.
      condition = aiFailsWith "ai-sandbox (opencode-web): V1: " {
        programs.aiSandbox.services.opencode-web = {
          enable = true;
          profile.setVars.PATH = "/bin";
        };
      };
      message = "env-creds: a reserved setVars.PATH on a service fails with exactly one assertion naming the service's profile";
    }
    {
      # `credentials = [ ]` with an activating custom credential fails closed, once per
      # emitted harness and variant profile.
      condition =
        lib.length v2
        == lib.length aiAllProfileNames
        && lib.all (n: lib.any (lib.hasPrefix "ai-sandbox (${n}): V2: ") v2) aiAllProfileNames;
      message = "env-creds: credentials = [ ] with an activating custom credential fails V2 on every emitted profile";
    }
    {
      # response_body in an extraConfig.
      condition = aiFailsWith "ai-sandbox (pi-claude): V10: " {
        programs.aiSandbox.harnesses.pi.customCredentials.k = credential // {extraConfig.response_body = {};};
      };
      message = "env-creds: an extraConfig with response_body on a harness fails with exactly one V10 assertion";
    }
    {
      # The same on a variant only: its own resolved state is validated, and its harness
      # stays valid.
      condition = aiFailsWith "ai-sandbox (pi-claude-v): V10: " {
        programs.aiSandbox.variants.v = {
          harness = "pi";
          suffix = "v";
          customCredentials.k = credential // {extraConfig.response_body = {};};
        };
      };
      message = "env-creds: an extraConfig with response_body on a variant fails with exactly one assertion naming the variant's profile";
    }
    {
      # A route naming no provider; the provider there is has a route of its own.
      condition = aiFailsWith "ai-sandbox (pi-claude): V12: " {
        programs.aiSandbox.harnesses.pi = {
          credentialProviders.p = provider;
          credentialRoutes = {
            r.provider = "missing";
            valid.provider = "p";
          };
        };
      };
      message = "env-creds: a route whose provider is no key of credentialProviders fails with exactly one V12 assertion";
    }
    {
      # A provider without a route: nono 0.80.0 would not capture its tokens.
      condition = aiFailsWith "ai-sandbox (pi-claude): V13: credentialProviders.p " {
        programs.aiSandbox.harnesses.pi.credentialProviders.p = provider;
      };
      message = "env-creds: a provider without a route on a harness fails with exactly one V13 assertion";
    }
    {
      # The same on a variant that deletes the route and keeps the inherited provider; its
      # harness stays valid.
      condition = aiFailsWith "ai-sandbox (pi-claude-v): V13: credentialProviders.p " {
        programs.aiSandbox = {
          harnesses.pi = {
            credentialProviders.p = provider;
            credentialRoutes.r.provider = "p";
          };
          variants.v = {
            harness = "pi";
            suffix = "v";
            credentialRoutes.r = null;
          };
        };
      };
      message = "env-creds: a variant that deletes a route and keeps its provider fails with exactly one V13 assertion naming the variant's profile";
    }
    {
      # A route with the name of an active built-in service: the validator sees the
      # resolved `credentials`.
      condition = aiFailsWith "ai-sandbox (pi-claude): V14: credentialRoutes.github " {
        programs.aiSandbox.harnesses.pi = {
          credentials = ["github"];
          credentialProviders.p = provider;
          credentialRoutes.github.provider = "p";
        };
      };
      message = "env-creds: a route named as an active built-in service on a harness fails with exactly one V14 assertion";
    }
    {
      # The same on a variant whose second apiHosts entry gives the inherited route the
      # name of an inherited credential; its harness stays valid.
      condition = aiFailsWith "ai-sandbox (pi-claude-v): V14: credentialRoutes.r " {
        programs.aiSandbox = {
          harnesses.pi = {
            customCredentials.r_1 = credential;
            credentialProviders.p = provider;
            credentialRoutes.r.provider = "p";
          };
          variants.v = {
            harness = "pi";
            suffix = "v";
            credentialProviders.p = provider // {apiHosts = ["https://api.example.com" "https://api2.example.com"];};
          };
        };
      };
      message = "env-creds: a variant that gives a route the nono name of a credential fails with exactly one V14 assertion naming the variant's profile";
    }
    {
      condition = aiFailsWith "ai-sandbox (pi-claude): V15: customCredentials.k.endpointRules " {
        programs.aiSandbox.harnesses.pi.customCredentials.k =
          credential
          // {
            inherit endpointRules;
            extraConfig.endpoint_policy.default.decision = "allow";
          };
      };
      message = "env-creds: endpointRules next to an endpoint_policy on a harness fail with exactly one V15 assertion";
    }
    {
      # The same on a variant only; its harness has the rules alone.
      condition = aiFailsWith "ai-sandbox (pi-claude-v): V15: customCredentials.k.endpointRules " {
        programs.aiSandbox = {
          harnesses.pi.customCredentials.k = credential // {inherit endpointRules;};
          variants.v = {
            harness = "pi";
            suffix = "v";
            customCredentials.k =
              credential
              // {
                inherit endpointRules;
                extraConfig.endpoint_policy = {};
              };
          };
        };
      };
      message = "env-creds: endpointRules next to an endpoint_policy on a variant fail with exactly one V15 assertion naming the variant's profile";
    }
    {
      condition = aiFailsWith "ai-sandbox (pi-claude): V14: credentialRoutes.GitHub " {
        programs.aiSandbox.harnesses.pi = {
          credentials = ["github"];
          credentialProviders.p = provider;
          credentialRoutes.GitHub.provider = "p";
        };
      };
      message = "env-creds: a route whose name differs only in case from an active built-in service fails with exactly one V14 assertion";
    }
    {
      condition = aiFailsWith "ai-sandbox (pi-claude): V16: credentialProviders.p.apiHosts[0] " {
        programs.aiSandbox.harnesses.pi = {
          credentialProviders.p = provider // {apiHosts = [endpoint.host];};
          credentialRoutes.r.provider = "p";
        };
      };
      message = "env-creds: a provider whose API and token endpoint share an origin fails on a harness with exactly one V16 assertion";
    }
    {
      condition = aiFailsWith "ai-sandbox (pi-claude): V16: credentials activates nono's built-in service `gitlab`" {
        programs.aiSandbox.harnesses.pi = {
          credentials = ["gitlab"];
          credentialProviders.p = provider // {tokenEndpoints = [(endpoint // {host = "https://gitlab.com";})];};
          credentialRoutes.r.provider = "p";
        };
      };
      message = "env-creds: an active built-in service on the origin of a token endpoint fails on a harness with exactly one V16 assertion";
    }
    {
      # A custom credential takes the place of the built-in service, on the harness only.
      condition = aiFailsWith "ai-sandbox (pi-claude-v): V16: credentials activates nono's built-in service `gitlab`" {
        programs.aiSandbox = {
          harnesses.pi = {
            credentials = ["gitlab"];
            customCredentials.gitlab = credential;
            credentialProviders.p = provider // {tokenEndpoints = [(endpoint // {host = "https://gitlab.com";})];};
            credentialRoutes.r.provider = "p";
          };
          variants.v = {
            harness = "pi";
            suffix = "v";
            customCredentials.gitlab = null;
          };
        };
      };
      message = "env-creds: a variant that deletes the custom credential in the place of a built-in service fails with exactly one V16 assertion naming the variant's profile";
    }
    {
      # An inactive credential of the variant on the token endpoint its harness brings.
      condition = aiFailsWith "ai-sandbox (pi-claude-v): V16: customCredentials.k.upstream " {
        programs.aiSandbox = {
          harnesses.pi = {
            credentialProviders.p = provider;
            credentialRoutes.r.provider = "p";
          };
          variants.v = {
            harness = "pi";
            suffix = "v";
            customCredentials.k =
              credential
              // {
                activate = false;
                upstream = "${endpoint.host}/v1";
              };
          };
        };
      };
      message = "env-creds: a credential on the origin of a token endpoint fails on a variant with exactly one V16 assertion naming the variant's profile";
    }
    {
      # The module's flags are on every alias, so on the harness's profile and its
      # variant's; the other harnesses have no route the flag could meet.
      condition =
        failWith ["ai-sandbox (pi-claude): V14: credentialRoutes.github " "ai-sandbox (pi-claude-v): V14: credentialRoutes.github "]
        (flagged {
          programs.aiSandbox = {
            nonoArgs = ["--allow-cwd" "--credential" "github"];
            variants.v = piVariant "v" [];
          };
        });
      message = "env-creds: `--credential` in nonoArgs that names a route fails V14 on the profile of the harness and of its variant, and on no other";
    }
    {
      condition =
        failWith ["ai-sandbox (pi-claude): V16: nonoArgs activates, with `--credential gitlab`, "]
        (flagged {programs.aiSandbox.nonoArgs = ["--credential=gitlab"];})
        && failWith ["ai-sandbox (pi-claude): V16: nonoArgs has `--allow-domain` with a path on `gitlab.com`"]
        (flagged {programs.aiSandbox.nonoArgs = ["--allow-domain" "https://gitlab.com/my-org/**"];});
      message = "env-creds: `--credential` and `--allow-domain` in nonoArgs on the origin of a token endpoint fail V16";
    }
    {
      # Two aliases with one profile: the flags of both count, whichever the profile is
      # emitted for, and neither those of another variant nor the harness's own profile.
      condition =
        failWith ["ai-sandbox (pi-claude-v): V14: credentialRoutes.github " "ai-sandbox (pi-claude-v): V16: nonoArgs activates, with `--credential gitlab`, "]
        (flagged {
          programs.aiSandbox.variants = {
            v1 = piVariant "v" ["--credential" "github"];
            v2 = piVariant "v" ["--credential" "gitlab"];
            w = piVariant "w" ["--credential" "openai"];
          };
        });
      message = "env-creds: the flags of every variant that shares a profile count for that profile only";
    }
    {
      condition =
        failWith ["ai-sandbox (pi-claude-gpu): V14: credentialRoutes.github "]
        (flagged {
          programs.aiSandbox.gpu = {
            variants.pi_gpu = "pi";
            args = ["--allow-gpu" "--credential" "github"];
          };
        });
      message = "env-creds: `--credential` in gpu.args that names a route fails V14 on the profile of the GPU twin only";
    }
    {
      # A service runs nono with flags of its own, and without nono no alias has any.
      condition =
        aiFailedWith {
          programs.aiSandbox = {
            nonoArgs = ["--credential" "github"];
            services.opencode-web = {
              enable = true;
              profile = {
                credentialProviders.p = provider;
                credentialRoutes.github.provider = "p";
              };
            };
          };
        }
        == []
        && flagged {
          programs.aiSandbox = {
            nonoArgs = ["--credential" "github"];
            nono.enable = false;
            isolation.enable = false;
          };
        }
        == [];
      message = "env-creds: nonoArgs do not count for a service's profile, nor with nono.enable = false";
    }
    {
      # The way to activate a built-in service before the `credentials` option.
      condition =
        flagged {programs.aiSandbox.nonoArgs = ["--allow-cwd" "--credential" "openai" "--allow-domain" "https://github.com/my-org/**"];}
        == [];
      message = "env-creds: `--credential` and `--allow-domain` that meet no route and no token endpoint add no failing assertion";
    }
    {
      # nono reads an entry of the option as a host name, so it gives no address.
      condition =
        flagged {programs.aiSandbox.harnesses.pi.allowDomain = ["https://gitlab.com/oauth/token"];}
        == [];
      message = "env-creds: a URL in the option allowDomain is no V16 error, because nono gives it no address";
    }
    {
      condition = valid == [];
      message = "env-creds: a valid credential configuration adds no failing assertion";
    }
    {
      condition = aiFailedWith {} == [];
      message = "env-creds: the default configuration adds no failing assertion";
    }
    {
      # The ai-sandbox bases never pass through the resolver: with profileDefaults
      # credentials, customCredentials and allowVars set, both bases stay
      # byte-identical to the defaults' ones.
      condition = lib.all (b: prof basesUnderDefaults b == prof aiNoNvf b) (lib.attrNames aiBasePack);
      message = "env-creds: the bases stay byte-identical while profileDefaults carries credentials, customCredentials and allowVars";
    }
  ]
