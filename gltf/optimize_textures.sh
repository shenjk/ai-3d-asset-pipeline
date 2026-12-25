#!/usr/bin/env bash
set -euo pipefail

# Texture optimization for an existing GLB without Blender.
#
# Modes:
#   standard (default)  Cocos 3.8.8-safe, extension-free:
#                         optional resize (PNG/JPEG) + JPEG re-encode of
#                         opaque BaseColor / Emissive slots only.
#                         Normal / ORM stay PNG (precision). Adds NO extensions.
#   mixed               KTX2 (KHR_texture_basisu): normal/ORM -> UASTC,
#                       remaining textures -> ETC1S. Requires --allow-extensions.
#   etc1s               all textures -> KTX2 ETC1S. Requires --allow-extensions.
#   uastc               all textures -> KTX2 UASTC. Requires --allow-extensions.
#
# Tool requirements:
#   standard : gltf-transform CLI (@gltf-transform/cli, verified with 4.5.1)
#   KTX2     : gltf-transform + KTX-Software `ktx` (>= 4.4;
#              gltf-transform spawns `ktx create` internally)
#
# Usage:
#   ./optimize_textures.sh <input.glb> <output.glb> [options]
#
# Options:
#   --mode standard|mixed|etc1s|uastc   default: standard
#   --jpeg-quality <1-100>   standard: JPEG quality for BaseColor/Emissive (default 88)
#   --max-size <px>          Resize PNG/JPEG textures to at most px (default 0 = keep)
#   --quality <1-255>        ETC1S quality (default 255)
#   --clevel <0-5>           ETC1S speed/quality level (default 5)
#   --uastc-level <0-4>      UASTC quality level (default 3)
#   --zstd <1-22>            UASTC Zstandard supercompression level (default 18)
#   --pattern <glob>         Only process textures whose name/URI matches
#   --slots <glob>           KTX2 single-codec modes only: slot filter
#   --allow-extensions       Required for mixed/etc1s/uastc (adds
#                            KHR_texture_basisu; Cocos Creator 3.8.8 can't read it)
#   --force                  Overwrite output if it exists
#   -h, --help               Show this help

usage() {
  cat <<'EOF'
Usage: ./optimize_textures.sh <input.glb> <output.glb> [options]

  --mode standard|mixed|etc1s|uastc  default standard (PNG/JPEG, no extensions)
  --jpeg-quality <1-100>   JPEG quality for opaque BaseColor/Emissive (default 88)
  --max-size <px>          Resize PNG/JPEG textures before encoding (0 = keep)
  --quality <1-255>        ETC1S quality (default 255)
  --clevel <0-5>           ETC1S compression level (default 5)
  --uastc-level <0-4>      UASTC level (default 3)
  --zstd <1-22>            UASTC zstd supercompression (default 18)
  --pattern <glob>         Only textures matching name/URI
  --slots <glob>           Only texture slots matching glob (KTX2 single-codec modes)
  --allow-extensions       Allow KTX2 output (KHR_texture_basisu)
  --force                  Overwrite existing output
  -h, --help               Show this help

Examples:
  ./optimize_textures.sh tank.glb tank_std.glb
  ./optimize_textures.sh tank.glb tank_std.glb --max-size 1024 --jpeg-quality 90
  ./optimize_textures.sh tank.glb tank_ktx2.glb --mode mixed --allow-extensions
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
MAX_SIZE=0
JPEG_QUALITY=88
QUALITY=255
CLEVEL=5
UASTC_LEVEL=3
ZSTD=18
PATTERN=""
SLOTS=""
ALLOW_EXTENSIONS="${ALLOW_EXTENSIONS:-0}"
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="${2:?--mode requires a value}"; shift 2 ;;
    --max-size) MAX_SIZE="${2:?--max-size requires a value}"; shift 2 ;;
    --jpeg-quality) JPEG_QUALITY="${2:?--jpeg-quality requires a value}"; shift 2 ;;
    --quality) QUALITY="${2:?--quality requires a value}"; shift 2 ;;
    --clevel) CLEVEL="${2:?--clevel requires a value}"; shift 2 ;;
    --uastc-level) UASTC_LEVEL="${2:?--uastc-level requires a value}"; shift 2 ;;
    --zstd) ZSTD="${2:?--zstd requires a value}"; shift 2 ;;
    --pattern) PATTERN="${2:?--pattern requires a value}"; shift 2 ;;
    --slots) SLOTS="${2:?--slots requires a value}"; shift 2 ;;
    --allow-extensions) ALLOW_EXTENSIONS=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$MODE" in
  standard|mixed|etc1s|uastc) ;;
  *) echo "ERROR: --mode must be standard, mixed, etc1s or uastc" >&2; exit 2 ;;
esac
case "$MAX_SIZE" in ''|*[!0-9]*) echo "ERROR: --max-size must be a non-negative integer" >&2; exit 2 ;; esac
case "$JPEG_QUALITY" in ''|*[!0-9]*) echo "ERROR: --jpeg-quality must be an integer 1-100" >&2; exit 2 ;; esac
if (( JPEG_QUALITY < 1 || JPEG_QUALITY > 100 )); then
  echo "ERROR: --jpeg-quality must be 1-100" >&2; exit 2
fi

if [[ "$MODE" != "standard" && "$ALLOW_EXTENSIONS" != "1" ]]; then
  echo "ERROR: --mode $MODE adds KHR_texture_basisu (KTX2). Cocos Creator 3.8.8 cannot read it (verified 2026-12-25)." >&2
  echo "       Use --mode standard for Cocos 3.8.x. If the target runtime is verified to support KTX2, re-run with --allow-extensions." >&2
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
# --- cocos-3.8.8 compatibility gate (standard mode only; KTX2 needs --allow-extensions)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

profile_check() {
  # $1 = glb; 0 = compatible, 3 = issues on stdout, 2 = unreadable/bad args
  local file="$1" msg rc=0
  msg="$("$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$file" --profile cocos-3.8.8 --strict-profile --quiet 2>&1 >/dev/null)" || rc=$?
  if [[ $rc -eq 3 ]]; then
    msg="${msg#PROFILE CHECK FAILED \[cocos-3.8.8\]: }"
    printf '%s\n' "$msg"
  fi
  return $rc
}

if [[ "$MODE" == "standard" && "$ALLOW_EXTENSIONS" != "1" ]]; then
  command -v "$PYTHON_BIN" >/dev/null 2>&1 || {
    echo "ERROR: Python 3 is required for the cocos-3.8.8 profile gate." >&2
    echo "       Install Python 3.8+, or pass --allow-extensions (skips the gate)." >&2
    exit 1
  }
  PROFILE_RC=0
  PROFILE_ISSUES="$(profile_check "$IN")" || PROFILE_RC=$?
  if [[ $PROFILE_RC -eq 3 ]]; then
    echo "ERROR: input GLB is not Cocos Creator 3.8.8 compatible:" >&2
    printf '%s\n' "$PROFILE_ISSUES" >&2
    echo "       Run ./gltf/normalize_glb.sh \"$IN\" <fixed.glb> first, or pass --allow-extensions if the extensions are intentional." >&2
    exit 2
  elif [[ $PROFILE_RC -ne 0 ]]; then
    echo "ERROR: cannot parse input GLB: $IN" >&2
    exit 2
  fi
fi

command -v gltf-transform >/dev/null 2>&1 || {
  echo "ERROR: gltf-transform not found. Install with: npm install -g @gltf-transform/cli" >&2
  exit 1
}
if [[ "$MODE" != "standard" ]]; then
  command -v ktx >/dev/null 2>&1 || {
    echo "ERROR: KTX-Software CLI 'ktx' not found. gltf-transform (4.5.x) requires KTX-Software >= 4.4 ('ktx create')." >&2
    echo "       Legacy 'toktx' alone is not used by gltf-transform; see gltf/KTX_CLI_COMPAT.md." >&2
    exit 1
  }
fi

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
resize_pass() {
  if [[ "$MAX_SIZE" != "0" ]]; then
    make_step
    local args=(resize "$CUR" "$LAST_STEP" --width "$MAX_SIZE" --height "$MAX_SIZE")
    if [[ -n "$PATTERN" ]]; then
      args+=(--pattern "$PATTERN")
    fi
    run_tf "${args[@]}"
    CUR="$LAST_STEP"
  fi
}

# ---------------------------------------------------------------------------
# standard mode: extension-free PNG/JPEG output (Cocos 3.8.8 safe)
# ---------------------------------------------------------------------------
if [[ "$MODE" == "standard" ]]; then
  # Pre-check: JPEG drops the alpha channel. BaseColor may only become JPEG when
  # NO material uses MASK/BLEND alphaMode; Emissive is alpha-free by spec.
  PRECHECK="BLOCKED precheck-failed"
  if command -v "$PYTHON_BIN" >/dev/null 2>&1; then
    PRECHECK="$("$PYTHON_BIN" - "$CUR" <<'PY' 2>/dev/null || echo "BLOCKED precheck-failed"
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
    print("BLOCKED no-json")
    sys.exit(0)
used = []
for i, m in enumerate(doc.get("materials") or []):
    mode = m.get("alphaMode", "OPAQUE")
    if mode in ("MASK", "BLEND"):
        used.append("%s[%d](%s)" % (m.get("name") or "material", i, mode))
if used:
    print("BLOCKED " + ",".join(used))
else:
    print("SAFE")
PY
)"
  fi
  if [[ "$PRECHECK" == SAFE* ]]; then
    JPEG_SLOTS="{baseColorTexture,emissiveTexture}"
  else
    JPEG_SLOTS="emissiveTexture"
    echo "WARN: alpha mode in use -> ${PRECHECK#BLOCKED }. BaseColor stays PNG; only Emissive is converted to JPEG."
  fi

  resize_pass

  if [[ "$PRECHECK" == SAFE* || "$MAX_SIZE" != "0" ]]; then
    make_step
    args=(jpeg "$CUR" "$LAST_STEP" --formats png --slots "$JPEG_SLOTS" --quality "$JPEG_QUALITY")
    if [[ -n "$PATTERN" ]]; then
      args+=(--pattern "$PATTERN")
    fi
    run_tf "${args[@]}"
    if [[ -f "$LAST_STEP" ]]; then
      CUR="$LAST_STEP"
    else
      echo "NOTE: no matching PNG texture for JPEG conversion; skipped." >&2
    fi
  fi

  if [[ "$CUR" == "$IN" ]]; then
    # nothing applicable: emit an unchanged copy so callers still get <output>
    cp -f "$IN" "$OUT"
    if [[ "$PRECHECK" == SAFE* ]]; then
      echo "Wrote $OUT (unchanged: no PNG textures matched BaseColor/Emissive, resize disabled)"
    else
      echo "Wrote $OUT (unchanged: BaseColor kept PNG because alpha is in use, no Emissive PNG, resize disabled)"
    fi
  else
    mv -f "$CUR" "$OUT"
  fi
  trap - EXIT
  cleanup
  # gltf-transform drops textures[].name; restore names from the source GLB.
  if [[ -n "$PYTHON_BIN" ]] && command -v "$PYTHON_BIN" >/dev/null 2>&1; then
    "$PYTHON_BIN" "$SCRIPT_DIR/restore_texture_names.py" "$IN" "$OUT" >/dev/null 2>&1 \
      || echo "WARN: could not restore texture names (non-fatal)." >&2
  fi

  if [[ "$ALLOW_EXTENSIONS" != "1" ]]; then
    PROFILE_RC=0
    PROFILE_ISSUES="$(profile_check "$OUT")" || PROFILE_RC=$?
    if [[ $PROFILE_RC -eq 3 ]]; then
      echo "ERROR: output GLB fails the cocos-3.8.8 profile check:" >&2
      printf '%s\n' "$PROFILE_ISSUES" >&2
      echo "       Output kept at $OUT for diagnosis; normalize the source first or pass --allow-extensions." >&2
      exit 1
    elif [[ $PROFILE_RC -ne 0 ]]; then
      echo "ERROR: cannot inspect output GLB: $OUT" >&2
      exit 1
    fi
  fi

  echo "Wrote $OUT"
  if [[ "$ALLOW_EXTENSIONS" != "1" ]]; then
    echo "NOTE: standard mode keeps PNG/JPEG only; adds no glTF extensions; output passed the cocos-3.8.8 profile check."
  else
    echo "NOTE: standard mode keeps PNG/JPEG only; adds no glTF extensions; profile gate skipped (--allow-extensions)."
  fi
  echo "NOTE: Normal/ORM stay PNG (do not JPEG-compress data textures). JPEG reduces download size, not GPU memory; 2048^2 RGBA decodes to ~16 MiB."
  exit 0
fi

# ---------------------------------------------------------------------------
# KTX2 modes (mixed / etc1s / uastc) - require --allow-extensions
# ---------------------------------------------------------------------------
resize_pass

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
if [[ -n "$PYTHON_BIN" ]] && command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  "$PYTHON_BIN" "$SCRIPT_DIR/restore_texture_names.py" "$IN" "$OUT" >/dev/null 2>&1 \
    || echo "WARN: could not restore texture names (non-fatal)." >&2
fi

echo "Wrote $OUT"
echo "NOTE: KHR_texture_basisu is now used; the target runtime must support KTX2/Basis transcoding."
echo "NOTE: Cocos Creator 3.8.8 does NOT support KHR_texture_basisu: embedded KTX2 images fail to import ('Unknown image type') and standalone .ktx2 is only a generic cc.Asset (verified 2026-12-25). For Cocos, use --mode standard and let the engine compress textures at build time."
echo "NOTE: KTX2 containers do not by themselves reduce GPU memory; runtime transcoding decides the GPU format."
echo "TIP: run ./validate_glb.sh \"$OUT\" --profile cocos-3.8.8 and check the model in the target runtime; see gltf/GLB_OPTIMIZATION.md section 2.5."
