#!/usr/bin/env python3
"""Fail-fast preflight checks for the Android Flutter build (private fork).

Runs in a small CI job before the runtime/app builds so the mistakes that
used to surface an hour into the Windows build fail in about a minute:

* version consistency: pubspec.yaml carries exactly one
  ``version: X.Y.Z+N`` line and the acceptance marker in
  OperitBuildIdentity.dart starts with ``vX.Y.Z+N`` (the 67-vs-66 and
  marker-vs-pubspec mismatches from earlier rounds);
* the two Cargo release manifests still agree with each other (they keep
  the upstream shared version on purpose and are NOT compared against
  pubspec);
* no duplicate top-level class/object/interface declarations in the
  vendored sherpa-onnx Kotlin sources (the duplicate-declaration failure
  from Build #5);
* every AndroidManifest.xml under the Flutter app is well-formed XML;
* every plugin manifest.json parses as JSON;
* no duplicate Android resource files (same res dir + name, different
  extension) and no duplicate value-resource names in one values dir;
* ThemeAssetImage(storagePath:) never receives a String? variable without
  a direct null guard next to it (Build #10: folding the guard into a
  ``hasCustomImage || ...`` boolean lost Dart null promotion and only
  failed an hour into the Windows compile).

Warnings never fail the build; errors exit 1 with a Chinese summary line
per problem so the log tail is readable without digging.

Usage: python tools/build_scripts/preflight_check.py [--root DIR]
       [--expect-version 2.1.2+68]
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ERRORS: list[str] = []
WARNINGS: list[str] = []


def error(message: str) -> None:
    ERRORS.append(message)
    print(f"预检失败: {message}", flush=True)


def warn(message: str) -> None:
    WARNINGS.append(message)
    print(f"预检警告: {message}", flush=True)


def ok(message: str) -> None:
    print(f"预检通过: {message}", flush=True)


def check_versions(root: Path, expect: str | None) -> None:
    pubspec = root / "apps/flutter/app/pubspec.yaml"
    if not pubspec.is_file():
        error(f"找不到 {pubspec.relative_to(root)}")
        return
    matches = re.findall(
        r"^version:\s*(\d+\.\d+\.\d+)\+([1-9][0-9]*)\s*$",
        pubspec.read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    if len(matches) != 1:
        error(f"pubspec.yaml 必须有且只有一行 version: X.Y.Z+N，实际 {len(matches)} 行")
        return
    version = f"{matches[0][0]}+{matches[0][1]}"
    ok(f"pubspec 版本 {version}")
    if expect and version != expect:
        error(f"pubspec 版本 {version} 与期望 {expect} 不一致")

    identity = root / "apps/flutter/app/lib/core/application/OperitBuildIdentity.dart"
    if not identity.is_file():
        error(f"找不到 {identity.relative_to(root)}")
    else:
        marker = re.search(
            r"operitBuildMarker\s*=\s*'([^']*)'",
            identity.read_text(encoding="utf-8"),
        )
        if marker is None:
            error("OperitBuildIdentity.dart 里找不到 operitBuildMarker")
        elif not marker.group(1).startswith(f"v{version} "):
            error(
                f"验收标志 {marker.group(1)!r} 与 pubspec 版本 v{version} 不一致，"
                "两处要同改"
            )
        else:
            ok(f"验收标志 {marker.group(1)!r} 与 pubspec 一致")

    # Cargo manifests keep the upstream shared release version; only check
    # they agree with each other (release_artifacts.release_version()).
    cargo_versions = []
    for relative in ("core/crates/runtime/application/Cargo.toml", "apps/cli/Cargo.toml"):
        path = root / relative
        if not path.is_file():
            warn(f"找不到 {relative}，跳过 Cargo 版本一致性检查")
            continue
        found = re.search(
            r"^\[package\][^\[]*?^version\s*=\s*\"([^\"]+)\"",
            path.read_text(encoding="utf-8"),
            re.MULTILINE | re.DOTALL,
        )
        if found is None:
            warn(f"{relative} 里解析不到 package.version，跳过")
        else:
            cargo_versions.append((relative, found.group(1)))
    if len(cargo_versions) == 2:
        if cargo_versions[0][1] != cargo_versions[1][1]:
            error(f"Cargo 共享版本不一致: {cargo_versions}")
        else:
            ok(f"Cargo 共享版本 {cargo_versions[0][1]}（上游版本，不与 pubspec 比）")


def check_sherpa_duplicates(root: Path) -> None:
    sherpa = (
        root
        / "apps/flutter/app/android/app/src/main/kotlin/com/k2fsa/sherpa/onnx"
    )
    if not sherpa.is_dir():
        warn("找不到 sherpa-onnx Kotlin 目录，跳过重复声明检查")
        return
    declared: dict[str, Path] = {}
    errors_before = len(ERRORS)
    pattern = re.compile(
        r"^(?:public\s+|internal\s+|private\s+)?"
        r"(?:data\s+|sealed\s+|abstract\s+|open\s+|final\s+|enum\s+|value\s+)*"
        r"(?:class|object|interface)\s+([A-Za-z_][A-Za-z0-9_]*)",
        re.MULTILINE,
    )
    for source in sorted(sherpa.rglob("*.kt")) + sorted(sherpa.rglob("*.java")):
        for name in pattern.findall(source.read_text(encoding="utf-8", errors="replace")):
            if name in declared and declared[name] != source:
                error(
                    f"sherpa-onnx 重复声明 {name}: "
                    f"{declared[name].relative_to(root)} 与 {source.relative_to(root)}"
                )
            declared.setdefault(name, source)
    if len(ERRORS) == errors_before:
        ok(f"sherpa-onnx 无重复声明（{len(declared)} 个类型）")


def check_manifests(root: Path) -> None:
    android = root / "apps/flutter/app/android"
    manifests = sorted(android.rglob("AndroidManifest.xml")) if android.is_dir() else []
    if not manifests:
        warn("找不到 AndroidManifest.xml，跳过 XML 检查")
        return
    for manifest in manifests:
        # Skip build outputs if a local tree is checked.
        if "build" in manifest.relative_to(android).parts:
            continue
        try:
            ET.parse(manifest)
        except ET.ParseError as exc:
            error(f"{manifest.relative_to(root)} XML 不合法: {exc}")
    ok(f"AndroidManifest.xml 共 {len(manifests)} 个，XML 合法性已查")


def check_plugin_manifests(root: Path) -> None:
    plugins = root / "plugins/packages"
    manifests = sorted(plugins.rglob("manifest.json")) if plugins.is_dir() else []
    manifests = [m for m in manifests if "node_modules" not in m.parts]
    if not manifests:
        warn("找不到插件 manifest.json，跳过插件 JSON 检查")
        return
    for manifest in manifests:
        try:
            json.loads(manifest.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            error(f"{manifest.relative_to(root)} JSON 不合法: {exc}")
    ok(f"插件 manifest.json 共 {len(manifests)} 个，JSON 合法性已查")


def check_resources(root: Path) -> None:
    res = root / "apps/flutter/app/android/app/src/main/res"
    if not res.is_dir():
        warn("找不到 res 目录，跳过资源重复检查")
        return
    seen_files: dict[tuple[str, str], Path] = {}
    for path in sorted(res.rglob("*")):
        if not path.is_file():
            continue
        key = (path.parent.name, path.stem)
        if key in seen_files and seen_files[key].suffix != path.suffix:
            warn(
                f"资源重名 {path.parent.name}/{path.stem}: "
                f"{seen_files[key].name} 与 {path.name}（AAPT 可能报重复资源）"
            )
        seen_files.setdefault(key, path)
    for values_dir in sorted(res.glob("values*")):
        names: dict[tuple[str, str], Path] = {}
        for path in sorted(values_dir.glob("*.xml")):
            try:
                tree = ET.parse(path)
            except ET.ParseError:
                continue  # reported by the manifest/XML style checks if relevant
            for element in tree.getroot():
                name = element.get("name")
                if not name:
                    continue
                key = (element.tag, name)
                if key in names and names[key] != path:
                    warn(
                        f"{values_dir.name} 里 {element.tag} 资源 {name} 重复定义: "
                        f"{names[key].name} 与 {path.name}"
                    )
                names.setdefault(key, path)
    ok("Android 资源重复检查完成（重复只警告，不拦构建）")


def check_build_scripts_compile(root: Path) -> None:
    scripts = root / "tools/build_scripts"
    if not scripts.is_dir():
        return
    for script in sorted(scripts.glob("*.py")):
        try:
            compile(script.read_text(encoding="utf-8"), str(script), "exec")
        except SyntaxError as exc:
            error(f"{script.relative_to(root)} Python 语法错误: {exc}")
    ok("tools/build_scripts/*.py 语法检查完成")


def check_dart_nullable_theme_asset(root: Path) -> None:
    lib = root / "apps/flutter/app/lib"
    if not lib.is_dir():
        warn("找不到 Flutter lib 目录，跳过 Dart 可空检查")
        return
    errors_before = len(ERRORS)
    usage = re.compile(r"ThemeAssetImage\(\s*storagePath:\s*([A-Za-z_][A-Za-z0-9_]*)\s*[,)]")
    for source in sorted(lib.rglob("*.dart")):
        text = source.read_text(encoding="utf-8", errors="replace")
        nullable = set(
            re.findall(r"\bString\?\s+([A-Za-z_][A-Za-z0-9_]*)\b", text)
        )
        # Locals aliased from a nullable field/expression are nullable too.
        nullable |= set(
            re.findall(
                r"\bfinal\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*[A-Za-z_][A-Za-z0-9_]*\?\.",
                text,
            )
        )
        if not nullable:
            continue
        lines = text.splitlines()
        for match in usage.finditer(text):
            name = match.group(1)
            if name not in nullable:
                continue
            line_no = text.count("\n", 0, match.start()) + 1
            window = "\n".join(lines[max(0, line_no - 7) : line_no])
            if f"{name} != null" in window or f"{name} == null" in window:
                continue  # direct guard next to the use promotes it
            error(
                f"{source.relative_to(root)}:{line_no} ThemeAssetImage 的 "
                f"storagePath 传了可空变量 {name} 且旁边没有直接判空"
                "（布尔变量里的判空在加了 || 后不能提升类型），"
                "先转成非空本地变量再传"
            )
    if len(ERRORS) == errors_before:
        ok("Dart ThemeAssetImage 可空传参检查通过")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--expect-version", help="例如 2.1.2+68；不给则只查各处一致")
    args = parser.parse_args()
    root = args.root.resolve()
    print(f"预检开始，仓库根目录 {root}", flush=True)
    check_versions(root, args.expect_version)
    check_sherpa_duplicates(root)
    check_manifests(root)
    check_plugin_manifests(root)
    check_resources(root)
    check_build_scripts_compile(root)
    check_dart_nullable_theme_asset(root)
    if ERRORS:
        print(f"预检不通过，共 {len(ERRORS)} 个问题，先修好再触发全量构建。", flush=True)
        return 1
    print(f"预检全部通过（警告 {len(WARNINGS)} 条）。", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
