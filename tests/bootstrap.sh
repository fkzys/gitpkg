# Point the production library loader at the working tree.
gitpkg_define_verify_lib() {
    _GITPKG_LIB_ROOT="$1"
    verify-lib() {
        case "$1" in
            /usr/lib/gitpkg/*)
                printf '%s/lib/%s\n' "$_GITPKG_LIB_ROOT" "${1##*/}"
                ;;
            *)
                return 1
                ;;
        esac
    }
}

# Source the gitpkg entry point and libraries with auto-init disabled.
gitpkg_test_bootstrap() {
    local root="$1"
    gitpkg_define_verify_lib "$root"
    _GITPKG_NO_INIT=1
    # shellcheck source=../gitpkg
    source "${root}/gitpkg"
    # shellcheck source=./paths.sh
    source "${root}/tests/paths.sh"
}
