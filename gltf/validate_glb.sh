#!/usr/bin/env bash
set -euo pipefail

# Validate and inspect an existing GLB.
#   1. Structured inspection with inspect_glb.py (pure Python stdlib, no Blender)
#      + optional runtime compatibility profile
#   2. glTF 2.0 spec validation with `gltf-transform validate` (bundles the
#      Khronos glTF Validator) or a standalone `gltf_validator` binary.
#
# Profiles:
#   cocos-3.8.8 (default)  extensionsRequired empty, extensionsUsed within the
#                          Cocos Creator 3.8.8 importer whitelist, all images
#                          PNG/JPEG (see gltf/GLB_OPTIMIZATION.md section 2.5)
#   none                   structural inspection + spec validation only
#
# Usage:
#   ./validate_glb.sh <input.glb> [--profile cocos-3.8.8|none] [--report <inspect_report.json>]

usage() {
  cat <<'EOF'
Usage: ./validate_glb.sh <input.glb> [options]

  --profile <name>  compatibility profile: cocos-3.8.8 (default) | none
                    cocos-3.8.8: extensionsRequired empty, extensionsUsed
                    whitelist-only, images PNG/JPEG
  --report <file>   Write the JSON inspection report (inspect_glb.py) to this path
  -h, --help        Show this help

Exit code: 0 = validation + profile checks passed, non-zero otherwise
(2 = unreadable GLB / bad arguments, 1 = spec or profile failure).
EOF
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi
IN=""
REPORT=""
PROFILE="cocos-3.8.8"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --report) REPORT="${2:?--report requires a value}"; shift 2 ;;
    --profile) PROFILE="${2:?--profile requires a value}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "ERROR: unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) IN="$1"; shift ;;
  esac
done

case "$PROFILE" in cocos-3.8.8|none) ;; *)
  echo "ERROR: --profile must be cocos-3.8.8 or none" >&2; exit 2 ;; esac

[[ -f "$IN" ]] || { echo "ERROR: input not found: $IN" >&2; exit 1; }
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

PROFILE_RC=0
echo "== inspect (inspect_glb.py, profile: $PROFILE) =="
INSPECT_ARGS=("$IN")
if [[ "$PROFILE" != "none" ]]; then
  INSPECT_ARGS+=(--profile "$PROFILE")
fi
if [[ -n "$REPORT" ]]; then
  INSPECT_ARGS+=(--output "$REPORT")
fi
INSPECT_RC=0
set +e
"$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "${INSPECT_ARGS[@]}"
INSPECT_RC=$?
set -e
if [[ $INSPECT_RC -ne 0 ]]; then
  echo "ERROR: could not parse GLB (inspect exit $INSPECT_RC); spec validation skipped." >&2
  exit 2
fi

echo
echo "== profile check ($PROFILE) =="
if [[ "$PROFILE" == "none" ]]; then
  echo "SKIPPED: profile none."
else
  # Re-run only the machine-readable verdict without duplicating the summary.
  set +e
  VERDICT="$("$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$IN" --profile "$PROFILE" --strict-profile --json 2>/dev/null | "$PYTHON_BIN" -c 'import json,sys; r=json.load(sys.stdin); c=r["compatibility"]; print("OK" if c["ok"] else "FAILED"); [print("  - "+i) for i in c["issues"]]')"
  VERDICT_RC=$?
  set -e
  printf '%s\n' "$VERDICT"
  if [[ "$VERDICT" == OK* ]]; then
    echo "PROFILE RESULT: $PROFILE passed."
  else
    echo "PROFILE RESULT: $PROFILE FAILED (this GLB is not safe for Cocos 3.8.8 import)." >&2
    PROFILE_RC=1
  fi
fi

echo
echo "== glTF spec validation =="
VAL_RC=0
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
  echo "      Structural inspection and profile check completed; spec compliance was not verified."
  if [[ $PROFILE_RC -ne 0 ]]; then
    echo "RESULT: profile check FAILED."
    exit 1
  fi
  exit 0
fi

if [[ $VAL_RC -eq 0 ]]; then
  echo "RESULT: glTF spec validation passed."
else
  echo "RESULT: glTF spec validation reported errors (exit $VAL_RC)." >&2
fi
if [[ $PROFILE_RC -ne 0 ]]; then
  echo "RESULT: profile check ($PROFILE) FAILED." >&2
  exit 1
fi
if [[ $VAL_RC -ne 0 ]]; then
  exit 1
fi
echo "RESULT: OK (spec + profile $PROFILE)."
exit 0
