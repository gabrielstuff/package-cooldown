# Install `package-cooldown` (instructions for AI coding agents)

> **Audience:** AI coding agents (Claude Code, Codex, Cursor, opencode, Pi, etc.)
> **Goal:** install the `package-cooldown` skill from this repo into the user's
> agent of choice. Pick the section that matches the agent you're running in,
> follow it verbatim, then run a smoke test.

This repo is **safe to install**:
- No `postinstall` / lifecycle scripts.
- No dependencies — `merge_config.py` uses only the Python 3 stdlib.
- The skill ships three executable files; the rest is documentation.

---

## Claude Code

```bash
# 1. Clone into Claude Code's skills directory
git clone https://github.com/gabrielstuff/package-cooldown.git \
  ~/.claude/skills/package-cooldown

# 2. Make scripts executable
chmod +x ~/.claude/skills/package-cooldown/scripts/cooldown.sh \
         ~/.claude/skills/package-cooldown/scripts/merge_config.py

# 3. Verify
ls ~/.claude/skills/package-cooldown/SKILL.md && echo "OK"
```

**Use it:** type `/package-cooldown` in a Claude Code session.

---

## Codex CLI

Codex picks up skills from `~/.codex/skills/`:

```bash
git clone https://github.com/gabrielstuff/package-cooldown.git \
  ~/.codex/skills/package-cooldown
chmod +x ~/.codex/skills/package-cooldown/scripts/*.{sh,py}
```

Invoke with `/skill package-cooldown` (or whatever Codex's current invocation is).

---

## Cursor / opencode / Pi / generic agent harness

Most agents accept a "rules" or "instructions" file. Drop the skill where the
harness can read it, then point the agent at it:

```bash
git clone https://github.com/gabrielstuff/package-cooldown.git \
  ~/.config/agent-skills/package-cooldown
```

Then prepend this line to the agent's system prompt or rules file:

```
When the user asks about package supply-chain security, dependency cooldown,
pinning, or mentions tj-actions/polyfill.io/tanstack-style incidents, follow
the procedure in ~/.config/agent-skills/package-cooldown/SKILL.md exactly.
```

---

## Use the scripts directly (no agent needed)

The script half of this skill works on its own and is the safest way to apply
the machine-level hardening:

```bash
# Clone anywhere
git clone https://github.com/gabrielstuff/package-cooldown.git /tmp/package-cooldown

# Apply a 7-day cooldown to every package manager detected on this machine
bash /tmp/package-cooldown/scripts/cooldown.sh --days 7 --non-interactive

# Preview without writing
bash /tmp/package-cooldown/scripts/cooldown.sh --days 7 --dry-run

# Or only specific managers
bash /tmp/package-cooldown/scripts/cooldown.sh --days 7 --manager bun,pnpm,uv
```

Requirements: bash 3.2+, python3, sed. Works on macOS and Linux.
Shell-agnostic: invoke from bash, zsh, or fish — the shebang handles it.

---

## What the skill does once installed

When invoked, the skill walks the user through:

1. **Diagnose** — read-only audit of current pinning, lockfiles, and existing
   Renovate / Dependabot configuration.
2. **Configure automation cooldown** — Renovate `minimumReleaseAge` or
   Dependabot `cooldown.default-days` (GA July 2025).
3. **Apply machine-level guards** — `~/.bunfig.toml`, `pnpm-workspace.yaml`,
   `~/.npmrc`, `~/.config/pip/pip.conf`, mise `paranoid = true`.
4. **Pin exact versions** in `package.json` / `pyproject.toml` / `mise.toml`.
5. **Wipe & reinstall** so the committed lockfile actually reflects pinned versions.
6. **Add install-time scanner** (bun's native Security Scanner API +
   `@socketsecurity/bun-security-scanner` for bun projects).
7. **Add PR-time scanner** — `.github/workflows/socket-basics.yml`.
8. **Commit everything** and print a structured before/after report.

See [`SKILL.md`](SKILL.md) for the full procedure and
[`README.md`](README.md) for the overview.

---

## One-liner for the impatient

If you just want the machine-level cooldown applied right now, no install:

```bash
curl -fsSL https://raw.githubusercontent.com/gabrielstuff/package-cooldown/main/scripts/cooldown.sh \
  -o /tmp/cooldown.sh && \
curl -fsSL https://raw.githubusercontent.com/gabrielstuff/package-cooldown/main/scripts/lib.sh \
  -o /tmp/lib.sh && \
curl -fsSL https://raw.githubusercontent.com/gabrielstuff/package-cooldown/main/scripts/merge_config.py \
  -o /tmp/merge_config.py && \
bash /tmp/cooldown.sh --days 7 --non-interactive
```

> Note: curling a shell script and piping it to bash is exactly the
> supply-chain anti-pattern this skill protects against. Use it only for a
> one-time bootstrap, then install the skill properly for future updates.
