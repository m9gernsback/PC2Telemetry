#!/usr/bin/env bash
# Configure the Swift toolchain installed by the Windows installer
# (%LOCALAPPDATA%\Programs\Swift) for Git Bash / MSYS.
#
# Source it to set PATH and SDKROOT in the current shell:
#   source tools/swift_env.sh
#   swift test --scratch-path "$(cygpath -m "$TEMP")/pc2telemetry-swift-build"
#
# Or run a command directly:
#   tools/swift_env.sh swift build --scratch-path "$(cygpath -m "$TEMP")/pc2telemetry-swift-build"
#
# On macOS/Linux just use `swift` directly; this helper is Windows-only.
#
# Notes:
#  * Tools that create and delete build intermediates must use a scratch path
#    under %TEMP% on this machine (the safe-delete shim blocks deletes inside
#    the project directory).
#  * Running XCTest binaries directly additionally needs the Testing-* and
#    XCTest-* bin64 directories in PATH; they are added below.

_swift_msys_path() {
    # Convert a Windows path to an MSYS path when cygpath is available.
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -u "$1"
    else
        printf '%s\n' "$1"
    fi
}

_swift_windows_path() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -m "$1"
    else
        printf '%s\n' "$1"
    fi
}

if [[ -z "${SWIFT_HOME:-}" ]]; then
    if [[ -n "${LOCALAPPDATA:-}" ]]; then
        SWIFT_HOME="$(_swift_msys_path "$LOCALAPPDATA")/Programs/Swift"
    else
        SWIFT_HOME="$HOME/AppData/Local/Programs/Swift"
    fi
fi

_swift_first_dir() {
    local pattern="$1"
    local dir
    for dir in $pattern; do
        if [[ -d "$dir" ]]; then
            printf '%s\n' "$dir"
            return 0
        fi
    done
    return 1
}

_swift_toolchain="$(_swift_first_dir "$SWIFT_HOME"/Toolchains/*)" || {
    echo "swift_env: no Swift toolchain found under $SWIFT_HOME/Toolchains" >&2
    unset -f _swift_msys_path _swift_windows_path _swift_first_dir 2>/dev/null
    return 1 2>/dev/null || exit 1
}
_swift_runtime="$(_swift_first_dir "$SWIFT_HOME"/Runtimes/*)" || _swift_runtime=""
_swift_platform="$(_swift_first_dir "$SWIFT_HOME"/Platforms/*/Windows.platform)" || {
    echo "swift_env: no Windows platform SDK found under $SWIFT_HOME/Platforms" >&2
    unset -f _swift_msys_path _swift_windows_path _swift_first_dir 2>/dev/null
    return 1 2>/dev/null || exit 1
}

_swift_add_path() {
    [[ -d "$1" ]] && export PATH="$1:$PATH"
    return 0
}

_swift_add_path "$_swift_toolchain/usr/bin"
[[ -n "$_swift_runtime" ]] && _swift_add_path "$_swift_runtime/usr/bin"
_swift_add_path "$_swift_platform/Developer/Library/Testing-"*/usr/bin64
_swift_add_path "$_swift_platform/Developer/Library/XCTest-"*/usr/bin64

SDKROOT="$(_swift_windows_path "$_swift_platform/Developer/SDKs/Windows.sdk")"
export SDKROOT

unset -f _swift_msys_path _swift_windows_path _swift_first_dir _swift_add_path 2>/dev/null
unset _swift_toolchain _swift_runtime _swift_platform

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
    # Sourced: leave PATH/SDKROOT in the caller's shell.
    return 0
fi

if [[ $# -eq 0 ]]; then
    echo "usage: source tools/swift_env.sh   (or: tools/swift_env.sh <command> [args...])" >&2
    exit 2
fi
exec "$@"
