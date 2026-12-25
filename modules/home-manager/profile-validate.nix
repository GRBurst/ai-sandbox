# The fail-closed validator of the resolved env and credential state: rules V1 and
# V3-V16, explained in the README (V2 comes from resolveCredentials in
# profile-merge.nix). Pure, like profile-merge.nix: no home-manager evaluation
# happens here; the check checks/module/profile-laws.nix drives it with synthetic
# resolved states.
{lib}: let
  # V16: the built-in credential services of nono and their origins.
  nonoServices = import ./nono-services.nix;

  # A full-string match, the way nono matches its own grammar.
  matches = re: s: builtins.match re s != null;

  # V11, V12 and V14: the name grammar nono enforces on providers and routes. On
  # credentials it enforces none, but strips the slashes around a name, so that `/api`
  # and `api` are one.
  nameOk = s: matches "[A-Za-z0-9_-]+" s;

  # V3 and V11: the parts of a URL. This says what a host looks like instead of
  # listing what is forbidden, because a URL parser reads much more as a host:
  # userinfo (a secret in the Nix store), a backslash as a slash, and an IPv4 address
  # as one number, in hex or with a trailing dot, which would all pass V4 unseen. The
  # last label of a DNS name starts with a letter, so no such number is one. A plain
  # IP literal is a host for V3; V4 names it. V11 takes names only: V16 and the repeat
  # rule compare strings, and nono reads several spellings of an address as one.
  url = rec {
    name = "([A-Za-z0-9_-]+\\.)*[A-Za-z][A-Za-z0-9_-]*";
    host = "(([0-9]+\\.){3}[0-9]+|\\[[0-9a-fA-F:]+]|${name})";
    loopback = "(127\\.0\\.0\\.1|localhost|\\[::1])";
    port = "(:[0-9]+)?";
    path = "(/[^?#\\\\[:space:]]*)?";
  };

  # V11: an https origin: a host name and an optional port, no path.
  httpsOriginOk = matches "https://${url.name}${url.port}";

  # V11: a path as a request carries it, without the query. nono compares the two as
  # strings, so a wildcard is no wildcard and captures nothing.
  requestPathOk = matches "/[A-Za-z0-9._~!$&'()+,;=:@%/-]*";

  # V11 and V16: the origin of a URL as nono compares it: the scheme and host in lower
  # case, and the port with the default of https.
  originOf = s: let
    parts = builtins.match "([a-z]+://[^/]*)(/.*)?" s;
    origin =
      if parts == null
      then s
      else builtins.head parts;
    m = builtins.match "(.*):0*([0-9]+)" origin;
  in
    if m == null
    then [(lib.toLower origin) "443"]
    else [(lib.toLower (lib.elemAt m 0)) (lib.elemAt m 1)];

  # V16: the host for which `--allow-domain <value>` makes an address of its own, or null.
  # It does so for a URL with a path. nono keeps only the host and the path of the URL and
  # takes the host over https on port 443, but localhost over http. A host the shell
  # expands is not known here.
  allowDomainHost = value: let
    m = builtins.match "[A-Za-z][A-Za-z0-9+.-]*:/*([^/?#@]*@)?(${url.name})\\.?(:[0-9]*)?/[^?#].*" value;
    host = lib.toLower (lib.elemAt m 1);
  in
    if m == null || host == "localhost"
    then null
    else host;

  # V11: what nono looks a token endpoint up by.
  endpointKey = ep: originOf (ep.host or "") ++ [(ep.path or "")];

  # V3: an https upstream, or http on a loopback literal only.
  upstreamOk = s:
    matches "https://${url.host}${url.port}${url.path}" s
    || matches "http://${url.loopback}${url.port}${url.path}" s;

  # What V3 and V11 say. They never repeat the value: it may hold a secret as userinfo.
  noParts = "user@, ?, #, backslash and whitespace are rejected";
  notUpstream = "is not https://<host>[:<port>][/<path>], or http on 127.0.0.1, localhost or [::1]; <host> is an ASCII name or a plain IP address; ${noParts}";
  notOrigin = "is not https://<host>[:<port>]; <host> is an ASCII name, localhost included, and no IP address: one address has several spellings, which V16 cannot compare; ${noParts}";

  # V4: the host literal of an https IP upstream; null when the host is no literal.
  ipHost = s: let
    m = builtins.match "https://(([0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+)|\\[([0-9a-fA-F:]+)])(:[0-9]+)?(/.*)?" s;
  in
    if m == null
    then null
    else builtins.head m;

  # V7: the credentialKey schemes that need an envVar.
  envVarSchemes = ["op://" "bw://" "apple-password://" "keyring://" "file://" "cmd://"];

  # V10: the managed keys and the allowlist of each object's extraConfig.
  extraConfigKeys = {
    customCredential = {
      managed = [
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
        "activate"
      ];
      allowed = [
        "auth"
        "aws_auth"
        "spiffe"
        "endpoint_policy"
        "rate_limit"
        "phantom_format"
        "proxy"
        "tls_ca"
        "tls_client_cert"
        "tls_client_key"
      ];
    };
    credentialProvider = {
      managed = ["type" "token_endpoints" "api_hosts" "inject_header" "credential_format"];
      allowed = ["credential_store" "helpers"];
    };
    credentialRoute = {
      managed = ["name" "provider" "env_var" "base_url_env_var" "upgrades"];
      allowed = ["endpoint_policy"];
    };
  };

  # Every path whose last key is response_body, at any depth (V10), in the value that
  # builtins.toJSON emits: a set with __toString is written as a string, one with
  # outPath as that attribute alone. A derivation is therefore a leaf; walking its
  # attributes would never end, because it refers to itself.
  responseBodyPaths = v: let
    under = key: map (sub: [key] ++ sub);
  in
    if v ? __toString
    then []
    else if v ? outPath
    then under "outPath" (responseBodyPaths v.outPath)
    else if builtins.isAttrs v
    then
      lib.concatLists (map (name:
          if name == "response_body"
          then [[name]]
          else under name (responseBodyPaths v.${name}))
        (lib.attrNames v))
    else if builtins.isList v
    then lib.concatLists (lib.imap0 (i: x: under i (responseBodyPaths x)) v)
    else [];

  # An option path as the user writes it: names joined by dots, list indices as [i].
  showPath = lib.foldl' (acc: c:
    if builtins.isInt c
    then "${acc}[${toString c}]"
    else if acc == ""
    then c
    else "${acc}.${c}") "";

  # The values of `flag` (`--credential`, `--allow-domain`) in the `nonoArgs` of an alias.
  # The alias joins its arguments with spaces for a shell (aliases.nix), so the words are
  # the shell's: quotes and backslashes go, and only an unquoted space separates. nono takes
  # `<flag> <value>` and `<flag>=<value>`, any number of times, and no list. What the shell
  # expands stays as it is written: no name or host has a `$` or a backtick, so it meets no rule.
  flagValues = flag: args: let
    # No value refers to a store path: it is only compared, also as an attribute name.
    line = builtins.unsafeDiscardStringContext (lib.concatStringsSep " " args);
    pieces = builtins.split "\"([^\"]*)\"|[[:space:]]+" (lib.replaceStrings ["\\\\" "\\\n" "\\\"" "\\" "'"] ["" "" "" "" ""] line);
    # A string continues the last word, so does a quoted one; a space begins a new word.
    words =
      lib.foldl' (acc: piece:
        if piece == [null]
        then acc ++ [""]
        else lib.init acc ++ [(lib.last acc + lib.concatStrings (lib.toList piece))]) [""]
      pieces;
    valueOf = word: next:
      if word == flag
      then lib.optional (next != null) next
      else lib.optional (lib.hasPrefix "${flag}=" word) (lib.removePrefix "${flag}=" word);
  in
    lib.concatLists (lib.zipListsWith valueOf words (lib.tail words ++ [null]));
in {
  inherit flagValues;

  validateEnvCreds = {
    profileName,
    setVars,
    credentials,
    customCredentials,
    credentialProviders,
    credentialRoutes,
    # The `nono run` flags of every alias that runs the profile.
    nonoArgs ? [],
  }: let
    prefix = "ai-sandbox (${profileName}): ";

    # One error: the rule number, the option path as a list of components (names as
    # strings, list indices as integers) and what is wrong with it. The message names
    # the path by showPath. The list is the sort key; the shown path cannot be,
    # because "-" sorts below "." and would put the name `a-b` before `a`.
    err = rule: path: detail: {
      inherit rule path detail;
    };

    # V10 of one object: the TLS pair (custom credentials only), the managed keys
    # and the allowlist of its top-level extraConfig, and response_body at any
    # depth. One error per violating key: a top-level response_body is reported by
    # the depth scan only, and a null value still violates the managed list and
    # the allowlist (its key is what is checked).
    extraConfigErrs = kind: at: ec: tlsPair: let
      keys = extraConfigKeys.${kind};
      pair = lib.optionals (tlsPair && ((ec.tls_client_cert or null) != null) != ((ec.tls_client_key or null) != null)) [
        (err 10 (at ++ ["extraConfig"]) "sets exactly one of tls_client_cert and tls_client_key")
      ];
      top = lib.concatLists (map (name:
          if name == "response_body"
          then [] # the depth scan reports it
          else if builtins.elem name keys.managed
          then [
            (err 10 (at ++ ["extraConfig" name]) "is a managed key of the object")
          ]
          else if builtins.elem name keys.allowed
          then []
          else [
            (err 10 (at ++ ["extraConfig" name]) "is outside the allowlist")
          ])
        (lib.attrNames ec));
      depth =
        map (path: err 10 (at ++ ["extraConfig"] ++ path) "is no profile key of nono")
        (responseBodyPaths ec);
    in
      pair ++ top ++ depth;

    # V1: reserved setVars keys, case-sensitively.
    setVarErrs = lib.concatLists (map (name:
        lib.optionals (name == "PATH" || lib.hasPrefix "NONO_" name) [
          (err 1 ["setVars" name] "is reserved by nono")
        ])
      (lib.attrNames setVars));

    # V3-V10, V14 and V15 of one custom credential.
    credErrs = k: let
      c = customCredentials.${k};
      ec = c.extraConfig or {};
      key = c.credentialKey or null;
      rp = c.redeemPhantoms or [];
      mode = c.injectMode or "header";
      at = ["customCredentials" k];
      sources = lib.length (lib.filter (x: x != null) [
        key
        (ec.auth or null)
        (ec.aws_auth or null)
        (ec.spiffe or null)
      ]);
    in
      # V3: the upstream grammar.
      lib.optionals (!(upstreamOk (c.upstream or ""))) [
        (err 3 (at ++ ["upstream"]) notUpstream)
      ]
      # V4: an https upstream on a non-loopback IP literal.
      ++ lib.optionals (let h = ipHost (c.upstream or ""); in h != null && h != "127.0.0.1" && h != "[::1]") [
        (err 4 (at ++ ["upstream"]) "is an https upstream on the non-loopback IP literal ${ipHost (c.upstream or "")}")
      ]
      # V5: the auth sources; a null extraConfig entry is unset, {} is set.
      ++ lib.optionals (sources > 1) [
        (err 5 at "sets ${toString sources} auth sources; at most one of credentialKey, extraConfig.auth, extraConfig.aws_auth and extraConfig.spiffe is allowed")
      ]
      ++ lib.optionals (sources == 0 && rp == []) [
        (err 5 at "has no auth source: set credentialKey or redeemPhantoms")
      ]
      ++ lib.optionals (key == "") [
        (err 5 (at ++ ["credentialKey"]) "is empty")
      ]
      # V6: redeemPhantoms cannot ride aws_auth or spiffe.
      ++ lib.optionals (rp != [] && ((ec.aws_auth or null) != null || (ec.spiffe or null) != null)) [
        (err 6 (at ++ ["redeemPhantoms"]) "cannot be combined with extraConfig.aws_auth or extraConfig.spiffe")
      ]
      # V7: the schemes that need an envVar.
      ++ lib.optionals (key != null && lib.any (s: lib.hasPrefix s key) envVarSchemes && ((c.envVar or null) == null || c.envVar == "")) [
        (err 7 (at ++ ["credentialKey"]) "with an op, bw, apple-password, keyring, file or cmd scheme needs envVar")
      ]
      # V8: the credential format.
      ++ lib.optionals ((c.credentialFormat or null) != null && !lib.hasInfix "{}" c.credentialFormat) [
        (err 8 (at ++ ["credentialFormat"]) "must contain {}")
      ]
      # V9: the inject-mode cross-fields.
      ++ lib.optionals (mode == "url_path" && ((c.pathPattern or null) == null || !lib.hasInfix "{}" c.pathPattern)) [
        (err 9 (at ++ ["pathPattern"]) "is required for injectMode url_path and must contain {}")
      ]
      ++ lib.optionals (mode == "query_param" && ((c.queryParamName or null) == null || c.queryParamName == "")) [
        (err 9 (at ++ ["queryParamName"]) "is required for injectMode query_param")
      ]
      ++ lib.optionals ((c.injectHeader or null) != null && mode != "header") [
        (err 9 (at ++ ["injectHeader"]) "is only valid with injectMode header")
      ]
      ++ lib.optionals ((c.pathReplacement or null) != null && mode != "url_path") [
        (err 9 (at ++ ["pathReplacement"]) "is only valid with injectMode url_path")
      ]
      # V10.
      ++ extraConfigErrs "customCredential" at ec true
      # V14: the name.
      ++ lib.optionals (!(nameOk k)) [
        (err 14 at "is not a valid credential name ([A-Za-z0-9_-]+)")
      ]
      # V15: nono reads endpoint_rules only when there is no endpoint_policy.
      ++ lib.optionals ((c.endpointRules or []) != [] && (ec.endpoint_policy or null) != null) [
        (err 15 (at ++ ["endpointRules"]) "is ignored by nono next to extraConfig.endpoint_policy: write the rules into its allow list")
      ]
      # V14: the address, and V16.
      ++ baseUrlErrs at k
      ++ tokenOriginErrs (at ++ ["upstream"]) (c.upstream or "");

    # V13: the providers that a route uses.
    routedProviders = map (rt: rt.provider or "") (lib.attrValues credentialRoutes);

    # V11: the token endpoints of every provider, by which nono captures a response.
    endpointKeys =
      lib.concatMap (prov: map endpointKey (prov.tokenEndpoints or []))
      (lib.attrValues credentialProviders);

    # V16: is this URL on the origin of a token endpoint? nono gives every API host and
    # every upstream an address of its own, on which it captures no token.
    tokenOrigins = map (lib.take 2) endpointKeys;
    onTokenOrigin = s: lib.elem (originOf s) tokenOrigins;
    httpsOnly = "nono 0.80.0 and 0.84.0 capture tokens only on the HTTPS way, not through an address of its own such as <NAME>_BASE_URL, so the sandbox could get the real token";
    captureGap = "${httpsOnly}; an API and a token endpoint on one origin are not supported for now";
    tokenOriginErrs = path: s:
      lib.optionals (onTokenOrigin s) [
        (err 16 path "is the origin of a token endpoint too: ${captureGap}")
      ];

    # V14 and V16: the credentials that only a flag activates; nono adds them to the active ones.
    active = lib.optionals (credentials != null) credentials;
    flagCredentials = lib.subtractLists active (lib.unique (flagValues "--credential" nonoArgs));

    # V16: the active built-in services. A custom credential of the same name takes the place
    # of one in nono, and is judged by its own upstream. Any other name belongs to the
    # extended profile, whose upstreams are not known here.
    onTokenService = lib.filter (name: !(customCredentials ? ${name}) && nonoServices ? ${name} && onTokenOrigin nonoServices.${name});
    serviceErrs =
      map (name:
        err 16 ["credentials"] "activates nono's built-in service `${name}`, whose origin is the one of a token endpoint too: ${captureGap}")
      (onTokenService active)
      ++ map (name:
        err 16 ["nonoArgs"] "activates, with `--credential ${name}`, nono's built-in service of that name, whose origin is the one of a token endpoint too: ${captureGap}, so drop the flag")
      (onTokenService flagCredentials);

    # V16: the addresses nono makes for `--allow-domain`. Its path rule limits what an
    # ordinary client reaches there, which is no boundary (README), so the path is not judged.
    allowDomainErrs =
      map (host:
        err 16 ["nonoArgs"] "has `--allow-domain` with a path on `${host}`, the origin of a token endpoint too: ${httpsOnly}; allow the host without a path, by `allowDomain` or by the flag, which gives up the path limit")
      (lib.filter (host: host != null && onTokenOrigin "https://${host}")
        (lib.unique (map allowDomainHost (flagValues "--allow-domain" nonoArgs))));

    # V14: the names nono gives one route, one per apiHosts entry of its provider.
    nonoRoutesOf = rt: r: let
      hosts = credentialProviders.${rt.provider or ""}.apiHosts or [];
    in
      if lib.length hosts <= 1
      then map (_: r) hosts
      else lib.imap0 (i: _: "${r}_${toString i}") hosts;
    nonoRoutes = lib.concatLists (lib.mapAttrsToList (r: rt: nonoRoutesOf rt r) credentialRoutes);

    # V14: the other names in the same maps: the active credentials, among them nono's
    # built-in services, and the inactive ones, which a flag or another profile can activate.
    optionNames = lib.attrNames customCredentials ++ active;
    credentialNames = optionNames ++ flagCredentials;
    byFlag = name: lib.elem name flagCredentials && !(lib.elem name optionNames);

    # V14: nono names the address of an entry <NAME>_BASE_URL, in upper case, so names that
    # differ only in case have one variable for two addresses.
    baseUrlErrs = at: name: let
      others = lib.unique (lib.filter (other: other != name && lib.toUpper other == lib.toUpper name) (nonoRoutes ++ credentialNames));
      show = other: "`${other}`${lib.optionalString (byFlag other) " (of `--credential ${other}` in nonoArgs)"}";
    in
      lib.optionals (others != []) [
        (err 14 at "shares the variable `${lib.toUpper name}_BASE_URL` with ${lib.concatMapStringsSep ", " show others}: nono gives the sandbox only one of the addresses")
      ];

    # V8, V10, V11 and V13 of one provider.
    provErrs = p: let
      prov = credentialProviders.${p};
      at = ["credentialProviders" p];
      eps = prov.tokenEndpoints or [];
      hosts = prov.apiHosts or [];
    in
      # V11: the name and the two non-empty lists.
      lib.optionals (!(nameOk p)) [
        (err 11 at "is not a valid provider name ([A-Za-z0-9_-]+)")
      ]
      ++ lib.optionals (eps == []) [
        (err 11 (at ++ ["tokenEndpoints"]) "is empty")
      ]
      ++ lib.optionals (hosts == []) [
        (err 11 (at ++ ["apiHosts"]) "is empty")
      ]
      # V11: every apiHosts entry is an https origin.
      ++ lib.concatLists (lib.imap0 (i: h:
          lib.optionals (!(httpsOriginOk h)) [
            (err 11 (at ++ ["apiHosts" i]) notOrigin)
          ]
          ++ tokenOriginErrs (at ++ ["apiHosts" i]) h)
        hosts)
      # V11: every token endpoint.
      ++ lib.concatLists (lib.imap0 (
          i: ep: let
            fields = ep.responseFields or [];
          in
            lib.optionals (!(httpsOriginOk (ep.host or ""))) [
              (err 11 (at ++ ["tokenEndpoints" i "host"]) notOrigin)
            ]
            ++ lib.optionals (!(requestPathOk (ep.path or ""))) [
              (err 11 (at ++ ["tokenEndpoints" i "path"]) "is not the exact path of a request: it starts with / and has no wildcard, query or fragment, or nono would not capture the token")
            ]
            ++ lib.optionals (lib.count (key: key == endpointKey ep) endpointKeys > 1) [
              (err 11 (at ++ ["tokenEndpoints" i]) "repeats the host and path of another token endpoint: nono uses only one of them, and a token field listed for the other alone can reach the sandbox as the real one")
            ]
            ++ lib.optionals (fields == []) [
              (err 11 (at ++ ["tokenEndpoints" i "responseFields"]) "is empty")
            ]
            ++ lib.concatLists (lib.imap0 (j: f:
                lib.optionals ((f.path or "") == "") [
                  (err 11 (at ++ ["tokenEndpoints" i "responseFields" j "path"]) "is empty")
                ]
                ++ lib.optionals ((f.format or null) != null && ((f.kind or "opaque") != "opaque" || !lib.hasInfix "{}" f.format)) [
                  (err 11 (at ++ ["tokenEndpoints" i "responseFields" j "format"]) "needs kind opaque and must contain {}")
                ])
              fields)
        )
        eps)
      # V8: the provider credential format.
      ++ lib.optionals ((prov.credentialFormat or null) != null && !lib.hasInfix "{}" prov.credentialFormat) [
        (err 8 (at ++ ["credentialFormat"]) "must contain {}")
      ]
      # V10.
      ++ extraConfigErrs "credentialProvider" at (prov.extraConfig or {}) false
      # V13: nono 0.80.0 starts its proxy for a route, not for a provider, and without the
      # proxy nothing captures the token response. nono 0.84.0 captures it, but has no route
      # that puts the token into an API call.
      ++ lib.optionals (!(lib.elem p routedProviders)) [
        (err 13 at "has no credentialRoutes entry: nono 0.80.0 would not capture its tokens, and the sandbox would get the real ones; 0.84.0 captures them, but every API call fails")
      ];

    # V12 and V14: the route grammar and its names in nono. An unknown provider suppresses
    # V14 and the upgrades origin checks (there are no api_hosts) but never throws.
    routeErrs = r: let
      rt = credentialRoutes.${r};
      at = ["credentialRoutes" r];
      providerName = rt.provider or "";
      known = builtins.hasAttr providerName credentialProviders;
      apiHosts =
        if known
        then credentialProviders.${providerName}.apiHosts or []
        else [];
      ups = rt.upgrades or [];
    in
      lib.optionals (!(nameOk r)) [
        (err 12 at "is not a valid route name ([A-Za-z0-9_-]+)")
      ]
      ++ lib.optionals (!known) [
        (err 12 (at ++ ["provider"]) "${providerName} is not a key of credentialProviders")
      ]
      ++ lib.concatLists (lib.imap0 (i: u:
          lib.optionals (known && !(lib.elem (u.origin or "") apiHosts)) [
            (err 12 (at ++ ["upgrades" i "origin"]) "${u.origin or ""} is not one of the provider's api_hosts")
          ]
          ++ lib.optionals (!(lib.hasPrefix "/" (u.path or ""))) [
            (err 12 (at ++ ["upgrades" i "path"]) "does not start with /")
          ])
        ups)
      # V10.
      ++ extraConfigErrs "credentialRoute" at (rt.extraConfig or {}) false
      # V14: nono 0.80.0 keeps its routes and its secrets in maps with one entry per name; a
      # later route takes the place of an earlier one, and inherits its secret. nono 0.84.0
      # refuses to start.
      ++ lib.concatMap (name:
        lib.optionals (lib.elem name optionNames) [
          (err 14 at "has the nono route name `${name}`, which is a credential's too: nono 0.80.0 would send the secret of that credential to the provider's host, and 0.84.0 refuses to start")
        ]
        ++ lib.optionals (byFlag name) [
          (err 14 at "has the nono route name `${name}`, which `--credential ${name}` in nonoArgs activates as a credential too: nono 0.80.0 would send the secret of that credential to the provider's host, and 0.84.0 refuses to start; rename the route or drop the flag")
        ]
        ++ lib.optionals (lib.count (other: other == name) nonoRoutes > 1) [
          (err 14 at "has the nono route name `${name}`, which is another route's too: nono 0.80.0 would send the token of one provider to the host of the other, and 0.84.0 refuses to start")
        ]
        ++ baseUrlErrs at name)
      (nonoRoutesOf rt r);

    all =
      setVarErrs
      ++ serviceErrs
      ++ allowDomainErrs
      ++ lib.concatLists (map credErrs (lib.attrNames customCredentials))
      ++ lib.concatLists (map provErrs (lib.attrNames credentialProviders))
      ++ lib.concatLists (map routeErrs (lib.attrNames credentialRoutes));

    # Ordered by rule number, then by option path: a name by its bytes, a list index
    # by its value. Nix compares two lists component by component.
    ordered =
      lib.sort (a: b:
        if a.rule != b.rule
        then a.rule < b.rule
        else a.path < b.path)
      all;
  in
    map (e: "${prefix}V${toString e.rule}: ${showPath e.path} ${e.detail}") ordered;
}
