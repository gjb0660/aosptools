#!/bin/bash

set -euo pipefail

usage() {
    echo "Usage: $0 <Android.mk path>"
    echo "Emit parsed module stream in Android.bp-aligned terms."
}

die() {
    echo "error: $*" >&2
    exit 1
}

is_subdir() {
    local rel_path="$1"
    [[ "$rel_path" != ../* ]]
}

if [[ $# -ne 1 ]]; then
    usage
    exit 1
fi

[[ -n "${ANDROID_BUILD_TOP:-}" ]] || die "ANDROID_BUILD_TOP is not set"

ANDROID_ROOT=$(realpath "${ANDROID_BUILD_TOP}")
WORKSPACE=$(realpath --relative-to="$ANDROID_ROOT" "$(dirname "$0")")
MAKEFILE=$(realpath --relative-to="$ANDROID_ROOT" "$1")

cd "$ANDROID_ROOT"

is_subdir "$WORKSPACE" || die "script directory must be under ANDROID_ROOT: $ANDROID_ROOT"
is_subdir "$MAKEFILE" || die "Android.mk must be under ANDROID_ROOT: $ANDROID_ROOT"
[[ -f "$MAKEFILE" ]] || die "Android.mk not found: $MAKEFILE"

make WD="$WORKSPACE" MK="$MAKEFILE" -f "$WORKSPACE/make/main.mk" emit
