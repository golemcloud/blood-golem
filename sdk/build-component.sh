#!/bin/sh
# Builds a Blood package into a Golem component:
#
#   build-component.sh PACKAGE_DIR OUT.wasm                 agents, tools and middleware
#   build-component.sh PACKAGE_DIR OUT.wasm log-processor   a `golem.LogProcessor`
#
# Needs blood, wasm-tools, and Binaryen's wasm-opt and wasm-merge. $WASM_OPT can hold
# the path of wasm-opt; wasm-merge is then next to it.
set -e
sdk=$(cd "$(dirname "$0")" && pwd)
package=$(cd "$1" && pwd)
mkdir -p "$(dirname "$2")"
out=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
opt=${WASM_OPT:-$(command -v wasm-opt || true)}
[ -x "$opt" ] || { echo "$0: wasm-opt is missing; install Binaryen or set WASM_OPT" >&2; exit 1; }
merge=$(dirname "$opt")/wasm-merge
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Every package links the code for both kinds of components. A component may only
# import what belongs to its own kind, so `without` stands in for the rest.
agent_guest='[export]golem:agent/guest@2.0.0'
middleware_guest='[export]golem:tool/tool-middleware-guest@0.1.0'
log_guest='[export]golem:api/oplog-processor@1.5.0'
kind=${3:-agents}
case $kind in
  agents)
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
name=$(sed -n 's/^ *name: *"\(.*\)".*/\1/p' package.blood | head -1)
# BLOOD_FLAGS=--symbols keeps function names for backtraces.
blood build "$name" --target wasm32-unknown-unknown --emit cdylib ${BLOOD_FLAGS:-} -o "$work/core.wasm"

# Golem would take a component of the wrong kind, and its logs would go nowhere. The words
# are a message of `sdk/src/log_processor.blood`, which only a processor links.
found=agents
if grep -q 'a component can only have one golem.LogProcessor' "$work/core.wasm"; then found=log-processor; fi
if [ "$found" != "${kind}" ]; then
  echo "$0: this package has $([ $found = agents ] && echo no || echo a) golem.LogProcessor, but it is built as '$kind'" >&2
  exit 1
fi

"$merge" $features ${BLOOD_FLAGS:+-g} "$work/core.wasm" core "$@" --rename-export-conflicts -o "$work/merged.wasm"
# Asyncify lets a waiting invocation step aside for others.
"$opt" $features "$work/merged.wasm" --asyncify --pass-arg=asyncify-imports@none.none "--no-inline=blood_*" \
  -O2 ${BLOOD_FLAGS:+-g} -o "$work/async.wasm"
wasm-tools component embed "$sdk/wit" -w "$world" "$work/async.wasm" -o "$work/embedded.wasm"
wasm-tools component new "$work/embedded.wasm" -o "$out"
