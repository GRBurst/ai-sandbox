# Execution Instructions: Phantom Tokens & Environment Filtering (`ai-sandbox`)

Standalone operational guide for the routed coordinator/subagent harness.
* **Contract source of truth:** `spec.md`
* **Ordered tasks & exact commands:** `plan.md`

---

## 1. Coordinator Section

### 1.1 Winning Delegation Rule (Active Routed / Hybrid Profile)
* **Precedence:** For this run, the active routed coordinator profile governs over global `AGENTS.md`: the coordinator owns planning, branching, dispatch, reviews, and merges; delegated children execute `scout`, `lookup`, `mechanical`, `implement`, and `debug-design` work; `review` and `plan` route to stronger/cloud reviewers.
* **Context hygiene:** Leave `model` and `thinkingLevel` unset on task cards so the router places them. Never switch the coordinator's model mid-session. Fold coordinator context around ~35% (~98k soft / ~205k fold) without relying on compaction. Cap parallel tool calls at 8 per turn. Delete repo-local scratch files when done.

### 1.2 Harness Tools & Required Card Shape
* **Lifecycle & git (harness-owned):** `plan_request`, `amend_plan`, `start_branch`, `split`, `request_merge`, `task_verdict(name, verdict: "accepted"|"partial"|"rejected", note?)`, `set_subagent_model(name, model?, thinkingLevel?)`, `send_message`, `list_subagents`, `subagent_history`, `pause_subagents`, `resume_subagents`, `kill_subagents`. Defer worktree creation, location, and post-merge cleanup (`removeAfterMerge: true`) to `start_branch` and `request_merge`.
* **Dispatch (`spawn_subagent(name, systemPrompt, message, task?, model?, thinkingLevel?)`):**
  * `message` MUST state: goal/why, done-criteria + required fresh command output, constraints (`forbidden[]`, no-upgrade, no `nix flake check`), autonomous decisions allowed, exact context paths (`spec.md` section + touched files), and whether backbrief may be skipped (allowed ONLY when `t0.specified === true` and delegation nudge is active).
  * `task` card MUST set:
    * `kind`: `scout|lookup|mechanical|implement|debug-design|review|plan`
    * `files`: exact `files[]` + `create[]` from `plan.md`
    * `acceptance`: concrete assertions copied from `plan.md` / `spec.md`
    * `t0`: `{ bounded, specified, verifiable, lowRisk, small, linear }` (code can lower `t0` claims, never raise them; security-sensitive module tasks set `lowRisk: false`)
    * `t2`: include `"security"` on all `elevated` tasks in `plan.md` (`M1.T1`, `M1.T2`, `M2.T1`, `M3.T1`–`M3.T3`, `M4.T1`, `M5.T1`, `M5.T2`)
    * `check`: exact `plan.md` command (<=300 chars)
    * `skills`: pass verified local catalog names ONLY via card field (never paste skill text; never repeat auto-pinned `systematic-debugging`, `code-reviewer`, or `tdd-implementation-planner`). Recommended for implementer cards: `["test-driven-development", "verification-before-completion", "nono-sandbox"]` (add `"karpathy-guidelines"` for non-trivial module edits).

### 1.3 Execution Order, Elevation & Review Loops
1. Run `plan.md` §1 Pre-Flight (`profiles/NONO_VERSION` == `0.80.0`, `setVars` test check). If a conflict arises, call `amend_plan` (`interface-break` with failing `evidenceCommand`) before starting M1.
2. Execute milestones strictly in dependency order (`M1` → `M2` → `M3` → `M4` → `M5`), one `start_branch` per task (`branch: "task"`), keeping every diff <=150 lines and <=6 files.
3. **Per-task review:** Dispatch one fresh read-only reviewer (`kind: "review"`) per merged task leaf—never reuse the author session. Supply only the **bounded triad payload**: task goal, fresh `check` (and Red `checkCounterexample`) output, and `git diff --stat` + diff.
   * **Elevation rule:** Never batch `elevated` tasks. Route each `elevated` task to a stronger reviewer plus an orthogonal deterministic `nix build` check (never a second identical LLM).
   * **Round cap:** Max 2 review rounds per leaf; re-reviews receive only the incremental diff.
4. **Final holistic review:** After M5 completes, dispatch one separate fresh reviewer with **only the overall goal, `spec.md`, `plan.md`, and final `git diff --stat` / final check logs**—never pass per-task reviewer conclusions.
5. **Escalation ladder:** Circuit breaker or failed check → 1 retry with `attemptOf` + `failure` (or `set_subagent_model` to higher effort) → `split` first → 1 bounded corrective card → hand off one tier up → stop and report. Always call `task_verdict` before `kill_subagents`.

---

## 2. Implementer Section

### 2.1 Execution Rules
* Work inline within your assigned `files[]` and `create[]`; do not spawn subagents unless explicitly briefed.
* If your task exceeds ~100 lines or 3 files, call `submit_split` rather than forcing an oversized diff.
* Escalate open questions, schema mismatches, or blockers upward via `send_message` and stop (parent stands in on approval gates).
* **Circuit breakers (stop immediately and report):**
  * **3** consecutive failures on the same test/check.
  * **2** failed diff/edit applications.
  * **2** verification gate failures.

### 2.2 Hard Stops, Git & Sandbox Guardrails
* **Strict no-upgrade policy:** Target pinned `pkgs.nono` `0.80.0` (`profiles/NONO_VERSION:1`) ONLY. Never test against host `/etc/profiles/.../bin/nono` (`0.83.0`), never edit `flake.lock` or `profiles/NONO_VERSION`, and never emit `v0.81.0+` keys (e.g., `response_body`). Unsupported schema/API behavior = stop and report.
* **Rendered & public-contract guardrails:** Never hand-edit `profiles/`, `shell/`, `services/`, `services-nono/`, `sysctl/`, or `install/`. Do not rename existing `programs.aiSandbox` options or break `checks/module/lib.nix` / `profile-rows.nix`. Keep `builtins.toJSON` literal strings (zero IFD).
* **Git cadence & anti-rules:**
  * Commit at **Green** only (never commit broken Red state).
  * Stage newly created files with `git add -N <path>` before running `nix build "git+file://$PWD#..."` or `nix eval` so the flake sees them.
  * Never push, open PRs, pass `--no-verify`, force-push/rebase published history, work on `main`/`master`, or delete branches outside the harness.
* **Sandbox & local build commands:**
  * Never run `nix flake check` locally; always run individual capped `nix build --no-link --no-eval-cache "git+file://$PWD#checks.$SYS.<name>"` commands with `timeout`.
  * Under `nono`, ban `chmod`, `sudo`, or retry workarounds; on any sandbox denial run `nono why --self --path <path> --op <op>` and report.
  * Public-repo hygiene: use synthetic canary strings in tests (`CANARY_ALLOWED`, `dummy-test-key`)—never real tokens, emails, or host paths that trip `checks.<sys>.leaks`.

### 2.3 Evidence-Over-Claims Verification Gate
Before claiming any task done:
1. For every new check (`profile-laws`, `env-creds`, `phantom-env`, and new `profile-unit` rows), observe it **Red once** on a counterexample, then **Green** after the fix.
2. Run the exact `check` command from `plan.md` AND `checks.<sys>.formatting` (`alejandra --check .`) freshly after the final edit.
3. Inspect the complete stdout/stderr and exit code (`0`); paste fresh command + output verbatim in your completion report. Claims without fresh command output are rejected.

### 2.4 Required Implementer Final Report Format
Return a concise report containing:
1. **Task ID & status** (`done` | `blocked` | `split-requested`).
2. **Files changed/created** (paths + `git diff --stat` summary).
3. **Red → Green evidence** (exact command, counterexample failure summary where required, and verbatim final Green output + exit code).
4. **Commit SHA** (Green commit on task branch) and any open risks/notes for the reviewer.
