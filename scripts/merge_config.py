#!/usr/bin/env python3
"""
merge_config.py — atomic, idempotent config-file mergers for package-cooldown.

All writes are atomic (tmp-in-same-dir + os.replace). Running twice produces
the same file. Exits 0 on success, non-zero on error.

Subcommands
-----------
  npmrc    FILE KEY VALUE          .npmrc flat key=value (un-comments or appends)
  flat_kv  FILE KEY VALUE          flat key=value without comment handling
  ini      FILE SECTION KEY VALUE  INI [section] key = value
  yarnrc   FILE GATE               .yarnrc.yml  npmMinimalAgeGate: "Nd"
  bunfig   FILE SECONDS            bunfig.toml  [install] minimumReleaseAge = N
  uv_toml  FILE SPEC               uv.toml root-level  exclude-newer = "SPEC"
  deno     FILE DAYS               deno.json  minimumDependencyAge: "PND"
  condarc  FILE DAYS               .condarc   informational comment block
  utc_ago  DAYS                    prints ISO-8601 timestamp N days in the past
"""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def atomic_write(path: Path, text: str) -> None:
    """Write *text* to *path* atomically; creates parent dirs as needed."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-cooldown-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def read_or_empty(path: Path) -> str:
    return path.read_text(encoding="utf-8") if path.exists() else ""


def ensure_trailing_newline(lines: list[str]) -> list[str]:
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += "\n"
    return lines


# ---------------------------------------------------------------------------
# Subcommands
# ---------------------------------------------------------------------------

def cmd_npmrc(args: list[str]) -> None:
    """npmrc FILE KEY VALUE — set KEY=VALUE, un-commenting existing occurrences."""
    if len(args) != 3:
        sys.exit("usage: npmrc FILE KEY VALUE")
    path, key, value = Path(args[0]), args[1], args[2]
    lines = read_or_empty(path).splitlines(keepends=True)
    # Match active lines, commented-out lines, and lines with surrounding spaces
    key_re = re.compile(r"^\s*#?\s*" + re.escape(key) + r"\s*=")
    out: list[str] = []
    found = False
    for line in lines:
        if key_re.match(line):
            if not found:
                out.append(f"{key}={value}\n")
                found = True
            # drop duplicate occurrences
        else:
            out.append(line)
    if not found:
        ensure_trailing_newline(out)
        out.append(f"{key}={value}\n")
    atomic_write(path, "".join(out))


def cmd_flat_kv(args: list[str]) -> None:
    """flat_kv FILE KEY VALUE — set KEY=VALUE (no comment handling)."""
    if len(args) != 3:
        sys.exit("usage: flat_kv FILE KEY VALUE")
    path, key, value = Path(args[0]), args[1], args[2]
    lines = read_or_empty(path).splitlines(keepends=True)
    key_re = re.compile(r"^\s*" + re.escape(key) + r"\s*=")
    out: list[str] = []
    found = False
    for line in lines:
        if key_re.match(line):
            if not found:
                out.append(f"{key}={value}\n")
                found = True
        else:
            out.append(line)
    if not found:
        ensure_trailing_newline(out)
        out.append(f"{key}={value}\n")
    atomic_write(path, "".join(out))


def cmd_ini(args: list[str]) -> None:
    """ini FILE SECTION KEY VALUE — upsert KEY = VALUE under [SECTION]."""
    if len(args) != 4:
        sys.exit("usage: ini FILE SECTION KEY VALUE")
    path, section, key, value = Path(args[0]), args[1], args[2], args[3]
    lines = read_or_empty(path).splitlines(keepends=True)
    sec_header = f"[{section}]"
    key_re = re.compile(r"^\s*" + re.escape(key) + r"\s*=")
    in_section = False
    found_section = False
    found_key = False
    out: list[str] = []

    for line in lines:
        stripped = line.strip()
        is_section = (stripped.startswith("[") and stripped.endswith("]")
                      and not stripped.startswith("[["))

        if is_section:
            # Leaving the target section without having written the key yet
            if in_section and not found_key:
                out.append(f"{key} = {value}\n")
                found_key = True
            in_section = stripped == sec_header
            if in_section:
                found_section = True
            out.append(line)
            continue

        if in_section and key_re.match(line):
            out.append(f"{key} = {value}\n")
            found_key = True
            continue

        out.append(line)

    # Target section was the last section (or only section)
    if in_section and not found_key:
        ensure_trailing_newline(out)
        out.append(f"{key} = {value}\n")
        found_key = True

    # Section was never found — append it
    if not found_section:
        ensure_trailing_newline(out)
        out.append(f"\n[{section}]\n{key} = {value}\n")

    atomic_write(path, "".join(out))


def cmd_yarnrc(args: list[str]) -> None:
    """yarnrc FILE GATE — set npmMinimalAgeGate: "GATE" in .yarnrc.yml."""
    if len(args) != 2:
        sys.exit('usage: yarnrc FILE GATE   (e.g. "14d")')
    path, gate = Path(args[0]), args[1]
    lines = read_or_empty(path).splitlines(keepends=True)
    key_re = re.compile(r"^\s*npmMinimalAgeGate\s*:")
    out: list[str] = []
    found = False
    for line in lines:
        if key_re.match(line):
            if not found:
                out.append(f'npmMinimalAgeGate: "{gate}"\n')
                found = True
        else:
            out.append(line)
    if not found:
        ensure_trailing_newline(out)
        out.append(f'npmMinimalAgeGate: "{gate}"\n')
    atomic_write(path, "".join(out))


def cmd_bunfig(args: list[str]) -> None:
    """bunfig FILE SECONDS — set minimumReleaseAge under [install] in bunfig.toml."""
    if len(args) != 2:
        sys.exit("usage: bunfig FILE SECONDS")
    path, seconds = Path(args[0]), int(args[1])
    lines = read_or_empty(path).splitlines(keepends=True)
    key_re = re.compile(r"^(\s*)minimumReleaseAge\s*=")
    found_key = False
    found_section = False
    section_idx: int | None = None
    out: list[str] = []

    for i, line in enumerate(lines):
        if line.strip() == "[install]":
            found_section = True
            section_idx = len(out)
            out.append(line)
            continue
        m = key_re.match(line)
        if m:
            indent = m.group(1)
            out.append(f"{indent}minimumReleaseAge = {seconds}\n")
            found_key = True
            continue
        out.append(line)

    if found_key:
        atomic_write(path, "".join(out))
        return

    if found_section and section_idx is not None:
        # Insert immediately after [install] header line
        # section_idx points to the header's position in `out`, so +1 is first body line
        insert_at = section_idx + 1
        out.insert(insert_at, f"minimumReleaseAge = {seconds}\n")
    else:
        ensure_trailing_newline(out)
        out.append(f"\n[install]\nminimumReleaseAge = {seconds}\n")

    atomic_write(path, "".join(out))


def cmd_uv_toml(args: list[str]) -> None:
    """uv_toml FILE SPEC — set root-level exclude-newer in standalone uv.toml.

    Standalone uv.toml (e.g. ~/.config/uv/uv.toml) uses root-level keys,
    NOT [tool.uv] (that's only for pyproject.toml). This function handles
    both formats: if [tool.uv] exists it writes there; otherwise root level.
    """
    if len(args) != 2:
        sys.exit('usage: uv_toml FILE SPEC   (e.g. "7 days" or "2024-01-01T00:00:00Z")')
    path, spec = Path(args[0]), args[1]
    lines = read_or_empty(path).splitlines(keepends=True)
    key_re = re.compile(r'^(\s*)exclude-newer\s*=')

    # Detect whether this file uses [tool.uv] (pyproject-style) or root level
    has_tool_uv = any(line.strip() == "[tool.uv]" for line in lines)
    target_section = "[tool.uv]" if has_tool_uv else None

    in_target = not has_tool_uv  # root-level files are always "in target"
    found_key = False
    found_section = not has_tool_uv
    out: list[str] = []

    for line in lines:
        stripped = line.strip()
        is_section = (stripped.startswith("[") and stripped.endswith("]")
                      and not stripped.startswith("[["))

        if is_section:
            if in_target and not found_key:
                out.append(f'exclude-newer = "{spec}"\n')
                found_key = True
            in_target = stripped == target_section
            if in_target:
                found_section = True
            out.append(line)
            continue

        if in_target and key_re.match(line):
            indent = key_re.match(line).group(1)
            out.append(f'{indent}exclude-newer = "{spec}"\n')
            found_key = True
            continue

        out.append(line)

    if in_target and not found_key:
        ensure_trailing_newline(out)
        out.append(f'exclude-newer = "{spec}"\n')
        found_key = True

    if not found_section:
        # No [tool.uv] section and no root key yet — append root-level key
        ensure_trailing_newline(out)
        out.append(f'exclude-newer = "{spec}"\n')
    elif not found_key and has_tool_uv:
        # [tool.uv] exists but loop ended without writing — append section
        ensure_trailing_newline(out)
        out.append(f"\n[tool.uv]\nexclude-newer = \"{spec}\"\n")

    atomic_write(path, "".join(out))


def cmd_deno(args: list[str]) -> None:
    """deno FILE DAYS — set minimumDependencyAge: "PND" in deno.json."""
    if len(args) != 2:
        sys.exit("usage: deno FILE DAYS")
    path, days = Path(args[0]), int(args[1])
    raw = read_or_empty(path).strip()
    obj: dict = {}
    if raw:
        try:
            parsed = json.loads(raw)
        except json.JSONDecodeError as exc:
            sys.exit(f"deno: cannot parse {path}: {exc}")
        if not isinstance(parsed, dict):
            sys.exit(f"deno: {path} is not a JSON object")
        obj = parsed
    obj["minimumDependencyAge"] = f"P{days}D"
    atomic_write(path, json.dumps(obj, indent=2) + "\n")


_CONDARC_BEGIN = "# --- package-cooldown-policy (begin) ---"
_CONDARC_END   = "# --- package-cooldown-policy (end) ---"


def cmd_condarc(args: list[str]) -> None:
    """condarc FILE DAYS — upsert an informational comment block in .condarc."""
    if len(args) != 2:
        sys.exit("usage: condarc FILE DAYS")
    path, days = Path(args[0]), int(args[1])
    block = (
        f"{_CONDARC_BEGIN}\n"
        "# conda/mamba have no publish-age gate. Use conda-lock, explicit pins,\n"
        f"# and trusted channels. Informational target: {days} days.\n"
        f"{_CONDARC_END}\n"
    )
    text = read_or_empty(path)
    if _CONDARC_BEGIN in text:
        start = text.index(_CONDARC_BEGIN)
        end_idx = text.index(_CONDARC_END, start) + len(_CONDARC_END)
        # Strip one trailing newline after the block if present
        tail = text[end_idx:]
        if tail.startswith("\n"):
            tail = tail[1:]
        text = text[:start] + block + tail
    else:
        if text and not text.endswith("\n"):
            text += "\n"
        text = block + text
    atomic_write(path, text)


def cmd_utc_ago(args: list[str]) -> None:
    """utc_ago DAYS — print UTC ISO-8601 timestamp N days in the past."""
    if len(args) != 1:
        sys.exit("usage: utc_ago DAYS")
    days = int(args[0])
    ts = datetime.now(timezone.utc) - timedelta(days=days)
    print(ts.strftime("%Y-%m-%dT%H:%M:%SZ"))


# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

COMMANDS = {
    "npmrc":    cmd_npmrc,
    "flat_kv":  cmd_flat_kv,
    "ini":      cmd_ini,
    "yarnrc":   cmd_yarnrc,
    "bunfig":   cmd_bunfig,
    "uv_toml":  cmd_uv_toml,
    "deno":     cmd_deno,
    "condarc":  cmd_condarc,
    "utc_ago":  cmd_utc_ago,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        cmds = " | ".join(COMMANDS)
        print(f"usage: merge_config.py <{cmds}> [args...]", file=sys.stderr)
        sys.exit(1)
    COMMANDS[sys.argv[1]](sys.argv[2:])
