#!/bin/sh
# Optional Kiro Meter hook. Kiro pipes the hook payload (JSON) to stdin.
# We store it as-is; the Kiro Meter extension looks for its own session id in it.
# Only a local file is written. No network.
dir="$HOME/Library/Application Support/me.kairyu.kiro-meter/hook-events"
mkdir -p "$dir" 2>/dev/null || exit 0
f="$dir/$(date +%s)-$$.json"
cat > "$f.tmp" 2>/dev/null && mv "$f.tmp" "$f"
exit 0
