#!/usr/bin/env bash
# lib.sh — sourced by cooldown.sh; never executed directly.
# Requires bash 3.2+ (macOS default). Fish/zsh users invoke via shebang.

# ---------------------------------------------------------------------------
# Guard: must be sourced, not executed
# ---------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "lib.sh is a library — source it, don't run it." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Terminal colours (auto-disabled when stdout is not a TTY or NO_COLOR is set)
# ---------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  _BOLD='\033[1m'
  _DIM='\033[2m'
  _RED='\033[31m'
  _GREEN='\033[32m'
  _YELLOW='\033[33m'
  _CYAN='\033[36m'
  _RESET='\033[0m'
else
  _BOLD='' _DIM='' _RED='' _GREEN='' _YELLOW='' _CYAN='' _RESET=''
fi

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
say()   { printf '%b\n' "$*"; }
title() { say "${_BOLD}${*}${_RESET}"; }
info()  { say "${_CYAN}  ${*}${_RESET}"; }
ok()    { say "${_GREEN}  ✓ ${*}${_RESET}"; }
warn()  { say "${_YELLOW}  ⚠ ${*}${_RESET}"; }
err()   { say "${_RED}  ✗ ${*}${_RESET}" >&2; }
skip()  { say "${_DIM}  — ${*}${_RESET}"; }

# Dry-run wrapper: print what would happen instead of doing it.
# Usage: maybe_run DESCRIPTION CMD [ARGS...]
maybe_run() {
  local desc="$1"; shift
  if [[ "${DRY_RUN:-0}" == "1" ]]; then
    say "${_DIM}  [dry-run] ${desc}${_RESET}"
  else
    "$@"
  fi
}

# ---------------------------------------------------------------------------
# Prerequisite checks
# ---------------------------------------------------------------------------
require_python3() {
  if ! command -v python3 >/dev/null 2>&1; then
    err "python3 is required but not found in PATH."
    return 1
  fi
}

has_cmd() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
# Config file path helpers
# ---------------------------------------------------------------------------

# .npmrc: prefer npm's own resolution, fall back to ~/.npmrc
npmrc_user_path() {
  local p
  if has_cmd npm; then
    p="$(npm config get userconfig 2>/dev/null || true)"
    if [[ -n "${p}" && "${p}" != "undefined" ]]; then echo "${p}"; return; fi
  fi
  echo "${HOME}/.npmrc"
}

# pnpm global rc
pnpm_global_config_path() {
  if has_cmd pnpm; then
    local gc
    gc="$(pnpm config get globalconfig 2>/dev/null || true)"
    if [[ -n "${gc}" && "${gc}" != "undefined" ]]; then
      echo "${gc}"; return
    fi
  fi
  if [[ "$(uname -s)" == "Darwin" ]]; then
    echo "${HOME}/Library/Preferences/pnpm/rc"
  else
    echo "${XDG_CONFIG_HOME:-${HOME}/.config}/pnpm/rc"
  fi
}

# ~/.yarnrc.yml (Yarn Berry global)
yarnrc_user_path() { echo "${HOME}/.yarnrc.yml"; }

# pip user config
pip_user_config_path() {
  if [[ "$(uname -s)" == "Darwin" ]]; then
    local lib="${HOME}/Library/Application Support/pip"
    [[ -d "${lib}" ]] && echo "${lib}/pip.conf" && return
  fi
  echo "${XDG_CONFIG_HOME:-${HOME}/.config}/pip/pip.conf"
}

# uv user config (standalone — root-level keys, NOT [tool.uv])
uv_user_config_path() {
  echo "${XDG_CONFIG_HOME:-${HOME}/.config}/uv/uv.toml"
}

# bun global bunfig — documented path is ~/.bunfig.toml
bunfig_user_path() { echo "${HOME}/.bunfig.toml"; }

# deno user config
deno_user_config_path() {
  echo "${XDG_CONFIG_HOME:-${HOME}/.config}/deno/deno.json"
}

# conda user condarc
condarc_user_path() { echo "${HOME}/.condarc"; }

# ---------------------------------------------------------------------------
# Version helpers (Python-powered for portability)
# ---------------------------------------------------------------------------

# Returns "major.minor" of pip, empty string if pip not found
pip_version() {
  has_cmd pip || { echo ""; return; }
  pip --version 2>/dev/null | sed -n 's/^pip \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p'
}

# version_ge A B → exits 0 if A >= B (both "major.minor")
version_ge() {
  python3 - "$1" "$2" <<'PY'
import sys
def parse(v):
    parts = v.split(".")[:2]
    return tuple(int(p) if p.isdigit() else 0 for p in parts)
sys.exit(0 if parse(sys.argv[1]) >= parse(sys.argv[2]) else 1)
PY
}

# Yarn major version number, or "0" if not found
yarn_major() {
  has_cmd yarn || { echo "0"; return; }
  yarn --version 2>/dev/null | cut -d. -f1
}
