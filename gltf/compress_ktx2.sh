#!/usr/bin/env bash
set -euo pipefail

# Compress a PNG/EXR image into a KTX2 file for glTF KHR_texture_basisu.
# Works with KTX-Software 5.x (`ktx create`) and legacy 4.x (`toktx`).
#
# Usage:
#   ./compress_ktx2.sh <input> <output.ktx2> [etc1s|uastc] [options...] [-- <extra args>]
#
# Options:
#   --format <VkFormat>  KTX format enum for the new CLI. Defaults:
#                          etc1s -> R8G8B8A8_SRGB   (color maps)
#                          uastc -> R8G8B8A8_UNORM  (linear data, normal/ORM maps)
#                        Also decides the default --assign-tf / --assign-primaries
#                        (SRGB -> srgb/bt709, anything else -> linear/none).
#                        Ignored by legacy `toktx` (it infers the format).
#   --modern             Force `ktx create` (KTX-Software >= 4.3 / 5.x)
#   --legacy             Force `toktx` (KTX-Software <= 4.x)
#   -h, --help           Show this help
#
# Environment:
#   KTX_FORMAT           Same as --format
#   KTX_NO_VALIDATE=1    Skip post-create `ktx validate --gltf-basisu`
#
# Extra args after `--` are passed verbatim before the file operands.
# NOTE: their names differ between CLIs, e.g. `--zstd 18` (ktx create) vs `--zcmp 18` (toktx).
#       `--zstd`/`--zlib` must NOT be combined with basis-lz.

usage() {
  cat <<'EOF'
Usage: ./compress_ktx2.sh <input> <output.ktx2> [etc1s|uastc] [options...] [-- <extra args>]

  etc1s  ETC1S / BasisLZ. Smaller files; color maps. sRGB output by default.
  uastc  UASTC LDR 4x4. Higher quality; normal maps / linear data. Linear by default.

Options:
  --format <VkFormat>  Override KTX format for the ktx create path.
                       Default: etc1s -> R8G8B8A8_SRGB, uastc -> R8G8B8A8_UNORM
  --modern             Force `ktx create` (KTX-Software >= 4.3 / 5.x)
  --legacy             Force `toktx` (KTX-Software <= 4.x)
  -h, --help           Show this help

Examples:
  ./compress_ktx2.sh albedo.png albedo.ktx2 etc1s
  ./compress_ktx2.sh normal.png normal.ktx2 uastc
  ./compress_ktx2.sh normal.png normal.ktx2 uastc --format R8G8B8_UNORM
  ./compress_ktx2.sh normal.png normal.ktx2 uastc -- --zstd 18
EOF
}

if [[ $# -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  usage
  exit 0
fi

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

IN="$1"
OUT="$2"
shift 2

[[ -f "$IN" ]] || { echo "ERROR: input image not found: $IN" >&2; exit 1; }

MODE="uastc"
if [[ $# -gt 0 && ( "$1" == "etc1s" || "$1" == "uastc" ) ]]; then
  MODE="$1"
  shift
fi

FORMAT="${KTX_FORMAT:-}"
FORCE=""
EXTRA=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --format)
      FORMAT="${2:?--format requires a value}"
      shift 2
      ;;
    --modern)
      FORCE="modern"
      shift
      ;;
    --legacy)
      FORCE="legacy"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      EXTRA+=("$@")
      break
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# --- Detect available KTX-Software CLI -------------------------------------
new_cli=0
has_uastc_ldr=0
if command -v ktx >/dev/null 2>&1; then
  ktx_create_help="$(ktx create --help 2>&1 || true)"
  case "$ktx_create_help" in
    *--encode*) new_cli=1 ;;
  esac
  # KTX-Software >= 5.0 renamed the UASTC LDR codec to `uastc-ldr-4x4`.
  # 4.3/4.4 only accept `uastc`; 5.x still accepts `uastc` as a deprecated alias.
  case "$ktx_create_help" in
    *uastc-ldr-4x4*) has_uastc_ldr=1 ;;
  esac
fi

legacy_cli=0
if command -v toktx >/dev/null 2>&1; then
  legacy_cli=1
fi

USE=""
case "$FORCE" in
  modern)
    if [[ $new_cli -ne 1 ]]; then
      echo "ERROR: --modern requested but 'ktx create' (KTX-Software >= 4.3) is not in PATH." >&2
      exit 1
    fi
    USE="modern"
    ;;
  legacy)
    if [[ $legacy_cli -ne 1 ]]; then
      echo "ERROR: --legacy requested but 'toktx' is not in PATH (removed in KTX-Software 5.0)." >&2
      exit 1
    fi
    USE="legacy"
    ;;
  *)
    if [[ $new_cli -eq 1 ]]; then
      USE="modern"
    elif [[ $legacy_cli -eq 1 ]]; then
      USE="legacy"
    else
      echo "ERROR: no KTX-Software CLI found. Install KTX-Software 5.x ('ktx') or 4.x ('toktx')." >&2
      exit 1
    fi
    ;;
esac

if [[ "$USE" == "modern" ]]; then
  # KTX-Software >= 4.3 / 5.x: `ktx create [options] <input>... <output>`
  # - output file is LAST (toktx had it first)
  # - --format is required; it also pins the transfer function (SRGB vs linear)
  # - --encode uastc-ldr-4x4 (5.x) / uastc (4.3-4.4, deprecated alias in 5.x)
  # - --uastc_quality -> --uastc-quality, --mipmap -> --generate-mipmap, --zcmp -> --zstd
  # - KHR_texture_basisu requires either BT709 + SRGB or UNSPECIFIED + LINEAR.
  #   KTX only derives primaries from the input file, so a UNORM format on an
  #   8-bit PNG otherwise ends up as BT709 + LINEAR and fails `ktx validate`.
  #   Pin both explicitly unless the caller overrides them in `-- <extra args>`.
  if [[ -z "$FORMAT" ]]; then
    case "$MODE" in
      etc1s) FORMAT="R8G8B8A8_SRGB" ;;
      uastc) FORMAT="R8G8B8A8_UNORM" ;;
    esac
  fi

  UASTC_CODEC="uastc-ldr-4x4"
  if [[ $has_uastc_ldr -ne 1 ]]; then
    UASTC_CODEC="uastc"
  fi

  case "$FORMAT" in
    *_SRGB*) assign_tf="srgb";    assign_prim="bt709" ;;
    *)       assign_tf="linear";  assign_prim="none"  ;;
  esac

  extra_has_assign_tf=0
  extra_has_assign_prim=0
  for a in "${EXTRA[@]:-}"; do
    case "$a" in
      --assign-tf|--assign-tf=*)             extra_has_assign_tf=1 ;;
      --assign-primaries|--assign-primaries=*) extra_has_assign_prim=1 ;;
    esac
  done

  CMD=(ktx create --format "$FORMAT")
  case "$MODE" in
    etc1s)
      CMD+=(--encode basis-lz --clevel 5 --qlevel 255 --generate-mipmap)
      ;;
    uastc)
      CMD+=(--encode "$UASTC_CODEC" --uastc-quality 3 --generate-mipmap)
      ;;
  esac
  if [[ $extra_has_assign_tf -eq 0 ]]; then
    CMD+=(--assign-tf "$assign_tf")
  fi
  if [[ $extra_has_assign_prim -eq 0 ]]; then
    CMD+=(--assign-primaries "$assign_prim")
  fi
  if [[ ${#EXTRA[@]} -gt 0 ]]; then
    CMD+=("${EXTRA[@]}")
  fi
  CMD+=("$IN" "$OUT")

  printf '> %s\n' "${CMD[*]}"
  "${CMD[@]}"

  if [[ "${KTX_NO_VALIDATE:-0}" != "1" ]] && command -v ktx >/dev/null 2>&1; then
    validate_help="$(ktx validate --help 2>&1 || true)"
    case "$validate_help" in
      *--gltf-basisu*)
        if ! ktx validate --gltf-basisu "$OUT"; then
          echo "WARN: 'ktx validate --gltf-basisu' failed. The file may violate KHR_texture_basisu constraints (dimensions/mip layout/color space)." >&2
        fi
        ;;
    esac
  fi
else
  echo "NOTE: legacy toktx in use. KTX-Software 5.0 removed toktx; migrate to 'ktx create'." >&2
  # toktx 4.x: `--genmipmap` generates the mip chain. `--mipmap` means the
  # inputs already are mip levels and fails with a single input image.
  # `--encode etc1s` is toktx's documented codec name for BasisLZ.
  CMD=(toktx --t2)
  case "$MODE" in
    etc1s)
      CMD+=(--encode etc1s --clevel 5 --qlevel 255 --genmipmap --assign_oetf srgb --assign_primaries bt709)
      ;;
    uastc)
      CMD+=(--encode uastc --uastc_quality 3 --genmipmap --assign_oetf linear --assign_primaries none)
      ;;
  esac
  if [[ ${#EXTRA[@]} -gt 0 ]]; then
    CMD+=("${EXTRA[@]}")
  fi
  CMD+=("$OUT" "$IN")

  printf '> %s\n' "${CMD[*]}"
  "${CMD[@]}"
fi

echo "Wrote $OUT"
echo "ETC1S is usually suitable for color maps; UASTC is often preferable for normal maps."
echo "Integrate KTX2 into glTF correctly; creating a .ktx2 file alone does not update GLB texture references."
