#!/usr/bin/env bash
# Package library tests: signatures, URL/collection resolution, clone,
# staging/deploy, removal, checksums, package verification.
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

source "$(dirname "${BASH_SOURCE[0]}")/harness.sh"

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

init_repo() {
    local dir="$1"
    mkdir -p "$dir"
    git -c init.defaultBranch=main init -q "$dir"
    git -C "$dir" config user.name test
    git -C "$dir" config user.email test@test
    printf 'PREFIX = /usr\ninstall:\n\t@true\n' > "${dir}/Makefile"
    git_commit "$dir" initial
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

section "_build_signers_file"

setup_paths
rm -f "$SIGNERS_DEFAULT" "$SIGNERS_CONF"
combined=$(_build_signers_file)
[[ -f "$combined" ]] && ok "creates combined file" || fail "combined file missing"
[[ ! -s "$combined" ]] && ok "empty signer config produces empty file" || fail "unexpected content: $(cat "$combined")"
rm -f "$combined"

printf '# default comment\n\ndefault@example ssh-ed25519 AAAA\n' > "$SIGNERS_DEFAULT"
printf '# user comment\nuser@example ssh-rsa BBBB\n' > "$SIGNERS_CONF"
combined=$(_build_signers_file)
content=$(cat "$combined")
[[ "$content" == *"default@example"* && "$content" == *"user@example"* ]] \
    && ok "combined includes both signer files" || fail "combined content: $content"
[[ "$content" != *"comment"* ]] && ok "signer comments skipped" || fail "comment leaked: $content"
rm -f "$combined"

section "_verify_signature"

setup_paths
rm -f "$SIGNERS_DEFAULT" "$SIGNERS_CONF"
( _verify_signature "$TMPDIR_TEST" ) >/dev/null 2>&1
[[ $? -eq 0 ]] && ok "no keys means verification inactive" || fail "verification failed without keys"

REPO="${TMPDIR_TEST}/signedrepo"
init_repo "$REPO"
printf 'user@example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBogus\n' > "$SIGNERS_CONF"
out=$( ( _verify_signature "$REPO" HEAD ) 2>&1 )
rc=$?
[[ $rc -ne 0 ]] && ok "unsigned commit rejected" || fail "unsigned commit accepted"
[[ "$out" == *"NOT signed by a trusted key"* ]] \
    && ok "unsigned commit warning" || fail "wrong warning: $out"

if command -v ssh-keygen &>/dev/null; then
    KEY="${TMPDIR_TEST}/signing_key"
    ssh-keygen -q -t ed25519 -N '' -f "$KEY" >/dev/null 2>&1
    printf 'user@example %s\n' "$(cat "${KEY}.pub")" > "$SIGNERS_CONF"
    REPO2="${TMPDIR_TEST}/goodsignrepo"
    mkdir -p "$REPO2"
    git -c init.defaultBranch=main init -q "$REPO2"
    git -C "$REPO2" config user.name test
    git -C "$REPO2" config user.email test@test
    git -C "$REPO2" config gpg.format ssh
    git -C "$REPO2" config user.signingkey "$KEY"
    printf 'PREFIX = /usr\ninstall:\n\t@true\n' > "${REPO2}/Makefile"
    git -C "$REPO2" add -A
    git -C "$REPO2" commit -q -S -m signed
    out=$( ( _verify_signature "$REPO2" HEAD ) 2>&1 )
    rc=$?
    [[ $rc -eq 0 ]] && ok "signed commit accepted" || fail "signed commit rejected: $out"
    [[ "$out" == *"Signature: verified (user@example)"* ]] \
        && ok "verified signer principal reported" || fail "unexpected output: $out"
fi

section "_resolve_urls"

setup_paths
rm -f "$REPOS_CONF" "$MIRRORLIST"
out=$(_resolve_urls foo)
[[ -z "$out" ]] && ok "no configs yields no URLs" || fail "unexpected URLs: $out"

printf '# repo list\n\nhttps://a.example/\nhttps://b.example\n' > "$REPOS_CONF"
printf 'https://b.example/\n# mirror\nhttps://m.example\n' > "$MIRRORLIST"
out=$(_resolve_urls foo)
expected=$'https://a.example/foo\nhttps://b.example/foo\nhttps://m.example/foo'
[[ "$out" == "$expected" ]] \
    && ok "repos and mirrors combined, normalized, deduplicated" \
    || fail "wrong URLs: $out"

section "_load_collections"

setup_paths
rm -f "$COLLECTIONS_CONF" "$COLLECTIONS_LIST"
out=$(_load_collections)
[[ -z "$out" ]] && ok "no collections configured" || fail "unexpected collections: $out"

printf '# user collections\n\ncoll1\ncoll2\ncoll1\n' > "$COLLECTIONS_CONF"
printf '# default collections\ncoll2\ncoll3\n' > "$COLLECTIONS_LIST"
out=$(_load_collections)
[[ "$out" == $'coll1\ncoll2\ncoll3' ]] \
    && ok "user and default collections merged and deduplicated" \
    || fail "wrong collections: $out"

section "_clone_to"

setup_paths
REMOTE="${TMPDIR_TEST}/remote"
init_repo "$REMOTE"
bare="${TMPDIR_TEST}/remote.git"
git clone -q --bare "$REMOTE" "$bare"
dest="${TMPDIR_TEST}/cloned"
_clone_to "$dest" "file://${TMPDIR_TEST}/missing" "file://${bare}" > "${TMPDIR_TEST}/clone.out" 2>&1
rc=$?
out=$(cat "${TMPDIR_TEST}/clone.out")
[[ $rc -eq 0 ]] && ok "clone falls back to next URL" || fail "clone failed: $out"
[[ -f "${dest}/Makefile" ]] && ok "destination populated" || fail "destination missing Makefile"
[[ "$CLONE_SUCCESS_URL" == "file://${bare}" ]] && ok "successful URL recorded" || fail "wrong URL: $CLONE_SUCCESS_URL"
[[ "$out" == *"fail"* && "$out" == *"ok"* ]] && ok "clone attempts reported" || fail "missing attempt output: $out"

dest2="${TMPDIR_TEST}/cloned-fail"
CLONE_SUCCESS_URL="keep"
_clone_to "$dest2" "file://${TMPDIR_TEST}/nope" > "${TMPDIR_TEST}/clonefail.out" 2>&1
rc=$?
out=$(cat "${TMPDIR_TEST}/clonefail.out")
[[ $rc -ne 0 ]] && ok "all clone URLs failing returns 1" || fail "clone unexpectedly succeeded"
[[ ! -e "$dest2" ]] && ok "failed destination cleaned" || fail "failed destination remains"
[[ "$CLONE_SUCCESS_URL" == "keep" ]] && ok "failed clone leaves success URL unchanged" || fail "URL changed"

section "_clone"

setup_paths
src="${SRCDIR}/pkg"
_clone pkg "file://${bare}" > "${TMPDIR_TEST}/cl.out" 2>&1
rc=$?
out=$(cat "${TMPDIR_TEST}/cl.out")
[[ $rc -eq 0 && -d "$src" ]] && ok "_clone populates source dir" || fail "_clone failed: $out"

mkdir -p "${DBDIR}/pkg"
out=$( ( _clone pkg "file://${bare}" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"source already exists"* ]] \
    && ok "existing source rejected" || fail "existing source accepted: $out"

rm -rf "$src" "${DBDIR}/pkg"
mkdir -p "$src"
printf 'stale\n' > "${src}/old"
_clone pkg "file://${TMPDIR_TEST}/missing" > "${TMPDIR_TEST}/clfail.out" 2>&1
rc=$?
out=$(cat "${TMPDIR_TEST}/clfail.out")
[[ "$out" == *"Cleaning stale source cache"* ]] \
    && ok "stale source cache cleaned" || fail "stale message missing: $out"
[[ $rc -ne 0 && ! -e "$src" ]] && ok "failed clone removes stale source" || fail "stale source remains"
[[ "$CLONE_SUCCESS_URL" == "" ]] && ok "failed clone clears success URL" || fail "URL not cleared"

section "_find_in_collections"

setup_paths
out=$( _find_in_collections pkg 0 2>&1 )
rc=$?
[[ $rc -ne 0 && -z "$_FOUND_COLLECTION" ]] && ok "no collections returns failure" || fail "unexpected match"

# Cached collection with a package Makefile
COLL="${COLLECTIONSDIR}/coll"
mkdir -p "${COLL}/pkg" "${COLL}/.git"
printf 'PREFIX = /usr\n' > "${COLL}/pkg/Makefile"
printf 'coll\n' > "$COLLECTIONS_CONF"
_find_in_collections pkg 0
[[ $? -eq 0 && "$_FOUND_COLLECTION" == "coll" ]] && ok "cached collection match" || fail "cached collection not found"
[[ "$_FOUND_WORKDIR" == "${COLL}/pkg" && "$_FOUND_GITDIR" == "$COLL" ]] \
    && ok "match paths recorded" || fail "wrong paths: $_FOUND_WORKDIR $_FOUND_GITDIR"

# Cached collection without this package, do_fetch=0
rm -rf "${COLL}/pkg"
( _find_in_collections pkg 0 ) &>/dev/null
[[ $? -ne 0 ]] && ok "do_fetch=0 does not fetch" || fail "unexpected fetch match"

# Cached collection updated upstream, do_fetch=1
WORK="${TMPDIR_TEST}/collwork"
git clone -q --bare "$REMOTE" "${TMPDIR_TEST}/coll.git"
git -c init.defaultBranch=main clone -q "${TMPDIR_TEST}/coll.git" "$WORK"
mkdir -p "${WORK}/pkg"
printf 'PREFIX = /usr\n' > "${WORK}/pkg/Makefile"
git_commit "$WORK" "add pkg"
git -C "$WORK" push -q origin main
rm -rf "${COLL}/.git"
git clone -q "${TMPDIR_TEST}/coll.git" "$COLL"
_find_in_collections pkg 1 > "${TMPDIR_TEST}/find.out" 2>&1
rc=$?
out=$(cat "${TMPDIR_TEST}/find.out")
[[ $rc -eq 0 && "$_FOUND_COLLECTION" == "coll" ]] \
    && ok "cached collection fetches upstream package" || fail "fetch match failed: $out"
[[ -f "${COLL}/pkg/Makefile" ]] && ok "collection reset to origin" || fail "collection not reset"

# Missing collection cache cloned from configured source
setup_paths
mkdir -p "${TMPDIR_TEST}/repos"
mkdir -p "${TMPDIR_TEST}/repos/coll2/pkg"
printf 'PREFIX = /usr\n' > "${TMPDIR_TEST}/repos/coll2/pkg/Makefile"
git -c init.defaultBranch=main init -q "${TMPDIR_TEST}/repos/coll2"
git -C "${TMPDIR_TEST}/repos/coll2" config user.name test
git -C "${TMPDIR_TEST}/repos/coll2" config user.email test@test
git_commit "${TMPDIR_TEST}/repos/coll2" init
printf 'file://%s\n' "${TMPDIR_TEST}/repos" > "$REPOS_CONF"
printf 'coll2\n' > "$COLLECTIONS_CONF"
_find_in_collections pkg 1 > "${TMPDIR_TEST}/find2.out" 2>&1
rc=$?
out=$(cat "${TMPDIR_TEST}/find2.out")
[[ $rc -eq 0 && "$_FOUND_COLLECTION" == "coll2" ]] \
    && ok "missing collection cache cloned and searched" || fail "collection clone failed: $out"
[[ "$_FOUND_WORKDIR" == "${COLLECTIONSDIR}/coll2/pkg" ]] \
    && ok "cloned collection workdir set" || fail "wrong workdir: $_FOUND_WORKDIR"

section "_check_package_deps"

setup_paths
WORKDIR="${TMPDIR_TEST}/pkgdeps"
mkdir -p "$WORKDIR"
( _check_package_deps "$WORKDIR" ) &>/dev/null
[[ $? -eq 0 ]] && ok "no depends file passes" || fail "no depends failed"

printf '# comment\n\nsystem:\ngitpkg:\nsystem:bash\nunknown:thing\n' > "${WORKDIR}/depends"
out=$( _check_package_deps "$WORKDIR" 2>&1 )
rc=$?
[[ $rc -eq 0 && -z "$out" ]] && ok "satisfied and blank deps ignored" || fail "unexpected: $out"

printf 'gitpkg:missing-dep\n' > "${WORKDIR}/depends"
out=$( _check_package_deps "$WORKDIR" 2>&1 )
rc=$?
[[ $rc -ne 0 ]] && ok "missing gitpkg dependency fails" || fail "missing gitpkg dep passed"
[[ "$out" == *"[gitpkg]"* && "$out" == *"missing-dep"* ]] \
    && ok "gitpkg dependency reported" || fail "missing report: $out"

mkdir -p "${DBDIR}/missing-dep"
( _check_package_deps "$WORKDIR" ) &>/dev/null
[[ $? -eq 0 ]] && ok "installed gitpkg dependency satisfies" || fail "installed dep rejected"

printf 'system:definitely-not-a-real-command-xyz\n' > "${WORKDIR}/depends"
out=$( _check_package_deps "$WORKDIR" 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"[system]"* && "$out" == *"pacman -S"* ]] \
    && ok "missing system dependency reported" || fail "system dep: $out"

mkdir -p "${TMPDIR_TEST}/pacman-ok"
make_mock_in "${TMPDIR_TEST}/pacman-ok" pacman 'exit 0'
( PATH="${TMPDIR_TEST}/pacman-ok:${PATH}"; _check_package_deps "$WORKDIR" ) &>/dev/null
[[ $? -eq 0 ]] && ok "package manager query satisfies system dependency" || fail "pacman satisfaction failed"

section "_check_reverse_deps"

setup_paths
( _check_reverse_deps target ) >/dev/null
[[ $? -eq 0 ]] && ok "no dependents returns 0" || fail "no dependents returned failure"

mkdir -p "${DBDIR}/pkg1" "${DBDIR}/pkg2" "${DBDIR}/pkg3" "${DBDIR}/pkg4" "${DBDIR}/pkg5" "${DBDIR}/target"
printf 'gitpkg:target\n' > "${DBDIR}/pkg2/depends"
printf 'gitpkg:other\n' > "${DBDIR}/pkg5/depends"
printf 'gitpkg:target\n' > "${DBDIR}/target/depends"
printf 'coll\n' > "${DBDIR}/pkg3/collection"
mkdir -p "${COLLECTIONSDIR}/coll/pkg3"
printf 'gitpkg:target\n' > "${COLLECTIONSDIR}/coll/pkg3/depends"
mkdir -p "${SRCDIR}/pkg4"
printf 'gitpkg:target\n' > "${SRCDIR}/pkg4/depends"

out=$( _check_reverse_deps target )
rc=$?
[[ $rc -ne 0 ]] && ok "dependents return failure" || fail "dependents returned success"
for p in pkg2 pkg3 pkg4; do
    echo "$out" | grep -qx "$p" && ok "$p listed as dependent" || fail "$p missing: $out"
done
for p in pkg1 pkg5 target; do
    echo "$out" | grep -qx "$p" && fail "$p wrongly listed" || ok "$p not listed"
done

section "_stage_and_deploy basic"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
PKGSRC="${SRCDIR}/basic"
init_repo "$PKGSRC"
cat > "${PKGSRC}/Makefile" <<'MK'
PREFIX = /usr
build:
	@printf '#!/bin/sh\necho built-v1\n' > "$(CURDIR)/tool"
	@chmod +x "$(CURDIR)/tool"
install:
	install -Dm755 tool $(DESTDIR)$(PREFIX)/bin/basic
	install -Dm644 conf $(DESTDIR)/etc/basic.conf
	ln -sf basic $(DESTDIR)$(PREFIX)/bin/basic-link
MK
printf '#!/bin/sh\necho built-v1\n' > "${PKGSRC}/tool"
printf 'conf-v1\n' > "${PKGSRC}/conf"
git_commit "$PKGSRC" basic
out=$( ( _stage_and_deploy basic 0 "$PKGSRC" "$PKGSRC" ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "stage and deploy succeeds" || fail "stage/deploy failed: $out"
[[ -x "${SYSROOT}/usr/bin/basic" ]] && ok "binary deployed executable" || fail "binary missing"
[[ "$("${SYSROOT}/usr/bin/basic")" == "built-v1" ]] && ok "build artifact deployed" || fail "wrong output"
[[ -L "${SYSROOT}/usr/bin/basic-link" ]] && ok "symlink deployed" || fail "symlink missing"
[[ "$(cat "${SYSROOT}/etc/basic.conf")" == "conf-v1" ]] && ok "config deployed" || fail "config wrong"
[[ -f "${DBDIR}/basic/files" && -f "${DBDIR}/basic/checksums" && -f "${DBDIR}/basic/commit" ]] \
    && ok "database metadata written" || fail "database metadata missing"
grep -q 'usr/bin/basic-link$' "${DBDIR}/basic/files" && ok "symlink tracked" || fail "symlink untracked"
grep -q "^SYMLINK	usr/bin/basic-link	basic$" "${DBDIR}/basic/checksums" \
    && ok "symlink checksum recorded" || fail "symlink checksum missing"
grep -q 'etc/basic.conf$' "${DBDIR}/basic/files" && ok "config tracked" || fail "config untracked"

section "_stage_and_deploy dry-run"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
mkdir -p "${SYSROOT}/usr/bin"
printf 'old\n' > "${SYSROOT}/usr/bin/dryrun"
printf 'system-conf\n' > "${SYSROOT}/etc/dryrun.conf"
PKGSRC="${SRCDIR}/dryrun"
init_repo "$PKGSRC"
cat > "${PKGSRC}/Makefile" <<'MK'
PREFIX = /usr
install:
	install -Dm755 tool $(DESTDIR)$(PREFIX)/bin/dryrun
	install -Dm644 conf $(DESTDIR)/etc/dryrun.conf
	install -Dm644 new $(DESTDIR)/etc/dryrun-new.conf
MK
printf '#!/bin/sh\necho new\n' > "${PKGSRC}/tool"
printf 'new-conf\n' > "${PKGSRC}/conf"
printf 'brand-new\n' > "${PKGSRC}/new"
printf 'etc/dryrun.conf\n' > "${PKGSRC}/backup"
git_commit "$PKGSRC" dryrun
out=$( ( _stage_and_deploy dryrun 1 "$PKGSRC" "$PKGSRC" ) 2>&1 )
rc=$?
[[ $rc -eq 1 ]] && ok "dry run returns 1" || fail "dry run returned $rc"
echo "$out" | grep -q "Would deploy 3 files" && ok "dry run file count" || fail "missing count: $out"
echo "$out" | grep -q "/usr/bin/dryrun  (overwrite)" && ok "dry run overwrite reported" || fail "overwrite missing: $out"
echo "$out" | grep -q "/etc/dryrun.conf  (backup — existing preserved)" \
    && ok "dry run preserved backup reported" || fail "backup line missing: $out"
echo "$out" | grep -q "/etc/dryrun-new.conf" && ok "dry run new file listed" || fail "new line missing: $out"
[[ ! -d "${DBDIR}/dryrun" ]] && ok "dry run creates no dbdir" || fail "dry run created dbdir"
[[ "$(cat "${SYSROOT}/usr/bin/dryrun")" == "old" ]] \
    && ok "dry run leaves system file unchanged" || fail "dry run modified file"

section "_stage_and_deploy backup handling"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
PKGSRC="${SRCDIR}/backup"
init_repo "$PKGSRC"
cat > "${PKGSRC}/Makefile" <<'MK'
PREFIX = /usr
install:
	install -Dm755 tool $(DESTDIR)$(PREFIX)/bin/backpkg
	install -Dm644 conf $(DESTDIR)/etc/backpkg.conf
MK
printf '#!/bin/sh\necho one\n' > "${PKGSRC}/tool"
printf 'pkg-conf-v1\n' > "${PKGSRC}/conf"
printf '# backup list\n\netc/backpkg.conf\n' > "${PKGSRC}/backup"
git_commit "$PKGSRC" v1
( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" ) &>/dev/null
[[ "$(cat "${SYSROOT}/etc/backpkg.conf")" == "pkg-conf-v1" ]] \
    && ok "first deploy installs absent backup file" || fail "backup file not deployed"
[[ -s "${DBDIR}/backpkg/backup_checksums" ]] \
    && ok "backup checksum recorded" || fail "backup checksum missing"

printf 'pkg-conf-v1\n' > "${PKGSRC}/conf"
git_commit "$PKGSRC" v1b
out=$( ( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "reinstall with identical backup succeeds" || fail "reinstall failed: $out"
[[ "$out" != *"modified"* ]] && ok "unchanged backup file not warned" || fail "unexpected warning: $out"

printf 'pkg-conf-v2\n' > "${PKGSRC}/conf"
printf '#!/bin/sh\necho two\n' > "${PKGSRC}/tool"
git_commit "$PKGSRC" v2
( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" ) &>/dev/null
[[ "$(cat "${SYSROOT}/etc/backpkg.conf")" == "pkg-conf-v2" ]] \
    && ok "unmodified backup file overwritten on update" || fail "backup not updated"
out=$( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" 2>&1 )
[[ -s "${DBDIR}/backpkg/backup_checksums" ]] && ok "backup checksum refreshed" || fail "backup checksum missing"

printf 'user-modified\n' > "${SYSROOT}/etc/backpkg.conf"
printf 'pkg-conf-v3\n' > "${PKGSRC}/conf"
git_commit "$PKGSRC" v3
out=$( ( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" ) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "update with user-modified backup succeeds" || fail "update failed: $out"
[[ "$(cat "${SYSROOT}/etc/backpkg.conf")" == "user-modified" ]] \
    && ok "user-modified file preserved" || fail "user file overwritten"
[[ "$(cat "${SYSROOT}/etc/backpkg.conf.gitpkg.new")" == "pkg-conf-v3" ]] \
    && ok "new backup version written alongside" || fail "new version missing"
echo "$out" | grep -q "warning: /etc/backpkg.conf was modified" \
    && ok "modified backup warning printed" || fail "warning missing: $out"

rm -f "${SYSROOT}/etc/backpkg.conf"
printf 'pkg-conf-v4\n' > "${PKGSRC}/conf"
git_commit "$PKGSRC" v4
( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" ) &>/dev/null
[[ "$(cat "${SYSROOT}/etc/backpkg.conf")" == "pkg-conf-v4" ]] \
    && ok "absent backup file redeployed" || fail "absent backup not deployed"

# Backup entry that is staged as a symlink uses normal symlink deploy
printf 'etc/backpkg.link\n' >> "${PKGSRC}/backup"
cat > "${PKGSRC}/Makefile" <<'MK'
PREFIX = /usr
install:
	install -Dm755 tool $(DESTDIR)$(PREFIX)/bin/backpkg
	install -Dm644 conf $(DESTDIR)/etc/backpkg.conf
	ln -sf backpkg.conf $(DESTDIR)/etc/backpkg.link
MK
git_commit "$PKGSRC" link
( _stage_and_deploy backpkg 0 "$PKGSRC" "$PKGSRC" ) &>/dev/null
[[ -L "${SYSROOT}/etc/backpkg.link" ]] && ok "backup symlink deployed as symlink" || fail "backup symlink missing"

section "_stage_and_deploy validation failures"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
PKGSRC="${SRCDIR}/badlink"
init_repo "$PKGSRC"
cat > "${PKGSRC}/Makefile" <<'MK'
PREFIX = /usr
install:
	install -d $(DESTDIR)$(PREFIX)/bin
	ln -s ../../etc/passwd $(DESTDIR)$(PREFIX)/bin/badlink
MK
git_commit "$PKGSRC" badlink
out=$( ( _stage_and_deploy badlink 0 "$PKGSRC" "$PKGSRC" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"symlinks contain path traversal"* ]] \
    && ok "traversal symlink rejected" || fail "bad symlink accepted: $out"
[[ ! -d "${DBDIR}/badlink" ]] && ok "failed validation creates no dbdir" || fail "dbdir created"

PKGSRC="${SRCDIR}/emptyinst"
init_repo "$PKGSRC"
cat > "${PKGSRC}/Makefile" <<'MK'
install:
	@true
MK
git_commit "$PKGSRC" empty
out=$( ( _stage_and_deploy emptyinst 0 "$PKGSRC" "$PKGSRC" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"make install produced no files"* ]] \
    && ok "empty install rejected" || fail "empty install accepted: $out"

PKGSRC="${SRCDIR}/badfilelist"
init_repo "$PKGSRC"
printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm644 conf $(DESTDIR)/etc/badfilelist.conf\n' > "${PKGSRC}/Makefile"
printf 'x\n' > "${PKGSRC}/conf"
git_commit "$PKGSRC" badfilelist
out=$( (
    _validate_filelist() { return 1; }
    _stage_and_deploy badfilelist 0 "$PKGSRC" "$PKGSRC"
) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"filelist contains dangerous paths"* ]] \
    && ok "dangerous filelist rejected" || fail "bad filelist accepted: $out"
[[ ! -d "${DBDIR}/badfilelist" ]] && ok "filelist rejection creates no dbdir" || fail "dbdir created"

section "_remove_tracked"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mkdir -p "${SYSROOT}/opt/removeme"
mk_sysroot "$SYSROOT"
printf 'reg\n' > "${SYSROOT}/usr/bin/reg"
ln -sf reg "${SYSROOT}/usr/bin/sym"
printf 'preserved\n' > "${SYSROOT}/etc/preserved.conf"
printf 'x\n' > "${SYSROOT}/opt/removeme/file"
mkdir -p "${DBDIR}/rt"
printf '# comment\n\netc/preserved.conf\n' > "${DBDIR}/rt/backup"
printf 'usr/bin/reg\nusr/bin/sym\nusr/bin/missing\netc/preserved.conf\nopt/removeme/file\n../evil\n\n' \
    > "${DBDIR}/rt/files"
out=$( _remove_tracked rt 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "remove_tracked succeeds" || fail "remove_tracked failed: $out"
[[ ! -e "${SYSROOT}/usr/bin/reg" && ! -L "${SYSROOT}/usr/bin/sym" ]] \
    && ok "regular file and symlink removed" || fail "files remain"
[[ -f "${SYSROOT}/etc/preserved.conf" ]] && ok "backup file preserved" || fail "backup removed"
[[ ! -d "${SYSROOT}/opt/removeme" ]] && ok "empty non-protected dir removed" || fail "dir remains"
[[ -d "${SYSROOT}/usr/bin" ]] && ok "protected dir kept" || fail "protected dir removed"
echo "$out" | grep -q "Keeping /etc/preserved.conf (backup)" \
    && ok "backup preservation reported" || fail "preserve message missing"
echo "$out" | grep -q "Preserved 1 backup file" \
    && ok "preserved count reported" || fail "preserved count missing"
echo "$out" | grep -q "Removed 3 file(s)" \
    && ok "removed count reported" || fail "removed count wrong: $out"

out=$( _remove_tracked missing 2>&1 )
[[ $? -eq 0 && -z "$out" ]] && ok "missing filelist is silent no-op" || fail "missing filelist output: $out"

section "_record_checksums"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
mkdir -p "${SYSROOT}/usr/bin" "${DBDIR}/ck"
printf 'hello\n' > "${SYSROOT}/usr/bin/hello"
ln -sf hello "${SYSROOT}/usr/bin/link"
printf 'usr/bin/hello\nusr/bin/link\nusr/bin/missing\n\n' > "${DBDIR}/ck/files"
_record_checksums "${DBDIR}/ck"
grep -q "^SYMLINK	usr/bin/link	hello$" "${DBDIR}/ck/checksums" \
    && ok "symlink checksum recorded" || fail "wrong checksums: $(cat "${DBDIR}/ck/checksums")"
grep -q "^[a-f0-9]\{64\}	usr/bin/hello$" "${DBDIR}/ck/checksums" \
    && ok "file checksum recorded" || fail "file checksum missing"
grep -q "missing" "${DBDIR}/ck/checksums" && fail "missing file recorded" || ok "missing file skipped"

section "_verify_package"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
mkdir -p "${SYSROOT}/usr/bin"
out=$( ( _verify_package notinstalled ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"is not installed"* ]] && ok "verify missing package fails" || fail "missing package: $out"

mkdir -p "${DBDIR}/vp"
out=$( _verify_package vp 2>&1 )
rc=$?
[[ $rc -eq 1 && "$out" == *"no checksums recorded"* ]] \
    && ok "verify without checksums fails" || fail "no checksum case: $out"

printf '#!/bin/sh\n' > "${SYSROOT}/usr/bin/tool"
ln -sf tool "${SYSROOT}/usr/bin/tool-link"
hash=$(sha256sum "${SYSROOT}/usr/bin/tool" | awk '{print $1}')
printf '%s	usr/bin/tool\nSYMLINK	usr/bin/tool-link	tool\n' "$hash" > "${DBDIR}/vp/checksums"
out=$( _verify_package vp 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"vp: OK"* ]] && ok "verify valid package passes" || fail "valid package: $out"

printf 'changed\n' >> "${SYSROOT}/usr/bin/tool"
out=$( _verify_package vp 2>&1 )
rc=$?
[[ $rc -eq 1 && "$out" == *"MODIFIED: /usr/bin/tool"* ]] \
    && ok "modified file detected" || fail "modified not detected: $out"

rm -f "${SYSROOT}/usr/bin/tool"
out=$( _verify_package vp 2>&1 )
rc=$?
[[ $rc -eq 1 && "$out" == *"MISSING:  /usr/bin/tool"* ]] \
    && ok "missing file detected" || fail "missing not detected: $out"

ln -sf other "${SYSROOT}/usr/bin/tool-link"
printf 'changed\n' > "${SYSROOT}/usr/bin/tool"
out=$( _verify_package vp 2>&1 )
rc=$?
[[ $rc -eq 1 && "$out" == *"SYMLINK CHANGED: /usr/bin/tool-link (tool -> other)"* ]] \
    && ok "changed symlink detected" || fail "changed symlink not detected: $out"

rm -f "${SYSROOT}/usr/bin/tool-link"
printf '#!/bin/sh\n' > "${SYSROOT}/usr/bin/tool"
out=$( _verify_package vp 2>&1 )
rc=$?
[[ $rc -eq 1 && "$out" == *"MISSING SYMLINK: /usr/bin/tool-link"* ]] \
    && ok "missing symlink detected" || fail "missing symlink not detected: $out"

section "_verify_permissions with SYSROOT"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
out=$( _verify_permissions 0 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "healthy sysroot permissions pass" || fail "healthy permissions failed: $out"
[[ "$out" == *"OK: /usr 755"* ]] && ok "matching mode reported" || fail "OK line missing: $out"

chmod 700 "${SYSROOT}/etc"
out=$( _verify_permissions 0 2>&1 )
rc=$?
[[ $rc -eq 1 && "$out" == *"/etc has mode 700, expected 755"* ]] \
    && ok "anomaly detected in sysroot" || fail "anomaly missed: $out"
out=$( _verify_permissions 1 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Repaired 1, failed 0."* ]] \
    && ok "sysroot anomaly repaired" || fail "repair failed: $out"
[[ "$(stat -c %a "${SYSROOT}/etc")" == "755" ]] && ok "mode restored" || fail "mode not restored"
chmod 755 "$SYSROOT"

section "_show_makefile"

setup_paths
printf '\033[31mred\033[0m line\n' > "${TMPDIR_TEST}/Makefile"
out=$( _show_makefile "${TMPDIR_TEST}/Makefile" 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"red line"* && "$out" != *$'\033'* ]] \
    && ok "makefile shown with escapes stripped" || fail "makefile output: $out"

out=$( ( _show_makefile "${TMPDIR_TEST}/missing" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"no Makefile found"* ]] \
    && ok "missing makefile rejected" || fail "missing makefile accepted: $out"

summary
