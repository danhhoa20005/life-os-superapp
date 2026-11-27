---
name: lifeos-long-run-upgrade
description: >-
  Autonomous long-running multi-wave engineering workflow for completing the entire
  LifeOS SuperApp Master Upgrade Specification v2 (186 tasks across M01–M18 and X01–X15,
  42 E2E journeys, and 15 release gates G01–G15). Activate whenever the user asks to
  run, continue, resume, audit, or finish the long-term LifeOS Master Spec v2 upgrade,
  execute waves W0–W7, or check upgrade progress/scorecard.
---

# LifeOS Long-Run Autonomous Upgrade Protocol (Master Spec v2)

This skill enables Antigravity to execute all **186 tasks (M01–M18, X01–X15)**, **42 E2E journeys**, and **15 Release Gates (G01–G15)** across multiple hours, sessions, and context compactions with **zero drift, zero amnesia, zero merge conflicts, and zero fake passes**.

## Source of Truth (On Disk — Always Read Before Acting)

1. Canonical Master Spec: [LifeOS_Full_Upgrade_Master_Spec_v2.md](../../../docs/upgrade_v2/LifeOS_Full_Upgrade_Master_Spec_v2.md)
2. Machine-Readable Task & Gate State: [master_task_registry.json](../../../docs/upgrade_v2/state/master_task_registry.json)
3. Crash-Resumable Checkpoint: [wave_checkpoint.json](../../../docs/upgrade_v2/state/wave_checkpoint.json)
4. Fail-Closed Owner Safety Locks: [owner_approvals.json](../../../docs/upgrade_v2/state/owner_approvals.json)
5. Append-Only Evidence Ledger: [evidence_log.jsonl](../../../docs/upgrade_v2/state/evidence_log.jsonl)
6. CLI Harness: [lifeos_upgrade_harness.py](../../../scripts/lifeos_upgrade_harness.py)
7. Dynamic Multi-Agent Wave Workflow: [lifeos_wave_workflow.py](../../../scripts/lifeos_wave_workflow.py)

---

## Mandatory Boot & Re-Orientation Sequence (Run at Start of EVERY Session / Post-Compaction)

Run ONE single PowerShell command to re-orient instantly without wasting tokens re-reading the entire repo:

```powershell
python scripts/lifeos_upgrade_harness.py status; python scripts/lifeos_upgrade_harness.py next-batch
```

If `docs/upgrade_v2/state/master_task_registry.json` does not exist yet, initialize it first:

```powershell
python scripts/lifeos_upgrade_harness.py init
```

---

## Autonomous Execution Loop (Waves W0 → W7)

Repeat this closed-loop cycle until **zero actionable `OPEN` tasks remain** (every task is either verified at its highest locally achievable tier or honestly `BLOCKED` with exact owner actions):

### Step 1 — Select Next Zero-Overlap Batch
```powershell
python scripts/lifeos_upgrade_harness.py next-batch --max-workers 3 --json
```
- The harness automatically orders by Wave (`W0` → `W7`), Priority (`P0` → `P1` → `P2`), satisfied dependencies, and **provably disjoint `owned_paths`**.
- **Never** run two parallel writers on overlapping paths (`firestore.rules`, `functions/src/index.ts`, `pubspec.yaml`, `app_router.dart`, shared DI).

### Step 2 — Execute Batch (Choose Real Execution Mode)
- **Preferred for multi-worker waves:** Invoke `run_workflow` with `ScriptPath="g:/superapp/scripts/lifeos_wave_workflow.py"` and `Args={"wave": "<Wx>", "max_workers": 3, "verify_tier": "fast"}` (use `"full"` at wave completion boundaries!).
- **Alternative (direct subagent fan-out):** Launch read-only `architect` (`workspace="inherit"`) if contract is unclear, then launch 1–3 `developer` subagents in parallel (`workspace="branch"`) in the SAME turn with explicit `owned_paths`, exact spec excerpts, and required test commands.

### Step 3 — Enforce the 10-Stage Engineering Cycle on Every Task
`DISCOVER → TRIAGE → REPRODUCE / NEGATIVE TEST → ROOT CAUSE FIX → TARGETED TEST → REVIEW → FULL REGRESSION → MIGRATION CHECK → RE-AUDIT → EVIDENCE`

- If a task is **already fixed on HEAD**: do NOT rewrite it unnecessarily — run an independent regression check and mark `VERIFIED_AUTOMATED` with the verified `RUN_ID`.
- **3-Retry Circuit Breaker:** After 3 failed attempts on the same root cause, invoke `--inc-retry` so the harness auto-escalates the task to `BLOCKED` with evidence, then immediately continue independent tasks.

### Step 4 — Lead Merge & Real Multi-Tier Gate Verification
After merging worker commits sequentially into the integration branch:
```powershell
# Per-batch fast gate (static invariants + format + strict analyze):
python scripts/lifeos_upgrade_harness.py verify-gate --tier fast

# End-of-wave mandatory full gate (Flutter 487+ tests + Live Auth/Firestore Emulator 61+ tests + Android Dual-Flavor Gradle):
python scripts/lifeos_upgrade_harness.py verify-gate --tier full
```

The harness enforces hard **Anti-Fake-Pass Floors**:
- `dart format --output=none --set-exit-if-changed lib test` == exit `0`
- `flutter analyze --fatal-infos --fatal-warnings --no-pub` == `0 issues`
- `extends Cubit` == `0`, `context.watch` == `0`, `.showSnackBar(` == `0`
- `flutter test --no-pub` >= `487` passed AND `0` skipped
- Live Auth + Firestore Emulator >= `61` passed AND `0` failed AND `0` skipped
- Android Gradle `:app:testPlayDebugUnitTest :app:testGithubDebugUnitTest` == `BUILD SUCCESSFUL`

### Step 5 — Atomic State Update, Report Refresh & Clean Local Commit
For every verified or blocked task in the batch:
```powershell
python scripts/lifeos_upgrade_harness.py update-task <TASK_ID> --status VERIFIED_AUTOMATED --score <6|8> --evidence <GATE_RUN_ID> --note "<concise proof>"
```
Commit code + refreshed reports (`TASK_REGISTRY.md`, `SCORECARD.md`, `RELEASE_READINESS.md`, `BLOCKED_TASKS.md`) cleanly in Vietnamese on the local integration branch before starting the next batch.

---

## Hard Non-Negotiable Safety Locks (Fail-Closed)

Before ANY restricted action (`git_push`, `git_tag`, `release_publish`, `firebase_staging_deploy`, `firebase_prod_deploy`, `key_rotation`, `paid_billing_change`), ALWAYS run:

```powershell
python scripts/lifeos_upgrade_harness.py check-safety <action>
```

- If exit code != `0`, **STOP THAT ACTION IMMEDIATELY**, record it under `BLOCKED_TASKS.md` with the exact owner prerequisite, and continue independent safe engineering tasks.
- **NEVER** edit `owner_approvals.json` to unlock flags yourself.
- **NEVER** claim placeholder 16 KB ASR files are real inference, never label FakeFirestore unit tests as production E2E, and never mark `RELEASE_READY` while any gate `G01`–`G15` is `FAIL`, `NOT_RUN`, or `BLOCKED`.

---

## Context Compaction & Multi-Session Continuity

When the conversation gets long (or before ending a session):
1. Ensure working tree is clean (`git status --short` empty, committed locally).
2. Run `python scripts/lifeos_upgrade_harness.py render-reports` and update `wave_checkpoint.json` `session_handoff_notes`.
3. Recommend `/compact` to the user if context is heavy — the next session resumes seamlessly from `status` + `next-batch` with zero lost progress.
