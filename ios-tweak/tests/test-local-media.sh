#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bin="$(mktemp -t ymc-local.XXXXXX)"
trap 'rm -f "$bin"' EXIT
xcrun --sdk macosx clang -fobjc-arc -Wall -Wextra -framework Foundation -framework AVFoundation ../YMCLocalMedia.m test_local_media.m -o "$bin"
"$bin"
