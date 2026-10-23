#!/usr/bin/env python3
"""Fail fast on a missing/stale locked graph for the nested Core AI runtime.

The outer Xcode workspace's Package.resolved cannot supply dependencies to
AICoreKit/Runtime/CoreAIRuntime: it is a separate Swift Package graph.
"""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "Runtime" / "CoreAIRuntime"
MANIFEST = RUNTIME / "Package.swift"
RESOLVED = RUNTIME / "Package.resolved"

def fail(message: str) -> None:
    sys.exit(f"error: Core AI runtime lockfile: {message}")

if not MANIFEST.is_file():
    fail(f"missing manifest {MANIFEST}")
if not RESOLVED.is_file():
    fail(f"missing {RESOLVED}. Commit the full nested dependency graph.")

manifest_bytes = MANIFEST.read_bytes()
manifest = manifest_bytes.decode("utf-8")
match = re.search(
    r'\.package\(\s*url:\s*"https://github\.com/apple/coreai-models",'
    r'\s*revision:\s*"([0-9a-f]{40})"',
    manifest,
)
if not match:
    fail("expected one exact apple/coreai-models revision in Package.swift")

try:
    lock = json.loads(RESOLVED.read_text(encoding="utf-8"))
except (OSError, ValueError) as error:
    fail(f"invalid JSON: {error}")

if lock.get("version") != 3:
    fail("expected a SwiftPM v3 Package.resolved")

expected_hash = hashlib.sha256(manifest_bytes).hexdigest()
if lock.get("originHash") != expected_hash:
    fail("originHash is stale; regenerate Package.resolved after editing Package.swift")

pins = lock.get("pins")
if not isinstance(pins, list):
    fail("missing dependency pins")

by_identity = {}
for pin in pins:
    if not isinstance(pin, dict):
        fail("malformed dependency pin")
    name = pin.get("identity")
    if not isinstance(name, str) or name in by_identity:
        fail(f"duplicate/invalid dependency identity: {name!r}")
    state = pin.get("state")
    if not isinstance(state, dict) or not re.fullmatch(
        r"[0-9a-f]{40}", str(state.get("revision", ""))
    ):
        fail(f"missing exact git revision for {name}")
    by_identity[name] = pin

coreai = by_identity.get("coreai-models")
if (coreai is None
    or coreai.get("location") != "https://github.com/apple/coreai-models"
    or coreai.get("state", {}).get("revision") != match.group(1)):
    fail("coreai-models pin disagrees with the manifest's exact revision")

# Don't mistake a one-pin lockfile for the complete Core AI graph. The
# pinned Apple manifest requires these direct packages and transitive pins.
for name in ("swift-transformers", "xgrammar", "hummingbird", "swift-argument-parser"):
    if name not in by_identity:
        fail(f"missing Apple Core AI transitive pin: {name}")

print(f"Core AI runtime graph locked: {len(pins)} pins, "
      f"coreai-models {match.group(1)[:12]}")
