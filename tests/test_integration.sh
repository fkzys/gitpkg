#!/usr/bin/env bash
set -uo pipefail
# Note: no -e. Tests must continue running when assertions fail
# so failures can be counted and reported.

# Integration tests.
# Exercises the full lifecycle of install, update and remove.
# Catches variable-scope regressions such as the workdir/srcdir
# bug in _update_standalone_package.
#
# Runs against a temporary sysroot with a mock bwrap that executes
# the wrapped make command without namespaces, so no root is needed.
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

for dep in git make find sha256sum timeout flock setsid pkill; do
    command -v "$dep" &>/dev/null || { echo "ERROR: ${dep} not found" >&2; exit 1; }
done

PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  ok: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TMP=$(mktemp -d /tmp/gitpkg-inttest.XXXXXX)
SYSROOT="${TMP}/root"
DBDIR="${TMP}/state/lib"
SRCDIR="${TMP}/state/cache"
COLLECTIONSDIR="${SRCDIR}/_collections"
LOCK_DIR="${TMP}/state/run"
LOCK_FILE="${LOCK_DIR}/gitpkg.lock"
CONFDIR="${TMP}/state/etc"
REPOS_CONF="${CONFDIR}/repos.conf"
MIRRORLIST="${CONFDIR}/mirrorlist"
PKGLIST="${CONFDIR}/pkglist"
COLLECTIONS_CONF="${CONFDIR}/collections.conf"
COLLECTIONS_LIST="${CONFDIR}/collections"
SIGNERS_DEFAULT="${CONFDIR}/allowed_signers"
SIGNERS_CONF="${CONFDIR}/signers.conf"
GITPKG_CONF="${CONFDIR}/gitpkg.conf"

MOCK_BIN="${TMP}/mock-bin"
WRAPPER_BIN="${TMP}/bin"
mkdir -p "$MOCK_BIN" "$WRAPPER_BIN" "$DBDIR" "$SRCDIR" "$LOCK_DIR" "$CONFDIR"
mkdir -p "$SYSROOT/usr/bin" "$SYSROOT/usr/lib" "$SYSROOT/usr/share" \
    "$SYSROOT/etc" "$SYSROOT/var" "$SYSROOT/tmp" "$SYSROOT/run"
chmod 755 "$SYSROOT/usr" "$SYSROOT/usr/bin" "$SYSROOT/usr/lib" \
    "$SYSROOT/usr/share" "$SYSROOT/etc" "$SYSROOT/var" "$SYSROOT/run"
chmod 1777 "$SYSROOT/tmp"
chmod 555 "$SYSROOT"

cleanup() {
    set +e
    chmod -R u+rwX "$TMP" 2>/dev/null
    rm -rf "$TMP"
}
trap cleanup EXIT

export GITPKG_TEST_ROOT="$SCRIPT_DIR"
export GITPKG_TEST_SYSROOT="$SYSROOT"
export GITPKG_TEST_DBDIR="$DBDIR"
export GITPKG_TEST_SRCDIR="$SRCDIR"
export GITPKG_TEST_COLLECTIONSDIR="$COLLECTIONSDIR"
export GITPKG_TEST_LOCK_DIR="$LOCK_DIR"
export GITPKG_TEST_LOCK_FILE="$LOCK_FILE"
export GITPKG_TEST_CONFDIR="$CONFDIR"
export GITPKG_TEST_REPOS_CONF="$REPOS_CONF"
export GITPKG_TEST_MIRRORLIST="$MIRRORLIST"
export GITPKG_TEST_PKGLIST="$PKGLIST"
export GITPKG_TEST_COLLECTIONS_CONF="$COLLECTIONS_CONF"
export GITPKG_TEST_COLLECTIONS_LIST="$COLLECTIONS_LIST"
export GITPKG_TEST_SIGNERS_DEFAULT="$SIGNERS_DEFAULT"
export GITPKG_TEST_SIGNERS_CONF="$SIGNERS_CONF"
export GITPKG_TEST_GITPKG_CONF="$GITPKG_CONF"

cp "${SCRIPT_DIR}/tests/mock-bwrap.sh" "${MOCK_BIN}/bwrap"
chmod +x "${MOCK_BIN}/bwrap"

cat > "${WRAPPER_BIN}/gitpkg" <<'WRAPPER'
#!/bin/bash
set -euo pipefail
export GIT_TERMINAL_PROMPT=0
_GITPKG_NO_INIT=1
verify-lib() {
    case "$1" in
        /usr/lib/gitpkg/*)
            printf '%s/lib/%s\n' "$GITPKG_TEST_ROOT" "${1##*/}"
            ;;
        *)
            return 1
            ;;
    esac
}
source "$GITPKG_TEST_ROOT/gitpkg"
require_root() { :; }
SYSROOT="$GITPKG_TEST_SYSROOT"
DBDIR="$GITPKG_TEST_DBDIR"
SRCDIR="$GITPKG_TEST_SRCDIR"
COLLECTIONSDIR="$GITPKG_TEST_COLLECTIONSDIR"
LOCK_DIR="$GITPKG_TEST_LOCK_DIR"
LOCK_FILE="$GITPKG_TEST_LOCK_FILE"
CONFDIR="$GITPKG_TEST_CONFDIR"
REPOS_CONF="$GITPKG_TEST_REPOS_CONF"
MIRRORLIST="$GITPKG_TEST_MIRRORLIST"
PKGLIST="$GITPKG_TEST_PKGLIST"
COLLECTIONS_CONF="$GITPKG_TEST_COLLECTIONS_CONF"
COLLECTIONS_LIST="$GITPKG_TEST_COLLECTIONS_LIST"
SIGNERS_DEFAULT="$GITPKG_TEST_SIGNERS_DEFAULT"
SIGNERS_CONF="$GITPKG_TEST_SIGNERS_CONF"
GITPKG_CONF="$GITPKG_TEST_GITPKG_CONF"
_install_traps
_load_config
main "$@"
WRAPPER
chmod +x "${WRAPPER_BIN}/gitpkg"
export PATH="${WRAPPER_BIN}:${MOCK_BIN}:${PATH}"

PKG="gitpkg-inttest-${$}-${RANDOM}"
REMOTE="${TMP}/${PKG}"
WORK="${TMP}/work"

printf '\n════════════════════════════════════════════════\n'
printf ' gitpkg integration tests\n'
printf ' package: %s\n' "$PKG"
printf '════════════════════════════════════════════════\n'

_commit_at() {
    local dir="$1" msg="$2"
    GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
        git -C "$dir" add -A &>/dev/null
    GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
        git -C "$dir" commit -m "$msg" &>/dev/null
}

_commit() {
    _commit_at "$WORK" "$1"
}

_wait_for_glob() {
    local pattern="$1"
    local deadline=$((SECONDS + 60))
    while (( SECONDS < deadline )); do
        compgen -G "$pattern" >/dev/null && return 0
        sleep 0.1
    done
    return 1
}

_db_fingerprint() {
    local dir="$1"
    find "$dir" -printf '%P|%y|%m|%s|%T@\n' | sort
    find "$dir" -type f -print0 | sort -z | xargs -0 -r sha256sum
}

_assert_pkg3_state() {
    local label="$1"
    local out stored
    out=$("${SYSROOT}/usr/bin/${PKG3}" 2>&1 || true)
    [[ "$out" == "v1" ]] && ok "$label: binary still v1" || fail "$label: binary is ${out}"
    cmp -s "${TMP}/pkg3.files.v1" "${DBDIR}/${PKG3}/files" \
        && ok "$label: files list unchanged" \
        || fail "$label: files list changed"
    stored=$(tr -cd 'a-f0-9' < "${DBDIR}/${PKG3}/commit")
    [[ "$stored" == "$V1_3" ]] \
        && ok "$label: commit unchanged" \
        || fail "$label: commit changed to ${stored:0:12}"
    [[ ! -e "$LOCK_FILE" ]] && ok "$label: lock file cleaned" || fail "$label: lock file remains"
    if flock -n "$LOCK_FILE" true; then
        ok "$label: lock released"
    else
        fail "$label: lock still held"
    fi
}

_run_update_with_signal() {
    local sig="$1" expected="$2"
    local pidfile="${TMP}/gitpkg-${sig}.pid"
    local outfile="${TMP}/gitpkg-${sig}.out"
    local pid rc runner

    rm -f "$pidfile" /tmp/gitpkg-build.*/build.started."${PKG3}" 2>/dev/null

    setsid -w env --default-signal=INT --default-signal=TERM --default-signal=HUP \
        bash -c 'echo $$ > "$1"; exec gitpkg update "$2" --nosig --skip-inspect --nodeps' \
        _ "$pidfile" "$PKG3" >"$outfile" 2>&1 &
    runner=$!

    if ! _wait_for_glob "/tmp/gitpkg-build.*/build.started.${PKG3}"; then
        fail "$sig: build marker not reached"
        kill -KILL "$runner" 2>/dev/null || true
        pkill -KILL -P "$runner" 2>/dev/null || true
        wait "$runner" 2>/dev/null
        return
    fi

    pid=$(cat "$pidfile" 2>/dev/null || true)
    if [[ -z "$pid" ]]; then
        fail "$sig: gitpkg pid not recorded"
        kill -KILL "$runner" 2>/dev/null || true
        pkill -KILL -P "$runner" 2>/dev/null || true
        wait "$runner" 2>/dev/null
        return
    fi

    # setsid makes gitpkg a process-group leader; signal the whole group
    # so make and its shell children stop as they would under bwrap.
    kill -"$sig" -- "-$pid" 2>/dev/null || kill -"$sig" "$pid" 2>/dev/null || true

    wait "$runner"; rc=$?
    [[ "$rc" -eq "$expected" ]] \
        && ok "$sig: exit code $expected" \
        || fail "$sig: exit code $rc (want $expected)"
    _assert_pkg3_state "$sig"
}

# Create local bare remote + working clone
git -c init.defaultBranch=main init --bare "$REMOTE" &>/dev/null
git clone "$REMOTE" "$WORK" &>/dev/null
BRANCH=main

# v1: Makefile + binary + config + depends
printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n\tinstall -Dm644 myconf $(DESTDIR)/etc/%s.conf\n' \
    "$PKG" "$PKG" > "${WORK}/Makefile"
printf '#!/bin/sh\necho v1\n' > "${WORK}/mybin"
chmod +x "${WORK}/mybin"
printf 'conf-v1\n' > "${WORK}/myconf"
printf '/etc/%s.conf\n' "$PKG" > "${WORK}/backup"
printf 'system:coreutils\n' > "${WORK}/depends"

_commit "v1"
git -C "$WORK" push origin "$BRANCH" &>/dev/null
V1=$(git -C "$WORK" rev-parse HEAD)

# Simulate an installed v1 package, mirroring what 'gitpkg install'
# leaves behind

printf '\n── Setup: simulating installed v1 ─────────────\n'

git clone "$REMOTE" "${SRCDIR}/${PKG}" &>/dev/null
mkdir -p "${DBDIR}/${PKG}" "${SYSROOT}/etc"
printf '%s\n' "$V1" > "${DBDIR}/${PKG}/commit"
printf 'usr/bin/%s\netc/%s.conf\n' "$PKG" "$PKG" > "${DBDIR}/${PKG}/files"
cp "${WORK}/backup" "${DBDIR}/${PKG}/backup"
install -Dm755 "${WORK}/mybin" "${SYSROOT}/usr/bin/${PKG}"
install -Dm644 "${WORK}/myconf" "${SYSROOT}/etc/${PKG}.conf"
printf '%s\tetc/%s.conf\n' "$(sha256sum "${SYSROOT}/etc/${PKG}.conf" | awk '{print $1}')" "$PKG" \
    > "${DBDIR}/${PKG}/backup_checksums"

[[ -f "${SYSROOT}/usr/bin/${PKG}" ]]          && ok "v1 binary deployed" || fail "v1 binary missing"
[[ "$("${SYSROOT}/usr/bin/${PKG}")" == "v1" ]] && ok "v1 outputs correctly" || fail "v1 output wrong"
[[ "$(cat "${SYSROOT}/etc/${PKG}.conf")" == "conf-v1" ]] && ok "v1 config deployed" || fail "v1 config wrong"

# Primary regression test.  The bug was:
#   [[ -f "${workdir}/backup" ]]   # workdir: unbound variable
# Fixed to:
#   [[ -f "${srcdir}/backup" ]]
#
# Push v2 with updated depends and a new backup file, then verify
# the update succeeds and metadata is synced.

printf '\n── Test 1: standalone update ──────────────────\n'

printf '#!/bin/sh\necho v2\n' > "${WORK}/mybin"
printf 'conf-v2\n' > "${WORK}/myconf"
printf 'system:coreutils\nsystem:findutils\n' > "${WORK}/depends"

_commit "v2"
git -C "$WORK" push &>/dev/null
V2=$(git -C "$WORK" rev-parse HEAD)

if output=$(gitpkg update "$PKG" --nosig --skip-inspect --nodeps 2>&1); then
    ok "update exited 0"
else
    fail "update crashed (rc=$?): $(echo "$output" | tail -1)"
fi

stored=$(tr -cd 'a-f0-9' < "${DBDIR}/${PKG}/commit")
[[ "$stored" == "$V2" ]] \
    && ok "commit advanced to v2" \
    || fail "commit mismatch: want ${V2:0:12}, got ${stored:0:12}"

if [[ -f "${SYSROOT}/usr/bin/${PKG}" ]]; then
    out=$("${SYSROOT}/usr/bin/${PKG}" 2>&1 || true)
    [[ "$out" == "v2" ]] && ok "binary outputs v2" || fail "binary still v1: ${out}"
else
    fail "binary missing after update"
fi

# Metadata sync is the exact code path that was broken
[[ -f "${DBDIR}/${PKG}/depends" ]] \
    && ok "depends synced to dbdir" \
    || fail "depends NOT synced — workdir bug"

if [[ -f "${DBDIR}/${PKG}/depends" ]]; then
    grep -q findutils "${DBDIR}/${PKG}/depends" \
        && ok "depends contains v2 entries" \
        || fail "depends has stale v1 content"
fi

[[ -f "${DBDIR}/${PKG}/backup" ]] \
    && ok "backup list synced to dbdir" \
    || fail "backup list NOT synced — workdir bug"

[[ "$(cat "${SYSROOT}/etc/${PKG}.conf")" == "conf-v2" ]] \
    && ok "unmodified backup config updated to v2" \
    || fail "backup config not updated: $(cat "${SYSROOT}/etc/${PKG}.conf" 2>/dev/null)"
[[ ! -e "${SYSROOT}/etc/${PKG}.conf.gitpkg.new" ]] \
    && ok "no .gitpkg.new for unmodified backup" \
    || fail "unexpected .gitpkg.new after clean update"
want_hash=$(sha256sum "${SYSROOT}/etc/${PKG}.conf" | awk '{print $1}')
grep -qxF "${want_hash}	etc/${PKG}.conf" "${DBDIR}/${PKG}/backup_checksums" \
    && ok "backup checksum updated to v2" \
    || fail "backup checksum not updated"

printf '\n── Test 2: update (already up to date) ────────\n'

output=$(gitpkg update "$PKG" --nosig --skip-inspect 2>&1)
grep -qi -- "up to date" <<< "$output" \
    && ok "reports up to date" \
    || fail "expected 'up to date': ${output}"

printf '\n── Test 3: update --dry-run ───────────────────\n'

printf '#!/bin/sh\necho v3\n' > "${WORK}/mybin"
printf 'conf-v3\n' > "${WORK}/myconf"
_commit "v3"
git -C "$WORK" push &>/dev/null
V3=$(git -C "$WORK" rev-parse HEAD)

output=$(gitpkg update "$PKG" --nosig --skip-inspect --nodeps -n 2>&1)
grep -qi -- "would update" <<< "$output" \
    && ok "dry-run shows 'would update'" \
    || fail "dry-run message wrong: ${output}"

stored=$(tr -cd 'a-f0-9' < "${DBDIR}/${PKG}/commit")
[[ "$stored" == "$V2" ]] \
    && ok "commit unchanged after dry-run" \
    || fail "dry-run modified commit"

out=$("${SYSROOT}/usr/bin/${PKG}" 2>&1 || true)
[[ "$out" == "v2" ]] \
    && ok "binary unchanged after dry-run" \
    || fail "dry-run modified binary: ${out}"

printf '\n── Test 4: real update to v3 ──────────────────\n'

printf 'user-modified\n' > "${SYSROOT}/etc/${PKG}.conf"
if output=$(gitpkg update "$PKG" --nosig --skip-inspect --nodeps 2>&1); then
    ok "v3 update exited 0"
else
    fail "v3 update failed: $(echo "$output" | tail -1)"
fi

[[ "$(cat "${SYSROOT}/etc/${PKG}.conf")" == "user-modified" ]] \
    && ok "user-modified backup preserved" \
    || fail "user-modified backup overwritten: $(cat "${SYSROOT}/etc/${PKG}.conf" 2>/dev/null)"
[[ "$(cat "${SYSROOT}/etc/${PKG}.conf.gitpkg.new" 2>/dev/null)" == "conf-v3" ]] \
    && ok "new backup version written beside preserved file" \
    || fail "missing .gitpkg.new with conf-v3"
grep -q -- "warning: /etc/${PKG}.conf was modified" <<< "$output" \
    && ok "modified backup warning printed" \
    || fail "modified backup warning missing: ${output}"

if [[ -f "${SYSROOT}/usr/bin/${PKG}" ]]; then
    out=$("${SYSROOT}/usr/bin/${PKG}" 2>&1 || true)
    [[ "$out" == "v3" ]] && ok "binary outputs v3" || fail "binary not v3: ${out}"
else
    fail "binary missing after v3 update"
fi

printf '\n── Test 5: update after srcdir deleted ────────\n'

rm -rf "${SRCDIR}/${PKG}"

# Record the remote URL so gitpkg can re-clone
printf '%s\n' "file://${REMOTE}" > "${DBDIR}/${PKG}/urls"

printf '#!/bin/sh\necho v4\n' > "${WORK}/mybin"
_commit "v4"
git -C "$WORK" push &>/dev/null

if gitpkg update "$PKG" --nosig --skip-inspect --nodeps &>/dev/null; then
    ok "re-clone + update exited 0"
else
    fail "re-clone + update failed"
fi

if [[ -f "${SYSROOT}/usr/bin/${PKG}" ]]; then
    out=$("${SYSROOT}/usr/bin/${PKG}" 2>&1 || true)
    [[ "$out" == "v4" ]] && ok "binary outputs v4" || fail "binary not v4: ${out}"
else
    fail "binary missing after re-clone update"
fi

printf '\n── Test 6: remove ─────────────────────────────\n'

if gitpkg remove "$PKG" -y --nodeps &>/dev/null; then
    ok "remove exited 0"
else
    fail "remove failed"
fi

[[ ! -f "${SYSROOT}/usr/bin/${PKG}" ]] && ok "binary removed"  || fail "binary still exists"
[[ ! -d "${DBDIR}/${PKG}" ]] && ok "db entry removed" || fail "db entry remains"
[[ -f "${SYSROOT}/etc/${PKG}.conf" ]] && ok "backup config preserved on remove" || fail "backup config removed"

printf '\n── Test 7: install via direct URL ──────────────\n'

PKG2="gitpkg-inttest2-${$}-${RANDOM}"
REMOTE2="${TMP}/${PKG2}"
WORK2="${TMP}/work2"

git -c init.defaultBranch=main init --bare "$REMOTE2" &>/dev/null
git clone "$REMOTE2" "$WORK2" &>/dev/null

printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin2 $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG2" > "${WORK2}/Makefile"
printf '#!/bin/sh\necho url-installed\n' > "${WORK2}/mybin2"
chmod +x "${WORK2}/mybin2"
GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
    git -C "$WORK2" add -A &>/dev/null
GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
    git -C "$WORK2" commit -m "initial" &>/dev/null
git -C "$WORK2" push origin main &>/dev/null

if output=$(gitpkg install "file://${REMOTE2}" --nosig --skip-inspect --nodeps -y 2>&1); then
    ok "URL install exited 0"
else
    fail "URL install failed: $(echo "$output" | tail -1)"
fi

[[ -f "${SYSROOT}/usr/bin/${PKG2}" ]] && ok "PKG2 binary deployed" || fail "PKG2 binary missing"
out=$("${SYSROOT}/usr/bin/${PKG2}" 2>&1 || true)
[[ "$out" == "url-installed" ]] && ok "PKG2 outputs correctly" || fail "PKG2 output: ${out}"

[[ -d "${DBDIR}/${PKG2}" ]] && ok "PKG2 dbdir exists" || fail "PKG2 dbdir missing"

printf '\n── Test 8: reinstall by URL when already installed ─\n'

output=$(gitpkg install "file://${REMOTE2}" --needed --nosig --skip-inspect --nodeps -y 2>&1)
grep -qi -- "up to date" <<< "$output" \
    && ok "reinstall with --needed reports up to date" \
    || fail "expected 'up to date': ${output}"

output=$(gitpkg install "file://${REMOTE2}" --nosig --skip-inspect --nodeps -y 2>&1)
grep -qi -- "reinstalling" <<< "$output" \
    && ok "reinstall without --needed shows warning" \
    || fail "expected reinstall warning: ${output}"

[[ -f "${SYSROOT}/usr/bin/${PKG2}" ]] && ok "PKG2 binary still exists after reinstall" || fail "PKG2 binary missing"
out=$("${SYSROOT}/usr/bin/${PKG2}" 2>&1 || true)
[[ "$out" == "url-installed" ]] && ok "PKG2 still outputs correctly" || fail "PKG2 output changed: ${out}"

printf '\n── Test 9: multi-remove ─────────────────────────\n'

# Re-install PKG via URL since test 6 removed it, so there are two to remove
if output=$(gitpkg install "file://${REMOTE}" --nosig --skip-inspect --nodeps -y 2>&1); then
    ok "PKG re-installed for multi-remove test" || true
else
    fail "PKG re-install failed: $(echo "$output" | tail -1)"
fi

[[ -d "${DBDIR}/${PKG}" && -d "${DBDIR}/${PKG2}" ]] \
    && ok "both packages installed before multi-remove" \
    || fail "not both installed"

if output=$(gitpkg remove "$PKG" "$PKG2" -y --nodeps 2>&1); then
    ok "multi-remove exited 0"
else
    fail "multi-remove failed: $(echo "$output" | tail -1)"
fi

[[ ! -f "${SYSROOT}/usr/bin/${PKG}" ]]  && ok "PKG binary removed"  || fail "PKG binary still exists"
[[ ! -f "${SYSROOT}/usr/bin/${PKG2}" ]] && ok "PKG2 binary removed" || fail "PKG2 binary still exists"
[[ ! -d "${DBDIR}/${PKG}" ]]  && ok "PKG dbdir removed"  || fail "PKG dbdir still exists"
[[ ! -d "${DBDIR}/${PKG2}" ]] && ok "PKG2 dbdir removed" || fail "PKG2 dbdir still exists"

printf '\n── Test 10: failed build preserves package ────\n'

PKG3="gitpkg-inttest3-${$}-${RANDOM}"
REMOTE3="${TMP}/${PKG3}"
WORK3="${TMP}/work3"

git -c init.defaultBranch=main init --bare "$REMOTE3" &>/dev/null
git clone "$REMOTE3" "$WORK3" &>/dev/null

printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG3" > "${WORK3}/Makefile"
printf '#!/bin/sh\necho v1\n' > "${WORK3}/mybin"
chmod +x "${WORK3}/mybin"
_commit_at "$WORK3" v1
git -C "$WORK3" push origin main &>/dev/null
V1_3=$(git -C "$WORK3" rev-parse HEAD)

if output=$(gitpkg install "file://${REMOTE3}" --nosig --skip-inspect --nodeps -y 2>&1); then
    ok "PKG3 v1 installed"
else
    fail "PKG3 v1 install failed: $(echo "$output" | tail -1)"
fi

cp "${DBDIR}/${PKG3}/files" "${TMP}/pkg3.files.v1"

printf 'PREFIX = /usr\nbuild:\n\t@echo boom >&2; exit 1\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG3" > "${WORK3}/Makefile"
printf '#!/bin/sh\necho v2\n' > "${WORK3}/mybin"
_commit_at "$WORK3" v2
git -C "$WORK3" push origin main &>/dev/null

if output=$(gitpkg update "$PKG3" --nosig --skip-inspect --nodeps 2>&1); then
    fail "update with failing build unexpectedly exited 0"
else
    ok "update with failing build exited nonzero"
fi

out=$("${SYSROOT}/usr/bin/${PKG3}" 2>&1 || true)
[[ "$out" == "v1" ]] \
    && ok "failed build kept v1 binary" \
    || fail "failed build changed binary: ${out}"
cmp -s "${TMP}/pkg3.files.v1" "${DBDIR}/${PKG3}/files" \
    && ok "failed build kept files list" \
    || fail "failed build changed files list"
stored=$(tr -cd 'a-f0-9' < "${DBDIR}/${PKG3}/commit")
[[ "$stored" == "$V1_3" ]] \
    && ok "failed build kept commit" \
    || fail "failed build changed commit"

printf '\n── Test 11: signals during build ──────────────\n'

printf 'PREFIX = /usr\nbuild:\n\t@touch "$(CURDIR)/build.started.%s"\n\t@mkfifo "$(CURDIR)/build.sync.%s"\n\t@read -r _ < "$(CURDIR)/build.sync.%s"\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG3" "$PKG3" "$PKG3" "$PKG3" > "${WORK3}/Makefile"
printf '#!/bin/sh\necho v3\n' > "${WORK3}/mybin"
_commit_at "$WORK3" v3
git -C "$WORK3" push origin main &>/dev/null

_run_update_with_signal INT 130
_run_update_with_signal TERM 143
_run_update_with_signal HUP 129

printf '\n── Test 12: dry-run reinstall keeps dbdir ─────\n'

PKG4="gitpkg-inttest4-${$}-${RANDOM}"
REMOTE4="${TMP}/${PKG4}"
WORK4="${TMP}/work4"

git -c init.defaultBranch=main init --bare "$REMOTE4" &>/dev/null
git clone "$REMOTE4" "$WORK4" &>/dev/null

printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG4" > "${WORK4}/Makefile"
printf '#!/bin/sh\necho pkg4\n' > "${WORK4}/mybin"
chmod +x "${WORK4}/mybin"
_commit_at "$WORK4" v1
git -C "$WORK4" push origin main &>/dev/null

if output=$(gitpkg install "file://${REMOTE4}" --nosig --skip-inspect --nodeps -y 2>&1); then
    ok "PKG4 installed"
else
    fail "PKG4 install failed: $(echo "$output" | tail -1)"
fi

before=$(_db_fingerprint "${DBDIR}/${PKG4}")
output=$(gitpkg install "file://${REMOTE4}" --nosig --skip-inspect --nodeps -n 2>&1)
grep -q -- "Would deploy" <<< "$output" \
    && ok "dry-run reinstall staged the package" \
    || fail "dry-run reinstall did not stage: ${output}"
after=$(_db_fingerprint "${DBDIR}/${PKG4}")
[[ "$before" == "$after" ]] \
    && ok "dry-run reinstall left dbdir unchanged" \
    || fail "dry-run reinstall changed dbdir"
out=$("${SYSROOT}/usr/bin/${PKG4}" 2>&1 || true)
[[ "$out" == "pkg4" ]] \
    && ok "dry-run reinstall left binary intact" \
    || fail "dry-run reinstall changed binary: ${out}"

printf '\n── Test 13: missing commit file ───────────────\n'

NOCMT="gitpkg-inttest-nocommit-${$}-${RANDOM}"
mkdir -p "${DBDIR}/${NOCMT}"
printf 'usr/bin/%s\n' "$NOCMT" > "${DBDIR}/${NOCMT}/files"

if output=$(gitpkg list 2>&1); then
    ok "list works without commit file"
else
    fail "list failed without commit file"
fi
grep -q -- "$NOCMT" <<< "$output" \
    && ok "list shows package without commit" \
    || fail "list omitted package without commit"

if output=$(gitpkg status 2>&1); then
    ok "status works without commit file"
else
    fail "status failed without commit file"
fi
grep -q -- "$NOCMT" <<< "$output" \
    && ok "status shows package without commit" \
    || fail "status omitted package without commit"

if output=$(gitpkg install "$NOCMT" --needed --nosig --skip-inspect --nodeps 2>&1); then
    ok "install --needed works without commit file"
else
    fail "install --needed failed without commit file"
fi
grep -qi -- "up to date" <<< "$output" \
    && ok "install --needed treats package as installed" \
    || fail "install --needed did not report up to date: ${output}"

# Results

printf '\n════════════════════════════════════════════════\n'
printf ' Results: %d passed, %d failed\n' "$PASS" "$FAIL"
printf '════════════════════════════════════════════════\n'
[[ $FAIL -eq 0 ]]
