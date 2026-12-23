# Specification: Phantom Token Credential Proxying and Environment Filtering (`ai-sandbox`)

## 1. Overview & Scope

Add composable, typed Nix options to the `ai-sandbox` Home Manager module (`programs.aiSandbox`) for:

1. **Environment filtering:** configurable allowlists (`allowVars`), denylists (`denyVars`), case-insensitive glob matching (`caseInsensitiveVars`), and tombstone-capable static env injection (`setVars`).
2. **Proxy-side phantom tokens:** `network.credentials` activation, `network.custom_credentials` (supporting `env://`, `file://`, `op://`, `bw://`, `keyring://`, `apple-password://`, `cmd://`, and keystore names), and optional `network.allow_domain` / `network.deny_domain` egress filters.
3. **OAuth phantom-token capture:** top-level `credential_providers` (`type = "oauth_capture"`) and `credential_routes` binding providers to sandbox routes.

### Target Runtime & Compatibility

- **Pinned runtime:** `pkgs.nono` `0.80.0` (`profiles/NONO_VERSION:1`, `flake.lock:30`). All emitted JSON keys and validation rules conform strictly to `nono` `v0.80.0` `nono-profile.schema.json`.
- **Backward compatibility (zero drift):** When all new options remain at their defaults, every shipped profile JSON (`profiles/*.json`) MUST remain byte-identical to pre-change output. No `v0.81.0+`-only fields (e.g., `response_body`) are emitted.
- **Out of scope:** Container/NixOS host secret wiring outside `ai-sandbox`, `flake.lock` / `nono` upgrades, `env_credentials` (injects real secrets rather than phantom tokens), and baking new allowlists or credentials into shipped default profiles.

---

## 2. Configuration Model & Precedence Semantics

Options are resolved in a **single pass** across four layers, ordered from lowest to highest precedence:

1. `programs.aiSandbox.profileDefaults`
2. `programs.aiSandbox.packDefaults.<pack>`
3. `programs.aiSandbox.harnesses.<name>` or `programs.aiSandbox.services.<name>.profile`
4. `programs.aiSandbox.variants.<name>`

### 2.1 Override-Without-Union Law (Lists & Booleans)

For `allowVars`, `denyVars`, `caseInsensitiveVars`, `credentials`, `allowDomain`, and `denyDomain`:

- `null` means **inherit** the resolved value from the parent layer.
- Any non-null value (including `[]` or `false`) **replaces** the inherited value completely—never silently unions.
- Callers that want defaults plus additions compose explicitly in Nix (e.g., `config.programs.aiSandbox.profileDefaults.allowVars ++ ["MY_VAR"]`).
- Deduplication: resolved non-null lists are deduplicated preserving first occurrence (`lib.unique`).
- **GPU / X11 variant rule (`variants.<name>.x11 = true`):** When `variant.denyVars == null`, `"DISPLAY"` is removed from the inherited `denyVars` (preserving existing GPU twin behavior). When `variant.denyVars != null`, the explicit `variant.denyVars` is used verbatim without implicit mutation.

### 2.2 Tombstone-Map Law (Attrsets)

For `setVars`, `customCredentials`, `credentialProviders`, and `credentialRoutes`:

- Layers merge left-to-right (`lower // higher`), where layers 2–4 have value type `nullOr <T>`.
- Setting `<key> = null` at a higher layer **tombstones (deletes)** `<key>` inherited from lower layers; final output strips all `null` entries.
- **`setVars` layer order:** `sandboxCacheVars command` < `profileDefaults.setVars` < `packDefaults.<pack>.setVars` < `harness/service.setVars` < `variant.setVars`, followed by editor `XDG_RUNTIME_DIR` when `editor.enable` is true. _(Pre-flight verifies no existing check depends on `pack.setVars` overriding `spec.setVars`.)_

### 2.3 Option Types & Defaults

| Option                | `profileDefaults` Type (Default)               | Lower Layers (`grants.nix`) Type (Default)       | Emitted `nono` `0.80.0` JSON Path   | Emission Rule                                                                    |
| :-------------------- | :--------------------------------------------- | :----------------------------------------------- | :---------------------------------- | :------------------------------------------------------------------------------- |
| `allowVars`           | `listOf str` (`[]`)                            | `nullOr (listOf str)` (`null`)                   | `environment.allow_vars`            | Emit iff non-empty (`[]` and omitted are identical in `nono` `0.80.0`)           |
| `denyVars`            | `listOf str` (`["WAYLAND_DISPLAY" "DISPLAY"]`) | `nullOr (listOf str)` (`null`)                   | `environment.deny_vars`             | Emit iff non-empty                                                               |
| `caseInsensitiveVars` | `bool` (`false`)                               | `nullOr bool` (`null`)                           | `environment.case_insensitive_vars` | Emit iff `true`                                                                  |
| `setVars`             | `attrsOf str` (`{}`)                           | `attrsOf (nullOr str)` (`{}`)                    | `environment.set_vars`              | Emit iff non-empty after stripping `null` tombstones                             |
| `credentials`         | `nullOr (listOf str)` (`null`)                 | `nullOr (listOf str)` (`null`)                   | `network.credentials`               | Three-state + `activate` coupling (§2.4)                                         |
| `allowDomain`         | `nullOr (listOf str)` (`null`)                 | `nullOr (listOf str)` (`null`)                   | `network.allow_domain`              | Emit iff non-null (preserves explicit `[]`)                                      |
| `denyDomain`          | `nullOr (listOf str)` (`null`)                 | `nullOr (listOf str)` (`null`)                   | `network.deny_domain`               | Emit iff non-null (preserves explicit `[]`)                                      |
| `customCredentials`   | `attrsOf customCredentialType` (`{}`)          | `attrsOf (nullOr customCredentialType)` (`{}`)   | `network.custom_credentials`        | Emit iff non-empty after tombstones; strip Nix-only `activate` and `null` fields |
| `credentialProviders` | `attrsOf credentialProviderType` (`{}`)        | `attrsOf (nullOr credentialProviderType)` (`{}`) | `credential_providers`              | Emit iff non-empty after tombstones                                              |
| `credentialRoutes`    | `attrsOf credentialRouteType` (`{}`)           | `attrsOf (nullOr credentialRouteType)` (`{}`)    | `credential_routes`                 | Emit sorted array (`[{ name = k; ... }]`) iff non-empty after tombstones         |

### 2.4 Three-State `credentials` & `customCredentials.<name>.activate` Coupling

In `nono` `0.80.0`, `network.credentials` is three-state (`omitted` = inherit base pack, `[]` = clear inherited credentials, non-empty = activate routes and enter `ProxyOnly` network mode), and defining a `network.custom_credentials` entry does not activate it unless listed in `network.credentials`.

Let `activeCustom = lib.attrNames (lib.filterAttrs (_: c: c.activate) resolvedCustomCredentials)` (sorted lexicographically by `attrNames`). Given resolved `credentials`:

1. `credentials == []` and `activeCustom != []` → **Fail closed (validation error `V2`):** explicit empty clear contradicts active custom credentials (`activate = true`).
2. `credentials == []` and `activeCustom == []` → emit `network.credentials = []`.
3. `credentials == null` and `activeCustom == []` → **omit** `network.credentials`.
4. `credentials == null` and `activeCustom != []` → emit `network.credentials = activeCustom`.
5. `credentials` is non-empty `xs` → emit `network.credentials = lib.unique (xs ++ activeCustom)`.

---

## 3. Submodule Schemas & JSON Mapping (`nono` `v0.80.0`)

All submodules live in `modules/home-manager/credential-options.nix`. Optional `null` fields and empty default lists are omitted from emitted JSON. All target `nono` `0.80.0` objects have `additionalProperties: false`.

### 3.1 `customCredentialType` → `CustomCredentialDef`

| Nix Field          | Type (Default)                                                       | JSON Key            | Notes                                                                                                                                                        |
| :----------------- | :------------------------------------------------------------------- | :------------------ | :----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `activate`         | `bool` (`true`)                                                      | _(stripped)_        | Adds route key to `network.credentials` (§2.4)                                                                                                               |
| `upstream`         | `str` (required)                                                     | `upstream`          | `https://...` or loopback `http://` (`127.0.0.1`, `localhost`, `[::1]`)                                                                                      |
| `credentialKey`    | `nullOr str` (`null`)                                                | `credential_key`    | Keystore name or `env://`, `file://`, `op://`, `bw://`, `keyring://`, `apple-password://`, `cmd://`                                                          |
| `envVar`           | `nullOr str` (`null`)                                                | `env_var`           | Phantom token env var name                                                                                                                                   |
| `injectMode`       | `enum ["header" "url_path" "query_param" "basic_auth"]` (`"header"`) | `inject_mode`       | Omitted when `"header"` (`nono` default); emitted otherwise                                                                                                  |
| `injectHeader`     | `nullOr str` (`null`)                                                | `inject_header`     | Valid only when `injectMode == "header"`                                                                                                                     |
| `credentialFormat` | `nullOr str` (`null`)                                                | `credential_format` | Template containing `"{}"`                                                                                                                                   |
| `pathPattern`      | `nullOr str` (`null`)                                                | `path_pattern`      | Required when `injectMode == "url_path"`; contains `"{}"`                                                                                                    |
| `pathReplacement`  | `nullOr str` (`null`)                                                | `path_replacement`  | Valid only when `injectMode == "url_path"`                                                                                                                   |
| `queryParamName`   | `nullOr str` (`null`)                                                | `query_param_name`  | Required when `injectMode == "query_param"`                                                                                                                  |
| `endpointRules`    | `listOf endpointRuleType` (`[]`)                                     | `endpoint_rules`    | Items `{ method :: str; path :: str; }`; omit when `[]`                                                                                                      |
| `redeemPhantoms`   | `listOf str` (`[]`)                                                  | `redeem_phantoms`   | Omit when `[]`                                                                                                                                               |
| `extraConfig`      | `attrsOf anything` (`{}`)                                            | _(merged)_          | Pass-through for niche `0.80.0` keys (`auth`, `aws_auth`, `spiffe`, `endpoint_policy`, `rate_limit`, `proxy`, `tls_ca`, `tls_client_cert`, `tls_client_key`) |

### 3.2 `credentialProviderType` → `CredentialProviderDef`

| Nix Field           | Type (Default)                               | JSON Key            | Notes                                                                                                                                                                                                                                                                            |
| :------------------ | :------------------------------------------- | :------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `type`              | `enum ["oauth_capture"]` (`"oauth_capture"`) | `type`              | Always emitted                                                                                                                                                                                                                                                                   |
| `tokenEndpoints`    | `listOf tokenEndpointType` (required)        | `token_endpoints`   | Non-empty; item fields: `host` (`str`), `path` (`str`), `responseFields` (`listOf responseFieldType` → `response_fields`), `requestBody` (`nullOr (enum ["auto" "json" "form"])` → `request_body`), `requestNonceFields` (`listOf str` → `request_nonce_fields`, omit when `[]`) |
| `responseFieldType` | submodule                                    | _(item)_            | `path` (`str`), `kind` (`enum ["opaque" "jwt"]`, default `"opaque"`), `format` (`nullOr str`, default `null`)                                                                                                                                                                    |
| `apiHosts`          | `listOf str` (required)                      | `api_hosts`         | Non-empty list of URL origins (`https://host.example[:port]` or loopback `http://...`, no path)                                                                                                                                                                                  |
| `injectHeader`      | `nullOr str` (`null`)                        | `inject_header`     | Optional RFC 7230 header name                                                                                                                                                                                                                                                    |
| `credentialFormat`  | `nullOr str` (`null`)                        | `credential_format` | Optional template containing `"{}"`                                                                                                                                                                                                                                              |
| `extraConfig`       | `attrsOf anything` (`{}`)                    | _(merged)_          | Optional `credential_store`, `helpers`                                                                                                                                                                                                                                           |

### 3.3 `credentialRouteType` → `CredentialRouteDef`

Keyed by route name `<name>` in Nix; emitted as array element `{ name = "<name>"; ... }` sorted by `<name>`.

| Nix Field       | Type (Default)                  | JSON Key           | Notes                                                   |
| :-------------- | :------------------------------ | :----------------- | :------------------------------------------------------ |
| `provider`      | `str` (required)                | `provider`         | Must match a key in resolved `credentialProviders`      |
| `envVar`        | `nullOr str` (`null`)           | `env_var`          | Optional phantom env var                                |
| `baseUrlEnvVar` | `nullOr str` (`null`)           | `base_url_env_var` | Optional proxy base URL env var                         |
| `upgrades`      | `listOf upgradeRuleType` (`[]`) | `upgrades`         | Items `{ origin :: str; path :: str; }`; omit when `[]` |
| `extraConfig`   | `attrsOf anything` (`{}`)       | _(merged)_         | Optional `endpoint_policy`                              |

---

## 4. Pure Function Signatures & Interfaces

- **`modules/home-manager/profile-merge.nix` (`{ lib }:`):**
  - `resolveOverride :: [a | null] -> a | null` — last non-null element, or `null` if all are `null`.
  - `resolveListOverride :: [listOf a | null] -> listOf a | null` — `resolveOverride` followed by `lib.unique` when non-null.
  - `mergeTombstoneAttrs :: [attrsOf (a | null)] -> attrsOf a` — left-to-right `//`, then strips `null` values.
  - `resolveCredentials :: { credentials :: nullOr (listOf str), customCredentials :: attrsOf customCredential } -> { value :: nullOr (listOf str), errors :: listOf str }` — implements §2.4.
  - `resolveLayerEnvCreds :: { defaults, pack ? {}, spec ? {}, variant ? null, cacheVars ? {}, x11 ? false } -> { allowVars, denyVars, caseInsensitiveVars, setVars, credentials, allowDomain, denyDomain, customCredentials, credentialProviders, credentialRoutes, errors }` — single-pass 4-layer resolver.
- **`modules/home-manager/profile-validate.nix` (`{ lib }:`):**
  - `validateEnvCreds :: { profileName, setVars, customCredentials, credentialProviders, credentialRoutes } -> listOf str` — returns `[]` iff valid; otherwise error strings prefixed with `"ai-sandbox (${profileName}): "`.
- **`modules/home-manager/profile.nix` (`{ lib }:`):**
  - Extends argument set with optional defaults: `allowVars ? []`, `caseInsensitiveVars ? false`, `credentials ? null`, `allowDomain ? null`, `denyDomain ? null`, `customCredentials ? {}`, `credentialProviders ? {}`, `credentialRoutes ? {}`.
  - Combines `listenPorts`, `credentials`, `allowDomain`, `denyDomain`, and `customCredentials` into a single `network` object (omitted iff empty).

---

## 5. Edge-Case & Validation Matrix (Fail-Closed)

| ID  | Condition                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | Required Behavior                                                                                             |
| :-- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------ |
| V1  | `setVars` contains `"PATH"` or any key starting with `"NONO_"`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | Validation error (reserved by `nono` `0.80.0`)                                                                |
| V2  | `credentials == []` AND any resolved `customCredentials.<k>.activate == true`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | Validation error (explicit clear contradicts active route)                                                    |
| V3  | `customCredentials.<k>.upstream` does not match `^https://[^/]+` and is not loopback `^http://(127\.0\.0\.1\|localhost\|\[::1\])(:[0-9]+)?(/.*)?$`                                                                                                                                                                                                                                                                                                                                                                                                                                   | Validation error                                                                                              |
| V4  | `customCredentials.<k>.upstream` uses `https://` with a non-loopback IP literal host (`^https://([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\|\[[0-9a-fA-F:]+\])(:[0-9]+)?(/.*)?$` excluding `127.0.0.1` and `[::1]`)                                                                                                                                                                                                                                                                                                                                                                             | Validation error (no SNI for L7 TLS interception)                                                             |
| V5  | `customCredentials.<k>` has 0 auth sources (`credentialKey == null`, `redeemPhantoms == []`, and none of `auth`/`aws_auth`/`spiffe` in `extraConfig`) OR >1 mutually exclusive source (`credentialKey`, `auth`, `aws_auth`, `spiffe`). _(Note: `redeemPhantoms` standalone is accepted by `nono` Rust runtime per `CustomCredentialDef` description.)_                                                                                                                                                                                                                               | Validation error                                                                                              |
| V6  | `customCredentials.<k>.redeemPhantoms != []` combined with `extraConfig.aws_auth` or `extraConfig.spiffe`                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | Validation error                                                                                              |
| V7  | `customCredentials.<k>.credentialKey` starts with `op://`, `bw://`, `apple-password://`, `file://`, or `cmd://` AND (`envVar == null` or `envVar == ""`)                                                                                                                                                                                                                                                                                                                                                                                                                             | Validation error                                                                                              |
| V8  | `credentialFormat != null` (on custom credential or provider) and does not contain `"{}"`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | Validation error                                                                                              |
| V9  | `injectMode == "url_path"` and (`pathPattern == null` or missing `"{}"`), OR `injectMode == "query_param"` and (`queryParamName == null` or `""`), OR `injectHeader != null` when `injectMode != "header"`, OR `pathReplacement != null` when `injectMode != "url_path"`                                                                                                                                                                                                                                                                                                             | Validation error                                                                                              |
| V10 | `extraConfig` sets only one of `tls_client_cert` / `tls_client_key`; OR `extraConfig` contains `response_body` (`v0.81.0`-only); OR `extraConfig` collides with object-specific managed keys (customCredential: `upstream`, `credential_key`, `env_var`, `inject_mode`, `inject_header`, `credential_format`, `path_pattern`, `path_replacement`, `query_param_name`, `endpoint_rules`, `redeem_phantoms`, `activate`; provider: `type`, `token_endpoints`, `api_hosts`, `inject_header`, `credential_format`; route: `name`, `provider`, `env_var`, `base_url_env_var`, `upgrades`) | Validation error                                                                                              |
| V11 | `credentialProviders.<p>` has empty `tokenEndpoints` or empty `apiHosts`; OR any `apiHosts` / `tokenEndpoints.*.host` is not a bare URL origin (must match `^(https://[^/]+\|http://(127\.0\.0\.1\|localhost\|\[::1\])(:[0-9]+)?)$` with no path); OR endpoint `path` does not start with `"/"`; OR empty `responseFields`; OR field `path == ""`; OR `format != null` with `kind != "opaque"` or missing `"{}"`                                                                                                                                                                     | Validation error                                                                                              |
| V12 | `credentialRoutes.<r>.provider` does not exist in resolved `credentialProviders`; OR any `upgrades` entry has `origin` not in that provider's `apiHosts` or `path` not starting with `"/"`                                                                                                                                                                                                                                                                                                                                                                                           | Validation error                                                                                              |
| E1  | Service profile sets BOTH `listenPorts = [15435]` and `credentials = ["my_api"]`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | Both `network.listen_port` and `network.credentials` appear in the same `network` object                      |
| E2  | Host env sets `NODE_OPTIONS=--title=test` and profile sets `allowVars = ["*" "NODE_OPTIONS"]`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | `nono` `0.80.0` still strips `NODE_OPTIONS` (hardcoded dangerous blocklist)                                   |
| E3  | `allowVars = ["*"]` and `denyVars = ["*_KEY" "*_TOKEN" "*_SECRET"]`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | `nono` `0.80.0` strips matching secret vars while preserving non-secrets (`deny_vars` dominates `allow_vars`) |
| E4  | `allowDomain` entries with L7 endpoints can shadow `oauth_capture` routes in `nono` `0.80.0`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | Documented in `README.md`; plain hostname allowlists kept distinct from `credentialProviders`                 |

---

## 6. Acceptance Criteria

1. **AC-1 (Zero Drift):** All existing checks (`formatting`, `leaks`, `render-*`, `claude-why`, `opencode-why`, `profiles`, `fixtures`, `isolation`, `harnesses`, `services`, `variants`, `profile-unit`, `extends-shape`, `boundary`) pass with zero changes to shipped `profiles/*.json`.
2. **AC-2 (Algebraic Merge & Validation Laws):** `checks.<sys>.profile-laws` verifies monoid identity, exact-override absorption, tombstone deletion, idempotence, `activate` coupling, and every fail-closed rule `V1`–`V12` across parameterized grids.
3. **AC-3 (Emitter & Module Integration Laws):** `checks.<sys>.profile-unit` and `checks.<sys>.env-creds` verify `network` key coexistence (`E1`), Nix-only key stripping, single-pass 4-layer Home Manager resolution, GPU X11 `denyVars` interaction, and Nix `assertions` evaluation failures.
4. **AC-4 (Hermetic Runtime Invariants on Pinned `nono` `0.80.0`):** `checks.<sys>.phantom-env` runs real `pkgs.nono` (`0.80.0`) inside an isolated `$HOME` and proves:
   - Allowlist containment strips unlisted host/container env vars and `REAL_UPSTREAM_KEY` while preserving `setVars`.
   - Deny-dominates-allow strips `*_KEY`, `*_TOKEN`, `*_SECRET` under `allowVars = ["*"]`, and `caseInsensitiveVars = true` strips mixed-case matches (`Api_Key`).
   - Hardcoded dangerous vars (`NODE_OPTIONS`) stay stripped even under `allowVars = ["*" "NODE_OPTIONS"]`.
   - Generated profiles with `custom_credentials` (`env://REAL_UPSTREAM_KEY` + `endpoint_rules`) and `oauth_capture` (`credential_providers` + `credential_routes` with `format = "sk-ant-oat01-{}"` + `api_hosts`) pass `nono run --dry-run` under pinned `pkgs.nono` `0.80.0`.
5. **AC-5 (Docs & Schema Reflection):** `checks.<sys>.readme-options` traverses nested `nullOr`/`listOf`/`attrsOf` submodules without throwing, and both `readme-options` and `readme-sections` pass with `README.md` updated.
