#!/usr/bin/env bash
set -euo pipefail

# Texture optimization for an existing GLB without Blender.
# Optionally resizes PNG/JPEG textures, then encodes them to KTX2 (Basis
# Universal) and embeds them with KHR_texture_basisu.
#
# Tool requirements (checked):
#   - gltf-transform CLI (@gltf-transform/cli, verified with 4.5.1)
#   - KTX-Software `ktx` (>= 4.4; gltf-transform spawns `ktx create` internally)
#
# Usage:
#   ./optimize_textures.sh <input.glb> <output.glb> [options]
#
# Modes:
#   mixed  (default) normalTexture / occlusionTexture / metallicRoughnessTexture
#                    -> UASTC; remaining textures -> ETC1S (matches the project
#                    texture profile: UASTC for normal/ORM, ETC1S for color)
#   etc1s            all textures -> ETC1S
#   uastc            all textures -> UASTC
#
# Options:
#   --max-size <px>       Resize PNG/JPEG textures to at most px in both axes
#                         before encoding (default 0 = keep original size)
#   --quality <1-255>     ETC1S quality (default 255)
#   --clevel <0-5>        ETC1S speed/quality level (default 5)
#   --uastc-level <0-4>   UASTC quality level (default 3)
#   --zstd <1-22>         UASTC Zstandard supercompression level (default 18)
#   --pattern <glob>      Only process textures whose name/URI matches
#   --slots <glob>        Only process texture slots matching (single-codec modes)
#   --force               Overwrite output if it exists
#   -h, --help            Show this help

usage() {
  cat <<'EOF'
Usage: ./optimize_textures.sh <input.glb> <output.glb> [options]

  --mode mixed|etc1s|uastc  default mixed (normal/ORM -> UASTC, rest -> ETC1S)
  --max-size <px>           Resize PNG/JPEG textures before encoding (0 = keep)
  --quality <1-255>         ETC1S quality (default 255)
  --clevel <0-5>            ETC1S compression level (default 5)
  --uastc-level <0-4>       UASTC level (default 3)
  --zstd <1-22>             UASTC zstd supercompression (default 18)
  --pattern <glob>          Only textures matching name/URI
  --slots <glob>            Only texture slots matching glob (single-codec modes)
  --force                   Overwrite existing output
  -h, --help                Show this help

Examples:
  ./optimize_textures.sh tank.glb tank_ktx2.glb
  ./optimize_textures.sh tank.glb tank_ktx2.glb --max-size 1024
  ./optimize_textures.sh tank.glb tank_uastc.glb --mode uastc
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

IN="$1"
OUT="$2"
shift 2

MODE="mixed"
MAX_SIZE=0
QUALITY=255
CLEVEL=5
UASTC_LEVEL=3
ZSTD=18
PATTERN=""
SLOTS=""
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="${2:?--mode requires a value}"; shift 2 ;;
    --max-size) MAX_SIZE="${2:?--max-size requires a value}"; shift 2 ;;
    --quality) QUALITY="${2:?--quality requires a value}"; shift 2 ;;
    --clevel) CLEVEL="${2:?--clevel requires a value}"; shift 2 ;;
    --uastc-level) UASTC_LEVEL="${2:?--uastc-level requires a value}"; shift 2 ;;
    --zstd) ZSTD="${2:?--zstd requires a value}"; shift 2 ;;
    --pattern) PATTERN="${2:?--pattern requires a value}"; shift 2 ;;
    --slots) SLOTS="${2:?--slots requires a value}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$MODE" in
  mixed|etc1s|uastc) ;;
  *) echo "ERROR: --mode must be mixed, etc1s or uastc" >&2; exit 2 ;;
esac

[[ -f "$IN" ]] || { echo "ERROR: input not found: $IN" >&2; exit 1; }
if [[ "$IN" -ef "$OUT" ]]; then
  echo "ERROR: input and output are the same file; never overwrite the source GLB." >&2
  exit 1
fi
if [[ -e "$OUT" && $FORCE -ne 1 ]]; then
  echo "ERROR: output exists: $OUT (use --force to overwrite)" >&2
  exit 1
fi
command -v gltf-transform >/dev/null 2>&1 || {
  echo "ERROR: gltf-transform not found. Install with: npm install -g @gltf-transform/cli" >&2
  exit 1
}
command -v ktx >/dev/null 2>&1 || {
  echo "ERROR: KTX-Software CLI 'ktx' not found. gltf-transform (4.5.x) requires KTX-Software >= 4.4 ('ktx create')." >&2
  echo "       Legacy 'toktx' alone is not used by gltf-transform; see gltf/KTX_CLI_COMPAT.md." >&2
  exit 1
}

OUT_DIR="$(dirname "$OUT")"
[[ -d "$OUT_DIR" ]] || { echo "ERROR: output directory does not exist: $OUT_DIR" >&2; exit 1; }

STEP=0
CUR="$IN"
STEP_FILES=()
make_step() {
  STEP=$((STEP + 1))
  LAST_STEP="${OUT}.step${STEP}.$$.glb"
  STEP_FILES+=("$LAST_STEP")
}
cleanup() {
  local f
  for f in "${STEP_FILES[@]+"${STEP_FILES[@]}"}"; do
    rm -f "$f"
  done
}
trap cleanup EXIT

run_tf() {
  printf '> gltf-transform %s\n' "$*"
  gltf-transform "$@"
}

# Optional pre-pass: resize PNG/JPEG textures (KTX2 textures are skipped).
if [[ "$MAX_SIZE" != "0" ]]; then
  make_step
  RESIZE_ARGS=(resize "$CUR" "$LAST_STEP" --width "$MAX_SIZE" --height "$MAX_SIZE")
  if [[ -n "$PATTERN" ]]; then
    RESIZE_ARGS+=(--pattern "$PATTERN")
  fi
  run_tf "${RESIZE_ARGS[@]}"
  CUR="$LAST_STEP"
fi

# Pass builders -------------------------------------------------------------
run_uastc() {
  local out="$1"
  local args=(uastc "$CUR" "$out" --level "$UASTC_LEVEL" --zstd "$ZSTD")
  if [[ "$MODE" == "mixed" ]]; then
    # Normal / ORM data gets UASTC; color maps are handled by the ETC1S pass.
    args+=(--slots "{normalTexture,occlusionTexture,metallicRoughnessTexture}")
    if [[ -n "$PATTERN" ]]; then
      args+=(--pattern "$PATTERN")
    fi
  else
    [[ -n "$SLOTS" ]] && args+=(--slots "$SLOTS")
    [[ -n "$PATTERN" ]] && args+=(--pattern "$PATTERN")
  fi
  run_tf "${args[@]}"
}

run_etc1s() {
  local out="$1"
  local args=(etc1s "$CUR" "$out" --quality "$QUALITY" --compression "$CLEVEL")
  # In mixed mode this pass intentionally has no --slots: gltf-transform skips
  # textures that are already KTX2, so only the remaining PNG/JPEG are encoded.
  if [[ "$MODE" != "mixed" ]]; then
    [[ -n "$SLOTS" ]] && args+=(--slots "$SLOTS")
    [[ -n "$PATTERN" ]] && args+=(--pattern "$PATTERN")
  elif [[ -n "$PATTERN" ]]; then
    args+=(--pattern "$PATTERN")
  fi
  run_tf "${args[@]}"
}

case "$MODE" in
  mixed)
    make_step
    run_uastc "$LAST_STEP"
    CUR="$LAST_STEP"
    make_step
    run_etc1s "$LAST_STEP"
    CUR="$LAST_STEP"
    ;;
  etc1s)
    make_step
    run_etc1s "$LAST_STEP"
    CUR="$LAST_STEP"
    ;;
  uastc)
    make_step
    run_uastc "$LAST_STEP"
    CUR="$LAST_STEP"
    ;;
esac

[[ -f "$CUR" ]] || { echo "ERROR: pipeline produced no output" >&2; exit 1; }
mv -f "$CUR" "$OUT"
trap - EXIT
cleanup

echo "Wrote $OUT"
echo "NOTE: KHR_texture_basisu is now used; the target runtime must support KTX2/Basis transcoding."
echo "NOTE: Cocos Creator 3.8.8 does NOT support KHR_texture_basisu: embedded KTX2 images fail to import ('Unknown image type') and standalone .ktx2 is only a generic cc.Asset (verified 2026-12-25). For Cocos, use a standard PNG/JPEG GLB and let the engine compress textures at build time."
echo "NOTE: KTX2 containers do not by themselves reduce GPU memory; runtime transcoding decides the GPU format."
echo "TIP: run ./validate_glb.sh and check the model in the target runtime; see gltf/GLB_OPTIMIZATION.md section 2.5 for the Cocos 3.8.8 test results."
