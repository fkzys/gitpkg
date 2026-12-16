# Shared state path layout for unit and integration tests.
gitpkg_set_test_paths() {
    local root="$1"
    DBDIR="${root}/var/lib/gitpkg"
    SRCDIR="${root}/var/cache/gitpkg"
    COLLECTIONSDIR="${SRCDIR}/_collections"
    LOCK_DIR="${root}/run/gitpkg"
    LOCK_FILE="${LOCK_DIR}/gitpkg.lock"
    CONFDIR="${root}/etc/gitpkg"
    REPOS_CONF="${CONFDIR}/repos.conf"
    MIRRORLIST="${CONFDIR}/mirrorlist"
    PKGLIST="${CONFDIR}/pkglist"
    COLLECTIONS_CONF="${CONFDIR}/collections.conf"
    COLLECTIONS_LIST="${CONFDIR}/collections"
    SIGNERS_DEFAULT="${CONFDIR}/allowed_signers"
    SIGNERS_CONF="${CONFDIR}/signers.conf"
    GITPKG_CONF="${CONFDIR}/gitpkg.conf"
}
