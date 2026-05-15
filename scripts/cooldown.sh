#!/usr/bin/env bash
# cooldown.sh — set minimum package publication age across all major package managers.
#
# Works when invoked from bash, zsh, or fish (fish calls it as a subprocess;
# the shebang ensures bash executes it). Requires bash 3.2+, python3, and sed.
#
# Usage
#   cooldown.sh [OPTIONS]
#
# Options
#   --days N           Minimum age in days (default: 14)
#   --manager M[,M…]   Comma-separated list: npm pnpm yarn pip uv bun deno
#                      cargo go conda  OR  all  (default: all)
#   --dry-run          Print what would change; write nothing
#   --quiet            Suppress info lines; show only ok/warn/err
#   --non-interactive  Never prompt; use defaults (auto-set when stdin is not a tty)
#   --help             Show this message
#
# Exit codes
#   0   All requested managers configured (or skipped with a warning)
#   1   One or more managers failed with an error
#   2   Usage error (bad flag, invalid days value, etc.)

set -euo pipefail

# ---------------------------------------------------------------------------
# Locate sibling files regardless of cwd
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

MERGE="${SCRIPT_DIR}/merge_config.py"

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
DAYS=14
DAYS_EXPLICIT=0
MANAGERS="all"
DRY_RUN=0
QUIET=0
# Non-interactive when stdin is not a tty (CI, agents, pipes)
if [[ -t 0 ]]; then
  NON_INTERACTIVE=0
else
  NON_INTERACTIVE=1
fi

usage() {
  local code="${1:-0}"
  if [[ "${code}" -eq 0 ]]; then
    sed -n '3,23p' "${BASH_SOURCE[0]}" | sed 's/^# \?//'
  else
    sed -n '3,23p' "${BASH_SOURCE[0]}" | sed 's/^# \?//' >&2
  fi
  exit "${code}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --days)           DAYS="$2";      DAYS_EXPLICIT=1; shift 2 ;;
    --days=*)         DAYS="${1#*=}"; DAYS_EXPLICIT=1; shift   ;;
    --manager)        MANAGERS="$2";  shift 2 ;;
    --manager=*)      MANAGERS="${1#*=}"; shift ;;
    --dry-run)        DRY_RUN=1;      shift   ;;
    --quiet)          QUIET=1;        shift   ;;
    --non-interactive) NON_INTERACTIVE=1; shift ;;
    --help|-h)        usage 0 ;;
    --) shift; break ;;
    -*) err "Unknown flag: $1"; usage 2 ;;
    *)  break ;;
  esac
done

# Validate --days
if ! printf '%s' "${DAYS}" | grep -qE '^[1-9][0-9]*$'; then
  err "--days must be a positive integer (got: ${DAYS})"
  exit 2
fi

# Re-export so maybe_run and subshells see it
export DRY_RUN

# Suppress info() when --quiet
if [[ "${QUIET}" == "1" ]]; then info() { :; }; fi

# Interactive prompt — only when running in a terminal and not suppressed
ask_days() {
  if [[ "${NON_INTERACTIVE}" == "1" || "${DAYS_EXPLICIT}" == "1" ]]; then return; fi
  local input
  printf 'Minimum age in days [%s]: ' "${DAYS}"
  read -r input || true
  if [[ -n "${input}" ]]; then
    if ! printf '%s' "${input}" | grep -qE '^[1-9][0-9]*$'; then
      err "Days must be a positive integer."
      exit 2
    fi
    DAYS="${input}"
  fi
}

ask_days

# Derived units (computed once)
DAYS_MINUTES=$(( DAYS * 24 * 60 ))
DAYS_SECONDS=$(( DAYS * 86400 ))

# ---------------------------------------------------------------------------
# Per-manager setup functions
# ---------------------------------------------------------------------------

setup_npm() {
  local path
  path="$(npmrc_user_path | tail -1)"   # tail -1: take only the last echo
  title "npm"
  info "Config: ${path}"

  # save-exact=true is the only npm-native supply-chain setting.
  # min-release-age / minimum-release-age are Verdaccio-only — npm ignores them.
  maybe_run "write save-exact=true to ${path}" \
    python3 "${MERGE}" npmrc "${path}" "save-exact" "true"
  ok "save-exact=true → ${path}"
  info "Note: npm has no native publish-age gate. For release-age enforcement"
  info "      use socket.dev (npm install -g @socketsecurity/cli) or a Verdaccio"
  info "      proxy with verdaccio-package-age (and set min-release-age there)."
}

setup_pnpm() {
  if ! has_cmd pnpm; then skip "pnpm not found; skipping."; return 0; fi
  local path
  path="$(pnpm_global_config_path)"
  title "pnpm"
  info "Config: ${path}"
  info "minimumReleaseAge = ${DAYS_MINUTES} minutes (${DAYS} days)"

  # Try pnpm's own config set first; fall back to direct file write.
  if [[ "${DRY_RUN}" == "0" ]]; then
    if pnpm config set "minimumReleaseAge=${DAYS_MINUTES}" --global 2>/dev/null; then
      ok "pnpm config set minimumReleaseAge=${DAYS_MINUTES}"
      return 0
    fi
    warn "pnpm config set --global failed; writing ${path} directly."
  fi
  maybe_run "write minimumReleaseAge=${DAYS_MINUTES} to ${path}" \
    python3 "${MERGE}" flat_kv "${path}" "minimumReleaseAge" "${DAYS_MINUTES}"
  ok "minimumReleaseAge=${DAYS_MINUTES} → ${path}"
}

setup_yarn() {
  if ! has_cmd yarn; then skip "yarn not found; skipping."; return 0; fi
  local maj
  maj="$(yarn_major)"
  title "Yarn"

  if [[ "${maj}" == "1" ]]; then
    warn "Yarn Classic (v1) has no release-age setting."
    info "Upgrade to Yarn Berry (v2+): https://yarnpkg.com/getting-started/install"
    return 0
  fi

  local path gate
  path="$(yarnrc_user_path)"
  gate="${DAYS}d"
  info "Config: ${path}"
  info "npmMinimalAgeGate = \"${gate}\""

  maybe_run "write npmMinimalAgeGate to ${path}" \
    python3 "${MERGE}" yarnrc "${path}" "${gate}"
  ok "npmMinimalAgeGate=\"${gate}\" → ${path}"
}

setup_pip() {
  if ! has_cmd pip; then skip "pip not found; skipping."; return 0; fi
  local ver
  ver="$(pip_version)"
  title "pip"

  if ! version_ge "${ver:-0.0}" "26.0"; then
    warn "pip ${ver:-unknown} < 26 — uploaded-prior-to not supported."
    info "Upgrade: pip install --upgrade pip"
    info "Or use uv (setup_uv) which supports exclude-newer on any version."
    return 1
  fi

  local cutoff path
  cutoff="$(python3 "${MERGE}" utc_ago "${DAYS}")"
  path="$(pip_user_config_path)"
  info "Config: ${path}"
  info "install.uploaded-prior-to = ${cutoff} (≈${DAYS}-day cooldown as of now)"
  warn "This is an absolute timestamp. Re-run periodically to refresh the cutoff,"
  warn "or use uv's relative exclude-newer instead."

  maybe_run "write uploaded-prior-to to ${path}" \
    python3 "${MERGE}" ini "${path}" "install" "uploaded-prior-to" "${cutoff}"
  ok "uploaded-prior-to=${cutoff} → ${path}"
}

setup_uv() {
  if ! has_cmd uv; then skip "uv not found; skipping."; return 0; fi
  local path spec
  path="$(uv_user_config_path)"
  spec="${DAYS} days"    # uv 0.4+ accepts relative durations
  title "uv"
  info "Config: ${path}  (root-level key, not [tool.uv])"
  info "exclude-newer = \"${spec}\""

  maybe_run "write exclude-newer to ${path}" \
    python3 "${MERGE}" uv_toml "${path}" "${spec}"
  ok "exclude-newer=\"${spec}\" → ${path}"
}

setup_bun() {
  if ! has_cmd bun; then skip "bun not found; skipping."; return 0; fi
  local path
  path="$(bunfig_user_path)"
  title "Bun"
  info "Config: ${path}"
  info "[install] minimumReleaseAge = ${DAYS_SECONDS} seconds (${DAYS} days)"

  maybe_run "write minimumReleaseAge to ${path}" \
    python3 "${MERGE}" bunfig "${path}" "${DAYS_SECONDS}"
  ok "minimumReleaseAge=${DAYS_SECONDS} → ${path}"
}

setup_deno() {
  local path
  path="$(deno_user_config_path)"
  title "Deno"
  info "Config: ${path}"
  info "minimumDependencyAge = \"P${DAYS}D\" (ISO-8601 duration)"

  maybe_run "write minimumDependencyAge=P${DAYS}D to ${path}" \
    python3 "${MERGE}" deno "${path}" "${DAYS}" || {
    err "Could not update ${path}. Fix or delete the file and re-run."
    return 1
  }
  ok "minimumDependencyAge=\"P${DAYS}D\" → ${path}"
  warn "deno.json is active only when on the --config path or in a parent directory."
  warn "Copy the key into a project deno.json or pass: deno run --config ${path}"
}

setup_cargo() {
  title "Cargo (Rust)"
  if ! has_cmd cargo; then skip "cargo not found; skipping."; return 0; fi
  warn "Cargo has no crates.io publish-age setting (as of 2025)."
  info "Tracking: https://github.com/rust-lang/cargo/issues/15973"
  info "Practical mitigations: commit Cargo.lock; use cargo-vet or cargo-crev."
}

setup_go() {
  title "Go modules"
  if ! has_cmd go; then skip "go not found; skipping."; return 0; fi
  warn "Go modules have no publish-age env setting."
  info "GOPROXY: $(go env GOPROXY 2>/dev/null || echo '(unknown)')"
  info "Mitigations: pin versions/pseudo-versions; use a trusted GOPROXY."
}

setup_conda() {
  title "Conda / Mamba"
  if ! has_cmd conda && ! has_cmd mamba && ! has_cmd micromamba; then
    skip "conda/mamba/micromamba not found; skipping."
    return 0
  fi
  local path
  path="$(condarc_user_path)"
  warn "conda/mamba have no publish-age gate; writing informational comment."
  maybe_run "write policy comment to ${path}" \
    python3 "${MERGE}" condarc "${path}" "${DAYS}"
  ok "Policy note (${DAYS} days) → ${path}"
  info "Use conda-lock and trusted channels for real supply-chain hardening."
}

# ---------------------------------------------------------------------------
# Resolve manager list
# ---------------------------------------------------------------------------
ALL_MANAGERS="npm pnpm yarn pip uv bun deno cargo go conda"

resolve_managers() {
  local input="$1"
  if [[ "${input}" == "all" ]]; then
    echo "${ALL_MANAGERS}"
    return
  fi
  # Accept comma- or space-separated; normalise to space-separated
  echo "${input}" | tr ',' ' '
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  if [[ "${DRY_RUN}" == "1" ]]; then
    title "DRY RUN — no files will be written"
    say ""
  fi

  require_python3 || exit 1

  local managers failed=0
  managers="$(resolve_managers "${MANAGERS}")"

  for mgr in ${managers}; do
    case "${mgr}" in
      npm)   setup_npm   || failed=$(( failed + 1 )) ;;
      pnpm)  setup_pnpm  || failed=$(( failed + 1 )) ;;
      yarn)  setup_yarn  || failed=$(( failed + 1 )) ;;
      pip)   setup_pip   || failed=$(( failed + 1 )) ;;
      uv)    setup_uv    || failed=$(( failed + 1 )) ;;
      bun)   setup_bun   || failed=$(( failed + 1 )) ;;
      deno)  setup_deno  || failed=$(( failed + 1 )) ;;
      cargo) setup_cargo || failed=$(( failed + 1 )) ;;
      go)    setup_go    || failed=$(( failed + 1 )) ;;
      conda) setup_conda || failed=$(( failed + 1 )) ;;
      *)     err "Unknown manager: ${mgr}. Valid: all ${ALL_MANAGERS}"; exit 2 ;;
    esac
    say ""
  done

  if [[ "${failed}" -gt 0 ]]; then
    warn "${failed} manager(s) skipped or failed — see messages above."
    exit 1
  fi
}

main "$@"
