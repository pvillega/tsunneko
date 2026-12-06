#!/bin/bash
# Same two tasks for Sol, Terra (Codex subscription) and Opus, Sonnet (Claude Code subscription).
# Run on the Mac where `codex login` and `claude` are already signed in:
#   ./run-cloud-models.sh tasks.json
set -euo pipefail
TASKS=${1:-tasks.json}
LIST=$(jq -r '.tasks[] | "\(.id): \(.title)"' "$TASKS")
PROMPT="For each task below: (1) estimate minutes as min, likely, max for one person; (2) list groups of ids that are duplicates of the same real-world action (different people, clients or documents are NOT duplicates). Reply with JSON only: {\"estimates\":[{\"id\":\"t01\",\"min\":0,\"likely\":0,\"max\":0}],\"duplicate_groups\":[[\"t01\",\"t13\"]]}

$LIST"
mkdir -p out
for m in gpt-6.2-sol gpt-6.1-terra; do
  for effort in low medium; do
    start=$(date +%s)
    codex exec --skip-git-repo-check --ephemeral -m "$m" -c model_reasoning_effort="$effort" \
      -o "out/$m-$effort.json" "$PROMPT" >/dev/null
    echo "$m $effort: $(( $(date +%s) - start ))s"
  done
done
for m in claude-opus-5-5 claude-sonnet-5-5; do
  start=$(date +%s)
  claude -p --model "$m" "$PROMPT" > "out/$m.json"
  echo "$m: $(( $(date +%s) - start ))s"
done
