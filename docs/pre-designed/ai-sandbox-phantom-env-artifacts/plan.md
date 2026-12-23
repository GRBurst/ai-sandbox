# Implementation Plan: Phantom Tokens & Environment Filtering (`ai-sandbox`)

## 1. Pre-Flight Checks (Run Before Milestone M1)

1. Verify clean git status on a feature branch (never `main`/`master`) and confirm pinned `nono` version is `0.80.0`:
   `cat profiles/NONO_VERSION` → expected `0.80.0`.
2. Confirm current system string for capped single-check builds:
   `SYS=$(nix eval --raw --impure --expr builtins.currentSystem)`
3. Check existing `setVars` precedence assertions (`grep -rn "setVars" checks/ modules/`). If any existing check asserts `pack.setVars` overrides `spec.setVars`, trigger `amend_plan` (`interface-break` with failing `evidenceCommand`) before M4.T1.
4. **Nix flake visibility rule:** Local checks build via `git+file://$PWD`, which ignores untracked files. Stage every newly created file with `git add -N <path>` before running `nix build` or `nix eval`. Never run `nix flake check` locally.

---

## 2. File-Responsibility Map

| File | Action | Responsibility | Elevation |
| :--- | :--- | :--- | :--- |
| `modules/home-manager/profile-merge.nix` | Create | Pure single-pass 4-layer override, tombstone-attrset, and `activate`-coupled credential resolution | `elevated` (`security`) |
| `modules/home-manager/profile-validate.nix` | Create | Pure fail-closed `nono` `0.80.0` validators (`V1`, `V3`–`V12`) | `elevated` (`security`) |
| `modules/home-manager/credential-options.nix` | Create | Submodule types (`customCredentialType`, `credentialProviderType`, `credentialRouteType`) & option builders | `elevated` (`security`) |
| `modules/home-manager/grants.nix` | Modify | Add nullable override/tombstone options shared across harnesses, services, `packDefaults`, `variants` | `elevated` (`security`) |
| `modules/home-manager/profile-options.nix` | Modify | Remove duplicate `denyVars` (inherited via `grants.nix`) | `elevated` (`security`) |
| `modules/home-manager/options.nix` | Modify | Extend `programs.aiSandbox.profileDefaults` with env/network/credential defaults | `elevated` (`security`) |
| `modules/home-manager/profile.nix` | Modify | Emit `environment.*`, unified `network.*`, `credential_providers`, `credential_routes` | `elevated` (`security`) |
| `modules/home-manager/profiles.nix` | Modify | Wire single-pass 4-layer resolution, `v.x11` `denyVars` rule, and Home Manager `assertions` | `elevated` (`security`) |
| `checks/module/profile-laws.nix` | Create | Pure parameterized property/law suite for `profile-merge.nix` and `profile-validate.nix` | `standard` |
| `checks/module/profile-unit.nix` | Modify | Pure emitter invariant tests for `profile.nix` | `standard` |
| `checks/module/env-creds.nix` | Create | Home Manager fixture integration laws via `aiFixtureWith` | `standard` |
| `checks/module/default.nix` | Modify | Register `profile-laws` and `env-creds` checks | `standard` |
| `checks/phantom-env.nix` | Create | Hermetic pinned `pkgs.nono` `0.80.0` runtime env-isolation & `--dry-run` phantom-token invariants | `elevated` (`security`) |
| `checks/default.nix` | Modify | Register `phantom-env` check in disjoint `all` union | `elevated` (`ciGlobs` equivalent) |
| `checks/readme-options.nix` | Modify | Extend `optionLeaves` to recurse through `nullOr`, `listOf`, `attrsOf` submodules | `elevated` (test harness) |
| `README.md` | Modify | Document new options (`## Options`) and new check names (`## Outputs`) | `standard` |

---

## 3. Milestones & Harness-Mappable Tasks

> **Plan mutation policy:** Any mid-flight scope, interface, or budget change MUST use `amend_plan` against an open trigger (`non-whitelisted`, `interface-break` with failing `evidenceCommand`, `regression`, `over-budget`, or `remediation-failed`).
> **Note on `readme-sections` / `readme-options`:** New checks and options are registered across M1–M5; `readme-options` and `readme-sections` are verified as M5 finalization gates once `README.md` is synced.

### Milestone `M1` — Pure Merge & Validation Core + Algebraic Laws
* **goal:** Implement pure 4-layer merge/tombstone resolution and `nono` 0.80.0 fail-closed validators with parameterized law tests.
* **branch:** `task`
* **dependsOn:** `[]`
* **acceptance:**
  * `profile-merge.nix` exports `resolveOverride`, `resolveListOverride`, `mergeTombstoneAttrs`, `resolveCredentials`, `resolveLayerEnvCreds`.
  * `profile-validate.nix` exports `validateEnvCreds` covering rules `V1` and `V3`–`V12` (`V2` via `resolveCredentials`).
  * `checks.<sys>.profile-laws` fails on a counterexample first (Red), then passes all algebraic & fail-closed laws (Green).
  * `checks.<sys>.formatting` passes.

#### `M1.T1` — Pure 4-layer merge & credential activation resolver
* **goal:** Create `modules/home-manager/profile-merge.nix` implementing exact-override lists, tombstone attrsets, and `activate` coupling.
* **files:** `[]`
* **create:** `["modules/home-manager/profile-merge.nix"]`
* **forbidden:** `["profiles/**", "flake.lock", "render/**"]`
* **dependsOn:** `[]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 60, kind: "code" }`
* **implementation details:**
  * Export `{ lib }:` returning `{ resolveOverride, resolveListOverride, mergeTombstoneAttrs, resolveCredentials, resolveLayerEnvCreds }`.
  * `resolveOverride layers`: last non-null element of `layers`, or `null`.
  * `resolveListOverride layers`: `resolveOverride layers`, mapped through `lib.unique` when non-null.
  * `mergeTombstoneAttrs layers`: `lib.filterAttrs (_: v: v != null) (lib.foldl' (a: b: a // b) {} layers)`.
  * `resolveCredentials { credentials, customCredentials }`: implements `spec.md` §2.4 (returns `{ value, errors }`; error on `V2`).
  * `resolveLayerEnvCreds { defaults, pack ? {}, spec ? {}, variant ? null, cacheVars ? {}, x11 ? false }`: single-pass resolver for all 10 fields; removes `"DISPLAY"` from resolved `denyVars` iff `x11 && (variant == null || (variant.denyVars or null) == null)`.
* **check:** `git add -N modules/home-manager/profile-merge.nix && nix eval --no-eval-cache --impure --expr 'let lib = (builtins.getFlake ("git+file://" + toString ./.)).inputs.nixpkgs.lib; in (import ./modules/home-manager/profile-merge.nix {inherit lib;}).resolveOverride [1 null 2 null] == 2'`

#### `M1.T2` — Pure `nono` 0.80.0 fail-closed validators
* **goal:** Create `modules/home-manager/profile-validate.nix` implementing pure validators for `spec.md` rules `V1` and `V3`–`V12`.
* **files:** `[]`
* **create:** `["modules/home-manager/profile-validate.nix"]`
* **forbidden:** `["profiles/**", "flake.lock", "render/**"]`
* **dependsOn:** `[]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 90, kind: "code" }`
* **implementation details:**
  * Export `{ lib }:` returning `{ validateEnvCreds }`.
  * Implement exact predicates from `spec.md` §5 (`V1`, `V3`–`V12`): `isLoopbackHttp`, `isValidOrigin`, `isNonLoopbackIpLiteral`, `hasPlaceholder`, `requiresEnvVarUri`, and per-object managed-key collision lists (`V10`).
  * Prefix every returned error with `"ai-sandbox (${profileName}): "`.
* **check:** `git add -N modules/home-manager/profile-validate.nix && nix eval --no-eval-cache --impure --expr 'let lib=(builtins.getFlake ("git+file://"+toString ./.)).inputs.nixpkgs.lib; v=import ./modules/home-manager/profile-validate.nix {inherit lib;}; in v ? validateEnvCreds'`

#### `M1.T3` — Parameterized algebraic & fail-closed law test suite
* **goal:** Create `checks/module/profile-laws.nix` and wire `profile-laws` in `checks/module/default.nix` to test merge and validation invariants.
* **files:** `["checks/module/default.nix"]`
* **create:** `["checks/module/profile-laws.nix"]`
* **forbidden:** `["profiles/**", "flake.lock", "modules/**"]`
* **dependsOn:** `["M1.T1", "M1.T2"]`
* **elevation:** `standard`
* **estimate:** `{ lines: 90, kind: "code" }`
* **implementation details:**
  * Generate cartesian grids (`listSamples = [null [] ["A"] ["A" "B" "A"] ["B" "C"]]`) asserting:
    1. Right-biased `Maybe` identity (`[null x]`, `[x null]`).
    2. Exact-override absorption (`x != null => [a x] == unique x`, including `x == []`).
    3. Idempotence & uniqueness (`[x x] == [x]`, no duplicates).
    4. Tombstone map laws (`{ k = null; }` deletes `k`; right-bias on shared keys; idempotence).
    5. Activation coupling (`V2` error on `credentials = []` + `activate = true`; `null` + all `activate = false` → `null`; dedup merge with explicit list).
    6. Fail-closed witnesses for every rule `V1`–`V12` plus valid witness yielding `[]`.
* **checkCounterexample:** `Temporarily flip one rule assertion (e.g. V1 valid witness expects non-empty errors) and observe checks.<sys>.profile-laws fail before restoring.`
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && git add -N checks/module/profile-laws.nix && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.profile-laws"`

---

### Milestone `M2` — Pure Profile JSON Emitter & Emitter Laws
* **goal:** Extend `modules/home-manager/profile.nix` to serialize env filtering, unified `network`, and OAuth capture blocks with zero drift.
* **branch:** `task`
* **dependsOn:** `["M1"]`
* **acceptance:**
  * Minimal `emit base` remains byte-identical to existing pinned literal in `checks/module/profile-unit.nix`.
  * `network.listen_port` coexists with `network.credentials`, `network.allow_domain`, `network.deny_domain`, `network.custom_credentials`.
  * `checks.<sys>.profile-unit` and `checks.<sys>.formatting` pass.

#### `M2.T1` — Extend pure emitter `modules/home-manager/profile.nix`
* **goal:** Serialize `allow_vars`, `case_insensitive_vars`, unified `network.*`, `credential_providers`, and sorted `credential_routes` in `profile.nix`.
* **files:** `["modules/home-manager/profile.nix"]`
* **create:** `[]`
* **forbidden:** `["profiles/**", "flake.lock", "render/**"]`
* **dependsOn:** `["M1.T3"]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 90, kind: "code" }`
* **implementation details:**
  * Add defaulted args: `allowVars ? []`, `caseInsensitiveVars ? false`, `credentials ? null`, `allowDomain ? null`, `denyDomain ? null`, `customCredentials ? {}`, `credentialProviders ? {}`, `credentialRoutes ? {}`.
  * Update `environment`: emit `allow_vars` iff `allowVars != []`; emit `case_insensitive_vars = true` iff `caseInsensitiveVars`.
  * Replace standalone `listenPorts` block with unified `network` attrset combining `listen_port`, `credentials` (`!= null`), `allow_domain` (`!= null`), `deny_domain` (`!= null`), `custom_credentials` (strip `activate`, `null`s, empty lists, default `inject_mode = "header"`, merge `extraConfig`).
  * Emit top-level `credential_providers` iff non-empty, and `credential_routes` (`lib.mapAttrsToList` sorted by route name) iff non-empty.
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.profile-unit"`

#### `M2.T2` — Emitter invariant tests in `checks/module/profile-unit.nix`
* **goal:** Add property/law assertions to `checks/module/profile-unit.nix` verifying zero drift, `network` coexistence, key stripping, and sorting.
* **files:** `["checks/module/profile-unit.nix"]`
* **create:** `[]`
* **forbidden:** `["profiles/**", "modules/**"]`
* **dependsOn:** `["M2.T1"]`
* **elevation:** `standard`
* **estimate:** `{ lines: 85, kind: "code" }`
* **implementation details:**
  * Keep existing pinned literal assertion untouched (zero-drift proof).
  * Assert: `network` 5-key coexistence (`E1`); three-state `credentials` (`null` omitted, `[]` present, `["a"]` present); Nix-only key stripping (`activate`, `extraConfig`, `null` absent; `extraConfig` keys merged); `allow_vars`/`case_insensitive_vars` omission vs emission; sorted `credential_routes` order (`{ z = ...; a = ...; }` → `["a" "z"]`).
* **checkCounterexample:** `Temporarily assert network.listen_port is dropped when credentials is set and confirm checks.<sys>.profile-unit fails before restoring.`
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.profile-unit"`

---

### Milestone `M3` — Nix Option Submodules & Option Surface
* **goal:** Define typed submodules in `credential-options.nix` and expose options across `grants.nix`, `profile-options.nix`, and `options.nix`.
* **branch:** `task`
* **dependsOn:** `["M2"]`
* **acceptance:**
  * `credential-options.nix` defines exact `spec.md` §3.1–§3.3 submodules plus `mkDefaultEnvCredOptions` and `mkOverrideEnvCredOptions`.
  * `grants.nix`, `profile-options.nix`, and `options.nix` expose all new options with zero duplicate option declarations.
  * `checks.<sys>.fixtures`, `checks.<sys>.profiles`, and `checks.<sys>.formatting` pass.

#### `M3.T1` — Create `modules/home-manager/credential-options.nix`
* **goal:** Define reusable Nix submodule types and option constructors for env filtering, domains, and phantom credentials.
* **files:** `[]`
* **create:** `["modules/home-manager/credential-options.nix"]`
* **forbidden:** `["profiles/**", "flake.lock", "render/**"]`
* **dependsOn:** `["M2.T2"]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 95, kind: "code" }`
* **implementation details:**
  * Export `{ lib }:` returning `{ customCredentialType, credentialProviderType, credentialRouteType, mkDefaultEnvCredOptions, mkOverrideEnvCredOptions }`.
  * `mkDefaultEnvCredOptions`: `profileDefaults` defaults (`denyVars = ["WAYLAND_DISPLAY" "DISPLAY"]`, `allowVars = []`, `caseInsensitiveVars = false`, `setVars = {}` (`attrsOf str`), nullable lists `null`, attrsets `{}`).
  * `mkOverrideEnvCredOptions`: nullable override/tombstone options (`allowVars`/`denyVars`/`caseInsensitiveVars`/`credentials`/`allowDomain`/`denyDomain` default `null`; `setVars` `attrsOf (nullOr str)`; `customCredentials`/`credentialProviders`/`credentialRoutes` `attrsOf (nullOr <submodule>)`).
* **check:** `git add -N modules/home-manager/credential-options.nix && nix eval --no-eval-cache --impure --expr 'let lib=(builtins.getFlake ("git+file://"+toString ./.)).inputs.nixpkgs.lib; c=import ./modules/home-manager/credential-options.nix {inherit lib;}; in c ? mkDefaultEnvCredOptions'`

#### `M3.T2` — Wire override options into `grants.nix` and `profile-options.nix`
* **goal:** Expose nullable env/credential options via `grants.nix` and remove duplicate `denyVars` from `profile-options.nix`.
* **files:** `["modules/home-manager/grants.nix", "modules/home-manager/profile-options.nix"]`
* **create:** `[]`
* **forbidden:** `["profiles/**", "flake.lock"]`
* **dependsOn:** `["M3.T1"]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 30, kind: "code" }`
* **implementation details:**
  * In `grants.nix`: replace standalone `setVars` with `// (import ./credential-options.nix { inherit lib; }).mkOverrideEnvCredOptions`.
  * In `profile-options.nix`: remove the now-duplicated `denyVars` option (`profile-options.nix:20-24`).
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.fixtures"`

#### `M3.T3` — Extend `programs.aiSandbox.profileDefaults` in `options.nix`
* **goal:** Merge `mkDefaultEnvCredOptions` into `programs.aiSandbox.profileDefaults` in `modules/home-manager/options.nix`.
* **files:** `["modules/home-manager/options.nix"]`
* **create:** `[]`
* **forbidden:** `["profiles/**", "flake.lock"]`
* **dependsOn:** `["M3.T2"]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 20, kind: "code" }`
* **implementation details:**
  * Merge `(import ./credential-options.nix { inherit lib; }).mkDefaultEnvCredOptions` into `profileDefaults` (`options.nix:157-178`), keeping `deny`, `allow`, `read`, `readFile` unchanged.
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.profiles"`

---

### Milestone `M4` — Four-Layer Assembly & Home Manager Integration Laws
* **goal:** Wire single-pass 4-layer resolution and `assertions` into `profiles.nix` and verify Home Manager invariants via `env-creds`.
* **branch:** `task`
* **dependsOn:** `["M3"]`
* **acceptance:**
  * `profiles.nix` resolves all 4 layers in a single pass per emitted profile and exposes `validateEnvCreds` + `resolveCredentials` errors as HM `assertions`.
  * `checks.<sys>.env-creds` fails Red once on a counterexample, then passes Green.
  * `checks.<sys>.{profiles,render-profiles,harnesses,services,variants}` remain green with zero drift on `profiles/*.json`.

#### `M4.T1` — Wire single-pass 4-layer resolution & `assertions` in `profiles.nix`
* **goal:** Resolve env/credential layers in `profiles.nix` via `profile-merge.nix`, forward to `emitProfile`, and attach HM `assertions`.
* **files:** `["modules/home-manager/profiles.nix"]`
* **create:** `[]`
* **forbidden:** `["profiles/**", "flake.lock", "render/**"]`
* **dependsOn:** `["M3.T3"]`
* **elevation:** `elevated` (`t2: ["security"]`)
* **estimate:** `{ lines: 80, kind: "code" }`
* **implementation details:**
  * Update `harnessSpec` (`profiles.nix:118`) to inherit `allowVars`, `caseInsensitiveVars`, `credentials`, `allowDomain`, `denyDomain`, `customCredentials`, `credentialProviders`, `credentialRoutes`.
  * Call `resolveLayerEnvCreds` once per base profile (`variant = null`, `x11 = false`) and once per variant (`variant = v`, `x11 = v.x11`) using the raw `pack` and `spec` layers (never double-resolving already-flattened `baseProfileArgs`).
  * Forward resolved fields through `mkProfile` to `emitProfile`; collect `resolved.errors ++ validateEnvCreds { ... }` across all emitted profiles into `assertions = map (e: { assertion = false; message = e; }) allValidationErrors;` inside `lib.mkIf scfg.enable`.
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.profiles" "git+file://$PWD#checks.$SYS.render-profiles"`

#### `M4.T2` — Home Manager integration law suite (`checks/module/env-creds.nix`)
* **goal:** Create `checks/module/env-creds.nix` and register `env-creds` in `checks/module/default.nix` to test 4-layer HM resolution and assertions.
* **files:** `["checks/module/default.nix"]`
* **create:** `["checks/module/env-creds.nix"]`
* **forbidden:** `["profiles/**", "modules/**"]`
* **dependsOn:** `["M4.T1"]`
* **elevation:** `standard`
* **estimate:** `{ lines: 90, kind: "code" }`
* **implementation details:**
  * Using `aiFixtureWith`:
    1. Zero-drift law on `aiNoNvf` (none of the new JSON keys appear).
    2. 4-layer exact-override law (`profileDefaults` → `packDefaults` → `harnesses.pi` → `variants`, including `[]` clearing inherited `allowVars`/`denyVars`).
    3. GPU X11 invariant (`profileDefaults.denyVars` with extra secret glob removes only `"DISPLAY"` on `claude-local-gpu`; explicit `variants.claude_gpu.denyVars` emits verbatim).
    4. Tombstone law (`profileDefaults.customCredentials.shared` set to `null` on one harness removes both route and auto-activated `network.credentials` on that harness only).
    5. Assertion failure law (invalid `setVars.PATH`, `credentials = []` + `activate = true`, dangling `credentialRoutes.r.provider` each produce `!a.assertion` in `cfg.assertions`).
* **checkCounterexample:** `Temporarily expect a valid fixture to fail assertions and confirm checks.<sys>.env-creds fails before restoring.`
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && git add -N checks/module/env-creds.nix && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.env-creds"`

---

### Milestone `M5` — Hermetic `pkgs.nono` `0.80.0` Verification & Docs Sync
* **goal:** Verify runtime env filtering and `0.80.0` phantom-token schema acceptance under real `pkgs.nono`, and sync `readme-options` + `README.md`.
* **branch:** `task`
* **dependsOn:** `["M4"]`
* **acceptance:**
  * `checks.<sys>.phantom-env` fails Red once on a counterexample, then passes all 5 invariants against pinned `pkgs.nono` `0.80.0`.
  * `checks.<sys>.readme-options`, `checks.<sys>.readme-sections`, `checks.<sys>.formatting`, `checks.<sys>.leaks`, `checks.<sys>.claude-why`, `checks.<sys>.opencode-why` all pass.

#### `M5.T1` — Hermetic `pkgs.nono` `0.80.0` check (`checks/phantom-env.nix`)
* **goal:** Create `checks/phantom-env.nix` and register `phantom-env` in `checks/default.nix` to prove env isolation and `--dry-run` schema validity.
* **files:** `["checks/default.nix"]`
* **create:** `["checks/phantom-env.nix"]`
* **forbidden:** `["profiles/**", "modules/**", "flake.lock"]`
* **dependsOn:** `["M4.T2"]`
* **elevation:** `elevated` (`t2: ["security"]`, touches `checks/default.nix`)
* **estimate:** `{ lines: 95, kind: "code" }`
* **implementation details:**
  * Evaluate synthetic HM fixtures extending `default` (zero pack-store/network dependency) and write generated JSON profiles to `$XDG_CONFIG_HOME/nono/profiles` with isolated `$HOME` and `TMPDIR=$PWD/tmp` (`checks/nono-why.nix:31`).
  * Export synthetic canaries (`CANARY_ALLOWED=ok`, `CANARY_UNLISTED=leak`, `CANARY_API_KEY=leak`, `CANARY_SECRET_TOKEN=leak`, `Api_Key=leak`, `PREFIX_OK=ok`, `PREFIX_SECRET=leak`, `REAL_UPSTREAM_KEY=dummy-test-key`, `NODE_OPTIONS=--title=test`) and verify with pinned `pkgs.nono` (`0.80.0`):
    1. Allowlist containment (`allowVars = ["PATH" "HOME" "CANARY_ALLOWED" "PREFIX_*"]`, `denyVars = ["*_SECRET"]`, `setVars = { SANDBOX_MARK = "yes"; }`): keeps `CANARY_ALLOWED`, `PREFIX_OK`, `SANDBOX_MARK`; strips `CANARY_UNLISTED`, `CANARY_API_KEY`, `CANARY_SECRET_TOKEN`, `PREFIX_SECRET`, `REAL_UPSTREAM_KEY`.
    2. Deny-dominates-allow + case-insensitive (`allowVars = ["*"]`, `denyVars = ["*_key" "*_token" "*_secret"]`, `caseInsensitiveVars = true`): keeps `CANARY_ALLOWED`, `CANARY_UNLISTED`; strips `CANARY_API_KEY`, `CANARY_SECRET_TOKEN`, `Api_Key`, `PREFIX_SECRET`, `REAL_UPSTREAM_KEY`.
    3. Hardcoded blocklist (`allowVars = ["*" "NODE_OPTIONS"]`): strips `NODE_OPTIONS`.
    4. Static `custom_credentials` (`env://REAL_UPSTREAM_KEY`, header + `endpoint_rules`) + `allowDomain` passes `nono run --dry-run --profile <p> -- ${pkgs.coreutils}/bin/true`.
    5. `oauth_capture` (`credential_providers` with `format = "sk-ant-oat01-{}"` + `credential_routes` + `upgrades`) passes `nono run --dry-run --profile <p> -- ${pkgs.coreutils}/bin/true`.
* **checkCounterexample:** `Temporarily remove *_SECRET from denyVars in case 1 and verify PREFIX_SECRET leaks and fails checks.<sys>.phantom-env before restoring.`
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && git add -N checks/phantom-env.nix && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.phantom-env"`

#### `M5.T2` — Support nested `nullOr`/`listOf`/`attrsOf` submodules in `checks/readme-options.nix`
* **goal:** Update `optionLeaves` in `checks/readme-options.nix` so nested submodule option types emit deterministic leaf paths instead of throwing.
* **files:** `["checks/readme-options.nix"]`
* **create:** `[]`
* **forbidden:** `["modules/**", "profiles/**"]`
* **dependsOn:** `["M5.T1"]`
* **elevation:** `elevated` (test harness)
* **estimate:** `{ lines: 25, kind: "code" }`
* **implementation details:**
  * Replace the 2-branch check (`readme-options.nix:32-42`) with a recursive `typeLeaves p loc t` helper:
    * `submodule` → `leaves p (t.getSubOptions loc)`
    * `nullOr` → `typeLeaves p loc t.nestedTypes.elemType`
    * `attrsOf` / `lazyAttrsOf` → if `elemType` has sub-options (directly or via `nullOr`/`listOf`), recurse with `p ++ ["<name>"]`; else leaf `[p]` (`attrsOf anything` such as `extraConfig` stays a single leaf)
    * `listOf` → if `elemType` has sub-options, recurse with `p ++ ["<item>"]`; else leaf `[p]`
    * Keep existing `throw` guard for unhandled types with non-empty `getSubOptions`.
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix eval --no-eval-cache "git+file://$PWD#checks.$SYS.readme-options.drvPath"`

#### `M5.T3` — Sync `README.md` options table & outputs check list + final verification
* **goal:** Document all new `programs.aiSandbox` options and register `profile-laws`, `env-creds`, and `phantom-env` in `README.md`.
* **files:** `["README.md"]`
* **create:** `[]`
* **forbidden:** `["modules/**", "profiles/**", "flake.lock"]`
* **dependsOn:** `["M5.T2"]`
* **elevation:** `standard`
* **estimate:** `{ lines: 70, kind: "code" }`
* **implementation details:**
  * Add grouped rows in `## Options` naming every new leaf option reported by `checks.<sys>.readme-options` (documenting override-without-union semantics, default `denyVars`, tombstone `null` behavior, and `allowDomain` vs `oauth_capture` caveat `E4`).
  * Add `profile-laws`, `env-creds`, and `phantom-env` to `## Outputs` → `- \`checks.<system>\``.
  * Verify final individual capped checks: `readme-options`, `readme-sections`, `formatting`, `leaks`, `profile-laws`, `profile-unit`, `env-creds`, `phantom-env`, `claude-why`, `opencode-why`, `render-profiles`, `boundary`.
* **check:** `SYS=$(nix eval --raw --impure --expr builtins.currentSystem) && timeout 120 nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.readme-options" "git+file://$PWD#checks.$SYS.readme-sections" "git+file://$PWD#checks.$SYS.formatting" "git+file://$PWD#checks.$SYS.leaks"`
