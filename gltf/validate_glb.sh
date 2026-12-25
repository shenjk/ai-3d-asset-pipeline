#!/usr/bin/env bash
set -euo pipefail
IN="${1:?input.glb required}"
if command -v gltf-transform >/dev/null 2>&1; then
  gltf-transform inspect "$IN"
else
  echo "gltf-transform CLI not found; install @gltf-transform/cli"
  exit 1
fi
if command -v gltf_validator >/dev/null 2>&1; then
  gltf_validator "$IN"
else
  echo "Khronos glTF Validator CLI not found; structural inspection completed only."
fi
