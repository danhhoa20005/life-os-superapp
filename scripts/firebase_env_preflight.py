#!/usr/bin/env python3
"""
LifeOS — Firebase Environment Isolation & Fail-Closed Preflight Gate (X13.01)

Verifies environment boundaries before running emulator tests or cloud Firebase actions:
- `emulator` (default): enforces `demo-*` project ID and zero overlap with production.
- `staging` / `production`: DENIED fail-closed (exit code 2) unless BOTH `--allow-cloud`
  is explicitly passed AND `docs/upgrade_v2/state/owner_approvals.json` has the matching
  owner approval flag enabled (`allow_firebase_staging_deploy` / `allow_firebase_prod_deploy`),
  AND `--project` satisfies strict dev/staging/prod separation.
- Scans git-tracked and staged files to guarantee zero `.env`, service account JSON,
  keystore, or private key files are tracked in the working tree.

Exit codes:
  0 — Preflight passed
  1 — Configuration, environment isolation, or tracked-secret violation
  2 — Denied by fail-closed owner safety lock
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

REPO_ROOT = Path(__file__).resolve().parent.parent
APPROVALS_REL_PATH = Path("docs/upgrade_v2/state/owner_approvals.json")
FIREBASE_JSON_PATH = REPO_ROOT / "firebase.json"
FIREBASERC_PATH = REPO_ROOT / ".firebaserc"
FALLBACK_PROD_PROJECT_ID = "life-os-vn-2026"
FALLBACK_EMULATOR_PROJECT_ID = "demo-life-os"
PROJECT_ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{2,62}[a-z0-9]$")

SECRET_BASENAME_EXCEPTIONS = (".example", ".template", ".sample")
PRIVATE_KEY_EXTENSIONS = (".pem", ".p12", ".pfx", ".jks", ".keystore", ".key")
_PEM_PREFIX = "-----" + "BEGIN "
_PEM_SUFFIX = " KEY-----"
PRIVATE_KEY_MARKERS = (
    _PEM_PREFIX + "PRIVATE" + _PEM_SUFFIX,
    _PEM_PREFIX + "RSA PRIVATE" + _PEM_SUFFIX,
    _PEM_PREFIX + "EC PRIVATE" + _PEM_SUFFIX,
    _PEM_PREFIX + "OPENSSH PRIVATE" + _PEM_SUFFIX,
)


def _run_git(args: list[str]) -> tuple[int, bytes]:
    proc = subprocess.run(
        ["git", *args],
        cwd=str(REPO_ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        check=False,
    )
    return proc.returncode, proc.stdout


def _git_metadata() -> dict[str, str]:
    def _read_text(cmd: list[str], default: str = "UNKNOWN") -> str:
        rc, out = _run_git(cmd)
        if rc != 0:
            return default
        val = out.decode("utf-8", errors="replace").strip()
        return val or default

    return {
        "branch": _read_text(["rev-parse", "--abbrev-ref", "HEAD"]),
        "sha": _read_text(["rev-parse", "HEAD"]),
        "short_sha": _read_text(["rev-parse", "--short", "HEAD"]),
    }


def _collect_tracked_and_staged_files() -> tuple[bool, list[str], str]:
    seen: set[str] = set()
    files: list[str] = []
    for git_args in (["ls-files", "-z"], ["diff", "--cached", "--name-only", "-z"]):
        rc, raw = _run_git(git_args)
        if rc != 0:
            return False, [], f"git {' '.join(git_args)} failed with exit code {rc}"
        for item in raw.split(b"\x00"):
            if not item:
                continue
            rel = item.decode("utf-8", errors="replace").replace("\\", "/")
            if rel not in seen:
                seen.add(rel)
                files.append(rel)
    return True, sorted(files), ""


def _is_env_secret_file(rel_path: str) -> bool:
    name = Path(rel_path).name.lower()
    if any(name.endswith(ext) for ext in SECRET_BASENAME_EXCEPTIONS):
        return False
    return name == ".env" or name.startswith(".env.")


def _is_service_account_filename(rel_path: str) -> bool:
    name = Path(rel_path).name.lower()
    if any(name.endswith(ext) for ext in SECRET_BASENAME_EXCEPTIONS):
        return False
    if name == "google-services.json.secret":
        return True
    if name.endswith(".json") and (
        "service-account" in name
        or "service_account" in name
        or "firebase-adminsdk" in name
    ):
        return True
    return False


def _is_private_key_filename(rel_path: str) -> bool:
    norm = rel_path.replace("\\", "/").lower()
    name = Path(norm).name
    if any(name.endswith(ext) for ext in SECRET_BASENAME_EXCEPTIONS):
        return False
    if name in ("key.properties", "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa"):
        return True
    if any(name.endswith(ext) for ext in PRIVATE_KEY_EXTENSIONS):
        return True
    return False


def _json_contains_service_account_key(abs_path: Path) -> bool:
    try:
        if not abs_path.is_file() or abs_path.stat().st_size > 2 * 1024 * 1024:
            return False
        raw = abs_path.read_text(encoding="utf-8", errors="replace")
        parsed = json.loads(raw)
    except Exception:
        return False
    if not isinstance(parsed, dict):
        return False
    if parsed.get("type") == "service_account":
        return True
    pk = parsed.get("private_key")
    if isinstance(pk, str) and any(marker in pk for marker in PRIVATE_KEY_MARKERS):
        return True
    return False


def _scan_working_tree_secrets() -> dict[str, Any]:
    ok, tracked_files, git_err = _collect_tracked_and_staged_files()
    if not ok:
        return {
            "clean": False,
            "tracked_files_scanned": 0,
            "violations": [{"path": "<git>", "reason": git_err}],
        }

    violations: list[dict[str, str]] = []
    for rel in tracked_files:
        if _is_env_secret_file(rel):
            violations.append({"path": rel, "reason": "tracked_env_file"})
            continue
        if _is_service_account_filename(rel):
            violations.append({"path": rel, "reason": "tracked_service_account_file"})
            continue
        if _is_private_key_filename(rel):
            violations.append({"path": rel, "reason": "tracked_private_key_or_keystore"})
            continue
        if rel.lower().endswith(".json"):
            if _json_contains_service_account_key(REPO_ROOT / rel):
                violations.append({"path": rel, "reason": "tracked_service_account_json_payload"})

    return {
        "clean": len(violations) == 0,
        "tracked_files_scanned": len(tracked_files),
        "violations": violations,
    }


def _discover_known_production_projects() -> list[str]:
    found: set[str] = {FALLBACK_PROD_PROJECT_ID}
    if FIREBASE_JSON_PATH.is_file():
        try:
            data = json.loads(FIREBASE_JSON_PATH.read_text(encoding="utf-8"))
            flutter_cfg = data.get("flutter", {}) if isinstance(data, dict) else {}
            platforms = flutter_cfg.get("platforms", {}) if isinstance(flutter_cfg, dict) else {}
            if isinstance(platforms, dict):
                for key, cfg in platforms.items():
                    if not isinstance(cfg, dict):
                        continue
                    if key == "dart":
                        for target_cfg in cfg.values():
                            if isinstance(target_cfg, dict):
                                pid = target_cfg.get("projectId")
                                if isinstance(pid, str) and pid.strip():
                                    found.add(pid.strip())
                    else:
                        default_cfg = cfg.get("default")
                        if isinstance(default_cfg, dict):
                            pid = default_cfg.get("projectId")
                            if isinstance(pid, str) and pid.strip():
                                found.add(pid.strip())
        except Exception:
            pass
    return sorted(found)


def _default_emulator_project() -> str:
    if FIREBASERC_PATH.is_file():
        try:
            data = json.loads(FIREBASERC_PATH.read_text(encoding="utf-8"))
            projects = data.get("projects", {}) if isinstance(data, dict) else {}
            default_id = projects.get("default") if isinstance(projects, dict) else None
            if isinstance(default_id, str) and default_id.strip():
                return default_id.strip()
        except Exception:
            pass
    return FALLBACK_EMULATOR_PROJECT_ID


def _read_owner_approvals() -> tuple[bool, dict[str, Any], str]:
    path = REPO_ROOT / APPROVALS_REL_PATH
    if not path.is_file():
        return False, {}, f"Missing owner approvals file: {APPROVALS_REL_PATH.as_posix()}"
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        return False, {}, f"Unreadable owner approvals JSON: {exc}"
    if not isinstance(data, dict):
        return False, {}, "Owner approvals JSON root must be an object."
    return True, data, ""


def _is_owner_flag_approved(
    approvals: dict[str, Any],
    primary_key: str,
    alias_key: str,
) -> bool:
    if primary_key in approvals:
        if approvals.get(primary_key) is not True:
            return False
        if alias_key in approvals and approvals.get(alias_key) is False:
            return False
        return True
    return approvals.get(alias_key) is True


def run_preflight(
    target: str,
    project: str | None,
    allow_cloud: bool,
) -> dict[str, Any]:
    git_info = _git_metadata()
    known_prod_ids = _discover_known_production_projects()
    approvals_ok, approvals, approvals_err = _read_owner_approvals()
    configured_staging_id = (
        str(approvals.get("staging_project_id", "")).strip() if approvals_ok else ""
    )
    staging_flag = _is_owner_flag_approved(
        approvals, "allow_firebase_staging_deploy", "allow_staging_deploy"
    )
    prod_flag = _is_owner_flag_approved(
        approvals, "allow_firebase_prod_deploy", "allow_production_rollout"
    )
    secret_scan = _scan_working_tree_secrets()

    resolved_project = (
        project.strip()
        if isinstance(project, str) and project.strip()
        else (_default_emulator_project() if target == "emulator" else "")
    )

    checks: list[dict[str, Any]] = []
    exit_code = 0
    decision = "ALLOW_EMULATOR"
    reason = "Local emulator environment verified with demo-* project and clean working tree."

    # 1. Target & Project ID isolation validation (Config error => exit 1)
    isolation_ok = True
    isolation_detail = ""
    if not resolved_project:
        isolation_ok = False
        isolation_detail = f"--project is required when target is '{target}'."
    elif not PROJECT_ID_RE.match(resolved_project):
        isolation_ok = False
        isolation_detail = f"Project ID '{resolved_project}' is not a valid Firebase project identifier."
    elif target == "emulator":
        if not resolved_project.startswith("demo-"):
            isolation_ok = False
            isolation_detail = (
                f"Emulator target requires project ID starting with 'demo-' (got '{resolved_project}')."
            )
        elif resolved_project in known_prod_ids:
            isolation_ok = False
            isolation_detail = (
                f"Emulator target cannot point to production project '{resolved_project}'."
            )
        else:
            isolation_detail = f"Emulator project '{resolved_project}' uses isolated demo-* prefix."
    elif target == "staging":
        if resolved_project.startswith("demo-"):
            isolation_ok = False
            isolation_detail = (
                f"Staging target cannot use emulator 'demo-*' project ID ('{resolved_project}')."
            )
        elif resolved_project in known_prod_ids:
            isolation_ok = False
            isolation_detail = (
                f"Environment isolation breach: staging project '{resolved_project}' "
                "cannot equal production project."
            )
        else:
            isolation_detail = f"Staging project '{resolved_project}' is distinct from demo-* and production."
    elif target == "production":
        if resolved_project.startswith("demo-"):
            isolation_ok = False
            isolation_detail = (
                f"Production target cannot use emulator 'demo-*' project ID ('{resolved_project}')."
            )
        elif configured_staging_id and resolved_project == configured_staging_id:
            isolation_ok = False
            isolation_detail = (
                f"Environment isolation breach: production project '{resolved_project}' "
                "cannot equal configured staging project."
            )
        else:
            isolation_detail = f"Production project '{resolved_project}' is distinct from demo-* and staging."

    checks.append({
        "name": "target_isolation",
        "passed": isolation_ok,
        "detail": isolation_detail,
    })

    if not isolation_ok:
        exit_code = 1
        decision = "CONFIG_ERROR"
        reason = isolation_detail

    # 2. Owner safety lock check for cloud targets (Denied => exit 2)
    safety_ok = True
    safety_detail = "Emulator target does not require cloud deployment approval."
    if target in ("staging", "production"):
        if not approvals_ok:
            safety_ok = False
            safety_detail = f"Fail-closed: {approvals_err}"
        elif not allow_cloud:
            safety_ok = False
            safety_detail = (
                f"Fail-closed: target '{target}' requires explicit '--allow-cloud' flag "
                f"and owner approval in {APPROVALS_REL_PATH.as_posix()}."
            )
        elif target == "staging":
            if not staging_flag:
                safety_ok = False
                safety_detail = (
                    "Fail-closed: allow_firebase_staging_deploy is false in "
                    f"{APPROVALS_REL_PATH.as_posix()}."
                )
            elif not configured_staging_id:
                safety_ok = False
                safety_detail = (
                    "Fail-closed: staging_project_id is empty in "
                    f"{APPROVALS_REL_PATH.as_posix()}."
                )
            elif resolved_project and resolved_project != configured_staging_id:
                safety_ok = False
                safety_detail = (
                    f"Fail-closed: '--project {resolved_project}' does not match "
                    f"approved staging_project_id '{configured_staging_id}'."
                )
            else:
                safety_detail = (
                    f"Explicit '--allow-cloud' and owner staging approval verified for '{resolved_project}'."
                )
        elif target == "production":
            if not prod_flag:
                safety_ok = False
                safety_detail = (
                    "Fail-closed: allow_firebase_prod_deploy is false in "
                    f"{APPROVALS_REL_PATH.as_posix()}."
                )
            else:
                safety_detail = (
                    f"Explicit '--allow-cloud' and owner production approval verified for '{resolved_project}'."
                )

    checks.append({
        "name": "owner_safety_lock",
        "passed": safety_ok,
        "detail": safety_detail,
    })

    if exit_code == 0 and not safety_ok:
        exit_code = 2
        decision = "DENIED_BY_OWNER_SAFETY_LOCK"
        reason = safety_detail

    # 3. Tracked/staged secret hygiene scan
    secrets_ok = bool(secret_scan["clean"])
    secrets_detail = (
        f"Scanned {secret_scan['tracked_files_scanned']} tracked/staged files; 0 secret files found."
        if secrets_ok
        else f"Found {len(secret_scan['violations'])} tracked/staged secret file violation(s)."
    )
    checks.append({
        "name": "tracked_secrets_scan",
        "passed": secrets_ok,
        "detail": secrets_detail,
    })

    if exit_code == 0 and not secrets_ok:
        exit_code = 1
        decision = "TRACKED_SECRET_VIOLATION"
        reason = secrets_detail

    if exit_code == 0 and target in ("staging", "production"):
        decision = f"ALLOW_{target.upper()}"
        reason = f"Cloud target '{target}' ({resolved_project}) passed isolation, owner lock, and secret hygiene."

    return {
        "ok": exit_code == 0,
        "exit_code": exit_code,
        "decision": decision,
        "target": target,
        "project_id": resolved_project,
        "known_production_project_ids": known_prod_ids,
        "configured_staging_project_id": configured_staging_id,
        "allow_cloud_flag": allow_cloud,
        "owner_approvals": {
            "path": APPROVALS_REL_PATH.as_posix(),
            "present": approvals_ok,
            "allow_firebase_staging_deploy": staging_flag,
            "allow_firebase_prod_deploy": prod_flag,
        },
        "git": git_info,
        "working_tree_secrets": secret_scan,
        "checks": checks,
        "reason": reason,
    }


def _print_human_report(report: dict[str, Any]) -> None:
    print("=== LifeOS Firebase Environment Preflight (X13.01) ===")
    print(f"Target Environment : {report['target']}")
    print(f"Project ID         : {report['project_id'] or '<missing>'}")
    print(f"Git Branch / SHA   : {report['git']['branch']} @ {report['git']['short_sha']} ({report['git']['sha']})")
    print(
        f"Tracked Secrets    : {'CLEAN' if report['working_tree_secrets']['clean'] else 'VIOLATION'} "
        f"({report['working_tree_secrets']['tracked_files_scanned']} files scanned)"
    )
    print(
        f"Owner Safety Lock  : staging={report['owner_approvals']['allow_firebase_staging_deploy']}, "
        f"prod={report['owner_approvals']['allow_firebase_prod_deploy']}, "
        f"--allow-cloud={report['allow_cloud_flag']}"
    )
    for chk in report["checks"]:
        mark = "PASS" if chk["passed"] else "FAIL"
        print(f"  [{mark}] {chk['name']}: {chk['detail']}")
    if report["working_tree_secrets"]["violations"]:
        for v in report["working_tree_secrets"]["violations"]:
            print(f"  [SECRET_VIOLATION] {v['path']} ({v['reason']})", file=sys.stderr)
    print(f"Decision           : {report['decision']} (exit={report['exit_code']})")
    print(f"Reason             : {report['reason']}")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="LifeOS Firebase environment isolation & fail-closed preflight gate (X13.01)."
    )
    parser.add_argument(
        "--target",
        choices=("emulator", "staging", "production"),
        default="emulator",
        help="Target Firebase environment (default: emulator).",
    )
    parser.add_argument(
        "--project",
        default=None,
        help="Firebase project ID (defaults to .firebaserc default for emulator; required for staging/production).",
    )
    parser.add_argument(
        "--allow-cloud",
        action="store_true",
        help="Explicitly acknowledge cloud deployment intent (still requires owner_approvals.json flag=true).",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        dest="as_json",
        help="Emit machine-readable JSON output.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    report = run_preflight(
        target=args.target,
        project=args.project,
        allow_cloud=bool(args.allow_cloud),
    )
    if args.as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        _print_human_report(report)
    return int(report["exit_code"])


if __name__ == "__main__":
    raise SystemExit(main())
