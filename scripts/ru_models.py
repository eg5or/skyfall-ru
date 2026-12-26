#!/usr/bin/env python3
"""Verify Skyfall RU assets, optionally download or stage them. Python 3.9+."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / "models"
SUPPORT = Path.home() / "Library/Application Support/Skyfall RU"
SPEECH = ("gigaam/model.int8.onnx", "gigaam/tokens.txt", "voice/silero_vad_v5.onnx")
GEMMA = "gemma-4-E2B-skyfall_coreai_4k.litertlm"


def artifacts():
    # Allow only these four non-archive destinations, even if the manifest grows.
    items = {}
    entry = {}
    for line in (ROOT / "config/models.lock").read_text(encoding="utf-8").splitlines() + [""]:
        line = line.strip()
        if line.startswith("#"):
            continue
        if not line or line.startswith("["):
            name = entry.get("dest")
            if name in (*SPEECH, GEMMA):
                if name in items or "archive" in entry:
                    raise ValueError(f"Unexpected manifest entry for {name}")
                items[name] = entry
            entry = {}
        else:
            key, value = line.split(": ", 1)
            entry[key] = value
    return items


def verify(path, item):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != int(item["bytes"]):
        raise ValueError(f"Missing, linked or wrong-sized file: {path}")
    sha = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            sha.update(chunk)
    if sha.hexdigest() != item["sha256"]:
        raise ValueError(f"SHA-256 mismatch: {path}")


def prepare(root, item, source=None):
    target = root / item["dest"]
    if root.is_symlink() or target.parent.is_symlink() or target.is_symlink():
        raise ValueError(f"Refusing a symbolic link at {target}")
    target.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    if target.exists():
        verify(target, item)
    else:
        with tempfile.TemporaryDirectory(dir=target.parent) as temp:
            path = Path(temp) / "asset"
            if source is not None:
                # A local APFS copy can share storage while remaining independently writable.
                if subprocess.run(["/bin/cp", "-c", source, path], check=False).returncode:
                    shutil.copyfile(source, path)
            else:
                subprocess.run([
                    "/usr/bin/curl", "-q", "--proto", "=https", "--fail", "--location",
                    "--retry", "2", "--max-filesize", item["bytes"], "--output", path,
                    "--", item["url"],
                ], check=True)
            verify(path, item)
            path.chmod(0o600)
            os.link(path, target)  # Atomic, and never overwrites an existing file.
    print(f"OK  {item['dest']}  {item['sha256']}")


def record_gemma(root, item):
    # Gemma 1.0 and 1.1 have the same size. Skyfall assumes 1.0 if this note is absent.
    note = root / "installed-model.json"
    fields = {name: item[name] for name in ("version", "url", "sha256")}
    fields["bytes"] = int(item["bytes"])
    if note.is_symlink():
        raise ValueError(f"Refusing a symbolic link at {note}")
    if note.exists():
        existing = json.loads(note.read_text(encoding="utf-8"))
        if any(existing.get(key) != value for key, value in fields.items()):
            raise ValueError(f"Existing model metadata conflicts with the lock: {note}")
    else:
        with tempfile.TemporaryDirectory(dir=root) as temp:
            path = Path(temp) / note.name
            path.write_text(json.dumps(fields) + "\n", encoding="utf-8")
            path.chmod(0o600)
            os.link(path, note)
    print(f"Gemma {fields['version']} metadata OK")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--speech-only", action="store_true", help="omit Gemma")
    parser.add_argument("--fetch", action="store_true", help="fetch missing files into models/")
    parser.add_argument("--stage", action="store_true", help="copy verified files into Application Support")
    args = parser.parse_args()
    items = artifacts()
    names = SPEECH if args.speech_only else (*SPEECH, GEMMA)
    for name in names:
        if args.fetch:
            prepare(CACHE, items[name])
        else:
            verify(CACHE / name, items[name])
            print(f"OK  {name}  {items[name]['sha256']}")
    if args.stage:
        if SUPPORT.is_symlink():
            raise ValueError("Refusing to stage through a symlink")
        SUPPORT.mkdir(mode=0o700, exist_ok=True)
        for name in names:
            prepare(SUPPORT / "models", items[name], CACHE / name)
        if GEMMA in names:
            record_gemma(SUPPORT / "models", items[GEMMA])


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
