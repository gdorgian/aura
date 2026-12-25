#!/bin/sh
# Prepares a fresh copy of Aura for Xcode: gets llama.cpp, then writes Strand.xcodeproj from project.yml.
# Run it again after a pull, or after you add or remove a file.
set -eu
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Install it with: brew install xcodegen" >&2; exit 1; }

Tools/bootstrap-nomic.sh

# The exercise pictures are licensed to Aura's releases and are not in this repository. An empty folder is enough:
# the app draws the body map where a picture is missing.
mkdir -p Vendor/ExerciseMedia/ExerciseMedia

xcodegen generate --quiet
echo "Ready. Open Strand.xcodeproj and choose the NOOPiOS scheme."
