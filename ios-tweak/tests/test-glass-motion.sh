#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bin="$(mktemp -t ymc-glass.XXXXXX)"
trap 'rm -f "$bin"' EXIT
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror test_glass_motion.c -lm -o "$bin"
"$bin"
