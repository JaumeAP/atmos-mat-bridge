#!/bin/sh
# Copyright © 2026 Jaume Puig. Licensed under the GNU General Public License v3.0; see LICENSE.
#
# Tests of the portable C code. Needs only a C compiler; runs on macOS and Linux.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
${CC:-cc} -std=c11 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -ISources/CTrueHD/include \
  Tests/formats_test.c Sources/CTrueHD/formats.c -lm -o "$tmp/formats_test"
"$tmp/formats_test"
