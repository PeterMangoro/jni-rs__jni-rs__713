#!/usr/bin/env bash
# Helix eval runner for jni-rs — scoped cargo test (signal.json subset).
set -euo pipefail

if [[ -f /app/signal.json ]]; then
  ROOT=/app
elif [[ -f ./signal.json ]]; then
  ROOT="$(pwd)"
else
  ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fi
cd "$ROOT"

die() { echo "Error: $*" >&2; exit 1; }

read_signal_paths() {
  [[ -f signal.json ]] || return 1
  grep -E '^\s+"[^"]+\.rs"' signal.json | sed -E 's/^[[:space:]]+"([^"]+)".*/\1/'
}

extra_cargo_args_for_pkg() {
  local pkg="$1"
  case "$pkg" in
    jni|jni-macros) echo "--features invocation" ;;
    *) echo "" ;;
  esac
}

# Resolve a Rust test source path to a dedupe key and cargo test invocation.
cargo_cmd_for_file() {
  local f="$1"
  [[ -f "$f" ]] || die "Test file not found: $f"

  local pkg="" pkg_dir="" d
  d="$(dirname "$f")"
  while true; do
    if [[ -f "$d/Cargo.toml" ]] && grep -q '^\[package\]' "$d/Cargo.toml" 2>/dev/null; then
      pkg=$(sed -n '/^\[package\]/,/^\[/{s/^name[[:space:]]*=[[:space:]]*"\([^"]*\)"/\1/p;}' "$d/Cargo.toml" 2>/dev/null | head -1)
      pkg_dir="$d"
      break
    fi
    [[ "$d" == "." ]] && break
    d="$(dirname "$d")"
  done
  [[ -n "$pkg" ]] || die "Could not find Cargo package for: $f"

  local rel="$f"
  [[ -n "$pkg_dir" ]] && rel="${f#$pkg_dir/}"
  local flag="" filter=""
  if [[ "$rel" =~ ^tests/([^/]+)/main\.rs$ ]]; then
    flag="--test ${BASH_REMATCH[1]}"
  elif [[ "$rel" =~ ^tests/([^/]+)/([^/]+)\.rs$ ]]; then
    local subdir="${BASH_REMATCH[1]}" modfile="${BASH_REMATCH[2]}"
    local itest=""
    for tfile in "${pkg_dir}"/tests/*.rs; do
      [[ -f "$tfile" ]] || continue
      if grep -q "mod ${subdir}" "$tfile" 2>/dev/null; then
        itest="$(basename "$tfile" .rs)"
        break
      fi
    done
    if [[ -n "$itest" ]]; then
      flag="--test ${itest}"
      filter="-- ${subdir}::${modfile}::"
    else
      flag="--test ${modfile}"
    fi
  elif [[ "$rel" == tests/* ]]; then
    flag="--test $(basename "$f" .rs)"
  else
    flag="--lib"
  fi

  local extras
  extras="$(extra_cargo_args_for_pkg "$pkg")"
  echo "${pkg}::${flag}::${filter}"
  echo "cargo test -p ${pkg} ${extras} ${flag} ${filter}"
}

run_paths() {
  local -a paths=("$@")
  declare -A seen=()
  local key cmd
  for f in "${paths[@]}"; do
    local lines=()
    mapfile -t lines < <(cargo_cmd_for_file "$f")
    key="${lines[0]}"
    cmd="${lines[1]}"
    [[ -n "$key" && -n "$cmd" ]] || die "Failed to resolve cargo command for: $f"
    if [[ -z "${seen[$key]:-}" ]]; then
      seen["$key"]=1
      echo ">> ${cmd}" >&2
      eval "${cmd}"
    fi
  done
}

split_comma_paths() {
  local input="$1" part
  IFS=',' read -ra parts <<< "$input"
  for part in "${parts[@]}"; do
    part="$(echo "$part" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [[ -n "$part" ]] && echo "$part"
  done
}

if [[ $# -eq 0 ]]; then
  mapfile -t paths < <(read_signal_paths)
  if [[ "${#paths[@]}" -eq 0 ]]; then
    die "signal.json has no validation_test_files"
  fi
  run_paths "${paths[@]}"
  exit 0
fi

if [[ $# -ne 1 ]]; then
  die "Usage: $0 [comma-separated-test-paths]"
fi

mapfile -t paths < <(split_comma_paths "$1")
if [[ "${#paths[@]}" -eq 0 ]]; then
  die "No test paths provided"
fi

run_paths "${paths[@]}"
