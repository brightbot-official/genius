#!/usr/bin/env bash
# eval/validate.sh — prove the genius plugin exposes /genius:reasoning and
# /genius:preflight in a Claude Code session, and that its SessionStart hook
# points at a file that actually exists.
#
# Why this eval exists: the macros are namespaced (genius:<skill>) only because
# this ships as a *plugin* named "genius" with skills named reasoning/preflight.
# Rename the plugin or the skills and the macros silently change. And the
# SessionStart hook regressed once (commit #58) to cat ~/.genius/identity.md —
# a path nothing creates — which made the documented auto-injection a no-op.
# This guards both.
#
# Two tiers:
#   • static — structural assertions, no external services. Always runs; CI-safe
#              (only needs bash + jq).
#   • live   — installs from the marketplace and introspects via the `claude`
#              CLI. Runs only when `claude` is on PATH (e.g. a devbox session).
#
# Exits non-zero on the first failed assertion.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_DIR="$ROOT/plugin"

fail() { printf '✗ %s\n' "$*" >&2; exit 1; }
ok()   { printf '✓ %s\n' "$*"; }

echo "── static checks ───────────────────────────────────────────"

PLUGIN_JSON="$PLUGIN_DIR/.claude-plugin/plugin.json"
[ -f "$PLUGIN_JSON" ] || fail "missing $PLUGIN_JSON"
name="$(jq -r '.name' "$PLUGIN_JSON")"
[ "$name" = "genius" ] || fail "plugin name is '$name', expected 'genius' — the namespace that makes the macro /genius:<skill>"
ok "plugin name = genius  → macros are /genius:<skill>"

for skill in reasoning preflight; do
  [ -f "$PLUGIN_DIR/skills/$skill/SKILL.md" ] || fail "missing skill: plugin/skills/$skill/SKILL.md → /genius:$skill would be unavailable"
  ok "skill present: /genius:$skill"
done

HOOK="$PLUGIN_DIR/hooks/hooks.json"
[ -f "$HOOK" ] || fail "missing $HOOK"
cmd="$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$HOOK")"
case "$cmd" in
  *'${CLAUDE_PLUGIN_ROOT}/docs/identity.md'*)
    ok 'SessionStart hook reads "${CLAUDE_PLUGIN_ROOT}/docs/identity.md"' ;;
  *)
    fail "SessionStart hook must read \${CLAUDE_PLUGIN_ROOT}/docs/identity.md (the bundled, always-present copy), got: $cmd" ;;
esac
[ -f "$PLUGIN_DIR/docs/identity.md" ] || fail "hook target plugin/docs/identity.md does not exist in the plugin — auto-injection would be a no-op"
ok "hook target exists: plugin/docs/identity.md"

if ! command -v claude >/dev/null 2>&1; then
  echo "── live checks skipped (no \`claude\` CLI on PATH) ──"
  echo "PASS (static)"
  exit 0
fi

echo "── live checks (claude CLI present) ────────────────────────"
MARKETPLACE="${GENIUS_MARKETPLACE:-shaquan1228/genius}"
claude plugin marketplace add "$MARKETPLACE" >/dev/null 2>&1 || true
claude plugin install genius@genius   >/dev/null 2>&1 || true

details="$(claude plugin details genius@genius 2>&1)" || { printf '%s\n' "$details" >&2; fail "genius@genius is not installed / known to the claude CLI"; }

assert_grep() { grep -qE "$1" <<<"$details" || { printf '%s\n' "$details" >&2; fail "$2"; }; }
assert_grep 'Skills \(2\)'   "expected 2 skills in 'claude plugin details genius@genius'"
assert_grep '\breasoning\b'  "reasoning skill not registered → /genius:reasoning unavailable"
assert_grep '\bpreflight\b'  "preflight skill not registered → /genius:preflight unavailable"
assert_grep 'Hooks \(1\)'    "expected exactly 1 SessionStart hook"
ok "claude reports genius@genius → Skills (2) reasoning, preflight; Hooks (1)"
ok "/genius:reasoning and /genius:preflight are callable in this session"
echo "PASS (static + live)"
