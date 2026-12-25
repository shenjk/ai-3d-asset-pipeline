#!/usr/bin/env bash
set -euo pipefail

# Geometry / vertex-data optimization for an existing GLB without Blender.
# Powered by gltfpack (meshoptimizer). Preserves named nodes, named materials
# and extras by default (-kn -km -ke) so game logic (turret/muzzle pivots) and
# hierarchy names survive the pass.
#
# Usage:
#   ./optimize_geometry.sh <input.glb> <output.glb> [options]
#
# Options:
#   --mode quantize|meshopt   quantize = KHR_mesh_quantization only (default: meshopt)
#                             meshopt  = quantization + EXT_meshopt_compression (-cc)
#   --simplify <ratio>        Simplify to a target ratio of triangles (0-1). Lossy!
#   --max-error <fraction>    Max simplification error as fraction of mesh extent
#                             (default 0.01 when --simplify is used)
#   --lock-border             Lock topological borders during simplification
#   --report <file.json>      Write gltfpack JSON report
#   --force                   Overwrite output if it exists
#   -h, --help                Show this help
#
# NOTES:
# - quantize/meshopt add extensionsRequired (KHR_mesh_quantization, plus
#   EXT_meshopt_compression for meshopt). Like gltfpack -cc, it splits mesh
#   primitives into child nodes. Verify Cocos/runtime support before shipping.
# - For a lossless cleanup with NO new extensions use optimize_glb.sh default.

usage() {
  cat <<'EOF'
Usage: ./optimize_geometry.sh <input.glb> <output.glb> [options]

  --mode quantize|meshopt   quantize: KHR_mesh_quantization (default: meshopt)
                            meshopt : quantization + EXT_meshopt_compression (-cc)
  --simplify <ratio>        Simplify to target ratio (0-1). Lossy; inspect silhouettes.
  --max-error <fraction>    Max simplification error (default 0.01)
  --lock-border             Lock topological borders during simplification
  --report <file.json>      Write gltfpack JSON report
  --force                   Overwrite existing output
  -h, --help                Show this help

Examples:
  ./optimize_geometry.sh tank.glb tank_meshopt.glb
  ./optimize_geometry.sh tank.glb tank_quant.glb --mode quantize
  ./optimize_geometry.sh tank.glb tank_lod.glb --simplify 0.5 --max-error 0.01
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

IN="$1"
OUT="$2"
shift 2

MODE="meshopt"
SIMPLIFY=""
MAX_ERROR="0.01"
LOCK_BORDER=0
REPORT=""
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="${2:?--mode requires a value}"; shift 2 ;;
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
  quantize|meshopt) ;;
  *) echo "ERROR: --mode must be quantize or meshopt" >&2; exit 2 ;;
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
if [[ -n "$SIMPLIFY" ]]; then
  case "$SIMPLIFY" in
    0|1|0.|1.|1.0|0.0) echo "ERROR: --simplify expects a ratio in (0,1), e.g. 0.5" >&2; exit 2 ;;
  esac
fi
command -v gltfpack >/dev/null 2>&1 || {
  echo "ERROR: gltfpack not found. Install meshoptimizer gltfpack (native build)." >&2
  echo "       npm gltfpack works for geometry but has no BasisU/KTX2 texture support." >&2
  exit 1
}

OUT_DIR="$(dirname "$OUT")"
[[ -d "$OUT_DIR" ]] || { echo "ERROR: output directory does not exist: $OUT_DIR" >&2; exit 1; }
TMP="${OUT}.tmp.$$.glb"
trap 'rm -f "$TMP"' EXIT

CMD=(gltfpack -i "$IN" -o "$TMP" -kn -km -ke)
# Keep named nodes/materials/extras; -kn also protects named pivots from being dropped.
if [[ "$MODE" == "meshopt" ]]; then
  CMD+=(-cc)
fi
if [[ -n "$SIMPLIFY" ]]; then
  CMD+=(-si "$SIMPLIFY" -se "$MAX_ERROR")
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
