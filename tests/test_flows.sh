#!/usr/bin/env bash
# Install, update, remove command flow tests.
# Runs against a temporary sysroot and mock bwrap.
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

source "$(dirname "${BASH_SOURCE[0]}")/harness.sh"

require_root() { :; }

cat > "${MOCK_BIN}/bwrap" <<'MOCKBWRAP'
#!/bin/bash
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--" ]]; then
        shift
        break
    fi
    shift
done
exec "$@"
MOCKBWRAP
chmod +x "${MOCK_BIN}/bwrap"
export PATH="${MOCK_BIN}:${ORIG_PATH}"

git_commit() {
    local dir="$1" msg="$2"
    git -C "$dir" add -A &>/dev/null
    GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
        git -C "$dir" commit -q -m "$msg" &>/dev/null
}

init_git() {
    local dir="$1"
    mkdir -p "$dir"
    git -c init.defaultBranch=main init -q "$dir"
    git -C "$dir" config user.name test
    git -C "$dir" config user.email test@test
}

mk_sysroot() {
    local root="$1"
    mkdir -p "$root/usr/bin" "$root/usr/lib" "$root/usr/share" \
        "$root/etc" "$root/var" "$root/tmp" "$root/run"
    chmod 755 "$root/usr" "$root/usr/bin" "$root/usr/lib" "$root/usr/share" \
        "$root/etc" "$root/var" "$root/run"
    chmod 1777 "$root/tmp"
    chmod 555 "$root"
}

write_pkg_files() {
    local dir="$1" name="$2" ver="$3"
    cat > "${dir}/Makefile" <<MK
PREFIX = /usr
install:
	install -Dm755 tool \$(DESTDIR)\$(PREFIX)/bin/${name}
MK
    printf '#!/bin/sh\necho %s\n' "$ver" > "${dir}/tool"
    chmod +x "${dir}/tool"
}

setup_flow_env() {
    setup_paths
    SYSROOT="${TMPDIR_TEST}/root"
    mk_sysroot "$SYSROOT"
}

new_remote() {
    local name="$1"
    WORK="${TMPDIR_TEST}/work-${name}"
    BARE="${TMPDIR_TEST}/${name}.git"
    init_git "$WORK"
    write_pkg_files "$WORK" "$name" v1
    git_commit "$WORK" v1
    git clone -q --bare "$WORK" "$BARE"
    V1=$(git -C "$WORK" rev-parse HEAD)
}

pkg_main() (
    _install_traps
    main "$@"
)

section "install branches"

setup_flow_env
out=$( ( cmd_install 0 0 0 0 0 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg install"* ]] && ok "install usage" || fail "install usage: $out"

new_remote mgr
mkdir -p "${TMPDIR_TEST}/pacman-managed"
make_mock_in "${TMPDIR_TEST}/pacman-managed" pacman 'exit 0'
out=$( (
    PATH="${TMPDIR_TEST}/pacman-managed:${PATH}"
    _install_single mgr 0 1 0 1 1 "file://${BARE}"
) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"managed by the system package manager"* ]] \
    && ok "install skips system-managed package" || fail "system-managed accepted: $out"

out=$( ( _install_single nosrc 0 1 0 1 1 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"no sources for 'nosrc'"* ]] \
    && ok "install without sources fails" || fail "no sources accepted: $out"

setup_flow_env
new_remote cachepkg
git clone -q "$BARE" "${SRCDIR}/cachepkg"
printf '#!/bin/sh\necho v2\n' > "${WORK}/tool"
git_commit "$WORK" v2
git -C "$WORK" push -q "$BARE" main
out=$( pkg_main install "file://${BARE}" --nosig --skip-inspect --nodeps 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "install with cached source exits 0" || fail "cached install failed: $out"
[[ "$("${SYSROOT}/usr/bin/cachepkg")" == "v2" ]] \
    && ok "cached source refreshed before install" || fail "cached install stale"
[[ -d "${DBDIR}/cachepkg" ]] && ok "install creates dbdir" || fail "dbdir missing"

setup_flow_env
mkdir -p "${TMPDIR_TEST}/remotes-nomk/nomk"
init_git "${TMPDIR_TEST}/remotes-nomk/nomk"
printf 'no makefile here\n' > "${TMPDIR_TEST}/remotes-nomk/nomk/README"
git_commit "${TMPDIR_TEST}/remotes-nomk/nomk" init
printf 'file://%s\n' "${TMPDIR_TEST}/remotes-nomk" > "$REPOS_CONF"
out=$( ( _install_single nomk 0 1 0 1 1 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"ERROR: no Makefile found for nomk"* ]] \
    && ok "clone without Makefile rejected" || fail "empty clone accepted: $out"
[[ ! -d "${SRCDIR}/nomk" ]] && ok "discarded source without Makefile" || fail "stale src remains"

setup_flow_env
mkdir -p "${TMPDIR_TEST}/remotes-coll/coll/colpkg"
init_git "${TMPDIR_TEST}/remotes-coll/coll"
write_pkg_files "${TMPDIR_TEST}/remotes-coll/coll/colpkg" colpkg v1
git_commit "${TMPDIR_TEST}/remotes-coll/coll" init
printf 'file://%s\n' "${TMPDIR_TEST}/remotes-coll" > "$REPOS_CONF"
printf 'coll\n' > "$COLLECTIONS_CONF"
out=$( pkg_main install colpkg --nosig --skip-inspect --nodeps 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "collection install exits 0" || fail "collection install failed: $out"
echo "$out" | grep -q 'Installed colpkg .* (collection: coll)' \
    && ok "collection install reports collection" || fail "collection message: $out"
[[ "$(cat "${DBDIR}/colpkg/collection")" == "coll" ]] \
    && ok "collection marker stored" || fail "collection marker missing"
[[ -s "${DBDIR}/colpkg/urls" ]] && ok "collection URL stored" || fail "collection URL missing"
[[ "$("${SYSROOT}/usr/bin/colpkg")" == "v1" ]] \
    && ok "collection package deployed" || fail "collection binary missing"

setup_flow_env
new_remote sigpkg
printf 'user@example ssh-ed25519 AAAAbogus\n' > "$SIGNERS_CONF"
out=$( pkg_main install "file://${BARE}" --skip-inspect --nodeps 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"unsigned/untrusted commit for sigpkg"* ]] \
    && ok "unsigned install rejected" || fail "unsigned install accepted: $out"
[[ ! -d "${SRCDIR}/sigpkg" ]] && ok "unsigned source cleaned" || fail "unsigned source remains"

setup_flow_env
new_remote depspkg
printf 'gitpkg:missing-dep\n' > "${WORK}/depends"
git_commit "$WORK" deps
git -C "$WORK" push -q "$BARE" main
out=$( pkg_main install "file://${BARE}" --nosig --skip-inspect <<< 'n' 2>&1 )
echo "$out" | grep -q 'Missing dependencies' && ok "missing deps reported on install" || fail "deps report missing: $out"
echo "$out" | grep -q 'Skipped depspkg' && ok "install aborted on missing deps" || fail "no skip: $out"
[[ ! -d "${DBDIR}/depspkg" && ! -d "${SRCDIR}/depspkg" ]] \
    && ok "declined install leaves no state" || fail "declined install left state"
out=$( pkg_main install "file://${BARE}" --nosig --skip-inspect <<< 'y' 2>&1 )
rc=$?
[[ $rc -eq 0 && -x "${SYSROOT}/usr/bin/depspkg" ]] \
    && ok "confirmed missing deps installs" || fail "confirmed deps failed: $out"

setup_flow_env
new_remote promptpkg
out=$( pkg_main install "file://${BARE}" --nosig --nodeps <<< 'n' 2>&1 )
echo "$out" | grep -q 'Makefile for promptpkg' && ok "Makefile shown before install" || fail "no Makefile output: $out"
echo "$out" | grep -q 'Skipped promptpkg' && ok "install declined at prompt" || fail "no decline: $out"
[[ ! -d "${DBDIR}/promptpkg" ]] && ok "declined prompt install leaves no dbdir" || fail "dbdir created"
out=$( pkg_main install "file://${BARE}" --nosig --nodeps <<< 'y' 2>&1 )
rc=$?
[[ $rc -eq 0 && -f "${DBDIR}/promptpkg/commit" ]] \
    && ok "install confirmed at prompt" || fail "prompt confirm failed: $out"

setup_flow_env
new_remote drynew
out=$( pkg_main install "file://${BARE}" --nosig --skip-inspect --nodeps -n 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Dry run complete for drynew"* ]] \
    && ok "dry-run new install completes" || fail "dry-run install: $out"
[[ ! -d "${DBDIR}/drynew" && ! -d "${SRCDIR}/drynew" ]] \
    && ok "dry-run install cleans source and dbdir" || fail "dry-run left state"

section "standalone update branches"

setup_flow_env
out=$( ( _update_single nope ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"nope is not installed"* ]] \
    && ok "update missing package rejected" || fail "missing update accepted: $out"

mkdir -p "${DBDIR}/sysp"
printf 'x\n' > "${DBDIR}/sysp/commit"
mkdir -p "${TMPDIR_TEST}/pacman-managed"
make_mock_in "${TMPDIR_TEST}/pacman-managed" pacman 'exit 0'
out=$( (
    PATH="${TMPDIR_TEST}/pacman-managed:${PATH}"
    _update_single sysp
) 2>&1 )
[[ "$out" == *"managed by system package manager, skipping"* ]] \
    && ok "update skips system-managed package" || fail "system-managed update: $out"

setup_flow_env
out=$( pkg_main update --nosig --skip-inspect --nodeps 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"No packages installed."* ]] \
    && ok "update with no packages reports empty" || fail "empty update: $out"

mkdir -p "${DBDIR}/p"
printf 'x\n' > "${DBDIR}/p/commit"
out=$( ( _update_standalone_package p old 0 1 1 1 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"no URL recorded for p"* ]] \
    && ok "update without source URL fails" || fail "missing URL update: $out"

printf 'file:///nonexistent\n' > "${DBDIR}/p/urls"
out=$( ( _update_standalone_package p old 0 1 1 1 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"failed to clone p"* ]] \
    && ok "update reclone failure reported" || fail "reclone failure: $out"

setup_flow_env
new_remote reclone
printf '#!/bin/sh\necho v2\n' > "${WORK}/tool"
git_commit "$WORK" v2
git -C "$WORK" push -q "$BARE" main
mkdir -p "${DBDIR}/reclone"
printf '%s\n' "$V1" > "${DBDIR}/reclone/commit"
printf 'file://%s\n' "$BARE" > "${DBDIR}/reclone/urls"
out=$( ( _update_standalone_package reclone "$V1" 1 1 1 1 ) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Re-cloning reclone"* && "$out" == *"would update"* ]] \
    && ok "missing source cache re-cloned for dry-run update" || fail "reclone dry-run: $out"

setup_flow_env
new_remote fallback
git clone -q "$BARE" "${SRCDIR}/fallback"
git -C "${SRCDIR}/fallback" remote set-url origin file:///missing-primary
printf '#!/bin/sh\necho v2\n' > "${WORK}/tool"
git_commit "$WORK" v2
git -C "$WORK" push -q "$BARE" main
mkdir -p "${DBDIR}/fallback"
printf '%s\n' "$V1" > "${DBDIR}/fallback/commit"
printf 'file:///missing-primary\nfile://%s\n' "$BARE" > "${DBDIR}/fallback/urls"
out=$( ( _update_standalone_package fallback "$V1" 1 1 1 1 ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "fallback fetch update succeeds" || fail "fallback update failed: $out"
echo "$out" | grep -q 'Primary fetch failed' && ok "primary fetch failure reported" || fail "no primary failure: $out"
echo "$out" | grep -q "Trying file://${BARE}" && ok "fallback URL tried" || fail "fallback URL missing: $out"
echo "$out" | grep -q 'would update' && ok "fallback update reaches dry-run" || fail "no dry-run after fallback: $out"

setup_flow_env
new_remote nofallback
git clone -q "$BARE" "${SRCDIR}/nofallback"
git -C "${SRCDIR}/nofallback" remote set-url origin file:///bad1
mkdir -p "${DBDIR}/nofallback"
printf 'file:///bad1\nfile:///bad2\n' > "${DBDIR}/nofallback/urls"
out=$( ( _update_standalone_package nofallback old 0 1 1 1 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"fetch failed for nofallback"* ]] \
    && ok "all fallback fetch failures abort update" || fail "fetch failure: $out"
echo "$out" | grep -q 'Trying file:///bad2 ... fail' && ok "failed fallback attempt logged" || fail "fallback log missing: $out"

setup_flow_env
new_remote sigupd
git clone -q "$BARE" "${SRCDIR}/sigupd"
printf '#!/bin/sh\necho v2\n' > "${WORK}/tool"
git_commit "$WORK" v2
git -C "$WORK" push -q "$BARE" main
mkdir -p "${DBDIR}/sigupd"
printf '%s\n' "$V1" > "${DBDIR}/sigupd/commit"
printf 'user@example ssh-ed25519 AAAAbogus\n' > "$SIGNERS_CONF"
out=$( ( _update_standalone_package sigupd "$V1" 0 1 1 0 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"unsigned/untrusted commit for sigupd"* ]] \
    && ok "unsigned update rejected" || fail "unsigned update accepted: $out"

setup_flow_env
new_remote promptupd
git clone -q "$BARE" "${SRCDIR}/promptupd"
mkdir -p "${DBDIR}/promptupd"
printf '%s\n' "$V1" > "${DBDIR}/promptupd/commit"
printf '# Makefile v2\n' >> "${WORK}/Makefile"
printf '#!/bin/sh\necho v2\n' > "${WORK}/tool"
git_commit "$WORK" v2
git -C "$WORK" push -q "$BARE" main
V2=$(git -C "$WORK" rev-parse HEAD)
out=$( ( _update_standalone_package promptupd "$V1" 0 0 1 1 <<< 'n' ) 2>&1 )
echo "$out" | grep -q 'Makefile changes for promptupd' && ok "Makefile diff shown on update" || fail "diff missing: $out"
echo "$out" | grep -q 'Skipped promptupd' && ok "update declined at prompt" || fail "no skip on update: $out"
[[ "$(tr -cd 'a-f0-9' < "${DBDIR}/promptupd/commit")" == "$V1" ]] \
    && ok "declined update keeps commit" || fail "commit changed"
out=$( ( _update_standalone_package promptupd "$V1" 0 0 1 1 <<< 'y' ) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Updated promptupd"* ]] \
    && ok "update accepted at prompt" || fail "prompt update failed: $out"
[[ "$("${SYSROOT}/usr/bin/promptupd")" == "v2" ]] \
    && ok "prompt update deployed new version" || fail "binary not updated"
[[ "$(tr -cd 'a-f0-9' < "${DBDIR}/promptupd/commit")" == "$V2" ]] \
    && ok "prompt update advanced commit" || fail "commit not advanced"

printf '#!/bin/sh\necho v3\n' > "${WORK}/tool"
git_commit "$WORK" v3
git -C "$WORK" push -q "$BARE" main
out=$( ( _update_standalone_package promptupd "$V2" 0 0 1 1 ) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Updated promptupd"* && "$out" != *"Makefile changes"* ]] \
    && ok "update without Makefile diff skips prompt" || fail "no-diff update: $out"
[[ "$("${SYSROOT}/usr/bin/promptupd")" == "v3" ]] \
    && ok "no-diff update deployed" || fail "no-diff binary stale"

setup_flow_env
new_remote depsupd
git clone -q "$BARE" "${SRCDIR}/depsupd"
mkdir -p "${DBDIR}/depsupd"
printf '%s\n' "$V1" > "${DBDIR}/depsupd/commit"
printf 'gitpkg:missing-dep\n' > "${WORK}/depends"
printf '#!/bin/sh\necho v2\n' > "${WORK}/tool"
git_commit "$WORK" v2
git -C "$WORK" push -q "$BARE" main
V2=$(git -C "$WORK" rev-parse HEAD)
out=$( ( _update_standalone_package depsupd "$V1" 0 1 0 1 <<< 'n' ) 2>&1 )
echo "$out" | grep -q 'Skipped depsupd' && ok "update declined on missing deps" || fail "deps decline: $out"
[[ "$(tr -cd 'a-f0-9' < "${DBDIR}/depsupd/commit")" == "$V1" ]] \
    && ok "declined deps update keeps commit" || fail "commit changed"
out=$( ( _update_standalone_package depsupd "$V1" 0 1 0 1 <<< 'y' ) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Updated depsupd"* ]] \
    && ok "update confirmed on missing deps" || fail "deps confirm update: $out"
[[ "$("${SYSROOT}/usr/bin/depsupd")" == "v2" ]] \
    && ok "confirmed deps update deployed" || fail "binary not updated"

out=$( pkg_main update --nosig --skip-inspect --nodeps 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"up to date"* ]] \
    && ok "update with no arguments checks installed packages" || fail "no-arg update: $out"

section "collection update branches"

setup_flow_env
COLREPO="${TMPDIR_TEST}/colrepo"
COLBARE="${TMPDIR_TEST}/colrepo.git"
init_git "$COLREPO"
mkdir -p "${COLREPO}/pkg1" "${COLREPO}/pkg2"
write_pkg_files "${COLREPO}/pkg1" pkg1 v1
write_pkg_files "${COLREPO}/pkg2" pkg2 v1
git_commit "$COLREPO" c1
git clone -q --bare "$COLREPO" "$COLBARE"
C1=$(git -C "$COLREPO" rev-parse HEAD)
git clone -q "$COLBARE" "${COLLECTIONSDIR}/coll"
mkdir -p "${DBDIR}/pkg1" "${DBDIR}/pkg2"
printf 'coll\n' > "${DBDIR}/pkg1/collection"
printf 'coll\n' > "${DBDIR}/pkg2/collection"
printf '%s\n' "$C1" > "${DBDIR}/pkg1/commit"
printf '%s\n' "$C1" > "${DBDIR}/pkg2/commit"
printf 'file://%s\n' "$COLBARE" > "${DBDIR}/pkg1/urls"
printf 'file://%s\n' "$COLBARE" > "${DBDIR}/pkg2/urls"

out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg1 coll "$C1" 0 1 1 1
) 2>&1 )
[[ "$out" == *"up to date"* && "$out" == *"(collection: coll)"* ]] \
    && ok "collection update up to date" || fail "collection up-to-date: $out"

printf 'extra\n' > "${COLREPO}/pkg2/extra"
git_commit "$COLREPO" c2
git -C "$COLREPO" push -q "$COLBARE" main
C2=$(git -C "$COLREPO" rev-parse HEAD)
out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg1 coll "$C1" 0 1 1 1
) 2>&1 )
echo "$out" | grep -q 'no subdir changes' && ok "collection update without subdir changes reported" || fail "no-subdir output: $out"
[[ "$(tr -cd 'a-f0-9' < "${DBDIR}/pkg1/commit")" == "$C2" ]] \
    && ok "collection commit advanced without redeploy" || fail "collection commit not advanced"

printf '# pkg1 v2\n' >> "${COLREPO}/pkg1/Makefile"
printf '#!/bin/sh\necho v2\n' > "${COLREPO}/pkg1/tool"
git_commit "$COLREPO" c3
git -C "${COLREPO}" push -q "$COLBARE" main
C3=$(git -C "${COLREPO}" rev-parse HEAD)
out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg1 coll "$C2" 1 1 1 1
) 2>&1 )
echo "$out" | grep -q 'would update, collection: coll' && ok "collection dry-run update" || fail "collection dry-run: $out"
[[ "$(tr -cd 'a-f0-9' < "${DBDIR}/pkg1/commit")" == "$C2" ]] \
    && ok "collection dry-run keeps commit" || fail "collection dry-run changed commit"

out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg1 coll "$C2" 0 0 1 1 <<< 'n'
) 2>&1 )
echo "$out" | grep -q 'Makefile changes for pkg1' && ok "collection Makefile diff shown" || fail "collection diff missing: $out"
echo "$out" | grep -q 'Skipped pkg1' && ok "collection update declined at prompt" || fail "collection decline: $out"

out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg1 coll "$C2" 0 0 1 1 <<< 'y'
) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Updated pkg1"* ]] \
    && ok "collection update confirmed at prompt" || fail "collection update failed: $out"
[[ "$("${SYSROOT}/usr/bin/pkg1")" == "v2" ]] && ok "collection package updated" || fail "collection binary stale"
[[ "$(tr -cd 'a-f0-9' < "${DBDIR}/pkg1/commit")" == "$C3" ]] \
    && ok "collection update commit advanced" || fail "collection commit stale"

# Missing collection cache is re-cloned before update
rm -rf "${COLLECTIONSDIR}/coll"
out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg2 coll "$C1" 0 1 1 1
) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Re-cloning collection coll"* && "$out" == *"Updated pkg2"* ]] \
    && ok "missing collection cache re-cloned for update" || fail "collection reclone: $out"
[[ "$("${SYSROOT}/usr/bin/pkg2")" == "v1" ]] && ok "collection package deployed after reclone" || fail "pkg2 missing"

# Primary collection fetch fails; fallback URL succeeds
printf '%s\n' "$C3" > "${DBDIR}/pkg2/commit"
git -C "${COLLECTIONSDIR}/coll" remote set-url origin file:///missing-primary
printf 'file:///missing-primary\nfile://%s\n' "$COLBARE" > "${DBDIR}/pkg2/urls"
out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg2 coll "$C3" 1 1 1 1
) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "collection fallback fetch succeeds" || fail "collection fallback failed: $out"
echo "$out" | grep -q 'Primary fetch failed for collection coll' \
    && ok "collection primary fetch failure reported" || fail "collection fetch notice missing: $out"
echo "$out" | grep -q 'Trying file:///missing-primary ... fail' && ok "collection fallback fail logged" || fail "collection fallback log: $out"

# All collection fetch attempts fail
git -C "${COLLECTIONSDIR}/coll" remote set-url origin file:///bad1
printf 'file:///bad1\nfile:///bad2\n' > "${DBDIR}/pkg2/urls"
out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg2 coll "$C3" 0 1 1 1
) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"fetch failed for collection coll"* ]] \
    && ok "collection fetch failure skips package" || fail "collection fetch fail: $out"

# Collection signature failure
git -C "${COLLECTIONSDIR}/coll" remote set-url origin "$COLBARE"
printf 'gitpkg:missing-dep\n' > "${COLREPO}/pkg2/depends"
printf '#!/bin/sh\necho v3\n' > "${COLREPO}/pkg2/tool"
git_commit "$COLREPO" c4
git -C "${COLREPO}" push -q "$COLBARE" main
C4=$(git -C "${COLREPO}" rev-parse HEAD)
printf 'user@example ssh-ed25519 AAAAbogus\n' > "$SIGNERS_CONF"
out=$( (
    declare -A _FETCHED_COLLECTIONS=()
    _update_collection_package pkg2 coll "$C3" 0 1 1 0
) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"unsigned/untrusted commit for pkg2 (collection: coll)"* ]] \
    && ok "unsigned collection update rejected" || fail "unsigned collection accepted: $out"

# Batch update fetches collection once
rm -f "$SIGNERS_CONF"
printf '%s\n' "$C3" > "${DBDIR}/pkg1/commit"
printf '%s\n' "$C4" > "${DBDIR}/pkg2/commit"
out=$( pkg_main update --nosig --skip-inspect --nodeps 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "batch collection update succeeds" || fail "batch collection update: $out"
[[ "$(echo "$out" | grep -c 'Fetching collection coll')" -le 1 ]] \
    && ok "collection fetched at most once per batch" || fail "collection fetched repeatedly: $out"

section "remove branches"

setup_flow_env
out=$( ( cmd_remove 0 0 0 ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg remove"* ]] && ok "remove usage" || fail "remove usage: $out"

out=$( ( cmd_remove 0 0 1 missing ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"one or more packages failed validation"* ]] \
    && ok "remove missing package rejected" || fail "missing remove: $out"

mkdir -p "${DBDIR}/syspkg"
printf 'usr/bin/syspkg\n' > "${DBDIR}/syspkg/files"
mkdir -p "${TMPDIR_TEST}/pacman-managed"
make_mock_in "${TMPDIR_TEST}/pacman-managed" pacman 'exit 0'
out=$( (
    PATH="${TMPDIR_TEST}/pacman-managed:${PATH}"
    cmd_remove 0 1 1 syspkg
) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"managed by the system package manager"* ]] \
    && ok "remove system-managed package rejected" || fail "system-managed removed: $out"

setup_flow_env
mkdir -p "${DBDIR}/target" "${DBDIR}/dependent" "${SYSROOT}/usr/bin" "${SYSROOT}/etc"
printf 'usr/bin/target\netc/keep.conf\n' > "${DBDIR}/target/files"
printf 'etc/keep.conf\n' > "${DBDIR}/target/backup"
printf 'gitpkg:target\n' > "${DBDIR}/dependent/depends"
printf 'old\n' > "${SYSROOT}/usr/bin/target"
printf 'keep\n' > "${SYSROOT}/etc/keep.conf"
out=$( ( cmd_remove 1 0 0 target ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "dry-run remove with reverse deps" || fail "dry-run remove failed: $out"
echo "$out" | grep -q 'following installed packages depend on target' \
    && ok "reverse dependency listed" || fail "reverse dep missing: $out"
echo "$out" | grep -q 'dependent' && ok "dependent package named" || fail "dependent name missing: $out"
echo "$out" | grep -q 'Would remove target' && ok "dry-run remove lists files" || fail "dry-run list missing: $out"
echo "$out" | grep -q '/etc/keep.conf  (backup — preserved)' \
    && ok "dry-run marks preserved backup" || fail "backup mark missing: $out"
echo "$out" | grep -q 'Use --nodeps to skip this check' \
    && ok "dry-run suggests --nodeps" || fail "nodeps hint missing: $out"
[[ -f "${SYSROOT}/usr/bin/target" ]] && ok "dry-run remove keeps files" || fail "dry-run removed file"

out=$( ( cmd_remove 0 0 0 target <<< 'n' ) 2>&1 )
echo "$out" | grep -q 'Aborted.' && ok "remove aborted on reverse dep prompt" || fail "remove abort missing: $out"
[[ -f "${SYSROOT}/usr/bin/target" ]] && ok "aborted remove keeps files" || fail "aborted remove deleted file"

out=$( ( cmd_remove 0 0 0 target <<< 'y' ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "remove confirmed past reverse dep prompt" || fail "confirmed remove failed: $out"
[[ ! -f "${SYSROOT}/usr/bin/target" ]] && ok "confirmed remove deletes binary" || fail "binary remains"
[[ -f "${SYSROOT}/etc/keep.conf" ]] && ok "remove preserves backup file" || fail "backup deleted"
[[ -d "${DBDIR}/dependent" ]] && ok "dependent package remains" || fail "dependent removed"
echo "$out" | grep -q 'Removed target' && ok "remove reports package removed" || fail "removed message missing: $out"

setup_flow_env
mkdir -p "${DBDIR}/plain" "${SRCDIR}/plain" "${SYSROOT}/usr/bin"
printf 'usr/bin/plain\n' > "${DBDIR}/plain/files"
printf 'old\n' > "${SYSROOT}/usr/bin/plain"
printf 'cached\n' > "${SRCDIR}/plain/file"
out=$( ( cmd_remove 0 0 1 plain <<< 'n' ) 2>&1 )
echo "$out" | grep -q 'Will remove plain (1 files)' && ok "remove confirmation count" || fail "remove count: $out"
echo "$out" | grep -q 'Aborted.' && ok "remove aborted at confirmation" || fail "confirmation abort missing: $out"
[[ -f "${SYSROOT}/usr/bin/plain" ]] && ok "declined remove keeps file" || fail "declined remove deleted file"

out=$( ( cmd_remove 0 0 1 plain <<< 'y' ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "remove confirmed privately" || fail "private remove failed: $out"
[[ ! -f "${SYSROOT}/usr/bin/plain" && ! -d "${SRCDIR}/plain" ]] \
    && ok "remove deletes binary and source cache" || fail "remove cleanup incomplete"

setup_flow_env
mkdir -p "${DBDIR}/collpkg" "${COLLECTIONSDIR}/coll/collpkg" "${SYSROOT}/usr/bin"
printf 'usr/bin/collpkg\n' > "${DBDIR}/collpkg/files"
printf 'coll\n' > "${DBDIR}/collpkg/collection"
printf 'x\n' > "${SYSROOT}/usr/bin/collpkg"
( cmd_remove 0 1 1 collpkg ) &>/dev/null
[[ -d "${COLLECTIONSDIR}/coll" ]] && ok "collection cache preserved on remove" || fail "collection cache removed"
[[ ! -d "${DBDIR}/collpkg" ]] && ok "collection package db entry removed" || fail "db entry remains"

summary
