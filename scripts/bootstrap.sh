#!/usr/bin/env bash
# One-shot setup on a Mac: tools, secrets, depth model, Xcode project.
#   scripts/bootstrap.sh            # then: open ios/Demotape.xcodeproj
#   SKIP_MODEL=1 scripts/bootstrap.sh   # skip the ~50 MB model download
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SECRETS="$ROOT/ios/Config/Secrets.xcconfig"
PLIST="$ROOT/ios/Demotape/GoogleService-Info.plist"

# 1. XcodeGen
if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    echo "installing xcodegen via Homebrew"
    brew install xcodegen
  else
    echo "xcodegen not found and Homebrew is not installed." >&2
    echo "Install Homebrew (https://brew.sh) or XcodeGen (https://github.com/yonaskolb/XcodeGen) first." >&2
    exit 1
  fi
fi

# 2. Secrets (ARCore API key) + GoogleService-Info.plist from the legacy Unity commit.
if [[ ! -f "$SECRETS" || ! -f "$PLIST" ]]; then
  "$ROOT/scripts/import_legacy_keys.sh" || true
fi
if [[ ! -f "$SECRETS" ]]; then
  echo "warning: $SECRETS is missing — copy ios/Config/Secrets.example.xcconfig and set ARCORE_API_KEY." >&2
fi
if [[ ! -f "$PLIST" ]]; then
  echo "warning: $PLIST is missing — the app will run in offline mode (no Firestore)." >&2
  echo "         (after adding it later, re-run this script or 'cd ios && xcodegen generate')" >&2
fi

# 3. Depth model (optional)
if [[ "${SKIP_MODEL:-0}" != "1" ]]; then
  "$ROOT/scripts/fetch_depth_model.sh" || echo "warning: depth model download failed — monocular depth will be disabled." >&2
fi

# 4. Xcode project
(cd "$ROOT/ios" && xcodegen generate)
echo "done. open $ROOT/ios/Demotape.xcodeproj"
