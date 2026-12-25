#!/usr/bin/env bash
set -euo pipefail

# Geometry / vertex-data optimization for an existing GLB without Blender.
#
# Modes:
#   standard (default)  gltf-transform only: optional weld, optional simplify,
#                       then reorder for GPU vertex-cache locality.
#                       Adds NO glTF extensions -> Cocos Creator 3.8.8 safe.
#   quantize            gltfpack: KHR_mesh_quantization only (NOT supported by
#                       Cocos Creator 3.8.8).
#   meshopt             gltfpack: quantization + EXT_meshopt_compression (-cc);
#                       Cocos Creator 3.8.8 fails to import the whole GLB.
#
# gltfpack modes keep named nodes, named materials and extras (-kn -km -ke) so
# game logic (turret/muzzle pivots) and hierarchy names survive the pass.
#
# Usage:
#   ./optimize_geometry.sh <input.glb> <output.glb> [options]
#
# Options:
#   --mode standard|quantize|meshopt   default: standard (extension-free)
#   --weld                             standard only: weld bit-identical vertices
#                                      before simplification. Can INCREASE file
#                                      size (verified on the sample GLB) - opt-in.
#   --simplify <ratio>                 Lossy simplification target (0-1).
#                                      standard: ratio of vertices to keep.
#                                      gltfpack: ratio of triangles to keep.
#   --max-error <fraction>             Simplification error limit.
#                                      standard default 0.001 (fraction of mesh
#                                      radius, gltf-transform); gltfpack default
#                                      0.01 (fraction of mesh extent).
#   --lock-border                      Lock topological borders while simplifying
#   --report <file.json>               gltf-transform modes: ignored(warn);
#                                      gltfpack modes: write gltfpack JSON report
#   --force                            Overwrite output if it exists
#   -h, --help                         Show this help
#
# NOTES:
# - standard never adds extensions and keeps hierarchy/named nodes.
# - quantize/meshopt add extensionsRequired (KHR_mesh_quantization, plus
#   EXT_meshopt_compression for meshopt). Like gltfpack -cc, meshopt splits mesh
#   primitives into child nodes. Verify runtime support before shipping.

usage() {
  cat <<'EOF'
Usage: ./optimize_geometry.sh <input.glb> <output.glb> [options]

  --mode standard|quantize|meshopt
        standard (default): gltf-transform weld(optional)+simplify(optional)
                            +reorder; adds NO extensions (Cocos 3.8.8 safe)
        quantize          : gltfpack, KHR_mesh_quantization only
        meshopt           : gltfpack, quantization + EXT_meshopt_compression
  --weld                    standard: weld identical vertices (may increase size)
  --simplify <ratio>        Lossy simplification target (0-1)
  --max-error <fraction>    Error limit (standard 0.001 of mesh radius;
                            gltfpack 0.01 of mesh extent)
  --lock-border             Lock topological borders during simplification
  --report <file.json>      gltfpack JSON report (gltfpack modes only)
  --force                   Overwrite existing output
  -h, --help                Show this help

Examples:
  ./optimize_geometry.sh tank.glb tank_std.glb
  ./optimize_geometry.sh tank.glb tank_lod.glb --simplify 0.5 --lock-border
  ./optimize_geometry.sh tank.glb tank_meshopt.glb --mode meshopt
  ./optimize_geometry.sh tank.glb tank_quant.glb --mode quantize
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

IN="$1"
OUT="$2"
shift 2

MODE="standard"
WELD=0
SIMPLIFY=""
MAX_ERROR=""
LOCK_BORDER=0
REPORT=""
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="${2:?--mode requires a value}"; shift 2 ;;
    --weld) WELD=1; shift ;;
    --simplify) SIMPLIFY="${2:?--simplify requires a value}"; shift 2 ;;
    --max-error) MAX_ERROR="${2:?--max-error requires a value}"; shift 2 ;;
    --lock-border) LOCK_BORDER=1; shift ;;
    --report) REPORT="${2:?--report requires a value}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$MODE" in
  standard|quantize|meshopt) ;;
  *) echo "ERROR: --mode must be standard, quantize or meshopt" >&2; exit 2 ;;
esac
if [[ "$MODE" == "standard" && -n "$REPORT" ]]; then
  echo "WARN: --report is a gltfpack option and is ignored in standard mode." >&2
  REPORT=""
fi
if [[ "$MODE" != "standard" && $WELD -eq 1 ]]; then
  echo "WARN: --weld is a standard-mode option (gltf-transform); ignored for gltfpack modes." >&2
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
if [[ -n "$SIMPLIFY" ]]; then
  case "$SIMPLIFY" in
    0|1|0.|1.|1.0|0.0) echo "ERROR: --simplify expects a ratio in (0,1), e.g. 0.5" >&2; exit 2 ;;
  esac
  if ! [[ "$SIMPLIFY" =~ ^0*\.[0-9]+$ ]]; then
    echo "ERROR: --simplify expects a decimal ratio in (0,1), e.g. 0.5" >&2; exit 2
  fi
fi

if [[ "$MODE" == "standard" ]]; then
  command -v gltf-transform >/dev/null 2>&1 || {
    echo "ERROR: gltf-transform not found. Install with: npm install -g @gltf-transform/cli" >&2; exit 1; }
else
  command -v gltfpack >/dev/null 2>&1 || {
    echo "ERROR: gltfpack not found. Install meshoptimizer gltfpack (native build)." >&2
    echo "       npm gltfpack works for geometry but has no BasisU/KTX2 texture support." >&2
    exit 1
  }
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

OUT_DIR="$(dirname "$OUT")"
[[ -d "$OUT_DIR" ]] || { echo "ERROR: output directory does not exist: $OUT_DIR" >&2; exit 1; }

STEP=0
TEMP_FILES=()
LAST_TMP=""
next_tmp() {
  STEP=$((STEP + 1))
  LAST_TMP="${OUT}.geom${STEP}.$$.glb"
  TEMP_FILES+=("$LAST_TMP")
}
cleanup() {
  local f
  for f in "${TEMP_FILES[@]+"${TEMP_FILES[@]}"}"; do
    rm -f "$f"
  done
}
trap cleanup EXIT

if [[ "$MODE" == "standard" ]]; then
  CUR="$IN"
  if [[ $WELD -eq 1 ]]; then
    next_tmp
    printf '> gltf-transform weld %s %s\n' "$CUR" "$LAST_TMP"
    gltf-transform weld "$CUR" "$LAST_TMP"
    CUR="$LAST_TMP"
  fi
  if [[ -n "$SIMPLIFY" ]]; then
    error="${MAX_ERROR:-0.001}"
    next_tmp
    cmd=(gltf-transform simplify "$CUR" "$LAST_TMP" --ratio "$SIMPLIFY" --error "$error")
    if [[ $LOCK_BORDER -eq 1 ]]; then
      cmd+=(--lock-border true)
    fi
    printf '> %s\n' "${cmd[*]}"
    "${cmd[@]}"
    CUR="$LAST_TMP"
  fi
  next_tmp
  cmd=(gltf-transform reorder "$CUR" "$LAST_TMP" --target performance)
  printf '> %s\n' "${cmd[*]}"
  "${cmd[@]}"
  CUR="$LAST_TMP"

  [[ -f "$CUR" ]] || { echo "ERROR: gltf-transform did not produce output" >&2; exit 1; }
  mv -f "$CUR" "$OUT"
  trap - EXIT
  cleanup
  # gltf-transform drops textures[].name; restore names from the source GLB
  # so Cocos does not create UnnamedTexture-N sub-assets.
  if [[ -n "$PYTHON_BIN" ]] && command -v "$PYTHON_BIN" >/dev/null 2>&1; then
    "$PYTHON_BIN" "$SCRIPT_DIR/restore_texture_names.py" "$IN" "$OUT" >/dev/null 2>&1 \
      || echo "WARN: could not restore texture names (non-fatal)." >&2
  fi

  echo "Wrote $OUT"
  extra=""
  if [[ $WELD -eq 1 ]]; then extra="${extra}, weld"; fi
  if [[ -n "$SIMPLIFY" ]]; then extra="${extra}, simplify"; fi
  echo "NOTE: standard mode adds no glTF extensions (reorder${extra}); Cocos Creator 3.8.8 compatible."
  if [[ -n "$SIMPLIFY" ]]; then
    echo "NOTE: geometry was simplified (ratio $SIMPLIFY). Check silhouettes, thin parts (gun barrel, tracks, branches) and shading before use."
  fi
  if [[ -z "$SIMPLIFY" && $WELD -eq 1 ]]; then
    echo "NOTE: weld only re-indexes identical vertices; file size can increase (measurable on small meshes)."
  fi
  exit 0
fi

# --- gltfpack modes (quantize / meshopt) -----------------------------------
error="${MAX_ERROR:-0.01}"
TMP="${OUT}.tmp.$$.glb"
trap 'rm -f "$TMP"; cleanup' EXIT

CMD=(gltfpack -i "$IN" -o "$TMP" -kn -km -ke)
# Keep named nodes/materials/extras; -kn also protects named pivots from being dropped.
if [[ "$MODE" == "meshopt" ]]; then
  CMD+=(-cc)
fi
if [[ -n "$SIMPLIFY" ]]; then
  CMD+=(-si "$SIMPLIFY" -se "$error")
  if [[ $LOCK_BORDER -eq 1 ]]; then
    CMD+=(-slb)
  fi
fi
if [[ -n "$REPORT" ]]; then
  CMD+=(-r "$REPORT")
fi

printf '> %s\n' "${CMD[*]}"
"${CMD[@]}"
[[ -f "$TMP" ]] || { echo "ERROR: gltfpack did not produce output" >&2; exit 1; }
mv -f "$TMP" "$OUT"

echo "Wrote $OUT"
if [[ "$MODE" == "meshopt" ]]; then
  echo "NOTE: output requires KHR_mesh_quantization + EXT_meshopt_compression. Cocos Creator 3.8.8 FAILS to import this GLB (verified 2026-12-25); use only with a runtime verified to support both."
else
  echo "NOTE: output requires KHR_mesh_quantization. Cocos Creator 3.8.8 reports it as unsupported (verified 2026-12-25); use only with a runtime verified to support it."
fi
if [[ -n "$SIMPLIFY" ]]; then
  echo "NOTE: geometry was simplified (ratio $SIMPLIFY). Check silhouettes, thin parts (gun barrel, tracks, branches) and shading before use."
fi
if [[ $LOCK_BORDER -eq 0 && -n "$SIMPLIFY" ]]; then
  echo "TIP: add --lock-border (-slb) to avoid gaps at open mesh borders."
fi
