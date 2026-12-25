# The real nono (the pinned pkgs.nono) on the profiles the module generates for
# synthetic harnesses, in a hermetic home (the ./nono-why.nix recipe): the three
# environment-filtering cases with `nono run` and `env`, the `env://` credentials with
# `nono run` too (nono starts its proxy and loads the secrets; no request is made, the
# build has no network), the OAuth provider with `nono run --dry-run`, and two
# profiles nono must refuse, edited past the module: a top-level `interactive` key, and one
# name for a credential and a route (V14). Wired by ./default.nix as phantom-env.
#
# The harnesses extend nono's built-in `default` with group `nix_runtime`
# and nothing else, so what a case shows is the module's own env/credential
# resolution and nothing a registry pack contributes. Only their profiles
# are written into the home; the harnesses' aliases and the default harnesses
# stay out of it.
{
  pkgs,
  lib,
  home-manager,
}: let
  helpers = import ./module/lib.nix {inherit pkgs lib home-manager;};
  q = lib.escapeShellArg;

  fixture = helpers.aiFixtureWith {
    programs.aiSandbox.harnesses = {
      # case 1: an explicit allow list plus a deny list plus a set var.
      phantom-allow = {
        profileName = "phantom-allow";
        pack = "default";
        include = ["nix_runtime"];
        allowVars = ["PATH" "HOME" "CANARY_ALLOWED" "PREFIX_*"];
        denyVars = ["*_SECRET"];
        setVars = {SANDBOX_MARK = "yes";};
      };
      # case 2: an allow-everything list, a deny blocklist matched
      # case-insensitively.
      phantom-deny = {
        profileName = "phantom-deny";
        pack = "default";
        include = ["nix_runtime"];
        allowVars = ["*"];
        denyVars = ["*_key" "*_token" "*_secret"];
        caseInsensitiveVars = true;
      };
      # case 3: a variable nono blocklists outright, listed or not.
      phantom-blocklist = {
        profileName = "phantom-blocklist";
        pack = "default";
        include = ["nix_runtime"];
        allowVars = ["*" "NODE_OPTIONS"];
      };
      # case 4: a custom credential from an env:// source, header mode
      # (the default), endpoint rules and an egress allowlist; `activate` (the
      # default) couples its key into network.credentials.
      phantom-custom = {
        profileName = "phantom-custom";
        pack = "default";
        include = ["nix_runtime"];
        allowDomain = ["api.example.com"];
        customCredentials.real = {
          upstream = "https://api.example.com/v1";
          credentialKey = "env://REAL_UPSTREAM_KEY";
          endpointRules = [
            {
              method = "POST";
              path = "/v1/chat/completions";
            }
          ];
        };
      };
      # case 5: an oauth_capture provider and a route upgrading from one
      # of its api hosts.
      phantom-oauth = {
        profileName = "phantom-oauth";
        pack = "default";
        include = ["nix_runtime"];
        credentialProviders.oauth = {
          tokenEndpoints = [
            {
              host = "https://auth.example.com";
              path = "/token";
              responseFields = [
                {
                  path = "access_token";
                  format = "sk-ant-oat01-{}";
                }
              ];
            }
          ];
          apiHosts = ["https://api.example.com"];
        };
        credentialRoutes.upgrade = {
          provider = "oauth";
          upgrades = [
            {
              origin = "https://api.example.com";
              path = "/v1/messages";
            }
          ];
        };
      };
      # case 6: env:// credentials whose phantom has another name, under an explicit empty
      # denyVars: one active, one inactive, and an OAuth client whose id and secret both
      # come from the environment (its token endpoint is a closed port).
      phantom-renamed = {
        profileName = "phantom-renamed";
        pack = "default";
        include = ["nix_runtime"];
        denyVars = [];
        customCredentials = {
          active = {
            upstream = "https://api.example.com";
            credentialKey = "env://REAL_UPSTREAM_KEY";
            envVar = "PHANTOM_KEY";
          };
          inactive = {
            activate = false;
            upstream = "https://inactive.example.com";
            credentialKey = "env://REAL_INACTIVE_KEY";
            envVar = "PHANTOM_INACTIVE_KEY";
          };
          client = {
            upstream = "https://client.example.com";
            extraConfig.auth = {
              token_url = "https://127.0.0.1:9/token";
              client_id = "env://REAL_CLIENT_ID";
              client_secret = "env://REAL_CLIENT_SECRET";
            };
          };
        };
      };
      # case 7: the phantom takes the name of its own source.
      phantom-same = {
        profileName = "phantom-same";
        pack = "default";
        include = ["nix_runtime"];
        customCredentials.active = {
          upstream = "https://api.example.com";
          credentialKey = "env://REAL_UPSTREAM_KEY";
          envVar = "REAL_UPSTREAM_KEY";
        };
      };
      # case 8: a built-in service of nono's; the module knows nothing of its secret, and
      # nono itself gives the phantom the name of the source.
      phantom-builtin = {
        profileName = "phantom-builtin";
        pack = "default";
        include = ["nix_runtime"];
        credentials = ["github"];
      };
      # case 9: aws_auth, for which nono signs with the keys of its own environment, under
      # an explicit empty denyVars.
      phantom-aws = {
        profileName = "phantom-aws";
        pack = "default";
        include = ["nix_runtime"];
        denyVars = [];
        customCredentials.s3 = {
          upstream = "https://s3.example.com";
          extraConfig.aws_auth = {
            region = "us-east-1";
            service = "s3";
          };
        };
      };
      # case 10: the same with dummies for a client that insists on keys.
      phantom-aws-dummy = {
        profileName = "phantom-aws-dummy";
        pack = "default";
        include = ["nix_runtime"];
        setVars = {
          AWS_ACCESS_KEY_ID = "dummy-id";
          AWS_SECRET_ACCESS_KEY = "dummy-key";
        };
        customCredentials.s3 = {
          upstream = "https://s3.example.com";
          extraConfig.aws_auth = {
            region = "us-east-1";
            service = "s3";
          };
        };
      };
      # case 11: a bw:// source; `bw` is `bwStub`.
      phantom-bw = {
        profileName = "phantom-bw";
        pack = "default";
        include = ["nix_runtime"];
        denyVars = [];
        customCredentials.vault = {
          upstream = "https://api.example.com";
          credentialKey = "bw://item-1";
          envVar = "PHANTOM_KEY";
        };
      };
      # case 12: case 7 with a phantom that looks like a token of the real service.
      phantom-format = {
        profileName = "phantom-format";
        pack = "default";
        include = ["nix_runtime"];
        customCredentials.active = {
          upstream = "https://api.example.com";
          credentialKey = "env://REAL_UPSTREAM_KEY";
          envVar = "REAL_UPSTREAM_KEY";
          extraConfig.phantom_format = "sk-ant-oat01-{}";
        };
      };
    };
  };

  # The Bitwarden CLI as nono calls it for a password: it answers only with the session in
  # its environment. In the store, because nono skips a PATH entry the sandbox may write to.
  bwStub = pkgs.writeShellScriptBin "bw" ''
    [ "$BW_SESSION" = ${secretMark} ] && [ "$*" = "get password -- item-1" ] && echo ${secretMark}
  '';

  # The emitted profiles, as the literal `.text` strings (no IFD).
  names = [
    "phantom-allow"
    "phantom-deny"
    "phantom-blocklist"
    "phantom-custom"
    "phantom-oauth"
    "phantom-renamed"
    "phantom-same"
    "phantom-builtin"
    "phantom-aws"
    "phantom-aws-dummy"
    "phantom-bw"
    "phantom-format"
  ];
  profileText = n: fixture.config.xdg.configFile."nono/profiles/${n}.json".text;

  envBin = "${pkgs.coreutils}/bin/env";
  trueBin = "${pkgs.coreutils}/bin/true";

  # No assertion reads the session through a pipe: the builder runs under pipefail,
  # where `grep -q` exiting at its first match can fail the writer and hide the match.
  #
  # One `nono run` case: the session environment must carry every whole line of
  # `keep` and carry no `strip` variable. A failing `nono run` fails the check
  # with its stderr; a wrong filtering outcome is collected into `fail`.
  # The session buffer is `session`, never `out`: nix exports `out` into every
  # builder, and reassigning an exported variable keeps it exported, so an
  # `out` buffer would leak the previous session's dump - its embedded lines -
  # into the next case's environment.
  envCase = name: profile: keep: strip: ''
    session=$(nono run --profile ${profile} -- ${envBin} 2>run-${name}.err) || {
      echo ${q "phantom-env: nono run --profile ${profile} failed: "}"$(cat run-${name}.err)" >&2
      exit 1
    }
    ${lib.concatMapStringsSep "\n" (kv: let
        var = lib.head (lib.splitString "=" kv);
      in ''
        grep -qxF ${q kv} <<<"$session" || {
          echo ${q "phantom-env: case ${name}: ${kv} did not reach the session of ${profile}: "}"$(grep "^${var}=" <<<"$session" || true)" >&2
          fail=1
        }
      '')
      keep}
    ${lib.concatMapStringsSep "\n" (var: ''
        if grep -q "^${var}=" <<<"$session"; then
          echo ${q "phantom-env: case ${name}: ${var} reached the session of ${profile} although it must be stripped"} >&2
          fail=1
        fi
      '')
      strip}
  '';

  # One `nono run` case with `env://` credentials that read `sources`: the session holds
  # their secrets under no name, no `strip` variable, and in each `phantoms` variable
  # nono's session token, 64 hex digits, which says that nono did load the secret.
  secretMark = "real-secret";
  credentialCase = name: profile: sources: phantoms: strip: ''
    session=$(${lib.concatMapStringsSep " " (var: "${var}=${secretMark}") sources} nono run --profile ${profile} -- ${envBin} 2>run-${name}.err) || {
      echo ${q "phantom-env: nono run --profile ${profile} failed: "}"$(cat run-${name}.err)" >&2
      exit 1
    }
    if grep -F ${secretMark} <<<"$session" >&2; then
      echo ${q "phantom-env: case ${name}: the session of ${profile} holds the secrets above"} >&2
      fail=1
    fi
    ${lib.concatMapStringsSep "\n" (var: ''
        grep -qxE '${var}=[0-9a-f]{64}' <<<"$session" || {
          echo ${q "phantom-env: case ${name}: ${var} of ${profile} is no phantom token: "}"$(grep "^${var}=" <<<"$session" || echo unset)" >&2
          fail=1
        }
      '')
      phantoms}
    ${lib.concatMapStringsSep "\n" (var: ''
        if grep -q "^${var}=" <<<"$session"; then
          echo ${q "phantom-env: case ${name}: ${var} reached the session of ${profile}"} >&2
          fail=1
        fi
      '')
      strip}
  '';

  # One `nono run --dry-run` case: the profile parses, validates and its
  # capabilities resolve, with the credential's environment variable exported.
  dryRunCase = name: profile: ''
    REAL_UPSTREAM_KEY=dummy-test-key nono run --dry-run --profile ${profile} -- ${trueBin} >dry-${name}.out 2>dry-${name}.err || {
      echo ${q "phantom-env: nono run --dry-run --profile ${profile} failed: "}"$(cat dry-${name}.err)" >&2
      exit 1
    }
  '';
in
  pkgs.runCommand "phantom-env" {nativeBuildInputs = [pkgs.nono pkgs.jq pkgs.coreutils bwStub];} ''
    # beside the home, not around it (./nono-why.nix): nono refuses a grant
    # ($TMPDIR) that holds its own state.
    export HOME=$PWD/home XDG_CONFIG_HOME=$PWD/home/.config XDG_CACHE_HOME=$PWD/home/.cache TMPDIR=$PWD/tmp
    mkdir -p "$XDG_CONFIG_HOME/nono/profiles" "$TMPDIR"
    ${lib.concatMapStrings (n: ''
        printf '%s' ${q (profileText n)} >"$XDG_CONFIG_HOME/nono/profiles/${n}.json"
      '')
      names}
    fail=0
    # The canaries every case sees; `dummy-test-key` stands in for the real
    # value the dry runs read from REAL_UPSTREAM_KEY.
    export CANARY_ALLOWED=yes CANARY_UNLISTED=yes CANARY_API_KEY=leak CANARY_SECRET_TOKEN=leak Api_Key=leak PREFIX_OK=yes PREFIX_SECRET=leak REAL_UPSTREAM_KEY=leak NODE_OPTIONS=--title=test
    ${envCase "1" "phantom-allow" ["CANARY_ALLOWED=yes" "PREFIX_OK=yes" "SANDBOX_MARK=yes"] ["CANARY_UNLISTED" "CANARY_API_KEY" "CANARY_SECRET_TOKEN" "PREFIX_SECRET" "REAL_UPSTREAM_KEY"]}
    ${envCase "2" "phantom-deny" ["CANARY_ALLOWED=yes" "CANARY_UNLISTED=yes"] ["CANARY_API_KEY" "CANARY_SECRET_TOKEN" "Api_Key" "PREFIX_SECRET" "REAL_UPSTREAM_KEY"]}
    ${envCase "3" "phantom-blocklist" ["CANARY_ALLOWED=yes"] ["NODE_OPTIONS"]}
    ${credentialCase "4" "phantom-custom" ["REAL_UPSTREAM_KEY"] [] ["REAL_UPSTREAM_KEY"]}
    ${dryRunCase "5" "phantom-oauth"}
    ${let
      sources = ["REAL_UPSTREAM_KEY" "REAL_INACTIVE_KEY" "REAL_CLIENT_ID" "REAL_CLIENT_SECRET"];
    in
      credentialCase "6" "phantom-renamed" sources ["PHANTOM_KEY"] (sources ++ ["PHANTOM_INACTIVE_KEY"])}
    ${credentialCase "7" "phantom-same" ["REAL_UPSTREAM_KEY"] ["REAL_UPSTREAM_KEY"] []}
    ${credentialCase "8" "phantom-builtin" ["GITHUB_TOKEN"] ["GITHUB_TOKEN"] []}
    ${let
      sources = ["AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "SECRET_ACCESS_KEY" "AWS_SESSION_TOKEN" "AWS_CONTAINER_AUTHORIZATION_TOKEN" "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI" "AWS_CONTAINER_CREDENTIALS_FULL_URI"];
    in ''
      ${credentialCase "9" "phantom-aws" sources [] sources}
      ${credentialCase "10" "phantom-aws-dummy" sources [] (lib.drop 2 sources)}
      for kv in AWS_ACCESS_KEY_ID=dummy-id AWS_SECRET_ACCESS_KEY=dummy-key; do
        grep -qxF "$kv" <<<"$session" || {
          echo "phantom-env: case 10: $kv did not reach the session of phantom-aws-dummy" >&2
          fail=1
        }
      done
    ''}
    ${credentialCase "11" "phantom-bw" ["BW_SESSION"] ["PHANTOM_KEY"] ["BW_SESSION"]}
    ${credentialCase "12" "phantom-format" ["REAL_UPSTREAM_KEY"] [] []}
    grep -qxE 'REAL_UPSTREAM_KEY=sk-ant-oat01-[0-9a-f]{64}' <<<"$session" || {
      echo "phantom-env: case 12: REAL_UPSTREAM_KEY of phantom-format has not the form asked for: $(grep '^REAL_UPSTREAM_KEY=' <<<"$session" || echo unset)" >&2
      fail=1
    }
    # The same custom-credential profile with a top-level `interactive` key the
    # jq plants: nono rejects the profile, so the dry run must fail and name
    # that key. The copy's file name avoids the word, so only the rejection says it.
    jq '.interactive = true' "$XDG_CONFIG_HOME/nono/profiles/phantom-custom.json" >"$XDG_CONFIG_HOME/nono/profiles/phantom-planted.json"
    if REAL_UPSTREAM_KEY=dummy-test-key nono run --dry-run --profile phantom-planted -- ${trueBin} >planted.out 2>planted.err; then
      echo "phantom-env: nono accepted a copy of the custom-credential profile with a top-level interactive key" >&2
      fail=1
    else
      cat planted.err >&2
      grep -qF 'unknown field `interactive`' planted.err || {
        echo "phantom-env: nono rejected the planted copy without naming the interactive key" >&2
        fail=1
      }
    fi
    # One name for a route and a credential (V14): nono 0.84.0 does not start. nono 0.80.0
    # starts, and sends the credential's secret to the provider's host.
    (
      cd "$XDG_CONFIG_HOME/nono/profiles"
      jq -s '.[1].network.custom_credentials.real as $c
        | .[0] | .network.custom_credentials.upgrade = $c | .network.credentials = ["upgrade"]' \
        phantom-oauth.json phantom-custom.json >phantom-equal.json
    )
    if REAL_UPSTREAM_KEY=dummy-test-key nono run --profile phantom-equal -- ${trueBin} >equal.out 2>equal.err; then
      echo "phantom-env: nono started with one name for a credential and a route" >&2
      fail=1
    else
      grep -qF "route 'upgrade' is configured more than once with different settings" equal.err || {
        echo "phantom-env: nono refused one name for a credential and a route for another reason: $(cat equal.err)" >&2
        fail=1
      }
    fi
    [ "$fail" = 0 ] || exit 1
    touch $out
  ''
