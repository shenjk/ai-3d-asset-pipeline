#!/usr/bin/env bash
set -euo pipefail

# Quick optimizer for an existing GLB (no Blender source required).
# Composes optional passes; the default is a lossless, standard-compatible
# cleanup (no new glTF extensions):
#
#   default            prune unused resources + dedup (gltf-transform)
#   --geometry meshopt gltfpack quantization + EXT_meshopt_compression
#   --geometry quantize gltfpack quantization only (KHR_mesh_quantization)
#   --textures mixed   KTX2 encode: normal/ORM -> UASTC, color -> ETC1S
#
# The source GLB is never overwritten (input == output is rejected).
#
# Usage:
#   ./optimize_glb.sh <input.glb> <output.glb> [options]
#
# Options:
#   --geometry cleanup|none|quantize|meshopt   default: cleanup
#   --textures none|mixed|etc1s|uastc          default: none
#   --simplify <ratio>      Lossy geometry simplification (requires quantize/meshopt)
#   --max-error <fraction>  Simplification max error (default 0.01)
#   --lock-border           Lock borders during simplification
#   --max-size <px>         Resize PNG/JPEG textures before KTX2 encoding (0 = keep)
#   --quality <1-255>       ETC1S quality (default 255)
#   --clevel <0-5>          ETC1S level (default 5)
#   --uastc-level <0-4>     UASTC level (default 3)
#   --zstd <1-22>           UASTC zstd level (default 18)
#   --report-dir <dir>      Write inspect JSON before/after (<stem>_before.json / _after.json)
#   --force                 Overwrite existing output
#   -h, --help              Show this help

usage() {
  cat <<'EOF'
Usage: ./optimize_glb.sh <input.glb> <output.glb> [options]

Default (no flags): lossless cleanup only - prune unreferenced data + dedup.
No new glTF extensions are added, hierarchy and named empty pivots are kept.

  --geometry cleanup|none|quantize|meshopt  default cleanup (gltf-transform prune+dedup)
  --textures none|mixed|etc1s|uastc         default none (mixed: normal/ORM UASTC, color ETC1S)
  --simplify <ratio>                        lossy simplification (requires --geometry quantize|meshopt)
  --max-error <fraction>                    simplification error limit (default 0.01)
  --lock-border                             lock borders during simplification
  --max-size <px>                           resize textures before KTX2 encoding (0 = keep)
  --quality/--clevel/--uastc-level/--zstd   encoder tuning (255 / 5 / 3 / 18)
  --report-dir <dir>                        inspect reports before/after
  --force                                   overwrite existing output
  -h, --help                                Show this help

Examples:
  ./optimize_glb.sh tank.glb tank_clean.glb
  ./optimize_glb.sh tank.glb tank_meshopt.glb --geometry meshopt
  ./optimize_glb.sh tank.glb tank_ktx2.glb --textures mixed --max-size 1024
  ./optimize_glb.sh tank.glb tank_all.glb --geometry meshopt --textures mixed --report-dir reports
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

IN="$1"
OUT="$2"
shift 2

GEOMETRY="cleanup"
TEXTURES="none"
SIMPLIFY=""
MAX_ERROR="0.01"
LOCK_BORDER=0
MAX_SIZE=0
QUALITY=255
CLEVEL=5
UASTC_LEVEL=3
ZSTD=18
REPORT_DIR=""
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --geometry) GEOMETRY="${2:?--geometry requires a value}"; shift 2 ;;
    --textures) TEXTURES="${2:?--textures requires a value}"; shift 2 ;;
    --simplify) SIMPLIFY="${2:?--simplify requires a value}"; shift 2 ;;
    --max-error) MAX_ERROR="${2:?--max-error requires a value}"; shift 2 ;;
    --lock-border) LOCK_BORDER=1; shift ;;
    --max-size) MAX_SIZE="${2:?--max-size requires a value}"; shift 2 ;;
    --quality) QUALITY="${2:?--quality requires a value}"; shift 2 ;;
    --clevel) CLEVEL="${2:?--clevel requires a value}"; shift 2 ;;
    --uastc-level) UASTC_LEVEL="${2:?--uastc-level requires a value}"; shift 2 ;;
    --zstd) ZSTD="${2:?--zstd requires a value}"; shift 2 ;;
    --report-dir) REPORT_DIR="${2:?--report-dir requires a value}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# Legacy positional mode flag compatibility: optimize_glb.sh in.glb out.glb
case "$GEOMETRY" in cleanup|none|quantize|meshopt) ;; *)
  echo "ERROR: --geometry must be cleanup, none, quantize or meshopt" >&2; exit 2 ;; esac
case "$TEXTURES" in none|mixed|etc1s|uastc) ;; *)
  echo "ERROR: --textures must be none, mixed, etc1s or uastc" >&2; exit 2 ;; esac
if [[ -n "$SIMPLIFY" && "$GEOMETRY" == "cleanup" ]]; then
  echo "ERROR: --simplify requires --geometry quantize or meshopt (gltfpack)." >&2
  echo "       For extension-free simplified copies use gltf/generate_lod.py instead." >&2
  exit 2
fi
if [[ "$GEOMETRY" == "none" && "$TEXTURES" == "none" ]]; then
  echo "ERROR: nothing to do (both --geometry and --textures are none)." >&2
  exit 2
fi

[[ -f "$IN" ]] || { echo "ERROR: input not found: $IN" >&2; exit 1; }
if [[ "$IN" -ef "$OUT" ]]; then
  echo "ERROR: input and output are the same file; never overwrite the source GLB." >&2
  exit 1
fi
if [[ -e "$OUT" && $FORCE -ne 1 ]]; then
  echo "ERROR: output exists: $OUT (use --force to overwrite)" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

# --- tool availability ------------------------------------------------------
NEED_TF=0
[[ "$GEOMETRY" == "cleanup" ]] && NEED_TF=1
[[ "$TEXTURES" != "none" || "$MAX_SIZE" != "0" ]] && NEED_TF=1
if [[ $NEED_TF -eq 1 ]]; then
  command -v gltf-transform >/dev/null 2>&1 || {
    echo "ERROR: gltf-transform not found. Install with: npm install -g @gltf-transform/cli" >&2; exit 1; }
fi
if [[ "$GEOMETRY" == "quantize" || "$GEOMETRY" == "meshopt" ]]; then
  command -v gltfpack >/dev/null 2>&1 || {
    echo "ERROR: gltfpack not found. Install meshoptimizer gltfpack (native build)." >&2; exit 1; }
fi
if [[ "$TEXTURES" != "none" ]]; then
  command -v ktx >/dev/null 2>&1 || {
    echo "ERROR: KTX-Software CLI 'ktx' not found (required for KTX2 encoding via gltf-transform)." >&2; exit 1; }
fi

OUT_DIR="$(dirname "$OUT")"
[[ -d "$OUT_DIR" ]] || { echo "ERROR: output directory does not exist: $OUT_DIR" >&2; exit 1; }
STEM="$(basename "$IN")"
STEM="${STEM%.*}"
if [[ -n "$REPORT_DIR" ]]; then
  mkdir -p "$REPORT_DIR" 2>/dev/null || true
  [[ -d "$REPORT_DIR" ]] || { echo "ERROR: cannot create report dir: $REPORT_DIR" >&2; exit 1; }
  "$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$IN" --output "$REPORT_DIR/${STEM}_before.json" --quiet
fi

STEP=0
CUR="$IN"
TEMP_FILES=()
next_tmp() {
  STEP=$((STEP + 1))
  LAST_TMP="${OUT}.opt${STEP}.$$.glb"
  TEMP_FILES+=("$LAST_TMP")
}
cleanup() {
  local f
  for f in "${TEMP_FILES[@]+"${TEMP_FILES[@]}"}"; do
    rm -f "$f"
  done
}
trap cleanup EXIT

step_cleanup() {
  next_tmp; local pruned="$LAST_TMP"
  printf '> gltf-transform prune %s %s --keep-leaves true --keep-solid-textures true\n' "$CUR" "$pruned"
  gltf-transform prune "$CUR" "$pruned" --keep-leaves true --keep-solid-textures true
  CUR="$pruned"
  next_tmp; local deduped="$LAST_TMP"
  printf '> gltf-transform dedup %s %s\n' "$CUR" "$deduped"
  gltf-transform dedup "$CUR" "$deduped"
  CUR="$deduped"
}

step_geometry() {
  next_tmp; local out="$LAST_TMP"
  local args=(--mode "$GEOMETRY")
  if [[ -n "$SIMPLIFY" ]]; then
    args+=(--simplify "$SIMPLIFY" --max-error "$MAX_ERROR")
    if [[ $LOCK_BORDER -eq 1 ]]; then
      args+=(--lock-border)
    fi
  fi
  "$SCRIPT_DIR/optimize_geometry.sh" "$CUR" "$out" "${args[@]}"
  CUR="$out"
}

step_textures() {
  next_tmp; local out="$LAST_TMP"
  local args=(--mode "$TEXTURES" --quality "$QUALITY" --clevel "$CLEVEL"
              --uastc-level "$UASTC_LEVEL" --zstd "$ZSTD")
  if [[ "$MAX_SIZE" != "0" ]]; then
    args+=(--max-size "$MAX_SIZE")
  fi
  "$SCRIPT_DIR/optimize_textures.sh" "$CUR" "$out" "${args[@]}"
  CUR="$out"
}

case "$GEOMETRY" in
  cleanup) step_cleanup ;;
  quantize|meshopt) step_geometry ;;
  none) ;;
esac
if [[ "$TEXTURES" != "none" ]]; then
  step_textures
fi

if [[ "$CUR" == "$IN" ]]; then
  echo "ERROR: no operation was applied; nothing written." >&2
  exit 2
fi
mv -f "$CUR" "$OUT"
trap - EXIT
cleanup

if [[ -n "$REPORT_DIR" ]]; then
  "$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$OUT" --output "$REPORT_DIR/${STEM}_after.json" --quiet
  echo "Reports: $REPORT_DIR/${STEM}_before.json , $REPORT_DIR/${STEM}_after.json"
fi

echo "Wrote $OUT"
case "$GEOMETRY" in
  meshopt) echo "NOTE: geometry uses EXT_meshopt_compression + KHR_mesh_quantization. Cocos Creator 3.8.8 FAILS to import this GLB (verified 2026-12-25); use only with a runtime verified to support both." ;;
  quantize) echo "NOTE: geometry uses KHR_mesh_quantization. Cocos Creator 3.8.8 reports it as unsupported (verified 2026-12-25); use only with a runtime verified to support it." ;;
esac
if [[ "$TEXTURES" != "none" ]]; then
  echo "NOTE: textures use KHR_texture_basisu. Cocos Creator 3.8.8 does NOT decode embedded KTX2 images (verified 2026-12-25); for Cocos use a standard PNG/JPEG GLB and let the engine compress textures at build time."
fi
echo "NEXT: run ./validate_glb.sh \"$OUT\" and compare with the baseline report."
