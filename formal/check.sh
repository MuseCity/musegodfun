#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${TLC_JAR:?Set TLC_JAR to the absolute path of tla2tools.jar}"
[[ "$TLC_JAR" = /* && -f "$TLC_JAR" ]] || { echo "Invalid TLC_JAR" >&2; exit 2; }
[[ $# -eq 0 ]] || { echo "Usage: $0" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/musegod-tlc.XXXXXX")
trap 'rm -rf "$work"' EXIT
for file in */*.tla; do
  [[ -f "${file%.tla}.cfg" ]] || { echo "Missing configuration for $file" >&2; exit 1; }
done
passed=0
for cfg in */*.cfg; do
  name=${cfg##*/}
  module=${name%.cfg}
  [[ -f "${cfg%.cfg}.tla" ]] || { echo "Missing specification for $cfg" >&2; exit 1; }
  path="$work/${cfg%.cfg}"
  mkdir -p "$path"
  cp "${cfg%/*}/"*.tla "$cfg" "$path/"
  code=0
  (cd "$path" && "${TLC_JAVA_BIN:-java}" -Xmx512m -XX:+UseParallelGC -cp "$TLC_JAR" tlc2.TLC \
    -workers 1 -config "$name" "$module.tla") > "$path/log" 2>&1 || code=$?
  if [[ "$code" -ne 0 ]] || ! grep -Fq 'Model checking completed. No error has been found.' "$path/log"; then
    cat "$path/log" >&2
    echo "TLC failed for $cfg (exit $code)" >&2
    exit 1
  fi
  printf '[PASS] %-48s ' "$cfg"
  grep -E '^[0-9,]+ states generated, [0-9,]+ distinct states found, 0 states left on queue\.' "$path/log"
  passed=$((passed + 1))
done
printf '\n%d completed searches\n' "$passed"
