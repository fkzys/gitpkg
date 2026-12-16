#!/usr/bin/env bash
# Shared test harness for gitpkg unit tests.
# Sourced by individual test files.
#
# Provides:
#   - Assertion functions ok and fail
#   - Section headers
#   - Temporary TMPDIR_TEST with EXIT cleanup
#   - PROJECT_ROOT and SCRIPT_DIR variables
#   - Sources gitpkg and its libraries with _GITPKG_NO_INIT=1
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

set -uo pipefail
# Note: no -e. Tests must continue running when assertions fail
# so failures can be counted and reported by summary().

PASS=0
FAIL=0
SKIP=0
TESTS=0

ok()   { PASS=$((PASS + 1)); TESTS=$((TESTS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); TESTS=$((TESTS + 1)); echo "  ✗ $1"; }
skip() { SKIP=$((SKIP + 1)); TESTS=$((TESTS + 1)); echo "  ⊘ $1"; }

section() { echo ""; echo "── $1 ──"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=./bootstrap.sh
source "${SCRIPT_DIR}/bootstrap.sh"
gitpkg_test_bootstrap "$PROJECT_ROOT"

TMPDIR_TEST=$(mktemp -d)
trap 'chmod -R u+rwX "$TMPDIR_TEST" 2>/dev/null; rm -rf "$TMPDIR_TEST"' EXIT

setup_paths() {
    chmod -R u+rwX "${TMPDIR_TEST}/root" 2>/dev/null
    rm -rf "${TMPDIR_TEST}/var" "${TMPDIR_TEST}/run" "${TMPDIR_TEST}/etc" "${TMPDIR_TEST}/root"
    gitpkg_set_test_paths "$TMPDIR_TEST"
    SYSROOT=""
    mkdir -p "$DBDIR" "$SRCDIR" "$LOCK_DIR" "$CONFDIR"
}

setup_paths

MOCK_BIN="${TMPDIR_TEST}/mock_bin"
mkdir -p "$MOCK_BIN"

ORIG_PATH="$PATH"

install_mock_bwrap() {
    cp "${SCRIPT_DIR}/mock-bwrap.sh" "${MOCK_BIN}/bwrap"
    chmod +x "${MOCK_BIN}/bwrap"
    export PATH="${MOCK_BIN}:${ORIG_PATH}"
}

install_mock_bwrap

# Write a mock script into an arbitrary directory.
# Does not track calls because gitpkg unit tests don't need call tracking.
make_mock_in() {
    local dir="$1" name="$2"; shift 2
    local body="${*:-exit 0}"
    mkdir -p "$dir"
    cat > "${dir}/${name}" <<ENDSCRIPT
#!/bin/bash
${body}
ENDSCRIPT
    chmod +x "${dir}/${name}"
}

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

init_repo() {
    local dir="$1"
    init_git "$dir"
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

summary() {
    local name="${0##*/}"
    echo ""
    echo "════════════════════════════════════"
    echo " ${name}: ${PASS} passed, ${FAIL} failed, ${SKIP} skipped (total: ${TESTS})"
    echo "════════════════════════════════════"
    [[ $FAIL -ne 0 ]] && exit 1
    exit 0
}
