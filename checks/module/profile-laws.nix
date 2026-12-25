# The laws of the pure env/credential core, over synthetic layers and states (no
# home-manager evaluation). Merge: the resolvers of
# modules/home-manager/profile-merge.nix (lists replaced and never unioned,
# tombstone attrsets, the x11 DISPLAY rule, the denied `env://` sources, the `activate`
# coupling, which is also rule V2). Validation: the fail-closed rules V1 and V3-V16 of
# modules/home-manager/profile-validate.nix. Wired by ./default.nix as profile-laws.
{
  lib,
  helpers,
}: let
  inherit (helpers) mkAssertionCheck;
  merge = import (helpers.module + "/profile-merge.nix") {inherit lib;};
  inherit
    (merge)
    resolveOverride
    resolveListOverride
    mergeTombstoneAttrs
    resolveCredentials
    resolveLayerEnvCreds
    ;
  validate = import (helpers.module + "/profile-validate.nix") {inherit lib;};
  inherit (validate) flagValues validateEnvCreds;

  row = message: condition: {
    inherit condition;
    message = "profile-laws ${message}";
  };

  # Grids for the list and attrset primitives. `prefixes` are stacks of any shape,
  # `nonNulls` the values a last layer may carry, `attrGrid` carries tombstones.
  prefixes = [[] [null] [1 null] ["A"] [null null] [true false]];
  nonNulls = [0 1 "A" "" [] ["A"] true false {} {a = 1;}];
  attrGrid = [
    {}
    {a = 1;}
    {b = null;}
    {
      a = 2;
      b = 3;
    }
    {a = null;}
  ];
  attrTriples = lib.concatMap (a: lib.concatMap (b: map (c: [a b c]) attrGrid) attrGrid) attrGrid;

  # The four layers, lowest first, and the resolved state when no layer sets a field.
  layerNames = ["defaults" "pack" "spec" "variant"];
  nothing = {
    allowVars = [];
    denyVars = [];
    caseInsensitiveVars = false;
    credentials = null;
    allowDomain = null;
    denyDomain = null;
    setVars = {};
    customCredentials = {};
    credentialProviders = {};
    credentialRoutes = {};
    errors = [];
  };
  # `stacksOf valuesOf`: every stack in which each layer takes one of `valuesOf layer`.
  # `resolveField` resolves a stack that sets this one field and nothing else.
  stacksOf = valuesOf: lib.cartesianProduct (lib.genAttrs layerNames valuesOf);
  resolveField = field: stack: resolveLayerEnvCreds (lib.mapAttrs (_: v: {${field} = v;}) stack);
  bottomUp = stack: map (layer: stack.${layer}) layerNames;

  # The replaced fields and the values a layer may give them: null inherits, any
  # other value is distinct from what the neighbouring layers give.
  listFields = ["allowVars" "denyVars" "allowDomain" "denyDomain" "credentials"];
  replacedFields =
    lib.genAttrs listFields (_: layer: [null [] [layer]])
    // {caseInsensitiveVars = _: [null true false];};
  lastSet = fallback: values: lib.last ([fallback] ++ lib.filter (v: v != null) values);

  # The tombstone fields: a layer leaves the map empty, deletes `k`, or defines `k`
  # and a key of its own. The entries differ in their keys, so a field-by-field merge
  # would show.
  tombstoneFields = ["setVars" "customCredentials" "credentialProviders" "credentialRoutes"];
  entriesOf = layer: {
    k = {${layer} = true;};
    ${layer} = {};
  };
  tombstoneValues = layer: [{} {k = null;} (entriesOf layer)];
  lastDefined = maps:
    lib.filterAttrs (_: v: v != null)
    (lib.genAttrs (lib.unique (lib.concatMap lib.attrNames maps)) (key: lib.last (lib.catAttrs key maps)));

  # The host grammar V3 and V11 share, as authorities without a scheme. An IP address
  # is written plainly or not at all in V3, so that V4 can name it; V11 takes none.
  ports = ["" ":8443"];
  hostNames = ["api.example" "a-b_c.api.example" "xn--bcher-kva.example" "1.example" "localhost"];
  loopbackHosts = ["127.0.0.1" "[::1]"];
  addressHosts = ["203.0.113.5" "[2001:db8::1]"];
  badAuthorities = [
    ""
    # Userinfo, a query, a fragment, a backslash (a slash to a URL parser), whitespace.
    "u@api.example"
    "u:p@203.0.113.5"
    "@api.example"
    "api.example?x"
    "203.0.113.5?x"
    "203.0.113.5#x"
    "203.0.113.5\\"
    " api.example"
    "api.example "
    "203.0.113.5 "
    "203.0.\t113.5"
    "api.example\n"
    # A malformed port or name.
    "203.0.113.5:"
    "api.example:x"
    "api.example:1:2"
    "api.example."
    "api..example"
    "bücher.example"
    "[::1"
    # Other spellings of an IPv4 address.
    "203.0.113.5."
    "3405803781"
    "0x1010101"
    "0x1.0x1.0x1.0x1"
    "1.1"
    "%31.1.1.1"
    "１.１.１.１"
    "1。1。1。1"
    "[::ffff:203.0.113.5]"
  ];
  # Every concatenation of one entry of each list.
  spell = lib.foldl' (acc: xs: lib.concatMap (a: map (x: a + x) xs) acc) [""];

  # The resolved state the validator rows start from: it violates no rule. `cred`,
  # `prov` and `route` change one object of it. The other half of a provider and route pair
  # stays plain and valid, so a change cannot cascade into V12 or V13.
  baseCred = {
    upstream = "https://api.example";
    credentialKey = "env://TOKEN";
  };
  baseRule = {
    method = "GET";
    path = "/v1/models";
  };
  baseField = {path = "access_token";};
  baseEndpoint = {
    host = "https://auth.example";
    path = "/token";
    responseFields = [baseField];
  };
  baseProvider = {
    type = "oauth_capture";
    tokenEndpoints = [baseEndpoint];
    apiHosts = ["https://api.example"];
  };
  # A second provider needs token endpoints of its own (V11).
  otherProvider = baseProvider // {tokenEndpoints = [(baseEndpoint // {host = "https://other.example";})];};
  baseUpgrade = {
    origin = "https://api.example";
    path = "/v1";
  };
  baseRoute = {
    provider = "provider-1";
    upgrades = [baseUpgrade];
  };
  valid = {
    profileName = "law-test";
    setVars = {FOO = "bar";};
    credentials = null;
    customCredentials = {a = baseCred;};
    credentialProviders = {provider-1 = baseProvider;};
    credentialRoutes = {route-1 = baseRoute;};
  };
  cred = over: valid // {customCredentials = {a = baseCred // over;};};
  credNamed = name: valid // {customCredentials = {${name} = baseCred;};};
  provNamed = name: over:
    valid
    // {
      credentialProviders = {${name} = baseProvider // over;};
      credentialRoutes = {route-1 = {provider = name;};};
    };
  prov = provNamed "provider-1";
  endpoint = over: prov {tokenEndpoints = [(baseEndpoint // over)];};
  field = over: endpoint {responseFields = [(baseField // over)];};
  routeNamed = name: over:
    valid
    // {
      credentialRoutes = {
        plain = {provider = "provider-1";};
        ${name} = baseRoute // over;
      };
    };
  route = routeNamed "route-1";
  upgrade = over: route {upgrades = [(baseUpgrade // over)];};
  # Providers by their number of apiHosts (`{one = 1;}`) and the provider of each route.
  routing = hostCounts: routes:
    valid
    // {
      credentialProviders =
        lib.mapAttrs (name: n:
          baseProvider
          // {
            tokenEndpoints = [(baseEndpoint // {host = "https://${name}.example";})];
            apiHosts = lib.genList (i: "https://${name}-${toString i}.example") n;
          })
        hostCounts;
      credentialRoutes = lib.mapAttrs (_: provider: {inherit provider;}) routes;
    };
  # The state the validator sees for a stack of layers.
  resolved = stack:
    {profileName = "law-test";}
    // lib.getAttrs ["setVars" "credentials" "customCredentials" "credentialProviders" "credentialRoutes"] (resolveLayerEnvCreds stack);

  # The errors without their prefix, and "V<n>: <option path>" of each.
  prefix = "ai-sandbox (law-test): ";
  textsOf = state: map (lib.removePrefix prefix) (validateEnvCreds state);
  headOf = text: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " text));
  headsOf = state: map headOf (textsOf state);
  # Every state yields exactly the errors `heads`; `accepts` is the empty case.
  expect = message: heads: states: row message (lib.all (s: headsOf s == heads) states);
  accepts = message: expect message [];

  # V16: why an address of nono's own on the origin of a token endpoint is refused.
  gap = "nono 0.80.0 and 0.84.0 capture tokens only on the HTTPS way, not through an address of its own such as <NAME>_BASE_URL, so the sandbox could get the real token";

  # The keys of each object's extraConfig: `managed` has an option of its own, each
  # entry of `allowed` is an extraConfig that passes. `make` builds a state from one.
  extraConfigKinds = {
    "customCredentials.a" = {
      # The auth keys are auth sources themselves, so they replace credentialKey.
      make = ec:
        cred ({extraConfig = ec;}
          // lib.optionalAttrs (ec ? auth || ec ? aws_auth || ec ? spiffe) {credentialKey = null;});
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
        {auth = {};}
        {aws_auth = {};}
        {spiffe = {};}
        {endpoint_policy = {};}
        {rate_limit = {};}
        {phantom_format = "sk-{}";}
        {proxy = "p";}
        {tls_ca = "ca";}
        {
          tls_client_cert = "c";
          tls_client_key = "k";
        }
      ];
    };
    "credentialProviders.provider-1" = {
      make = ec: prov {extraConfig = ec;};
      managed = ["type" "token_endpoints" "api_hosts" "inject_header" "credential_format"];
      allowed = [{credential_store = {};} {helpers = [];}];
    };
    "credentialRoutes.route-1" = {
      make = ec: route {extraConfig = ec;};
      managed = ["name" "provider" "env_var" "base_url_env_var" "upgrades"];
      allowed = [{endpoint_policy = {};}];
    };
  };
in
  mkAssertionCheck "ai-sandbox-profile-laws" (
    [
      (row "interface: profile-merge exports exactly the five resolver functions"
        (lib.attrNames merge == ["mergeTombstoneAttrs" "resolveCredentials" "resolveLayerEnvCreds" "resolveListOverride" "resolveOverride"]))
      (row "interface: profile-validate exports exactly flagValues and validateEnvCreds"
        (lib.attrNames validate == ["flagValues" "validateEnvCreds"]))

      # resolveOverride: the last non-null element, or null.
      (row "override: no layer at all is null"
        (resolveOverride [] == null))
      (row "override: a last non-null value wins over any stack below it"
        (lib.all (xs: lib.all (x: resolveOverride (xs ++ [x]) == x) nonNulls) prefixes))
      (row "override: a trailing null layer changes nothing"
        (lib.all (xs: resolveOverride (xs ++ [null]) == resolveOverride xs) prefixes))

      # resolveListOverride: the same, deduplicated in first-occurrence order.
      (row "list override: the last non-null list wins, deduplicated in first-occurrence order"
        (lib.all (c: resolveListOverride c.layers == c.want) [
          {
            layers = [];
            want = null;
          }
          {
            layers = [null null];
            want = null;
          }
          {
            layers = [[]];
            want = [];
          }
          {
            layers = [["A" "B"] []];
            want = [];
          }
          {
            layers = [["B" "A" "B"] null];
            want = ["B" "A"];
          }
          {
            layers = [["A"] null ["C" "B" "C"]];
            want = ["C" "B"];
          }
        ]))

      # mergeTombstoneAttrs: left-to-right //, then null entries stripped.
      (row "tombstones: a key is present iff its last defining layer gives a non-null value"
        (mergeTombstoneAttrs []
          == {}
          && lib.all (ls: mergeTombstoneAttrs ls == lastDefined ls) attrTriples))
      (row "tombstones: merging is associative"
        (lib.all (ls: mergeTombstoneAttrs ls == mergeTombstoneAttrs [(mergeTombstoneAttrs (lib.init ls)) (lib.last ls)]) attrTriples))
      (row "tombstones: entries are replaced whole, never merged field by field"
        (mergeTombstoneAttrs [{a = {x = 1;};} {a = {y = 2;};}] == {a = {y = 2;};}))

      # The four layers.
      (row "layers: an absent layer, an absent field and an explicit null all inherit, down to the fallbacks"
        (lib.all (stack: resolveLayerEnvCreds stack == nothing) [
          {defaults = {};}
          {
            defaults = {};
            pack = {};
            spec = {};
            variant = {};
          }
          (lib.genAttrs layerNames (_: lib.mapAttrs (_: _: null) replacedFields))
        ]))
      (row "layers: the values of the lowest layer survive layers that say nothing"
        (let
          full = {
            allowVars = ["a"];
            denyVars = ["d"];
            caseInsensitiveVars = true;
            credentials = ["c"];
            allowDomain = ["allowed.example"];
            denyDomain = ["denied.example"];
            setVars = {A = "1";};
            customCredentials = {c = {};};
            credentialProviders = {p = {};};
            credentialRoutes = {r = {};};
          };
        in
          lib.all (above: resolveLayerEnvCreds ({defaults = full;} // above) == full // {errors = [];}) [
            {}
            {
              pack = {};
              spec = {};
              variant = {};
            }
          ]))
    ]
    # Each stack sets one field, and the whole result is compared: a value that leaks
    # into another field shows as well.
    ++ lib.mapAttrsToList (name: valuesOf:
      row "layers: ${name} is the value of the highest layer that sets it, whole"
      (lib.all (stack: resolveField name stack == nothing // {${name} = lastSet nothing.${name} (bottomUp stack);})
        (stacksOf valuesOf)))
    replacedFields
    ++ map (name:
      row "layers: ${name} takes each key from the highest layer that defines it, and a null there deletes it"
      (lib.all (stack: resolveField name stack == nothing // {${name} = lastDefined (bottomUp stack);})
        (stacksOf tombstoneValues)))
    tombstoneFields
    ++ map (name:
      row "layers: the resolved ${name} carries no duplicate, in first-occurrence order"
      (lib.getAttr name (resolveField name {
          defaults = ["x"];
          variant = ["b" "a" "b"];
        })
        == ["b" "a"]))
    listFields
    ++ [
      (row "layers: cacheVars is the bottom setVars layer, below profileDefaults"
        (lib.all (stack:
            (resolveLayerEnvCreds (lib.mapAttrs (_: v: {setVars = v;}) stack // {cacheVars = entriesOf "cache";})).setVars
            == lastDefined ([(entriesOf "cache")] ++ bottomUp stack))
          (stacksOf tombstoneValues)))

      # The x11 rule belongs to the variant: it needs a variant layer, and it leaves a
      # denyVars the variant itself brings alone.
      (row "x11: DISPLAY leaves the inherited denyVars exactly when x11 is set on a variant without its own denyVars"
        (lib.all (c:
          (resolveLayerEnvCreds {
            defaults = {denyVars = ["WAYLAND_DISPLAY" "DISPLAY"];};
            pack = c.pack or {};
            spec = c.spec or {};
            inherit (c) variant x11;
          }).denyVars
          == c.want) [
          {
            variant = {};
            x11 = true;
            want = ["WAYLAND_DISPLAY"];
          }
          {
            variant = {denyVars = null;};
            x11 = true;
            want = ["WAYLAND_DISPLAY"];
          }
          {
            pack = {denyVars = ["DISPLAY" "X"];};
            variant = {};
            x11 = true;
            want = ["X"];
          }
          {
            spec = {denyVars = ["X" "DISPLAY"];};
            variant = {};
            x11 = true;
            want = ["X"];
          }
          {
            variant = {};
            x11 = false;
            want = ["WAYLAND_DISPLAY" "DISPLAY"];
          }
          {
            variant = null;
            x11 = true;
            want = ["WAYLAND_DISPLAY" "DISPLAY"];
          }
          {
            variant = null;
            x11 = false;
            want = ["WAYLAND_DISPLAY" "DISPLAY"];
          }
        ]))
      (row "x11: a denyVars of the variant's own is kept as written, apart from duplicates, whatever x11 is"
        (lib.all (x11:
          (resolveLayerEnvCreds {
            defaults = {denyVars = ["WAYLAND_DISPLAY"];};
            variant = {denyVars = ["DISPLAY" "DISPLAY" "X"];};
            inherit x11;
          }).denyVars
          == ["DISPLAY" "X"]) [true false]))

      # The variable an `env://` credential is read from would reach the sandbox with the
      # real secret in it: it is denied, whatever the layers say about denyVars.
      (row "env sources: the variable of a credential on any layer is denied after the resolved denyVars, whatever sets those"
        (lib.all (layer:
            lib.all (stack:
              (resolveLayerEnvCreds (lib.mapAttrs (name: denyVars:
                  {inherit denyVars;}
                  // lib.optionalAttrs (name == layer) {customCredentials = {a = {credentialKey = "env://KEY";};};})
                stack)).denyVars
              == lastSet [] (bottomUp stack) ++ ["KEY"])
            (stacksOf (l: [null [] [l]])))
          layerNames))
      (row "env sources: credentialKey and every env:// string in extraConfig count, whether the credential is active or not"
        (lib.all (c:
          lib.all (activate:
            (resolveLayerEnvCreds {
              defaults = {
                denyVars = ["D"];
                customCredentials = {a = c.credential // {inherit activate;};};
              };
            }).denyVars
            == ["D"] ++ c.want) [true false]) [
          {
            credential = {
              credentialKey = "env://KEY";
              envVar = "PHANTOM";
            };
            want = ["KEY"];
          }
          # The phantom takes the place of the denied variable: nono sets it after the filter.
          {
            credential = {
              credentialKey = "env://KEY";
              envVar = "KEY";
            };
            want = ["KEY"];
          }
          {
            credential = {
              credentialKey = null;
              extraConfig = {
                auth = {
                  client_id = "env://ID";
                  client_secret = "env://SECRET";
                  token_url = "https://auth.example/token";
                };
              };
            };
            want = ["ID" "SECRET"];
          }
          {
            credential = {
              credentialKey = "env://KEY";
              extraConfig = {proxy = [1 null {a = ["env://DEEP_1"];}];};
            };
            want = ["KEY" "DEEP_1"];
          }
          # nono takes a name in lower case too.
          {
            credential = {
              credentialKey = "env://my_key";
              extraConfig = {auth = {client_secret = "env://Mixed_2";};};
            };
            want = ["my_key" "Mixed_2"];
          }
          # What builtins.toJSON writes as a string is one.
          {
            credential = {
              extraConfig = {
                a = {__toString = _: "env://SHOWN";};
                b = {outPath = "env://OUT";};
              };
            };
            want = ["SHOWN" "OUT"];
          }
        ]))
      # nono reads the AWS keys and the Bitwarden session from its own environment, too.
      (row "env sources: aws_auth denies the variables of the AWS keys, and a bw:// source the one of the Bitwarden session"
        (lib.all (c:
          lib.all (activate:
            (resolveLayerEnvCreds {
              defaults = {customCredentials = {a = c.credential // {inherit activate;};};};
              variant = {denyVars = ["AWS_SESSION_TOKEN" "D"];};
            }).denyVars
            == ["AWS_SESSION_TOKEN" "D"] ++ c.want) [true false]) (let
          aws = ["AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "SECRET_ACCESS_KEY" "AWS_CONTAINER_AUTHORIZATION_TOKEN" "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI" "AWS_CONTAINER_CREDENTIALS_FULL_URI"];
        in [
          {
            credential = {extraConfig = {aws_auth = {};};};
            want = aws;
          }
          {
            credential = {
              credentialKey = null;
              extraConfig = {aws_auth = {profile = "p";};};
            };
            want = aws;
          }
          {
            credential = {
              credentialKey = "bw://item/password";
              envVar = "PHANTOM";
            };
            want = ["BW_SESSION"];
          }
          {
            credential = {extraConfig = {auth = {client_secret = "bw://item/password";};};};
            want = ["BW_SESSION"];
          }
          {
            credential = {
              credentialKey = "KEY";
              extraConfig = {aws_auth = null;};
            };
            want = [];
          }
          {
            credential = {
              credentialKey = "op://vault/bw://item";
              extraConfig = {auth = {aws_auth = "x";};};
            };
            want = [];
          }
        ])))
      (row "env sources: no other string is one, and a name that nono refuses never becomes a pattern"
        (lib.all (s:
          (resolveLayerEnvCreds {
            defaults = {
              denyVars = ["D"];
              customCredentials = {
                a = {
                  credentialKey = s;
                  extraConfig = {x = s;};
                };
              };
            };
          }).denyVars
          == ["D"]) ["KEY" "file:///KEY" "cmd://KEY" "xenv://KEY" "ENV://KEY" "env:/KEY" "env://" "env://*" "env://A*" "env://A B" "env://A\n" ""]))
      (row "env sources: no duplicate is added, and a list that already holds the name stays as it is"
        ((resolveLayerEnvCreds {
            defaults = {
              denyVars = ["KEY" "D"];
              customCredentials = {
                a = {credentialKey = "env://KEY";};
                b = {credentialKey = "env://OTHER";};
                c = {
                  credentialKey = "env://OTHER";
                  extraConfig = {x = "env://KEY";};
                };
              };
            };
          }).denyVars
          == ["KEY" "D" "OTHER"]))
      (row "env sources: only the resolved credentials count, so a deleted or replaced one denies nothing"
        (lib.all (c:
          (resolveLayerEnvCreds {
            defaults = {customCredentials = {a = {credentialKey = "env://OLD";};};};
            variant = {customCredentials = {a = c.a;};};
          }).denyVars
          == c.want) [
          {
            a = null;
            want = [];
          }
          {
            a = {credentialKey = "env://NEW";};
            want = ["NEW"];
          }
        ]))
      (row "env sources: the x11 rule still removes DISPLAY from the inherited list"
        ((resolveLayerEnvCreds {
            defaults = {
              denyVars = ["WAYLAND_DISPLAY" "DISPLAY"];
              customCredentials = {a = {credentialKey = "env://KEY";};};
            };
            variant = {};
            x11 = true;
          }).denyVars
          == ["WAYLAND_DISPLAY" "KEY"]))

      # The three states of `credentials`, coupled with the active custom credentials.
      (row "activate: active names join the credentials; an explicit [] stays [] and reports V2 when a name is active"
        (lib.all (c:
          resolveCredentials {
            inherit (c) credentials;
            customCredentials = lib.mapAttrs (_: activate: {inherit activate;}) c.activate;
          }
          == {
            inherit (c) value;
            errors = c.errors or [];
          }) [
          {
            credentials = null;
            activate = {};
            value = null;
          }
          {
            credentials = null;
            activate = {m = false;};
            value = null;
          }
          {
            credentials = null;
            activate = {
              z = true;
              a = true;
              m = false;
            };
            value = ["a" "z"];
          }
          {
            credentials = ["y" "x" "y"];
            activate = {
              x = true;
              b = true;
              m = false;
            };
            value = ["y" "x" "b"];
          }
          {
            credentials = [];
            activate = {m = false;};
            value = [];
          }
          {
            credentials = [];
            activate = {
              b = true;
              a = true;
            };
            value = [];
            errors = ["V2: network.credentials is [] while custom credentials activate: a, b"];
          }
        ]))
      (row "activate: a custom credential without the field is inactive, and customCredentials is optional"
        (resolveCredentials {
            credentials = null;
            customCredentials = {a = {};};
          }
          == resolveCredentials {credentials = null;}))
      (row "activate: the coupling reads the resolved layers, so a variant can activate, delete or clear"
        (lib.all (c: let
          r = resolveLayerEnvCreds {
            defaults = {customCredentials = {a = {activate = true;};};};
            inherit (c) variant;
          };
        in
          r.credentials == c.credentials && map headOf r.errors == c.errors) [
          {
            variant = null;
            credentials = ["a"];
            errors = [];
          }
          {
            variant = {customCredentials = {b = {activate = true;};};};
            credentials = ["a" "b"];
            errors = [];
          }
          {
            variant = {customCredentials = {a = null;};};
            credentials = null;
            errors = [];
          }
          {
            variant = {credentials = [];};
            credentials = [];
            errors = ["V2: network.credentials"];
          }
        ]))
      (row "activate: a credential of any layer activates, unless a higher layer deletes it"
        (let
          active = {a = {activate = true;};};
        in
          lib.all (stack:
            (resolveField "customCredentials" stack).credentials
            == (
              if lastDefined (bottomUp stack) == {}
              then null
              else ["a"]
            ))
          (stacksOf (_: [{} {a = null;} active]))))

      # The validator: the error contract.
      (accepts "validator: the empty state and a state with a credential, a provider and a route pass" [
        {
          profileName = "law-test";
          setVars = {};
          credentials = null;
          customCredentials = {};
          credentialProviders = {};
          credentialRoutes = {};
        }
        valid
      ])
      (row "validator: an error reads `ai-sandbox (<profile>): V<n>: <option path> <detail>`"
        (validateEnvCreds (valid
          // {
            profileName = "other";
            setVars = {PATH = "/x";};
          })
        == ["ai-sandbox (other): V1: setVars.PATH is reserved by nono"]))
      (expect "validator: errors of several rules are ordered by rule number" [
          "V1: setVars.PATH"
          "V3: customCredentials.a.upstream"
          "V8: customCredentials.a.credentialFormat"
          "V9: customCredentials.a.pathPattern"
          "V10: customCredentials.a.extraConfig.bogus"
          "V11: credentialProviders.provider-1.tokenEndpoints"
          "V12: credentialRoutes.route-1.provider"
          "V13: credentialProviders.provider-1"
          "V14: customCredentials.a/b"
          "V15: customCredentials.a.endpointRules"
        ] [
          (valid
            // {
              setVars = {PATH = "/x";};
              customCredentials = {
                a =
                  baseCred
                  // {
                    upstream = "http://api.example";
                    credentialFormat = "static";
                    injectMode = "url_path";
                    endpointRules = [baseRule];
                    extraConfig = {
                      bogus = 1;
                      endpoint_policy = {};
                    };
                  };
                "a/b" = baseCred;
              };
              credentialProviders = {provider-1 = baseProvider // {tokenEndpoints = [];};};
              credentialRoutes = {route-1 = {provider = "missing";};};
            })
        ])
      # `a` sorts before `a-b` although "a-b." is bytewise below "a.": the names are
      # compared, not the dotted paths. V5 has two errors per credential, which must
      # not interleave with those of the other credential.
      (let
        both = v: {
          a = v;
          a-b = v;
        };
      in
        expect "validator: a name sorts before the hyphenated name that extends it" [
          "V3: customCredentials.a.upstream"
          "V3: customCredentials.a-b.upstream"
          "V5: customCredentials.a"
          "V5: customCredentials.a.credentialKey"
          "V5: customCredentials.a-b"
          "V5: customCredentials.a-b.credentialKey"
          "V8: credentialProviders.a.credentialFormat"
          "V8: credentialProviders.a-b.credentialFormat"
          "V10: credentialRoutes.a.extraConfig.bogus"
          "V10: credentialRoutes.a-b.extraConfig.bogus"
          "V11: credentialProviders.a.apiHosts[0]"
          "V11: credentialProviders.a-b.apiHosts[0]"
          "V12: credentialRoutes.a.provider"
          "V12: credentialRoutes.a-b.provider"
          "V13: credentialProviders.a"
          "V13: credentialProviders.a-b"
        ] [
          (valid
            // {
              customCredentials = both {
                upstream = "http://x.example";
                credentialKey = "";
                extraConfig = {auth = {};};
              };
              credentialProviders = lib.mapAttrs (_: prov:
                prov
                // {
                  apiHosts = ["http://x.example"];
                  credentialFormat = "static";
                }) {
                a = baseProvider;
                a-b = otherProvider;
              };
              credentialRoutes = both {
                provider = "missing";
                extraConfig = {bogus = 1;};
              };
            })
        ])
      (expect "validator: the errors of one object are ordered by option path" [
          "V9: customCredentials.a.injectHeader"
          "V9: customCredentials.a.pathPattern"
          "V10: customCredentials.a.extraConfig.proxy.response_body"
          "V10: customCredentials.a.extraConfig.unknown"
        ] [
          (cred {
            injectMode = "url_path";
            injectHeader = "H";
            extraConfig = {
              unknown = 1;
              proxy = {response_body = 1;};
            };
          })
        ])
      # Entry 0 comes first even when its failing field sorts after that of entry 1.
      (expect "validator: the errors of one list follow the list index, whichever field of the entry fails" [
          "V11: credentialProviders.provider-1.apiHosts[1]"
          "V11: credentialProviders.provider-1.apiHosts[2]"
          "V11: credentialProviders.provider-1.tokenEndpoints[0].path"
          "V11: credentialProviders.provider-1.tokenEndpoints[0].responseFields[0].path"
          "V11: credentialProviders.provider-1.tokenEndpoints[0].responseFields[1].format"
          "V11: credentialProviders.provider-1.tokenEndpoints[1].host"
          "V12: credentialRoutes.route-1.upgrades[0].path"
          "V12: credentialRoutes.route-1.upgrades[1].origin"
        ] [
          (valid
            // {
              credentialProviders = {
                provider-1 =
                  baseProvider
                  // {
                    apiHosts = ["https://api.example" "http://two.example" "http://one.example"];
                    tokenEndpoints = [
                      (baseEndpoint
                        // {
                          path = "token";
                          responseFields = [{path = "";} (baseField // {format = "x";})];
                        })
                      (baseEndpoint // {host = "http://auth.example";})
                    ];
                  };
              };
              credentialRoutes = {
                route-1 =
                  baseRoute
                  // {
                    upgrades = [
                      (baseUpgrade // {path = "v1";})
                      (baseUpgrade // {origin = "https://other.example";})
                    ];
                  };
              };
            })
        ])

      # V1.
      (expect "V1 rejects PATH and NONO_ keys of setVars, case-sensitively" [
          "V1: setVars.NONO_TOKEN"
          "V1: setVars.PATH"
        ] [
          (valid
            // {
              setVars = lib.genAttrs ["PATH" "NONO_TOKEN" "Path" "nono_x" "NONO" "MY_PATH" "A_NONO_B"] (_: "v");
            })
        ])

      # V3 and V4.
      (accepts "V3 and V4 accept https on a host name or a loopback literal, and http on loopback" (map (u: cred {upstream = u;}) (
        spell [["https://"] (hostNames ++ loopbackHosts) ports ["" "/" "/v1" "/@scope/a:b/%5C"]]
        ++ spell [["http://"] (["localhost"] ++ loopbackHosts) ports ["" "/" "/v1"]]
      )))
      (expect "V4 rejects an https upstream on a non-loopback IP literal" ["V4: customCredentials.a.upstream"]
        (map (u: cred {upstream = u;}) (spell [["https://"] addressHosts ports ["" "/x"]])))
      # Userinfo is a secret in the Nix store: the message must not repeat the value.
      (row "V3 rejects every other upstream, without repeating it"
        (lib.all (u:
            textsOf (cred {upstream = u;})
            == ["V3: customCredentials.a.upstream is not https://<host>[:<port>][/<path>], or http on 127.0.0.1, localhost or [::1]; <host> is an ASCII name or a plain IP address; user@, ?, #, backslash and whitespace are rejected"])
          (spell [["https://"] badAuthorities ["" "/v1"]]
            ++ spell [["https://api.example"] ["/v1?x" "/v1#x" "/a\\b" "/a b" "/a\tb" "/a\nb" "/ "]]
            ++ spell [
              ["http://"]
              [
                "api.example"
                "203.0.113.5"
                "0.0.0.0"
                "127.1"
                "127.9.0.1"
                "127x0x0x1"
                "127.0.0.1.example"
                "localhost.example"
                "u:p@127.0.0.1"
                "localhost:8080@api.example"
                "localhost?x"
                "localhost\\x"
                "localhost "
                "[::1]#x"
                "[::1]/a?x"
                "[::1]/a b"
              ]
            ]
            ++ ["" "https" "https:/api.example" "HTTPS://api.example" "ftp://api.example" " https://api.example"])))

      # V5: a null extraConfig entry is unset, {} is set.
      (accepts "V5 accepts exactly one auth source, or redeemPhantoms" (map cred [
        {credentialKey = "k";}
        {
          credentialKey = "k";
          extraConfig = {
            auth = null;
            aws_auth = null;
            spiffe = null;
          };
        }
        {
          credentialKey = null;
          extraConfig = {auth = {};};
        }
        {
          credentialKey = null;
          extraConfig = {aws_auth = {};};
        }
        {
          credentialKey = null;
          extraConfig = {spiffe = {};};
        }
        {
          credentialKey = null;
          redeemPhantoms = ["x"];
        }
        {
          credentialKey = "k";
          redeemPhantoms = ["x"];
        }
        {
          credentialKey = null;
          redeemPhantoms = ["x"];
          extraConfig = {auth = {};};
        }
      ]))
      (expect "V5 rejects no auth source and more than one" ["V5: customCredentials.a"] (map cred ([
          {credentialKey = null;}
          {
            credentialKey = null;
            redeemPhantoms = [];
            extraConfig = {auth = null;};
          }
          {
            credentialKey = null;
            extraConfig = {
              aws_auth = {};
              spiffe = {};
            };
          }
        ]
        ++ map (source: {extraConfig = {${source} = {};};}) ["auth" "aws_auth" "spiffe"])))
      (row "V5 counts every auth source"
        (lib.hasPrefix "V5: customCredentials.a sets 4 auth sources" (lib.concatStrings (textsOf (cred {
          extraConfig = {
            auth = {};
            aws_auth = {};
            spiffe = {};
          };
        })))))
      (expect "V5 rejects an empty credentialKey" ["V5: customCredentials.a.credentialKey"] [(cred {credentialKey = "";})])

      # V6. credentialKey = null: with it the entry would carry two auth sources.
      (expect "V6 rejects redeemPhantoms together with aws_auth or spiffe" ["V6: customCredentials.a.redeemPhantoms"]
        (map (source:
          cred {
            credentialKey = null;
            redeemPhantoms = ["x"];
            extraConfig = {${source} = {};};
          }) ["aws_auth" "spiffe"]))

      # V7.
      (let
        needEnvVar = ["op://vault/item" "bw://vault/item" "apple-password://item" "keyring://service/account" "file:///run/secrets/t" "cmd://get-token"];
        withEnvVar = over: map (key: cred ({credentialKey = key;} // over));
      in
        row "V7 wants an envVar, and not an empty one, for op, bw, apple-password, keyring, file and cmd keys only"
        (lib.all (s: headsOf s == ["V7: customCredentials.a.credentialKey"])
          (lib.concatMap (over: withEnvVar over needEnvVar) [{} {envVar = null;} {envVar = "";}])
          && lib.all (s: headsOf s == [])
          (withEnvVar {envVar = "E";} needEnvVar
            ++ withEnvVar {} ["env://TOKEN" "plain_keystore_key"])))

      # V8.
      (accepts "V8 accepts a credentialFormat with {}, on a credential and on a provider" [
        (cred {credentialFormat = "Bearer {}";})
        (cred {credentialFormat = "key={}; v=1";})
        (prov {credentialFormat = "sk-{}";})
        (prov {credentialFormat = "key={}; v=1";})
      ])
      (expect "V8 rejects a credentialFormat without {} on a credential" ["V8: customCredentials.a.credentialFormat"]
        (map (f: cred {credentialFormat = f;}) ["Bearer" ""]))
      (expect "V8 rejects a credentialFormat without {} on a provider" ["V8: credentialProviders.provider-1.credentialFormat"]
        (map (f: prov {credentialFormat = f;}) ["sk-ant" ""]))

      # V9.
      (accepts "V9 accepts each injectMode with its own fields" (map cred [
        {
          injectMode = "header";
          injectHeader = "H";
        }
        {injectHeader = "H";}
        {
          injectMode = "url_path";
          pathPattern = "p/{}";
          pathReplacement = "r";
        }
        {
          injectMode = "url_path";
          pathPattern = "/bot{}/send";
        }
        {
          injectMode = "query_param";
          queryParamName = "q";
        }
        {injectMode = "basic_auth";}
      ]))
      (expect "V9 rejects url_path without a pathPattern that contains {}" ["V9: customCredentials.a.pathPattern"]
        (map (over: cred ({injectMode = "url_path";} // over)) [{} {pathPattern = null;} {pathPattern = "p";}]))
      (expect "V9 rejects query_param without a queryParamName" ["V9: customCredentials.a.queryParamName"]
        (map (over: cred ({injectMode = "query_param";} // over)) [{} {queryParamName = null;} {queryParamName = "";}]))
    ]
    ++ (let
      # Each mode with the fields it requires.
      modes = {
        header = {};
        url_path = {pathPattern = "p/{}";};
        query_param = {queryParamName = "q";};
        basic_auth = {};
      };
      offMode = home: over: lib.mapAttrsToList (mode: needs: cred ({injectMode = mode;} // needs // over)) (removeAttrs modes [home]);
    in [
      (expect "V9 rejects injectHeader in every mode but header" ["V9: customCredentials.a.injectHeader"]
        (offMode "header" {injectHeader = "H";}))
      (expect "V9 rejects pathReplacement in every mode but url_path" ["V9: customCredentials.a.pathReplacement"]
        (offMode "url_path" {pathReplacement = "r";}))
    ])
    # V10, for each object with an extraConfig.
    ++ lib.concatLists (lib.mapAttrsToList (at: kind: let
        key = name: "V10: ${at}.extraConfig.${name}";
      in [
        (accepts "V10 accepts every allowlisted key of ${at}" (map kind.make kind.allowed))
        (row "V10 rejects every managed key of ${at}, whatever its value"
          (lib.all (name:
              lib.all (v: textsOf (kind.make {${name} = v;}) == ["${key name} is a managed key of the object"])
              ["x" null])
            kind.managed))
        (row "V10 rejects a key outside the allowlist of ${at}, whatever its value"
          (lib.all (v: textsOf (kind.make {bogus = v;}) == ["${key "bogus"} is outside the allowlist"]) ["x" null]))
        (expect "V10 rejects a top-level response_body of ${at} once, whatever its value" [(key "response_body")]
          (map (v: kind.make {response_body = v;}) ["x" null]))
      ])
      extraConfigKinds)
    ++ [
      (expect "V10 rejects a half-set TLS pair" ["V10: customCredentials.a.extraConfig"]
        (map (ec: cred {extraConfig = ec;}) [
          {tls_client_cert = "c";}
          {tls_client_key = "k";}
          {
            tls_client_cert = "c";
            tls_client_key = null;
          }
        ]))
      (accepts "V10 reads a null half of the TLS pair as unset" [(cred {extraConfig = {tls_client_cert = null;};})])
      (expect "V10 keeps the TLS keys to custom credentials" ["V10: credentialProviders.provider-1.extraConfig.tls_client_cert"]
        [(prov {extraConfig = {tls_client_cert = "c";};})])
      (expect "V10 finds response_body at any depth, whatever its value" ["V10: customCredentials.a.extraConfig.proxy.b.response_body"]
        (map (v: cred {extraConfig = {proxy = {b = {response_body = v;};};};}) [1 null {}]))

      (let
        at = "V10: credentialProviders.provider-1.extraConfig.helpers";
        helpers = value: prov {extraConfig = {helpers = value;};};
        hit = {response_body = 1;};
      in
        row "V10 names the list entry that holds response_body, in list order"
        (lib.all (c: headsOf (helpers c.value) == map (path: "${at}${path}.response_body") c.paths) [
          {
            value = [{z = hit;} {a = {response_body = null;};}];
            paths = ["[0].z" "[1].a"];
          }
          {
            value = [{} [{} hit]];
            paths = ["[1][1]"];
          }
          {
            value = lib.genList (i: lib.optionalAttrs (i == 2 || i == 10) hit) 11;
            paths = ["[2]" "[10]"];
          }
        ]))
      # The scan sees what builtins.toJSON emits: a set with __toString or outPath is
      # not written as a set. A derivation also refers to itself, so a scan that walks
      # it never ends.
      (let
        drv = {
          type = "derivation";
          outPath = "/nix/store/ca.pem";
          out = drv;
          all = [drv];
          response_body = 1;
        };
      in
        accepts "V10 reads a value that is emitted as a string as a string" (map (v: cred {extraConfig = {tls_ca = v;};}) [
          drv
          [drv]
          {
            __toString = _: "ca.pem";
            response_body = 1;
          }
        ]))
      (expect "V10 follows an outPath that is not a string, as the emitted JSON does"
        ["V10: customCredentials.a.extraConfig.proxy.outPath.response_body"]
        [(cred {extraConfig = {proxy = {outPath = {response_body = 1;};};};})])

      # V11.
      (accepts "V11 accepts provider names of letters, digits, _ and -" [(provNamed "ok_Name-1" {})])
    ]
    ++ map (name:
      expect "V11 rejects the provider name `${name}`" [(headOf "V11: credentialProviders.${name} is")] [(provNamed name {})])
    ["bad name" "bad.name" "bad/name" ""]
    ++ [
      (expect "V11 rejects empty tokenEndpoints" ["V11: credentialProviders.provider-1.tokenEndpoints"] [(prov {tokenEndpoints = [];})])
      (expect "V11 rejects empty apiHosts" ["V11: credentialProviders.provider-1.apiHosts"] [(prov {apiHosts = [];})])
      (let
        # The API sits on another origin (V16).
        hosts = map (h:
          prov {
            tokenEndpoints = [(baseEndpoint // {host = h;})];
            apiHosts = ["https://plain.example"];
          }
          // {customCredentials = {};});
        apiHosts = map (h: prov {apiHosts = [h];});
        bare = spell [["https://"] hostNames ports];
        notBare =
          spell [["https://"] (badAuthorities ++ ["api.example/" "api.example/t"])]
          # An address, in any spelling: V16 could not compare them.
          ++ spell [["https://"] (loopbackHosts ++ addressHosts ++ ["127.0.0.01" "[0:0:0:0:0:0:0:1]"]) ports]
          ++ ["" "http://localhost" "HTTPS://api.example"];
        all = texts: lib.all (s: textsOf s == texts);
        detail = "is not https://<host>[:<port>]; <host> is an ASCII name, localhost included, and no IP address: one address has several spellings, which V16 cannot compare; user@, ?, #, backslash and whitespace are rejected";
      in
        row "V11 wants https, a host name and an optional port in tokenEndpoints.*.host and in apiHosts, and does not repeat the value"
        (all [] (hosts bare ++ apiHosts bare)
          && all ["V11: credentialProviders.provider-1.tokenEndpoints[0].host ${detail}"] (hosts notBare)
          && all ["V11: credentialProviders.provider-1.apiHosts[0] ${detail}"] (apiHosts notBare)))
      # nono compares the path with the request's as a string, without its query: any other
      # path captures nothing, and the sandbox receives the real token.
      (accepts "V11 accepts an endpoint path of the characters a request path has"
        (map (p: endpoint {path = p;}) ["/" "/token" "/v1/auth/oidc/callback" "/a-b_c.d~e/%7Ex/@s:t/(u)!$&'+,;="]))
      (row "V11 rejects an endpoint path that no request matches"
        (lib.all (p:
            textsOf (endpoint {path = p;})
            == ["V11: credentialProviders.provider-1.tokenEndpoints[0].path is not the exact path of a request: it starts with / and has no wildcard, query or fragment, or nono would not capture the token"])
          ["" "token" "/client/*/login" "/**" "/token?a=1" "/token?" "/token#x" "/client/{id}/login" "/token " "/to ken" "/token\n" "/a\\b" "/tökén"]))

      # nono looks a token endpoint up by host and path alone and takes the first it finds,
      # of any provider.
      (let
        two = a: b: prov {tokenEndpoints = [(baseEndpoint // a) (baseEndpoint // b)];};
        across = a: b:
          valid
          // {
            credentialProviders = {
              p = baseProvider // {tokenEndpoints = [(baseEndpoint // a)];};
              q = baseProvider // {tokenEndpoints = [(baseEndpoint // {path = "/q";}) (baseEndpoint // b)];};
            };
            credentialRoutes = {
              p = {provider = "p";};
              q = {provider = "q";};
            };
          };
        hosts = map (host: {inherit host;});
        repeat = "repeats the host and path of another token endpoint: nono uses only one of them, and a token field listed for the other alone can reach the sandbox as the real one";
        same = [
          [{} {}]
          [{} {responseFields = [{path = "auth.client_token";}];}]
          (hosts ["https://auth.example" "https://auth.example:443"])
          (hosts ["https://auth.example" "https://AUTH.Example"])
          (hosts ["https://auth.example:8443" "https://Auth.example:08443"])
          (hosts ["https://auth.example:0443" "https://auth.example"])
          (hosts ["https://localhost" "https://localhost:443"])
        ];
        different = [
          [{} {path = "/refresh";}]
          [{} {path = "/Token";}]
          [{} {path = "/token/";}]
          (hosts ["https://auth.example" "https://auth.example:8443"])
          (hosts ["https://auth.example:443" "https://auth.example:4443"])
          (hosts ["https://auth.example" "https://auth2.example"])
        ];
        each = f: map (pair: f (lib.elemAt pair 0) (lib.elemAt pair 1));
      in
        row "V11 rejects a repeated token endpoint, within a provider and across providers"
        (lib.all (s:
            textsOf s
            == [
              "V11: credentialProviders.provider-1.tokenEndpoints[0] ${repeat}"
              "V11: credentialProviders.provider-1.tokenEndpoints[1] ${repeat}"
            ]) (each two same)
          && lib.all (s:
            textsOf s
            == [
              "V11: credentialProviders.p.tokenEndpoints[0] ${repeat}"
              "V11: credentialProviders.q.tokenEndpoints[1] ${repeat}"
            ]) (each across same)
          && lib.all (s: textsOf s == []) (each two different ++ each across different)))
      (expect "V11 rejects empty responseFields" ["V11: credentialProviders.provider-1.tokenEndpoints[0].responseFields"]
        [(endpoint {responseFields = [];})])
      (expect "V11 rejects an empty response field path" ["V11: credentialProviders.provider-1.tokenEndpoints[0].responseFields[0].path"]
        [(field {path = "";})])
      (accepts "V11 accepts a response field without a format, or an opaque one whose format contains {}" (map field [
        {kind = "jwt";}
        {
          kind = "jwt";
          format = null;
        }
        {
          kind = "opaque";
          format = "sk-{}";
        }
        {format = "{}";}
        {format = "sk-{}-x";}
      ]))
      (expect "V11 rejects a response field format without {} or off kind opaque" ["V11: credentialProviders.provider-1.tokenEndpoints[0].responseFields[0].format"]
        (map field [
          {format = "x";}
          {format = "";}
          {
            kind = "jwt";
            format = "{}";
          }
        ]))

      # V12.
      (accepts "V12 accepts route names of letters, digits, _ and -, and a route without upgrades" [
        (routeNamed "ok_Name-1" {})
        (route {upgrades = [];})
      ])
    ]
    ++ map (name:
      expect "V12 rejects the route name `${name}`" [(headOf "V12: credentialRoutes.${name} is")] [(routeNamed name {})])
    ["bad name" "bad.name" "bad/name" ""]
    ++ [
      (expect "V12 rejects an upgrades origin outside the provider's apiHosts" ["V12: credentialRoutes.route-1.upgrades[0].origin"]
        (map (o: upgrade {origin = o;}) ["https://other.example" "https://api.example/" ""]))
      (expect "V12 rejects an upgrades path without a leading slash" ["V12: credentialRoutes.route-1.upgrades[0].path"]
        (map (p: upgrade {path = p;}) ["" "v1"]))
      # An unknown provider has no apiHosts to compare an origin with; the path rule
      # does not depend on it.
      (expect "V12 rejects an unknown provider, without an origin error" ["V12: credentialRoutes.route-1.provider"]
        [(route {provider = "missing";})])
      (expect "V12 still checks the upgrades path under an unknown provider" [
          "V12: credentialRoutes.route-1.provider"
          "V12: credentialRoutes.route-1.upgrades[0].path"
        ] [
          (route {
            provider = "missing";
            upgrades = [
              {
                origin = "https://other.example";
                path = "v1";
              }
            ];
          })
        ])
      (expect "V12 rejects a provider that a higher layer deleted" ["V12: credentialRoutes.route-1.provider"]
        (map (layer:
            resolved {
              defaults = {inherit (valid) credentialProviders credentialRoutes;};
              ${layer} = {credentialProviders = {provider-1 = null;};};
            })
          ["pack" "spec" "variant"]))

      # V13: without a route nono does not start its proxy for a provider, and the
      # sandbox reads the real token from the token endpoint.
      (row "V13 rejects a provider that no route uses, and says what would leak"
        (textsOf (valid // {credentialRoutes = {};})
          == ["V13: credentialProviders.provider-1 has no credentialRoutes entry: nono 0.80.0 would not capture its tokens, and the sandbox would get the real ones; 0.84.0 captures them, but every API call fails"]))
      (accepts "V13 accepts a provider with one route or more, whatever the routes are called" [
        (valid // {credentialRoutes = {other-name = {provider = "provider-1";};};})
        (valid
          // {
            credentialRoutes = {
              one = {provider = "provider-1";};
              two = {provider = "provider-1";};
            };
          })
        (valid
          // {
            credentialProviders = {
              provider-1 = baseProvider;
              provider-2 = otherProvider;
            };
            credentialRoutes = {
              one = {provider = "provider-1";};
              two = {provider = "provider-2";};
            };
          })
      ])
      # The second provider is no less an orphan for sharing its name with a route.
      (expect "V13 names only the provider without a route" ["V13: credentialProviders.orphan"] [
        (valid
          // {
            credentialProviders = {
              orphan = otherProvider;
              provider-1 = baseProvider;
            };
            credentialRoutes = {orphan = {provider = "provider-1";};};
          })
      ])
      (expect "V13 rejects a provider whose route a higher layer deleted" ["V13: credentialProviders.provider-1"]
        (map (layer:
            resolved {
              defaults = {inherit (valid) credentialProviders credentialRoutes;};
              ${layer} = {credentialRoutes = {route-1 = null;};};
            })
          ["pack" "spec" "variant"]))

      # V14: nono 0.80.0 keeps its routes and its secrets in maps with one key per name, and a
      # credential route has the name `r`, or `r_0`, `r_1`, ... for several apiHosts.
      (accepts "V14 accepts credential names of letters, digits, _ and -" [(credNamed "ok_Name-1")])
    ]
    ++ map (name:
      expect "V14 rejects the credential name `${name}`" [(headOf "V14: customCredentials.${name} is")] [(credNamed name)])
    ["bad name" "bad.name" "api/" "/api" ""]
    ++ (let
      withCreds = names: credentials: state:
        state
        // {
          inherit credentials;
          customCredentials = lib.genAttrs names (_: baseCred);
        };
      single = routing {one = 1;};
      multi = routing {
        one = 1;
        three = 3;
      };
    in [
      (accepts "V14 accepts names that nono keeps apart" [
        # Neither name is one of the other's prefixes.
        (withCreds ["api"] ["api" "github"] (single {route = "one";}))
        (withCreds ["r_0" "r_1"] ["r_0"] (single {r = "one";}))
        (withCreds ["r" "r_3" "r_00"] ["r"] (multi {
          r = "three";
          s = "one";
        }))
        # The provider's own name is in no such map; a built-in service is only when active.
        (withCreds ["one"] ["one"] (single {r = "one";}))
        (withCreds [] null (single {github = "one";}))
        (withCreds [] ["gitlab"] (single {github = "one";}))
        # nono keeps - and _ apart, in the variable names too.
        (withCreds ["a-b" "a_b"] ["a-b" "a_b"] (single {a-b_ = "one";}))
        # Two routes of one provider, and routes that only look alike.
        (multi {
          r = "three";
          r_3 = "one";
          r_ = "three";
          s = "three";
        })
      ])
      (row "V14 rejects a route that shares its nono name with a credential, active or not, or with an active built-in service"
        (lib.all (c:
          textsOf c.state
          == ["V14: credentialRoutes.${c.route} has the nono route name `${c.name}`, which is a credential's too: nono 0.80.0 would send the secret of that credential to the provider's host, and 0.84.0 refuses to start"]) [
          {
            state = withCreds ["api"] ["api"] (single {api = "one";});
            route = "api";
            name = "api";
          }
          {
            state = withCreds ["api"] null (single {api = "one";});
            route = "api";
            name = "api";
          }
          {
            state = withCreds [] ["gitlab" "github"] (single {github = "one";});
            route = "github";
            name = "github";
          }
          {
            state = withCreds ["r_1"] ["r_1"] (multi {
              r = "three";
              s = "one";
            });
            route = "r";
            name = "r_1";
          }
          {
            state = withCreds ["r_1"] null (routing {two = 2;} {r = "two";});
            route = "r";
            name = "r_1";
          }
          {
            state = withCreds ["r_2"] null (multi {
              r = "three";
              s = "one";
            });
            route = "r";
            name = "r_2";
          }
          {
            state = withCreds [] ["r_0"] (multi {
              r = "three";
              s = "one";
            });
            route = "r";
            name = "r_0";
          }
        ]))
      (row "V14 rejects two routes that share a nono name"
        (textsOf (multi {
            r = "three";
            r_1 = "one";
          })
          == map (route: "V14: credentialRoutes.${route} has the nono route name `r_1`, which is another route's too: nono 0.80.0 would send the token of one provider to the host of the other, and 0.84.0 refuses to start") ["r" "r_1"]))
      # nono names the address of each entry <NAME>_BASE_URL, in upper case.
      (row "V14 rejects names that differ only in case, among credentials, among routes and between the two"
        (lib.all (c:
          textsOf c.state
          == map (e: "V14: ${lib.elemAt e 0} shares the variable `${lib.elemAt e 1}` with `${lib.elemAt e 2}`: nono gives the sandbox only one of the addresses") c.want) [
          {
            state = withCreds ["Api" "api"] null (single {route = "one";});
            want = [
              ["customCredentials.Api" "API_BASE_URL" "api"]
              ["customCredentials.api" "API_BASE_URL" "Api"]
            ];
          }
          {
            state = withCreds ["GitHub"] ["github"] (single {route = "one";});
            want = [["customCredentials.GitHub" "GITHUB_BASE_URL" "github"]];
          }
          {
            state = withCreds [] ["github"] (single {GitHub = "one";});
            want = [["credentialRoutes.GitHub" "GITHUB_BASE_URL" "github"]];
          }
          {
            state = withCreds ["R_1"] null (multi {
              r = "three";
              s = "one";
            });
            want = [
              ["credentialRoutes.r" "R_1_BASE_URL" "R_1"]
              ["customCredentials.R_1" "R_1_BASE_URL" "r_1"]
            ];
          }
          {
            state = multi {
              a-b = "three";
              A-B_2 = "one";
            };
            want = [
              ["credentialRoutes.A-B_2" "A-B_2_BASE_URL" "a-b_2"]
              ["credentialRoutes.a-b" "A-B_2_BASE_URL" "A-B_2"]
            ];
          }
        ]))
      (expect "V14 sees the credentials of the resolved layers" ["V14: credentialRoutes.a"]
        (map (layer:
            resolved {
              defaults = {
                inherit (valid) credentialProviders;
                credentialRoutes = {a = {provider = "provider-1";};};
              };
              ${layer} = {customCredentials = {a = baseCred;};};
            })
          ["pack" "spec" "variant"]))
      # Which names an unknown provider would give a route is not known.
      (expect "V14 says nothing about a route whose provider is unknown" ["V12: credentialRoutes.a.provider"]
        [
          (withCreds ["a"] null (valid
            // {
              credentialProviders = {};
              credentialRoutes = {a = {provider = "missing";};};
            }))
        ])

      # V15: nono reads endpoint_rules only without an endpoint_policy.
      (accepts "V15 accepts endpointRules or an endpoint_policy" (map cred [
        {endpointRules = [baseRule];}
        {
          endpointRules = [baseRule];
          extraConfig = {endpoint_policy = null;};
        }
        {
          endpointRules = [];
          extraConfig = {endpoint_policy = {default = {decision = "deny";};};};
        }
      ]))
      (row "V15 rejects endpointRules next to an endpoint_policy, whatever it says"
        (lib.all (policy:
          textsOf (cred {
            endpointRules = [baseRule];
            extraConfig = {endpoint_policy = policy;};
          })
          == ["V15: customCredentials.a.endpointRules is ignored by nono next to extraConfig.endpoint_policy: write the rules into its allow list"]) [
          {}
          {default = {decision = "allow";};}
          {default = {decision = "deny";};}
        ]))

      # V16: nono captures a token on the HTTPS way only, and gives every API host and every
      # upstream an address that is another way.
      (let
        shared = "is the origin of a token endpoint too: ${gap}; an API and a token endpoint on one origin are not supported for now";
        # `token` is the second endpoint of a second provider, `api` the second API host of
        # the first, `upstream` the one of an inactive credential.
        state = {
          token ? "https://token.example",
          api ? "https://api2.example",
          upstream ? "https://up.example",
        }:
          valid
          // {
            customCredentials = {
              a = baseCred;
              b =
                baseCred
                // {
                  inherit upstream;
                  activate = false;
                };
            };
            credentialProviders = {
              p = baseProvider // {apiHosts = ["https://api.example" api];};
              q =
                otherProvider
                // {
                  tokenEndpoints = otherProvider.tokenEndpoints ++ [(baseEndpoint // {host = token;})];
                  apiHosts = ["https://api3.example"];
                };
            };
            credentialRoutes = {
              p = {provider = "p";};
              q = {provider = "q";};
            };
          };
        # Spellings of one origin.
        same = [
          ["https://token.example" "https://token.example"]
          ["https://token.example" "https://TOKEN.Example:443"]
          ["https://token.example:0443" "https://token.example"]
          ["https://token.example:8443" "https://token.example:08443"]
          ["https://localhost" "https://localhost:443"]
        ];
        different = [
          ["https://token.example" "https://token.example:8443"]
          ["https://token.example:443" "https://token.example:4443"]
          ["https://token.example" "https://api.token.example"]
        ];
        first = lib.head;
        second = lib.last;
      in
        row "V16 rejects a token endpoint, of any provider, on the origin of an API host or of an upstream, active or not"
        (textsOf (state {})
          == []
          && lib.all (pair:
            textsOf (state {
              token = first pair;
              api = second pair;
            })
            == ["V16: credentialProviders.p.apiHosts[1] ${shared}"]
            && lib.all (path:
              textsOf (state {
                token = first pair;
                upstream = second pair + path;
              })
              == ["V16: customCredentials.b.upstream ${shared}"]) ["" "/" "/v1/a:1"])
          same
          && lib.all (pair:
            textsOf (state {
              token = first pair;
              api = second pair;
              upstream = second pair + "/v1:443";
            })
            == [])
          different
          # A loopback upstream over http is another origin.
          && textsOf (state {
            token = "https://localhost";
            upstream = "http://localhost:443/v1";
          })
          == []))
      (expect "V16 also sees the endpoint of the provider itself" ["V16: credentialProviders.provider-1.apiHosts[0]"]
        [(endpoint {host = "https://api.example";} // {customCredentials = {};})])
      (let
        builtin = import (helpers.module + "/nono-services.nix");
        # `credentials` next to a token endpoint on `host`; `custom` names custom credentials.
        state = host: credentials: custom:
          endpoint {inherit host;}
          // {
            inherit credentials;
            customCredentials = lib.genAttrs custom (_: baseCred // {activate = false;});
          };
        error = name: "V16: credentials activates nono's built-in service `${name}`, whose origin is the one of a token endpoint too: ${gap}; an API and a token endpoint on one origin are not supported for now";
      in
        row "V16 rejects a token endpoint on the origin of an active built-in service that no custom credential replaces"
        (textsOf (state "https://GitLab.com:443" ["github" "gitlab"] [])
          == [(error "gitlab")]
          && builtin != {}
          && lib.all (name:
            textsOf (state builtin.${name} [name] [])
            == [(error name)]
            # nono prefers the custom credential of the name, whose upstream is elsewhere.
            && textsOf (state builtin.${name} [name] [name]) == [])
          (lib.attrNames builtin)
          && lib.all (s: textsOf s == []) [
            # Not active, inherited, cleared, or another service.
            (state "https://gitlab.com" null [])
            (state "https://gitlab.com" [] [])
            (state "https://gitlab.com" ["github"] [])
            (state "https://gitlab.com:8443" ["gitlab"] [])
            # A name of the extended profile, which the module cannot judge.
            (state "https://gitlab.com" ["pack-service"] [])
          ]))
      (expect "V16 judges a custom credential with the name of a built-in service by its own upstream" ["V16: customCredentials.gitlab.upstream"]
        [
          (valid
            // {
              credentials = ["gitlab"];
              customCredentials = {gitlab = baseCred // {upstream = "https://auth.example/v1";};};
            })
        ])
      (expect "V16 sees the credentials and the providers of the resolved layers" ["V16: customCredentials.b.upstream"]
        (map (layer:
            resolved {
              defaults = {
                credentialProviders = {provider-1 = baseProvider;};
                credentialRoutes = {r = {provider = "provider-1";};};
              };
              ${layer} = {customCredentials = {b = baseCred // {upstream = "https://auth.example/v1";};};};
            })
          ["pack" "spec" "variant"]))

      # The values of a flag in the `nonoArgs` of an alias, as the shell of the alias and
      # nono read them.
      (row "flags: every spelling nono takes gives the value, in order"
        (lib.all (c: flagValues "--credential" c.args == c.want) [
          {
            args = [];
            want = [];
          }
          {
            args = ["--allow-cwd" "--credential" "github" "--credential=gitlab" "--allow-gpu"];
            want = ["github" "gitlab"];
          }
          # The alias joins its arguments with spaces, so one string can be several words,
          # and the quotes are the shell's.
          {
            args = ["--allow-cwd --credential  github" "--credential=gitlab\n--credential" "openai"];
            want = ["github" "gitlab" "openai"];
          }
          {
            args = ["--credential" "\"github\"" "--credential='gitlab'" "\"--credential=openai\"" "--credential=\"gem\"ini"];
            want = ["github" "gitlab" "openai" "gemini"];
          }
          # A quoted space does not end a word.
          {
            args = ["--allow" "\"$HOME/a --credential github\"" "--credential=a\" \"b"];
            want = ["a b"];
          }
          # The shell removes a backslash, and an escaped quote begins no string.
          {
            args = ["--credential" "git\\hub" "--credential \\\n gitlab"];
            want = ["github" "gitlab"];
          }
          {
            args = ["--session-name" "a\\\"b" "--credential" "github" "--read" "\\\""];
            want = ["github"];
          }
          {
            args = ["--session-name" "\"a\\\\\"" "--credential" "github" "--read" "\"b\""];
            want = ["github"];
          }
          # nono has no list form: a comma is a part of the value.
          {
            args = ["--credential" "github,gitlab"];
            want = ["github,gitlab"];
          }
          # Other flags, a value without its flag and a flag without its value.
          {
            args = ["--credentials" "a" "--env-credential" "b" "--no--credential=c" "github" "--credential"];
            want = [];
          }
          {
            args = ["--credential="];
            want = [""];
          }
        ]))
      (row "flags: a value the shell expands stays as it is written"
        (flagValues "--credential" ["--credential" "$NAME" "--credential=\"$(name a)\"" "--credential" "`name`"] == ["$NAME" "$(name a)" "`name`"]))
      (row "flags: the values carry no reference to a store path among the arguments"
        (let
          values = flagValues "--credential" ["--read" "${builtins.toFile "law-test" ""}" "--credential" "github"];
        in
          values
          == ["github"]
          && !(lib.any builtins.hasContext values)
          # A single argument, in which nothing separates words.
          && !(lib.any builtins.hasContext (flagValues "--credential" ["--credential=${builtins.toFile "law-test" ""}"]))))
    ])
    ++ (let
      flagged = state: nonoArgs: state // {inherit nonoArgs;};
      github = flagged (routing {one = 1;} {github = "one";});
      onHost = host: flagged (endpoint {inherit host;} // {customCredentials = {};});
    in [
      # V14 and V16 on the flags of the aliases that run the profile.
      (row "V14 counts a credential of `--credential` as an active one, and names the flag"
        (lib.all (args:
          textsOf (github args)
          == ["V14: credentialRoutes.github has the nono route name `github`, which `--credential github` in nonoArgs activates as a credential too: nono 0.80.0 would send the secret of that credential to the provider's host, and 0.84.0 refuses to start; rename the route or drop the flag"]) [
          ["--credential" "github"]
          ["--allow-cwd" "--credential=gitlab" "--credential=github" "--credential=github"]
        ]))
      (row "V14 names the option, not the flag, when the options hold the name too"
        (lib.all (options: let
          alone = textsOf (github [] // options);
        in
          alone != [] && textsOf (github ["--credential" "github"] // options) == alone) [
          {credentials = ["github"];}
          {customCredentials = {github = baseCred // {activate = false;};};}
        ]))
      (row "V14 sees names of `--credential` that differ only in case"
        (textsOf (flagged (routing {one = 1;} {GitHub = "one";}) ["--credential" "github"])
          == ["V14: credentialRoutes.GitHub shares the variable `GITHUB_BASE_URL` with `github` (of `--credential github` in nonoArgs): nono gives the sandbox only one of the addresses"]
          && textsOf (flagged (credNamed "GitHub") ["--credential" "github"])
          == ["V14: customCredentials.GitHub shares the variable `GITHUB_BASE_URL` with `github` (of `--credential github` in nonoArgs): nono gives the sandbox only one of the addresses"]))
      (accepts "V14 accepts a flag that meets no name, and one it cannot judge" (
        map github [
          ["--credential" "gitlab"]
          ["--credential" "$github"]
          ["--credential" "\"$(echo github)\""]
          ["--credential" "github,gitlab"]
          ["--allow-endpoint" "github:GET:/x"]
        ]
        # The active custom credential of the same name.
        ++ [(flagged valid ["--credential" "a"]) (flagged (credNamed "github") ["--credential" "github"])]
      ))
      (row "V16 rejects a built-in service that `--credential` activates on the origin of a token endpoint, and names the flag"
        (textsOf (onHost "https://gitlab.com" ["--credential" "github" "--credential" "gitlab"])
          == ["V16: nonoArgs activates, with `--credential gitlab`, nono's built-in service of that name, whose origin is the one of a token endpoint too: ${gap}; an API and a token endpoint on one origin are not supported for now, so drop the flag"]
          # Once, by the option, when both activate it.
          && textsOf (onHost "https://gitlab.com" ["--credential" "gitlab"] // {credentials = ["gitlab"];})
          == textsOf (onHost "https://gitlab.com" [] // {credentials = ["gitlab"];})))
      (accepts "V16 accepts a `--credential` elsewhere, one a custom credential replaces, and one it cannot judge" [
        (onHost "https://gitlab.com" ["--credential" "github"])
        (onHost "https://gitlab.com:8443" ["--credential" "gitlab"])
        (onHost "https://gitlab.com" ["--credential" "gitlab"] // {customCredentials = {gitlab = baseCred;};})
        (onHost "https://gitlab.com" ["--credential" "$SERVICE"])
      ])
      # nono makes an address for a URL with a path, on https and port 443 of its host,
      # whatever scheme and port the URL has.
      (let
        error = host: "V16: nonoArgs has `--allow-domain` with a path on `${host}`, the origin of a token endpoint too: ${gap}; allow the host without a path, by `allowDomain` or by the flag, which gives up the path limit";
      in
        row "V16 rejects `--allow-domain` with a path on the origin of a token endpoint, and names the flag"
        (lib.all (value:
            lib.all (args: textsOf (onHost "https://github.com" args) == [(error "github.com")])
            [["--allow-domain" value] ["--allow-domain=${value}" "--allow-domain" "\"${value}\""]]) [
            "https://github.com/login/oauth/access_token"
            "https://github.com/my-org/**"
            "https://github.com/$ORG/**"
            "HTTPS://GitHub.com/x"
            "http://github.com:8080/x"
            "https://github.com:8443/x"
            "https://github.com./x"
            "https:github.com/x"
            "https://github.com/x?y#z"
          ]
          # Userinfo, which the message does not repeat.
          && textsOf (onHost "https://auth.example" ["--allow-domain" ("https://" + "u:p@auth.example/x")]) == [(error "auth.example")]))
      (accepts "V16 accepts an `--allow-domain` that gives no address on the origin of a token endpoint" (
        map (value: onHost "https://github.com" ["--allow-domain" value]) [
          # No path, so no address.
          "github.com"
          "github.com:443"
          "github.com/x"
          "*.github.com"
          "https://github.com"
          "https://github.com/"
          "https://github.com/?x=/y"
          "https://github.com?/x"
          "https://github.com#/x"
          # Another host.
          "https://api.github.com/x"
          "https://github.com.example/x"
          "https://a.example/github.com/x"
          "https://github.com@a.example/x"
          # Not known at evaluation.
          "$URL"
          "https://$HOST/x"
          "https://\"$HOST\"github.com/x"
        ]
        ++ [
          # Another flag, and a token endpoint on another port than 443.
          (onHost "https://github.com" ["--deny-domain" "https://github.com/x"])
          (onHost "https://github.com:8443" ["--allow-domain" "https://github.com:8443/x"])
          # nono takes localhost over http.
          (onHost "https://localhost" ["--allow-domain" "https://localhost/x"])
          # The API host of a provider is no token endpoint.
          (onHost "https://github.com" ["--allow-domain" "https://api.example/x"])
        ]
      ))
    ])
  )
