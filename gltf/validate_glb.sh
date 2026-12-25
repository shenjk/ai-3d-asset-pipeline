#!/usr/bin/env bash
set -euo pipefail

# Validate and inspect an existing GLB.
#   1. Structured inspection with inspect_glb.py (pure Python stdlib, no Blender)
#   2. glTF 2.0 spec validation with `gltf-transform validate` (bundles the
#      Khronos glTF Validator) or a standalone `gltf_validator` binary.
#
# Usage:
#   ./validate_glb.sh <input.glb> [--report <inspect_report.json>]

usage() {
  cat <<'EOF'
Usage: ./validate_glb.sh <input.glb> [--report <inspect_report.json>]

  --report <file>   Write the JSON inspection report (inspect_glb.py) to this path
  -h, --help        Show this help

Exit code: 0 = validation ok (or only inspection available), non-zero = spec validation errors.
EOF
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi
IN=""
REPORT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --report) REPORT="${2:?--report requires a value}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "ERROR: unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) IN="$1"; shift ;;
  esac
done

[[ -f "$IN" ]] || { echo "ERROR: input not found: $IN" >&2; exit 1; }
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

echo "== inspect (inspect_glb.py) =="
INSPECT_ARGS=("$IN")
if [[ -n "$REPORT" ]]; then
  INSPECT_ARGS+=(--output "$REPORT")
fi
INSPECT_RC=0
"$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "${INSPECT_ARGS[@]}" || INSPECT_RC=$?
if [[ $INSPECT_RC -ne 0 ]]; then
  echo "ERROR: could not parse GLB; spec validation skipped." >&2
  exit 2
fi

echo
echo "== glTF spec validation =="
if command -v gltf-transform >/dev/null 2>&1; then
  set +e
  gltf-transform validate "$IN"
  VAL_RC=$?
  set -e
elif command -v gltf_validator >/dev/null 2>&1; then
  set +e
  gltf_validator "$IN"
  VAL_RC=$?
  set -e
else
  echo "WARN: no glTF spec validator found (install @gltf-transform/cli or Khronos gltf_validator)."
  echo "      Structural inspection completed only; spec compliance was not verified."
  exit 0
fi

if [[ $VAL_RC -eq 0 ]]; then
  echo "RESULT: glTF spec validation passed."
else
  echo "RESULT: glTF spec validation reported errors (exit $VAL_RC)." >&2
fi
exit "$VAL_RC"
