#!/usr/bin/env bash
# Runs every test script in this directory.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
status=0

for test_file in "$DIR"/*_test.sh; do
    [ -f "$test_file" ] || continue
    printf '\n== %s ==\n' "$(basename "$test_file")"
    if ! bash "$test_file"; then
        status=1
    fi
done

exit "$status"
