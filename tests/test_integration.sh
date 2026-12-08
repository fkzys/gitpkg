#!/usr/bin/env bash
set -uo pipefail
# Note: no -e. Tests must continue running when assertions fail
# so failures can be counted and reported.

# ═══════════════════════════════════════════════════════════
# gitpkg integration tests
# ═══════════════════════════════════════════════════════════
# Exercises the full lifecycle: install → update → remove.
# Catches variable-scope regressions such as the workdir/srcdir
# bug in _update_standalone_package (line 494).
#
# Requirements: root, bwrap, git, make
# Usage:        sudo bash tests/test_integration.sh

# ── Preflight ──────────────────────────────────────────────

[[ $EUID -eq 0 ]] || { echo "SKIP: requires root"; exit 0; }
for dep in bwrap git make find sha256sum; do
    command -v "$dep" &>/dev/null || { echo "SKIP: ${dep} not found"; exit 0; }
done

PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  ok: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Source library for shared constants; skip auto-init in test context
_GITPKG_NO_INIT=1
source "${SCRIPT_DIR}/lib/common.sh"

# ── Bootstrap gitpkg from source tree if not installed ─────

_SELF_INSTALLED=0
_STUB_INSTALLED=0

if ! command -v gitpkg &>/dev/null; then
    printf ':: Installing gitpkg from source tree...\n'
    install -Dm755 "${SCRIPT_DIR}/gitpkg"         /usr/bin/gitpkg
    install -Dm644 "${SCRIPT_DIR}/lib/common.sh"  /usr/lib/gitpkg/common.sh
    install -Dm644 "${SCRIPT_DIR}/lib/sandbox.sh" /usr/lib/gitpkg/sandbox.sh
    install -Dm644 "${SCRIPT_DIR}/lib/package.sh" /usr/lib/gitpkg/package.sh
    if ! command -v verify-lib &>/dev/null; then
        cat > /usr/bin/verify-lib << 'VERIFYLIB'
#!/bin/sh
# gitpkg-test-stub
echo "$1"
VERIFYLIB
        chmod 755 /usr/bin/verify-lib
        _STUB_INSTALLED=1
    fi
    mkdir -p /etc/gitpkg /var/lib/gitpkg /var/cache/gitpkg
    _SELF_INSTALLED=1
fi

# ── Test state ─────────────────────────────────────────────

TMP=$(mktemp -d /tmp/gitpkg-inttest.XXXXXX)
PKG="gitpkg-inttest-${$}-${RANDOM}"
REMOTE="${TMP}/${PKG}"
WORK="${TMP}/work"

cleanup() {
    set +e
    rm -rf "/var/lib/gitpkg/${PKG}" "/var/lib/gitpkg/${PKG2:-}"
    rm -rf "/var/lib/gitpkg/${PKG3:-}" "/var/lib/gitpkg/${PKG4:-}"
    rm -rf "/var/lib/gitpkg/${NOCMT:-}"
    rm -rf "/var/cache/gitpkg/${PKG}" "/var/cache/gitpkg/${PKG2:-}"
    rm -rf "/var/cache/gitpkg/${PKG3:-}" "/var/cache/gitpkg/${PKG4:-}"
    rm -f "/usr/bin/${PKG}" "/usr/bin/${PKG2:-}"
    rm -f "/usr/bin/${PKG3:-}" "/usr/bin/${PKG4:-}"
    rm -f "$LOCK_FILE"
    rm -rf "$TMP"
    if [[ $_SELF_INSTALLED -eq 1 ]]; then
        rm -f /usr/bin/gitpkg
        rm -rf /usr/lib/gitpkg
        [[ $_STUB_INSTALLED -eq 1 ]] && rm -f /usr/bin/verify-lib
    fi
}
trap cleanup EXIT

printf '\n════════════════════════════════════════════════\n'
printf ' gitpkg integration tests\n'
printf ' package: %s\n' "$PKG"
printf '════════════════════════════════════════════════\n'

# ── Helpers ────────────────────────────────────────────────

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
    out=$("/usr/bin/${PKG3}" 2>&1 || true)
    [[ "$out" == "v1" ]] && ok "$label: binary still v1" || fail "$label: binary is ${out}"
    cmp -s "${TMP}/pkg3.files.v1" "/var/lib/gitpkg/${PKG3}/files" \
        && ok "$label: files list unchanged" \
        || fail "$label: files list changed"
    stored=$(tr -cd 'a-f0-9' < "/var/lib/gitpkg/${PKG3}/commit")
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
    local -a children=()
    local pid child rc runner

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

    mapfile -t children < <(pgrep -P "$pid")
    kill -"$sig" "$pid" 2>/dev/null || true
    for child in "${children[@]}"; do
        kill -"$sig" -- "-$child" 2>/dev/null || kill -"$sig" "$child" 2>/dev/null || true
    done

    wait "$runner"; rc=$?
    [[ "$rc" -eq "$expected" ]] \
        && ok "$sig: exit code $expected" \
        || fail "$sig: exit code $rc (want $expected)"
    _assert_pkg3_state "$sig"
}

# ── Create local bare remote + working clone ──────────────

git -c init.defaultBranch=main init --bare "$REMOTE" &>/dev/null
git clone "$REMOTE" "$WORK" &>/dev/null
BRANCH=main

# ── v1: Makefile + binary + depends ───────────────────────

printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG" > "${WORK}/Makefile"
printf '#!/bin/sh\necho v1\n' > "${WORK}/mybin"
chmod +x "${WORK}/mybin"
printf 'system:coreutils\n' > "${WORK}/depends"

_commit "v1"
git -C "$WORK" push origin "$BRANCH" &>/dev/null
V1=$(git -C "$WORK" rev-parse HEAD)

# ══════════════════════════════════════════════════════════
# Simulate an installed v1 package
# (mirrors what 'gitpkg install' leaves behind)
# ══════════════════════════════════════════════════════════

printf '\n── Setup: simulating installed v1 ─────────────\n'

git clone "$REMOTE" "/var/cache/gitpkg/${PKG}" &>/dev/null
mkdir -p "/var/lib/gitpkg/${PKG}"
printf '%s\n' "$V1" > "/var/lib/gitpkg/${PKG}/commit"
printf 'usr/bin/%s\n' "$PKG" > "/var/lib/gitpkg/${PKG}/files"
install -Dm755 "${WORK}/mybin" "/usr/bin/${PKG}"

[[ -f "/usr/bin/${PKG}" ]]          && ok "v1 binary deployed" || fail "v1 binary missing"
[[ "$("/usr/bin/${PKG}")" == "v1" ]] && ok "v1 outputs correctly" || fail "v1 output wrong"

# ══════════════════════════════════════════════════════════
# Test 1 — standalone update
#
# This is the primary regression test.  The bug was:
#   [[ -f "${workdir}/backup" ]]   # workdir: unbound variable
# Fixed to:
#   [[ -f "${srcdir}/backup" ]]
#
# We push v2 with updated depends + a new backup file
# and verify the update succeeds AND metadata is synced.
# ══════════════════════════════════════════════════════════

printf '\n── Test 1: standalone update ──────────────────\n'

printf '#!/bin/sh\necho v2\n' > "${WORK}/mybin"
printf 'system:coreutils\nsystem:findutils\n' > "${WORK}/depends"
printf '/etc/%s.conf\n' "$PKG" > "${WORK}/backup"

_commit "v2"
git -C "$WORK" push &>/dev/null
V2=$(git -C "$WORK" rev-parse HEAD)

if output=$(gitpkg update "$PKG" --nosig --skip-inspect --nodeps 2>&1); then
    ok "update exited 0"
else
    fail "update crashed (rc=$?): $(echo "$output" | tail -1)"
fi

stored=$(tr -cd 'a-f0-9' < "/var/lib/gitpkg/${PKG}/commit")
[[ "$stored" == "$V2" ]] \
    && ok "commit advanced to v2" \
    || fail "commit mismatch: want ${V2:0:12}, got ${stored:0:12}"

if [[ -f "/usr/bin/${PKG}" ]]; then
    out=$("/usr/bin/${PKG}" 2>&1 || true)
    [[ "$out" == "v2" ]] && ok "binary outputs v2" || fail "binary still v1: ${out}"
else
    fail "binary missing after update"
fi

# Metadata sync (the exact code path that was broken)
[[ -f "/var/lib/gitpkg/${PKG}/depends" ]] \
    && ok "depends synced to dbdir" \
    || fail "depends NOT synced — workdir bug"

if [[ -f "/var/lib/gitpkg/${PKG}/depends" ]]; then
    grep -q findutils "/var/lib/gitpkg/${PKG}/depends" \
        && ok "depends contains v2 entries" \
        || fail "depends has stale v1 content"
fi

[[ -f "/var/lib/gitpkg/${PKG}/backup" ]] \
    && ok "backup list synced to dbdir" \
    || fail "backup list NOT synced — workdir bug"

# ══════════════════════════════════════════════════════════
# Test 2 — update when already up to date
# ══════════════════════════════════════════════════════════

printf '\n── Test 2: update (already up to date) ────────\n'

output=$(gitpkg update "$PKG" --nosig --skip-inspect 2>&1)
echo "$output" | grep -qi "up to date" \
    && ok "reports up to date" \
    || fail "expected 'up to date': ${output}"

# ══════════════════════════════════════════════════════════
# Test 3 — dry-run update (nothing should change)
# ══════════════════════════════════════════════════════════

printf '\n── Test 3: update --dry-run ───────────────────\n'

printf '#!/bin/sh\necho v3\n' > "${WORK}/mybin"
_commit "v3"
git -C "$WORK" push &>/dev/null
V3=$(git -C "$WORK" rev-parse HEAD)

output=$(gitpkg update "$PKG" --nosig --skip-inspect --nodeps -n 2>&1)
echo "$output" | grep -qi "would update" \
    && ok "dry-run shows 'would update'" \
    || fail "dry-run message wrong: ${output}"

stored=$(tr -cd 'a-f0-9' < "/var/lib/gitpkg/${PKG}/commit")
[[ "$stored" == "$V2" ]] \
    && ok "commit unchanged after dry-run" \
    || fail "dry-run modified commit"

out=$("/usr/bin/${PKG}" 2>&1 || true)
[[ "$out" == "v2" ]] \
    && ok "binary unchanged after dry-run" \
    || fail "dry-run modified binary: ${out}"

# ══════════════════════════════════════════════════════════
# Test 4 — real update to v3
# ══════════════════════════════════════════════════════════

printf '\n── Test 4: real update to v3 ──────────────────\n'

if gitpkg update "$PKG" --nosig --skip-inspect --nodeps &>/dev/null; then
    ok "v3 update exited 0"
else
    fail "v3 update failed"
fi

if [[ -f "/usr/bin/${PKG}" ]]; then
    out=$("/usr/bin/${PKG}" 2>&1 || true)
    [[ "$out" == "v3" ]] && ok "binary outputs v3" || fail "binary not v3: ${out}"
else
    fail "binary missing after v3 update"
fi

# ══════════════════════════════════════════════════════════
# Test 5 — update with source cache missing (re-clone)
# ══════════════════════════════════════════════════════════

printf '\n── Test 5: update after srcdir deleted ────────\n'

rm -rf "/var/cache/gitpkg/${PKG}"

# Record the remote URL so gitpkg can re-clone
printf '%s\n' "file://${REMOTE}" > "/var/lib/gitpkg/${PKG}/urls"

printf '#!/bin/sh\necho v4\n' > "${WORK}/mybin"
_commit "v4"
git -C "$WORK" push &>/dev/null

if gitpkg update "$PKG" --nosig --skip-inspect --nodeps &>/dev/null; then
    ok "re-clone + update exited 0"
else
    fail "re-clone + update failed"
fi

if [[ -f "/usr/bin/${PKG}" ]]; then
    out=$("/usr/bin/${PKG}" 2>&1 || true)
    [[ "$out" == "v4" ]] && ok "binary outputs v4" || fail "binary not v4: ${out}"
else
    fail "binary missing after re-clone update"
fi

# ══════════════════════════════════════════════════════════
# Test 6 — remove
# ══════════════════════════════════════════════════════════

printf '\n── Test 6: remove ─────────────────────────────\n'

if gitpkg remove "$PKG" -y --nodeps &>/dev/null; then
    ok "remove exited 0"
else
    fail "remove failed"
fi

[[ ! -f "/usr/bin/${PKG}" ]]        && ok "binary removed"  || fail "binary still exists"
[[ ! -d "/var/lib/gitpkg/${PKG}" ]] && ok "db entry removed" || fail "db entry remains"

# ══════════════════════════════════════════════════════════
# Test 7 — install via direct URL
# ══════════════════════════════════════════════════════════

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

[[ -f "/usr/bin/${PKG2}" ]] && ok "PKG2 binary deployed" || fail "PKG2 binary missing"
out=$("/usr/bin/${PKG2}" 2>&1 || true)
[[ "$out" == "url-installed" ]] && ok "PKG2 outputs correctly" || fail "PKG2 output: ${out}"

[[ -d "/var/lib/gitpkg/${PKG2}" ]] && ok "PKG2 dbdir exists" || fail "PKG2 dbdir missing"

# ══════════════════════════════════════════════════════════
# Test 8 — re-install by URL when already installed
# ══════════════════════════════════════════════════════════

printf '\n── Test 8: reinstall by URL when already installed ─\n'

output=$(gitpkg install "file://${REMOTE2}" --needed --nosig --skip-inspect --nodeps -y 2>&1)
echo "$output" | grep -qi "up to date" \
    && ok "reinstall with --needed reports up to date" \
    || fail "expected 'up to date': ${output}"

output=$(gitpkg install "file://${REMOTE2}" --nosig --skip-inspect --nodeps -y 2>&1)
echo "$output" | grep -qi "reinstalling" \
    && ok "reinstall without --needed shows warning" \
    || fail "expected reinstall warning: ${output}"

[[ -f "/usr/bin/${PKG2}" ]] && ok "PKG2 binary still exists after reinstall" || fail "PKG2 binary missing"
out=$("/usr/bin/${PKG2}" 2>&1 || true)
[[ "$out" == "url-installed" ]] && ok "PKG2 still outputs correctly" || fail "PKG2 output changed: ${out}"

# ══════════════════════════════════════════════════════════
# Test 9 — multi-remove
# ══════════════════════════════════════════════════════════

printf '\n── Test 9: multi-remove ─────────────────────────\n'

# Re-install PKG via URL (was removed in test 6) so we have two to remove
if output=$(gitpkg install "file://${REMOTE}" --nosig --skip-inspect --nodeps -y 2>&1); then
    ok "PKG re-installed for multi-remove test" || true
else
    fail "PKG re-install failed: $(echo "$output" | tail -1)"
fi

[[ -d "/var/lib/gitpkg/${PKG}" && -d "/var/lib/gitpkg/${PKG2}" ]] \
    && ok "both packages installed before multi-remove" \
    || fail "not both installed"

if output=$(gitpkg remove "$PKG" "$PKG2" -y --nodeps 2>&1); then
    ok "multi-remove exited 0"
else
    fail "multi-remove failed: $(echo "$output" | tail -1)"
fi

[[ ! -f "/usr/bin/${PKG}" ]]  && ok "PKG binary removed"  || fail "PKG binary still exists"
[[ ! -f "/usr/bin/${PKG2}" ]] && ok "PKG2 binary removed" || fail "PKG2 binary still exists"
[[ ! -d "/var/lib/gitpkg/${PKG}" ]]  && ok "PKG dbdir removed"  || fail "PKG dbdir still exists"
[[ ! -d "/var/lib/gitpkg/${PKG2}" ]] && ok "PKG2 dbdir removed" || fail "PKG2 dbdir still exists"

# ══════════════════════════════════════════════════════════
# Test 10 — failed build keeps the installed version
# ══════════════════════════════════════════════════════════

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

cp "/var/lib/gitpkg/${PKG3}/files" "${TMP}/pkg3.files.v1"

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

out=$("/usr/bin/${PKG3}" 2>&1 || true)
[[ "$out" == "v1" ]] \
    && ok "failed build kept v1 binary" \
    || fail "failed build changed binary: ${out}"
cmp -s "${TMP}/pkg3.files.v1" "/var/lib/gitpkg/${PKG3}/files" \
    && ok "failed build kept files list" \
    || fail "failed build changed files list"
stored=$(tr -cd 'a-f0-9' < "/var/lib/gitpkg/${PKG3}/commit")
[[ "$stored" == "$V1_3" ]] \
    && ok "failed build kept commit" \
    || fail "failed build changed commit"

# ══════════════════════════════════════════════════════════
# Test 11 — SIGINT, SIGTERM, and SIGHUP during build
# ══════════════════════════════════════════════════════════

printf '\n── Test 11: signals during build ──────────────\n'

printf 'PREFIX = /usr\nbuild:\n\t@touch "$(CURDIR)/build.started.%s"\n\t@mkfifo "$(CURDIR)/build.sync.%s"\n\t@read -r _ < "$(CURDIR)/build.sync.%s"\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG3" "$PKG3" "$PKG3" "$PKG3" > "${WORK3}/Makefile"
printf '#!/bin/sh\necho v3\n' > "${WORK3}/mybin"
_commit_at "$WORK3" v3
git -C "$WORK3" push origin main &>/dev/null

_run_update_with_signal INT 130
_run_update_with_signal TERM 143
_run_update_with_signal HUP 129

# ══════════════════════════════════════════════════════════
# Test 12 — dry-run reinstall leaves the database alone
# ══════════════════════════════════════════════════════════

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

before=$(_db_fingerprint "/var/lib/gitpkg/${PKG4}")
output=$(gitpkg install "file://${REMOTE4}" --nosig --skip-inspect --nodeps -n 2>&1)
echo "$output" | grep -q "Would deploy" \
    && ok "dry-run reinstall staged the package" \
    || fail "dry-run reinstall did not stage: ${output}"
after=$(_db_fingerprint "/var/lib/gitpkg/${PKG4}")
[[ "$before" == "$after" ]] \
    && ok "dry-run reinstall left dbdir unchanged" \
    || fail "dry-run reinstall changed dbdir"
out=$("/usr/bin/${PKG4}" 2>&1 || true)
[[ "$out" == "pkg4" ]] \
    && ok "dry-run reinstall left binary intact" \
    || fail "dry-run reinstall changed binary: ${out}"

# ══════════════════════════════════════════════════════════
# Test 13 — packages without a commit file
# ══════════════════════════════════════════════════════════

printf '\n── Test 13: missing commit file ───────────────\n'

NOCMT="gitpkg-inttest-nocommit-${$}-${RANDOM}"
mkdir -p "/var/lib/gitpkg/${NOCMT}"
printf 'usr/bin/%s\n' "$NOCMT" > "/var/lib/gitpkg/${NOCMT}/files"

if output=$(gitpkg list 2>&1); then
    ok "list works without commit file"
else
    fail "list failed without commit file"
fi
echo "$output" | grep -q "$NOCMT" \
    && ok "list shows package without commit" \
    || fail "list omitted package without commit"

if output=$(gitpkg status 2>&1); then
    ok "status works without commit file"
else
    fail "status failed without commit file"
fi
echo "$output" | grep -q "$NOCMT" \
    && ok "status shows package without commit" \
    || fail "status omitted package without commit"

if output=$(gitpkg install "$NOCMT" --needed --nosig --skip-inspect --nodeps 2>&1); then
    ok "install --needed works without commit file"
else
    fail "install --needed failed without commit file"
fi
echo "$output" | grep -qi "up to date" \
    && ok "install --needed treats package as installed" \
    || fail "install --needed did not report up to date: ${output}"

# ══════════════════════════════════════════════════════════
# Results
# ══════════════════════════════════════════════════════════

printf '\n════════════════════════════════════════════════\n'
printf ' Results: %d passed, %d failed\n' "$PASS" "$FAIL"
printf '════════════════════════════════════════════════\n'
[[ $FAIL -eq 0 ]]
