#!/usr/bin/env bash
# Shared test harness for gitpkg unit tests.
# Sourced by individual test files.
#
# Provides:
#   - Assertion functions (ok, fail)
#   - Section headers
#   - Temporary TMPDIR_TEST with EXIT cleanup
#   - PROJECT_ROOT and SCRIPT_DIR variables
#   - Sources lib/common.sh and lib/sandbox.sh with _GITPKG_NO_INIT=1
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
TESTS=0

ok()   { PASS=$((PASS + 1)); TESTS=$((TESTS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); TESTS=$((TESTS + 1)); echo "  ✗ $1"; }

section() { echo ""; echo "── $1 ──"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Source libraries for unit testing with auto-init skipped so there is no config, trap or lock
_GITPKG_NO_INIT=1
# shellcheck source=../lib/common.sh
source "${PROJECT_ROOT}/lib/common.sh"
# shellcheck source=../lib/sandbox.sh
source "${PROJECT_ROOT}/lib/sandbox.sh"

TMPDIR_TEST=$(mktemp -d)
trap 'rm -rf "$TMPDIR_TEST"' EXIT

MOCK_BIN="${TMPDIR_TEST}/mock_bin"
mkdir -p "$MOCK_BIN"

ORIG_PATH="$PATH"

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

summary() {
    local name="${0##*/}"
    echo ""
    echo "════════════════════════════════════"
    echo " ${name}: ${PASS} passed, ${FAIL} failed (total: ${TESTS})"
    echo "════════════════════════════════════"
    [[ $FAIL -ne 0 ]] && exit 1
    exit 0
}
