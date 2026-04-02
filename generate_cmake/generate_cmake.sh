#!/bin/bash

set -euo pipefail

usage() {
    echo "Usage: $0 <Android.mk path> <output dir>"
    echo "Generate one <module>.cmake per LOCAL_MODULE."
    echo "Supported module class: SHARED_LIBRARIES, STATIC_LIBRARIES, EXECUTABLES"
}

die() {
    echo "error: $*" >&2
    exit 1
}

is_subdir() {
    local rel_path="$1"
    [[ "$rel_path" != ../* ]]
}

to_relative() {
    local raw="$1"
    local module_rel="${2:-.}"
    local resolved_rel

    [[ -n "$raw" ]] || return 1

    resolved_rel=$(realpath --relative-to="$ANDROID_ROOT" -m "$ANDROID_ROOT/$module_rel/$raw")
    is_subdir "$resolved_rel" || return 1
    echo "$resolved_rel"
}

to_android_root_expr() {
    local rel="$1"
    if [[ "$rel" == "." ]]; then
        echo '"${ANDROID_ROOT}"'
    else
        echo "\"\${ANDROID_ROOT}/$rel\""
    fi
}

to_android_root_glob_expr() {
    local rel="$1"
    local pattern="${2:-*}"
    if [[ "$rel" == "." ]]; then
        echo "\"\${ANDROID_ROOT}/**/$pattern\""
    else
        echo "\"\${ANDROID_ROOT}/$rel/**/$pattern\""
    fi
}

sort_unique_array() {
    local -n arr_ref="$1"
    ((${#arr_ref[@]} > 0)) || return 0
    mapfile -t arr_ref < <(printf '%s\n' "${arr_ref[@]}" | sort -u)
}

emit_source_files() {
    local module_rel="$1"
    local srcs_list="$2"
    local src rel
    local exprs=()

    for src in $srcs_list; do
        rel=$(to_relative "$src" "$module_rel") || continue
        exprs+=("$(to_android_root_expr "$rel")")
    done
    sort_unique_array exprs

    echo "set(SOURCE_FILES)"
    ((${#exprs[@]} > 0)) || return 0
    echo "list(APPEND"
    echo "    SOURCE_FILES"
    for expr in "${exprs[@]}"; do
        echo "    $expr"
    done
    echo ")"
}

emit_header_files() {
    local include_list="$1"
    local inc rel
    local exprs=()
    local expr

    for inc in $include_list; do
        rel=$(to_relative "$inc" "") || continue
        exprs+=("$(to_android_root_glob_expr "$rel" "*.h")")
    done
    sort_unique_array exprs
    ((${#exprs[@]} > 0)) || return 0

    echo "file(GLOB_RECURSE TMP_HEADERS"
    for expr in "${exprs[@]}"; do
        echo "    $expr"
    done
    echo ")"
    echo "list(APPEND SOURCE_FILES \${TMP_HEADERS})"
}

emit_include_dirs() {
    local target_name="$1"
    local visibility="$2"
    local include_list="$3"
    local inc rel
    local exprs=()
    local expr

    for inc in $include_list; do
        rel=$(to_relative "$inc" "") || continue
        exprs+=("$(to_android_root_expr "$rel")")
    done
    sort_unique_array exprs
    ((${#exprs[@]} > 0)) || return 0

    echo "target_include_directories($target_name $visibility"
    for expr in "${exprs[@]}"; do
        echo "    $expr"
    done
    echo ")"
}

emit_flags() {
    local target_name="$1"
    local cmake_cmd="$2"
    local raw_flags="$3"
    local items=()
    local item

    for item in $raw_flags; do
        case $item in
            -i*|-I*|-l*|-L*)
                ;;
            *)
                items+=("$item")
                ;;
        esac
    done
    sort_unique_array items
    ((${#items[@]} > 0)) || return 0

    echo "$cmake_cmd($target_name PRIVATE"
    for item in "${items[@]}"; do
        echo "    $item"
    done
    echo ")"
}

emit_link_libraries() {
    local target_name="$1"
    local raw_libs="$2"
    local items=()
    local item

    for item in $raw_libs; do
        items+=("$item")
    done
    sort_unique_array items
    ((${#items[@]} > 0)) || return 0

    echo "target_link_libraries($target_name PRIVATE"
    for item in "${items[@]}"; do
        echo "    $item"
    done
    echo ")"
}

parse_libraries_result() {
    local raw_libs="$@"

    local in_lib=0
    local -A libinfo
    local key value dir

    local dep_include_dirs=()
    local dep_link_libs=()

    while IFS= read -r line; do
        case "$line" in
            __LIB_BEGIN__)
                in_lib=1
                libinfo=()
                ;;
            __LIB_END__)
                if [[ $in_lib -eq 1 ]]; then
                    if [[ "${libinfo[resolved]}" == "true" ]]; then
                        for dir in "${libinfo[include_dirs]}" "${libinfo[generated_include_dirs]}"; do
                            dep_include_dirs+=("$dir")
                        done
                        if [[ -n "${libinfo[link_file]}" ]]; then
                            dep_link_libs+=("$(to_android_root_expr "${libinfo[link_file]}")")
                        fi
                    elif [[ -n "${libinfo[name]}" ]]; then
                        dep_link_libs+=("${libinfo[name]}")
                        echo "warning: unresolved lib '${libinfo[name]}'" >&2
                    fi
                fi
                in_lib=0
                ;;
            *=*)
                [[ $in_lib -eq 1 ]] || continue
                key="${line%%=*}"
                value="${line#*=}"
                libinfo["$key"]="$value"
                ;;
        esac
    done < <("$LIBRARIES_PARSER" $raw_libs)

    sort_unique_array dep_include_dirs
    sort_unique_array dep_link_libs
    module["dep_include_dirs"]="${dep_include_dirs[*]}"
    module["dep_link_libs"]="${dep_link_libs[*]}"
}

emit_common_stanzas() {
    local target_name="$1"
    local module_rel="$2"

    parse_libraries_result \
        "${module[shared_libs]:-}" \
        "${module[static_libs]:-}" \
        "${module[header_libs]:-}" \
        "${module[whole_static_libs]:-}"

    emit_source_files "$module_rel" "${module[srcs]:-}"
    emit_header_files "${module[include_dirs]:-} ${module[export_include_dirs]:-} ${module[dep_include_dirs]:-}"
    emit_include_dirs "$target_name" "PRIVATE" "${module[include_dirs]:-} ${module[dep_include_dirs]:-}"
    emit_include_dirs "$target_name" "PUBLIC" "${module[export_include_dirs]:-}"
    emit_flags "$target_name" "target_compile_options" "${module[cflags]:-} ${module[cppflags]:-}"
    emit_flags "$target_name" "target_link_options" "${module[ldflags]:-}"
    emit_link_libraries "$target_name" "${module[dep_link_libs]:-}"
    echo "target_sources(${target_name} PRIVATE \${SOURCE_FILES})"
}

emit_unsupported_metadata() {
    local field
    for field in srcs include_dirs export_include_dirs shared_libs static_libs header_libs whole_static_libs cflags cppflags ldflags; do
        [[ -n "${module[$field]:-}" ]] && echo "# ${field}: ${module[$field]}"
    done
}

write_module_file() {
    local name="${module[name]:-}"
    local class="${module[class]:-}"
    local path="${module[path]:-}"
    local module_rel=""
    if [[ -z "$name" ]]; then
        echo "warning: skip unnamed module" >&2
        return
    fi

    module_rel=$(to_relative "$path" "") || module_rel="$path"
    {
        echo "# Auto-generated from: ${ANDROID_MK#${ANDROID_ROOT}/}"
        echo "# class: ${class}"
        if [[ -n "$module_rel" && "$module_rel" != "$path" ]]; then
            echo "# path: ${module_rel}"
        elif [[ -n "$path" ]]; then
            echo "# path: ${path}"
        fi
        echo "set(ANDROID_ROOT ${ANDROID_ROOT})"

        case "$class" in
            SHARED_LIBRARIES)
                echo "add_library(${name} SHARED)"
                emit_common_stanzas "$name" "$module_rel"
                ;;
            STATIC_LIBRARIES)
                echo "add_library(${name} STATIC)"
                emit_common_stanzas "$name" "$module_rel"
                ;;
            EXECUTABLES)
                echo "add_executable(${name})"
                emit_common_stanzas "$name" "$module_rel"
                ;;
            *)
                unsupported_count=$((unsupported_count + 1))
                echo "# warning: unsupported module class '${class}'"
                echo "# downgrade: kept metadata only; no CMake target emitted"
                emit_unsupported_metadata
                ;;
        esac
    } > "$OUTPUT_DIR/${name}.cmake"

    generated_count=$((generated_count + 1))
}

reset_module() {
    module=()
}

if [[ $# -ne 2 ]]; then
    usage
    exit 1
fi

[[ -n "${ANDROID_BUILD_TOP:-}" ]] || die "ANDROID_BUILD_TOP is not set"

ANDROID_ROOT=$(realpath "${ANDROID_BUILD_TOP}")
SCRIPT_DIR=$(realpath --relative-to="$ANDROID_ROOT" "$(dirname "$0")")
ANDROID_MK=$(realpath --relative-to="$ANDROID_ROOT" "$1")
OUTPUT_DIR=$(realpath --relative-to="$ANDROID_ROOT" -m "$2")
ANDROIDMK_PARSER="$SCRIPT_DIR/androidmk_parse.sh"
LIBRARIES_PARSER="$SCRIPT_DIR/libraries_parse.sh"

cd "$ANDROID_ROOT"
mkdir -p "$OUTPUT_DIR"

is_subdir "$ANDROID_MK" || die "Android.mk must be under ANDROID_ROOT: $ANDROID_ROOT"
[[ -f "$ANDROID_MK" ]] || die "Android.mk not found: $ANDROID_MK"
[[ -e "$ANDROIDMK_PARSER" ]] || die "Android.mk Parser script not found: $ANDROIDMK_PARSER"
[[ -e "$LIBRARIES_PARSER" ]] || die "Libraries parser script not found: $LIBRARIES_PARSER"

generated_count=0
unsupported_count=0

declare -A module
reset_module

in_module=0
while IFS= read -r line; do
    case "$line" in
        __MODULE_BEGIN__)
            in_module=1
            reset_module
            ;;
        __MODULE_END__)
            if [[ $in_module -eq 1 ]]; then
                write_module_file
            fi
            in_module=0
            ;;
        *=*)
            [[ $in_module -eq 1 ]] || continue
            key="${line%%=*}"
            value="${line#*=}"
            module["$key"]="$value"
            ;;
    esac
done < <("$ANDROIDMK_PARSER" "$ANDROID_MK")

echo "Generated ${generated_count} files into ${OUTPUT_DIR}" >&2
if [[ $unsupported_count -gt 0 ]]; then
    echo "Warning: ${unsupported_count} module(s) used unsupported module class" >&2
fi
