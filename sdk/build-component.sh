#!/bin/sh
# Builds a Blood package into a Golem component:
#
#   build-component.sh PACKAGE_DIR OUT.wasm                 actors, functions and middleware
#   build-component.sh PACKAGE_DIR OUT.wasm log-processor   a `golem.LogProcessor`
#
# Needs blood, clang and wasm-ld. `tools.sh` gets the other tools.
set -e
sdk=$(cd "$(dirname "$0")" && pwd)
package=$(cd "$1" && pwd)
mkdir -p "$(dirname "$2")"
out=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
. "$sdk/tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Without this dash leaves on Ctrl-C without running the trap for EXIT.
trap 'exit 1' HUP INT TERM

# Every package links the code for both kinds of components. A component may only
# import what belongs to its own kind, so `without` stands in for the rest.
agent_guest='[export]golem:agent/guest@2.0.0'
middleware_guest='[export]golem:tool/tool-middleware-guest@0.1.0'
log_guest='[export]golem:api/oplog-processor@1.5.0'
kind=${3:-actors}
case $kind in
  actors)
    world=agent-guest
    set -- "$sdk/without/log-processor.wat" "$log_guest" ;;
  log-processor)
    world=log-processor
    set -- "$sdk/without/agents.wat" "$agent_guest" "$sdk/without/middleware.wat" "$middleware_guest" ;;
  *) echo "$0: there is no kind of component called $kind" >&2; exit 1 ;;
esac

features="--enable-simd --enable-bulk-memory --enable-bulk-memory-opt --enable-sign-ext
  --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types"

cd "$package"
# The `name:` of `Package { .. }` itself, at depth 1, and not the one of a dependency.
name=$(awk '
  { text = text $0 "\n" }
  END {
    for (i = 1; i <= length(text); i++) {
      c = substr(text, i, 1)
      if (c == "/" && substr(text, i + 1, 1) == "/") i += index(substr(text, i), "\n") - 1
      else if (c == "\"") i += index(substr(text, i + 1), "\"")
      else if (c == "{" || c == "[" || c == "(") depth++
      else if (c == "}" || c == "]" || c == ")") depth--
      else if (depth == 1 && substr(text, i, 5) == "name:" && substr(text, i - 1, 1) !~ /[A-Za-z0-9_]/) {
        if (match(substr(text, i + 5), /^[ \t\n]*"[^"]*"/)) {
          found = substr(text, i + 5 + RSTART - 1, RLENGTH)
          sub(/^[ \t\n]*"/, "", found)
          print substr(found, 1, length(found) - 1)
        }
        exit
      }
    }
  }' package.blood)
[ -n "$name" ] || { echo "$0: package.blood in $package has no name" >&2; exit 1; }
# BLOOD_FLAGS=--symbols keeps function names for backtraces.
blood build "$name" --target wasm32-unknown-unknown --emit cdylib ${BLOOD_FLAGS:-} -o "$work/core.wasm"

# Golem would take a component of the wrong kind, and its logs would go nowhere. The words
# are a message of `sdk/src/log_processor.blood`, which only a processor links.
found=actors
if grep -q 'a component can only have one golem.LogProcessor' "$work/core.wasm"; then found=log-processor; fi
if [ "$found" != "${kind}" ]; then
  echo "$0: this package has $([ $found = actors ] && echo no || echo a) golem.LogProcessor, but it is built as '$kind'" >&2
  exit 1
fi

"$merge" $features ${BLOOD_FLAGS:+-g} "$work/core.wasm" core "$@" --rename-export-conflicts -o "$work/merged.wasm"
# Asyncify lets a waiting invocation step aside for others.
"$opt" $features "$work/merged.wasm" --asyncify --pass-arg=asyncify-imports@none.none "--no-inline=blood_*" \
  -O2 ${BLOOD_FLAGS:+-g} -o "$work/async.wasm"
"$tools" component embed "$sdk/wit" -w "$world" "$work/async.wasm" -o "$work/embedded.wasm"
"$tools" component new "$work/embedded.wasm" -o "$out"
