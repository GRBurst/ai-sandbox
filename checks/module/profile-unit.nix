# Unit rows of the pure profile emitter (modules/home-manager/profile.nix): synthetic
# arguments, no home-manager evaluation. Wired by ./default.nix as ai-sandbox-profile-unit.
{
  lib,
  helpers,
}: let
  inherit (helpers) mkAssertionCheck;
  emit = import (helpers.module + "/profile.nix") {inherit lib;};
  base = {
    name = "t";
    pack = "p/t";
    deny = ["$HOME/.d"];
  };
  plain = emit base;
  editorOn = emit (base
    // {
      editor = {readFile = ["$XDG_STATE_HOME/mode"];};
      readFile = ["$HOME/r"];
    });
  mediated = emit (base // {mediation = true;});
  mediatedEditor = emit (base
    // {
      mediation = true;
      editor = {};
    });
  # A fully shaped custom credential, the shape the resolver hands the emitter: the
  # Nix-only `activate` and the `extraConfig` wrapper never reach the JSON, null fields
  # stay out, and the camelCase option names become their snake_case keys.
  credEntry = {
    activate = true;
    upstream = "https://api.example.com/v1";
    credentialKey = "env://REAL_UPSTREAM_KEY";
    envVar = "REAL_UPSTREAM_KEY";
    injectMode = "header";
    injectHeader = "Authorization";
    credentialFormat = "Bearer {}";
    pathPattern = null;
    pathReplacement = null;
    queryParamName = null;
    endpointRules = [
      {
        method = "POST";
        path = "/v1/chat/completions";
      }
    ];
    redeemPhantoms = [];
    extraConfig = {
      auth = {
        type = "bearer";
        token = "env://REAL_UPSTREAM_KEY";
      };
      tls_ca = null;
    };
  };
  urlCredEntry =
    credEntry
    // {
      injectMode = "url_path";
      injectHeader = null;
      pathPattern = "/v1/{}";
      pathReplacement = "/v2/real";
      endpointRules = [];
      redeemPhantoms = ["phantom_a"];
      extraConfig = {};
    };
  providerEntry = {
    type = "oauth_capture";
    tokenEndpoints = [
      {
        host = "oauth.example.com";
        path = "/token";
        responseFields = [
          {
            path = "access_token";
            kind = "opaque";
            format = null;
          }
          {
            path = "expires_in";
            kind = "opaque";
            format = "{}";
          }
        ];
        requestBody = null;
        requestNonceFields = ["nonce"];
      }
    ];
    apiHosts = ["https://api.example.com"];
    injectHeader = "Authorization";
    credentialFormat = null;
    extraConfig = {
      credential_store = "keyring";
      helpers = null;
    };
  };
  leanProvider =
    providerEntry
    // {
      injectHeader = null;
      tokenEndpoints = [
        {
          host = "oauth.example.com";
          path = "/token";
          responseFields = [
            {
              path = "access_token";
              kind = "jwt";
            }
          ];
          requestBody = "json";
          requestNonceFields = [];
        }
      ];
    };
  routeA = {
    provider = "anthropic";
    envVar = "AGENT_TOKEN";
    baseUrlEnvVar = null;
    upgrades = [];
    extraConfig = {};
  };
  routeZ = {
    provider = "anthropic";
    envVar = null;
    baseUrlEnvVar = "ANTHROPIC_BASE_URL";
    upgrades = [
      {
        origin = "https://api.example.com";
        path = "/v1/";
      }
    ];
    extraConfig = {
      endpoint_policy = "shadow";
    };
  };
  hasUnixSocket = p: lib.any (lib.hasPrefix "unix_socket") (lib.attrNames p.filesystem);
in
  mkAssertionCheck "ai-sandbox-profile-unit" [
    {
      condition = plain.extends == ["p/t"];
      message = "profile-unit: exactly one extends entry, the pack";
    }
    {
      condition = !(plain ? interactive) && !(editorOn ? interactive);
      message = "profile-unit: no `interactive` key (nono 0.78 rejects it)";
    }
    {
      condition = plain.filesystem.deny == ["$HOME/.d"] && (emit (base // {deny = [];})).filesystem ? deny;
      message = "profile-unit: filesystem.deny is emitted from the argument, also when empty";
    }
    {
      condition =
        plain
        == {
          "$schema" = "https://nono.sh/schemas/nono-profile.schema.json";
          extends = ["p/t"];
          meta.name = "t";
          groups.exclude = [];
          filesystem = {
            allow = [];
            allow_file = [];
            deny = ["$HOME/.d"];
          };
        };
      message = "profile-unit: the minimal profile is exactly the pinned literal (no optional key leaks in)";
    }
    {
      condition = !(plain ? allow_gpu) && (emit (base // {allowGpu = true;})).allow_gpu == true;
      message = "profile-unit: allow_gpu only with allowGpu";
    }
    {
      condition = !(plain ? network) && (emit (base // {listenPorts = [1234];})).network.listen_port == [1234];
      message = "profile-unit: network.listen_port only when ports are given";
    }
    {
      condition = !(plain.groups ? include) && (emit (base // {include = ["g"];})).groups.include == ["g"];
      message = "profile-unit: groups.include only when non-empty";
    }
    {
      condition = !(plain ? linux) && !(hasUnixSocket plain) && !(editorOn ? linux) && !(plain ? environment);
      message = "profile-unit: no mediation keys and no environment without mediation/editor/cache pins";
    }
    {
      condition =
        editorOn.filesystem.allow
        == ["$XDG_STATE_HOME/nvf" "$XDG_CACHE_HOME/nvf"]
        && editorOn.environment.set_vars.XDG_RUNTIME_DIR == "$XDG_STATE_HOME/nvf/run-t"
        && editorOn.filesystem.read_file == ["$XDG_STATE_HOME/mode" "$HOME/r"];
      message = "profile-unit: the editor grants, the per-profile runtime dir and the editor's read file (before the profile's own) appear with editor";
    }
    {
      condition =
        mediated.linux.af_unix_mediation
        == "pathname"
        && mediated.filesystem.unix_socket == ["/nix/var/nix/daemon-socket/socket" "/run/nscd/socket"]
        && mediated.filesystem.unix_socket_subtree_bind == ["$TMPDIR"]
        && mediatedEditor.filesystem.unix_socket_subtree_bind == ["$TMPDIR" "$XDG_STATE_HOME/nvf/run-t"];
      message = "profile-unit: mediation emits the socket grant set, plus the editor runtime dir with editor";
    }
    {
      condition =
        (emit (base
          // {
            setVars = {A = "1";};
            denyVars = ["X"];
          })).environment
        == {
          set_vars = {A = "1";};
          deny_vars = ["X"];
        };
      message = "profile-unit: set_vars and deny_vars pass through";
    }
    {
      condition =
        lib.sort lib.lessThan (builtins.attrNames (builtins.functionArgs emit))
        == [
          "allow"
          "allowDomain"
          "allowFile"
          "allowGpu"
          "allowVars"
          "caseInsensitiveVars"
          "credentialProviders"
          "credentialRoutes"
          "credentials"
          "customCredentials"
          "deny"
          "denyDomain"
          "denyVars"
          "editor"
          "exclude"
          "include"
          "listenPorts"
          "mediation"
          "name"
          "pack"
          "read"
          "readFile"
          "setVars"
          "unixSocketDirs"
          "unixSocketSubtreeBind"
        ]
        && lib.sort lib.lessThan (builtins.attrNames (lib.filterAttrs (_: v: !v) (builtins.functionArgs emit)))
        == ["name" "pack"];
      message = "profile-unit: the formal argument set is exactly those 25 names -- the eight new ones included, every pre-existing one kept, name and pack the only required arguments";
    }
    {
      condition =
        emit (base
          // {
            allowVars = [];
            caseInsensitiveVars = false;
            credentials = null;
            allowDomain = null;
            denyDomain = null;
            customCredentials = {};
            credentialProviders = {};
            credentialRoutes = {};
          })
        == plain;
      message = "profile-unit: the eight new arguments at their defaults emit exactly the default profile";
    }
    {
      condition =
        (emit (base // {allowVars = ["*" "NODE_OPTIONS"];})).environment or {}
        == {allow_vars = ["*" "NODE_OPTIONS"];}
        && !((emit (base // {allowVars = [];})) ? environment)
        && (emit (base // {caseInsensitiveVars = true;})).environment or {}
        == {case_insensitive_vars = true;}
        && !((emit (base // {caseInsensitiveVars = false;})) ? environment);
      message = "profile-unit: environment.allow_vars iff allowVars != [], and case_insensitive_vars is the key only when true, never with false";
    }
    {
      condition =
        (emit (base
          // {
            allowVars = ["*"];
            caseInsensitiveVars = true;
            setVars = {A = "1";};
            denyVars = ["X"];
          })).environment or {
        }
        == {
          allow_vars = ["*"];
          deny_vars = ["X"];
          case_insensitive_vars = true;
          set_vars = {A = "1";};
        };
      message = "profile-unit: all four environment keys together, set_vars from the final setVars";
    }
    {
      condition =
        !((emit (base
          // {
            allowVars = [];
            caseInsensitiveVars = false;
            setVars = {};
            denyVars = [];
          })) ? environment);
      message = "profile-unit: environment is absent when all four are absent";
    }
    {
      condition =
        (emit (base
          // {
            listenPorts = [15435];
            credentials = ["my_api"];
          })).network or {
        }
        == {
          listen_port = [15435];
          credentials = ["my_api"];
        };
      message = "profile-unit: listen_port and credentials appear in one and the same network object";
    }
    {
      condition =
        (emit (base // {credentials = [];})).network or {}
        == {credentials = [];}
        && !((emit (base // {credentials = null;})) ? network)
        && (emit (base // {allowDomain = [];})).network or {} == {allow_domain = [];}
        && (emit (base // {denyDomain = [];})).network or {} == {deny_domain = [];}
        && (emit (base // {denyDomain = ["api.example.com"];})).network or {}
        == {deny_domain = ["api.example.com"];}
        && !((emit (base
          // {
            listenPorts = [];
            credentials = null;
            allowDomain = null;
            denyDomain = null;
            customCredentials = {};
          })) ? network);
      message = "profile-unit: credentials and the domain filters emit when non-null, [] included; network is absent iff all five are absent";
    }
    {
      condition =
        (emit (base // {customCredentials = {openai = credEntry;};})).network or {}
        == {
          custom_credentials = {
            openai = {
              upstream = "https://api.example.com/v1";
              credential_key = "env://REAL_UPSTREAM_KEY";
              env_var = "REAL_UPSTREAM_KEY";
              inject_header = "Authorization";
              credential_format = "Bearer {}";
              endpoint_rules = [
                {
                  method = "POST";
                  path = "/v1/chat/completions";
                }
              ];
              auth = {
                type = "bearer";
                token = "env://REAL_UPSTREAM_KEY";
              };
            };
          };
        };
      message = "profile-unit: a custom credential emits managed snake_case keys and extraConfig without its null entries; activate, extraConfig and every camelCase name stay out";
    }
    {
      condition = let
        net =
          (emit (base // {customCredentials = {p = urlCredEntry;};})).network or {};
        cc = (net.custom_credentials or {}).p or {};
      in
        (cc.inject_mode or null)
        == "url_path"
        && (cc.path_pattern or null) == "/v1/{}"
        && (cc.path_replacement or null) == "/v2/real"
        && (cc.redeem_phantoms or null) == ["phantom_a"]
        && !(cc ? inject_header)
        && !(cc ? endpoint_rules);
      message = "profile-unit: inject_mode emits when not \"header\", endpoint_rules and redeem_phantoms only when non-empty";
    }
    {
      condition = let
        net =
          (emit (base
            // {
              customCredentials = {
                minimal = {
                  upstream = "https://api.example.com";
                  extraConfig = {auth = {};};
                };
              };
            })).network or {
          };
      in
        (net.custom_credentials or {}).minimal or {}
        == {
          upstream = "https://api.example.com";
          auth = {};
        };
      message = "profile-unit: an entry with only upstream and extraConfig emits exactly those two keys (absent fields read as null)";
    }
    {
      condition =
        (emit (base
          // {
            customCredentials.q = {
              upstream = "https://api.example.com";
              credentialKey = "env://REAL_UPSTREAM_KEY";
              injectMode = "query_param";
              queryParamName = "key";
            };
          })).network or {
        }
        == {
          custom_credentials.q = {
            upstream = "https://api.example.com";
            credential_key = "env://REAL_UPSTREAM_KEY";
            inject_mode = "query_param";
            query_param_name = "key";
          };
        };
      message = "profile-unit: query_param mode emits inject_mode and query_param_name";
    }
    {
      condition =
        (emit (base
          // {
            customCredentials.c =
              credEntry
              // {
                injectMode = "query_param";
                pathPattern = "/v1/{}";
                pathReplacement = "/v2/{}";
                queryParamName = "key";
                redeemPhantoms = ["phantom_a"];
                extraConfig = lib.genAttrs [
                  "upstream"
                  "credential_key"
                  "env_var"
                  "inject_mode"
                  "inject_header"
                  "credential_format"
                  "path_pattern"
                  "path_replacement"
                  "query_param_name"
                  "endpoint_rules"
                  "redeem_phantoms"
                ] (_: "from-extraConfig");
              };
          })).network or {
        }
        == {
          custom_credentials.c = {
            upstream = "https://api.example.com/v1";
            credential_key = "env://REAL_UPSTREAM_KEY";
            env_var = "REAL_UPSTREAM_KEY";
            inject_mode = "query_param";
            inject_header = "Authorization";
            credential_format = "Bearer {}";
            path_pattern = "/v1/{}";
            path_replacement = "/v2/{}";
            query_param_name = "key";
            endpoint_rules = [
              {
                method = "POST";
                path = "/v1/chat/completions";
              }
            ];
            redeem_phantoms = ["phantom_a"];
          };
        };
      message = "profile-unit: a custom credential's managed keys win over the same keys in its extraConfig";
    }
    {
      condition = !((emit (base // {customCredentials = {};})) ? network);
      message = "profile-unit: custom_credentials emits iff non-empty";
    }
    {
      condition =
        ((emit (base // {credentialProviders = {anthropic = providerEntry;};})).credential_providers or {}).anthropic or {}
        == {
          type = "oauth_capture";
          token_endpoints = [
            {
              host = "oauth.example.com";
              path = "/token";
              response_fields = [
                {
                  path = "access_token";
                  kind = "opaque";
                }
                {
                  path = "expires_in";
                  kind = "opaque";
                  format = "{}";
                }
              ];
              request_nonce_fields = ["nonce"];
            }
          ];
          api_hosts = ["https://api.example.com"];
          inject_header = "Authorization";
          credential_store = "keyring";
        };
      message = "profile-unit: a provider emits type, token_endpoints (response_fields with kind always and format only when non-null, request_body only when non-null, request_nonce_fields only when non-empty), api_hosts and extraConfig without null entries";
    }
    {
      condition = let
        p =
          (emit (base // {credentialProviders = {lean = leanProvider;};})).credential_providers or {};
        lean = p.lean or {};
        eps = lean.token_endpoints or [];
        ep =
          if eps == []
          then {}
          else builtins.head eps;
        fields = ep.response_fields or [];
        f0 =
          if fields == []
          then {}
          else builtins.head fields;
      in
        (p ? lean)
        && !(lean ? inject_header)
        && !(lean ? credential_format)
        && (ep.request_body or null) == "json"
        && !(ep ? request_nonce_fields)
        && (f0.kind or null) == "jwt"
        && !((emit (base // {credentialProviders = {};})) ? credential_providers);
      message = "profile-unit: null provider optionals stay out, a response field keeps kind without format, and credential_providers emits iff non-empty";
    }
    {
      condition =
        (emit (base
          // {
            credentialProviders.f =
              providerEntry
              // {
                tokenEndpoints = [];
                credentialFormat = "Bearer {}";
                extraConfig = {};
              };
          })).credential_providers or {
        }
        == {
          f = {
            type = "oauth_capture";
            token_endpoints = [];
            api_hosts = ["https://api.example.com"];
            inject_header = "Authorization";
            credential_format = "Bearer {}";
          };
        };
      message = "profile-unit: a provider's non-null credentialFormat emits as credential_format";
    }
    {
      condition =
        (emit (base
          // {
            credentialProviders.c =
              providerEntry
              // {
                tokenEndpoints = [];
                credentialFormat = "Bearer {}";
                extraConfig = lib.genAttrs [
                  "type"
                  "token_endpoints"
                  "api_hosts"
                  "inject_header"
                  "credential_format"
                ] (_: "from-extraConfig");
              };
          })).credential_providers or {
        }
        == {
          c = {
            type = "oauth_capture";
            token_endpoints = [];
            api_hosts = ["https://api.example.com"];
            inject_header = "Authorization";
            credential_format = "Bearer {}";
          };
        };
      message = "profile-unit: a provider's managed keys win over the same keys in its extraConfig";
    }
    {
      condition =
        (emit (base
          // {
            credentialRoutes = {
              z = routeZ;
              a = routeA;
            };
          })).credential_routes or null
        == [
          {
            name = "a";
            provider = "anthropic";
            env_var = "AGENT_TOKEN";
          }
          {
            name = "z";
            provider = "anthropic";
            base_url_env_var = "ANTHROPIC_BASE_URL";
            upgrades = [
              {
                origin = "https://api.example.com";
                path = "/v1/";
              }
            ];
            endpoint_policy = "shadow";
          }
        ];
      message = "profile-unit: credential_routes is an array sorted by route name; each element is the managed keys (env_var and base_url_env_var only when non-null, upgrades only when non-empty) plus extraConfig without null entries";
    }
    {
      condition =
        (emit (base
          // {
            credentialRoutes = {
              a =
                routeZ
                // {
                  envVar = "AGENT_TOKEN";
                  extraConfig = {
                    name = "zz";
                    provider = "other";
                    env_var = "OTHER";
                    base_url_env_var = "OTHER_URL";
                    upgrades = [];
                  };
                };
            };
          })).credential_routes or null
        == [
          {
            name = "a";
            provider = "anthropic";
            env_var = "AGENT_TOKEN";
            base_url_env_var = "ANTHROPIC_BASE_URL";
            upgrades = [
              {
                origin = "https://api.example.com";
                path = "/v1/";
              }
            ];
          }
        ];
      message = "profile-unit: a route's managed keys win over the same keys in its extraConfig";
    }
    {
      condition =
        (emit (base
          // {
            credentialRoutes.a = routeA // {extraConfig.endpoint_policy = null;};
          })).credential_routes or null
        == [
          {
            name = "a";
            provider = "anthropic";
            env_var = "AGENT_TOKEN";
          }
        ];
      message = "profile-unit: a null extraConfig entry of a route stays out";
    }
    {
      condition = !((emit (base // {credentialRoutes = {};})) ? credential_routes);
      message = "profile-unit: credential_routes emits iff non-empty";
    }
  ]
