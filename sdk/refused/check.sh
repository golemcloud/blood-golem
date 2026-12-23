#!/bin/sh
# Checks that the compiler refuses each case of `cases.txt` with its message.
cd "$(dirname "$0")/.." || exit 1
blood check . || exit 1  # Otherwise every case fails for the wrong reason.
exec python3 - <<'P'
import os, re, subprocess, sys

PROBE = "src/tests/refused_probe_tests.blood"
text = open("refused/cases.txt").read()
cases = re.findall(r"^== (.*)\n((?:(?!== ).*\n?)*)", text, re.M)
bad = 0
try:
    for message, code in cases:
        with open(PROBE, "w") as f:
            f.write("namespace golem.refused;\n\n" + code)
        run = subprocess.run(["blood", "--all-errors", "check", "."], capture_output=True, text=True)
        out = run.stdout + run.stderr
        if run.returncode == 0 or message not in out:
            bad += 1
            print(f"NOT REFUSED AS EXPECTED: {message}\n{out[:400]}")
finally:
    if os.path.exists(PROBE):
        os.remove(PROBE)
print(f"{len(cases) - bad} of {len(cases)} refused")
sys.exit(bad > 0)
P
