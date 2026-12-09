#!/usr/bin/env bash
# Claude Code PreToolUse hook (registered in .claude/settings.json, see ADR-0007).
#
# Scans the text Claude is about to write (Write/Edit) with gitleaks and blocks
# the edit if it looks like a secret. The git pre-commit hook only catches a
# secret at commit time; this one stops it from reaching the disk at all.
#
# Exit codes Claude Code understands:
#   0 = allow the edit
#   2 = block the edit; stderr is shown to Claude so it can fix the content
#   1 = non-blocking warning (used when gitleaks is missing)
set -euo pipefail

input=$(cat)

if ! command -v jq >/dev/null 2>&1; then
  echo "scan-secrets: jq is not installed, so this edit was NOT scanned for secrets. See docs/runbooks/00-workstation-setup.md." >&2
  exit 1
fi

# Write sends .content, Edit sends .new_string, multi-edits send .edits[].new_string.
content=$(jq -r '
  .tool_input
  | [.content?, .new_string?, (.edits[]?.new_string?)]
  | map(select(type == "string"))
  | join("\n")
' <<<"$input")

[ -z "$content" ] && exit 0

if ! command -v gitleaks >/dev/null 2>&1; then
  echo "scan-secrets: gitleaks is not installed, so this edit was NOT scanned for secrets. See docs/runbooks/00-workstation-setup.md." >&2
  exit 1
fi

config="${CLAUDE_PROJECT_DIR:-.}/.gitleaks.toml"
leak_exit=3   # a distinct exit code, so "found a leak" isn't confused with "gitleaks crashed"

set +e
report=$(printf '%s' "$content" | gitleaks stdin --config "$config" --no-banner --no-color --verbose --log-level warn --redact --exit-code "$leak_exit" 2>&1)
rc=$?
set -e

case "$rc" in
  0)
    exit 0
    ;;
  "$leak_exit")
    {
      echo "Blocked by scan-secrets: gitleaks found what looks like a secret in this edit."
      echo "Secrets never go in this repo (CLAUDE.md rule 1). Use a placeholder or a file path instead."
      echo "$report"
    } >&2
    exit 2
    ;;
  *)
    echo "scan-secrets: gitleaks failed (exit $rc), edit was NOT scanned: $report" >&2
    exit 1
    ;;
esac
