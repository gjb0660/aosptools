#!/bin/bash

set -euo pipefail

usage() {
    echo "Usage: $0 <Android.bp path>"
    echo "Emit parsed module stream in Android.mk-aligned terms."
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
BLUEPRINT=$(realpath --relative-to="$ANDROID_ROOT" "$1")
MODULE_PATH=$(dirname "$BLUEPRINT")

cd "$ANDROID_ROOT"

is_subdir "$BLUEPRINT" || die "Android.bp must be under ANDROID_ROOT: $ANDROID_ROOT"
[[ -f "$BLUEPRINT" ]] || die "Android.bp not found: $BLUEPRINT"

awk -v module_path="$MODULE_PATH" '
function trim(s) {
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
    return s
}

function count_chars(s, c,   t) {
    t = s
    return gsub(c, "", t)
}

function normalize_list(raw) {
    gsub(/"/, "", raw)
    gsub(/[[:space:]]*,[[:space:]]*/, " ", raw)
    gsub(/[[:space:]]+/, " ", raw)
    raw = trim(raw)
    return raw
}

function get_string(block, key,   pat, m) {
    pat = key "[[:space:]]*:[[:space:]]*\"([^\"]*)\""
    if (match(block, pat, m)) {
        return trim(m[1])
    }
    return ""
}

function get_list(block, key,   pat, m) {
    pat = key "[[:space:]]*:[[:space:]]*\\[([^]]*)\\]"
    if (match(block, pat, m)) {
        return normalize_list(m[1])
    }
    return ""
}

function class_of(module_type) {
    if (module_type == "cc_library_headers") {
        return "HEADER_LIBRARIES"
    }
    if (module_type == "cc_library_static") {
        return "STATIC_LIBRARIES"
    }
    if (module_type == "cc_library_shared") {
        return "SHARED_LIBRARIES"
    }
    if (module_type == "cc_library") {
        return "SHARED_LIBRARIES"
    }
    if (module_type == "cc_defaults") {
        return "DEFAULTS"
    }
    return "UNKNOWN"
}

function emit_module(block, module_type,   name, class) {
    name = get_string(block, "name")
    if (name == "") {
        return
    }
    class = class_of(module_type)
    if (class == "UNKNOWN") {
        return
    }

    print "__MODULE_BEGIN__"
    print "name=" name
    print "class=" class
    print "path=" module_path
    print "defaults=" get_list(block, "defaults")
    print "include_dirs=" get_list(block, "include_dirs")
    print "local_include_dirs=" get_list(block, "local_include_dirs")
    print "export_include_dirs=" get_list(block, "export_include_dirs")
    print "shared_libs=" get_list(block, "shared_libs")
    print "static_libs=" get_list(block, "static_libs")
    print "header_libs=" get_list(block, "header_libs")
    print "whole_static_libs=" get_list(block, "whole_static_libs")
    print "__MODULE_END__"
}

BEGIN {
    in_block = 0
    brace_depth = 0
    module_type = ""
    block = ""
    in_multiline_comment = 0
}

{
    line = $0

    if (in_multiline_comment) {
        if (line ~ /\*\//) {
            sub(/^.*\*\//, "", line)
            in_multiline_comment = 0
        } else {
            next
        }
    }

    while (line ~ /\/\*/) {
        if (line ~ /\/\*.*\*\//) {
            gsub(/\/\*.*\*\//, "", line)
        } else {
            sub(/\/\*.*/, "", line)
            in_multiline_comment = 1
            break
        }
    }

    sub(/[[:space:]]*\/\/.*$/, "", line)
    if (trim(line) == "") {
        next
    }

    if (!in_block) {
        if (match(line, /^[[:space:]]*(cc_library|cc_library_shared|cc_library_static|cc_library_headers|cc_defaults)[[:space:]]*\{[[:space:]]*$/, m)) {
            in_block = 1
            module_type = m[1]
            block = line "\n"
            brace_depth = count_chars(line, "\\{") - count_chars(line, "\\}")
            if (brace_depth == 0) {
                emit_module(block, module_type)
                in_block = 0
                module_type = ""
                block = ""
            }
        }
        next
    }

    block = block line "\n"
    brace_depth += count_chars(line, "\\{")
    brace_depth -= count_chars(line, "\\}")

    if (brace_depth == 0) {
        emit_module(block, module_type)
        in_block = 0
        module_type = ""
        block = ""
    }
}
' "$BLUEPRINT"
