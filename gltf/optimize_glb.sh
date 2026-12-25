#!/usr/bin/env bash
set -euo pipefail
# Usage: ./optimize_glb.sh input.glb output.glb
# Optional tools: gltf-transform and/or gltfpack. Never overwrite source.
IN="${1:?input.glb required}"
OUT="${2:?output.glb required}"
TMP="${OUT%.glb}.tmp.glb"
command -v gltf-transform >/dev/null 2>&1 || { echo "gltf-transform not found"; exit 1; }
command -v gltfpack >/dev/null 2>&1 || { echo "gltfpack not found (optional but recommended for meshopt workflow)"; exit 1; }
echo "Inspect source first:"
gltf-transform inspect "$IN"
echo "Run conservative meshoptimizer gltfpack pass:"
gltfpack -i "$IN" -o "$TMP" -cc
echo "Inspect optimized output:"
gltf-transform inspect "$TMP"
mv "$TMP" "$OUT"
echo "Wrote $OUT"
echo "NOTE: validate material fidelity, nodes, animations and Cocos importer compatibility."
