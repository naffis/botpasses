#!/bin/sh
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
for f in .env.local .env; do
  [ -f "$f" ] || continue
  key=$(grep -E '^(export )?LINEAR_API_KEY=' "$f" | tail -1 | cut -d= -f2- | tr -d "\"' \r")
  [ -n "$key" ] && break
done
[ -z "$key" ] && { echo "LINEAR_API_KEY not found in .env.local/.env" >&2; exit 1; }
printf '{"Authorization":"Bearer %s"}\n' "$key"
