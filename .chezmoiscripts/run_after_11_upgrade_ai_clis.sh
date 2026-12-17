#!/bin/sh
set -eu

# `latest` in the mise config is resolved only at the first install, so follow
# new releases on every apply. A background timer was not used: updates should
# happen only when the machine is being set up on purpose.
mise_path="$HOME/.local/bin/mise"
if [ ! -x "$mise_path" ]; then
	echo "AI CLI upgrade skipped: mise is not installed." >&2
	exit 0
fi

"$mise_path" upgrade --yes npm:@opencode/cli npm:@anthropic-ai/claude-code
