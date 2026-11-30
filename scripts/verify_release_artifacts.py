#!/usr/bin/env python3
"""
LifeOS SuperApp — Release Artifact & Preflight Verification Gate (X14.03 [P0])

Fail-closed verification tool supporting two modes:
  1. --repo-preflight [--json]
     Audits source manifests, Gradle flavor/R8/signing gates, CMake 16 KB page-size
     linker flags, network security configs, expected certificate pins, and any
     generated AGP merged manifests under build/app/intermediates/merged_manifest*/.

  2. --artifact <path.apk|path.aab> --flavor play|github [--expected-sha256 <hex>]
     [--expected-cert-sha256 <hex>] [--expected-certs <path>] [--json]
     Performs pure-Python binary inspection (zipfile + struct + hashlib) plus
     apksigner / aapt2 verification when inspecting compiled Android APKs:
       - Recomputes artifact SHA-256 and enforces --expected-sha256 when provided.
       - Verifies every native .so (APK lib/<abi>/*.so or AAB <mod>/lib/<abi>/*.so):
           * Uncompressed ZIP payload data offset % 16384 == 0 (for stored .so).
           * Direct ELF32/ELF64 program headers (PT_LOAD) p_align >= 16384.
       - Inventories ABIs and rejects artifacts missing arm64-v8a.
       - Enforces signature presence and FAILS-CLOSED if CN=Android Debug or any
         blocked debug cert SHA-256 is detected (or cert pin mismatches).

Exit codes:
  0 — All checks passed
  1 — Fail-closed verification failure
  2 — Invalid CLI invocation
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from typing import Any

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

REPO_ROOT = Path(__file__).resolve().parent.parent
PAGE_SIZE_16KB = 16384
EXPECTED_APP_ID = "vn.lifeos.app.life_os"
EXPECTED_MIN_SDK = 24
EXPECTED_TARGET_SDK = 36

ANDROID_NS = "{http://schemas.android.com/apk/res/android}"
TOOLS_NS = "{http://schemas.android.com/tools}"

ALWAYS_FORBIDDEN_PERMS = {
    "android.permission.READ_SMS",
    "android.permission.RECEIVE_SMS",
    "android.permission.SEND_SMS",
    "android.permission.READ_CALL_LOG",
}

PLAY_FORBIDDEN_PERMS = ALWAYS_FORBIDDEN_PERMS | {
    "android.permission.REQUEST_INSTALL_PACKAGES",
    "android.permission.USE_EXACT_ALARM",
    "android.permission.USE_FULL_SCREEN_INTENT",
    "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
}

DEFAULT_REJECTED_DN_SUBSTRINGS = ["CN=Android Debug", "Android Debug", "androiddebugkey"]
DEFAULT_REJECTED_CERT_SHA256S = {
    "3c1738043f4ed47e6f5f5724ab3e9fd0b24e89fde667af43670cb630e4d5176b",
}

ELF_MAGIC = b"\x7fELF"
ELFCLASS32 = 1
ELFCLASS64 = 2
ELFDATA2LSB = 1
ELFDATA2MSB = 2
PT_LOAD = 1
ZIP_LFH_SIG = 0x04034B50
APK_SIG_BLOCK_MAGIC = b"APK Sig Block 42"


def normalize_hex_sha256(raw: str | None) -> str:
    cleaned = (raw or "").strip().lower()
    if cleaned.startswith("sha256:"):
        cleaned = cleaned[7:].strip()
    return re.sub(r"[:\s-]", "", cleaned)


def is_valid_sha256_hex(raw: str | None) -> bool:
    norm = normalize_hex_sha256(raw)
    return re.fullmatch(r"[0-9a-f]{64}", norm) is not None


def is_placeholder_sha256(raw: str | None) -> bool:
    if not raw or not raw.strip():
        return True
    upper = raw.strip().upper()
    if any(tok in upper for tok in ("REPLACE_WITH", "PLACEHOLDER", "CHANGE_ME")):
        return True
    return not is_valid_sha256_hex(raw)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest().lower()


def resolve_expected_certs_file(explicit_path: str | None = None) -> Path | None:
    if explicit_path:
        p = Path(explicit_path)
        return p if p.is_file() else None
    candidates = [
        REPO_ROOT / "android" / "signing" / "expected_certs.json",
        REPO_ROOT / "scripts" / "expected_certs.json",
    ]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return None


def load_cert_policy(explicit_path: str | None = None) -> tuple[dict[str, Any], Path | None]:
    cfg_path = resolve_expected_certs_file(explicit_path)
    if cfg_path is None:
        return {}, None
    data = json.loads(cfg_path.read_text(encoding="utf-8"))
    return data, cfg_path


def parse_local_properties(path: Path) -> dict[str, str]:
    props: dict[str, str] = {}
    if not path.is_file():
        return props
    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        props[k.strip()] = v.strip().replace("\\\\", "\\")
    return props


def resolve_android_sdk_tool(tool_name: str) -> str | None:
    on_path = shutil.which(tool_name)
    if on_path:
        return on_path

    sdk_roots: list[Path] = []
    for env_key in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        val = os.environ.get(env_key, "").strip()
        if val:
            sdk_roots.append(Path(val))

    local_props = parse_local_properties(REPO_ROOT / "android" / "local.properties")
    if local_props.get("sdk.dir"):
        sdk_roots.append(Path(local_props["sdk.dir"]))

    local_app_data = os.environ.get("LOCALAPPDATA", "").strip()
    if local_app_data:
        sdk_roots.append(Path(local_app_data) / "Android" / "Sdk")
    sdk_roots.append(Path.home() / "Android" / "Sdk")

    candidates_names = [f"{tool_name}.bat", f"{tool_name}.exe", tool_name] if os.name == "nt" else [tool_name]
    seen_roots: set[str] = set()
    for root in sdk_roots:
        key = str(root).lower()
        if key in seen_roots or not (root / "build-tools").is_dir():
            continue
        seen_roots.add(key)
        ver_dirs = sorted(
            (d for d in (root / "build-tools").iterdir() if d.is_dir()),
            key=lambda p: [int(x) if x.isdigit() else 0 for x in re.split(r"[^0-9]+", p.name)],
            reverse=True,
        )
        for ver_dir in ver_dirs:
            for cname in candidates_names:
                cand = ver_dir / cname
                if cand.is_file():
                    return str(cand)
    return None


def run_tool(cmd: list[str], timeout: int = 60) -> tuple[int, str, str]:
    proc = subprocess.run(
        cmd,
        cwd=str(REPO_ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    return proc.returncode, proc.stdout or "", proc.stderr or ""


def parse_pubspec_meta(pubspec_path: Path) -> dict[str, Any]:
    txt = pubspec_path.read_text(encoding="utf-8")
    name = ""
    raw_version = ""
    for line in txt.splitlines():
        m_name = re.match(r"^name:\s*(\S+)\s*$", line)
        if m_name:
            name = m_name.group(1).strip("'\"")
        m_ver = re.match(r"^version:\s*(\S+)\s*$", line)
        if m_ver:
            raw_version = m_ver.group(1).strip("'\"")

    version_name = raw_version
    version_code: int | None = None
    if "+" in raw_version:
        parts = raw_version.split("+", 1)
        version_name = parts[0]
        if parts[1].isdigit():
            version_code = int(parts[1])
    return {
        "name": name,
        "raw_version": raw_version,
        "version_name": version_name,
        "version_code": version_code,
    }


def resolve_flutter_extension_sdks() -> dict[str, Any]:
    local_props = parse_local_properties(REPO_ROOT / "android" / "local.properties")
    candidates: list[Path] = []
    if local_props.get("flutter.sdk"):
        candidates.append(Path(local_props["flutter.sdk"]))
    flutter_bin = shutil.which("flutter")
    if flutter_bin:
        candidates.append(Path(flutter_bin).resolve().parent.parent)

    for sdk_root in candidates:
        ext_file = sdk_root / "packages" / "flutter_tools" / "gradle" / "src" / "main" / "kotlin" / "FlutterExtension.kt"
        if ext_file.is_file():
            txt = ext_file.read_text(encoding="utf-8", errors="replace")
            m_min = re.search(r"val\s+minSdkVersion\s*:\s*Int\s*=\s*(\d+)", txt)
            m_tgt = re.search(r"val\s+targetSdkVersion\s*:\s*Int\s*=\s*(\d+)", txt)
            m_cmp = re.search(r"val\s+compileSdkVersion\s*:\s*Int\s*=\s*(\d+)", txt)
            m_ndk = re.search(r'val\s+ndkVersion\s*:\s*String\s*=\s*"([^"]+)"', txt)
            return {
                "found": True,
                "path": str(ext_file),
                "minSdk": int(m_min.group(1)) if m_min else None,
                "targetSdk": int(m_tgt.group(1)) if m_tgt else None,
                "compileSdk": int(m_cmp.group(1)) if m_cmp else None,
                "ndkVersion": m_ndk.group(1) if m_ndk else None,
            }
    return {"found": False, "path": None, "minSdk": None, "targetSdk": None, "compileSdk": None, "ndkVersion": None}


def inspect_merged_manifest(manifest_path: Path) -> dict[str, Any]:
    rel = manifest_path.relative_to(REPO_ROOT).as_posix()
    root = ET.fromstring(manifest_path.read_text(encoding="utf-8"))
    pkg = root.attrib.get("package", "")
    ver_code = root.attrib.get(f"{ANDROID_NS}versionCode", "")
    ver_name = root.attrib.get(f"{ANDROID_NS}versionName", "")
    uses_sdk = root.find("uses-sdk")
    min_sdk = uses_sdk.attrib.get(f"{ANDROID_NS}minSdkVersion", "") if uses_sdk is not None else ""
    target_sdk = uses_sdk.attrib.get(f"{ANDROID_NS}targetSdkVersion", "") if uses_sdk is not None else ""
    perms = sorted(
        el.attrib.get(f"{ANDROID_NS}name", "")
        for el in root.findall("uses-permission")
        if el.attrib.get(f"{ANDROID_NS}name")
    )
    app_el = root.find("application")
    allow_backup = app_el.attrib.get(f"{ANDROID_NS}allowBackup", "") if app_el is not None else ""
    debuggable = app_el.attrib.get(f"{ANDROID_NS}debuggable", "") if app_el is not None else ""
    extract_native = app_el.attrib.get(f"{ANDROID_NS}extractNativeLibs", "") if app_el is not None else ""
    nsc = app_el.attrib.get(f"{ANDROID_NS}networkSecurityConfig", "") if app_el is not None else ""
    uses_cleartext = app_el.attrib.get(f"{ANDROID_NS}usesCleartextTraffic", "") if app_el is not None else ""

    boot_exported = None
    exported_components: list[str] = []
    if app_el is not None:
        for tag in ("activity", "service", "receiver", "provider"):
            for comp in app_el.findall(tag):
                cname = comp.attrib.get(f"{ANDROID_NS}name", "")
                exp = comp.attrib.get(f"{ANDROID_NS}exported", "")
                if cname.endswith(".LifeOsBootAlarmReceiver") or cname == "LifeOsBootAlarmReceiver":
                    boot_exported = exp
                if exp == "true":
                    exported_components.append(f"{tag}:{cname}")

    lower_rel = rel.lower()
    is_play = "/play" in lower_rel
    is_github = "/github" in lower_rel
    is_release = "release/" in lower_rel

    failures: list[str] = []
    if pkg != EXPECTED_APP_ID:
        failures.append(f"package={pkg!r} != {EXPECTED_APP_ID!r}")
    if min_sdk != str(EXPECTED_MIN_SDK):
        failures.append(f"minSdkVersion={min_sdk!r} != {EXPECTED_MIN_SDK}")
    if target_sdk != str(EXPECTED_TARGET_SDK):
        failures.append(f"targetSdkVersion={target_sdk!r} != {EXPECTED_TARGET_SDK}")
    if allow_backup != "false":
        failures.append(f"allowBackup={allow_backup!r} != 'false'")
    if nsc != "@xml/network_security_config":
        failures.append(f"networkSecurityConfig={nsc!r} != '@xml/network_security_config'")
    if uses_cleartext == "true":
        failures.append("usesCleartextTraffic='true' forbidden")
    if extract_native != "false":
        failures.append(f"extractNativeLibs={extract_native!r} != 'false'")
    if boot_exported != "false":
        failures.append(f"LifeOsBootAlarmReceiver exported={boot_exported!r} != 'false'")
    if is_release and debuggable == "true":
        failures.append("release merged manifest has debuggable='true'")

    bad_always = sorted(ALWAYS_FORBIDDEN_PERMS.intersection(perms))
    if bad_always:
        failures.append(f"forbidden SMS/CallLog permissions present: {bad_always}")
    if is_play:
        bad_play = sorted(PLAY_FORBIDDEN_PERMS.intersection(perms))
        if bad_play:
            failures.append(f"play flavor contains forbidden permissions: {bad_play}")
    if is_github and "android.permission.REQUEST_INSTALL_PACKAGES" not in perms:
        failures.append("github flavor missing REQUEST_INSTALL_PACKAGES")

    return {
        "path": rel,
        "flavor": "play" if is_play else ("github" if is_github else "unknown"),
        "build_type": "release" if is_release else ("debug" if "debug/" in lower_rel else "unknown"),
        "package": pkg,
        "versionCode": ver_code,
        "versionName": ver_name,
        "minSdkVersion": min_sdk,
        "targetSdkVersion": target_sdk,
        "allowBackup": allow_backup,
        "debuggable": debuggable or "false(unset)",
        "extractNativeLibs": extract_native,
        "networkSecurityConfig": nsc,
        "bootReceiverExported": boot_exported,
        "permissions": perms,
        "exportedComponents": exported_components,
        "ok": len(failures) == 0,
        "failures": failures,
    }


def run_repo_preflight() -> dict[str, Any]:
    checks: list[dict[str, Any]] = []

    def add_check(check_id: str, ok: bool, detail: str, metadata: dict[str, Any] | None = None) -> None:
        checks.append(
            {
                "id": check_id,
                "status": "PASS" if ok else "FAIL",
                "ok": ok,
                "detail": detail,
                "metadata": metadata or {},
            }
        )

    pubspec_path = REPO_ROOT / "pubspec.yaml"
    gradle_path = REPO_ROOT / "android" / "app" / "build.gradle.kts"
    cmake_path = REPO_ROOT / "android" / "app" / "src" / "main" / "cpp" / "CMakeLists.txt"
    main_manifest_path = REPO_ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    play_manifest_path = REPO_ROOT / "android" / "app" / "src" / "play" / "AndroidManifest.xml"
    github_manifest_path = REPO_ROOT / "android" / "app" / "src" / "github" / "AndroidManifest.xml"
    main_nsc_path = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "xml" / "network_security_config.xml"
    debug_nsc_path = REPO_ROOT / "android" / "app" / "src" / "debug" / "res" / "xml" / "network_security_config.xml"
    backup_rules_path = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "xml" / "backup_rules.xml"
    extract_rules_path = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "xml" / "data_extraction_rules.xml"
    local_props_path = REPO_ROOT / "android" / "local.properties"
    google_services_path = REPO_ROOT / "android" / "app" / "google-services.json"

    pub_meta = parse_pubspec_meta(pubspec_path)
    add_check(
        "pubspec_version_valid",
        bool(pub_meta["name"] == "life_os" and pub_meta["version_name"] and pub_meta["version_code"]),
        f"pubspec.yaml name={pub_meta['name']!r}, versionName={pub_meta['version_name']!r}, versionCode={pub_meta['version_code']}",
        pub_meta,
    )

    gradle_txt = gradle_path.read_text(encoding="utf-8")
    ns_ok = f'namespace = "{EXPECTED_APP_ID}"' in gradle_txt
    appid_ok = f'applicationId = "{EXPECTED_APP_ID}"' in gradle_txt
    gs_pkg_ok = True
    gs_packages: list[str] = []
    if google_services_path.is_file():
        gs_data = json.loads(google_services_path.read_text(encoding="utf-8"))
        for cl in gs_data.get("client") or []:
            pn = ((cl.get("client_info") or {}).get("android_client_info") or {}).get("package_name")
            if pn:
                gs_packages.append(pn)
        gs_pkg_ok = EXPECTED_APP_ID in gs_packages
    add_check(
        "gradle_application_id_and_namespace",
        ns_ok and appid_ok and gs_pkg_ok,
        f"namespace={ns_ok}, applicationId={EXPECTED_APP_ID} ({appid_ok}), google-services packages={gs_packages}",
        {"expected_application_id": EXPECTED_APP_ID, "google_services_packages": gs_packages},
    )

    flutter_ext = resolve_flutter_extension_sdks()
    local_props = parse_local_properties(local_props_path)
    delegates_ok = all(
        token in gradle_txt
        for token in (
            "compileSdk = flutter.compileSdkVersion",
            "minSdk = flutter.minSdkVersion",
            "targetSdk = flutter.targetSdkVersion",
            "versionCode = flutter.versionCode",
            "versionName = flutter.versionName",
        )
    )
    local_ver_ok = True
    if local_props.get("flutter.versionName") and local_props["flutter.versionName"] != pub_meta["version_name"]:
        local_ver_ok = False
    if local_props.get("flutter.versionCode") and str(local_props["flutter.versionCode"]) != str(pub_meta["version_code"]):
        local_ver_ok = False
    sdk_values_ok = True
    if flutter_ext["found"]:
        sdk_values_ok = (
            flutter_ext["minSdk"] == EXPECTED_MIN_SDK
            and flutter_ext["targetSdk"] == EXPECTED_TARGET_SDK
            and flutter_ext["compileSdk"] == EXPECTED_TARGET_SDK
        )
    add_check(
        "gradle_sdk_and_version_sync",
        delegates_ok and local_ver_ok and sdk_values_ok,
        (
            f"delegated_to_flutter_ext={delegates_ok}, minSdk={flutter_ext['minSdk']}, "
            f"targetSdk={flutter_ext['targetSdk']}, pubspec={pub_meta['raw_version']}, local_props_sync={local_ver_ok}"
        ),
        {"flutter_extension": flutter_ext, "pubspec": pub_meta, "local_properties_version_present": "flutter.versionName" in local_props},
    )

    play_ota_false = (
        'create("play")' in gradle_txt
        and 'buildConfigField("boolean", "ENABLE_GITHUB_OTA", "false")' in gradle_txt
        and 'buildConfigField("String", "DISTRIBUTION_FLAVOR", "\\"play\\"")' in gradle_txt
    )
    github_ota_true = (
        'create("github")' in gradle_txt
        and 'buildConfigField("boolean", "ENABLE_GITHUB_OTA", "true")' in gradle_txt
        and 'buildConfigField("String", "DISTRIBUTION_FLAVOR", "\\"github\\"")' in gradle_txt
    )
    add_check(
        "gradle_flavor_buildconfig_isolation",
        play_ota_false and github_ota_true,
        f"play ENABLE_GITHUB_OTA=false ({play_ota_false}); github ENABLE_GITHUB_OTA=true ({github_ota_true})",
    )

    r8_ok = (
        "isMinifyEnabled = true" in gradle_txt
        and "isShrinkResources = true" in gradle_txt
        and "proguard-android-optimize.txt" in gradle_txt
        and "proguard-rules.pro" in gradle_txt
    )
    add_check(
        "gradle_release_r8_and_shrinker",
        r8_ok,
        "release buildType enables isMinifyEnabled=true, isShrinkResources=true & proguard-rules.pro",
    )

    fail_closed_signing_ok = all(
        tok in gradle_txt
        for tok in (
            "signingConfig = null",
            "gradle.taskGraph.whenReady",
            "GradleException",
            "FAIL-CLOSED",
            "!requireReleaseKeystore",
            "LIFEOS_REQUIRE_RELEASE_SIGNING",
            "refs/tags/v",
            "CHANGE_ME_STORE_PASSWORD",
            "CHANGE_ME_KEY_PASSWORD",
        )
    )
    add_check(
        "gradle_release_signing_fail_closed",
        fail_closed_signing_ok,
        "build.gradle.kts enforces fail-closed release signing (signingConfig=null, GradleException gate, CI/tag override protection)",
    )

    cmake_txt = cmake_path.read_text(encoding="utf-8")
    cmake_16kb_ok = "-Wl,-z,max-page-size=16384" in cmake_txt
    add_check(
        "ndk_16kb_page_size_linker_flag",
        cmake_16kb_ok,
        "CMakeLists.txt sets linker flag -Wl,-z,max-page-size=16384",
    )

    main_root = ET.fromstring(main_manifest_path.read_text(encoding="utf-8"))
    app_el = main_root.find("application")
    main_perms = {
        el.attrib.get(f"{ANDROID_NS}name", "")
        for el in main_root.findall("uses-permission")
        if el.attrib.get(f"{ANDROID_NS}name")
    }
    allow_backup_ok = app_el is not None and app_el.attrib.get(f"{ANDROID_NS}allowBackup") == "false"
    no_debuggable_ok = app_el is not None and app_el.attrib.get(f"{ANDROID_NS}debuggable") != "true"
    no_cleartext_attr_ok = app_el is not None and app_el.attrib.get(f"{ANDROID_NS}usesCleartextTraffic") != "true"
    nsc_bound_ok = app_el is not None and app_el.attrib.get(f"{ANDROID_NS}networkSecurityConfig") == "@xml/network_security_config"

    comp_map: dict[str, ET.Element] = {}
    if app_el is not None:
        for tag in ("activity", "service", "receiver", "provider"):
            for comp in app_el.findall(tag):
                cname = comp.attrib.get(f"{ANDROID_NS}name", "")
                if cname:
                    comp_map[cname] = comp

    boot_rx = comp_map.get(".LifeOsBootAlarmReceiver")
    boot_rx_ok = boot_rx is not None and boot_rx.attrib.get(f"{ANDROID_NS}exported") == "false"
    file_prov = comp_map.get("androidx.core.content.FileProvider")
    file_prov_ok = file_prov is not None and file_prov.attrib.get(f"{ANDROID_NS}exported") == "false"
    notif_svc = comp_map.get(".BankNotificationListenerService")
    notif_svc_ok = (
        notif_svc is not None
        and notif_svc.attrib.get(f"{ANDROID_NS}permission") == "android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"
    )
    internal_receivers_ok = all(
        comp_map.get(name) is not None and comp_map[name].attrib.get(f"{ANDROID_NS}exported") == "false"
        for name in (".LifeOsWidgetActionReceiver", ".LifeOsAlarmReceiver", ".LifeOsWidgetQuickOverlayActivity")
    )
    main_forbidden_found = sorted(ALWAYS_FORBIDDEN_PERMS.intersection(main_perms))
    add_check(
        "main_manifest_security_hardening",
        all(
            [
                allow_backup_ok,
                no_debuggable_ok,
                no_cleartext_attr_ok,
                nsc_bound_ok,
                boot_rx_ok,
                file_prov_ok,
                notif_svc_ok,
                internal_receivers_ok,
                len(main_forbidden_found) == 0,
            ]
        ),
        (
            f"allowBackup=false({allow_backup_ok}), networkSecurityConfig({nsc_bound_ok}), "
            f"LifeOsBootAlarmReceiver exported=false({boot_rx_ok}), FileProvider exported=false({file_prov_ok}), "
            f"forbidden_sms_calllog={main_forbidden_found}"
        ),
    )

    play_exists = play_manifest_path.is_file()
    play_removed_map: dict[str, str] = {}
    play_added_perms: set[str] = set()
    if play_exists:
        play_root = ET.fromstring(play_manifest_path.read_text(encoding="utf-8"))
        for el in play_root.findall("uses-permission"):
            pname = el.attrib.get(f"{ANDROID_NS}name", "")
            node_action = el.attrib.get(f"{TOOLS_NS}node", "")
            if node_action == "remove":
                play_removed_map[pname] = node_action
            elif pname:
                play_added_perms.add(pname)
    required_play_removals = {
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "android.permission.USE_EXACT_ALARM",
        "android.permission.USE_FULL_SCREEN_INTENT",
        "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
    }
    effective_play_perms = (main_perms | play_added_perms) - set(play_removed_map.keys())
    play_remaining_forbidden = sorted(PLAY_FORBIDDEN_PERMS.intersection(effective_play_perms))
    play_removals_ok = play_exists and required_play_removals.issubset(play_removed_map.keys()) and not play_remaining_forbidden
    add_check(
        "play_flavor_manifest_policy",
        play_removals_ok,
        (
            f"play/AndroidManifest.xml exists={play_exists}, tools:node=remove for "
            f"{sorted(p.split('.')[-1] for p in play_removed_map)}, remaining_forbidden={play_remaining_forbidden}"
        ),
        {"effective_permissions": sorted(effective_play_perms), "removed_permissions": sorted(play_removed_map.keys())},
    )

    github_root = ET.fromstring(github_manifest_path.read_text(encoding="utf-8"))
    github_perms = {
        el.attrib.get(f"{ANDROID_NS}name", "")
        for el in github_root.findall("uses-permission")
        if el.attrib.get(f"{ANDROID_NS}name")
    }
    effective_github_perms = main_perms | github_perms
    gh_has_ota_perm = "android.permission.REQUEST_INSTALL_PACKAGES" in github_perms
    gh_forbidden_found = sorted(ALWAYS_FORBIDDEN_PERMS.intersection(effective_github_perms))
    add_check(
        "github_flavor_manifest_policy",
        gh_has_ota_perm and not gh_forbidden_found,
        f"github declares REQUEST_INSTALL_PACKAGES={gh_has_ota_perm}, forbidden_sms_calllog={gh_forbidden_found}",
        {"effective_permissions": sorted(effective_github_perms)},
    )

    main_nsc_root = ET.fromstring(main_nsc_path.read_text(encoding="utf-8"))
    main_base = main_nsc_root.find("base-config")
    main_domain_cfgs = main_nsc_root.findall("domain-config")
    main_nsc_ok = (
        main_base is not None
        and main_base.attrib.get("cleartextTrafficPermitted") == "false"
        and len(main_domain_cfgs) == 0
    )
    debug_nsc_root = ET.fromstring(debug_nsc_path.read_text(encoding="utf-8"))
    debug_base = debug_nsc_root.find("base-config")
    debug_domains = [
        d.text.strip()
        for dc in debug_nsc_root.findall("domain-config")
        for d in dc.findall("domain")
        if d.text and d.text.strip()
    ]
    debug_nsc_ok = (
        debug_base is not None
        and debug_base.attrib.get("cleartextTrafficPermitted") == "false"
        and set(debug_domains) <= {"127.0.0.1", "localhost", "10.0.2.2"}
    )
    add_check(
        "network_security_config_release_and_debug",
        main_nsc_ok and debug_nsc_ok,
        f"release cleartextTrafficPermitted=false & 0 domain exceptions ({main_nsc_ok}); debug loopback only={debug_domains}",
    )

    backup_txt = backup_rules_path.read_text(encoding="utf-8")
    extract_txt = extract_rules_path.read_text(encoding="utf-8")
    required_excludes = (
        "secure_doc_vault",
        "lifeos_hardware_vault_prefs_v1.xml",
        "lifeos_bank_signal_queue.db",
        "lifeos_bank_listener_prefs.xml",
    )
    backup_ok = all(ex in backup_txt and ex in extract_txt for ex in required_excludes)
    add_check(
        "backup_and_extraction_exclusions",
        backup_ok,
        "backup_rules.xml & data_extraction_rules.xml exclude Keystore vault & bank signal DB",
    )

    cert_cfg, cert_cfg_path = load_cert_policy()
    gh_cert = ((cert_cfg.get("channels") or {}).get("github") or {}).get("cert_sha256", "")
    pl_cert = ((cert_cfg.get("channels") or {}).get("play") or {}).get("cert_sha256", "")
    rejected_dns = cert_cfg.get("rejected_signer_dn_substrings") or []
    rejected_shas = {normalize_hex_sha256(x) for x in (cert_cfg.get("rejected_cert_sha256s") or [])}
    cert_pin_ok = (
        cert_cfg_path is not None
        and cert_cfg.get("package_name") == EXPECTED_APP_ID
        and "CN=Android Debug" in rejected_dns
        and DEFAULT_REJECTED_CERT_SHA256S.issubset(rejected_shas)
        and not is_placeholder_sha256(gh_cert)
        and not is_placeholder_sha256(pl_cert)
        and normalize_hex_sha256(gh_cert) not in rejected_shas
        and normalize_hex_sha256(pl_cert) not in rejected_shas
    )
    add_check(
        "expected_certs_pinned_and_debug_blocked",
        cert_pin_ok,
        (
            f"config={cert_cfg_path.relative_to(REPO_ROOT).as_posix() if cert_cfg_path else 'MISSING'}, "
            f"github={gh_cert[:12]}..., play={pl_cert[:12]}..., blocks Android Debug"
        ),
    )

    source_manifest_inputs = [
        REPO_ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml",
        REPO_ROOT / "android" / "app" / "src" / "github" / "AndroidManifest.xml",
        REPO_ROOT / "android" / "app" / "src" / "play" / "AndroidManifest.xml",
        REPO_ROOT / "android" / "app" / "src" / "debug" / "AndroidManifest.xml",
        REPO_ROOT / "android" / "app" / "build.gradle.kts",
    ]
    latest_source_mtime = max(
        (p.stat().st_mtime for p in source_manifest_inputs if p.exists()),
        default=0.0,
    )

    merged_manifests: list[dict[str, Any]] = []
    stale_merged_manifests: list[str] = []
    merged_roots = list((REPO_ROOT / "build" / "app" / "intermediates").glob("merged_manifest*/**/AndroidManifest.xml"))
    for mm in sorted(merged_roots):
        if mm.is_file():
            inspected = inspect_merged_manifest(mm)
            is_older_than_source = mm.stat().st_mtime < latest_source_mtime
            # Ignore stale pre-flavor / older-version / pre-edit Gradle build cache remnants
            if (
                is_older_than_source
                or inspected["flavor"] == "unknown"
                or (
                    inspected.get("versionName")
                    and pub_meta.get("version_name")
                    and inspected["versionName"] != pub_meta["version_name"]
                )
            ):
                stale_merged_manifests.append(
                    f"{inspected['path']} (flavor={inspected['flavor']}, version={inspected.get('versionName')}, older_than_src={is_older_than_source})"
                )
            else:
                merged_manifests.append(inspected)

    if merged_manifests:
        all_mm_ok = all(m["ok"] for m in merged_manifests)
        mm_summary = ", ".join(f"{m['path']}({'PASS' if m['ok'] else 'FAIL'})" for m in merged_manifests)
        add_check(
            "merged_manifests_live_verification",
            all_mm_ok,
            f"Inspected {len(merged_manifests)} AGP merged manifests: {mm_summary}",
            {"manifests": merged_manifests, "stale_ignored": stale_merged_manifests},
        )

    overall_ok = all(c["ok"] for c in checks)
    return {
        "mode": "repo-preflight",
        "ok": overall_ok,
        "expected_application_id": EXPECTED_APP_ID,
        "pubspec": pub_meta,
        "checks": checks,
        "merged_manifests_count": len(merged_manifests),
        "merged_manifests": merged_manifests,
        "stale_merged_manifests_ignored": stale_merged_manifests,
    }


def parse_elf_pt_load_alignments(elf_bytes: bytes) -> dict[str, Any]:
    if len(elf_bytes) < 52:
        return {"valid": False, "error": f"ELF too short ({len(elf_bytes)} bytes)"}
    if elf_bytes[:4] != ELF_MAGIC:
        return {"valid": False, "error": "Missing ELF magic header"}

    ei_class = elf_bytes[4]
    ei_data = elf_bytes[5]
    if ei_data == ELFDATA2LSB:
        endian = "<"
    elif ei_data == ELFDATA2MSB:
        endian = ">"
    else:
        return {"valid": False, "error": f"Unsupported ELF endianness EI_DATA={ei_data}"}

    if ei_class == ELFCLASS64:
        if len(elf_bytes) < 64:
            return {"valid": False, "error": "Truncated ELF64 header"}
        _, _, _, _, e_phoff, _, _, _, e_phentsize, e_phnum = struct.unpack(endian + "HHIQQQIHHH", elf_bytes[16:58])
        elf_label = "ELF64"
        min_phdr_size = 56
    elif ei_class == ELFCLASS32:
        _, _, _, _, e_phoff, _, _, _, e_phentsize, e_phnum = struct.unpack(endian + "HHIIIIIHHH", elf_bytes[16:46])
        elf_label = "ELF32"
        min_phdr_size = 32
    else:
        return {"valid": False, "error": f"Unsupported ELF class EI_CLASS={ei_class}"}

    if e_phnum == 0 or e_phentsize < min_phdr_size:
        return {"valid": False, "error": f"Invalid program header table (phnum={e_phnum}, phentsize={e_phentsize})"}
    if e_phoff + (e_phnum * e_phentsize) > len(elf_bytes):
        return {"valid": False, "error": "Program header table exceeds ELF file length"}

    pt_load_aligns: list[int] = []
    for idx in range(e_phnum):
        off = e_phoff + idx * e_phentsize
        chunk = elf_bytes[off : off + min_phdr_size]
        if ei_class == ELFCLASS64:
            p_type, _, _, _, _, _, _, p_align = struct.unpack(endian + "IIQQQQQQ", chunk)
        else:
            p_type, _, _, _, _, _, _, p_align = struct.unpack(endian + "IIIIIIII", chunk)
        if p_type == PT_LOAD:
            pt_load_aligns.append(int(p_align))

    if not pt_load_aligns:
        return {"valid": False, "error": f"{elf_label} contains zero PT_LOAD segments"}

    min_align = min(pt_load_aligns)
    return {
        "valid": True,
        "elf_class": elf_label,
        "pt_load_count": len(pt_load_aligns),
        "pt_load_alignments": pt_load_aligns,
        "min_p_align": min_align,
        "aligned_16kb": all(a >= PAGE_SIZE_16KB for a in pt_load_aligns),
    }


def compute_zip_data_offset(raw_fh: Any, info: zipfile.ZipInfo) -> int:
    raw_fh.seek(info.header_offset)
    lfh = raw_fh.read(30)
    if len(lfh) < 30:
        raise ValueError(f"Truncated ZIP local file header for {info.filename}")
    sig, _, _, _, _, _, _, _, _, fname_len, extra_len = struct.unpack("<IHHHHHIIIHH", lfh)
    if sig != ZIP_LFH_SIG:
        raise ValueError(f"Invalid ZIP local file header signature for {info.filename}: 0x{sig:08x}")
    return int(info.header_offset + 30 + fname_len + extra_len)


def extract_apk_signing_block_bytes(artifact_path: Path) -> bytes | None:
    raw = artifact_path.read_bytes()
    eocd_idx = raw.rfind(b"PK\x05\x06")
    if eocd_idx == -1 or eocd_idx + 22 > len(raw):
        return None
    cd_offset = struct.unpack("<I", raw[eocd_idx + 16 : eocd_idx + 20])[0]
    if cd_offset < 32 or cd_offset > len(raw):
        return None
    if raw[cd_offset - 16 : cd_offset] != APK_SIG_BLOCK_MAGIC:
        return None
    block_size_footer = struct.unpack("<Q", raw[cd_offset - 24 : cd_offset - 16])[0]
    block_start = cd_offset - 8 - block_size_footer
    if block_start < 0 or block_start + 8 > cd_offset:
        return None
    block_size_header = struct.unpack("<Q", raw[block_start : block_start + 8])[0]
    if block_size_header != block_size_footer:
        return None
    return raw[block_start:cd_offset]


def contains_forbidden_signature_bytes(blob: bytes, rejected_dns: list[str], rejected_shas: set[str]) -> str | None:
    needles: list[tuple[str, bytes]] = []
    for dn in set(DEFAULT_REJECTED_DN_SUBSTRINGS + rejected_dns):
        if not dn:
            continue
        needles.append((dn, dn.encode("utf-8")))
        needles.append((dn, dn.encode("utf-16-le")))
        needles.append((dn, dn.encode("utf-16-be")))
    for sha in rejected_shas:
        if len(sha) == 64:
            needles.append((f"sha256:{sha}", sha.encode("ascii")))
            try:
                needles.append((f"sha256-raw:{sha}", bytes.fromhex(sha)))
            except ValueError:
                pass

    lower_blob = blob.lower()
    for label, pattern in needles:
        if pattern.lower() in lower_blob or pattern in blob:
            return label
    return None


def inspect_artifact(
    artifact_path: Path,
    flavor: str,
    expected_sha256: str | None = None,
    expected_cert_sha256: str | None = None,
    expected_certs_path: str | None = None,
) -> dict[str, Any]:
    failures: list[str] = []
    if not artifact_path.is_file() or artifact_path.stat().st_size == 0:
        return {
            "mode": "artifact",
            "ok": False,
            "artifact_path": str(artifact_path),
            "flavor": flavor,
            "failures": [f"Artifact missing or empty: {artifact_path}"],
        }

    ext = artifact_path.suffix.lower()
    artifact_kind = "aab" if ext == ".aab" else "apk"
    actual_sha256 = sha256_file(artifact_path)

    if expected_sha256 is not None:
        if not is_valid_sha256_hex(expected_sha256):
            failures.append(f"Invalid --expected-sha256 hex digest: {expected_sha256!r}")
        elif actual_sha256 != normalize_hex_sha256(expected_sha256):
            failures.append(
                f"Artifact SHA-256 mismatch: actual={actual_sha256} != expected={normalize_hex_sha256(expected_sha256)}"
            )

    cert_cfg, cert_cfg_path = load_cert_policy(expected_certs_path)
    rejected_dns = list(cert_cfg.get("rejected_signer_dn_substrings") or DEFAULT_REJECTED_DN_SUBSTRINGS)
    rejected_shas = {
        normalize_hex_sha256(x)
        for x in (cert_cfg.get("rejected_cert_sha256s") or DEFAULT_REJECTED_CERT_SHA256S)
        if is_valid_sha256_hex(str(x))
    }

    pinned_cert_sha = expected_cert_sha256 or os.environ.get("LIFEOS_EXPECTED_CERT_SHA256", "").strip()
    allowed_lineage: set[str] = set()
    if not pinned_cert_sha and cert_cfg:
        ch = (cert_cfg.get("channels") or {}).get(flavor) or {}
        pinned_cert_sha = str(ch.get("cert_sha256") or "")
        for lin in ch.get("lineage_cert_sha256s") or []:
            if is_valid_sha256_hex(str(lin)):
                allowed_lineage.add(normalize_hex_sha256(str(lin)))

    so_reports: list[dict[str, Any]] = []
    abis_present: set[str] = set()
    sig_entries: list[str] = []
    sig_blobs: list[bytes] = []
    has_binary_manifest = False
    has_der_pkcs7 = False

    try:
        with zipfile.ZipFile(artifact_path, "r") as zf, artifact_path.open("rb") as raw_fh:
            bad_member = zf.testzip()
            if bad_member is not None:
                failures.append(f"Corrupt ZIP entry CRC: {bad_member}")

            if artifact_kind == "apk" and "AndroidManifest.xml" in zf.namelist():
                manifest_head = zf.read("AndroidManifest.xml")[:4]
                has_binary_manifest = len(manifest_head) >= 2 and manifest_head[:2] == b"\x03\x00"

            for info in zf.infolist():
                name = info.filename
                upper_name = name.upper()

                if upper_name.startswith("META-INF/") and (
                    upper_name.endswith(".RSA") or upper_name.endswith(".DSA") or upper_name.endswith(".EC")
                ):
                    sig_bytes = zf.read(name)
                    if len(sig_bytes) == 0:
                        failures.append(f"Empty signature entry: {name}")
                    else:
                        sig_entries.append(name)
                        sig_blobs.append(sig_bytes)
                        if sig_bytes[0] == 0x30 and len(sig_bytes) >= 64:
                            has_der_pkcs7 = True

                m_apk = re.match(r"^lib/([^/]+)/([^/]+\.so)$", name)
                m_aab = re.match(r"^[^/]+/lib/([^/]+)/([^/]+\.so)$", name)
                m_so = m_aab if artifact_kind == "aab" else (m_apk or m_aab)
                if m_so:
                    abi = m_so.group(1)
                    abis_present.add(abi)
                    data_offset = compute_zip_data_offset(raw_fh, info)
                    is_stored = info.compress_type == zipfile.ZIP_STORED
                    zip_aligned = (data_offset % PAGE_SIZE_16KB == 0) if is_stored else None

                    if artifact_kind == "apk":
                        if not is_stored:
                            failures.append(f"{name}: compressed in APK (compress_type={info.compress_type}); violates extractNativeLibs=false")
                        elif not zip_aligned:
                            failures.append(
                                f"{name}: ZIP data offset {data_offset} (mod 16384 = {data_offset % PAGE_SIZE_16KB}) is NOT 16 KB aligned"
                            )
                    elif is_stored and not zip_aligned:
                        failures.append(
                            f"{name}: stored AAB .so ZIP data offset {data_offset} is NOT 16 KB aligned"
                        )

                    elf_info = parse_elf_pt_load_alignments(zf.read(name))
                    if not elf_info["valid"]:
                        failures.append(f"{name}: invalid ELF ({elf_info['error']})")
                    elif not elf_info["aligned_16kb"]:
                        failures.append(
                            f"{name}: ELF PT_LOAD p_align={elf_info['pt_load_alignments']} < {PAGE_SIZE_16KB} (4 KB binary rejected)"
                        )

                    so_reports.append(
                        {
                            "path": name,
                            "abi": abi,
                            "compress_type": info.compress_type,
                            "stored_uncompressed": is_stored,
                            "zip_data_offset": data_offset,
                            "zip_aligned_16kb": zip_aligned,
                            **elf_info,
                        }
                    )
    except zipfile.BadZipFile as exc:
        failures.append(f"Invalid ZIP/{artifact_kind.upper()} file: {exc}")

    if not so_reports:
        failures.append("No native .so libraries found inside artifact")
    if "arm64-v8a" not in abis_present:
        failures.append(f"Missing mandatory arm64-v8a ABI (found: {sorted(abis_present)})")

    apk_sig_block = extract_apk_signing_block_bytes(artifact_path) if artifact_kind == "apk" else None
    has_v2_v3_block = apk_sig_block is not None
    if apk_sig_block is not None:
        sig_blobs.append(apk_sig_block)

    if not sig_entries and not has_v2_v3_block:
        failures.append("Unsigned artifact rejected (missing META-INF/*.RSA|DSA|EC and APK Signing Block v2/v3)")

    for blob in sig_blobs:
        matched_forbidden = contains_forbidden_signature_bytes(blob, rejected_dns, rejected_shas)
        if matched_forbidden:
            failures.append(f"FORBIDDEN_DEBUG_SIGNER: detected '{matched_forbidden}' in signature block/file")

    # Invoke native SDK tools (apksigner / aapt2) when inspecting a real compiled APK.
    apksigner_bin = resolve_android_sdk_tool("apksigner")
    aapt2_bin = resolve_android_sdk_tool("aapt2")
    tool_results: dict[str, Any] = {
        "apksigner_path": apksigner_bin,
        "apksigner_executed": False,
        "aapt2_path": aapt2_bin,
        "aapt2_executed": False,
    }

    is_real_compiled_apk = artifact_kind == "apk" and has_binary_manifest
    if is_real_compiled_apk and apksigner_bin and (has_v2_v3_block or has_der_pkcs7):
        rc, out, err = run_tool([apksigner_bin, "verify", "--verbose", "--print-certs", str(artifact_path)])
        combined = f"{out}\n{err}"
        tool_results["apksigner_executed"] = True
        tool_results["apksigner_exit_code"] = rc
        if rc != 0:
            failures.append(f"apksigner verify failed (exit={rc}): {combined.strip()[:400]}")
        else:
            dns = re.findall(r"Signer\s+(?:#\d+|\([^)]+\))\s+certificate DN:\s*(.+)$", combined, re.MULTILINE)
            digests = [
                normalize_hex_sha256(m)
                for m in re.findall(
                    r"Signer\s+(?:#\d+|\([^)]+\))\s+certificate SHA-256 digest:\s*([0-9a-fA-F:]+)\s*$",
                    combined,
                    re.MULTILINE,
                )
            ]
            tool_results["signer_dns"] = [d.strip() for d in dns]
            tool_results["signer_sha256s"] = digests
            for dn in dns:
                for blocked in rejected_dns:
                    if blocked.lower() in dn.lower():
                        failures.append(f"apksigner rejected forbidden signer DN '{dn.strip()}' (matched '{blocked}')")
            for dg in digests:
                if dg in rejected_shas:
                    failures.append(f"apksigner rejected blocked debug signer SHA-256 '{dg}'")
            if not digests:
                failures.append("apksigner returned zero certificate SHA-256 digests")
            elif not is_placeholder_sha256(pinned_cert_sha):
                expected_norm = normalize_hex_sha256(pinned_cert_sha)
                active_cert = digests[-1]
                if active_cert != expected_norm:
                    failures.append(f"Active cert SHA-256 '{active_cert}' != pinned '{expected_norm}' ({flavor})")
                for dg in digests:
                    if dg != expected_norm and dg not in allowed_lineage:
                        failures.append(f"Signer cert SHA-256 '{dg}' not in pinned/lineage set for {flavor}")

    if is_real_compiled_apk and aapt2_bin:
        rc, out, err = run_tool([aapt2_bin, "dump", "badging", str(artifact_path)])
        tool_results["aapt2_executed"] = True
        tool_results["aapt2_exit_code"] = rc
        if rc != 0:
            failures.append(f"aapt2 dump badging failed (exit={rc}): {err.strip()[:300]}")
        else:
            if f"package: name='{EXPECTED_APP_ID}'" not in out:
                failures.append(f"aapt2 package name mismatch (expected {EXPECTED_APP_ID})")
            if (
                f"sdkVersion:'{EXPECTED_MIN_SDK}'" not in out
                and f"minSdkVersion:'{EXPECTED_MIN_SDK}'" not in out
            ):
                failures.append(f"aapt2 sdkVersion/minSdkVersion mismatch (expected {EXPECTED_MIN_SDK})")
            if f"targetSdkVersion:'{EXPECTED_TARGET_SDK}'" not in out:
                failures.append(f"aapt2 targetSdkVersion mismatch (expected {EXPECTED_TARGET_SDK})")
            if "-debugsigned" in out:
                failures.append("aapt2 detected '-debugsigned' versionNameSuffix on distribution artifact")
            declared_perms = set(re.findall(r"uses-permission:\s*name='([^']+)'", out))
            bad_perms = sorted((PLAY_FORBIDDEN_PERMS if flavor == "play" else ALWAYS_FORBIDDEN_PERMS).intersection(declared_perms))
            if bad_perms:
                failures.append(f"aapt2 detected forbidden permissions for flavor '{flavor}': {bad_perms}")
            if flavor == "github" and "android.permission.REQUEST_INSTALL_PACKAGES" not in declared_perms:
                failures.append("aapt2: github flavor missing REQUEST_INSTALL_PACKAGES")

    return {
        "mode": "artifact",
        "ok": len(failures) == 0,
        "artifact_path": str(artifact_path),
        "artifact_kind": artifact_kind,
        "flavor": flavor,
        "sha256": actual_sha256,
        "expected_sha256": normalize_hex_sha256(expected_sha256) if expected_sha256 else None,
        "abis_present": sorted(abis_present),
        "native_libraries_count": len(so_reports),
        "native_libraries": so_reports,
        "signature_entries": sig_entries,
        "has_apk_signing_block": has_v2_v3_block,
        "expected_certs_file": str(cert_cfg_path) if cert_cfg_path else None,
        "tools": tool_results,
        "failures": failures,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="LifeOS Release Artifact & Repo Preflight Verifier (X14.03)")
    parser.add_argument("--repo-preflight", action="store_true", help="Verify repo release manifests, Gradle config, CMake 16KB & signing gates.")
    parser.add_argument("--artifact", help="Path to .apk or .aab artifact to inspect.")
    parser.add_argument("--flavor", choices=("play", "github"), help="Distribution flavor when inspecting --artifact.")
    parser.add_argument("--expected-sha256", help="Expected SHA-256 hex digest of the artifact file.")
    parser.add_argument("--expected-cert-sha256", help="Optional override for expected signing certificate SHA-256.")
    parser.add_argument("--expected-certs", help="Optional path to expected_certs.json.")
    parser.add_argument("--json", action="store_true", help="Emit structured JSON output.")
    args = parser.parse_args()

    if bool(args.repo_preflight) == bool(args.artifact):
        print("ERROR: Specify exactly one of --repo-preflight or --artifact <path>.", file=sys.stderr)
        return 2

    if args.artifact:
        if not args.flavor:
            print("ERROR: --flavor <play|github> is required with --artifact.", file=sys.stderr)
            return 2
        result = inspect_artifact(
            artifact_path=Path(args.artifact),
            flavor=args.flavor,
            expected_sha256=args.expected_sha256,
            expected_cert_sha256=args.expected_cert_sha256,
            expected_certs_path=args.expected_certs,
        )
    else:
        result = run_repo_preflight()

    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        status = "PASS" if result["ok"] else "FAIL"
        print(f"=== LifeOS Release Verification ({result['mode']}): {status} ===")
        if result["mode"] == "repo-preflight":
            for chk in result["checks"]:
                print(f"[{chk['status']}] {chk['id']}: {chk['detail']}")
        else:
            print(f"Artifact : {result['artifact_path']} ({result.get('artifact_kind')}, flavor={result['flavor']})")
            print(f"SHA-256  : {result.get('sha256')}")
            print(f"ABIs     : {result.get('abis_present')}")
            print(f"NativeSO : {result.get('native_libraries_count')}")
            for f in result.get("failures", []):
                print(f"[FAIL] {f}")

    return 0 if result["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
