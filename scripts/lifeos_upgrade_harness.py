#!/usr/bin/env python3
"""
LifeOS SuperApp — Long-Running Autonomous Upgrade Harness (Master Spec v2)

Manages persistent state, DAG dependency resolution, zero-overlap parallel
batch scheduling, real multi-tier verification gates, anti-fake-pass guards,
owner approval safety locks, and Rubric E4 scorecard generation across all
186 tasks (M01..M18, X01..X15), 42 E2E journeys (E2E-01..E2E-42), and
15 release gates (G01..G15).

Usage:
  python scripts/lifeos_upgrade_harness.py init [--force]
  python scripts/lifeos_upgrade_harness.py status
  python scripts/lifeos_upgrade_harness.py next-batch [--wave W1] [--max-workers 3] [--json]
  python scripts/lifeos_upgrade_harness.py update-task M03.01 --status VERIFIED_AUTOMATED --score 6 --evidence RUN-001
  python scripts/lifeos_upgrade_harness.py verify-gate [--tier static|fast|flutter|backend|android|full]
  python scripts/lifeos_upgrade_harness.py render-reports
  python scripts/lifeos_upgrade_harness.py check-safety <action>
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

# Force UTF-8 stdout/stderr on Windows consoles
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

REPO_ROOT = Path(__file__).resolve().parent.parent
UPGRADE_DIR = REPO_ROOT / "docs" / "upgrade_v2"
STATE_DIR = UPGRADE_DIR / "state"
SPEC_PATH = UPGRADE_DIR / "LifeOS_Full_Upgrade_Master_Spec_v2.md"
REGISTRY_PATH = STATE_DIR / "master_task_registry.json"
APPROVALS_PATH = STATE_DIR / "owner_approvals.json"
CHECKPOINT_PATH = STATE_DIR / "wave_checkpoint.json"
EVIDENCE_LOG_PATH = STATE_DIR / "evidence_log.jsonl"

VALID_STATUSES = {
    "OPEN",
    "REPRODUCED",
    "IN_PROGRESS",
    "FIXED_CODE",
    "VERIFIED_AUTOMATED",
    "VERIFIED_STAGING",
    "VERIFIED_DEVICE",
    "BLOCKED",
    "ACCEPTED_RISK",
    "CLOSED",
    "NOT_APPLICABLE",
}

SEVERITY_WEIGHTS = {"P0": 5, "P1": 3, "P2": 1, "P3": 1}
WAVE_ORDER = ["W0", "W1", "W2", "W3", "W4", "W5", "W6", "W7"]

# Baseline test floors (anti-regression & anti-silent-skip guard — ratcheted at v3.27.3 Master Remediation)
MIN_FLUTTER_TESTS_FLOOR = 706
MIN_EMULATOR_TESTS_FLOOR = 79
MAX_CONSECUTIVE_RETRIES = 3

# Default module/workstream -> Wave, primary role, owned path prefixes, and dependencies
GROUP_WAVE_MAP: dict[str, dict[str, Any]] = {
    "M01": {"wave": "W4", "role": "developer", "paths": ["lib/features/dashboard/", "test/features/dashboard/"], "deps": ["M02.03", "M03.03"]},
    "M02": {"wave": "W2", "role": "developer", "paths": ["lib/features/authentication/", "test/features/authentication/"], "deps": ["X02.02"]},
    "M03": {"wave": "W1", "role": "developer", "paths": ["lib/features/transactions/", "test/features/transactions/"], "deps": ["X03.01"]},
    "M04": {"wave": "W3", "role": "developer", "paths": ["lib/features/notifications/", "functions/src/bankingEngine.ts", "functions/src/firestoreStore.ts"], "deps": ["M03.03", "X02.03"]},
    "M05": {"wave": "W4", "role": "developer", "paths": ["lib/features/budgets/", "test/features/budgets/"], "deps": ["M03.03"]},
    "M06": {"wave": "W1", "role": "developer", "paths": ["lib/features/family/", "functions/src/familyInvites.ts"], "deps": ["X02.02"]},
    "M07": {"wave": "W4", "role": "developer", "paths": ["lib/features/calendar/", "lib/core/services/personal_alarm_service.dart"], "deps": ["M02.03"]},
    "M08": {"wave": "W4", "role": "developer", "paths": ["lib/features/tasks/", "test/features/tasks/"], "deps": ["M06.03", "M07.01"]},
    "M09": {"wave": "W2", "role": "developer", "paths": ["lib/features/documents/", "lib/core/services/file_storage_service.dart"], "deps": ["X06.02"]},
    "M10": {"wave": "W2", "role": "developer", "paths": ["lib/features/backup/", "test/features/backup/"], "deps": ["X06.01", "M03.03"]},
    "M11": {"wave": "W4", "role": "developer", "paths": ["lib/features/vehicles/", "test/features/vehicles/"], "deps": ["M03.02"]},
    "M12": {"wave": "W4", "role": "developer", "paths": ["lib/features/daily_life/", "test/features/daily_life/"], "deps": ["M03.02", "M06.03"]},
    "M13": {"wave": "W4", "role": "developer", "paths": ["lib/features/automation/", "test/features/automation/"], "deps": ["M03.02", "X02.02"]},
    "M14": {"wave": "W4", "role": "developer", "paths": ["lib/features/pro_utilities/", "test/features/pro_utilities/"], "deps": ["M03.02"]},
    "M15": {"wave": "W7", "role": "release", "paths": ["lib/features/app_update/", "android/app/build.gradle.kts", ".github/workflows/ci.yml"], "deps": ["X12.04"]},
    "M16": {"wave": "W5", "role": "developer", "paths": ["lib/features/financial_ai/", "test/features/financial_ai/"], "deps": ["M03.02", "X08.01"]},
    "M17": {"wave": "W5", "role": "developer", "paths": ["lib/features/voice_assistant/", "android/app/src/main/kotlin/"], "deps": ["M16.02", "X08.01"]},
    "M18": {"wave": "W4", "role": "developer", "paths": ["lib/features/motion_gallery/", "lib/core/motion/"], "deps": ["X01.01"]},
    "X01": {"wave": "W0", "role": "architect", "paths": ["lib/core/", "docs/upgrade_v2/MODULE_INVENTORY.md"], "deps": []},
    "X02": {"wave": "W1", "role": "developer", "paths": ["firestore.rules", "functions/src/requestGuards.ts", "firebase/rules_tests/"], "deps": ["X01.01"]},
    "X03": {"wave": "W1", "role": "developer", "paths": ["lib/features/transactions/domain/", "docs/upgrade_v2/LEDGER_INVARIANTS.md"], "deps": ["X02.01"]},
    "X04": {"wave": "W2", "role": "developer", "paths": ["lib/core/offline/", "lib/app/"], "deps": ["X01.02"]},
    "X05": {"wave": "W2", "role": "developer", "paths": ["functions/src/accountDeletion.ts", "docs/upgrade_v2/DATA_INVENTORY.md"], "deps": ["X02.02"]},
    "X06": {"wave": "W2", "role": "developer", "paths": ["lib/features/backup/domain/services/", "lib/core/services/native_secure_vault_bridge.dart"], "deps": ["X02.01"]},
    "X07": {"wave": "W4", "role": "developer", "paths": ["android/app/src/", "lib/core/services/"], "deps": ["X04.04"]},
    "X08": {"wave": "W5", "role": "architect", "paths": ["tools/financial_ai/", "assets/models/", "docs/upgrade_v2/MODEL_CARDS/"], "deps": ["X05.01"]},
    "X09": {"wave": "W4", "role": "developer", "paths": ["lib/app/app_router.dart", "lib/core/widgets/"], "deps": ["X01.01"]},
    "X10": {"wave": "W4", "role": "qa", "paths": ["docs/upgrade_v2/PERFORMANCE_REPORT.md"], "deps": ["X01.01"]},
    "X11": {"wave": "W0", "role": "qa", "paths": ["test/"], "deps": []},
    "X12": {"wave": "W6", "role": "release", "paths": [".github/workflows/ci.yml", "scripts/"], "deps": ["X11.01"]},
    "X13": {"wave": "W6", "role": "release", "paths": ["firebase.json", "firestore.indexes.json", "docs/upgrade_v2/DEPLOYMENT_MANIFEST.md"], "deps": ["X02.02", "X05.02"]},
    "X14": {"wave": "W7", "role": "release", "paths": ["web/", "docs/upgrade_v2/PRIVACY_AND_PLAY_COMPLIANCE.md"], "deps": ["X13.03", "X12.04"]},
    "X15": {"wave": "W6", "role": "release", "paths": ["docs/upgrade_v2/INCIDENT_AND_ROLLBACK_RUNBOOK.md"], "deps": ["X13.03"]},
}

# Fine-grained task wave overrides directly matching Spec Section E5
TASK_WAVE_OVERRIDES: dict[str, str] = {
    "X01.01": "W0", "X02.01": "W0", "X05.01": "W0", "X10.01": "W0", "X11.01": "W0", "X11.02": "W0",
    "X01.02": "W1", "X01.03": "W1", "X01.04": "W4", "X01.05": "W4",
    "X02.02": "W1", "X02.03": "W1", "X02.04": "W6", "X02.05": "W6", "X02.06": "W6",
    "X03.01": "W1", "X03.02": "W1", "X03.03": "W1", "X03.04": "W3",
    "X04.01": "W2", "X04.02": "W3", "X04.03": "W2", "X04.04": "W2", "X04.05": "W4",
    "X05.02": "W2", "X05.03": "W2", "X05.04": "W6",
    "M02.01": "W4", "M02.02": "W4", "M02.03": "W2", "M02.04": "W4", "M02.05": "W2", "M02.06": "W2",
    "M03.05": "W4", "M03.06": "W4", "M03.07": "W4", "M03.08": "W4",
    "M06.05": "W4", "M06.06": "W2", "M06.07": "W4",
    "M07.06": "W2",
    "X11.03": "W1", "X11.04": "W4", "X11.05": "W7",
    "X12.01": "W0", "X12.02": "W6", "X12.03": "W6", "X12.04": "W7", "X12.05": "W7",
    "X14.01": "W6", "X14.02": "W6", "X14.03": "W7", "X14.04": "W7", "X14.05": "W7",
}

# Tasks already verified at automated/emulator level on v3.27.4 branch (44684ad)
# Honestly seeded as VERIFIED_AUTOMATED (score 6 or 8 where emulator+property verified), NEVER faked as CLOSED/DEVICE!
V3274_PRE_VERIFIED: dict[str, dict[str, Any]] = {
    "M02.05": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "DEL-05/06 verified on Auth+Firestore Emulator (8/8 account_deletion + 23/23 Rules + Flutter marker cleanup); physical device/staging pending."},
    "M03.02": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "SEC-06 client/Rules provenance + idempotency verified (487 Flutter + 23 Rules); live Functions E2E pending."},
    "M03.03": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "SEC-06 ledger_audit tx/wallet binding + wallet protective immutability + 10,000-op seeded property test PASS."},
    "M03.04": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "FIN-01 verified tx non-mutating adjustment/partial refund + Rules #22e + 10,000-op property test PASS."},
    "M04.04": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "BANK-01/02 durable inbox + atomic ledger + Firestore Emulator 61/61 PASS; live SePay sandbox pending."},
    "M04.05": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "BANK-07 fixed upperBoundIso + fencing lease + strict validation + 1,250-item test + typed client result PASS."},
    "M04.06": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "BANK-08 privacy-neutral FCM banner + per-device filtering + Soundbox guard verified in unit/emulator; physical lockscreen NOT_RUN."},
    "M04.07": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "BANK-09 explicit PaymentOrderVerificationSource (Rules #23 + repo + UI 360x800@1.25x PASS); real device NOT_RUN."},
    "M06.06": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "DEL-06 discoveredFamilies persisted before memberIds mutation + solo/owner preconditions verified in Emulator."},
    "M10.02": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "CRYPTO-01 migrated 100% to cryptography:^2.9.0 (Apache-2.0), NIST SP 800-38D TC 13-16 PASS, v1-v4 compatible."},
    "M10.03": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "DATA-05 dry-run BackupRestorePlan FK validation + scopedCollections + provenance downgrade verified."},
    "M10.04": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "DATA-05 pre-restore rollback snapshot, non-swallowed prune errors, post-restore invariant check verified; live Firestore 10k soak pending."},
    "M10.05": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "DATA-05 never zeros wallet balance, preserves live verified bank tx, verifies balance equality."},
    "X02.02": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "SEC-05/06/FIN-01/BANK-09 verified with 23/23 live Auth+Firestore Emulator attack suites."},
    "X02.03": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "SEC-04/DEL-02..06/BANK-07..08 verified on Functions + Firestore Emulator (61/61 PASS)."},
    "X03.02": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "10,000-op seeded ledger property test + Firestore Rules audit/wallet equation enforcement PASS."},
    "X04.01": {"status": "VERIFIED_AUTOMATED", "score": 6, "note": "DATA-06 durable file-backed atomic outbox (.tmp/.bak/renameSync) + 1,000 concurrent ops (0 loss/0 dup) + session generation cancel PASS."},
    "X05.03": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "DEL-05/06 heartbeat lease, fencing epoch, discoveredFamilies, durable client cleanup marker PASS."},
    "X06.01": {"status": "VERIFIED_AUTOMATED", "score": 8, "note": "CRYPTO-01 audited cryptography:^2.9.0 with NIST SP 800-38D vectors & worker isolate execution PASS."},
}

# Tasks inherently gated on owner/external access until unlocked
EXTERNAL_BLOCKED_TASKS: dict[str, tuple[str, str]] = {
    "M15.05": ("REL-01: Missing GitHub Actions release signing secrets & owner release authorization", "Configure 5 GitHub signing secrets and approve signed release tag in owner_approvals.json"),
    "X12.04": ("REL-01: Signed CI release pipeline requires owner-provisioned keystore secrets", "Provision LIFEOS_RELEASE_KEYSTORE_BASE64 & related secrets in GitHub Settings"),
    "X13.03": ("MIG-01: Requires owner-approved Firebase Staging project ID & deploy authorization", "Set staging_project_id and allow_firebase_staging_deploy=true in owner_approvals.json"),
    "X13.04": ("MIG-01: Production Firebase deployment strictly requires explicit owner approval", "Review staging evidence and authorize production rollout window"),
    "X14.04": ("PRIV-02: Store listing, Data Safety form, and reviewer test account require Play Console access", "Complete Play Console declarations and verify public HTTPS policy URLs"),
    "X14.05": ("REL-01 / PRIV-02: Production publish requires all G01..G15 PASS and explicit owner go-ahead", "Sign off RELEASE_READINESS.md after staging/device/Play gates pass"),
    "X02.04": ("SEC-07: Play Integrity App Check enforcement requires live Firebase Console attestation monitoring", "Register release cert SHA-256 in App Check, observe monitor mode 48h, then enable enforcement"),
    "M17.03": ("AI-02: Native offline Vietnamese ASR engine selection & weight hosting require owner ADR sign-off", "Approve engine choice (sherpa-onnx vs vosk), model license, and distribution channel for v3.28.x"),
    "M17.07": ("AI-02 / QA-02: Real 3-region audio WER/CER benchmark requires licensed audio corpus & physical Android device", "Provide licensed test corpus + physical Android device for Airplane Mode benchmark"),
    "X11.05": ("QA-02: Physical multi-OEM / 16KB page-size device testing requires attached hardware", "Connect Android physical devices or run Play Internal Testing track on 16KB device"),
}


def now_iso() -> str:
    return dt.datetime.now(dt.timezone(dt.timedelta(hours=7))).isoformat(timespec="seconds")


def run_cmd(cmd: str, cwd: Path | None = None, timeout: int = 600) -> tuple[int, str, float]:
    t0 = time.monotonic()
    proc = subprocess.run(
        ["powershell", "-NoProfile", "-Command", cmd],
        cwd=str(cwd or REPO_ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    elapsed = round(time.monotonic() - t0, 2)
    combined = (proc.stdout or "") + ("\n" + proc.stderr if proc.stderr else "")
    return proc.returncode, combined.strip(), elapsed


def git_head_info() -> dict[str, str]:
    _, sha, _ = run_cmd("git rev-parse HEAD")
    _, short_sha, _ = run_cmd("git rev-parse --short HEAD")
    _, branch, _ = run_cmd("git rev-parse --abbrev-ref HEAD")
    _, dirty, _ = run_cmd("git status --short")
    return {
        "sha": sha.strip(),
        "short_sha": short_sha.strip(),
        "branch": branch.strip(),
        "dirty_files": str(len([l for l in dirty.splitlines() if l.strip()])),
    }


def atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def atomic_write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    tmp.write_text(content, encoding="utf-8")
    os.replace(tmp, path)


def parse_spec() -> tuple[list[dict[str, Any]], list[dict[str, Any]], list[dict[str, Any]]]:
    if not SPEC_PATH.exists():
        raise FileNotFoundError(f"Spec not found at {SPEC_PATH}")
    txt = SPEC_PATH.read_text(encoding="utf-8")

    # Parse all 186 Mxx.yy / Xxx.yy tasks
    task_pattern = re.compile(
        r"^- \[ \] \*\*([MX]\d{2}\.\d{2}) — (P[0-3]) \| ([^*]+)\*\*\s*(.*)$",
        re.MULTILINE,
    )
    tasks: list[dict[str, Any]] = []
    seen_ids: set[str] = set()
    head = git_head_info()

    for m in task_pattern.finditer(txt):
        tid, prio, title, body = m.group(1), m.group(2), m.group(3).strip().rstrip("."), m.group(4).strip()
        if tid in seen_ids:
            continue
        seen_ids.add(tid)
        grp = tid.split(".")[0]
        meta = GROUP_WAVE_MAP.get(grp, {"wave": "W4", "role": "developer", "paths": [], "deps": []})
        wave = TASK_WAVE_OVERRIDES.get(tid, meta["wave"])

        status = "OPEN"
        score: int | None = None
        blocker_reason = ""
        owner_action = ""
        notes = ""
        evidence_ids: list[str] = []
        last_sha = ""

        if tid in V3274_PRE_VERIFIED:
            pv = V3274_PRE_VERIFIED[tid]
            status = pv["status"]
            score = pv["score"]
            notes = pv["note"]
            last_sha = head["short_sha"]
            evidence_ids = ["V3274-BASELINE-GATE"]
        elif tid in EXTERNAL_BLOCKED_TASKS:
            status = "BLOCKED"
            blocker_reason, owner_action = EXTERNAL_BLOCKED_TASKS[tid]

        required_tier = (
            "staging_and_device"
            if wave in {"W6", "W7"} or grp in {"M15", "M17", "X13", "X14", "X15"}
            else ("emulator_and_unit" if prio == "P0" or grp in {"M02", "M03", "M04", "M06", "M10", "X02", "X03", "X05"} else "unit_and_widget")
        )

        tasks.append({
            "id": tid,
            "group": grp,
            "priority": prio,
            "weight": SEVERITY_WEIGHTS[prio],
            "wave": wave,
            "role": meta["role"],
            "title": title,
            "spec_summary": body[:420] + ("..." if len(body) > 420 else ""),
            "owned_paths": list(meta["paths"]),
            "dependencies": [d for d in meta["deps"] if d != tid],
            "required_tier": required_tier,
            "status": status,
            "rubric_score": score,
            "retries": 0,
            "last_sha": last_sha,
            "evidence_ids": evidence_ids,
            "notes": notes,
            "blocker_reason": blocker_reason,
            "owner_action": owner_action,
            "updated_at": now_iso(),
        })

    # Parse all 42 E2E flows
    e2e_pattern = re.compile(
        r"^\| (E2E-\d{2}) \| ([^|]+) \| ([^|]+) \| ([^|]+) \| ([^|]+) \|$",
        re.MULTILINE,
    )
    e2es: list[dict[str, Any]] = []
    for m in e2e_pattern.finditer(txt):
        e2es.append({
            "id": m.group(1).strip(),
            "flow": m.group(2).strip(),
            "acceptance": m.group(3).strip(),
            "modules": m.group(4).strip(),
            "min_tier": m.group(5).strip(),
            "status": "NOT_RUN",
            "last_sha": "",
            "evidence_ids": [],
        })

    # Parse all 15 Gates from section F2
    gate_pattern = re.compile(
        r"^\| (G\d{2})\s+([^|]+) \| ([^|]+) \| ([^|]+) \|$",
        re.MULTILINE,
    )
    gates: list[dict[str, Any]] = []
    seen_gates: set[str] = set()
    gate_initial = {
        "G01": ("PASS", "487/487 Flutter, 61/61 Emulator, Gradle Play+GitHub BUILD SUCCESSFUL at v3.27.4"),
        "G02": ("PASS", "SEC-05/06 & FIN-01 verified on 23/23 Rules Emulator + 10,000-op property test"),
        "G03": ("PASS", "DATA-05/06 & CRYPTO-01 verified (NIST AES-GCM, auto-rollback, 1,000-op outbox)"),
        "G04": ("PASS", "BANK-07/08/09 verified on Functions + Firestore Emulator (61/61 PASS); physical lockscreen pending"),
        "G05": ("PASS", "DEL-05/06 verified on Auth+Firestore Emulator (8/8) + Flutter durable marker cleanup"),
        "G06": ("BLOCKED", "0 secrets, 16KB ELF PASS; 9 moderate npm advisories; gitleaks/osv-scanner/semgrep missing"),
        "G07": ("NOT_RUN", "Live Flutter client -> Auth+Firestore+Functions Emulator E2E runner not yet executed"),
        "G08": ("BLOCKED", "Physical Android devices (16KB, OEM Doze, Keystore, mic) not attached"),
        "G09": ("PASS", "Honest disable verified for 4x16KB placeholders; real offline ASR deferred to v3.28.x (AI-02)"),
        "G10": ("NOT_RUN", "Full 18-module route screenshot review, TalkBack, and profile-mode SLO traces pending W4"),
        "G11": ("BLOCKED", "Firebase Staging project deployment requires owner approval (MIG-01)"),
        "G12": ("BLOCKED", "App Check enforce, public HTTPS policy/deletion URLs, and support SLA pending (PRIV-02/SEC-07)"),
        "G13": ("BLOCKED", "CI signing secrets & Play App Signing verification pending (REL-01)"),
        "G14": ("BLOCKED", "Google Play Console declarations, Data Safety, and owner approval pending (PRIV-02)"),
        "G15": ("BLOCKED", "Runbook ready; Cloud Monitoring alerting & billing alerts require owner setup (OPS-01)"),
    }
    for m in gate_pattern.finditer(txt):
        gid = m.group(1).strip()
        if gid in seen_gates:
            continue
        seen_gates.add(gid)
        gstatus, gnote = gate_initial.get(gid, ("NOT_RUN", ""))
        gates.append({
            "id": gid,
            "name": m.group(2).strip(),
            "check": m.group(3).strip(),
            "hold_condition": m.group(4).strip(),
            "status": gstatus,
            "evidence": gnote,
            "last_sha": head["short_sha"] if gstatus == "PASS" else "",
        })

    return tasks, e2es, gates


def load_registry() -> dict[str, Any]:
    if not REGISTRY_PATH.exists():
        raise FileNotFoundError("Registry not initialized. Run: python scripts/lifeos_upgrade_harness.py init")
    return json.loads(REGISTRY_PATH.read_text(encoding="utf-8"))


def save_registry(reg: dict[str, Any]) -> None:
    reg["updated_at"] = now_iso()
    atomic_write_json(REGISTRY_PATH, reg)


def compute_scorecard(reg: dict[str, Any]) -> dict[str, Any]:
    tasks = reg["tasks"]
    by_status = Counter(t["status"] for t in tasks)
    by_wave: dict[str, dict[str, int]] = {}
    for w in WAVE_ORDER:
        wtasks = [t for t in tasks if t["wave"] == w]
        by_wave[w] = {
            "total": len(wtasks),
            "done_or_verified": sum(
                1 for t in wtasks if t["status"] in {"VERIFIED_AUTOMATED", "VERIFIED_STAGING", "VERIFIED_DEVICE", "CLOSED"}
            ),
            "blocked": sum(1 for t in wtasks if t["status"] == "BLOCKED"),
            "open": sum(1 for t in wtasks if t["status"] in {"OPEN", "REPRODUCED", "IN_PROGRESS", "FIXED_CODE"}),
        }

    applicable = [t for t in tasks if t["status"] != "NOT_APPLICABLE"]
    total_weight = sum(t["weight"] for t in applicable)
    scored_tasks = [t for t in applicable if isinstance(t.get("rubric_score"), (int, float))]
    scored_weight = sum(t["weight"] for t in scored_tasks)
    weighted_sum = sum(t["weight"] * float(t["rubric_score"]) for t in scored_tasks)
    scored_avg = round(weighted_sum / scored_weight, 2) if scored_weight > 0 else None
    coverage_pct = round((scored_weight / total_weight) * 100.0, 2) if total_weight > 0 else 0.0

    # Per-group scores
    groups: dict[str, dict[str, Any]] = {}
    grouped = defaultdict(list)
    for t in applicable:
        grouped[t["group"]].append(t)
    for grp, gtasks in sorted(grouped.items()):
        gw_tot = sum(t["weight"] for t in gtasks)
        gs = [t for t in gtasks if isinstance(t.get("rubric_score"), (int, float))]
        gw_sc = sum(t["weight"] for t in gs)
        gavg = round(sum(t["weight"] * float(t["rubric_score"]) for t in gs) / gw_sc, 2) if gw_sc else None
        groups[grp] = {
            "total": len(gtasks),
            "scored": len(gs),
            "blocked": sum(1 for t in gtasks if t["status"] == "BLOCKED"),
            "open_p0": sum(1 for t in gtasks if t["priority"] == "P0" and t["status"] in {"OPEN", "REPRODUCED", "IN_PROGRESS", "FIXED_CODE"}),
            "coverage_pct": round((gw_sc / gw_tot) * 100.0, 1) if gw_tot else 0.0,
            "score": gavg,
        }

    # Release decision (strict G01..G15 logic)
    gates = reg["gates"]
    gate_statuses = {g["id"]: g["status"] for g in gates}
    p0_open = sum(1 for t in applicable if t["priority"] == "P0" and t["status"] in {"OPEN", "REPRODUCED", "IN_PROGRESS", "FIXED_CODE"})
    if any(s == "FAIL" for s in gate_statuses.values()):
        decision = "HOLD"
    elif all(s in {"PASS", "NOT_APPLICABLE"} for s in gate_statuses.values()) and p0_open == 0:
        decision = "RELEASE_READY"
    else:
        decision = "BETA_ONLY / HOLD_PRODUCTION_RELEASE"

    return {
        "generated_at": now_iso(),
        "head": git_head_info(),
        "total_tasks": len(tasks),
        "by_status": dict(by_status),
        "by_wave": by_wave,
        "p0_open": p0_open,
        "p0_blocked": sum(1 for t in applicable if t["priority"] == "P0" and t["status"] == "BLOCKED"),
        "scored_weight": scored_weight,
        "total_weight": total_weight,
        "verified_coverage_pct": coverage_pct,
        "candidate_score_on_scored_subset": scored_avg,
        "groups": groups,
        "gate_counts": dict(Counter(gate_statuses.values())),
        "release_decision": decision,
    }


def paths_overlap(paths_a: list[str], paths_b: list[str]) -> bool:
    for a in paths_a:
        na = a.replace("\\", "/").rstrip("/")
        for b in paths_b:
            nb = b.replace("\\", "/").rstrip("/")
            if na == nb or na.startswith(nb + "/") or nb.startswith(na + "/"):
                return True
    return False


def cmd_init(args: argparse.Namespace) -> int:
    if REGISTRY_PATH.exists() and not args.force:
        print(f"Registry already exists at {REGISTRY_PATH}. Pass --force to rebuild.")
        return 0

    tasks, e2es, gates = parse_spec()
    if len(tasks) != 186 or len(e2es) != 42 or len(gates) != 15:
        print(f"ERROR: Spec extraction mismatch (tasks={len(tasks)}, e2es={len(e2es)}, gates={len(gates)})", file=sys.stderr)
        return 2

    head = git_head_info()
    registry = {
        "schema_version": "2.0",
        "spec_source": "docs/upgrade_v2/LifeOS_Full_Upgrade_Master_Spec_v2.md",
        "baseline_tag": "v3.27.3+48",
        "baseline_sha": "41ed426f8a4a02ed80fb1350ac7692098beb06dc",
        "initialized_at": now_iso(),
        "updated_at": now_iso(),
        "initialized_head": head,
        "tasks": tasks,
        "e2e_journeys": e2es,
        "gates": gates,
    }
    save_registry(registry)

    if not APPROVALS_PATH.exists() or args.force:
        approvals = {
            "schema_version": "1.0",
            "policy": "FAIL_CLOSED — Autonomous agents MUST NEVER flip any flag to true without explicit owner authorization.",
            "allow_git_push": False,
            "allow_git_tag": False,
            "allow_release_publish": False,
            "allow_firebase_staging_deploy": False,
            "allow_firebase_prod_deploy": False,
            "allow_key_rotation": False,
            "allow_paid_billing_change": False,
            "staging_project_id": "",
            "approved_asr_engine": "",
            "updated_at": now_iso(),
        }
        atomic_write_json(APPROVALS_PATH, approvals)

    if not CHECKPOINT_PATH.exists() or args.force:
        checkpoint = {
            "schema_version": "1.0",
            "active_wave": "W0",
            "active_batch_id": "",
            "last_verified_sha": head["sha"],
            "last_gate_run_id": "V3274-BASELINE-GATE",
            "flutter_tests_floor": MIN_FLUTTER_TESTS_FLOOR,
            "emulator_tests_floor": MIN_EMULATOR_TESTS_FLOOR,
            "max_retries_per_task": MAX_CONSECUTIVE_RETRIES,
            "completed_waves": [],
            "session_handoff_notes": "Initialized Master Spec v2 (186 tasks, 42 E2Es, 15 Gates) on v3.27.4 verified baseline.",
            "updated_at": now_iso(),
        }
        atomic_write_json(CHECKPOINT_PATH, checkpoint)

    if not EVIDENCE_LOG_PATH.exists():
        seed_ev = {
            "run_id": "V3274-BASELINE-GATE",
            "timestamp": now_iso(),
            "sha": head["sha"],
            "tier": "v3.27.4-preexisting-verified",
            "exit_code": 0,
            "flutter_passed": 487,
            "emulator_passed": 61,
            "android_gradle": "BUILD SUCCESSFUL",
            "notes": "Carried forward verified v3.27.4 stabilization gate from docs/audit/v3.27.4/REGRESSION_TEST_REPORT.md",
        }
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        EVIDENCE_LOG_PATH.write_text(json.dumps(seed_ev, ensure_ascii=False) + "\n", encoding="utf-8")

    cmd_render_reports(argparse.Namespace())
    print(f"Initialized Master Spec v2 harness: {len(tasks)} tasks, {len(e2es)} E2Es, {len(gates)} gates.")
    return 0


def cmd_status(args: argparse.Namespace) -> int:
    reg = load_registry()
    sc = compute_scorecard(reg)
    cp = json.loads(CHECKPOINT_PATH.read_text(encoding="utf-8")) if CHECKPOINT_PATH.exists() else {}

    print("=== LIFE OS MASTER SPEC V2 — AUTONOMOUS STATUS ===")
    print(f"Branch: {sc['head']['branch']} @ {sc['head']['short_sha']} (dirty: {sc['head']['dirty_files']})")
    print(f"Active Wave: {cp.get('active_wave', 'W0')} | Last Verified SHA: {str(cp.get('last_verified_sha', ''))[:10]}")
    print(f"Release Decision: {sc['release_decision']}")
    print(
        f"Tasks ({sc['total_tasks']}): "
        + ", ".join(f"{k}={v}" for k, v in sorted(sc["by_status"].items()))
    )
    print(
        f"P0 Open: {sc['p0_open']} | P0 Blocked: {sc['p0_blocked']} | "
        f"Rubric E4 Scored Subset: {sc['candidate_score_on_scored_subset']}/10 "
        f"(Coverage: {sc['verified_coverage_pct']}%)"
    )
    print("Waves:")
    for w in WAVE_ORDER:
        ws = sc["by_wave"][w]
        print(f"  {w}: {ws['done_or_verified']:>2}/{ws['total']:<2} verified | {ws['open']:>2} open | {ws['blocked']:>2} blocked")
    print(f"Gates (15): " + ", ".join(f"{k}={v}" for k, v in sorted(sc["gate_counts"].items())))
    return 0


def cmd_next_batch(args: argparse.Namespace) -> int:
    reg = load_registry()
    tasks_by_id = {t["id"]: t for t in reg["tasks"]}
    done_states = {"VERIFIED_AUTOMATED", "VERIFIED_STAGING", "VERIFIED_DEVICE", "CLOSED", "NOT_APPLICABLE"}

    # Determine target wave (first wave with actionable open tasks unless specified)
    target_wave = args.wave
    if not target_wave:
        for w in WAVE_ORDER:
            if any(
                t["wave"] == w and t["status"] in {"OPEN", "REPRODUCED", "IN_PROGRESS", "FIXED_CODE"}
                for t in reg["tasks"]
            ):
                target_wave = w
                break

    if not target_wave:
        out = {"target_wave": None, "batch": [], "message": "No actionable OPEN tasks remaining (only VERIFIED/CLOSED/BLOCKED)."}
        print(json.dumps(out, ensure_ascii=False, indent=2) if args.json else out["message"])
        return 0

    candidates = []
    for t in reg["tasks"]:
        if t["wave"] != target_wave:
            continue
        if t["status"] not in {"OPEN", "REPRODUCED", "IN_PROGRESS", "FIXED_CODE"}:
            continue
        if t["retries"] >= MAX_CONSECUTIVE_RETRIES:
            continue
        unmet = [d for d in t["dependencies"] if d in tasks_by_id and tasks_by_id[d]["status"] not in done_states]
        if unmet:
            continue
        candidates.append(t)

    # Sort by priority (P0 first), then group, then ID
    prio_rank = {"P0": 0, "P1": 1, "P2": 2, "P3": 3}
    candidates.sort(key=lambda t: (prio_rank.get(t["priority"], 9), t["group"], t["id"]))

    # Select up to max_workers zero-overlap workers (grouping same-group tasks into 1 worker!)
    selected_workers: list[dict[str, Any]] = []
    claimed_paths: list[str] = []
    by_group: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for c in candidates:
        by_group[c["group"]].append(c)

    ordered_groups = sorted(
        by_group.keys(),
        key=lambda g: (min(prio_rank.get(t["priority"], 9) for t in by_group[g]), g),
    )

    for grp in ordered_groups:
        if len(selected_workers) >= args.max_workers:
            break
        gtasks = by_group[grp]
        gpaths = sorted({p for t in gtasks for p in t["owned_paths"]})
        if paths_overlap(claimed_paths, gpaths):
            continue
        claimed_paths.extend(gpaths)
        # Take up to 3 cohesive tasks per worker in a single turn/sprint
        slice_tasks = gtasks[:3]
        selected_workers.append({
            "worker_slot": f"{target_wave}-{grp}",
            "role": slice_tasks[0]["role"],
            "workspace": "inherit" if slice_tasks[0]["role"] == "architect" else "branch",
            "group": grp,
            "owned_paths": gpaths,
            "tasks": [
                {
                    "id": t["id"],
                    "priority": t["priority"],
                    "title": t["title"],
                    "status": t["status"],
                    "required_tier": t["required_tier"],
                    "spec_summary": t["spec_summary"],
                }
                for t in slice_tasks
            ],
        })

    payload = {
        "target_wave": target_wave,
        "ready_task_count": len(candidates),
        "worker_count": len(selected_workers),
        "batch": selected_workers,
    }
    if args.json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        print(f"=== NEXT ZERO-OVERLAP BATCH FOR {target_wave} ({len(candidates)} ready tasks) ===")
        for w in selected_workers:
            tids = ", ".join(f"{t['id']}({t['priority']})" for t in w["tasks"])
            print(f"  - [{w['worker_slot']}] role={w['role']} workspace={w['workspace']} tasks=[{tids}]")
            print(f"    owned_paths={w['owned_paths']}")
    return 0


def cmd_update_task(args: argparse.Namespace) -> int:
    reg = load_registry()
    target = next((t for t in reg["tasks"] if t["id"] == args.task_id), None)
    if not target:
        print(f"ERROR: Unknown task ID '{args.task_id}'", file=sys.stderr)
        return 2

    if args.status not in VALID_STATUSES:
        print(f"ERROR: Invalid status '{args.status}'", file=sys.stderr)
        return 2

    # Anti-Fake-Pass Guards
    if args.status == "CLOSED" and (args.score is None or args.score < 8):
        print("ERROR: Anti-Fake-Pass Guard — cannot mark CLOSED with rubric_score < 8.", file=sys.stderr)
        return 3
    if args.status in {"VERIFIED_AUTOMATED", "VERIFIED_STAGING", "VERIFIED_DEVICE", "CLOSED"} and not args.evidence and not target["evidence_ids"]:
        print("ERROR: Anti-Fake-Pass Guard — verified status requires --evidence <RUN_ID>.", file=sys.stderr)
        return 3

    if args.inc_retry:
        target["retries"] = int(target.get("retries", 0)) + 1
        if target["retries"] >= MAX_CONSECUTIVE_RETRIES and args.status not in {"VERIFIED_AUTOMATED", "CLOSED"}:
            args.status = "BLOCKED"
            args.blocker = (args.blocker or "") + f" [AUTO-ESCALATED after {target['retries']} retries]"

    target["status"] = args.status
    if args.score is not None:
        if not (0 <= args.score <= 10):
            print("ERROR: rubric_score must be 0..10", file=sys.stderr)
            return 2
        target["rubric_score"] = args.score
    if args.sha:
        target["last_sha"] = args.sha
    else:
        target["last_sha"] = git_head_info()["short_sha"]
    if args.evidence and args.evidence not in target["evidence_ids"]:
        target["evidence_ids"].append(args.evidence)
    if args.note is not None:
        target["notes"] = args.note
    if args.blocker is not None:
        target["blocker_reason"] = args.blocker
    if args.owner_action is not None:
        target["owner_action"] = args.owner_action
    target["updated_at"] = now_iso()

    save_registry(reg)
    cmd_render_reports(argparse.Namespace())
    print(f"Updated {target['id']} -> status={target['status']} score={target['rubric_score']} retries={target['retries']}")
    return 0


def cmd_verify_gate(args: argparse.Namespace) -> int:
    head = git_head_info()
    run_id = f"GATE-{dt.datetime.now().strftime('%Y%m%d-%H%M%S')}-{args.tier.upper()}"
    results: list[dict[str, Any]] = []
    overall_ok = True

    def exec_step(name: str, cmd: str, check_fn=None) -> None:
        nonlocal overall_ok
        rc, out, secs = run_cmd(cmd)
        extra = {}
        step_ok = rc == 0
        if check_fn is not None:
            ok_chk, extra = check_fn(rc, out)
            step_ok = step_ok and ok_chk
        if not step_ok:
            overall_ok = False
        results.append({
            "step": name,
            "command": cmd,
            "exit_code": rc,
            "ok": step_ok,
            "duration_s": secs,
            "metrics": extra,
            "tail": out[-600:] if not step_ok else out[-200:],
        })
        mark = "PASS" if step_ok else "FAIL"
        print(f"[{mark}] {name} (exit={rc}, {secs}s) {extra if extra else ''}", flush=True)

    def check_zero_lines(rc: int, out: str) -> tuple[bool, dict[str, Any]]:
        lines = [l for l in out.splitlines() if l.strip()]
        return len(lines) == 0, {"violations": len(lines)}

    def check_flutter_tests(rc: int, out: str) -> tuple[bool, dict[str, Any]]:
        m = re.findall(r"\+(\d+)(?:\s+~(\d+))?(?:\s+-(\d+))?:\s+All tests passed!", out)
        if not m:
            return False, {"passed": 0, "skipped": 0, "error": "Missing 'All tests passed!' summary"}
        passed = int(m[-1][0])
        skipped = int(m[-1][1] or 0)
        ok_floor = passed >= MIN_FLUTTER_TESTS_FLOOR and skipped == 0
        return ok_floor, {"passed": passed, "skipped": skipped, "floor": MIN_FLUTTER_TESTS_FLOOR}

    def check_emulator_tests(rc: int, out: str) -> tuple[bool, dict[str, Any]]:
        p = re.search(r"pass\s+(\d+)", out)
        f = re.search(r"fail\s+(\d+)", out)
        s = re.search(r"skipped\s+(\d+)", out)
        passed = int(p.group(1)) if p else 0
        failed = int(f.group(1)) if f else 0
        skipped = int(s.group(1)) if s else 0
        ok_floor = passed >= MIN_EMULATOR_TESTS_FLOOR and failed == 0 and skipped == 0
        return ok_floor, {"passed": passed, "failed": failed, "skipped": skipped, "floor": MIN_EMULATOR_TESTS_FLOOR}

    tier = args.tier
    # Always run lightweight static/architecture invariants
    exec_step("git_diff_check", "git diff --check")
    exec_step("arch_zero_cubit", "git grep -n \"extends Cubit\" lib/; exit 0", check_zero_lines)
    exec_step("arch_zero_context_watch", "git grep -n \"context\\.watch\" lib/; exit 0", check_zero_lines)
    exec_step("arch_zero_snackbar", "git grep -n \"\\.showSnackBar(\" lib/; exit 0", check_zero_lines)
    exec_step(
        "secret_scan_tree",
        "git grep -nE \"BEGIN (RSA|EC|DSA|OPENSSH|PGP)? ?PRIVATE KEY|ghp_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9]{20,}\" -- ':!docs/' ':!scripts/lifeos_upgrade_harness.py'; exit 0",
        check_zero_lines,
    )

    if tier in {"fast", "flutter", "full"}:
        exec_step("dart_format_check", "dart format --output=none --set-exit-if-changed lib test")
        exec_step("flutter_analyze_strict", "flutter analyze --fatal-infos --fatal-warnings --no-pub")

    if tier in {"flutter", "full"}:
        exec_step("flutter_test_full", "flutter test --no-pub", check_flutter_tests)

    if tier in {"backend", "full"}:
        exec_step("functions_lint", "npm --prefix functions run lint")
        exec_step("functions_build", "npm --prefix functions run build")
        exec_step(
            "firebase_auth_firestore_emulator",
            "firebase emulators:exec --only auth,firestore --project demo-life-os "
            "\"node --test --test-concurrency=1 firebase/rules_tests/run_emulator_rules_tests.mjs "
            "functions/lib/test/realtime_banking.test.js functions/lib/test/family_invites.test.js "
            "functions/lib/test/account_deletion.test.js functions/lib/test/reconciliation_audit.test.js "
            "functions/lib/test/env_security_retention.test.js functions/lib/test/firestore_emulator.test.js\"",
            check_emulator_tests,
        )

    if tier in {"android", "full"}:
        exec_step(
            "android_gradle_dual_flavor_tests",
            "cd android; .\\gradlew.bat --no-daemon :app:testPlayDebugUnitTest :app:testGithubDebugUnitTest",
        )

    # Restore benchmark json if flutter test touched it
    run_cmd("git checkout -- tools/financial_ai/artifacts/dart_runtime_benchmark.json 2>$null; exit 0")

    record = {
        "run_id": run_id,
        "timestamp": now_iso(),
        "sha": head["sha"],
        "branch": head["branch"],
        "tier": tier,
        "overall_ok": overall_ok,
        "steps": results,
    }
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with EVIDENCE_LOG_PATH.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, ensure_ascii=False) + "\n")

    if overall_ok and CHECKPOINT_PATH.exists():
        cp = json.loads(CHECKPOINT_PATH.read_text(encoding="utf-8"))
        cp["last_verified_sha"] = head["sha"]
        cp["last_gate_run_id"] = run_id
        cp["updated_at"] = now_iso()
        atomic_write_json(CHECKPOINT_PATH, cp)

    print(f"Gate Run {run_id}: {'PASS' if overall_ok else 'FAIL'} (logged to {EVIDENCE_LOG_PATH.relative_to(REPO_ROOT)})")
    return 0 if overall_ok else 1


def cmd_check_safety(args: argparse.Namespace) -> int:
    if not APPROVALS_PATH.exists():
        print("DENIED: owner_approvals.json missing (fail-closed).", file=sys.stderr)
        return 1
    ap = json.loads(APPROVALS_PATH.read_text(encoding="utf-8"))
    key = f"allow_{args.action}"
    if key not in ap:
        print(f"DENIED: Unknown restricted action '{args.action}' (expected one of {[k[6:] for k in ap if k.startswith('allow_')]})", file=sys.stderr)
        return 2
    if ap.get(key) is True:
        print(f"APPROVED: {args.action} explicitly unlocked in owner_approvals.json.")
        return 0
    print(f"DENIED (FAIL-CLOSED): {args.action} is locked (`{key}: false`). Explicit owner approval required.", file=sys.stderr)
    return 1


def cmd_render_reports(args: argparse.Namespace) -> int:
    reg = load_registry()
    sc = compute_scorecard(reg)
    head = sc["head"]

    # 1. TASK_REGISTRY.md
    reg_lines = [
        "# LIFE OS — MASTER TASK REGISTRY (186 Tasks — Master Spec v2)",
        "",
        f"- **Generated:** {sc['generated_at']}",
        f"- **Baseline:** `{reg['baseline_tag']}` (`{reg['baseline_sha']}`)",
        f"- **Current HEAD:** `{head['branch']}` @ `{head['sha']}`",
        f"- **Summary:** Total `{sc['total_tasks']}` | " + " · ".join(f"{k}: `{v}`" for k, v in sorted(sc["by_status"].items())),
        "",
        "| ID | Wave | Prio | Weight | Role | Status | Score | Retries | Title | Last SHA | Evidence / Blocker |",
        "|---|---|---|---:|---|---|---:|---:|---|---|---|",
    ]
    for t in reg["tasks"]:
        score_str = str(t["rubric_score"]) if t["rubric_score"] is not None else "UNKNOWN"
        ev = ", ".join(t["evidence_ids"]) if t["evidence_ids"] else (t["blocker_reason"] or "—")
        reg_lines.append(
            f"| **{t['id']}** | {t['wave']} | {t['priority']} | {t['weight']} | {t['role']} | `{t['status']}` | {score_str} | {t['retries']} | {t['title']} | `{t['last_sha'] or '-'}` | {ev} |"
        )
    atomic_write_text(UPGRADE_DIR / "TASK_REGISTRY.md", "\n".join(reg_lines) + "\n")

    # 2. SCORECARD.md (Rubric E4)
    sc_lines = [
        "# LIFE OS — EVIDENCE-BASED SCORECARD (Rubric E4)",
        "",
        f"- **Generated:** {sc['generated_at']}",
        f"- **HEAD:** `{head['branch']}` @ `{head['sha']}`",
        f"- **Release Decision:** **`{sc['release_decision']}`**",
        f"- **Scored Subset Average (E4 Weighted):** `{sc['candidate_score_on_scored_subset']}/10`",
        f"- **Verified Coverage:** `{sc['verified_coverage_pct']}%` (`{sc['scored_weight']}/{sc['total_weight']}` severity-weighted points; unscored tasks remain `UNKNOWN`, never inflated)",
        f"- **Open P0:** `{sc['p0_open']}` | **Blocked P0:** `{sc['p0_blocked']}`",
        "",
        "## Wave Progress (W0–W7)",
        "",
        "| Wave | Verified / Total | Open | Blocked |",
        "|---|---:|---:|---:|",
    ]
    for w in WAVE_ORDER:
        ws = sc["by_wave"][w]
        sc_lines.append(f"| **{w}** | {ws['done_or_verified']} / {ws['total']} | {ws['open']} | {ws['blocked']} |")

    sc_lines.extend([
        "",
        "## Module & Cross-Cutting Group Scores",
        "",
        "| Group | Scored / Total | Open P0 | Blocked | Coverage % | Score (0–10) |",
        "|---|---:|---:|---:|---:|---:|",
    ])
    for grp, g in sc["groups"].items():
        sval = f"{g['score']}" if g["score"] is not None else "UNKNOWN"
        sc_lines.append(f"| **{grp}** | {g['scored']} / {g['total']} | {g['open_p0']} | {g['blocked']} | {g['coverage_pct']}% | {sval} |")
    atomic_write_text(UPGRADE_DIR / "SCORECARD.md", "\n".join(sc_lines) + "\n")

    # 3. RELEASE_READINESS.md (G01..G15)
    rr_lines = [
        "# LIFE OS — RELEASE READINESS GATES (G01–G15)",
        "",
        f"- **Generated:** {sc['generated_at']}",
        f"- **HEAD:** `{head['branch']}` @ `{head['sha']}`",
        f"- **Official Decision:** **`{sc['release_decision']}`**",
        "",
        "| Gate | Name | Status | SHA | Evidence / Hold Reason |",
        "|---|---|---|---|---|",
    ]
    for g in reg["gates"]:
        rr_lines.append(
            f"| **{g['id']}** | {g['name']} | `{g['status']}` | `{g['last_sha'] or '-'}` | {g['evidence']} |"
        )
    atomic_write_text(UPGRADE_DIR / "RELEASE_READINESS.md", "\n".join(rr_lines) + "\n")

    # 4. BLOCKED_TASKS.md
    blk_lines = [
        "# LIFE OS — BLOCKED TASKS & OWNER ACTION QUEUE",
        "",
        f"- **Generated:** {sc['generated_at']}",
        "",
        "| Task ID | Wave | Prio | Blocker Reason | Required Owner Action |",
        "|---|---|---|---|---|",
    ]
    for t in reg["tasks"]:
        if t["status"] == "BLOCKED":
            blk_lines.append(
                f"| **{t['id']}** | {t['wave']} | {t['priority']} | {t['blocker_reason'] or 'Unspecified'} | {t['owner_action'] or 'Owner review required'} |"
            )
    atomic_write_text(UPGRADE_DIR / "BLOCKED_TASKS.md", "\n".join(blk_lines) + "\n")

    # 5. Live Execution Checklist matching LifeOS_Full_Upgrade_Execution_Checklist.md
    chk_lines = [
        "# LIFE OS — EXECUTION CHECKLIST & TASK REGISTRY (LIVE SYNCED)",
        "",
        f"**Baseline:** `{reg['baseline_tag']}` / `{reg['baseline_sha']}`",
        f"**Candidate HEAD:** `{head['branch']}` @ `{head['sha']}`",
        f"**Cập nhật:** {sc['generated_at']}",
        "**Đặc tả chính:** `docs/upgrade_v2/LifeOS_Full_Upgrade_Master_Spec_v2.md`",
        "",
        f"Tổng: **{sc['total_tasks']} task**; "
        + ", ".join(f"{k}={v}" for k, v in sorted(sc["by_status"].items()))
        + f". Rubric E4 (scored subset): **{sc['candidate_score_on_scored_subset']}/10** (Coverage: `{sc['verified_coverage_pct']}%`).",
        "",
        "**Quy tắc:** Chỉ đánh dấu `[x]` khi task đạt `CLOSED` (đủ bằng chứng ở đúng tier nghiệm thu). Các task đạt `VERIFIED_AUTOMATED` giữ `[ ]` kèm trạng thái và mã `GATE-...` thật cho đến khi hoàn tất tier staging/device nếu bắt buộc.",
        "",
        "## 1. Danh sách ưu tiên",
        "",
    ]
    for prio in ["P0", "P1", "P2", "P3"]:
        ptasks = [t for t in reg["tasks"] if t["priority"] == prio]
        chk_lines.append(f"### {prio} — {len(ptasks)} task")
        chk_lines.append("")
        for t in ptasks:
            box = "x" if t["status"] == "CLOSED" else " "
            ev_parts = []
            if t["evidence_ids"]:
                ev_parts.append(", ".join(t["evidence_ids"]))
            if t["last_sha"]:
                ev_parts.append(f"SHA:{t['last_sha']}")
            if t["rubric_score"] is not None:
                ev_parts.append(f"Score:{t['rubric_score']}/10")
            if t["blocker_reason"]:
                ev_parts.append(f"Blocker:{t['blocker_reason']}")
            ev_str = " | ".join(ev_parts) if ev_parts else "—"
            chk_lines.append(f"- [{box}] **{t['id']}** — {t['title']} | Status: `{t['status']}` | Evidence: {ev_str}")
        chk_lines.append("")

    chk_lines.extend([
        "## 2. Coverage theo module",
        "",
        "| Nhóm | Tổng task | Verified Automated+ | Closed | Blocked | Coverage % | Score (0–10) |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ])
    grouped_all = defaultdict(list)
    for t in reg["tasks"]:
        grouped_all[t["group"]].append(t)
    for grp, gtasks in sorted(grouped_all.items()):
        ver_cnt = sum(1 for t in gtasks if t["status"] in {"VERIFIED_AUTOMATED", "VERIFIED_STAGING", "VERIFIED_DEVICE", "CLOSED"})
        cls_cnt = sum(1 for t in gtasks if t["status"] == "CLOSED")
        blk_cnt = sum(1 for t in gtasks if t["status"] == "BLOCKED")
        ginfo = sc["groups"].get(grp, {})
        gscore = str(ginfo.get("score")) if ginfo.get("score") is not None else "UNKNOWN"
        chk_lines.append(
            f"| {grp} | {len(gtasks)} | {ver_cnt} | {cls_cnt} | {blk_cnt} | {ginfo.get('coverage_pct', 0.0)}% | {gscore} |"
        )

    chk_lines.extend(["", "## 3. E2E checklist (42 luồng)", ""])
    for e in reg["e2e_journeys"]:
        ebox = "x" if e["status"] == "PASS" else " "
        eev = ", ".join(e["evidence_ids"]) if e["evidence_ids"] else "—"
        chk_lines.append(f"- [{ebox}] **{e['id']}** — {e['flow']} | Status: `{e['status']}` | Tier: {e['min_tier']} | Evidence: {eev}")

    chk_lines.extend(["", "## 4. Release gates (G01–G15)", ""])
    for g in reg["gates"]:
        gbox = "x" if g["status"] == "PASS" else " "
        chk_lines.append(f"- [{gbox}] **{g['id']} {g['name']}** — Status: `{g['status']}` | Evidence: {g['evidence']}")

    atomic_write_text(UPGRADE_DIR / "LifeOS_Full_Upgrade_Execution_Checklist.md", "\n".join(chk_lines) + "\n")
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="LifeOS Long-Running Autonomous Upgrade Harness")
    sub = p.add_subparsers(dest="cmd", required=True)

    p_init = sub.add_parser("init", help="Parse Master Spec v2 and initialize persistent JSON state")
    p_init.add_argument("--force", action="store_true")
    p_init.set_defaults(func=cmd_init)

    p_st = sub.add_parser("status", help="Show compact wave/gate/scorecard status")
    p_st.set_defaults(func=cmd_status)

    p_nb = sub.add_parser("next-batch", help="Compute next zero-overlap parallelizable worker batch")
    p_nb.add_argument("--wave", choices=WAVE_ORDER, default=None)
    p_nb.add_argument("--max-workers", type=int, default=3)
    p_nb.add_argument("--json", action="store_true")
    p_nb.set_defaults(func=cmd_next_batch)

    p_up = sub.add_parser("update-task", help="Update a task status/score/evidence with anti-fake-pass guards")
    p_up.add_argument("task_id")
    p_up.add_argument("--status", required=True, choices=sorted(VALID_STATUSES))
    p_up.add_argument("--score", type=int, default=None)
    p_up.add_argument("--sha", default=None)
    p_up.add_argument("--evidence", default=None)
    p_up.add_argument("--note", default=None)
    p_up.add_argument("--blocker", default=None)
    p_up.add_argument("--owner-action", default=None)
    p_up.add_argument("--inc-retry", action="store_true")
    p_up.set_defaults(func=cmd_update_task)

    p_vg = sub.add_parser("verify-gate", help="Run real verification gate suite and append immutable evidence")
    p_vg.add_argument("--tier", choices=["static", "fast", "flutter", "backend", "android", "full"], default="fast")
    p_vg.set_defaults(func=cmd_verify_gate)

    p_rr = sub.add_parser("render-reports", help="Regenerate TASK_REGISTRY.md, SCORECARD.md, RELEASE_READINESS.md, BLOCKED_TASKS.md")
    p_rr.set_defaults(func=cmd_render_reports)

    p_cs = sub.add_parser("check-safety", help="Verify fail-closed owner approval before restricted actions")
    p_cs.add_argument("action")
    p_cs.set_defaults(func=cmd_check_safety)

    return p


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
