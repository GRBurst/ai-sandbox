# The other half of ./phantom-env.nix: the upstream really receives the real secret. The
# real nono (the pinned pkgs.nono) runs the module's own profiles through the module's own
# aliases, in a hermetic home, against two HTTPS servers on localhost that log every
# request. Wired by ./default.nix as phantom-swap.
#
# A session holds only phantom tokens, so a real secret in the log can only come from nono's
# swap. Every session is searched for the real secret and every log for the phantom.
#
# The cases `past-*` show what nono does behind the module's rules V13 and V16 and with a token
# in a JSON array. They pin nono's behaviour: a nono that changes it makes them red, and the
# rule and the README are then to be read again.
{
  pkgs,
  lib,
  home-manager,
}: let
  helpers = import ./module/lib.nix {inherit pkgs lib home-manager;};
  q = lib.escapeShellArg;

  # The profiles are text of the evaluation, the servers' ports are known at run time only:
  # these two stand for them and are replaced in the profiles.
  apiPlaceholder = "localhost:10443";
  tokenPlaceholder = "localhost:10444";

  # The ways a client can take: its curl flags and the origin it calls. `$API_BASE_URL` is
  # nono's address for the credential `api`. An upstream on loopback empties the session's
  # NO_PROXY; for any other one it holds 127.0.0.1, so `base` calls that address directly.
  ways = {
    https = {
      flags = "";
      origin = "https://localhost:$1";
    };
    base = {
      flags = "--noproxy '*'";
      origin = "$API_BASE_URL";
    };
  };

  # One custom credential per row, from REAL_KEY: its inject options, the request the client
  # makes with `$PHANTOM_KEY`, and what the server must find `at` a jq path of the log entry.
  # `phantom` is the form of the client's token, by default 64 hex digits.
  secret = "real-api-key";
  modes = {
    swap-header = {
      request = ''-H "Authorization: Bearer $PHANTOM_KEY" "$origin/v1/models"'';
      at = ".headers.authorization";
      want = "Bearer ${secret}";
    };
    swap-format = {
      credential = {
        injectHeader = "x-api-key";
        credentialFormat = "key={}";
      };
      request = ''-H "x-api-key: $PHANTOM_KEY" "$origin/v1/models"'';
      at = ''.headers["x-api-key"]'';
      want = "key=${secret}";
    };
    swap-query = {
      credential = {
        injectMode = "query_param";
        queryParamName = "key";
      };
      request = ''"$origin/v1/models?key=$PHANTOM_KEY"'';
      at = ".url";
      want = "/v1/models?key=${secret}";
    };
    swap-path = {
      credential = {
        injectMode = "url_path";
        pathPattern = "/bot{}/";
      };
      request = ''"$origin/bot$PHANTOM_KEY/models"'';
      at = ".url";
      want = "/bot${secret}/models";
    };
    swap-basic = {
      secret = "user:${secret}";
      credential.injectMode = "basic_auth";
      request = ''-u "user:$PHANTOM_KEY" "$origin/v1/models"'';
      at = ".basic";
      want = "user:${secret}";
    };
    # A client such as pi looks at the start of the token to choose how it logs in.
    swap-phantom-format = {
      credential.extraConfig.phantom_format = "sk-ant-oat01-{}";
      phantom = "sk-ant-oat01-[0-9a-f]{64}";
      request = ''-H "Authorization: Bearer $PHANTOM_KEY" "$origin/v1/models"'';
      at = ".headers.authorization";
      want = "Bearer ${secret}";
    };
  };

  # What the token endpoint answers, by path, and the phantoms the client must see instead.
  tokens = {
    access_token = "real-access-token";
    refresh_token = "real-refresh-token";
  };
  answers = {
    "/oauth/token" = tokens;
    "/oauth/array".sessions = [{inherit (tokens) access_token;}];
  };

  curl = "${pkgs.curl}/bin/curl -sS --fail-with-body --max-time 20";
  jq = "${pkgs.jq}/bin/jq";
  # Each client is the command of a harness of its name; it first prints its environment
  # and its pid namespace.
  client = name: text:
    pkgs.writeShellScriptBin name ''
      ${pkgs.coreutils}/bin/env
      ${pkgs.coreutils}/bin/readlink /proc/self/ns/pid
      ${text}
    '';
  modeClient = name: row:
    client name (lib.concatStrings (lib.mapAttrsToList (way: w: ''
        origin=${w.origin}
        ${curl} ${w.flags} -H 'x-case: ${way}' ${row.request}
      '')
      ways));
  oauthClient = client "swap-oauth" ''
    login=$(${curl} -H 'x-case: login' -d grant_type=authorization_code "https://localhost:$2/oauth/token")
    printf 'login=%s\n' "$login"
    access=$(${jq} -r .access_token <<<"$login")
    refresh=$(${jq} -r .refresh_token <<<"$login")
    ${curl} -H 'x-case: call' -H "Authorization: Bearer $access" "https://localhost:$1/v1/models"
    ${curl} -H 'x-case: refresh' -d grant_type=refresh_token -d "refresh_token=$refresh" "https://localhost:$2/oauth/token"
  '';

  # The status of a request nono is to refuse. `past-base-url` takes the way around the capture
  # that V16 closes; without `--noproxy`, curl sends the login that nono asks for there.
  status = "-o /dev/null -w '%{http_code}'";
  pastClients = lib.mapAttrsToList client {
    past-no-route = ''
      login=$(${curl} -H 'x-case: login' -d grant_type=authorization_code "https://localhost:$2/oauth/token")
      printf 'login=%s\n' "$login"
      access=$(${jq} -r .access_token <<<"$login")
      printf 'call=%s\n' "$(${curl} ${status} -H 'x-case: call' -H "Authorization: Bearer $access" "https://localhost:$1/v1/models")"
    '';
    past-array = ''
      ${curl} -w '\nlogin=%{http_code}\n' -H 'x-case: login' -d grant_type=authorization_code "https://localhost:$2/oauth/array" || true
    '';
    past-base-url = ''
      printf 'login=%s\n' "$(${curl} -H 'x-case: login' -d grant_type=authorization_code "$API_BASE_URL/oauth/token")"
    '';
  };

  harness = name: extra:
    {
      profileName = name;
      pack = "default";
      include = ["nix_runtime"];
    }
    // extra;
  oauthHarness = name: path: accessToken:
    harness name {
      credentialProviders.login = {
        tokenEndpoints = [
          {
            host = "https://${tokenPlaceholder}";
            inherit path;
            responseFields = [
              {
                path = accessToken;
                format = "sk-test-{}";
              }
              {path = "refresh_token";}
            ];
            requestBody = "form";
            requestNonceFields = ["refresh_token"];
          }
        ];
        apiHosts = ["https://${apiPlaceholder}"];
      };
      credentialRoutes.api.provider = "login";
    };
  fixture = helpers.aiFixtureWith {
    programs.aiSandbox = {
      package = pkgs.nono;
      harnesses =
        lib.mapAttrs (name: row:
          harness name {
            customCredentials.api =
              {
                upstream = "https://${apiPlaceholder}";
                credentialKey = "env://REAL_KEY";
                envVar = "PHANTOM_KEY";
              }
              // row.credential or {};
          })
        modes
        // {
          swap-oauth = oauthHarness "swap-oauth" "/oauth/token" "access_token";
          past-no-route = oauthHarness "past-no-route" "/oauth/token" "access_token";
          past-array = oauthHarness "past-array" "/oauth/array" "sessions.access_token";
          past-base-url = oauthHarness "past-base-url" "/oauth/token" "access_token";
        };
    };
  };
  inherit (fixture) config;
  names = lib.attrNames modes ++ ["swap-oauth" "past-no-route" "past-array" "past-base-url"];

  # What the module refuses (V13, V16), put into the profile it emits.
  pastEdits = {
    past-no-route = "del(.credential_routes)";
    past-base-url = ".credential_providers.login |= (.api_hosts = [.token_endpoints[0].host])";
  };

  # The two upstreams, on ports of the kernel's choice, printed once both listen. The log
  # entry is written before the answer, so it is there when the client is done. Basic logins
  # are decoded: base64 would hide a token from the search.
  upstream = pkgs.writeText "upstream.mjs" ''
    import { appendFileSync, readFileSync } from "node:fs";
    import { createServer } from "node:https";

    const tls = { key: readFileSync("leaf.key"), cert: readFileSync("leaf.pem") };
    const serve = (server, answers) =>
      new Promise((resolve) => {
        const s = createServer(tls, (req, res) => {
          let body = "";
          req.on("data", (chunk) => (body += chunk));
          req.on("end", () => {
            const basic = Object.values(req.headers)
              .filter((v) => /^basic /i.test(v))
              .map((v) => Buffer.from(v.slice(6), "base64").toString())
              .join();
            const entry = { server, url: req.url, headers: req.headers, basic, body };
            appendFileSync("requests", JSON.stringify(entry) + "\n");
            res.writeHead(200, { "content-type": "application/json" });
            res.end(JSON.stringify(answers[req.url] ?? {}));
          });
        });
        s.listen(0, "127.0.0.1", () => resolve(s.address().port));
      });
    console.log(await serve("api", {}), await serve("token", JSON.parse(process.argv[2])));
  '';
in
  pkgs.runCommand "phantom-swap" {
    nativeBuildInputs =
      [pkgs.nono pkgs.jq pkgs.openssl pkgs.nodejs-slim config.programs.aiSandbox.runPackage oauthClient]
      ++ pastClients
      ++ lib.mapAttrsToList modeClient modes;
  } ''
    # beside the home, not around it (./nono-why.nix): nono refuses a grant
    # ($TMPDIR, the project) that holds its own state.
    export HOME=$PWD/home XDG_CONFIG_HOME=$PWD/home/.config XDG_CACHE_HOME=$PWD/home/.cache TMPDIR=$PWD/tmp
    mkdir -p "$XDG_CONFIG_HOME/nono/profiles" "$TMPDIR" project
    fail=0
    red() {
      echo "phantom-swap: $*" >&2
      fail=1
    }

    # A CA of this build alone, and a certificate of it for localhost.
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -subj /CN=phantom-swap-ca -keyout ca.key -out ca.pem 2>openssl.err &&
      openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
        -subj /CN=localhost -addext subjectAltName=DNS:localhost -addext basicConstraints=critical,CA:FALSE \
        -CA ca.pem -CAkey ca.key -keyout leaf.key -out leaf.pem 2>>openssl.err || {
      echo "phantom-swap: no certificates: $(cat openssl.err)" >&2
      exit 1
    }

    exec 3< <(node ${upstream} ${q (builtins.toJSON answers)} 2>upstream.err)
    if ! read -r -t 60 -u 3 api token; then
      echo "phantom-swap: the upstream did not start: $(cat upstream.err)" >&2
      exit 1
    fi
    exec 3<&-
    ${lib.concatMapStrings (n: ''
        sed 's/${apiPlaceholder}/localhost:'"$api"'/g; s/${tokenPlaceholder}/localhost:'"$token"'/g' \
          <<<${q config.xdg.configFile."nono/profiles/${n}.json".text} >"$XDG_CONFIG_HOME/nono/profiles/${n}.json"
      '')
      names}
    ${lib.concatStrings (lib.mapAttrsToList (n: edit: ''
        jq ${q edit} "$XDG_CONFIG_HOME/nono/profiles/${n}.json" >edited.json
        mv edited.json "$XDG_CONFIG_HOME/nono/profiles/${n}.json"
      '')
      pastEdits)}

    # run CASE ALIAS SECRET: one session of the alias, with SECRET in nono's REAL_KEY. Leaves
    # what the session printed in `session` and what the servers received in `requests`. No
    # text is searched through a pipe: under pipefail an early exit of the reader can hide a match.
    run() {
      : >requests
      local rc=0
      session=$(cd project && REAL_KEY=$3 SSL_CERT_FILE=$NIX_BUILD_TOP/ca.pem timeout 120 \
        bash -c "$2 $api $token" 2>"$NIX_BUILD_TOP/session.err") || rc=$?
      session+=$(cat session.err)
      [ "$rc" = 0 ] || red "$1: the session ended with status $rc: $(cat session.err)"
    }
    # received CASE REQUEST SERVER AT WANT: exactly one request of that name arrived, at SERVER
    # (api or token), with WANT at AT.
    received() {
      local got
      got=$(jq -rs --arg name "$2" "map(select(.headers[\"x-case\"] == \$name) | .server + \" \" + ($4))
        | if length == 1 then .[0] else \"\(length) requests\" end" requests)
      [ "$got" = "$3 $5" ] || red "$1, request $2: the server and $4 are '$got', want '$3 $5'; stderr: $(cat session.err)"
    }
    # absent CASE SECRET: the session does not hold the real secret.
    absent() {
      [[ $session != *"$2"* ]] || red "$1: the session holds the real secret $2"
    }
    # phantom CASE TOKEN PATTERN: the client's token is a phantom, and it reached no server.
    phantom() {
      if [[ ! $2 =~ ^$3$ ]]; then
        red "$1: the client got no phantom token but '$2'; stderr: $(cat session.err)"
      elif [[ $(cat requests) == *"$2"* ]]; then
        red "$1: the phantom token reached a server: $(cat requests)"
      fi
    }
    # custom CASE ALIAS SECRET AT WANT [PATTERN]: one session of a custom credential, every way.
    custom() {
      run "$1" "$2" "$3"
      absent "$1" ${secret}
      phantom "$1" "$(sed -n 's/^PHANTOM_KEY=//p' <<<"$session")" "''${6:-[0-9a-f]{64\}}"
      for way in ${toString (lib.attrNames ways)}; do received "$1" "$way" api "$4" "$5"; done
    }

    ${lib.concatStrings (lib.mapAttrsToList (n: row: ''
        custom ${n} ${q config.home.shellAliases."${n}_nono"} ${q (row.secret or secret)} ${q row.at} ${q row.want} ${q (row.phantom or "")}
      '')
      modes)}

    # OAuth: the client never sees the tokens of the endpoint, the API and the endpoint get them back.
    run swap-oauth ${q config.home.shellAliases.swap-oauth_nono} unused
    login=$(sed -n 's/^login=//p' <<<"$session")
    absent swap-oauth ${tokens.access_token}
    absent swap-oauth ${tokens.refresh_token}
    phantom swap-oauth "$(jq -r .access_token <<<"$login")" 'sk-test-[0-9a-f]{64}'
    phantom swap-oauth "$(jq -r .refresh_token <<<"$login")" 'nono_[0-9a-f]{64}'
    received swap-oauth call api .headers.authorization ${q "Bearer ${tokens.access_token}"}
    received swap-oauth refresh token .body ${q "grant_type=refresh_token&refresh_token=${tokens.refresh_token}"}

    # printed CASE NAME WANT: the client printed WANT as NAME.
    printed() {
      local got
      got=$(sed -n "s/^$2=//p" <<<"$session")
      [ "$got" = "$3" ] || red "$1: $2 is '$got', want '$3'; stderr: $(cat session.err)"
    }

    # A provider without a route (V13): nono 0.84.0 captures its tokens, but has no way to use
    # them, so no call arrives. nono 0.80.0 gives the client the real tokens.
    run past-no-route ${q config.home.shellAliases.past-no-route_nono} unused
    absent past-no-route ${tokens.access_token}
    absent past-no-route ${tokens.refresh_token}
    phantom past-no-route "$(sed -n 's/^login=//p' <<<"$session" | jq -r .access_token)" 'sk-test-[0-9a-f]{64}'
    printed past-no-route call 502
    [[ $(cat requests) != */v1/models* ]] || red "past-no-route: the call reached a server: $(cat requests)"

    # An `access_token` inside a JSON array cannot be replaced: nono 0.84.0 refuses the whole
    # answer. nono 0.80.0 passes it on when the field is listed.
    run past-array ${q config.home.shellAliases.past-array_nono} unused
    absent past-array ${tokens.access_token}
    received past-array login token .url /oauth/array
    printed past-array login 502

    # An API host that is the token endpoint's too (V16): through nono's address for the route
    # the client gets the real token. Red here means that nono now captures it.
    run past-base-url ${q config.home.shellAliases.past-base-url_nono} unused
    received past-base-url login token .url /oauth/token
    printed past-base-url login ${q (builtins.toJSON tokens)}

    # A custom credential through the wrapper: the session has a pid namespace of its own.
    custom isolated ${q config.home.shellAliases.swap-header} ${secret} ${q modes.swap-header.at} ${q modes.swap-header.want}
    [[ $session == *"pid:["* && $session != *"$(readlink /proc/self/ns/pid)"* ]] ||
      red "isolated: the session did not run in the isolation: $session"

    [ "$fail" = 0 ] || exit 1
    touch $out
  ''
