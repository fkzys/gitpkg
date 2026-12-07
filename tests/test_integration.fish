#!/usr/bin/env fish
# Exercises the full lifecycle: install → update → remove.
#
# Requirements: root, bwrap, git, make
# Usage:        sudo fish tests/test_integration.fish

# Preflight

if test (id -u) -ne 0
    echo "SKIP: requires root"
    exit 0
end
for dep in bwrap git make find sha256sum timeout
    command -sq "$dep"; or begin
        echo "SKIP: $dep not found"
        exit 0
    end
end

set -g PASS 0
set -g FAIL 0

function ok
    set -g PASS (math $PASS + 1)
    printf '  ok: %s\n' "$argv[1]"
end

function fail
    set -g FAIL (math $FAIL + 1)
    printf '  FAIL: %s\n' "$argv[1]"
end

set -g PROJECT_ROOT (realpath (dirname (realpath -- (status filename)))/..)

# Source shared constants without auto-initialization.
set -g _GITPKG_NO_INIT 1
source "$PROJECT_ROOT/lib/common.fish"

# Bootstrap gitpkg from source tree if not installed

set -g _SELF_INSTALLED 0
set -g _STUB_INSTALLED 0

if not command -sq gitpkg
    printf ':: Installing gitpkg from source tree...\n'
    install -Dm755 "$PROJECT_ROOT/gitpkg" /usr/bin/gitpkg
    install -Dm644 "$PROJECT_ROOT/lib/common.fish" /usr/lib/gitpkg/common.fish
    install -Dm644 "$PROJECT_ROOT/lib/sandbox.fish" /usr/lib/gitpkg/sandbox.fish
    install -Dm644 "$PROJECT_ROOT/lib/package.fish" /usr/lib/gitpkg/package.fish
    if not command -sq verify-lib
        printf '#!/bin/sh\necho "$1"\n' >/usr/bin/verify-lib
        chmod 755 /usr/bin/verify-lib
        set -g _STUB_INSTALLED 1
    end
    command mkdir -p /etc/gitpkg /var/lib/gitpkg /var/cache/gitpkg
    set -g _SELF_INSTALLED 1
end

# Test state

set -g TMP (mktemp -d /tmp/gitpkg-inttest.XXXXXX)
set -g PKG "gitpkg-inttest-"(id -u)"-"(random)
set -g REMOTE "$TMP/$PKG"
set -g WORK "$TMP/work"
set -g PKG2 ""
set -g PKG3 ""
set -g V1 ""

function cleanup --on-event fish_exit
    command rm -rf "/var/lib/gitpkg/$PKG"
    command rm -rf "/var/cache/gitpkg/$PKG"
    command rm -f "/usr/bin/$PKG"
    if test -n "$PKG2"
        command rm -rf "/var/lib/gitpkg/$PKG2"
        command rm -rf "/var/cache/gitpkg/$PKG2"
        command rm -f "/usr/bin/$PKG2"
    end
    if test -n "$PKG3"
        command rm -rf "/var/lib/gitpkg/$PKG3"
        command rm -rf "/var/cache/gitpkg/$PKG3"
        command rm -f "/usr/bin/$PKG3"
    end
    command rm -f "$LOCK_FILE"
    command rm -rf "$LOCK_FILE.d"
    command rm -rf "$TMP"
    if test "$_SELF_INSTALLED" -eq 1
        command rm -f /usr/bin/gitpkg
        command rm -rf /usr/lib/gitpkg
        if test "$_STUB_INSTALLED" -eq 1
            command rm -f /usr/bin/verify-lib
        end
    end
end

printf '\n════════════════════════════════════════════════\n'
printf ' gitpkg integration tests\n'
printf ' package: %s\n' "$PKG"
printf '════════════════════════════════════════════════\n'

# Helpers

function _commit
    set -l msg $argv[1]
    env GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
        GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
        git -C "$WORK" add -A >/dev/null 2>&1
    env GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
        GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
        git -C "$WORK" commit -m "$msg" >/dev/null 2>&1
end

# Locate a running build's marker without hardcoding the temp-dir layout: the
# prefix is the shared constant the code uses, so renaming it there keeps this
# in sync.
set -g BUILD_MARKER_GLOB "/tmp/$GITPKG_TMP_PREFIX-build.*/build.started"

# Wait until a build has started (its marker exists), so a signal is delivered
# while the build runs rather than before/after it.
function _wait_build_marker
    for i in (seq 400)
        if test (count (command find /tmp -maxdepth 2 -path "$BUILD_MARKER_GLOB" -print -quit 2>/dev/null)) -gt 0
            return 0
        end
        sleep 0.1
    end
    return 1
end

# Let a blocked build finish.
function _release_build_marker
    command find /tmp -maxdepth 2 -path "$BUILD_MARKER_GLOB" -delete 2>/dev/null
end

# Runs gitpkg in the background and records its pid and true exit status
# (fish's own wait does not propagate the exit status).
printf '%s\n' \
    '#!/bin/sh' \
    'cmd=$1; pidfile=$2; statusfile=$3; shift 3' \
    '"$cmd" "$@" >/dev/null 2>&1 &' \
    'pid=$!' \
    'echo "$pid" > "$pidfile"' \
    'wait "$pid"' \
    'echo "$?" > "$statusfile"' >"$TMP/wrap.sh"

# Run <cmd...> through the wrapper, send <signal> once its build starts,
# release the build, and store the captured exit status in $_SIG_RC.
# Usage: _signal_run <signal> <cmd> [args...]
function _signal_run
    set -l sig $argv[1]
    set -g _SIG_RC ""
    set -l pidfile "$TMP/pid.$sig"
    set -l statusfile "$TMP/status.$sig"
    command rm -f "$pidfile" "$statusfile"

    sh "$TMP/wrap.sh" $argv[2] "$pidfile" "$statusfile" $argv[3..-1] &
    set -l wpid $last_pid

    set -l cpid ""
    for i in (seq 400)
        if test -s "$pidfile"
            set cpid (command cat "$pidfile")
            break
        end
        sleep 0.1
    end

    if test -z "$cpid"
        fail "$sig: child pid not recorded"
    else if _wait_build_marker
        kill -$sig $cpid 2>/dev/null
    else
        fail "$sig: build marker never appeared"
        kill -$sig $cpid 2>/dev/null
    end
    _release_build_marker

    wait $wpid
    set -g _SIG_RC (command cat "$statusfile" 2>/dev/null)
end

# Clear leftover transient dirs so a stale build marker can't confuse a wait.
function _clear_transient
    command find /tmp -maxdepth 1 \
        \( -name "$GITPKG_TMP_PREFIX-build.*" -o -name "$GITPKG_TMP_PREFIX-stage.*" \) \
        -exec rm -rf {} + 2>/dev/null
end

# Create local bare remote + working clone

git -c init.defaultBranch=main init --bare "$REMOTE" >/dev/null 2>&1
git clone "$REMOTE" "$WORK" >/dev/null 2>&1
set -g BRANCH main

# v1: Makefile + binary + depends

printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG" >"$WORK/Makefile"
printf '#!/bin/sh\necho v1\n' >"$WORK/mybin"
chmod +x "$WORK/mybin"
printf 'system:coreutils\n' >"$WORK/depends"

_commit "v1"
git -C "$WORK" push origin "$BRANCH" >/dev/null 2>&1
set -g V1 (git -C "$WORK" rev-parse HEAD)

printf '\n── Setup: simulating installed v1 ─────────────\n'

git clone "$REMOTE" "/var/cache/gitpkg/$PKG" >/dev/null 2>&1
command mkdir -p "/var/lib/gitpkg/$PKG"
printf '%s\n' "$V1" >"/var/lib/gitpkg/$PKG/commit"
printf 'usr/bin/%s\n' "$PKG" >"/var/lib/gitpkg/$PKG/files"
install -Dm755 "$WORK/mybin" "/usr/bin/$PKG"

if test -f "/usr/bin/$PKG"
    ok "v1 binary deployed"
else
    fail "v1 binary missing"
end
if test ("/usr/bin/$PKG" 2>&1) = "v1"
    ok "v1 outputs correctly"
else
    fail "v1 output wrong"
end

printf '\n── Test 1: standalone update ──────────────────\n'

printf '#!/bin/sh\necho v2\n' >"$WORK/mybin"
printf 'system:coreutils\nsystem:findutils\n' >"$WORK/depends"
printf '/etc/%s.conf\n' "$PKG" >"$WORK/backup"

_commit "v2"
git -C "$WORK" push >/dev/null 2>&1
set -g V2 (git -C "$WORK" rev-parse HEAD)

set -l output (gitpkg update "$PKG" --nosig --skip-inspect --nodeps 2>&1)
set -l rc $status
if test $rc -eq 0
    ok "update exited 0"
else
    fail "update crashed (rc=$rc): "(echo "$output" | tail -1)
end

set -l stored (tr -cd 'a-f0-9' <"/var/lib/gitpkg/$PKG/commit")
if test "$stored" = "$V2"
    ok "commit advanced to v2"
else
    fail "commit mismatch: want "(string sub -l 12 -- "$V2")", got "(string sub -l 12 -- "$stored")
end

if test -f "/usr/bin/$PKG"
    set -l out ("/usr/bin/$PKG" 2>&1)
    if test "$out" = "v2"
        ok "binary outputs v2"
    else
        fail "binary still v1: $out"
    end
else
    fail "binary missing after update"
end

if test -f "/var/lib/gitpkg/$PKG/depends"
    ok "depends synced to dbdir"
else
    fail "depends NOT synced"
end

if test -f "/var/lib/gitpkg/$PKG/depends"
    if grep -q findutils "/var/lib/gitpkg/$PKG/depends"
        ok "depends contains v2 entries"
    else
        fail "depends has stale v1 content"
    end
end

if test -f "/var/lib/gitpkg/$PKG/backup"
    ok "backup list synced to dbdir"
else
    fail "backup list NOT synced"
end

printf '\n── Test 2: update (already up to date) ────────\n'

set output (gitpkg update "$PKG" --nosig --skip-inspect 2>&1)
if string match -qi '*up to date*' -- "$output"
    ok "reports up to date"
else
    fail "expected 'up to date': $output"
end

printf '\n── Test 3: update --dry-run ───────────────────\n'

printf '#!/bin/sh\necho v3\n' >"$WORK/mybin"
_commit "v3"
git -C "$WORK" push >/dev/null 2>&1
set -g V3 (git -C "$WORK" rev-parse HEAD)

set output (gitpkg update "$PKG" --nosig --skip-inspect --nodeps -n 2>&1)
if string match -qi '*would update*' -- "$output"
    ok "dry-run shows 'would update'"
else
    fail "dry-run message wrong: $output"
end

set stored (tr -cd 'a-f0-9' <"/var/lib/gitpkg/$PKG/commit")
if test "$stored" = "$V2"
    ok "commit unchanged after dry-run"
else
    fail "dry-run modified commit"
end

set out ("/usr/bin/$PKG" 2>&1)
if test "$out" = "v2"
    ok "binary unchanged after dry-run"
else
    fail "dry-run modified binary: $out"
end

printf '\n── Test 4: real update to v3 ──────────────────\n'

gitpkg update "$PKG" --nosig --skip-inspect --nodeps >/dev/null 2>&1
set rc $status
if test $rc -eq 0
    ok "v3 update exited 0"
else
    fail "v3 update failed"
end

if test -f "/usr/bin/$PKG"
    set out ("/usr/bin/$PKG" 2>&1)
    if test "$out" = "v3"
        ok "binary outputs v3"
    else
        fail "binary not v3: $out"
    end
else
    fail "binary missing after v3 update"
end

printf '\n── Test 5: update after srcdir deleted ────────\n'

command rm -rf "/var/cache/gitpkg/$PKG"

# Record the remote URL so gitpkg can re-clone
printf '%s\n' "file://$REMOTE" >"/var/lib/gitpkg/$PKG/urls"

printf '#!/bin/sh\necho v4\n' >"$WORK/mybin"
_commit "v4"
git -C "$WORK" push >/dev/null 2>&1

gitpkg update "$PKG" --nosig --skip-inspect --nodeps >/dev/null 2>&1
set rc $status
if test $rc -eq 0
    ok "re-clone + update exited 0"
else
    fail "re-clone + update failed"
end

if test -f "/usr/bin/$PKG"
    set out ("/usr/bin/$PKG" 2>&1)
    if test "$out" = "v4"
        ok "binary outputs v4"
    else
        fail "binary not v4: $out"
    end
else
    fail "binary missing after re-clone update"
end

printf '\n── Test 6: remove ─────────────────────────────\n'

gitpkg remove "$PKG" -y --nodeps >/dev/null 2>&1
set rc $status
if test $rc -eq 0
    ok "remove exited 0"
else
    fail "remove failed"
end

if not test -f "/usr/bin/$PKG"
    ok "binary removed"
else
    fail "binary still exists"
end
if not test -d "/var/lib/gitpkg/$PKG"
    ok "db entry removed"
else
    fail "db entry remains"
end

printf '\n── Test 7: install via direct URL ──────────────\n'

set -g PKG2 "gitpkg-inttest2-"(id -u)"-"(random)
set -g REMOTE2 "$TMP/$PKG2"
set -g WORK2 "$TMP/work2"

git -c init.defaultBranch=main init --bare "$REMOTE2" >/dev/null 2>&1
git clone "$REMOTE2" "$WORK2" >/dev/null 2>&1

printf 'PREFIX = /usr\ninstall:\n\tinstall -Dm755 mybin2 $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG2" >"$WORK2/Makefile"
printf '#!/bin/sh\necho url-installed\n' >"$WORK2/mybin2"
chmod +x "$WORK2/mybin2"
env GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
    git -C "$WORK2" add -A >/dev/null 2>&1
env GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
    git -C "$WORK2" commit -m "initial" >/dev/null 2>&1
git -C "$WORK2" push origin main >/dev/null 2>&1

set output (gitpkg install "file://$REMOTE2" --nosig --skip-inspect --nodeps -y 2>&1)
set rc $status
if test $rc -eq 0
    ok "URL install exited 0"
else
    fail "URL install failed: "(echo "$output" | tail -1)
end

if test -f "/usr/bin/$PKG2"
    ok "PKG2 binary deployed"
else
    fail "PKG2 binary missing"
end
set out ("/usr/bin/$PKG2" 2>&1)
if test "$out" = "url-installed"
    ok "PKG2 outputs correctly"
else
    fail "PKG2 output: $out"
end

if test -d "/var/lib/gitpkg/$PKG2"
    ok "PKG2 dbdir exists"
else
    fail "PKG2 dbdir missing"
end

printf '\n── Test 8: reinstall by URL when already installed ─\n'

set output (gitpkg install "file://$REMOTE2" --needed --nosig --skip-inspect --nodeps -y 2>&1)
if string match -qi '*up to date*' -- "$output"
    ok "reinstall with --needed reports up to date"
else
    fail "expected 'up to date': $output"
end

set output (gitpkg install "file://$REMOTE2" --nosig --skip-inspect --nodeps -y 2>&1)
if string match -qi '*reinstalling*' -- "$output"
    ok "reinstall without --needed shows warning"
else
    fail "expected reinstall warning: $output"
end

if test -f "/usr/bin/$PKG2"
    ok "PKG2 binary still exists after reinstall"
else
    fail "PKG2 binary missing"
end
set out ("/usr/bin/$PKG2" 2>&1)
if test "$out" = "url-installed"
    ok "PKG2 still outputs correctly"
else
    fail "PKG2 output changed: $out"
end

printf '\n── Test 9: multi-remove ─────────────────────────\n'

# Re-install PKG via URL for multi-remove.
set output (gitpkg install "file://$REMOTE" --nosig --skip-inspect --nodeps -y 2>&1)
set rc $status
if test $rc -eq 0
    ok "PKG re-installed for multi-remove test"
else
    fail "PKG re-install failed: "(echo "$output" | tail -1)
end

if test -d "/var/lib/gitpkg/$PKG"; and test -d "/var/lib/gitpkg/$PKG2"
    ok "both packages installed before multi-remove"
else
    fail "not both installed"
end

set output (gitpkg remove "$PKG" "$PKG2" -y --nodeps 2>&1)
set rc $status
if test $rc -eq 0
    ok "multi-remove exited 0"
else
    fail "multi-remove failed: "(echo "$output" | tail -1)
end

if not test -f "/usr/bin/$PKG"
    ok "PKG binary removed"
else
    fail "PKG binary still exists"
end
if not test -f "/usr/bin/$PKG2"
    ok "PKG2 binary removed"
else
    fail "PKG2 binary still exists"
end
if not test -d "/var/lib/gitpkg/$PKG"
    ok "PKG dbdir removed"
else
    fail "PKG dbdir still exists"
end
if not test -d "/var/lib/gitpkg/$PKG2"
    ok "PKG2 dbdir removed"
else
    fail "PKG2 dbdir still exists"
end

printf '\n── Test 10: signal handling ───────────────────\n'

# Package whose build starts, then blocks until the test releases it.
set -g PKG3 "gitpkg-inttest3-"(id -u)"-"(random)
set -g REMOTE3 "$TMP/$PKG3"
set -g WORK3 "$TMP/work3"

git -c init.defaultBranch=main init --bare "$REMOTE3" >/dev/null 2>&1
git clone "$REMOTE3" "$WORK3" >/dev/null 2>&1

printf 'PREFIX = /usr\nbuild:\n\ttouch build.started\n\tcnt=0; while [ -f build.started ] && [ $$cnt -lt 300 ]; do sleep 0.1; cnt=$$((cnt+1)); done\ninstall:\n\tinstall -Dm755 mybin3 $(DESTDIR)$(PREFIX)/bin/%s\n' \
    "$PKG3" >"$WORK3/Makefile"
printf '#!/bin/sh\necho sig\n' >"$WORK3/mybin3"
chmod +x "$WORK3/mybin3"
env GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
    git -C "$WORK3" add -A >/dev/null 2>&1
env GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test \
    git -C "$WORK3" commit -m "initial" >/dev/null 2>&1
git -C "$WORK3" push origin main >/dev/null 2>&1

for sig in INT TERM
    _clear_transient
    _signal_run $sig gitpkg install "file://$REMOTE3" --nosig --skip-inspect --nodeps -y

    set -l want 130
    test "$sig" = TERM; and set want 143
    if test -n "$_SIG_RC"; and test "$_SIG_RC" -eq "$want"
        ok "install SIG$sig exits $want"
    else
        fail "install SIG$sig exited '$_SIG_RC' (want $want)"
    end
    if not test -e "$LOCK_FILE"; and not test -d "$LOCK_FILE.d"
        ok "install SIG$sig released the lock"
    else
        fail "install SIG$sig leaked the lock"
    end
    if not test -e "/usr/bin/$PKG3"
        ok "install SIG$sig left nothing deployed"
    else
        fail "install SIG$sig partially deployed"
        command rm -f "/usr/bin/$PKG3"
    end
    command rm -rf "/var/lib/gitpkg/$PKG3" "/var/cache/gitpkg/$PKG3"
end

printf '\n── Test 11: signal during update ──────────────\n'

# Install PKG at its current remote HEAD, then push a version whose *staging*
# blocks, so the signal lands after the build but before the old version's
# files are removed — the window where a premature $dbdir/files rewrite would
# desync the database from the system.
set -l out (gitpkg install "file://$REMOTE" --nosig --skip-inspect --nodeps -y 2>&1)
if test $status -eq 0; and test -f "/usr/bin/$PKG"
    ok "PKG installed for the update-signal test"
else
    fail "PKG install failed: "(echo "$out" | tail -1)
end
set -g PRE_UPDATE_COMMIT (tr -cd 'a-f0-9' <"/var/lib/gitpkg/$PKG/commit")
set -g PRE_UPDATE_FILES (tr -d '\n' <"/var/lib/gitpkg/$PKG/files")

# The new version stages an extra file, so its filelist differs from the old
# one — otherwise a premature rewrite would be undetectable.
printf 'PREFIX = /usr\ninstall:\n\ttouch build.started\n\tcnt=0; while [ -f build.started ] && [ $$cnt -lt 300 ]; do sleep 0.1; cnt=$$((cnt+1)); done\n\tinstall -Dm755 mybin $(DESTDIR)$(PREFIX)/bin/%s\n\tinstall -Dm755 myextra $(DESTDIR)$(PREFIX)/bin/%s-extra\n' \
    "$PKG" "$PKG" >"$WORK/Makefile"
printf '#!/bin/sh\necho v5\n' >"$WORK/mybin"
printf '#!/bin/sh\necho extra\n' >"$WORK/myextra"
_commit "v5"
git -C "$WORK" push origin "$BRANCH" >/dev/null 2>&1

for sig in INT TERM
    _clear_transient
    _signal_run $sig gitpkg update "$PKG" --nosig --skip-inspect --nodeps

    set -l want 130
    test "$sig" = TERM; and set want 143
    if test -n "$_SIG_RC"; and test "$_SIG_RC" -eq "$want"
        ok "update SIG$sig exits $want"
    else
        fail "update SIG$sig exited '$_SIG_RC' (want $want)"
    end
    if not test -e "$LOCK_FILE"; and not test -d "$LOCK_FILE.d"
        ok "update SIG$sig released the lock"
    else
        fail "update SIG$sig leaked the lock"
    end
    if test -f "/usr/bin/$PKG"; and test ("/usr/bin/$PKG" 2>&1) = "v4"
        ok "update SIG$sig left the old version intact"
    else
        fail "update SIG$sig left the package broken"
    end
    set -l stored (tr -cd 'a-f0-9' <"/var/lib/gitpkg/$PKG/commit")
    if test "$stored" = "$PRE_UPDATE_COMMIT"
        ok "update SIG$sig did not advance the commit"
    else
        fail "update SIG$sig changed the recorded commit"
    end
    set -l nowfiles (tr -d '\n' <"/var/lib/gitpkg/$PKG/files")
    if test "$nowfiles" = "$PRE_UPDATE_FILES"
        ok "update SIG$sig left the file list unchanged"
    else
        fail "update SIG$sig rewrote the file list before removing the old version"
    end
end

printf '\n════════════════════════════════════════════════\n'
printf ' Results: %d passed, %d failed\n' "$PASS" "$FAIL"
printf '════════════════════════════════════════════════\n'
test $FAIL -eq 0
