#!/bin/sh
# Look in this checkout, then the main checkout (worktrees on the Extreme drive have no .env.local).
top=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
main=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || echo "$top/.git")")
for d in "$top" "$main"; do
  for f in "$d/.env.local" "$d/.env"; do
    [ -f "$f" ] || continue
    key=$(grep -E '^(export )?LINEAR_API_KEY=' "$f" | tail -1 | cut -d= -f2- | tr -d "\"' \r")
    [ -n "$key" ] && break 2
  done
done
[ -z "$key" ] && { echo "LINEAR_API_KEY not found in .env.local/.env" >&2; exit 1; }
printf '{"Authorization":"Bearer %s"}\n' "$key"
