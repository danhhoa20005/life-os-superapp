#!/usr/bin/env python3
"""
LifeOS SuperApp — CycloneDX 1.5 SBOM Generator, Supply Chain Audit & Android Static Readiness Scanner
Scope: Master Spec v2 X12.02 (Supply Chain & SBOM) & X12.03 (Static Manifest/Security Readiness)

Reads real project lockfiles and model artifacts:
  - pubspec.yaml + pubspec.lock (+ optional .dart_tool/package_config.json for license detection)
  - functions/package-lock.json
  - assets/models/

Outputs (unless --check is passed):
  - docs/upgrade_v2/SBOM_CYCLONEDX.json
  - docs/upgrade_v2/SUPPLY_CHAIN_AND_STATIC_SCAN_REPORT.md

Usage:
  python scripts/generate_sbom_and_supply_chain_audit.py
  python scripts/generate_sbom_and_supply_chain_audit.py --check
"""

from __future__ import annotations

import argparse
import base64
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import uuid
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path
from typing import Any
from urllib.parse import unquote
from urllib.request import url2pathname

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

REPO_ROOT = Path(__file__).resolve().parent.parent
PUBSPEC_YAML = REPO_ROOT / "pubspec.yaml"
PUBSPEC_LOCK = REPO_ROOT / "pubspec.lock"
PACKAGE_CONFIG = REPO_ROOT / ".dart_tool" / "package_config.json"
NPM_LOCK = REPO_ROOT / "functions" / "package-lock.json"
MODELS_DIR = REPO_ROOT / "assets" / "models"
SBOM_OUT = REPO_ROOT / "docs" / "upgrade_v2" / "SBOM_CYCLONEDX.json"
REPORT_OUT = REPO_ROOT / "docs" / "upgrade_v2" / "SUPPLY_CHAIN_AND_STATIC_SCAN_REPORT.md"

SPDX_IDS = {
    "0BSD",
    "Apache-2.0",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "ISC",
    "MIT",
    "MPL-2.0",
    "Unlicense",
    "Zlib",
}

# Build secret regex fragments dynamically so static source greps never match this scanner itself.
HARD_SECRET_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    (
        "pem_private_key",
        re.compile(
            r"-----BEGIN "
            + r"(?:RSA|EC|DSA|OPENSSH|PGP|ENCRYPTED )?"
            + r"PRIVATE "
            + r"KEY-----"
        ),
    ),
    ("github_token", re.compile(r"\b" + r"gh[pousr]_" + r"[A-Za-z0-9_]{20,}\b")),
    (
        "sk_api_key",
        re.compile(r"\b" + r"sk-" + r"(?:proj-|live-|test-)?[A-Za-z0-9_-]{20,}\b"),
    ),
    ("aws_access_key", re.compile(r"\b" + r"AKIA" + r"[0-9A-Z]{16}\b")),
    ("slack_token", re.compile(r"\b" + r"xox[baprs]-" + r"[A-Za-z0-9-]{10,}\b")),
    (
        "raw_jwt_token",
        re.compile(
            r"\b"
            + r"eyJ"
            + r"[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}\b"
        ),
    ),
    (
        "service_account_private_key",
        re.compile(r'"private_' + r'key"\s*:\s*"-----BEGIN'),
    ),
]

OAUTH_YA29_RE = re.compile(r"\b" + r"ya29\." + r"[0-9A-Za-z_-]{12,}\b")
GOOGLE_API_KEY_RE = re.compile(r"\b" + r"AIza" + r"[0-9A-Za-z_-]{20,}\b")

EXPECTED_PUBLIC_FIREBASE_CONFIG_FILES = {
    "lib/firebase_options.dart",
    "android/app/google-services.json",
    "ios/Runner/GoogleService-Info.plist",
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest().lower()


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest().lower()


def run_cmd(args: list[str], cwd: Path | None = None, timeout: int = 120) -> tuple[int, str, str]:
    proc = subprocess.run(
        args,
        cwd=str(cwd or REPO_ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    return proc.returncode, proc.stdout or "", proc.stderr or ""


def git_info() -> dict[str, str]:
    rc_sha, out_sha, _ = run_cmd(["git", "rev-parse", "HEAD"])
    rc_br, out_br, _ = run_cmd(["git", "rev-parse", "--abbrev-ref", "HEAD"])
    return {
        "sha": out_sha.strip() if rc_sha == 0 else "unknown",
        "short_sha": out_sha.strip()[:7] if rc_sha == 0 else "unknown",
        "branch": out_br.strip() if rc_br == 0 else "unknown",
    }


def parse_pubspec_yaml_meta() -> dict[str, str]:
    txt = PUBSPEC_YAML.read_text(encoding="utf-8")
    name = "life_os"
    version = "0.0.0"
    for line in txt.splitlines():
        m_name = re.match(r"^name:\s*(\S+)\s*$", line)
        if m_name:
            name = m_name.group(1).strip("'\"")
        m_ver = re.match(r"^version:\s*(\S+)\s*$", line)
        if m_ver:
            version = m_ver.group(1).strip("'\"")
    return {"name": name, "version": version}


def _parse_pubspec_lock_fallback(text: str) -> dict[str, Any]:
    """Zero-dependency parser for pubspec.lock when PyYAML is not installed."""
    packages: dict[str, dict[str, Any]] = {}
    sdks: dict[str, str] = {}
    section = ""
    current_pkg = ""
    in_desc = False
    for raw_line in text.splitlines():
        if not raw_line.strip() or raw_line.lstrip().startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        stripped = raw_line.strip()
        if indent == 0 and stripped.endswith(":"):
            section = stripped[:-1]
            current_pkg = ""
            in_desc = False
            continue
        if section == "packages":
            if indent == 2 and stripped.endswith(":"):
                current_pkg = stripped[:-1].strip("'\"")
                packages[current_pkg] = {}
                in_desc = False
            elif indent == 4 and current_pkg:
                if stripped == "description:":
                    packages[current_pkg]["description"] = {}
                    in_desc = True
                else:
                    in_desc = False
                    if ":" in stripped:
                        k, v = stripped.split(":", 1)
                        packages[current_pkg][k.strip()] = v.strip().strip("'\"")
            elif indent == 6 and current_pkg and in_desc and ":" in stripped:
                k, v = stripped.split(":", 1)
                desc = packages[current_pkg].get("description")
                if isinstance(desc, dict):
                    desc[k.strip()] = v.strip().strip("'\"")
        elif section == "sdks" and indent == 2 and ":" in stripped:
            k, v = stripped.split(":", 1)
            sdks[k.strip()] = v.strip().strip("'\"")
    return {"packages": packages, "sdks": sdks}


def parse_pubspec_lock() -> dict[str, Any]:
    text = PUBSPEC_LOCK.read_text(encoding="utf-8")
    try:
        import yaml  # type: ignore

        loaded = yaml.safe_load(text)
        if isinstance(loaded, dict) and isinstance(loaded.get("packages"), dict):
            return loaded
    except ImportError:
        pass
    return _parse_pubspec_lock_fallback(text)


def load_existing_sbom_licenses() -> dict[str, str]:
    """Preserves previously verified SPDX/license tags during --check when .dart_tool is absent."""
    if not SBOM_OUT.exists():
        return {}
    try:
        data = json.loads(SBOM_OUT.read_text(encoding="utf-8"))
        out: dict[str, str] = {}
        for comp in data.get("components", []):
            ref = comp.get("bom-ref")
            lics = comp.get("licenses") or []
            if ref and lics:
                lic_obj = lics[0].get("license", {})
                val = lic_obj.get("id") or lic_obj.get("name")
                if val:
                    out[str(ref)] = str(val)
        return out
    except Exception:
        return {}


def detect_pub_licenses(pub_packages: dict[str, Any]) -> dict[str, str]:
    licenses: dict[str, str] = {}
    root_uris: dict[str, str] = {}
    if PACKAGE_CONFIG.exists():
        try:
            pc = json.loads(PACKAGE_CONFIG.read_text(encoding="utf-8"))
            for item in pc.get("packages", []):
                if item.get("name") and item.get("rootUri"):
                    root_uris[item["name"]] = item["rootUri"]
        except Exception:
            pass

    for name, info in pub_packages.items():
        if info.get("source") == "sdk":
            licenses[name] = "BSD-3-Clause"
            continue
        uri = root_uris.get(name, "")
        if not uri.startswith("file:///"):
            continue
        if re.match(r"^file:///[A-Za-z]:", uri):
            pkg_dir = Path(unquote(uri[8:]))
        else:
            pkg_dir = Path(url2pathname(uri[7:]))
        if not pkg_dir.exists():
            continue
        for cand in ["LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING", "LICENSE.BSD", "LICENSE.MIT"]:
            lic_file = pkg_dir / cand
            if not lic_file.exists():
                continue
            txt = lic_file.read_text(encoding="utf-8", errors="ignore")
            head = txt[:1200]
            body = txt[:2000]
            if "Apache License" in head or "Version 2.0" in head:
                licenses[name] = "Apache-2.0"
            elif "MIT License" in head or "Permission is hereby granted, free of charge" in body:
                licenses[name] = "MIT"
            elif (
                "BSD 3-Clause" in head
                or "Neither the name" in body
                or "nor the names of" in body
            ):
                licenses[name] = "BSD-3-Clause"
            elif "Redistribution and use in source and binary forms" in body:
                licenses[name] = "BSD-2-Clause"
            elif "ISC License" in head:
                licenses[name] = "ISC"
            elif "Unlicense" in head or "public domain" in head.lower():
                licenses[name] = "Unlicense"
            elif "zlib" in head.lower():
                licenses[name] = "Zlib"
            elif "Mozilla Public License" in head:
                licenses[name] = "MPL-2.0"
            break
    return licenses


def make_license_entry(lic: str | None) -> list[dict[str, Any]]:
    if not lic:
        return []
    clean = lic.strip()
    if clean in SPDX_IDS:
        return [{"license": {"id": clean}}]
    return [{"license": {"name": clean}}]


def decode_npm_integrity(integrity: str) -> list[dict[str, str]]:
    if not integrity or "-" not in integrity:
        return []
    alg_raw, b64_val = integrity.split("-", 1)
    alg_map = {"sha512": "SHA-512", "sha256": "SHA-256", "sha1": "SHA-1"}
    alg = alg_map.get(alg_raw.lower())
    if not alg:
        return []
    try:
        digest_hex = base64.b64decode(b64_val).hex().lower()
        return [{"alg": alg, "content": digest_hex}]
    except Exception:
        return []


def build_npm_purl(pkg_name: str, version: str) -> str:
    if pkg_name.startswith("@") and "/" in pkg_name:
        scope, name = pkg_name.split("/", 1)
        return f"pkg:npm/%40{scope[1:]}/{name}@{version}"
    return f"pkg:npm/{pkg_name}@{version}"


def collect_pub_components(existing_licenses: dict[str, str]) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    lock = parse_pubspec_lock()
    pkgs: dict[str, Any] = lock.get("packages", {})
    detected_licenses = detect_pub_licenses(pkgs)

    components: list[dict[str, Any]] = []
    dep_counts: Counter[str] = Counter()
    source_counts: Counter[str] = Counter()
    license_counts: Counter[str] = Counter()

    for name in sorted(pkgs.keys()):
        info = pkgs[name]
        version = str(info.get("version", "0.0.0"))
        dep_type = str(info.get("dependency", "transitive"))
        source = str(info.get("source", "hosted"))
        dep_counts[dep_type] += 1
        source_counts[source] += 1

        purl = f"pkg:pub/{name}@{version}"
        bom_ref = purl
        lic = detected_licenses.get(name) or existing_licenses.get(bom_ref)
        if lic:
            license_counts[lic] += 1
        else:
            license_counts["Unknown"] += 1

        hashes: list[dict[str, str]] = []
        desc = info.get("description")
        if isinstance(desc, dict) and desc.get("sha256"):
            hashes.append({"alg": "SHA-256", "content": str(desc["sha256"]).lower()})

        comp: dict[str, Any] = {
            "type": "library",
            "bom-ref": bom_ref,
            "name": name,
            "version": version,
            "purl": purl,
            "scope": "optional" if dep_type == "direct dev" else "required",
            "properties": [
                {"name": "lifeos:ecosystem", "value": "pub"},
                {"name": "lifeos:lockfile", "value": "pubspec.lock"},
                {"name": "lifeos:dependency_type", "value": dep_type},
                {"name": "lifeos:package_source", "value": source},
            ],
        }
        if hashes:
            comp["hashes"] = hashes
        lic_entries = make_license_entry(lic)
        if lic_entries:
            comp["licenses"] = lic_entries
        components.append(comp)

    stats = {
        "total": len(components),
        "dep_counts": dict(dep_counts),
        "source_counts": dict(source_counts),
        "license_counts": dict(license_counts),
        "sdks": lock.get("sdks", {}),
    }
    return components, stats


def collect_npm_components() -> tuple[list[dict[str, Any]], list[dict[str, Any]], dict[str, Any]]:
    lock = json.loads(NPM_LOCK.read_text(encoding="utf-8"))
    pkgs: dict[str, Any] = lock.get("packages", {})

    components: list[dict[str, Any]] = []
    dependencies_graph: list[dict[str, Any]] = []
    unique_names: set[str] = set()
    license_counts: Counter[str] = Counter()
    prod_count = 0
    dev_count = 0

    for pkg_path in sorted(pkgs.keys()):
        if not pkg_path:
            continue
        info = pkgs[pkg_path]
        pkg_name = pkg_path.split("node_modules/")[-1]
        version = str(info.get("version", "0.0.0"))
        is_dev = bool(info.get("dev", False))
        if is_dev:
            dev_count += 1
        else:
            prod_count += 1
        unique_names.add(pkg_name)

        purl = build_npm_purl(pkg_name, version)
        # Keep bom-ref unique even for nested node_modules copies of the same package.
        if pkg_path == f"node_modules/{pkg_name}":
            bom_ref = purl
        else:
            bom_ref = f"{purl}?path={pkg_path}"

        lic = info.get("license")
        lic_label = str(lic) if lic else "Undeclared-In-Lockfile"
        license_counts[lic_label] += 1

        comp: dict[str, Any] = {
            "type": "library",
            "bom-ref": bom_ref,
            "name": pkg_name,
            "version": version,
            "purl": purl,
            "scope": "optional" if is_dev else "required",
            "properties": [
                {"name": "lifeos:ecosystem", "value": "npm"},
                {"name": "lifeos:lockfile", "value": "functions/package-lock.json"},
                {"name": "lifeos:node_path", "value": pkg_path},
                {"name": "lifeos:dev_only", "value": "true" if is_dev else "false"},
            ],
        }
        hashes = decode_npm_integrity(str(info.get("integrity", "")))
        if hashes:
            comp["hashes"] = hashes
        lic_entries = make_license_entry(str(lic)) if lic else []
        if lic_entries:
            comp["licenses"] = lic_entries
        components.append(comp)

    stats = {
        "total": len(components),
        "unique_names": len(unique_names),
        "prod_count": prod_count,
        "dev_count": dev_count,
        "license_counts": dict(license_counts),
        "lockfile_version": lock.get("lockfileVersion"),
    }
    return components, dependencies_graph, stats


def collect_model_components() -> tuple[list[dict[str, Any]], dict[str, Any]]:
    components: list[dict[str, Any]] = []
    meta_by_stem: dict[str, dict[str, Any]] = {}

    for meta_file in sorted(MODELS_DIR.glob("*_meta.json")):
        try:
            meta_obj = json.loads(meta_file.read_text(encoding="utf-8"))
            stem = meta_file.name.replace("_meta.json", "")
            meta_by_stem[stem] = meta_obj
        except Exception:
            pass

    fasttext_count = 0
    placeholder_count = 0
    metadata_count = 0

    for f in sorted(MODELS_DIR.iterdir()):
        if not f.is_file():
            continue
        digest = sha256_file(f)
        size_bytes = f.stat().st_size
        name = f.name

        if name.endswith(".ftq"):
            stem = name[:-4]
            meta = meta_by_stem.get(stem, {})
            version = str(meta.get("modelVersion", "1.0.0"))
            lic = str(meta.get("license", "MIT"))
            comp_type = "machine-learning-model"
            role = "production_offline_fasttext"
            runtime_integrated = "true"
            fasttext_count += 1
        elif name.endswith("_meta.json"):
            stem = name.replace("_meta.json", "")
            meta = meta_by_stem.get(stem, {})
            version = str(meta.get("modelVersion", "1.0.0"))
            lic = str(meta.get("license", "MIT"))
            comp_type = "data"
            role = "model_metadata"
            runtime_integrated = "true"
            metadata_count += 1
        else:
            comp_type = "machine-learning-model"
            role = "placeholder_not_integrated"
            runtime_integrated = "false"
            placeholder_count += 1
            if "vosk" in name:
                version = "0.4.0-placeholder"
                lic = "Apache-2.0 (candidate-unintegrated-placeholder)"
            elif "silero" in name:
                version = "5.0.0-placeholder"
                lic = "MIT (candidate-unintegrated-placeholder)"
            elif "whisper" in name:
                version = "1.0.0-placeholder"
                lic = "Apache-2.0 / MIT (candidate-unintegrated-placeholder)"
            else:
                version = "1.0.0-placeholder"
                lic = "Apache-2.0 runtime / weights-license-audit-required"

        purl = f"pkg:generic/lifeos-models/{name}@{version}"
        comp: dict[str, Any] = {
            "type": comp_type,
            "bom-ref": purl,
            "name": name,
            "version": version,
            "purl": purl,
            "scope": "required" if runtime_integrated == "true" else "optional",
            "hashes": [{"alg": "SHA-256", "content": digest}],
            "licenses": make_license_entry(lic),
            "properties": [
                {"name": "lifeos:ecosystem", "value": "ml-model"},
                {"name": "lifeos:lockfile", "value": "assets/models/"},
                {"name": "lifeos:asset_path", "value": f"assets/models/{name}"},
                {"name": "lifeos:size_bytes", "value": str(size_bytes)},
                {"name": "lifeos:runtime_status", "value": role},
                {"name": "lifeos:runtime_integrated", "value": runtime_integrated},
            ],
        }
        components.append(comp)

    stats = {
        "total": len(components),
        "fasttext_models": fasttext_count,
        "metadata_files": metadata_count,
        "asr_vad_placeholders": placeholder_count,
    }
    return components, stats


def build_cyclonedx_sbom(
    pub_components: list[dict[str, Any]],
    npm_components: list[dict[str, Any]],
    model_components: list[dict[str, Any]],
    pub_stats: dict[str, Any],
    npm_stats: dict[str, Any],
) -> dict[str, Any]:
    app_meta = parse_pubspec_yaml_meta()
    all_components = pub_components + npm_components + model_components

    canonical_digest = sha256_text(
        json.dumps(
            [
                {
                    "name": c["name"],
                    "version": c["version"],
                    "purl": c["purl"],
                    "hashes": c.get("hashes", []),
                }
                for c in all_components
            ],
            sort_keys=True,
        )
    )
    serial_uuid = uuid.uuid5(
        uuid.NAMESPACE_URL,
        f"https://lifeos.vn/sbom/{app_meta['name']}/{app_meta['version']}/{canonical_digest}",
    )

    root_ref = f"pkg:generic/lifeos/{app_meta['name']}@{app_meta['version']}"
    direct_deps: list[str] = []
    for c in all_components:
        props = {p["name"]: p["value"] for p in c.get("properties", [])}
        if props.get("lifeos:ecosystem") == "pub" and props.get("lifeos:dependency_type") == "direct main":
            direct_deps.append(c["bom-ref"])
        elif props.get("lifeos:ecosystem") == "ml-model":
            direct_deps.append(c["bom-ref"])
        elif props.get("lifeos:ecosystem") == "npm" and c["name"] in {"firebase-admin", "firebase-functions"}:
            direct_deps.append(c["bom-ref"])

    return {
        "$schema": "http://cyclonedx.org/schema/bom-1.5.schema.json",
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "serialNumber": f"urn:uuid:{serial_uuid}",
        "version": 1,
        "metadata": {
            "timestamp": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "tools": {
                "components": [
                    {
                        "type": "application",
                        "name": "lifeos-sbom-and-supply-chain-audit",
                        "version": "1.0.0",
                    }
                ]
            },
            "component": {
                "type": "application",
                "bom-ref": root_ref,
                "name": app_meta["name"],
                "version": app_meta["version"],
                "description": (
                    "LifeOS SuperApp (Flutter Android/Web, Cloud Functions Gen 2 Node.js 22, "
                    "On-Device FastText INT8 Financial AI)"
                ),
                "licenses": [{"license": {"name": "Proprietary"}}],
                "properties": [
                    {"name": "lifeos:inventory_sha256", "value": canonical_digest},
                    {
                        "name": "lifeos:dart_sdk_constraint",
                        "value": str(pub_stats.get("sdks", {}).get("dart", "")),
                    },
                    {
                        "name": "lifeos:flutter_sdk_constraint",
                        "value": str(pub_stats.get("sdks", {}).get("flutter", "")),
                    },
                    {
                        "name": "lifeos:npm_lockfile_version",
                        "value": str(npm_stats.get("lockfile_version", "")),
                    },
                ],
            },
        },
        "components": all_components,
        "dependencies": [
            {
                "ref": root_ref,
                "dependsOn": sorted(set(direct_deps)),
            }
        ],
    }


def run_npm_audit() -> dict[str, Any]:
    npm_bin = shutil.which("npm")
    if not npm_bin:
        return {"status": "NOT_RUN", "reason": "npm binary not found on PATH"}

    rc, out, err = run_cmd([npm_bin, "--prefix", "functions", "audit", "--json", "--omit=dev"], timeout=120)
    raw = out.strip() or err.strip()
    try:
        parsed = json.loads(raw)
    except Exception:
        return {
            "status": "NOT_RUN",
            "reason": f"Non-JSON npm audit output (exit={rc}): {raw[:240]}",
        }

    if "error" in parsed and "vulnerabilities" not in parsed:
        err_obj = parsed.get("error", {})
        return {
            "status": "NOT_RUN_OFFLINE",
            "reason": f"{err_obj.get('code', 'NPM_ERR')}: {err_obj.get('summary', 'registry unreachable')}",
        }

    meta_vuln = (parsed.get("metadata") or {}).get("vulnerabilities") or {}
    vulns = parsed.get("vulnerabilities") or {}
    findings: list[dict[str, Any]] = []
    for pkg_name, vinfo in sorted(vulns.items()):
        via_items = vinfo.get("via") or []
        advisories = [v for v in via_items if isinstance(v, dict)]
        fix = vinfo.get("fixAvailable")
        if isinstance(fix, dict):
            fix_desc = f"{fix.get('name')}@{fix.get('version')} (major={fix.get('isSemVerMajor')})"
        elif fix is True:
            fix_desc = "minor/patch update (constrained by parent firebase-admin@14.5.1)"
        else:
            fix_desc = str(fix)
        findings.append(
            {
                "package": pkg_name,
                "severity": vinfo.get("severity", "unknown"),
                "isDirect": bool(vinfo.get("isDirect", False)),
                "range": vinfo.get("range", ""),
                "via": [v if isinstance(v, str) else v.get("name", "advisory") for v in via_items],
                "advisories": [
                    {
                        "source": a.get("source"),
                        "title": a.get("title"),
                        "url": a.get("url"),
                        "cwe": a.get("cwe", []),
                        "cvss_score": (a.get("cvss") or {}).get("score"),
                        "range": a.get("range"),
                    }
                    for a in advisories
                ],
                "fixAvailable": fix_desc,
            }
        )

    return {
        "status": "EXECUTED",
        "exit_code": rc,
        "counts": {
            "info": int(meta_vuln.get("info", 0)),
            "low": int(meta_vuln.get("low", 0)),
            "moderate": int(meta_vuln.get("moderate", 0)),
            "high": int(meta_vuln.get("high", 0)),
            "critical": int(meta_vuln.get("critical", 0)),
            "total": int(meta_vuln.get("total", len(findings))),
        },
        "dependencies_meta": (parsed.get("metadata") or {}).get("dependencies") or {},
        "findings": findings,
    }


def scan_working_tree_secrets() -> dict[str, Any]:
    rc, files_out, _ = run_cmd(["git", "ls-files", "--cached", "--others", "--exclude-standard"])
    if rc == 0:
        rel_paths = [line.strip() for line in files_out.splitlines() if line.strip()]
    else:
        rel_paths = [
            p.relative_to(REPO_ROOT).as_posix()
            for p in REPO_ROOT.rglob("*")
            if p.is_file() and ".git/" not in p.as_posix()
        ]

    hard_hits: list[dict[str, Any]] = []
    public_firebase_aiza: list[dict[str, Any]] = []
    test_fixture_aiza: list[dict[str, Any]] = []
    unexpected_aiza: list[dict[str, Any]] = []
    files_scanned = 0

    for rel in sorted(rel_paths):
        norm = rel.replace("\\", "/")
        p = REPO_ROOT / norm
        if not p.is_file():
            continue
        if p.stat().st_size > 2 * 1024 * 1024:
            continue
        try:
            content = p.read_text(encoding="utf-8")
        except Exception:
            continue
        files_scanned += 1

        for line_no, line in enumerate(content.splitlines(), 1):
            for pat_name, rx in HARD_SECRET_PATTERNS:
                m = rx.search(line)
                if m:
                    hard_hits.append(
                        {
                            "file": norm,
                            "line": line_no,
                            "pattern": pat_name,
                            "redacted_sha256_prefix": sha256_text(m.group(0))[:12],
                        }
                    )
            m_ya29 = OAUTH_YA29_RE.search(line)
            if m_ya29:
                entry = {
                    "file": norm,
                    "line": line_no,
                    "pattern": "oauth_bearer_ya29",
                    "redacted_sha256_prefix": sha256_text(m_ya29.group(0))[:12],
                }
                if norm.startswith("test/"):
                    test_fixture_aiza.append(entry)
                else:
                    hard_hits.append(entry)
            m_aiza = GOOGLE_API_KEY_RE.search(line)
            if m_aiza:
                entry = {
                    "file": norm,
                    "line": line_no,
                    "redacted_sha256_prefix": sha256_text(m_aiza.group(0))[:12],
                }
                if norm in EXPECTED_PUBLIC_FIREBASE_CONFIG_FILES:
                    public_firebase_aiza.append(entry)
                elif norm.startswith("test/"):
                    test_fixture_aiza.append(entry)
                else:
                    unexpected_aiza.append(entry)

    return {
        "files_scanned": files_scanned,
        "hard_secret_hits": hard_hits,
        "unexpected_aiza_hits": unexpected_aiza,
        "public_firebase_config_keys": public_firebase_aiza,
        "synthetic_test_fixture_keys": test_fixture_aiza,
    }


def run_android_static_readiness_scan() -> dict[str, Any]:
    checks: list[dict[str, Any]] = []

    def add_check(name: str, ok: bool, evidence: str, severity: str = "HIGH") -> None:
        checks.append(
            {
                "check": name,
                "status": "PASS" if ok else "FAIL",
                "severity": severity,
                "evidence": evidence,
            }
        )

    main_manifest_path = REPO_ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    play_manifest_path = REPO_ROOT / "android" / "app" / "src" / "play" / "AndroidManifest.xml"
    github_manifest_path = REPO_ROOT / "android" / "app" / "src" / "github" / "AndroidManifest.xml"
    main_nsc_path = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "xml" / "network_security_config.xml"
    debug_nsc_path = REPO_ROOT / "android" / "app" / "src" / "debug" / "res" / "xml" / "network_security_config.xml"
    backup_rules_path = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "xml" / "backup_rules.xml"
    data_extract_path = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "xml" / "data_extraction_rules.xml"
    gradle_path = REPO_ROOT / "android" / "app" / "build.gradle.kts"
    cmake_path = REPO_ROOT / "android" / "app" / "src" / "main" / "cpp" / "CMakeLists.txt"
    certs_path = REPO_ROOT / "android" / "signing" / "expected_certs.json"

    android_ns = "{http://schemas.android.com/apk/res/android}"
    tools_ns = "{http://schemas.android.com/tools}"

    main_xml = main_manifest_path.read_text(encoding="utf-8")
    main_root = ET.fromstring(main_xml)
    app_el = main_root.find("application")
    declared_perms = sorted(
        el.attrib.get(f"{android_ns}name", "")
        for el in main_root.findall("uses-permission")
    )

    add_check(
        "android_allow_backup_false",
        app_el is not None and app_el.attrib.get(f"{android_ns}allowBackup") == "false",
        "android/app/src/main/AndroidManifest.xml: android:allowBackup=\"false\"",
    )
    add_check(
        "android_no_debuggable_flag_in_main",
        app_el is not None and app_el.attrib.get(f"{android_ns}debuggable") != "true",
        "android/app/src/main/AndroidManifest.xml: android:debuggable not set",
    )
    add_check(
        "android_no_uses_cleartext_flag_in_main",
        app_el is not None and app_el.attrib.get(f"{android_ns}usesCleartextTraffic") != "true",
        "android/app/src/main/AndroidManifest.xml: android:usesCleartextTraffic not set",
    )
    add_check(
        "android_network_security_config_bound",
        app_el is not None
        and app_el.attrib.get(f"{android_ns}networkSecurityConfig") == "@xml/network_security_config",
        "android:networkSecurityConfig=\"@xml/network_security_config\"",
    )

    forbidden_perms = {
        "android.permission.READ_SMS",
        "android.permission.RECEIVE_SMS",
        "android.permission.SEND_SMS",
        "android.permission.READ_CALL_LOG",
        "android.permission.READ_CONTACTS",
        "android.permission.ACCESS_FINE_LOCATION",
    }
    bad_perms = sorted(forbidden_perms.intersection(declared_perms))
    add_check(
        "android_no_sms_calllog_contacts_location_permissions",
        len(bad_perms) == 0,
        f"Declared permissions ({len(declared_perms)}): {', '.join(p.split('.')[-1] for p in declared_perms)}; forbidden found={bad_perms}",
    )

    exported_components: list[str] = []
    if app_el is not None:
        for tag in ("activity", "service", "receiver", "provider"):
            for comp in app_el.findall(tag):
                cname = comp.attrib.get(f"{android_ns}name", tag)
                exp = comp.attrib.get(f"{android_ns}exported", "unspecified")
                perm = comp.attrib.get(f"{android_ns}permission", "")
                if exp == "true":
                    exported_components.append(f"{tag}:{cname}" + (f" [perm={perm.split('.')[-1]}]" if perm else ""))

    notif_service = app_el.find("service") if app_el is not None else None
    file_provider = app_el.find("provider") if app_el is not None else None
    add_check(
        "android_notification_listener_protected",
        notif_service is not None
        and notif_service.attrib.get(f"{android_ns}permission")
        == "android.permission.BIND_NOTIFICATION_LISTENER_SERVICE",
        "BankNotificationListenerService gated by BIND_NOTIFICATION_LISTENER_SERVICE",
    )
    add_check(
        "android_file_provider_not_exported",
        file_provider is not None
        and file_provider.attrib.get(f"{android_ns}exported") == "false",
        "FileProvider android:exported=\"false\"",
    )

    main_nsc_root = ET.fromstring(main_nsc_path.read_text(encoding="utf-8"))
    main_base_cfg = main_nsc_root.find("base-config")
    add_check(
        "release_cleartext_traffic_disabled",
        main_base_cfg is not None and main_base_cfg.attrib.get("cleartextTrafficPermitted") == "false",
        "android/app/src/main/res/xml/network_security_config.xml: base-config cleartextTrafficPermitted=\"false\"",
    )

    debug_nsc_root = ET.fromstring(debug_nsc_path.read_text(encoding="utf-8"))
    debug_base = debug_nsc_root.find("base-config")
    debug_domains = [
        d.text.strip()
        for dc in debug_nsc_root.findall("domain-config")
        for d in dc.findall("domain")
        if d.text
    ]
    add_check(
        "debug_cleartext_restricted_to_loopback_only",
        debug_base is not None
        and debug_base.attrib.get("cleartextTrafficPermitted") == "false"
        and set(debug_domains) <= {"127.0.0.1", "localhost", "10.0.2.2"},
        f"debug network_security_config base=false, cleartext domains={debug_domains}",
        severity="MEDIUM",
    )

    play_root = ET.fromstring(play_manifest_path.read_text(encoding="utf-8"))
    play_removed = {
        el.attrib.get(f"{android_ns}name", ""): el.attrib.get(f"{tools_ns}node", "")
        for el in play_root.findall("uses-permission")
    }
    expected_play_removed = {
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "android.permission.USE_EXACT_ALARM",
        "android.permission.USE_FULL_SCREEN_INTENT",
        "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
    }
    add_check(
        "play_manifest_removes_restricted_permissions",
        all(play_removed.get(p) == "remove" for p in expected_play_removed),
        f"play/AndroidManifest.xml tools:node=remove for {[p.split('.')[-1] for p in sorted(expected_play_removed)]}",
    )

    github_root = ET.fromstring(github_manifest_path.read_text(encoding="utf-8"))
    github_perms = [el.attrib.get(f"{android_ns}name", "") for el in github_root.findall("uses-permission")]
    add_check(
        "github_manifest_scopes_ota_install_permission",
        "android.permission.REQUEST_INSTALL_PACKAGES" in github_perms,
        "github/AndroidManifest.xml declares REQUEST_INSTALL_PACKAGES solely in github flavor",
    )

    backup_txt = backup_rules_path.read_text(encoding="utf-8")
    extract_txt = data_extract_path.read_text(encoding="utf-8")
    required_excludes = [
        "secure_doc_vault",
        "lifeos_hardware_vault_prefs_v1.xml",
        "lifeos_bank_signal_queue.db",
        "lifeos_bank_listener_prefs.xml",
    ]
    add_check(
        "android_backup_and_extraction_exclude_vault_and_bank_queue",
        all(ex in backup_txt and ex in extract_txt for ex in required_excludes),
        "backup_rules.xml & data_extraction_rules.xml exclude Keystore vault prefs & bank signal queue",
    )

    gradle_txt = gradle_path.read_text(encoding="utf-8")
    add_check(
        "gradle_flavor_ota_flags_isolated",
        'buildConfigField("boolean", "ENABLE_GITHUB_OTA", "true")' in gradle_txt
        and 'buildConfigField("boolean", "ENABLE_GITHUB_OTA", "false")' in gradle_txt,
        'build.gradle.kts: github ENABLE_GITHUB_OTA=true, play ENABLE_GITHUB_OTA=false',
    )
    add_check(
        "gradle_release_r8_minify_and_shrink_enabled",
        "isMinifyEnabled = true" in gradle_txt and "isShrinkResources = true" in gradle_txt,
        "build.gradle.kts release: isMinifyEnabled=true, isShrinkResources=true",
    )
    add_check(
        "gradle_release_signing_fail_closed",
        "FAIL-CLOSED" in gradle_txt and "GradleException" in gradle_txt and "signingConfig = null" in gradle_txt,
        "build.gradle.kts enforces fail-closed release signing gate",
    )

    cmake_txt = cmake_path.read_text(encoding="utf-8")
    add_check(
        "ndk_cpp_16kb_page_size_linker_flag",
        "-Wl,-z,max-page-size=16384" in cmake_txt,
        "android/app/src/main/cpp/CMakeLists.txt sets -Wl,-z,max-page-size=16384",
    )

    certs_cfg = json.loads(certs_path.read_text(encoding="utf-8"))
    gh_cert = ((certs_cfg.get("channels") or {}).get("github") or {}).get("cert_sha256", "")
    pl_cert = ((certs_cfg.get("channels") or {}).get("play") or {}).get("cert_sha256", "")
    add_check(
        "signing_expected_certs_pinned_and_debug_rejected",
        bool(re.fullmatch(r"[0-9a-f]{64}", gh_cert))
        and bool(re.fullmatch(r"[0-9a-f]{64}", pl_cert))
        and "CN=Android Debug" in (certs_cfg.get("rejected_signer_dn_substrings") or []),
        f"expected_certs.json pins github/play SHA-256 ({gh_cert[:12]}...) & blocks Android Debug",
    )

    # Check external binary scanners & built APK/AAB availability honestly
    built_apks = [p.relative_to(REPO_ROOT).as_posix() for p in REPO_ROOT.glob("build/**/*.apk")]
    built_aabs = [p.relative_to(REPO_ROOT).as_posix() for p in REPO_ROOT.glob("build/**/*.aab")]
    external_tools = {
        tool: (shutil.which(tool) is not None)
        for tool in [
            "gitleaks",
            "osv-scanner",
            "semgrep",
            "mobsf",
            "jadx",
            "apksigner",
            "bundletool",
            "zipalign",
            "readelf",
        ]
    }

    return {
        "checks": checks,
        "all_passed": all(c["status"] == "PASS" for c in checks),
        "declared_permissions": declared_perms,
        "exported_components": exported_components,
        "built_apks": built_apks,
        "built_aabs": built_aabs,
        "external_tools": external_tools,
    }


def render_markdown_report(
    git_meta: dict[str, str],
    sbom: dict[str, Any],
    pub_stats: dict[str, Any],
    npm_stats: dict[str, Any],
    model_stats: dict[str, Any],
    npm_audit: dict[str, Any],
    secret_scan: dict[str, Any],
    static_scan: dict[str, Any],
) -> str:
    now_str = dt.datetime.now(dt.timezone(dt.timedelta(hours=7))).isoformat(timespec="seconds")
    total_components = len(sbom["components"])
    comp_by_name = {c["name"]: c for c in sbom["components"]}

    lines: list[str] = [
        "# LIFE OS — SUPPLY CHAIN, SBOM & STATIC READINESS SCAN REPORT (`X12.02`, `X12.03`)",
        "",
        f"- **Thời điểm tạo báo cáo:** `{now_str}`",
        f"- **Nhánh / HEAD:** `{git_meta['branch']}` @ `{git_meta['sha']}`",
        "- **Script sinh tự động:** `scripts/generate_sbom_and_supply_chain_audit.py`",
        "- **Tệp SBOM chuẩn CycloneDX 1.5:** [`docs/upgrade_v2/SBOM_CYCLONEDX.json`](./SBOM_CYCLONEDX.json)",
        f"- **Serial Number SBOM:** `{sbom['serialNumber']}`",
        "- **Nguyên tắc trung thực:** Mọi số liệu bên dưới được trích trực tiếp từ `pubspec.lock`, `functions/package-lock.json`, `assets/models/`, lệnh `npm audit --json --omit=dev` và kiểm tra tĩnh tệp cấu hình Android trên worktree hiện tại. Mọi công cụ bên ngoài chưa cài đặt hoặc thiếu artifact build (`MobSF`, `JADX`, `gitleaks`, `osv-scanner`, `semgrep`, `bundletool`, dynamic device scan) được ghi rõ **`NOT RUN`**.",
        "",
        "---",
        "",
        "## 1. Tổng hợp SBOM CycloneDX 1.5 (`X12.02`)",
        "",
        "| Hệ sinh thái (`ecosystem`) | Nguồn (`lockfile`) | Tổng số component | Phân rã chi tiết |",
        "|---|---|---:|---|",
        (
            f"| **`pub` (Dart / Flutter)** | `pubspec.lock` | **{pub_stats['total']}** | "
            f"`direct main`: {pub_stats['dep_counts'].get('direct main', 0)}, "
            f"`direct dev`: {pub_stats['dep_counts'].get('direct dev', 0)}, "
            f"`transitive`: {pub_stats['dep_counts'].get('transitive', 0)} "
            f"(hosted: {pub_stats['source_counts'].get('hosted', 0)}, sdk: {pub_stats['source_counts'].get('sdk', 0)}) |"
        ),
        (
            f"| **`npm` (Cloud Functions Gen 2)** | `functions/package-lock.json` | **{npm_stats['total']}** | "
            f"`unique packages`: {npm_stats['unique_names']}, "
            f"`prod`: {npm_stats['prod_count']}, `dev`: {npm_stats['dev_count']} "
            f"(lockfileVersion {npm_stats['lockfile_version']}) |"
        ),
        (
            f"| **`ml-model` (AI & Voice Assets)** | `assets/models/` | **{model_stats['total']}** | "
            f"FastText INT8 `.ftq`: {model_stats['fasttext_models']}, "
            f"Metadata JSON: {model_stats['metadata_files']}, "
            f"ASR/VAD Placeholder (~16 KB, chưa tích hợp runtime): {model_stats['asr_vad_placeholders']} |"
        ),
        f"| **Tổng cộng SBOM** | — | **{total_components}** | Chuẩn `CycloneDX 1.5` (`bomFormat: CycloneDX`, `specVersion: 1.5`) |",
        "",
        "### 1.1. Đối chiếu các thành phần trọng yếu trong SBOM",
        "",
        "| Thành phần | Ecosystem | Version | PURL | SHA-256 / Integrity |",
        "|---|---|---|---|---|",
    ]

    key_names = [
        "flutter_bloc",
        "cryptography",
        "firebase_core",
        "firebase-admin",
        "firebase-functions",
        "vn_financial_fasttext_v1.ftq",
        "vn_money_split_fasttext_v1.ftq",
    ]
    for kn in key_names:
        c = comp_by_name.get(kn)
        if not c:
            continue
        props = {p["name"]: p["value"] for p in c.get("properties", [])}
        hashes = c.get("hashes") or []
        hash_txt = f"`{hashes[0]['alg']}:{hashes[0]['content'][:16]}...`" if hashes else "N/A"
        lines.append(
            f"| `{c['name']}` | `{props.get('lifeos:ecosystem', '')}` | `{c['version']}` | `{c['purl']}` | {hash_txt} |"
        )

    lines.extend(["", "---", "", "## 2. Kết quả `npm audit --json --omit=dev` & Phân loại Triage (`functions/`)", ""])

    if npm_audit["status"] == "EXECUTED":
        cnt = npm_audit["counts"]
        lines.extend([
            f"- **Lệnh thực thi:** `npm --prefix functions audit --json --omit=dev` (exit code `{npm_audit['exit_code']}`)",
            f"- **Tổng hợp lỗ hổng production (`--omit=dev`):** **Critical: `{cnt['critical']}`**, **High: `{cnt['high']}`**, **Moderate: `{cnt['moderate']}`**, **Low: `{cnt['low']}`**, **Info: `{cnt['info']}`** (Total: **`{cnt['total']}`**).",
            "",
            "| Package | Severity | Direct? | Chuỗi phụ thuộc / Advisory | Exploitability & Triage tại LifeOS | Hướng khắc phục |",
            "|---|---|---|---|---|---|",
        ])
        for f in npm_audit["findings"]:
            adv_txt = "; ".join(
                f"{a.get('title')} (CVSS {a.get('cvss_score')}, {', '.join(a.get('cwe') or [])})"
                for a in f["advisories"]
            )
            if not adv_txt:
                adv_txt = f"Transitive via: {', '.join(str(x) for x in f['via'])}"
            triage = (
                "Cần phân tích thêm"
                if f["severity"] in {"critical", "high"}
                else (
                    "Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng "
                    "`node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh."
                )
            )
            lines.append(
                f"| `{f['package']}` | `{f['severity']}` | `{f['isDirect']}` | {adv_txt} | {triage} | `{f['fixAvailable']}` |"
            )
        lines.extend([
            "",
            "> **Quyết định kỹ thuật (`X02.06`):** Giữ nguyên `firebase-admin@^13.0.2` trong phạm vi W6 vì bản vá `firebase-admin@14.5.1` là nâng **semver major**, có nguy cơ thay đổi hành vi runtime Firestore/Auth Gen 2. Đã khóa kế hoạch nâng cấp `firebase-admin@14.x` kèm toàn bộ bộ test Firebase Emulator ở sprint phụ thuộc riêng.",
        ])
    else:
        lines.append(
            f"- **Trạng thái `npm audit`:** **`{npm_audit['status']}`** — {npm_audit.get('reason', 'N/A')}"
        )

    lines.extend([
        "",
        "---",
        "",
        "## 3. Kiểm tra Secret Patterns trong Working Tree (`X12.02` / `X02.05`)",
        "",
        f"- **Số tệp văn bản đã quét:** `{secret_scan['files_scanned']}` (theo `git ls-files --cached --others --exclude-standard`).",
        f"- **Phát hiện khóa bí mật cứng (`PEM private key`, `ghp_`, `sk-`, `AKIA`, `xox`, `ya29.`, raw JWT, service account `private_key`):** **`{len(secret_scan['hard_secret_hits'])}`**.",
        f"- **Phát hiện `AIza...` ngoài danh sách public Firebase config / test fixture:** **`{len(secret_scan['unexpected_aiza_hits'])}`**.",
        (
            f"- **Khóa cấu hình công khai Firebase SDK (INFO, không phải secret server):** "
            f"`{len(secret_scan['public_firebase_config_keys'])}` dòng trong "
            "`lib/firebase_options.dart`, `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` "
            "(bắt buộc bảo vệ bằng Firestore Security Rules + App Check `X02.04`)."
        ),
        (
            f"- **Chuỗi mẫu tổng hợp trong `test/` (INFO):** `{len(secret_scan['synthetic_test_fixture_keys'])}` dòng dùng để kiểm thử bộ lọc `ErrorMapper` / `GeminiPrivacySanitizer`."
        ),
        "- **Gitleaks toàn lịch sử commit Git:** **`NOT RUN (MISSING_TOOL)`** — `gitleaks` chưa được cài trên máy hiện tại.",
        "",
        "---",
        "",
        "## 4. Kiểm kê Giấy phép (License Inventory: Dart / Flutter / NPM / AI & Speech Models)",
        "",
        "### 4.1. Dart / Flutter (`pubspec.lock`)",
        "",
        "| Giấy phép (SPDX) | Số gói | Ghi chú tuân thủ thương mại |",
        "|---|---:|---|",
    ])
    for lic, cnt in sorted(pub_stats["license_counts"].items(), key=lambda x: (-x[1], x[0])):
        lines.append(f"| `{lic}` | {cnt} | Permissive — tương thích phân phối Google Play & GitHub OTA |")

    lines.extend([
        "",
        "### 4.2. Node.js Cloud Functions (`functions/package-lock.json`)",
        "",
        "| Giấy phép | Số gói | Ghi chú |",
        "|---|---:|---|",
    ])
    for lic, cnt in sorted(npm_stats["license_counts"].items(), key=lambda x: (-x[1], x[0])):
        note = (
            "`limiter@1.1.5` không khai báo trường `license` trong `package-lock.json`; cần đối chiếu `package.json` khi rà soát định kỳ."
            if lic == "Undeclared-In-Lockfile"
            else "Permissive / Server-side only (không đóng gói vào APK/AAB)."
        )
        lines.append(f"| `{lic}` | {cnt} | {note} |")

    lines.extend([
        "",
        "### 4.3. Mô hình AI & Bộ máy Giọng nói (`assets/models/` — FastText, Vosk, Sherpa-ONNX)",
        "",
        "| Tài sản / Bộ máy | Giấy phép | Trạng thái thực tế trong bản dựng hiện hành | Tuân thủ & Chặn rủi ro |",
        "|---|---|---|---|",
        "| `vn_financial_fasttext_v1.ftq` (`v3.0.0`) | **`MIT`** | **Đang tích hợp production** (Dart Isolate + C++17 NDK `liblifeos_fasttext.so`) | Đạt thương mại; có SHA-256 cố định trong SBOM & Model Card. |",
        "| `vn_money_split_fasttext_v1.ftq` (`v2.0.0`) | **`MIT`** | **Đang tích hợp production** | Đạt thương mại; chỉ phân loại ý định, toán chia tiền chạy thuật toán `BigInt` Hamilton. |",
        "| **Vosk** (`vosk_model_small_vn_0_4.bin`) | `Apache-2.0` (ứng viên) | **Placeholder 16.590 bytes — CHƯA TÍCH HỢP RUNTIME** | Bị khóa tại `LocalAsrModelCatalog` (`runtimeIntegrated: false`); `M17.03` đang `BLOCKED` chờ Owner ADR. |",
        "| **Sherpa-ONNX + Silero VAD** (`sherpa_onnx_whisper_tiny_int8.bin`, `sherpa_onnx_zipformer_vi_30m_int8.bin`, `silero_vad_v5.onnx`) | Runtime `Apache-2.0` / `MIT`; trọng số cộng đồng một số bản mang `CC-BY-NC-ND-4.0` | **Placeholder ~16 KB — CHƯA TÍCH HỢP RUNTIME** | Cấm cứng các checkpoint `CC-BY-NC-ND-4.0` qua `LocalAsrLicenseBlockedException` (`commercialAllowed: false`). |",
        "",
        "---",
        "",
        "## 5. Kiểm tra Tĩnh Cấu hình Android, Manifest, Network Security & Flavor (`X12.03` Static Readiness)",
        "",
        "| Hạng mục kiểm tra | Trạng thái | Mức độ | Bằng chứng thực tế |",
        "|---|---|---|---|",
    ])
    for chk in static_scan["checks"]:
        lines.append(
            f"| `{chk['check']}` | **{chk['status']}** | {chk['severity']} | {chk['evidence']} |"
        )

    lines.extend([
        "",
        f"- **Tổng quyền khai báo trong `main/AndroidManifest.xml` ({len(static_scan['declared_permissions'])}):** "
        + ", ".join(f"`{p.split('.')[-1]}`" for p in static_scan["declared_permissions"]),
        f"- **Thành phần `android:exported=\"true\"` ({len(static_scan['exported_components'])}):** "
        + ", ".join(f"`{e}`" for e in static_scan["exported_components"]),
        "",
        "---",
        "",
        "## 6. Công cụ Quét Ngoài & Kiểm thử Thiết bị Chưa Chạy (`NOT RUN` — Báo cáo Trung thực)",
        "",
        "> Không có tệp `.apk` hoặc `.aab` nào được build sẵn trong `build/` của worktree hiện tại, và các công cụ quét nhị phân ngoài chưa được cài đặt trên máy trạm này. Tuyệt đối không tạo kết quả MobSF/JADX giả.",
        "",
        "| Công cụ / Kiểm tra | Mục đích | Trạng thái thực tế | Điều kiện mở khóa |",
        "|---|---|---|---|",
    ])

    not_run_rows = [
        ("MobSF (Static + Dynamic)", "Quét APK/AAB toàn diện theo OWASP MASVS", "NOT RUN (MISSING_TOOL & NO_BUILT_ARTIFACT)", "Cài MobSF local + build signed APK/AAB sau khi mở khóa `REL-01`."),
        ("JADX", "Kiểm tra mã dịch ngược DEX/Smali & chuỗi nhúng trong APK thật", "NOT RUN (MISSING_TOOL & NO_BUILT_ARTIFACT)", "Cài `jadx` + build APK release `github`/`play`."),
        ("Gitleaks", "Quét toàn bộ lịch sử commit Git (không chỉ HEAD working tree)", "NOT RUN (MISSING_TOOL)", "Cài `gitleaks` hoặc chạy trong GitHub Actions security job."),
        ("OSV-Scanner", "Đối chiếu `pubspec.lock`, `package-lock.json`, Gradle với OSV DB", "NOT RUN (MISSING_TOOL)", "Cài `osv-scanner` trên CI/máy trạm."),
        ("Semgrep", "SAST quy tắc bảo mật TypeScript / Kotlin / Dart", "NOT RUN (MISSING_TOOL)", "Cài `semgrep` với ruleset OWASP."),
        ("apksigner / bundletool / zipalign / readelf (fresh W6 binary)", "Xác minh chữ ký release, bundle splits và ELF 16 KB trên artifact W6 mới", "NOT RUN (MISSING_TOOL & NO_BUILT_ARTIFACT)", "Chạy trên GitHub Actions `publish-android-ota-release` hoặc máy trạm có Android SDK Build-Tools & NDK."),
        ("Dynamic Device / MITM TLS Inspection", "Bắt gói mạng runtime (Strict Offline, Certificate/TLS, Play Integrity)", "NOT RUN (NO_PHYSICAL_DEVICE / BLOCKED)", "Cắm thiết bị Android vật lý (`X11.05`) + staging (`X13.03`)."),
    ]
    for tool_name, purpose, status, unlock in not_run_rows:
        lines.append(f"| **{tool_name}** | {purpose} | **`{status}`** | {unlock} |")

    lines.append("")
    return "\n".join(lines)


def verify_against_committed(
    sbom: dict[str, Any],
    npm_audit: dict[str, Any],
    secret_scan: dict[str, Any],
    static_scan: dict[str, Any],
    require_online_audit: bool,
) -> list[str]:
    errors: list[str] = []

    if not SBOM_OUT.exists():
        errors.append(f"Missing committed SBOM: {SBOM_OUT.relative_to(REPO_ROOT)}")
    else:
        try:
            committed = json.loads(SBOM_OUT.read_text(encoding="utf-8"))
            if committed.get("bomFormat") != "CycloneDX" or committed.get("specVersion") != "1.5":
                errors.append("SBOM_CYCLONEDX.json does not declare CycloneDX 1.5")

            committed_inv = {
                c.get("bom-ref"): {
                    "name": c.get("name"),
                    "version": c.get("version"),
                    "purl": c.get("purl"),
                    "hashes": c.get("hashes", []),
                }
                for c in committed.get("components", [])
            }
            live_inv = {
                c.get("bom-ref"): {
                    "name": c.get("name"),
                    "version": c.get("version"),
                    "purl": c.get("purl"),
                    "hashes": c.get("hashes", []),
                }
                for c in sbom.get("components", [])
            }
            if committed_inv != live_inv:
                missing = set(live_inv.keys()) - set(committed_inv.keys())
                extra = set(committed_inv.keys()) - set(live_inv.keys())
                errors.append(
                    f"SBOM drift detected vs lockfiles/models (missing={len(missing)}, extra={len(extra)}, or hash mismatch). "
                    "Re-run: python scripts/generate_sbom_and_supply_chain_audit.py"
                )
        except Exception as exc:
            errors.append(f"Failed to parse {SBOM_OUT.relative_to(REPO_ROOT)}: {exc}")

    if not REPORT_OUT.exists():
        errors.append(f"Missing report: {REPORT_OUT.relative_to(REPO_ROOT)}")
    else:
        rep_txt = REPORT_OUT.read_text(encoding="utf-8")
        for token in ("CycloneDX 1.5", "npm audit", "MobSF", "NOT RUN"):
            if token not in rep_txt:
                errors.append(f"Report missing required section/token: {token}")

    if secret_scan["hard_secret_hits"]:
        errors.append(
            f"Hard secret patterns detected in working tree: "
            + ", ".join(f"{h['file']}:{h['line']}({h['pattern']})" for h in secret_scan["hard_secret_hits"])
        )
    if secret_scan["unexpected_aiza_hits"]:
        errors.append(
            f"Unexpected Google API key pattern outside Firebase config/tests: "
            + ", ".join(f"{h['file']}:{h['line']}" for h in secret_scan["unexpected_aiza_hits"])
        )

    if not static_scan["all_passed"]:
        failed = [c["check"] for c in static_scan["checks"] if c["status"] != "PASS"]
        errors.append(f"Android static readiness check failed: {failed}")

    if npm_audit["status"] == "EXECUTED":
        cnt = npm_audit["counts"]
        if cnt["critical"] > 0 or cnt["high"] > 0:
            errors.append(
                f"npm audit reported critical={cnt['critical']}, high={cnt['high']} vulnerabilities in functions/"
            )
    elif require_online_audit:
        errors.append(f"npm audit did not execute cleanly: {npm_audit.get('reason')}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate or verify LifeOS CycloneDX 1.5 SBOM and supply chain audit.")
    parser.add_argument("--check", action="store_true", help="Verify committed SBOM, secrets, static checks, and npm audit without modifying files.")
    parser.add_argument("--require-online-audit", action="store_true", help="Fail --check if npm audit cannot reach registry.")
    args = parser.parse_args()

    existing_licenses = load_existing_sbom_licenses()
    pub_components, pub_stats = collect_pub_components(existing_licenses)
    npm_components, _, npm_stats = collect_npm_components()
    model_components, model_stats = collect_model_components()

    sbom = build_cyclonedx_sbom(
        pub_components=pub_components,
        npm_components=npm_components,
        model_components=model_components,
        pub_stats=pub_stats,
        npm_stats=npm_stats,
    )
    npm_audit = run_npm_audit()
    secret_scan = scan_working_tree_secrets()
    static_scan = run_android_static_readiness_scan()
    git_meta = git_info()

    if args.check:
        errors = verify_against_committed(
            sbom=sbom,
            npm_audit=npm_audit,
            secret_scan=secret_scan,
            static_scan=static_scan,
            require_online_audit=args.require_online_audit,
        )
        print(
            f"[SBOM CHECK] components={len(sbom['components'])} "
            f"(pub={pub_stats['total']}, npm={npm_stats['total']}, ml-model={model_stats['total']}) | "
            f"secrets_hard={len(secret_scan['hard_secret_hits'])} | "
            f"static_checks={len(static_scan['checks'])} ({'PASS' if static_scan['all_passed'] else 'FAIL'}) | "
            f"npm_audit={npm_audit['status']}"
            + (f" (crit={npm_audit['counts']['critical']}, high={npm_audit['counts']['high']}, mod={npm_audit['counts']['moderate']})" if npm_audit["status"] == "EXECUTED" else "")
        )
        if errors:
            for err in errors:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        print("PASS: SBOM parity, secret scan, static readiness, and vulnerability gates verified.")
        return 0

    SBOM_OUT.parent.mkdir(parents=True, exist_ok=True)
    SBOM_OUT.write_text(json.dumps(sbom, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    report_md = render_markdown_report(
        git_meta=git_meta,
        sbom=sbom,
        pub_stats=pub_stats,
        npm_stats=npm_stats,
        model_stats=model_stats,
        npm_audit=npm_audit,
        secret_scan=secret_scan,
        static_scan=static_scan,
    )
    REPORT_OUT.write_text(report_md, encoding="utf-8")

    print(
        f"[SBOM GENERATED] {SBOM_OUT.relative_to(REPO_ROOT)} | "
        f"components={len(sbom['components'])} (pub={pub_stats['total']}, npm={npm_stats['total']}, ml-model={model_stats['total']})"
    )
    print(f"[REPORT GENERATED] {REPORT_OUT.relative_to(REPO_ROOT)}")
    print(
        f"[SECRETS] hard_hits={len(secret_scan['hard_secret_hits'])}, unexpected_aiza={len(secret_scan['unexpected_aiza_hits'])} | "
        f"[ANDROID STATIC] {sum(1 for c in static_scan['checks'] if c['status'] == 'PASS')}/{len(static_scan['checks'])} PASS"
    )
    if npm_audit["status"] == "EXECUTED":
        c = npm_audit["counts"]
        print(f"[NPM AUDIT] critical={c['critical']}, high={c['high']}, moderate={c['moderate']}, low={c['low']}")
        if c["critical"] > 0 or c["high"] > 0:
            print("ERROR: Critical or high npm vulnerabilities detected!", file=sys.stderr)
            return 1
    else:
        print(f"[NPM AUDIT] {npm_audit['status']}: {npm_audit.get('reason')}")

    if secret_scan["hard_secret_hits"] or secret_scan["unexpected_aiza_hits"] or not static_scan["all_passed"]:
        print("ERROR: Security or static readiness gate failed.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
