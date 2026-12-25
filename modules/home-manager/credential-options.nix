# The typed submodule types of the environment filtering and the proxy-side phantom
# tokens, and the two option sets that consume them: mkDefaultEnvCredOptions for
# `profileDefaults` (concrete types, the resolved defaults) and mkOverrideEnvCredOptions
# for the four layers above it -- `packDefaults.<pack>`, the harness/service profile and
# the variant (nullable overrides, tombstone attrsets). Pure types only: the single-pass
# resolution is profile-merge.nix and the wiring is profiles.nix.
{lib}: let
  inherit
    (lib.types)
    anything
    attrsOf
    bool
    enum
    nullOr
    submodule
    ;
  str = lib.types.str;
  strList = lib.types.listOf str;

  # One endpoint rule of a custom credential.
  endpointRuleType = submodule {
    options = {
      method = lib.mkOption {
        type = str;
        description = "The HTTP method the rule allows the credential for (e.g. `POST`; `*` is any).";
      };
      path = lib.mkOption {
        type = str;
        description = "The path the rule allows the credential for; `*` matches one segment, `**` any number.";
      };
    };
  };

  # One network.custom_credentials entry: a phantom token injected from a keystore name
  # or an env://, file://, op://, bw://, keyring://, apple-password:// or cmd:// source.
  # `activate` is Nix-only: it couples the entry into network.credentials and never
  # reaches the JSON.
  customCredentialType = submodule {
    options = {
      activate = lib.mkOption {
        type = bool;
        default = true;
        description = "Add this credential's route key to `network.credentials` (Nix-only coupling; the key itself is stripped from the JSON).";
      };
      upstream = lib.mkOption {
        type = str;
        description = "The upstream the phantom token is injected for: `https://<host>[:<port>][/<path>]`, or `http://` on `127.0.0.1`, `localhost` or `[::1]`. No `user@`, `?`, `#`, backslash or whitespace, and no IP literal but the loopback ones.";
      };
      credentialKey = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Keystore name, or one of `env://`, `file://`, `op://`, `bw://`, `keyring://`, `apple-password://`, `cmd://`. The variable of an `env://` source, and `BW_SESSION` with a `bw://` one, is denied to the sandbox, whatever `denyVars` says. A `cmd://` name needs a `credential_capture` entry in the extended profile, which this module has no option for.";
      };
      envVar = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "The phantom token's environment variable name; required with an `op://`, `bw://`, `apple-password://`, `keyring://`, `file://` or `cmd://` `credentialKey`. With an `env://` source and no `envVar` the sandbox gets no variable at all; it may be the source's own name.";
      };
      injectMode = lib.mkOption {
        type = enum ["header" "url_path" "query_param" "basic_auth"];
        default = "header";
        description = "How nono injects the token; `header` is nono's own default and is not emitted.";
      };
      injectHeader = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "The header the token is injected into (only with `injectMode = \"header\"`).";
      };
      credentialFormat = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Template containing `{}` shaping the token.";
      };
      pathPattern = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Path pattern containing `{}` (required with `injectMode = \"url_path\"`).";
      };
      pathReplacement = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Replacement path (only with `injectMode = \"url_path\"`).";
      };
      queryParamName = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Query parameter name (required with `injectMode = \"query_param\"`).";
      };
      endpointRules = lib.mkOption {
        type = lib.types.listOf endpointRuleType;
        default = [];
        description = "The requests that get the credential; `[ ]` is every request. Rules do not limit the traffic: over HTTPS a request that matches none still reaches the upstream, without the credential. To refuse it, set `extraConfig.endpoint_policy` with `default.decision = \"deny\"` instead; the two are not set together.";
      };
      redeemPhantoms = lib.mkOption {
        type = strList;
        default = [];
        description = "Names of credentials, not tokens: a phantom token of one of them, sent by the caller in a request header, is replaced by the real one on this route. Never write a token here, it would land in the Nix store.";
      };
      extraConfig = lib.mkOption {
        type = attrsOf anything;
        default = {};
        description = "Pass-through for the niche nono keys (`auth`, `aws_auth`, `spiffe`, `endpoint_policy`, `rate_limit`, `phantom_format`, `proxy`, `tls_ca`, `tls_client_cert`, `tls_client_key`); a managed key, a key outside that list, `response_body`, or an `endpoint_policy` next to `endpointRules` fails an assertion. With `aws_auth`, nono signs with its own AWS keys, whose variables are denied to the sandbox; a client that insists on keys gets dummies through `setVars`. Give that AWS key no right to an action whose response holds credentials (STS, ECR, new access keys in IAM): the sandbox gets that response, and a path rule cannot tell the actions of such a service apart. nono sends the values of `auth.extra_params` as they are written, so put no secret there. `phantom_format` (nono 0.82.0 or newer) gives the phantom token a form such as `sk-ant-oat01-{}`, for a client that looks at the start of a token; it protects nothing.";
      };
    };
  };

  # One response field of a token endpoint.
  responseFieldType = submodule {
    options = {
      path = lib.mkOption {
        type = str;
        description = "The dotted path of the field inside the JSON token response. It cannot run through a JSON array: nono replaces no field there, listed or not, so the real token reaches the sandbox. For an `access_token`, `refresh_token` or `id_token` there nono 0.84.0 refuses the response, 0.80.0 only if the field is not listed.";
      };
      kind = lib.mkOption {
        type = enum ["opaque" "jwt"];
        default = "opaque";
        description = "Whether the field is an opaque string or a JWT.";
      };
      format = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Template containing `{}`; needs `kind = \"opaque\"`.";
      };
    };
  };

  # One token endpoint of an oauth_capture provider.
  tokenEndpointType = submodule {
    options = {
      host = lib.mkOption {
        type = str;
        description = "The token endpoint's origin: `https://<host>[:<port>]`, without a path; a name, no IP address. No `apiHosts` entry, no `upstream` and no active built-in service of nono may have the same one.";
      };
      path = lib.mkOption {
        type = str;
        description = "The token endpoint's exact path: it starts with `/` and has no wildcard, query or fragment. nono compares it as a string; with a path that no request has, the sandbox can get the real token. The same host and path occur once, over all providers.";
      };
      responseFields = lib.mkOption {
        type = lib.types.listOf responseFieldType;
        description = "Every field of the token response that carries a token; non-empty. nono hands the sandbox a phantom token for a listed field only: an unlisted one reaches the sandbox as the real token (nono refuses the response only for an unlisted `access_token`, `refresh_token` or `id_token`). The same holds for a form-urlencoded response, which nono 0.80.0 refuses altogether.";
      };
      requestBody = lib.mkOption {
        type = nullOr (enum ["auto" "json" "form"]);
        default = null;
        description = "The request body shape sent to the token endpoint.";
      };
      requestNonceFields = lib.mkOption {
        type = strList;
        default = [];
        description = "The fields of the token request (e.g. `refresh_token`) in which nono replaces a phantom token by the real one before it forwards the request; every other field is forwarded as it is.";
      };
    };
  };

  # One credential_providers entry: an OAuth phantom-token capture provider.
  credentialProviderType = submodule {
    options = {
      type = lib.mkOption {
        type = enum ["oauth_capture"];
        default = "oauth_capture";
        description = "The provider type; the only one nono 0.80.0 and 0.84.0 know.";
      };
      tokenEndpoints = lib.mkOption {
        type = lib.types.listOf tokenEndpointType;
        description = "The token endpoints the provider captures from; non-empty. List every endpoint that returns tokens to the client.";
      };
      apiHosts = lib.mkOption {
        type = strList;
        description = "The origins the captured token is injected for, each `https://<host>[:<port>]` without a path, a name and no IP address; non-empty. None is the origin of a token endpoint.";
      };
      injectHeader = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "The header the captured token is injected into.";
      };
      credentialFormat = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "Template containing `{}` shaping the token.";
      };
      extraConfig = lib.mkOption {
        type = attrsOf anything;
        default = {};
        description = "Pass-through for the niche nono keys (`credential_store`, `helpers`).";
      };
    };
  };

  # One WebSocket target of a credential route.
  upgradeRuleType = submodule {
    options = {
      origin = lib.mkOption {
        type = str;
        description = "The origin a WebSocket may be opened to; one of the provider's `apiHosts`.";
      };
      path = lib.mkOption {
        type = str;
        description = "The exact path (no wildcards) the WebSocket may be opened on, starting with `/`.";
      };
    };
  };

  # One credential_routes entry, keyed by the route name in Nix and emitted as an
  # array element sorted by that name.
  credentialRouteType = submodule {
    options = {
      provider = lib.mkOption {
        type = str;
        description = "The key of `credentialProviders` this route binds.";
      };
      envVar = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "No effect: nono 0.80.0 and 0.84.0 set no variable for a route's phantom token; the client gets that token from the token endpoint. The variable of the route's address is `baseUrlEnvVar`.";
      };
      baseUrlEnvVar = lib.mkOption {
        type = nullOr str;
        default = null;
        description = "The environment variable naming the proxy's base URL on the route. nono captures and swaps no phantom token there. It also answers 407 to a request without its own proxy login, and ordinary clients send that to this address only when some upstream or API host of the profile (in nono 0.84.0 also a token endpoint) is on loopback. So let OAuth clients use the real `https://` address. Do not take the `<NAME>_BASE_URL` of another entry: that is one variable for two addresses, and only one arrives.";
      };
      upgrades = lib.mkOption {
        type = lib.types.listOf upgradeRuleType;
        default = [];
        description = "The WebSocket allowlist: the only WebSockets the route lets through to the provider's `apiHosts`; `[ ]` lets none through.";
      };
      extraConfig = lib.mkOption {
        type = attrsOf anything;
        default = {};
        description = "Pass-through for the niche nono key `endpoint_policy`.";
      };
    };
  };

  # The option names the four layers carry; profiles.nix reads the raw layers by these
  # names and hands them to the resolver. Derived, because the resolver reads a missing
  # field as "inherit": a name left out of a hand-kept list would be accepted and ignored.
  envCredNames = lib.attrNames mkOverrideEnvCredOptions;

  # The `profileDefaults` layer: concrete types, the resolved defaults. The
  # denyVars default is the display default every profile strips unless a higher
  # layer replaces it.
  mkDefaultEnvCredOptions = {
    allowVars = lib.mkOption {
      type = strList;
      default = [];
      description = "An exclusive allowlist of environment variables (`*` is a wildcard): when non-empty, only matching variables pass, so list `HOME` and `PATH` too, and `denyVars` still wins. `[ ]` is no allowlist (every variable not denied passes). A higher layer's list replaces this one.";
    };
    # Stripped so the harnesses copy through the TERMINAL (OSC 52) instead of
    # wl-copy/xclip. The display sockets are unusable in here anyway -- the
    # Wayland one sits under the real XDG_RUNTIME_DIR, which the isolation
    # hides, and /tmp/.X11-unix is not in the private /tmp (display GPU twins
    # excepted) -- but while the variables are set pi picks wl-copy, fails, and
    # never falls back: its copyToClipboard emits OSC 52 only when it sees no
    # display at all.
    #
    # OSC 52 is what makes this user-only. The sequence goes to the harness's own
    # stdout; the agent's tool subprocesses have no controlling tty (/dev/tty ->
    # ENXIO), so they cannot emit one; with the terminal limited to OSC 52 copy
    # (Alacritty: OnlyCopy), nothing can read the clipboard back that way.
    # Paste stays the terminal's own Ctrl+Shift+V.
    #
    # Not the boundary itself: Landlock below ABI 9 does not mediate connect() on
    # pathname UNIX sockets, so nono alone leaves them reachable by absolute path.
    # The namespace isolation (ai-sandbox-run, `session` layer) is what hides
    # them; under an `<alias>_nono` twin or AI_SANDBOX_RELAX=session they are
    # reachable again. This only makes the harness choose the channel that works.
    denyVars = lib.mkOption {
      type = strList;
      default = ["WAYLAND_DISPLAY" "DISPLAY"];
      description = "Environment variables stripped from every profile whose higher layers set no `denyVars`: a list set there replaces this one, so repeat what must stay denied. The default makes the harness copy through the terminal (OSC 52). `denyVars` beats `allowVars`. The variables that hold the secrets of `customCredentials` are always added.";
    };
    caseInsensitiveVars = lib.mkOption {
      type = bool;
      default = false;
      description = "Match the allow and deny lists case-insensitively.";
    };
    setVars = lib.mkOption {
      type = attrsOf str;
      default = {};
      description = "Environment variables set inside every sandbox (nono expands $XDG_* and $HOME); a higher layer can replace or delete a key.";
    };
    credentials = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "`network.credentials`: `null` inherits the extended profile's, `[ ]` clears it, a non-empty list activates those routes (plus every auto-activating `customCredentials` entry).";
    };
    allowDomain = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "`network.allow_domain`: the hosts the sandbox may reach (names, `*.example.com` or `*`). nono reads each entry as a host name, so a URL here matches no host and is no path rule. nono adds the extended profile's entries and the upstreams of active credentials. With no entry at all egress is unrestricted: `[ ]` blocks nothing. For no egress set `denyDomain = [ \"*\" ]`.";
    };
    denyDomain = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "`network.deny_domain`: the hosts the sandbox may not reach, whatever `allowDomain` says; `[ \"*\" ]` blocks all egress.";
    };
    customCredentials = lib.mkOption {
      type = attrsOf customCredentialType;
      default = {};
      description = "`network.custom_credentials`: phantom-token credentials, by a name of `[A-Za-z0-9_-]+`; an entry with `activate` (the default) is added to `network.credentials`.";
    };
    credentialProviders = lib.mkOption {
      type = attrsOf credentialProviderType;
      default = {};
      description = "Top-level `credential_providers`: the OAuth phantom-token capture providers. Each needs a `credentialRoutes` entry: without one nono 0.80.0 does not capture its tokens, and with 0.84.0 every API call fails.";
    };
    credentialRoutes = lib.mkOption {
      type = attrsOf credentialRouteType;
      default = {};
      description = "Top-level `credential_routes`: the routes binding a provider to a sandbox route, keyed by route name. No name of a credential, custom or built-in, may be a route's too: nono 0.80.0 would send its secret to the provider's host, and 0.84.0 refuses to start.";
    };
  };

  # The four layers above `profileDefaults` (`packDefaults.<pack>`, the harness and
  # service profile, the variant): every list and boolean is a nullable override (a
  # higher layer replaces a lower list whole, `[]` included), and every attrset is a
  # tombstone map (a `null` entry deletes the inherited key).
  mkOverrideEnvCredOptions = {
    allowVars = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "Replace the inherited `allowVars` list whole (`[ ]` included); `null` inherits. A non-empty list is exclusive: only matching variables pass.";
    };
    denyVars = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "Replace the inherited `denyVars` list whole (`[ ]` included), so repeat what must stay denied; `null` inherits. On a variant with `x11`, an inherited list loses `DISPLAY`. The variables that hold the secrets of `customCredentials` are always added.";
    };
    caseInsensitiveVars = lib.mkOption {
      type = nullOr bool;
      default = null;
      description = "Replace the inherited case-insensitive matching; `null` inherits.";
    };
    setVars = lib.mkOption {
      type = attrsOf (nullOr str);
      default = {};
      description = "Environment variables set inside the sandbox (nono expands $XDG_* and $HOME); a `null` value deletes an inherited key.";
    };
    credentials = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "Replace the inherited `network.credentials`: `null` inherits, `[ ]` clears, a non-empty list activates those routes plus every auto-activating `customCredentials` entry.";
    };
    allowDomain = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "Replace the inherited `network.allow_domain`; `null` inherits. `[ ]` drops the inherited list and so opens egress, unless the extended profile lists hosts.";
    };
    denyDomain = lib.mkOption {
      type = nullOr strList;
      default = null;
      description = "Replace the inherited `network.deny_domain`, so repeat what must stay denied; `null` inherits.";
    };
    customCredentials = lib.mkOption {
      type = attrsOf (nullOr customCredentialType);
      default = {};
      description = "`network.custom_credentials`: a `null` entry deletes an inherited credential, any other replaces it whole; an entry with `activate` (the default) is added to `network.credentials`.";
    };
    credentialProviders = lib.mkOption {
      type = attrsOf (nullOr credentialProviderType);
      default = {};
      description = "Top-level `credential_providers`: a `null` entry deletes an inherited provider, any other replaces it whole. Each provider needs a `credentialRoutes` entry: without one nono 0.80.0 does not capture its tokens, and with 0.84.0 every API call fails.";
    };
    credentialRoutes = lib.mkOption {
      type = attrsOf (nullOr credentialRouteType);
      default = {};
      description = "Top-level `credential_routes`: a `null` entry deletes an inherited route, any other replaces it whole; delete its provider too, unless another route binds it.";
    };
  };
in {
  inherit
    customCredentialType
    credentialProviderType
    credentialRouteType
    envCredNames
    mkDefaultEnvCredOptions
    mkOverrideEnvCredOptions
    ;
}
