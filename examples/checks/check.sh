#!/bin/sh
# Compares random operations on Golem with the same ones on a model:
# check.sh [ROUNDS] [STEPS], after `golem deploy`. Set GOLEM to change the CLI.
set -e
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work" /tmp/checks' EXIT
blood build checks.model.main -o "$work/model" > /dev/null

run=$(date +%s)  # New agents each time: old ones keep the code they started with.
for seed in $(seq "${1:-20}"); do
  ${GOLEM:-golem} --format json -Y agent invoke --no-stream "Checks(\"$run-$seed\")" files "$seed" "${2:-200}" > "$work/real"
  "$work/model" files "$seed" "${2:-200}" > "$work/expected"
  python3 - "$work/real" "$work/expected" "$seed" <<'PY'
import json, sys

real, expected = (open(p).read() for p in sys.argv[1:3])
# The CLI writes the answer as a text, which is itself a JSON list here.
real = json.loads(json.loads(real[real.index("{"):])["result"])
expected = json.loads(expected)
wrong = [(a, b) for a, b in zip(real, expected) if a != b]
if wrong or len(real) != len(expected):
    print(f"seed {sys.argv[3]}: {len(wrong)} of {len(expected)} differ, {len(real)} answers")
    for a, b in wrong[:8]: print("  golem:", a, "\n  model:", b)
    sys.exit()
print(f"seed {sys.argv[3]}: {len(real)} operations agree")
PY
done
