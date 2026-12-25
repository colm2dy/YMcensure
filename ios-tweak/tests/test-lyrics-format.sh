#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bin="$(mktemp -t ymc-lyrics.XXXXXX)"
trap 'rm -f "$bin"' EXIT
xcrun --sdk macosx clang -fobjc-arc -Wall -Wextra -framework Foundation test_lyrics_format.m -o "$bin"
"$bin"
