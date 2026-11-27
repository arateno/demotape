#!/usr/bin/env bash
# Downloads Apple's Core ML build of Depth Anything V2 Small (Float16, Apache-2.0)
#   https://huggingface.co/apple/coreml-depth-anything-v2-small
# into ios/Demotape/Resources/Models/ (git-ignored). That directory is a folder
# reference in ios/project.yml, so the package is bundled as-is on the next build
# (no project regeneration needed) and compiled on the device at first launch.
# The app builds and runs without it; monocular depth is then simply disabled.
#
# Usage: scripts/fetch_depth_model.sh [--force]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODEL="DepthAnythingV2SmallF16.mlpackage"
BASE_URL="https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/main/$MODEL"
DEST="$ROOT/ios/Demotape/Resources/Models/$MODEL"
FILES=(
  "Manifest.json"
  "Data/com.apple.CoreML/model.mlmodel"
  "Data/com.apple.CoreML/weights/weight.bin"
)
FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1

if ! command -v curl >/dev/null 2>&1; then
  echo "curl is required" >&2
  exit 1
fi

for f in "${FILES[@]}"; do
  out="$DEST/$f"
  if [[ -s "$out" && $FORCE == 0 ]]; then
    echo "keep existing $out"
    continue
  fi
  mkdir -p "$(dirname "$out")"
  echo "downloading $f"
  # Download to a temp file first so an interrupted transfer never leaves a
  # truncated model behind.
  curl --fail --location --retry 3 --retry-delay 2 --progress-bar \
       --output "$out.part" "$BASE_URL/$f"
  mv "$out.part" "$out"
done

echo "model ready: $DEST"
