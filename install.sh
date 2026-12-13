#!/bin/bash
# Downloads the Steward source, builds it and installs it to ~/Applications.
#   curl -fsSL https://raw.githubusercontent.com/yukiyuriweb/steward/main/install.sh | bash
set -euo pipefail

REPO=yukiyuriweb/steward
BRANCH=${STEWARD_BRANCH:-main}

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Steward runs on macOS only." >&2
  exit 1
fi

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Steward requires a Mac with Apple Silicon." >&2
  exit 1
fi

major=$(sw_vers -productVersion | cut -d. -f1)
if (( major < 26 )); then
  echo "Steward needs macOS 26 or later (this Mac runs $(sw_vers -productVersion))." >&2
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift was not found. Install the Xcode Command Line Tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

# Package.swift uses swift-tools-version 6.2.
# Show swift's own error if it can't run (for example, the Xcode license isn't accepted).
if ! swift_out=$(xcrun swift --version 2>&1); then
  echo "$swift_out" >&2
  exit 1
fi
swift_version=$(sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1 \2/p' <<<"$swift_out" | head -1)
read -r swift_major swift_minor <<<"${swift_version:-0 0}"
if (( swift_major < 6 || (swift_major == 6 && swift_minor < 2) )); then
  echo "Steward needs Swift 6.2 or later (found ${swift_major}.${swift_minor}). Update the Xcode Command Line Tools in Software Update." >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Downloading $REPO ($BRANCH)..."
curl -fsSL "https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz" | tar -xz -C "$work" --strip-components 1

echo "Building..."
"$work/build.sh" --install
