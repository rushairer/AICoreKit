#!/usr/bin/env python3
"""Create a versioned model manifest and flat release assets from a real export.
No binaries or credentials are committed. Publish only after licensing and device QA.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--source", required=True, type=Path)
parser.add_argument("--output", required=True, type=Path)
parser.add_argument("--artifact-id", default="qwen3-0.6b-ios-v1")
parser.add_argument("--source-id", default="Qwen/Qwen3-0.6B")
args = parser.parse_args()
source = args.source.resolve(strict=True)
output = args.output.resolve()
if not source.is_dir() or output.exists() or output.is_relative_to(source):
    parser.error("source must be a directory; output must be new and outside source")
profile = json.loads((source / "aicorekit-model-profile.json").read_text())
if profile.get("model") != args.source_id or profile.get("platform") != "iOS" or profile.get("contextLength") != 4096:
    parser.error("expected the matching iOS 4096-context exported model profile")
files = []
for path in sorted(source.rglob("*")):
    if path.is_symlink():
        parser.error(f"symlink not supported: {path}")
    if not path.is_file():
        continue
    relative = path.relative_to(source)
    if any(part.startswith(".") for part in relative.parts):
        continue
    if any("\\" in part or ":" in part or any(ord(c) < 32 or ord(c) == 127 for c in part) for part in relative.parts):
        parser.error(f"unsupported model path: {relative}")
    size = path.stat().st_size
    if size > 2_000_000_000:
        parser.error("asset exceeds release limit; a split-artifact format is required")
    files.append((path, relative.as_posix(), size))
if not files or len(files) > 900 or not 0 < sum(f[2] for f in files) <= 4_000_000_000:
    parser.error("model release exceeds manifest limits")
if not any(size > 0 and any(p.lower().endswith(".aimodel") for p in name.split("/")) for _, name, size in files):
    parser.error("missing nonempty .aimodel data")
if len({name.lower() for _, name, _ in files}) != len(files):
    parser.error("case-insensitive path collision")
output.mkdir(parents=True)
try:
    entries = []
    for index, (path, name, size) in enumerate(files):
        asset = f"model-{index:05d}"
        with path.open("rb") as data:
            hasher = hashlib.sha256()
            for chunk in iter(lambda: data.read(1024 * 1024), b""):
                hasher.update(chunk)
            digest = hasher.hexdigest()
        shutil.copyfile(path, output / asset)
        entries.append(dict(path=name, asset=asset, bytes=size, sha256=digest))
    manifest = dict(schemaVersion=1, artifactID=args.artifact_id,
                    sourceIdentifier=args.source_id, files=entries)
    (output / "model-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
except BaseException:
    shutil.rmtree(output)
    raise
print(f"Created {len(entries)} assets in {output}; publish the manifest last.")
