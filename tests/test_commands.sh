#!/usr/bin/env bash
# gitpkg command tests: CLI parsing, config management, search, files,
# inspect, verify, status, list, and command branches.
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

make_pkg_work() {
    local dir="$1" name="$2" ver="$3"
    init_git "$dir"
    cat > "${dir}/Makefile" <<MK
PREFIX = /usr
install:
	install -Dm755 tool \$(DESTDIR)\$(PREFIX)/bin/${name}
MK
    printf '#!/bin/sh\necho %s\n' "$ver" > "${dir}/tool"
    chmod +x "${dir}/tool"
    git_commit "$dir" "$ver"
}

run_cmd() (
    _install_traps
    "$@"
)

section "CLI parsing"

out=$( ( main --version ) 2>&1 )
[[ "$out" == "gitpkg v${VERSION}" ]] && ok "--version prints version" || fail "--version: $out"

out=$( ( main --help ) 2>&1 )
rc=$?
[[ $rc -eq 0 && "$out" == *"Usage: gitpkg"* && "$out" == *"-V, --version"* ]] \
    && ok "--help prints help" || fail "--help failed: $out"

out=$( ( main ) 2>&1 )
[[ "$out" == *"Usage: gitpkg"* ]] && ok "no command prints help" || fail "no command: $out"

out=$( ( main list --bogus ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"unknown option: --bogus"* ]] \
    && ok "unknown option rejected" || fail "unknown option accepted: $out"

setup_paths
( main repo-list --clone-timeout 10 --fetch-timeout 5 --status-timeout 3 \
    -n -y --fix --skip-inspect --needed --nodeps --nosig ) > "${TMPDIR_TEST}/cli.out" 2>&1
rc=$?
[[ $rc -eq 0 ]] && ok "all boolean and timeout options parse" || fail "option parse failed: $(cat "${TMPDIR_TEST}/cli.out")"

out=$( (
    main repo-list -n -y --fix --skip-inspect --needed --nodeps --nosig \
        --clone-timeout 10 --fetch-timeout 5 --status-timeout 3
    printf '%s %s %s %s %s %s %s %s %s %s\n' \
        "$DRY_RUN" "$YES" "$FIX" "$SKIP_INSPECT" "$NEEDED" "$NODEPS" "$NOSIG" \
        "$CLONE_TIMEOUT" "$FETCH_TIMEOUT" "$STATUS_TIMEOUT"
) 2>&1 )
echo "$out" | grep -q '1 1 1 1 1 1 1 10 5 3' \
    && ok "parsed option values stored" || fail "wrong option values: $out"

out=$( ( main repo-list --clone-timeout abc ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"--clone-timeout requires a numeric value"* ]] \
    && ok "non-numeric timeout rejected" || fail "bad timeout accepted: $out"

out=$( ( main unknown-command ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"unknown command: unknown-command"* ]] \
    && ok "unknown command rejected" || fail "unknown command accepted: $out"

section "repo commands"

setup_paths
out=$( cmd_repo_list 2>&1 )
[[ "$out" == *"No sources configured"* ]] && ok "empty repo list message" || fail "empty repo list: $out"

out=$( ( cmd_repo_add ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg repo-add"* ]] && ok "repo-add usage" || fail "repo-add usage: $out"

out=$( ( cmd_repo_add "ftp://bad.example" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"invalid URL"* ]] && ok "repo-add rejects non-http URL" || fail "invalid URL accepted: $out"

out=$( cmd_repo_add "https://a.example/" 2>&1 )
[[ $? -eq 0 && "$out" == *"Added repository: https://a.example"* ]] \
    && ok "repo-add trims trailing slash" || fail "repo-add failed: $out"
grep -qx 'https://a.example' "$REPOS_CONF" && ok "repo written to repos.conf" || fail "repo not written"
[[ "$(stat -c %a "$REPOS_CONF")" == "644" ]] && ok "repo config mode 644" || fail "repo config mode wrong"

out=$( ( cmd_repo_add "https://a.example" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"already added"* ]] && ok "duplicate repo rejected" || fail "duplicate repo accepted: $out"

printf 'https://m.local\n' > "$MIRRORLIST"
out=$( ( cmd_repo_add "https://m.local" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"already exists in mirrorlist"* ]] \
    && ok "repo in mirrorlist rejected" || fail "mirrorlist duplicate accepted: $out"

printf 'https://b.example\n' >> "$REPOS_CONF"
printf '# comment\nhttps://a.example/\nhttps://m.local\nhttps://m.local/\n' >> "$MIRRORLIST"
out=$( cmd_repo_list 2>&1 )
echo "$out" | grep -q 'https://a.example.*\[repo\]' && ok "repo list shows repo entry" || fail "repo entry missing: $out"
echo "$out" | grep -q 'https://b.example.*\[repo\]' && ok "repo list shows second repo" || fail "second repo missing: $out"
[[ "$(echo "$out" | grep -c 'https://a.example')" -eq 1 ]] \
    && ok "mirror entry deduplicated from repo" || fail "dedup failed: $out"
[[ "$(echo "$out" | grep -c 'https://m.local')" -eq 1 ]] \
    && ok "duplicate mirror URLs collapsed" || fail "mirror duplicates remain: $out"

out=$( ( cmd_repo_del ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg repo-del"* ]] && ok "repo-del usage" || fail "repo-del usage: $out"

out=$( ( cmd_repo_del "https://nope.example" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"repository not found"* ]] && ok "repo-del missing rejected" || fail "missing repo removed: $out"

out=$( cmd_repo_del "https://a.example/" 2>&1 )
[[ $? -eq 0 && "$out" == *"Removed repository: https://a.example"* ]] \
    && ok "repo-del removes entry" || fail "repo-del failed: $out"
grep -qx 'https://a.example' "$REPOS_CONF" && fail "repo still present" || ok "repo removed from file"

( cmd_repo_del "https://b.example" ) &>/dev/null
[[ ! -s "$REPOS_CONF" ]] && ok "removing last repo empties file" || fail "repos.conf not empty: $(cat "$REPOS_CONF")"

chmod 000 "$REPOS_CONF"
out=$( cmd_repo_list 2>&1 )
chmod 644 "$REPOS_CONF"
[[ "$out" == *"is not readable"* ]] && ok "unreadable repo config warned" || fail "missing unreadable warning: $out"

section "collection commands"

setup_paths
out=$( cmd_collection_list 2>&1 )
[[ "$out" == *"No collections configured"* ]] && ok "empty collection list message" || fail "empty list: $out"

out=$( ( cmd_collection_add ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg collection-add"* ]] && ok "collection-add usage" || fail "usage: $out"

out=$( ( cmd_collection_add "bad/name" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"invalid collection name"* ]] && ok "invalid collection name rejected" || fail "invalid name accepted: $out"

out=$( cmd_collection_add "coll-a" 2>&1 )
[[ $? -eq 0 && "$out" == *"Added collection: coll-a"* ]] && ok "collection added" || fail "collection add failed: $out"
grep -qx 'coll-a' "$COLLECTIONS_CONF" && ok "collection written" || fail "collection not written"
[[ "$(stat -c %a "$COLLECTIONS_CONF")" == "644" ]] && ok "collection config mode 644" || fail "collection mode wrong"

out=$( ( cmd_collection_add "coll-a" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"collection already added"* ]] && ok "duplicate collection rejected" || fail "duplicate accepted: $out"

printf 'default-coll\n' > "$COLLECTIONS_LIST"
out=$( ( cmd_collection_add "default-coll" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"already exists in default list"* ]] \
    && ok "default collection collision rejected" || fail "default collision accepted: $out"

out=$( ( cmd_collection_del ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg collection-del"* ]] && ok "collection-del usage" || fail "usage: $out"

out=$( ( cmd_collection_del "default-coll" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"cannot remove default collection"* ]] \
    && ok "default collection protected" || fail "default collection removed: $out"

out=$( ( cmd_collection_del "missing-coll" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"collection not registered"* ]] && ok "missing collection rejected" || fail "missing collection accepted: $out"

mkdir -p "${COLLECTIONSDIR}/coll-a/.git" "${COLLECTIONSDIR}/coll-a/pkg1" "${COLLECTIONSDIR}/coll-a/pkg2"
printf 'PREFIX = /usr\n' > "${COLLECTIONSDIR}/coll-a/pkg1/Makefile"
printf 'all:\n' > "${COLLECTIONSDIR}/coll-a/pkg2/Makefile"
printf 'coll-b\n' >> "$COLLECTIONS_CONF"
out=$( cmd_collection_list 2>&1 )
echo "$out" | grep -q 'coll-a.*\[user\] \[cached\] 2 package(s)' \
    && ok "cached collection package count" || fail "collection list: $out"
echo "$out" | grep -q 'coll-b.*\[user\] \[no\] 0 package(s)' \
    && ok "uncached collection listed" || fail "uncached missing: $out"
echo "$out" | grep -q 'default-coll.*\[default\]' \
    && ok "default collection listed" || fail "default collection missing: $out"

out=$( cmd_collection_del "coll-a" 2>&1 )
echo "$out" | grep -q "Removed collection: coll-a" && ok "collection removed" || fail "remove failed: $out"
echo "$out" | grep -q "cached data in .*coll-a/ was not removed" \
    && ok "cached data note printed" || fail "cache note missing: $out"
grep -qx 'coll-a' "$COLLECTIONS_CONF" && fail "collection still in conf" || ok "collection removed from conf"
( cmd_collection_del "coll-b" ) &>/dev/null
[[ ! -s "$COLLECTIONS_CONF" ]] && ok "removing last collection empties file" || fail "collections.conf not empty"

printf 'coll-user\n' >> "$COLLECTIONS_CONF"
chmod 000 "$COLLECTIONS_LIST"
out=$( cmd_collection_list 2>&1 )
chmod 644 "$COLLECTIONS_LIST"
[[ "$out" == *"coll-user"* && "$out" != *"default-coll"* ]] \
    && ok "unreadable default collection list skipped" || fail "unreadable list handling: $out"

section "signer commands"

setup_paths
out=$( cmd_signer_list 2>&1 )
[[ "$out" == *"No signers configured"* ]] && ok "empty signer list message" || fail "empty signer list: $out"

out=$( ( cmd_signer_add ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg signer-add"* ]] && ok "signer-add usage" || fail "usage: $out"

out=$( ( cmd_signer_add "u@example" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg signer-add"* ]] && ok "signer-add requires key" || fail "missing key accepted: $out"

out=$( ( cmd_signer_add "u@example" "not-a-key" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"invalid SSH public key format"* ]] \
    && ok "invalid key format rejected" || fail "invalid key accepted: $out"

out=$( cmd_signer_add "u@example" "ssh-ed25519 AAAAkey" 2>&1 )
[[ $? -eq 0 && "$out" == *"Added signer: u@example"* ]] && ok "signer added" || fail "signer add failed: $out"
grep -q '^u@example ssh-ed25519 AAAAkey$' "$SIGNERS_CONF" && ok "signer written" || fail "signer not written"

out=$( ( cmd_signer_add "u@example" "ssh-ed25519 BBBBkey" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"signer already added"* ]] && ok "duplicate signer rejected" || fail "duplicate signer accepted: $out"

printf 'default@example ssh-rsa CCCCdefault\n' > "$SIGNERS_DEFAULT"
out=$( ( cmd_signer_add "default@example" "ssh-ed25519 DDDD" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"already exists in default keyring"* ]] \
    && ok "default signer collision rejected" || fail "default collision accepted: $out"

printf 'v@example ecdsa-sha2-nistp256 EEEEuser\n' >> "$SIGNERS_CONF"
printf 'dup@example ssh-ed25519 DUPLICATE\n' >> "$SIGNERS_CONF"
printf '# comment\n\ndup@example ssh-ed25519 DUPLICATE\n' >> "$SIGNERS_DEFAULT"
out=$( cmd_signer_list 2>&1 )
echo "$out" | grep -q 'u@example.*ssh-ed25519.*\[user\]' && ok "user signer listed" || fail "user signer missing: $out"
echo "$out" | grep -q 'default@example.*ssh-rsa.*\[default\]' && ok "default signer listed" || fail "default signer missing: $out"
[[ "$(echo "$out" | grep -c '^dup@example')" -eq 1 ]] \
    && ok "duplicate principal listed once (user preferred)" || fail "duplicate principal listed: $out"

out=$( ( cmd_signer_del ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg signer-del"* ]] && ok "signer-del usage" || fail "usage: $out"

out=$( ( cmd_signer_del "default@example" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"cannot remove default signer"* ]] \
    && ok "default signer protected" || fail "default signer deleted: $out"

out=$( ( cmd_signer_del "missing@example" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"signer not found"* ]] && ok "missing signer rejected" || fail "missing signer deleted: $out"

out=$( cmd_signer_del "u@example" 2>&1 )
echo "$out" | grep -q "Removed signer: u@example" && ok "signer removed" || fail "signer remove failed: $out"
grep -q '^u@example ' "$SIGNERS_CONF" && fail "signer still present" || ok "signer removed from conf"
printf 'only@example ssh-ed25519 ONLYKEY\n' > "$SIGNERS_CONF"
( cmd_signer_del "only@example" ) &>/dev/null
[[ ! -s "$SIGNERS_CONF" ]] && ok "removing last signer empties conf" || fail "signers.conf not empty"

section "search"

setup_paths
out=$( ( cmd_search ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg search"* ]] && ok "search usage" || fail "usage: $out"

printf '# pkglist\n\nalpha|Alpha package\nbeta|Beta package\n' > "$PKGLIST"
mkdir -p "${COLLECTIONSDIR}/coll/alpha-coll" "${COLLECTIONSDIR}/coll/notpkg"
printf 'PREFIX = /usr\n' > "${COLLECTIONSDIR}/coll/alpha-coll/Makefile"
printf 'coll\n' > "$COLLECTIONS_CONF"
out=$( cmd_search "alpha" 2>&1 )
echo "$out" | grep -q 'alpha.*Alpha package' && ok "search matches pkglist name/description" || fail "pkglist match missing: $out"
echo "$out" | grep -q 'alpha-coll.*(collection: coll)' && ok "search matches cached collection package" || fail "collection match missing: $out"

out=$( cmd_search "ALPHA" 2>&1 )
echo "$out" | grep -q 'alpha' && ok "search is case-insensitive" || fail "case-insensitive search failed: $out"

out=$( cmd_search "nomatch-xyz" 2>&1 )
[[ "$out" == *"No packages matching 'nomatch-xyz'"* ]] && ok "no match message" || fail "no match output: $out"

rm -f "$PKGLIST"
out=$( cmd_search "alpha" 2>&1 )
echo "$out" | grep -q 'alpha-coll' && ok "search works without pkglist" || fail "collection search missing: $out"

section "files"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mkdir -p "${SYSROOT}/usr/bin"
mk_sysroot "$SYSROOT"
out=$( ( cmd_files ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg files"* ]] && ok "files usage" || fail "usage: $out"

out=$( ( cmd_files missing ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"is not installed"* ]] && ok "files missing package rejected" || fail "missing package: $out"

mkdir -p "${DBDIR}/fpkg"
printf 'reg\n' > "${SYSROOT}/usr/bin/reg"
ln -sf reg "${SYSROOT}/usr/bin/link"
printf 'usr/bin/reg\nusr/bin/link\nusr/bin/gone\n\n' > "${DBDIR}/fpkg/files"
out=$( cmd_files fpkg 2>&1 )
echo "$out" | grep -q '^/usr/bin/reg$' && ok "files lists regular file" || fail "regular missing: $out"
echo "$out" | grep -q '^/usr/bin/link -> reg$' && ok "files lists symlink target" || fail "symlink missing: $out"
echo "$out" | grep -q '^/usr/bin/gone  (missing)$' && ok "files marks missing file" || fail "missing marker missing: $out"

section "verify"

setup_paths
SYSROOT="${TMPDIR_TEST}/root"
mk_sysroot "$SYSROOT"
mkdir -p "${DBDIR}/vp" "${SYSROOT}/usr/bin"
printf '#!/bin/sh\n' > "${SYSROOT}/usr/bin/tool"
hash=$(sha256sum "${SYSROOT}/usr/bin/tool" | awk '{print $1}')
printf '%s	usr/bin/tool\n' "$hash" > "${DBDIR}/vp/checksums"
out=$( cmd_verify 0 vp 2>&1 )
[[ $? -eq 0 && "$out" == *"vp: OK"* ]] && ok "verify package dispatch" || fail "verify package: $out"

out=$( cmd_verify 0 2>&1 )
[[ $? -eq 0 && "$out" == *"Verifying directory permissions"* ]] \
    && ok "verify permissions dispatch" || fail "verify permissions: $out"

section "list"

setup_paths
out=$( cmd_list 2>&1 )
[[ "$out" == "No packages installed." ]] && ok "empty list message" || fail "empty list: $out"

mkdir -p "${DBDIR}/pkg1" "${DBDIR}/pkg2"
printf 'abcdef1234567890\n' > "${DBDIR}/pkg1/commit"
printf 'coll\n' > "${DBDIR}/pkg2/collection"
out=$( cmd_list 2>&1 )
echo "$out" | grep -q '^pkg1.*abcdef123456' && ok "list shows commit" || fail "list output: $out"
echo "$out" | grep -q '^pkg2.*unknown (coll)$' && ok "list shows collection marker and unknown commit" || fail "marker missing: $out"

section "status"

setup_paths
out=$( cmd_status 2>&1 )
[[ "$out" == "No packages installed." ]] && ok "status empty message" || fail "status empty: $out"

mkdir -p "${DBDIR}/nourl" "${DBDIR}/badurl" "${DBDIR}/good" "${DBDIR}/behind"
printf 'usr/bin/no\n' > "${DBDIR}/nourl/files"
printf 'file:///nonexistent/repo\n' > "${DBDIR}/badurl/urls"
REMOTE="${TMPDIR_TEST}/status-work"
make_pkg_work "$REMOTE" good v1
BARE="${TMPDIR_TEST}/status.git"
git clone -q --bare "$REMOTE" "$BARE"
HEAD_SHA=$(git -C "$REMOTE" rev-parse HEAD)
printf '%s\n' "$HEAD_SHA" > "${DBDIR}/good/commit"
printf 'file://%s\n' "$BARE" > "${DBDIR}/good/urls"
printf '0000000000000000\n' > "${DBDIR}/behind/commit"
printf 'file://%s\n' "$BARE" > "${DBDIR}/behind/urls"
out=$( cmd_status 2>&1 )
echo "$out" | grep -q 'nourl.*(no URL recorded)' && ok "status reports missing URL" || fail "no URL output: $out"
echo "$out" | grep -q 'badurl.*(fetch failed)' && ok "status reports fetch failure" || fail "fetch failure output: $out"
echo "$out" | grep -q 'good.* ok ' && ok "status reports up to date" || fail "ok output: $out"
echo "$out" | grep -q 'behind.* >> .* -> ' && ok "status reports behind remote" || fail "behind output: $out"

# Exercise parallel scheduling with more than MAX_STATUS_PARALLEL entries
setup_paths
for i in $(seq 1 9); do
    mkdir -p "${DBDIR}/p${i}"
done
out=$( cmd_status 2>&1 )
[[ "$(echo "$out" | grep -c '(no URL recorded)')" -eq 9 ]] \
    && ok "status handles more than MAX_STATUS_PARALLEL packages" || fail "parallel status output: $out"

section "inspect"

setup_paths
out=$( ( cmd_inspect ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"usage: gitpkg inspect"* ]] && ok "inspect usage" || fail "inspect usage: $out"

mkdir -p "${DBDIR}/instcoll" "${COLLECTIONSDIR}/coll/instcoll"
printf 'coll\n' > "${DBDIR}/instcoll/collection"
printf 'PREFIX = /usr\n# collection-marker\n' > "${COLLECTIONSDIR}/coll/instcoll/Makefile"
out=$( cmd_inspect instcoll 2>&1 )
echo "$out" | grep -q 'collection-marker' && ok "inspect reads installed collection Makefile" || fail "collection inspect: $out"

mkdir -p "${SRCDIR}/srconly"
printf 'PREFIX = /usr\n# source-marker\n' > "${SRCDIR}/srconly/Makefile"
out=$( cmd_inspect srconly 2>&1 )
echo "$out" | grep -q 'source-marker' && ok "inspect reads source cache Makefile" || fail "source inspect: $out"

chmod 000 "${SRCDIR}/srconly/Makefile"
out=$( ( cmd_inspect srconly ) 2>&1 )
rc=$?
chmod 644 "${SRCDIR}/srconly/Makefile"
[[ $rc -ne 0 && "$out" == *"is not readable"* ]] && ok "unreadable Makefile rejected" || fail "unreadable accepted: $out"

mkdir -p "${COLLECTIONSDIR}/coll/cachedpkg" "${COLLECTIONSDIR}/coll/.git"
printf 'PREFIX = /usr\n# cached-marker\n' > "${COLLECTIONSDIR}/coll/cachedpkg/Makefile"
printf 'coll\n' > "$COLLECTIONS_CONF"
out=$( cmd_inspect cachedpkg 2>&1 )
echo "$out" | grep -q 'cached-marker' && ok "inspect finds cached collection Makefile" || fail "cached inspect: $out"

REMOTEDIR="${TMPDIR_TEST}/remotes"
REMOTEREPO="${REMOTEDIR}/inspectpkg"
init_git "$REMOTEREPO"
printf 'PREFIX = /usr\n# remote-marker\n' > "${REMOTEREPO}/Makefile"
git_commit "$REMOTEREPO" remote
out=$( cmd_inspect inspectpkg "file://${REMOTEREPO}" 2>&1 )
echo "$out" | grep -q 'Fetching .* ok' && ok "inspect clones explicit URL" || fail "clone output: $out"
echo "$out" | grep -q 'remote-marker' && ok "inspect shows cloned Makefile" || fail "cloned Makefile missing: $out"

printf 'file://%s\n' "$REMOTEDIR" > "$REPOS_CONF"
out=$( cmd_inspect inspectpkg 2>&1 )
echo "$out" | grep -q 'remote-marker' && ok "inspect resolves package name from repos" || fail "name inspect: $out"

rm -f "$REPOS_CONF"
out=$( ( cmd_inspect nosuchpkg ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"no sources for 'nosuchpkg'"* ]] \
    && ok "inspect with no sources fails" || fail "no sources inspect: $out"

NOMK="${TMPDIR_TEST}/nomk"
init_git "$NOMK"
printf 'nothing\n' > "${NOMK}/README"
git_commit "$NOMK" nomk
out=$( ( cmd_inspect nomk "file://${NOMK}" ) 2>&1 )
rc=$?
[[ $rc -ne 0 && "$out" == *"no Makefile found for nomk"* ]] \
    && ok "inspect without Makefile fails" || fail "no Makefile inspect: $out"

setup_paths
mkdir -p "${COLLECTIONSDIR}/coll/failover"
printf '# failover-marker\n' > "${COLLECTIONSDIR}/coll/failover/Makefile"
mkdir -p "${COLLECTIONSDIR}/coll/.git"
printf 'coll\n' > "$COLLECTIONS_CONF"
out=$( cmd_inspect failover "file://${TMPDIR_TEST}/missing" 2>&1 )
echo "$out" | grep -q 'fail' && ok "inspect reports clone failure" || fail "clone fail not reported: $out"
echo "$out" | grep -q 'failover-marker' && ok "inspect falls back to cached collection" || fail "fallback missing: $out"

summary
