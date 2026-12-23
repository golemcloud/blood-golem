# Shadow-stack frames of a wasm module with names: frames.py CORE.wasm REGEX
import re, subprocess, sys
text = subprocess.run(["wasm-tools", "print", sys.argv[1]], capture_output=True, text=True).stdout
want = re.compile(sys.argv[2]); out = []
for part in re.split(r"\n  \(func ", text)[1:]:
    name = part.split(" ", 1)[0].split("\n")[0]
    if not want.search(name): continue
    m = re.search(r"global\.get \$?\S+\s+(?:local\.set \S+\s+)?i32\.const (\d+)\s+i32\.sub", part[:4000])
    out.append((int(m.group(1)) if m else 0, name))
for size, name in sorted(out, reverse=True)[:45]: print(size, name[:170])
