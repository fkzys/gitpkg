# Source the gitpkg entry point and libraries with auto-init disabled.
gitpkg_test_bootstrap() {
    local root="$1"
    _GITPKG_NO_INIT=1
    verify-lib() {
        case "$1" in
            /usr/lib/gitpkg/*)
                printf '%s/lib/%s\n' "$root" "${1##*/}"
                ;;
            *)
                return 1
                ;;
        esac
    }
    # shellcheck source=../gitpkg
    source "${root}/gitpkg"
    # shellcheck source=./paths.sh
    source "${root}/tests/paths.sh"
}
