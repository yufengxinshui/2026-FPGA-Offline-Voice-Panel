#!/usr/bin/env python3
"""同步正式 UTF-8 源码到 Vivado GBK 工作副本；正式主源码只读不改。"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import zipfile
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DEST = Path(r"E:\BRICS\runs\lite_gui\src")
SOURCE_DIRS = ("rtl", "sim", "constraints")
SUFFIXES = {".sv", ".svh", ".v", ".xdc"}
COMMENT_REPLACEMENTS = {"I²C": "I2C", "I²S": "I2S"}
MANIFEST_NAME = "vivado_gbk_manifest.json"


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sources() -> list[Path]:
    return sorted(
        (p for directory in SOURCE_DIRS for p in (ROOT / directory).rglob("*")
         if p.is_file() and p.suffix.lower() in SUFFIXES),
        key=lambda p: p.as_posix(),
    )


def normalize_for_gbk(text: str, relative: Path) -> tuple[str, int]:
    """仅在 // 注释中替换 CP936 不支持的上标，避免触碰逻辑和字符串。"""
    replacements = 0
    output = []
    for line in text.splitlines(keepends=True):
        code, separator, comment = line.partition("//")
        if separator:
            for old, new in COMMENT_REPLACEMENTS.items():
                replacements += comment.count(old)
                comment = comment.replace(old, new)
        output.append(code + separator + comment)
    normalized = "".join(output)
    remaining = [old for old in COMMENT_REPLACEMENTS if old in normalized]
    if remaining:
        raise ValueError(f"{relative}: 上标字符不在 // 注释中，拒绝自动替换: {remaining}")
    return normalized, replacements


def atomic_write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".encoding_tmp")
    temporary.write_bytes(data)
    os.replace(temporary, path)


def backup_destination(destination: Path) -> Path | None:
    existing = [p for p in destination.rglob("*") if p.is_file() and p.suffix.lower() in SUFFIXES]
    if not existing:
        return None
    backup = destination.parent / "src_utf8_backup_before_gbk.zip"
    if backup.exists():
        return backup
    with zipfile.ZipFile(backup, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(existing):
            archive.write(path, path.relative_to(destination.parent))
    with zipfile.ZipFile(backup) as archive:
        if archive.testzip() is not None:
            raise RuntimeError(f"备份 ZIP 校验失败: {backup}")
    return backup


def check_manifest(destination: Path) -> None:
    manifest_path = destination / MANIFEST_NAME
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("schema") != 1 or manifest.get("encoding") != "GBK/CP936":
        raise ValueError("清单格式或编码标记不匹配")
    for record in manifest["files"]:
        path = destination / record["path"]
        data = path.read_bytes()
        if sha256(data) != record["output_sha256"]:
            raise ValueError(f"工作副本哈希不匹配: {path}")
        data.decode("gbk")
    print(json.dumps({
        "result": "PASS",
        "checked_files": len(manifest["files"]),
        "manifest": str(manifest_path),
    }, ensure_ascii=False, indent=2))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dest", type=Path, default=DEFAULT_DEST, help="Vivado 独立工作副本 src 目录")
    parser.add_argument("--check", action="store_true", help="只校验现有 GBK 副本，不写文件")
    args = parser.parse_args()

    destination = args.dest.resolve()
    source_root = ROOT.resolve()
    if destination == source_root or source_root in destination.parents or destination in source_root.parents:
        raise ValueError("目标目录不得等于或包含正式源码目录")
    if args.check:
        check_manifest(destination)
        return

    input_files = sources()
    if not input_files:
        raise RuntimeError("未找到正式 RTL/仿真/约束源文件")
    original_hashes = {p: sha256(p.read_bytes()) for p in input_files}
    backup = backup_destination(destination)
    records = []
    changed = 0
    replacement_total = 0
    chinese_files = 0

    for source in input_files:
        relative = source.relative_to(ROOT)
        raw = source.read_bytes()
        text = raw.decode("utf-8-sig")
        normalized, replacements = normalize_for_gbk(text, relative)
        encoded = normalized.encode("gbk")
        if encoded.decode("gbk") != normalized:
            raise UnicodeError(f"GBK 回读内容不一致: {relative}")
        if any(ord(character) > 127 for character in normalized):
            chinese_files += 1

        target = destination / relative
        status = "unchanged"
        if not target.exists() or target.read_bytes() != encoded:
            atomic_write(target, encoded)
            changed += 1
            status = "converted" if target.suffix.lower() in SUFFIXES else "written"
        if target.read_bytes() != encoded:
            raise OSError(f"写入后哈希不一致: {target}")
        replacement_total += replacements
        records.append({
            "path": relative.as_posix(),
            "source_sha256": sha256(raw),
            "output_sha256": sha256(encoded),
            "comment_replacements": replacements,
            "status": status,
        })

    for source, expected in original_hashes.items():
        if sha256(source.read_bytes()) != expected:
            raise RuntimeError(f"正式主源码在同步过程中发生变化: {source}")

    expected_paths = {record["path"] for record in records}
    extra_paths = sorted(
        p.relative_to(destination).as_posix()
        for p in destination.rglob("*")
        if p.is_file() and p.suffix.lower() in SUFFIXES
        and p.relative_to(destination).as_posix() not in expected_paths
    )
    manifest = {
        "schema": 1,
        "generated_at": datetime.now().astimezone().isoformat(),
        "encoding": "GBK/CP936",
        "source_root": str(source_root),
        "destination": str(destination),
        "source_files_unchanged": True,
        "file_count": len(records),
        "chinese_file_count": chinese_files,
        "changed_file_count": changed,
        "comment_replacement_count": replacement_total,
        "backup_zip": str(backup) if backup else None,
        "extra_files_not_deleted": extra_paths,
        "files": records,
    }
    atomic_write(destination / MANIFEST_NAME,
                 (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8"))
    print(json.dumps({key: value for key, value in manifest.items() if key != "files"},
                     ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
