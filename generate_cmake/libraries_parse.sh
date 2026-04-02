#!/bin/bash

set -euo pipefail

usage() {
    echo "Usage: $0 <lib1> [lib2 ...]"
    echo "Resolve dependent libraries from Android.bp/Android.mk."
}

die() {
    echo "error: $*" >&2
    exit 1
}

to_relative() {
    local abs_path="$1"
    realpath --relative-to="$ANDROID_ROOT" "$abs_path"
}

sort_unique_array() {
    local -n arr_ref="$1"
    ((${#arr_ref[@]} > 0)) || return 0
    mapfile -t arr_ref < <(printf '%s\n' "${arr_ref[@]}" | sort -u)
}

is_standard_lib() {
    local lib="$1"
    grep -Fxq "$lib" <<EOF
libc
libc++
libdl
libm
libbase
libbinder
libbinder_ndk
libcutils
libhardware
libhardware_headers
libhidlbase
libhidltransport
liblog
libutils
EOF
}

filter_out_standard_libs() {
    local -n libs_ref="$1"
    local lib
    mapfile -t libs_ref < <(
        for lib in "${libs_ref[@]}"; do
            if ! is_standard_lib "$lib"; then
                echo "$lib"
            fi
        done
    )
}

_parse_module_meta() {
    awk '
function quote(s) {
    gsub(/"/, "\\\"", s)
    return "\"" s "\""
}

function normalize_list(raw) {
    gsub(/"/, "", raw)
    gsub(/[[:space:]]*,[[:space:]]*/, " ", raw)
    gsub(/[[:space:]]+/, " ", raw)
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", raw)
    return raw
}

function get_list(block, key,   pat, m) {
    pat = quote(key) "[[:space:]]*:[[:space:]]*\\[([^]]*)\\]"
    if (match(block, pat, m)) {
        return normalize_list(m[1])
    }
    return ""
}

function get_class() {
    list = get_list($0, "class")
    split(list, arr, " ")
    return arr[1]
}

function get_path() {
    list = get_list($0, "path")
    split(list, arr, " ")
    return arr[1]
}

function get_installed() {
    list = get_list($0, "installed")
    n = split(list, arr, " ")
    return n > 0 ? arr[n] : ""
}

NR == FNR {
    wanted[$0] = 1
    next
}

{
    if (!match($0, /^[[:space:]]*"([^"]+)"[[:space:]]*:/, m)) {
        next
    }

    name = m[1]
    if (!(name in wanted)) {
        next
    }

    class=get_class()
    path=get_path()
    installed=get_installed()

    printf "%s\t%s\t%s\t%s\n", name, class, path, installed
}
' <(printf '%s\n' "$@") "$MODULE_INFO_FILE"
}

load_module_meta() {
    local requested=()
    local name class path installed

    for name in "$@"; do
        [[ -n "$name" ]] || continue
        [[ -n "${META_LOADED[$name]:-}" ]] && continue
        META_LOADED["$name"]=1
        requested+=("$name")
    done

    ((${#requested[@]} > 0)) || return 0

    while IFS=$'\t' read -r name class path installed; do
        [[ -n "$name" ]] || continue
        META_CLASS["$name"]="$class"
        META_PATH["$name"]="$path"
        META_INSTALLED["$name"]="$installed"
    done < <(_parse_module_meta "${requested[@]}")
}

get_build_system() {
    local module_path="$1"

    # TODO: Add CMakeLists.txt support:
    #   If modules that have been processed and generated *.cmake files,
    #   recognizing them as cmake build system, skip parsing,
    #   and directly link the module name.

    if grep -Fxq "$module_path/Android.bp" "$BP_PATHS_FILE"; then
        echo "bp"
    elif grep -Fxq "$module_path/Android.mk" "$MK_PATHS_FILE"; then
        echo "mk"
    else
        echo "unknown"
    fi
}

get_module_key() {
    local lib_name="$1"
    local preferred_path="$2"
    local keys="${MODULE_KEYS_BY_NAME[$lib_name]:-}"
    local key

    [[ -n "$keys" ]] || return 0

    if [[ -n "$preferred_path" ]]; then
        for key in $keys; do
            if [[ "${MODULE_PATH[$key]:-}" == "$preferred_path" ]]; then
                echo "$key"
                return 0
            fi
        done
    fi

    for key in $keys; do
        echo "$key"
        return 0
    done
}

register_module() {
    local build="$1"
    shift
    local line key val
    declare -A mod=()

    for line in "$@"; do
        key="${line%%=*}"
        val="${line#*=}"
        mod[$key]=$val
    done

    local name="${mod[name]:-}"
    local class="${mod[class]:-}"
    local path="${mod[path]:-}"

    [[ -n "$name" && -n "$path" ]] || return 0
    key="$name@$path"

    MODULE_BUILD["$key"]="$build"
    MODULE_CLASS["$key"]="$class"
    MODULE_PATH["$key"]="$path"
    MODULE_DEFAULTS["$key"]="${mod[defaults]:-}"

    MODULE_INCLUDE_DIRS["$key"]="${mod[include_dirs]:-}"
    MODULE_LOCAL_INCLUDE_DIRS["$key"]="${mod[local_include_dirs]:-}"
    MODULE_EXPORT_INCLUDE_DIRS["$key"]="${mod[export_include_dirs]:-}"

    MODULE_SHARED_LIBS["$key"]="${mod[shared_libs]:-}"
    MODULE_STATIC_LIBS["$key"]="${mod[static_libs]:-}"
    MODULE_HEADER_LIBS["$key"]="${mod[header_libs]:-}"
    MODULE_WHOLE_STATIC_LIBS["$key"]="${mod[whole_static_libs]:-}"

    MODULE_KEYS_BY_NAME[$name]+="$key "
    MODULE_LOADED["$name"]=1
}

ingest_module_stream() {
    local build="$1"
    local parser="$2"
    local file="$3"

    [[ -n "${PARSED_FILES[$file]:-}" ]] && return 0
    PARSED_FILES[$file]=1

    local in_module=0
    local line
    local block=()

    while IFS= read -r line; do
        case "$line" in
            __MODULE_BEGIN__)
                in_module=1
                block=()
                ;;
            __MODULE_END__)
                if [[ $in_module -eq 1 ]]; then
                    register_module "$build" "${block[@]}"
                fi
                in_module=0
                ;;
            *=*)
                [[ $in_module -eq 1 ]] || continue
                block+=("$line")
                ;;
        esac
    done < <("$parser" "$file")
}

load_module() {
    local lib_name="$1"
    local module_path=""
    local build=""

    [[ -n "$lib_name" ]] || return 0
    [[ -n "${MODULE_LOADED[$lib_name]:-}" ]] && return 0

    module_path="${META_PATH[$lib_name]:-}"
    [[ -n "$module_path" ]] || return 0

    build=$(get_build_system "$module_path")
    if [[ "$build" == "mk" ]]; then
        ingest_module_stream "mk" "$ANDROIDMK_PARSER" "$module_path/Android.mk"
    elif [[ "$build" == "bp" ]]; then
        ingest_module_stream "bp" "$ANDROIDBP_PARSER" "$module_path/Android.bp"
    fi
}

# shellcheck disable=SC2086
expand_defaults() {
    local default_name default_key
    local defaults=("$@")

    ((${#defaults[@]} > 0)) || return 0

    load_module_meta "${defaults[@]}"
    for default_name in "${defaults[@]}"; do
        load_module "$default_name"
        default_key=$(get_module_key "$default_name" "")
        [[ -n "$default_key" ]] || continue

        expand_defaults ${MODULE_DEFAULTS[$default_key]:-}
        keys+=("$default_key")
    done
}

# shellcheck disable=SC2086
expand_dependencies() {
    local dep_name dep_key
    local deps=("$@")

    ((${#deps[@]} > 0)) || return 0

    filter_out_standard_libs deps
    load_module_meta "${deps[@]}"
    for dep_name in "${deps[@]}"; do
        load_module "$dep_name"
        dep_key=$(get_module_key "$dep_name" "")
        [[ -n "$dep_key" ]] || continue

        expand_defaults ${MODULE_DEFAULTS[$dep_key]:-}
        keys+=("$dep_key")
    done
}

expand_includes() {
    local key="$1"
    local build="${MODULE_BUILD[$key]:-}"
    local module_path="${MODULE_PATH[$key]:-}"
    [[ -n "$module_path" ]] || return 0

    local raw rel
    shift 1

    for raw in "$@"; do
        if [[ "$build" == "bp" && -d "$module_path/$raw" ]]; then
            rel=$(realpath --relative-to="$ANDROID_ROOT" "$module_path/$raw")
        else
            rel=$(realpath --relative-to="$ANDROID_ROOT" "$ANDROID_ROOT/$raw")
        fi || continue
        incs+=("$rel")
    done
}

# shellcheck disable=SC2086
collect_includes() {
    local key="$1"

    [[ -n "$key" ]] || return 0

    local shared_libs_raw=""
    local static_libs_raw=""
    local header_libs_raw=""
    local whole_static_libs_raw=""
    local keys=()
    local incs=()

    expand_defaults ${MODULE_DEFAULTS[$key]:-}
    keys+=("$key")

    for key in "${keys[@]}"; do
        shared_libs_raw+="${MODULE_SHARED_LIBS[$key]:-} "
        static_libs_raw+="${MODULE_STATIC_LIBS[$key]:-} "
        header_libs_raw+="${MODULE_HEADER_LIBS[$key]:-} "
        whole_static_libs_raw+="${MODULE_WHOLE_STATIC_LIBS[$key]:-} "

        expand_includes "$key" \
                        ${MODULE_INCLUDE_DIRS[$key]:-} \
                        ${MODULE_LOCAL_INCLUDE_DIRS[$key]:-} \
                        ${MODULE_EXPORT_INCLUDE_DIRS[$key]:-}
    done

    keys=()
    expand_dependencies $shared_libs_raw \
                        $static_libs_raw \
                        $header_libs_raw \
                        $whole_static_libs_raw

    for key in "${keys[@]}"; do
        expand_includes "$key" \
                        ${MODULE_INCLUDE_DIRS[$key]:-} \
                        ${MODULE_LOCAL_INCLUDE_DIRS[$key]:-} \
                        ${MODULE_EXPORT_INCLUDE_DIRS[$key]:-}
    done

    sort_unique_array incs
    echo "${incs[*]}"
}

pick_variant_dir() {
    local base="$1"
    local class="$2"
    local score variant

    [[ -d "$base" ]] || return 0

    find "$base" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' |
    while read -r variant; do
        score=0

        [[ "$variant" == *vendor* ]] && ((score+=100))
        [[ "$variant" == *arm64* ]] && ((score+=50))
        [[ "$class" == *SHARED* && "$variant" == *shared ]] && ((score+=20))
        [[ "$class" == *STATIC* && "$variant" == *static ]] && ((score+=20))

        printf "%s\t%s/%s\n" "$score" "$base" "$variant"
    done | sort -nr | head -n1 | cut -f2
}

find_link_file() {
    local lib="$1"
    local class="$2"
    local variant_dir="$3"

    [[ -d "$variant_dir" ]] || return 0

    if [[ "$class" == *SHARED* ]]; then
        find "$variant_dir" -type f -name "${lib}.so" -exec du {} +
    elif [[ "$class" == *STATIC* ]]; then
        find "$variant_dir" -type f -name "${lib}.a" -exec du {} +
    fi | sort -nr | head -n1 | cut -f2
}

find_include_dirs() {
    local module_path="$1"

    [[ -d "$module_path" ]] || return 0

    [[ -d "$module_path/include" ]] && echo "$module_path/include"
}

find_generated_include_dirs() {
    local variant_dir="$1"

    [[ -d "$variant_dir" ]] || return 0

    find "$variant_dir" -type d \( -path '*/gen/include' -o -path '*/gen/**/include' \) | sort
}

if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi

declare -a libs=("$@")

[[ -n "${ANDROID_BUILD_TOP:-}" ]] || die "ANDROID_BUILD_TOP is not set"
[[ -n "${TARGET_PRODUCT:-}" ]] || die "TARGET_PRODUCT is not set"

ANDROID_ROOT=$(realpath "${ANDROID_BUILD_TOP}")
SCRIPT_DIR=$(realpath --relative-to="$ANDROID_ROOT" "$(dirname "$0")")
MODULE_INFO_FILE="out/target/product/${TARGET_PRODUCT}/module-info.json"
BP_PATHS_FILE="out/.module_paths/Android.bp.list"
MK_PATHS_FILE="out/.module_paths/Android.mk.list"
ANDROIDMK_PARSER="$SCRIPT_DIR/androidmk_parse.sh"
ANDROIDBP_PARSER="$SCRIPT_DIR/androidbp_parse.sh"

cd "$ANDROID_ROOT"

[[ -f "$MODULE_INFO_FILE" ]] || die "module-info.json not found: $MODULE_INFO_FILE"
[[ -f "$BP_PATHS_FILE" ]] || die "Android.bp paths file not found: $BP_PATHS_FILE"
[[ -f "$MK_PATHS_FILE" ]] || die "Android.mk paths file not found: $MK_PATHS_FILE"
[[ -f "$ANDROIDMK_PARSER" ]] || die "Android.mk parser not found: $ANDROIDMK_PARSER"
[[ -f "$ANDROIDBP_PARSER" ]] || die "Android.bp parser not found: $ANDROIDBP_PARSER"

declare -A META_CLASS
declare -A META_PATH
declare -A META_INSTALLED
declare -A META_LOADED

declare -A MODULE_CLASS
declare -A MODULE_PATH
declare -A MODULE_BUILD
declare -A MODULE_DEFAULTS

declare -A MODULE_INCLUDE_DIRS
declare -A MODULE_LOCAL_INCLUDE_DIRS
declare -A MODULE_EXPORT_INCLUDE_DIRS

declare -A MODULE_SHARED_LIBS
declare -A MODULE_STATIC_LIBS
declare -A MODULE_HEADER_LIBS
declare -A MODULE_WHOLE_STATIC_LIBS

declare -A MODULE_KEYS_BY_NAME
declare -A MODULE_LOADED
declare -A PARSED_FILES

filter_out_standard_libs libs
sort_unique_array libs
load_module_meta "${libs[@]}"

for lib in "${libs[@]}"; do
    class="${META_CLASS[$lib]:-}"
    module_path="${META_PATH[$lib]:-}"
    installed="${META_INSTALLED[$lib]:-}"
    build=$(get_build_system "$module_path")

    load_module "$lib"
    module_key=$(get_module_key "$lib" "$module_path")
    [[ -n "$module_key" ]] || continue

    include_dirs=$(collect_includes "$module_key")

    base="out/soong/.intermediates/$module_path/$lib"
    variant_dir=$(pick_variant_dir "$base" "$class")

    link_file=""
    generated_include_dirs=""

    if [[ -n "$variant_dir" ]]; then
        link_file=$(find_link_file "$lib" "$class" "$variant_dir")
        generated_include_dirs=$(find_generated_include_dirs "$variant_dir")
    fi

    [[ -z "$link_file" && -f "$installed" ]] && link_file="$installed"
    [[ -z "$include_dirs" ]] && include_dirs=$(find_include_dirs "$module_path")

    resolved="false"

    [[ -n "$link_file" || -n "$include_dirs" ]] && resolved="true"

    echo "__LIB_BEGIN__"
    echo "name=$lib"
    echo "resolved=$resolved"
    echo "build=$build"
    echo "class=$class"
    echo "module_path=$module_path"
    echo "variant_dir=$variant_dir"
    echo "link_file=$link_file"
    echo "include_dirs=$include_dirs"
    echo "generated_include_dirs=$generated_include_dirs"
    echo "__LIB_END__"
done
