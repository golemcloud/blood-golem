# Finds the two WebAssembly tools that a build needs, for `build-component.sh`: $opt is
# wasm-opt, $merge is wasm-merge and $tools is wasm-tools. $WASM_OPT and $WASM_TOOLS name
# others, and wasm-merge is always next to wasm-opt. Without them the versions below are
# downloaded once, so every machine builds with the same ones.

binaryen=134.a
wasm_tools=1.248.0
cache=${XDG_CACHE_HOME:-$HOME/.cache}/golem-blood

# The names of this machine in the releases of both, and what `sha256sum` says about them.
case $(uname -s)-$(uname -m) in
  Linux-x86_64)
    binaryen_for=x86_64-linux binaryen_sum=1d36402f83ccef82f7d53ed5cc4a1f55b73b4e9e141e469397cdcdc33d46f6dd
    tools_for=x86_64-linux tools_sum=dcd7d587b0f4644aabc85cd4471cb795de84f36a68ee01201d5261f87c0d6349 ;;
  Linux-aarch64)
    binaryen_for=aarch64-linux binaryen_sum=9dee1c7735f4aaff2a18bd62b6087147f49dff66e709de436ffa7560a208c4df
    tools_for=aarch64-linux tools_sum=cb7a3ae7a79aeb3dbcdb1d06eedea7bb45e6d5c7a21e960e14e45d582b2b9f97 ;;
  Darwin-x86_64)
    binaryen_for=x86_64-macos binaryen_sum=d79456af91d338282f04bce729445c84da569442b91fb1f0eab2c94175ed99ac
    tools_for=x86_64-macos tools_sum=188568c2990bb4c09a0936d84bfb6255199f97e4844cd45f418b59c3d6238788 ;;
  Darwin-arm64)
    binaryen_for=arm64-macos binaryen_sum=59b85a599916ea2956cf2cd83d7daf26911b3aa695c2102bb1daf39b818d732c
    tools_for=aarch64-macos tools_sum=4e03e9e342176a9c52e0c25b9707c7f809daeb0f4986742258c69749681efe79 ;;
  *) binaryen_for='' tools_for='' ;;
esac

# Unpacks the release at URL into $cache/NAME, if it is the one with this checksum.
get() { # NAME URL SUM
  [ ! -d "$cache/$1" ] || return 0
  echo "golem-blood: downloading $1" >&2
  mkdir -p "$cache"
  new=$(mktemp -d "$cache/new.XXXXXX")
  curl -fsSL "$2" -o "$new/archive" || { rm -rf "$new"; echo "golem-blood: could not download $2" >&2; exit 1; }
  sum=$( (sha256sum "$new/archive" 2> /dev/null || shasum -a 256 "$new/archive") | cut -d' ' -f1)
  [ "$sum" = "$3" ] || { rm -rf "$new"; echo "golem-blood: $2 has the wrong checksum: $sum" >&2; exit 1; }
  mkdir "$new/out" && tar -xzf "$new/archive" -C "$new/out" --strip-components 1
  # Another build can have been faster. `mv` would then put this copy inside the other one.
  [ -d "$cache/$1" ] || mv "$new/out" "$cache/$1" 2> /dev/null || [ -d "$cache/$1" ]
  rm -rf "$new"
}

if [ -z "${WASM_OPT:-}" ]; then
  [ -n "$binaryen_for" ] || { echo "golem-blood: there is no Binaryen for this machine; set WASM_OPT" >&2; exit 1; }
  get "binaryen-$binaryen" "https://github.com/WebAssembly/binaryen/releases/download/version_$binaryen/binaryen-version_$binaryen-$binaryen_for.tar.gz" "$binaryen_sum"
fi
if [ -z "${WASM_TOOLS:-}" ]; then
  [ -n "$tools_for" ] || { echo "golem-blood: there is no wasm-tools for this machine; set WASM_TOOLS" >&2; exit 1; }
  get "wasm-tools-$wasm_tools" "https://github.com/bytecodealliance/wasm-tools/releases/download/v$wasm_tools/wasm-tools-$wasm_tools-$tools_for.tar.gz" "$tools_sum"
fi

# The program that $1 names, with an absolute path, since the build changes its folder.
absolute() { # VARIABLE VALUE
  found=$(command -v "$2") || { echo "golem-blood: $1=$2 is no program" >&2; exit 1; }
  case $found in /*) echo "$found" ;; *) echo "$PWD/$found" ;; esac
}
opt=$cache/binaryen-$binaryen/bin/wasm-opt
[ -z "${WASM_OPT:-}" ] || opt=$(absolute WASM_OPT "$WASM_OPT") || exit 1
merge=$(dirname "$opt")/wasm-merge
tools=$cache/wasm-tools-$wasm_tools/wasm-tools
[ -z "${WASM_TOOLS:-}" ] || tools=$(absolute WASM_TOOLS "$WASM_TOOLS") || exit 1
