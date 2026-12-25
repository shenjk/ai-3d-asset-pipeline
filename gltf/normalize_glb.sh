#!/usr/bin/env bash
set -euo pipefail

# Normalize an existing GLB back to a Cocos Creator 3.8.8-compatible standard
# GLB (no Blender). Converts advanced-pipeline leftovers to plain PNG/float:
#
#   KHR_texture_basisu  (KTX2 images)      -> ktxdecompress (PNG)
#   KHR_mesh_quantization                  -> dequantize (float32 attributes)
#   unused resources / duplicates          -> prune + dedup
#   then                                   -> validate_glb.sh --profile cocos-3.8.8
#
# EXT_meshopt_compression cannot be undone without re-exporting the mesh
# (gltf-transform has no meshopt decompressor); the script stops with an error
# and points to Blender / the original source instead of writing a broken file.
#
# Usage:
#   ./normalize_glb.sh <input.glb> <output.glb> [options]
#
# Options:
#   --force           Overwrite output if it exists
#   --skip-validate   Skip the final cocos-3.8.8 validation gate
#   -h, --help        Show this help

usage() {
  cat <<'EOF'
Usage: ./normalize_glb.sh <input.glb> <output.glb> [options]

  --force           Overwrite existing output
  --skip-validate   Do not run validate_glb.sh --profile cocos-3.8.8 at the end
  -h, --help        Show this help

Turns KTX2 textures into PNG and quantization into float attributes, then
prunes/dedups. Fails when EXT_meshopt_compression is present (not undoable).
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi
IN="$1"
OUT="$2"
shift 2

FORCE=0
SKIP_VALIDATE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=1; shift ;;
    --skip-validate) SKIP_VALIDATE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

OUT_DIR="$(dirname "$OUT")"
[[ -d "$OUT_DIR" ]] || { echo "ERROR: output directory does not exist: $OUT_DIR" >&2; exit 1; }

# --- detect which extensions are present ------------------------------------
FEATURES="$("$PYTHON_BIN" - "$IN" <<'PY'
import json, struct, sys
d = open(sys.argv[1], "rb").read()
off = 12
doc = None
while off + 8 <= len(d):
    clen, ctype = struct.unpack_from("<II", d, off)
    off += 8
    if ctype == 0x4E4F534A:
        doc = json.loads(d[off:off + clen].decode("utf-8"))
    off += clen
if doc is None:
    raise SystemExit("no-json")
used = set(doc.get("extensionsUsed") or []) | set(doc.get("extensionsRequired") or [])
ktx2_img = False
for t in doc.get("textures") or []:
    ext = t.get("extensions") or {}
    if "KHR_texture_basisu" in ext:
        ktx2_img = True
for m in doc.get("images") or []:
    if m.get("mimeType") == "image/ktx2":
        ktx2_img = True
print("KTX2=%d QUANT=%d MESHOPT=%d" % (
    1 if ("KHR_texture_basisu" in used or ktx2_img) else 0,
    1 if "KHR_mesh_quantization" in used else 0,
    1 if "EXT_meshopt_compression" in used else 0))
PY
)" || { echo "ERROR: cannot parse input GLB: $IN" >&2; exit 2; }

has_ktx2=0; has_quant=0; has_meshopt=0
for kv in $FEATURES; do
  case "$kv" in
    KTX2=*) has_ktx2="${kv#KTX2=}" ;;
    QUANT=*) has_quant="${kv#QUANT=}" ;;
    MESHOPT=*) has_meshopt="${kv#MESHOPT=}" ;;
  esac
done
echo "Detected: KTX2=$has_ktx2 quantization=$has_quant meshopt=$has_meshopt"

if [[ "$has_meshopt" == "1" ]]; then
  echo "ERROR: EXT_meshopt_compression cannot be undone by gltf-transform (no meshopt decompressor)." >&2
  echo "       Re-export the mesh from the .blend source (Blender glTF exporter, no compression) or from the pre-meshopt original." >&2
  exit 1
fi

STEP=0
CUR="$IN"
TEMP_FILES=()
LAST_TMP=""
next_tmp() {
  STEP=$((STEP + 1))
  LAST_TMP="${OUT}.norm${STEP}.$$.glb"
  TEMP_FILES+=("$LAST_TMP")
}
cleanup() {
  local f
  for f in "${TEMP_FILES[@]+"${TEMP_FILES[@]}"}"; do
    rm -f "$f"
  done
}
trap cleanup EXIT

if [[ "$has_ktx2" == "1" ]]; then
  next_tmp
  printf '> gltf-transform ktxdecompress %s %s\n' "$CUR" "$LAST_TMP"
  gltf-transform ktxdecompress "$CUR" "$LAST_TMP"
  CUR="$LAST_TMP"
fi
if [[ "$has_quant" == "1" ]]; then
  next_tmp
  printf '> gltf-transform dequantize %s %s\n' "$CUR" "$LAST_TMP"
  gltf-transform dequantize "$CUR" "$LAST_TMP"
  CUR="$LAST_TMP"
fi
next_tmp
printf '> gltf-transform prune %s %s --keep-leaves true --keep-solid-textures true\n' "$CUR" "$LAST_TMP"
gltf-transform prune "$CUR" "$LAST_TMP" --keep-leaves true --keep-solid-textures true
CUR="$LAST_TMP"
next_tmp
printf '> gltf-transform dedup %s %s\n' "$CUR" "$LAST_TMP"
gltf-transform dedup "$CUR" "$LAST_TMP"
CUR="$LAST_TMP"

[[ -f "$CUR" ]] || { echo "ERROR: pipeline produced no output" >&2; exit 1; }
mv -f "$CUR" "$OUT"
trap - EXIT
cleanup
echo "Wrote $OUT"

if [[ $SKIP_VALIDATE -eq 1 ]]; then
  echo "NOTE: validation skipped (--skip-validate)."
  exit 0
fi

echo "== validate (profile cocos-3.8.8) =="
if ! "$SCRIPT_DIR/validate_glb.sh" "$OUT" --profile cocos-3.8.8; then
  echo "ERROR: $OUT still fails the cocos-3.8.8 profile check (spec error or unsupported extension/image). Inspect output above; output file was kept for diagnosis." >&2
  exit 1
fi
echo "OK: $OUT is a Cocos Creator 3.8.8 standard GLB (no extensions, PNG/JPEG images)."
