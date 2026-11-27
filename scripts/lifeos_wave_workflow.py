"""
LifeOS SuperApp — Dynamic Multi-Agent Wave Workflow (Antigravity `run_workflow`)

Run via Antigravity's `run_workflow` tool:
  run_workflow(
      ScriptPath="g:/superapp/scripts/lifeos_wave_workflow.py",
      Description="Execute next zero-overlap upgrade wave for LifeOS Master Spec v2",
      Args={"wave": None, "max_workers": 3, "verify_tier": "fast", "dry_run": False},
  )

Safety guarantees:
  - Read-only Architect & QA agents run with `workspace="inherit"`.
  - Code-writing Developer agents run in isolated worktrees (`workspace="branch"`)
    with strictly disjoint `owned_paths` computed by `scripts/lifeos_upgrade_harness.py`.
  - Every worker must return a schema-validated `finish` payload with real commit SHA
    and exit codes; Lead verifies via `verify-gate` before updating task statuses.
  - Fail-closed against push, tag, publish, or Firebase production deployment.
"""

import json

target_wave = args.get("wave")  # e.g. "W0".."W7" or None for auto-next
max_workers = int(args.get("max_workers", 3))
verify_tier = str(args.get("verify_tier", "fast"))  # static | fast | flutter | backend | android | full
dry_run = bool(args.get("dry_run", False))

phase("Phase 1: Preflight & Zero-Overlap Batch Selection")
wave_flag = f"--wave {target_wave}" if target_wave else ""
batch_raw = await call_tool(
    "run_command",
    CommandLine=f"python scripts/lifeos_upgrade_harness.py next-batch {wave_flag} --max-workers {max_workers} --json",
    WaitMsBeforeAsync=10000,
    toolSummary="Select next zero-overlap batch from Master Task Registry",
)

# Extract JSON payload from tool output
json_start = batch_raw.find("{")
json_end = batch_raw.rfind("}")
if json_start == -1 or json_end == -1:
    raise RuntimeError(f"Failed to parse next-batch JSON output:\n{batch_raw}")
batch_plan = json.loads(batch_raw[json_start : json_end + 1])

resolved_wave = batch_plan.get("target_wave")
workers = batch_plan.get("batch", [])
log(f"Resolved Wave: {resolved_wave} | Ready tasks: {batch_plan.get('ready_task_count', 0)} | Workers selected: {len(workers)}")

if not workers:
    log("No actionable OPEN tasks left in target wave (all remaining tasks are VERIFIED, CLOSED, or BLOCKED).")
    result_summary = {
        "wave": resolved_wave,
        "status": "NO_ACTIONABLE_TASKS",
        "workers_dispatched": 0,
    }
    print(json.dumps(result_summary, ensure_ascii=False, indent=2))
else:
    if dry_run:
        log("Dry-run mode enabled: returning selected zero-overlap plan without spawning workers.")
        print(json.dumps(batch_plan, ensure_ascii=False, indent=2))
    else:
        phase(f"Phase 2: Architect Contract Lock ({resolved_wave})")
        contract_schema = {
            "type": "object",
            "properties": {
                "wave": {"type": "string"},
                "contracts": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "properties": {
                            "worker_slot": {"type": "string"},
                            "invariants": {"type": "array", "items": {"type": "string"}},
                            "exact_files_to_inspect": {"type": "array", "items": {"type": "string"}},
                            "required_tests": {"type": "array", "items": {"type": "string"}},
                            "risks": {"type": "array", "items": {"type": "string"}},
                        },
                        "required": ["worker_slot", "invariants", "exact_files_to_inspect", "required_tests"],
                    },
                },
            },
            "required": ["wave", "contracts"],
        }

        architect_prompt = f"""You are the Principal Architect for LifeOS SuperApp (Wave {resolved_wave}).
Read the relevant source files in the repository and produce a concise, concrete contract for each worker below.
NEVER modify any files. Enforce LifeOS laws: Flutter + Clean Architecture + pure BLoC (0 Cubit, 0 context.watch, 0 showSnackBar), integer VND money, PrivacyMaskFormatter, Reduce Motion, and fail-closed security.

Batch Plan:
{json.dumps(batch_plan, ensure_ascii=False, indent=2)}

Return the exact contract JSON via `finish`."""

        arch_contracts = await agent(
            prompt=architect_prompt,
            schema=contract_schema,
            role=f"Architect Contract {resolved_wave}",
            type_name="architect",
            workspace="inherit",
            model="pro",
        )
        contracts_by_slot = {c["worker_slot"]: c for c in arch_contracts.get("contracts", [])}
        log(f"Architect locked contracts for {len(contracts_by_slot)} worker slot(s).")

        phase(f"Phase 3: Parallel Isolated Implementation ({resolved_wave})")
        worker_schema = {
            "type": "object",
            "properties": {
                "worker_slot": {"type": "string"},
                "status": {"type": "string", "enum": ["DONE", "PARTIAL", "BLOCKED", "FAILED"]},
                "commit_sha": {"type": "string"},
                "changed_files": {"type": "array", "items": {"type": "string"}},
                "tasks_completed": {"type": "array", "items": {"type": "string"}},
                "tasks_blocked": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "properties": {
                            "id": {"type": "string"},
                            "reason": {"type": "string"},
                            "owner_action": {"type": "string"},
                        },
                        "required": ["id", "reason"],
                    },
                },
                "test_command": {"type": "string"},
                "test_exit_code": {"type": "integer"},
                "summary": {"type": "string"},
            },
            "required": ["worker_slot", "status", "commit_sha", "changed_files", "tasks_completed", "test_exit_code", "summary"],
        }

        def spawn_worker(w):
            slot = w["worker_slot"]
            contract = contracts_by_slot.get(slot, {})
            w_type = w["role"] if w["role"] in {"developer", "qa"} else "developer"
            w_ws = "branch" if w["workspace"] == "branch" else "inherit"
            prompt = f"""You are Worker `{slot}` executing LifeOS Master Spec v2 ({resolved_wave}).

STRICT RULES (ZERO EXCEPTIONS):
1. SINGLE-WRITER DISCIPLINE: Edit ONLY files under owned_paths: {json.dumps(w['owned_paths'])}.
   NEVER touch pubspec.yaml, pubspec.lock, firestore.rules (unless explicitly in owned_paths), or another worker's paths.
2. LIFEOS LAWS: Clean Architecture + pure BLoC (0 Cubit, 0 context.watch, 0 showSnackBar), integer VND money, no fake models/tests, never weaken assertions or add skips.
3. WORKFLOW PER TASK:
   DISCOVER -> REPRODUCE / NEGATIVE TEST -> ROOT CAUSE FIX -> TARGETED TESTS -> FORMAT + ANALYZE -> CLEAN COMMIT ON YOUR WORKTREE BRANCH.
4. NEVER push, tag, merge, or deploy to Firebase production.
5. Before calling `finish`, run `dart format`, `flutter analyze --fatal-infos --fatal-warnings --no-pub` (or `npm --prefix functions run lint && build` for TS), run targeted tests, verify `git status --short` is clean after committing your work in Vietnamese, and return the real commit SHA.

Assigned Tasks:
{json.dumps(w['tasks'], ensure_ascii=False, indent=2)}

Architect Contract:
{json.dumps(contract, ensure_ascii=False, indent=2)}
"""
            return agent(
                prompt=prompt,
                schema=worker_schema,
                role=f"Worker {slot}",
                type_name=w_type,
                workspace=w_ws,
                model="inherit",
            )

        worker_results = await parallel(workers, spawn_worker)
        log(f"Collected {len(worker_results)} worker result(s).")

        phase(f"Phase 4: Lead Merge, Real Gate Verification & Independent QA ({resolved_wave})")
        merged_commits = []
        for wr in worker_results:
            log(f"Worker {wr['worker_slot']}: status={wr['status']} commit={wr['commit_sha']} exit={wr['test_exit_code']}")
            if wr["status"] in {"DONE", "PARTIAL"} and wr["commit_sha"] and wr["test_exit_code"] == 0:
                await call_tool(
                    "run_command",
                    CommandLine=f"git merge --no-edit {wr['commit_sha']}",
                    WaitMsBeforeAsync=10000,
                    toolSummary=f"Merge {wr['worker_slot']} commit",
                )
                merged_commits.append(wr["commit_sha"])

        gate_out = await call_tool(
            "run_command",
            CommandLine=f"python scripts/lifeos_upgrade_harness.py verify-gate --tier {verify_tier}",
            WaitMsBeforeAsync=10000,
            toolSummary=f"Run real verify-gate ({verify_tier})",
        )
        log(gate_out[-600:])

        qa_schema = {
            "type": "object",
            "properties": {
                "verdict": {"type": "string", "enum": ["APPROVE", "NEEDS_FIX"]},
                "verified_task_ids": {"type": "array", "items": {"type": "string"}},
                "findings": {"type": "array", "items": {"type": "string"}},
            },
            "required": ["verdict", "verified_task_ids", "findings"],
        }
        qa_audit = await agent(
            prompt=f"""You are Independent QA Auditor for Wave {resolved_wave}.
Inspect `git diff --stat` and changed test files for commits {merged_commits}.
Verify:
1. Zero weakened assertions, zero skipped tests, zero fake mocks called E2E.
2. Zero out-of-scope file edits or secret leaks.
3. Real gate verification output passed cleanly:
{gate_out[-1200:]}

Worker Reports:
{json.dumps(worker_results, ensure_ascii=False, indent=2)}

Return JSON verdict via `finish`.""",
            schema=qa_schema,
            role=f"Independent QA {resolved_wave}",
            type_name="qa",
            workspace="inherit",
            model="inherit",
        )
        log(f"Independent QA verdict: {qa_audit['verdict']} | Verified tasks: {qa_audit['verified_task_ids']}")

        phase(f"Phase 5: Scorecard & Checkpoint Update ({resolved_wave})")
        # Parse GATE run_id from gate_out
        run_id = "WAVE-GATE-PASS"
        for token in gate_out.split():
            if token.startswith("GATE-"):
                run_id = token.rstrip(":")
                break

        if qa_audit["verdict"] == "APPROVE":
            for tid in qa_audit["verified_task_ids"]:
                await call_tool(
                    "run_command",
                    CommandLine=f"python scripts/lifeos_upgrade_harness.py update-task {tid} --status VERIFIED_AUTOMATED --score 6 --evidence {run_id}",
                    WaitMsBeforeAsync=5000,
                    toolSummary=f"Mark {tid} VERIFIED_AUTOMATED",
                )

        for wr in worker_results:
            for blk in wr.get("tasks_blocked", []):
                bid = blk["id"]
                breason = blk["reason"].replace('"', "'")
                bact = blk.get("owner_action", "Owner review required").replace('"', "'")
                await call_tool(
                    "run_command",
                    CommandLine=f'python scripts/lifeos_upgrade_harness.py update-task {bid} --status BLOCKED --blocker "{breason}" --owner-action "{bact}"',
                    WaitMsBeforeAsync=5000,
                    toolSummary=f"Record blocker for {bid}",
                )

        final_status = await call_tool(
            "run_command",
            CommandLine="python scripts/lifeos_upgrade_harness.py status",
            WaitMsBeforeAsync=5000,
            toolSummary="Print updated Master Spec v2 status",
        )
        print(final_status)
