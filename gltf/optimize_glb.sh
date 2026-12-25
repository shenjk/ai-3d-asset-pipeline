#!/usr/bin/env bash
set -euo pipefail

# Quick optimizer for an existing GLB (no Blender source required).
# Composes optional passes; the default targets Cocos Creator 3.8.x and adds
# NO glTF extensions:
#
#   default (profile cocos-3.8.8)  prune unused resources + dedup
#   --tier hero|mid-prop|clutter cleanup + weld + standard simplify/reorder +
#                                  standard texture resize/JPEG policy
#   --geometry standard            gltf-transform reorder (optional --weld /
#                                  --simplify); extension-free
#   --geometry quantize|meshopt    gltfpack; adds KHR_mesh_quantization
#                                  (+ EXT_meshopt_compression) - needs
#                                  --allow-extensions under cocos-3.8.8
#   --textures standard            resize + JPEG for opaque BaseColor/Emissive;
#                                  Normal/ORM stay PNG; extension-free
#   --textures mixed|etc1s|uastc   KTX2 (KHR_texture_basisu) - needs
#                                  --allow-extensions under cocos-3.8.8
#
# The source GLB is never overwritten (input == output is rejected).
#
# Usage:
#   ./optimize_glb.sh <input.glb> <output.glb> [options]
#
# Options:
#   --profile cocos-3.8.8|open    default: cocos-3.8.8 (blocks extension-adding
#                                 modes unless --allow-extensions is given, and
#                                 rejects inputs/outputs that fail the profile
#                                 check; open implies --allow-extensions)
#   --geometry cleanup|none|standard|quantize|meshopt   default: cleanup
#   --textures none|standard|mixed|etc1s|uastc          default: none
#   --tier hero|mid-prop|clutter  one-pass Cocos-safe preset; lossy
#   --dry-run                     print the resolved plan without writing files
#   --weld                        geometry standard: weld identical vertices
#   --simplify <ratio>            Lossy simplification (standard or quantize/meshopt)
#   --max-error <fraction>        Simplification error limit
#                                 (standard default 0.001 of mesh radius;
#                                  gltfpack default 0.01 of mesh extent)
#   --lock-border                 Lock borders during simplification
#   --max-size <px>               Resize PNG/JPEG textures (0 = keep)
#   --jpeg-quality <1-100>        textures standard JPEG quality (default 88)
#   --quality <1-255>             ETC1S quality (default 255)
#   --clevel <0-5>                ETC1S level (default 5)
#   --uastc-level <0-4>           UASTC level (default 3)
#   --zstd <1-22>                 UASTC zstd level (default 18)
#   --allow-extensions            Permit extension-adding modes
#   --report-dir <dir>            Write inspect JSON before/after
#   --force                       Overwrite existing output
#   -h, --help                    Show this help

usage() {
  cat <<'EOF'
Usage: ./optimize_glb.sh <input.glb> <output.glb> [options]

Default (profile cocos-3.8.8, no flags): lossless cleanup only - prune
unreferenced data + dedup. No glTF extensions, hierarchy and named empty
pivots are kept; output imports in Cocos Creator 3.8.8.

  --profile cocos-3.8.8|open            default cocos-3.8.8 (open = allow extensions)
  --geometry cleanup|none|standard|quantize|meshopt   default cleanup
  --textures none|standard|mixed|etc1s|uastc          default none
  --tier hero|mid-prop|clutter          lossy preset: hero .85/2048, mid .65/1024, clutter .45/512
  --dry-run                             print the resolved steps without writing files
  --weld                  geometry standard: weld identical vertices
  --simplify <ratio>      lossy simplification (needs --geometry standard|quantize|meshopt)
  --max-error <fraction>  simplification error limit
  --lock-border           lock borders during simplification
  --max-size <px>         resize PNG/JPEG textures (0 = keep)
  --jpeg-quality <1-100>  JPEG quality for BaseColor/Emissive (standard textures, default 88)
  --quality/--clevel/--uastc-level/--zstd   KTX2 encoder tuning (255 / 5 / 3 / 18)
  --allow-extensions      allow KHR_mesh_quantization / EXT_meshopt_compression / KHR_texture_basisu
  --report-dir <dir>      inspect reports before/after
  --force                 overwrite existing output
  -h, --help              Show this help

Examples:
  ./optimize_glb.sh tank.glb tank_clean.glb
  ./optimize_glb.sh tank.glb tank_hero.glb --tier hero --report-dir reports
  ./optimize_glb.sh cover.glb cover_mid.glb --tier mid-prop --simplify 0.8
  ./optimize_glb.sh debris.glb debris_small.glb --tier clutter --dry-run
  ./optimize_glb.sh tank.glb tank_std.glb --geometry standard --textures standard
  ./optimize_glb.sh tank.glb tank_std.glb --geometry standard --simplify 0.5 --lock-border
  ./optimize_glb.sh tank.glb tank_ktx2.glb --textures mixed --max-size 1024 --allow-extensions
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

IN="$1"
OUT="$2"
shift 2

PROFILE="cocos-3.8.8"
GEOMETRY="cleanup"
TEXTURES="none"
TIER=""
DRY_RUN=0
GEOMETRY_EXPLICIT=0
TEXTURES_EXPLICIT=0
MAX_SIZE_EXPLICIT=0
WELD=0
SIMPLIFY=""
MAX_ERROR=""
LOCK_BORDER=0
MAX_SIZE=0
JPEG_QUALITY=88
QUALITY=255
CLEVEL=5
UASTC_LEVEL=3
ZSTD=18
ALLOW_EXTENSIONS="${ALLOW_EXTENSIONS:-0}"
REPORT_DIR=""
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE="${2:?--profile requires a value}"; shift 2 ;;
    --geometry) GEOMETRY="${2:?--geometry requires a value}"; GEOMETRY_EXPLICIT=1; shift 2 ;;
    --textures) TEXTURES="${2:?--textures requires a value}"; TEXTURES_EXPLICIT=1; shift 2 ;;
    --tier) TIER="${2:?--tier requires a value}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --weld) WELD=1; shift ;;
    --simplify) SIMPLIFY="${2:?--simplify requires a value}"; shift 2 ;;
    --max-error) MAX_ERROR="${2:?--max-error requires a value}"; shift 2 ;;
    --lock-border) LOCK_BORDER=1; shift ;;
    --max-size) MAX_SIZE="${2:?--max-size requires a value}"; MAX_SIZE_EXPLICIT=1; shift 2 ;;
    --jpeg-quality) JPEG_QUALITY="${2:?--jpeg-quality requires a value}"; shift 2 ;;
    --quality) QUALITY="${2:?--quality requires a value}"; shift 2 ;;
    --clevel) CLEVEL="${2:?--clevel requires a value}"; shift 2 ;;
    --uastc-level) UASTC_LEVEL="${2:?--uastc-level requires a value}"; shift 2 ;;
    --zstd) ZSTD="${2:?--zstd requires a value}"; shift 2 ;;
    --allow-extensions) ALLOW_EXTENSIONS=1; shift ;;
    --report-dir) REPORT_DIR="${2:?--report-dir requires a value}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$PROFILE" in cocos-3.8.8|open) ;; *)
  echo "ERROR: --profile must be cocos-3.8.8 or open" >&2; exit 2 ;; esac
if [[ "$PROFILE" == "open" ]]; then
  ALLOW_EXTENSIONS=1
fi
case "$GEOMETRY" in cleanup|none|standard|quantize|meshopt) ;; *)
  echo "ERROR: --geometry must be cleanup, none, standard, quantize or meshopt" >&2; exit 2 ;; esac
case "$TEXTURES" in none|standard|mixed|etc1s|uastc) ;; *)
  echo "ERROR: --textures must be none, standard, mixed, etc1s or uastc" >&2; exit 2 ;; esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON:-}"
if [[ -z "$PYTHON_BIN" ]]; then
  if command -v python3 >/dev/null 2>&1; then PYTHON_BIN="python3"; else PYTHON_BIN="python"; fi
fi

if [[ -n "$TIER" ]]; then
  case "$TIER" in hero|mid-prop|clutter) ;; *)
    echo "ERROR: --tier must be hero, mid-prop or clutter" >&2; exit 2 ;; esac
  if [[ "$PROFILE" != "cocos-3.8.8" || "$ALLOW_EXTENSIONS" == "1" ]]; then
    echo "ERROR: --tier always uses the cocos-3.8.8 extension-free profile." >&2
    echo "       Omit --profile open and --allow-extensions for tiered optimization." >&2
    exit 2
  fi
  if [[ $GEOMETRY_EXPLICIT -eq 1 && "$GEOMETRY" != "standard" ]]; then
    echo "ERROR: --tier cannot be combined with --geometry $GEOMETRY; tier mode uses standard geometry." >&2
    exit 2
  fi
  case "$TEXTURES" in
    standard|none) ;;
    *) echo "ERROR: --tier cannot be combined with KTX2 texture mode '$TEXTURES'." >&2; exit 2 ;;
  esac
  command -v "$PYTHON_BIN" >/dev/null 2>&1 || {
    echo "ERROR: Python 3 is required to read optimization tier presets." >&2
    exit 1
  }
  TIER_DATA="$("$PYTHON_BIN" - "$SCRIPT_DIR/../config/glb_optimization_profiles.json" "$TIER" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as stream:
    profile = json.load(stream)
tier = profile.get("optimization_tiers", {}).get(sys.argv[2])
if not isinstance(tier, dict):
    raise SystemExit("tier preset is missing")
ratio = float(tier["simplify_ratio"])
max_size = int(tier["max_size"])
if not (0.0 < ratio < 1.0) or max_size < 1:
    raise SystemExit("tier preset has invalid values")
print("%s|%d" % (ratio, max_size))
PY
)" || {
    echo "ERROR: cannot load tier '$TIER' from config/glb_optimization_profiles.json." >&2
    exit 2
  }
  IFS='|' read -r TIER_SIMPLIFY TIER_MAX_SIZE <<< "$TIER_DATA"
  GEOMETRY="standard"
  if [[ $TEXTURES_EXPLICIT -eq 0 ]]; then TEXTURES="standard"; fi
  WELD=1
  if [[ -z "$SIMPLIFY" ]]; then SIMPLIFY="$TIER_SIMPLIFY"; fi
  if [[ $MAX_SIZE_EXPLICIT -eq 0 ]]; then MAX_SIZE="$TIER_MAX_SIZE"; fi
fi

EXT_GEOM=0
[[ "$GEOMETRY" == "quantize" || "$GEOMETRY" == "meshopt" ]] && EXT_GEOM=1
EXT_TEX=0
[[ "$TEXTURES" == "mixed" || "$TEXTURES" == "etc1s" || "$TEXTURES" == "uastc" ]] && EXT_TEX=1

if [[ "$PROFILE" == "cocos-3.8.8" && "$ALLOW_EXTENSIONS" != "1" ]]; then
  if [[ $EXT_GEOM -eq 1 || $EXT_TEX -eq 1 ]]; then
    echo "ERROR: profile cocos-3.8.8 forbids extension-adding outputs (requested geometry=$GEOMETRY textures=$TEXTURES)." >&2
    echo "       Cocos Creator 3.8.8 does not support KHR_mesh_quantization / EXT_meshopt_compression / KHR_texture_basisu (verified 2026-12-25)." >&2
    echo "       Use --geometry standard / --textures standard, or pass --allow-extensions (or --profile open) for a runtime verified to support them." >&2
    exit 2
  fi
fi

if [[ -n "$SIMPLIFY" && ( "$GEOMETRY" == "cleanup" || "$GEOMETRY" == "none" ) ]]; then
  echo "ERROR: --simplify requires --geometry standard (extension-free) or quantize/meshopt." >&2
  echo "       For per-file LOD copies use gltf/generate_lod.py instead." >&2
  exit 2
fi
if [[ $WELD -eq 1 && "$GEOMETRY" != "standard" ]]; then
  echo "ERROR: --weld requires --geometry standard." >&2
  exit 2
fi
if [[ "$GEOMETRY" == "none" && "$TEXTURES" == "none" && -z "$SIMPLIFY" ]]; then
  echo "ERROR: nothing to do (both --geometry and --textures are none)." >&2
  exit 2
fi

if [[ "$TEXTURES" != "none" ]]; then
  case "$MAX_SIZE" in ''|*[!0-9]*) echo "ERROR: --max-size must be a non-negative integer" >&2; exit 2 ;; esac
  case "$JPEG_QUALITY" in ''|*[!0-9]*) echo "ERROR: --jpeg-quality must be an integer 1-100" >&2; exit 2 ;; esac
  if (( JPEG_QUALITY < 1 || JPEG_QUALITY > 100 )); then
    echo "ERROR: --jpeg-quality must be 1-100" >&2
    exit 2
  fi
fi

[[ -f "$IN" ]] || { echo "ERROR: input not found: $IN" >&2; exit 1; }
if [[ "$IN" -ef "$OUT" ]]; then
  echo "ERROR: input and output are the same file; never overwrite the source GLB." >&2
  exit 1
fi
if [[ -e "$OUT" && $FORCE -ne 1 && $DRY_RUN -ne 1 ]]; then
  echo "ERROR: output exists: $OUT (use --force to overwrite)" >&2
  exit 1
fi

if [[ $DRY_RUN -eq 1 ]]; then
  echo "DRY RUN: $IN -> $OUT"
  echo "profile=$PROFILE geometry=$GEOMETRY textures=$TEXTURES weld=$WELD simplify=${SIMPLIFY:-none} max_error=${MAX_ERROR:-default} max_size=$MAX_SIZE jpeg_quality=$JPEG_QUALITY lock_border=$LOCK_BORDER"
  if [[ -n "$TIER" ]]; then
    TIER_STEPS="prune -> dedup -> weld -> simplify -> reorder"
    if [[ "$TEXTURES" != "none" ]]; then
      TIER_STEPS+=" -> standard textures"
    fi
    TIER_STEPS+=" -> validate cocos-3.8.8"
    echo "tier=$TIER steps=$TIER_STEPS"
  else
    echo "steps follow the selected geometry/texture modes; no files will be written."
  fi
  exit 0
fi

# --- cocos-3.8.8 compatibility gate (skipped with --allow-extensions / --profile open)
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

if [[ "$PROFILE" == "cocos-3.8.8" && "$ALLOW_EXTENSIONS" != "1" ]]; then
  command -v "$PYTHON_BIN" >/dev/null 2>&1 || {
    echo "ERROR: Python 3 is required for the cocos-3.8.8 profile gate." >&2
    echo "       Install Python 3.8+, or pass --profile open / --allow-extensions (skips the gate)." >&2
    exit 1
  }
  PROFILE_RC=0
  PROFILE_ISSUES="$(profile_check "$IN")" || PROFILE_RC=$?
  if [[ $PROFILE_RC -eq 3 ]]; then
    echo "ERROR: input GLB is not Cocos Creator 3.8.8 compatible:" >&2
    printf '%s\n' "$PROFILE_ISSUES" >&2
    echo "       Run ./gltf/normalize_glb.sh \"$IN\" <fixed.glb> first, or pass --allow-extensions / --profile open." >&2
    exit 2
  elif [[ $PROFILE_RC -ne 0 ]]; then
    echo "ERROR: cannot parse input GLB: $IN" >&2
    exit 2
  fi
fi

# --- tool availability ------------------------------------------------------
NEED_TF=0
[[ "$GEOMETRY" == "cleanup" || "$GEOMETRY" == "standard" ]] && NEED_TF=1
[[ "$TEXTURES" != "none" ]] && NEED_TF=1
if [[ $NEED_TF -eq 1 ]]; then
  command -v gltf-transform >/dev/null 2>&1 || {
    echo "ERROR: gltf-transform not found. Install with: npm install -g @gltf-transform/cli" >&2; exit 1; }
fi
if [[ $EXT_GEOM -eq 1 ]]; then
  command -v gltfpack >/dev/null 2>&1 || {
    echo "ERROR: gltfpack not found. Install meshoptimizer gltfpack (native build)." >&2; exit 1; }
fi
if [[ $EXT_TEX -eq 1 ]]; then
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
  if [[ -n "$TIER" ]]; then
    "$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$IN" --profile "$PROFILE" --output "$REPORT_DIR/${STEM}_before.json" --quiet
  else
    "$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$IN" --output "$REPORT_DIR/${STEM}_before.json" --quiet
  fi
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
  if [[ $WELD -eq 1 ]]; then
    args+=(--weld)
  fi
  if [[ -n "$SIMPLIFY" ]]; then
    args+=(--simplify "$SIMPLIFY")
    if [[ $LOCK_BORDER -eq 1 ]]; then
      args+=(--lock-border)
    fi
  fi
  if [[ -n "$MAX_ERROR" ]]; then
    args+=(--max-error "$MAX_ERROR")
  fi
  if [[ "$ALLOW_EXTENSIONS" == "1" ]]; then
    args+=(--allow-extensions)
  fi
  "$SCRIPT_DIR/optimize_geometry.sh" "$CUR" "$out" "${args[@]}"
  CUR="$out"
}

step_textures() {
  next_tmp; local out="$LAST_TMP"
  local args=(--mode "$TEXTURES" --max-size "$MAX_SIZE" --jpeg-quality "$JPEG_QUALITY"
              --quality "$QUALITY" --clevel "$CLEVEL"
              --uastc-level "$UASTC_LEVEL" --zstd "$ZSTD")
  if [[ "$ALLOW_EXTENSIONS" == "1" ]]; then
    args+=(--allow-extensions)
  fi
  "$SCRIPT_DIR/optimize_textures.sh" "$CUR" "$out" "${args[@]}"
  CUR="$out"
}

if [[ -n "$TIER" ]]; then
  step_cleanup
  step_geometry
  if [[ "$TEXTURES" != "none" ]]; then
    step_textures
  fi
else
  case "$GEOMETRY" in
    cleanup) step_cleanup ;;
    standard|quantize|meshopt) step_geometry ;;
    none) ;;
  esac
  if [[ "$TEXTURES" != "none" ]]; then
    step_textures
  fi
fi

if [[ "$CUR" == "$IN" ]]; then
  echo "ERROR: no operation was applied; nothing written." >&2
  exit 2
fi
mv -f "$CUR" "$OUT"
trap - EXIT
cleanup
if [[ -n "$PYTHON_BIN" ]] && command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  "$PYTHON_BIN" "$SCRIPT_DIR/restore_texture_names.py" "$IN" "$OUT" >/dev/null 2>&1 \
    || echo "WARN: could not restore texture names (non-fatal)." >&2
fi

if [[ "$PROFILE" == "cocos-3.8.8" && "$ALLOW_EXTENSIONS" != "1" ]]; then
  PROFILE_RC=0
  PROFILE_ISSUES="$(profile_check "$OUT")" || PROFILE_RC=$?
  if [[ $PROFILE_RC -eq 3 ]]; then
    echo "ERROR: output GLB fails the cocos-3.8.8 profile check:" >&2
    printf '%s\n' "$PROFILE_ISSUES" >&2
    echo "       Output kept at $OUT for diagnosis; normalize the source first or use standard modes." >&2
    exit 1
  elif [[ $PROFILE_RC -ne 0 ]]; then
    echo "ERROR: cannot inspect output GLB: $OUT" >&2
    exit 1
  fi
fi

if [[ -n "$TIER" ]]; then
  if ! "$SCRIPT_DIR/validate_glb.sh" "$OUT" --profile cocos-3.8.8; then
    echo "ERROR: tier output failed the Cocos Creator 3.8.8 validation; output kept at $OUT for diagnosis." >&2
    exit 1
  fi
fi

if [[ -n "$REPORT_DIR" ]]; then
  if [[ "$PROFILE" == "open" ]]; then REPORT_PROFILE="none"; else REPORT_PROFILE="$PROFILE"; fi
  "$PYTHON_BIN" "$SCRIPT_DIR/inspect_glb.py" "$OUT" --profile "$REPORT_PROFILE" --output "$REPORT_DIR/${STEM}_after.json" --quiet
  echo "Reports: $REPORT_DIR/${STEM}_before.json , $REPORT_DIR/${STEM}_after.json"
fi

echo "Wrote $OUT"
case "$GEOMETRY" in
  meshopt) echo "NOTE: geometry uses EXT_meshopt_compression + KHR_mesh_quantization. Cocos Creator 3.8.8 FAILS to import this GLB (verified 2026-12-25); use only with a runtime verified to support both." ;;
  quantize) echo "NOTE: geometry uses KHR_mesh_quantization. Cocos Creator 3.8.8 reports it as unsupported (verified 2026-12-25); use only with a runtime verified to support it." ;;
esac
if [[ $EXT_TEX -eq 1 ]]; then
  echo "NOTE: textures use KHR_texture_basisu. Cocos Creator 3.8.8 does NOT decode embedded KTX2 images (verified 2026-12-25); for Cocos use --textures standard and let the engine compress textures at build time."
fi
if [[ "$PROFILE" == "cocos-3.8.8" ]]; then
  echo "NEXT: ./validate_glb.sh \"$OUT\" --profile cocos-3.8.8"
else
  echo "NEXT: ./validate_glb.sh \"$OUT\" --profile none"
fi
