#!/bin/sh
set -eu

# OpenCode starts Claude Code without loading ~/.claude/settings.json, so its
# privacy opt-outs must come from the service environment. service.json also
# holds the service password, so the variables are set here instead of managing
# that file.
opencode_path="$("$HOME/.local/bin/mise" which opencode 2>/dev/null || true)"
if [ -z "$opencode_path" ]; then
	echo "OpenCode service env skipped: install OpenCode, then re-run this script."
	exit 0
fi

for name in DO_NOT_TRACK DISABLE_TELEMETRY DISABLE_ERROR_REPORTING DISABLE_FEEDBACK_COMMAND; do
	"$opencode_path" service set env "$name" 1
done
