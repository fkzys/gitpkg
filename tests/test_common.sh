#!/usr/bin/env bash
# Common library tests: dependencies, locking, cleanup, config, traps.
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

source "$(dirname "${BASH_SOURCE[0]}")/harness.sh"

section "require_root"

if [[ $EUID -eq 0 ]]; then
    ( require_root )
    [[ $? -eq 0 ]] && ok "root passes require_root" || fail "root rejected"
else
    out=$( ( require_root ) 2>&1 )
    rc=$?
    [[ $rc -ne 0 ]] && ok "non-root rejected" || fail "non-root accepted"
    [[ "$out" == *"must run as root"* ]] && ok "root error message" || fail "wrong error: $out"
fi

section "readonly paths"

out=$(
    PROJECT_ROOT="$PROJECT_ROOT" bash -uc '
        unset _GITPKG_NO_INIT
        verify-lib() {
            case "$1" in
                /usr/lib/gitpkg/*) printf "%s/lib/%s\n" "$PROJECT_ROOT" "${1##*/}" ;;
                *) return 1 ;;
            esac
        }
        source "$PROJECT_ROOT/gitpkg"
        declare -p DBDIR SYSROOT
    ' 2>/dev/null
)
[[ "$out" == *"declare -r DBDIR="* ]] && ok "DBDIR is readonly" || fail "DBDIR mutable: $out"
[[ "$out" == *"declare -r SYSROOT="* ]] && ok "SYSROOT is readonly" || fail "SYSROOT mutable: $out"

section "_check_deps"

out=$( ( PATH="$MOCK_BIN/empty" _check_deps ) 2>&1 )
rc=$?
[[ $rc -ne 0 ]] && ok "missing dependencies fail" || fail "missing dependencies passed"
[[ "$out" == *"required dependency not found"* ]] && ok "missing dependency message" || fail "wrong message: $out"

( _check_deps )
[[ $? -eq 0 ]] && ok "all dependencies present" || fail "dependencies rejected"

section "acquire_lock"

setup_paths
( acquire_lock; printf '%s\n' "$LOCK_ACQUIRED"; cleanup ) > "${TMPDIR_TEST}/lock.out" 2>&1
[[ "$(cat "${TMPDIR_TEST}/lock.out")" == "1" ]] \
    && ok "lock acquired" || fail "acquire_lock: $(cat "${TMPDIR_TEST}/lock.out")"
[[ ! -e "$LOCK_FILE" ]] && ok "cleanup removes lock file" || fail "lock file left behind"

flock "$LOCK_FILE" sleep 3 &
holder=$!
tries=0
while flock -n "$LOCK_FILE" true && (( tries < 50 )); do
    sleep 0.05
    tries=$((tries + 1))
done
out=$( ( acquire_lock ) 2>&1 )
rc=$?
[[ $rc -ne 0 ]] && ok "busy lock rejected" || fail "busy lock accepted"
[[ "$out" == *"another gitpkg operation is running"* ]] \
    && ok "busy lock message" || fail "wrong busy message: $out"
kill "$holder" 2>/dev/null || true
wait "$holder" 2>/dev/null || true
rm -f "$LOCK_FILE"

section "cleanup"

setup_paths
BUILD_OVERLAY="${TMPDIR_TEST}/overlay"
STAGE_DIR="${TMPDIR_TEST}/stage"
STATUS_TMPDIR="${TMPDIR_TEST}/status"
mkdir -p "$BUILD_OVERLAY" "$STAGE_DIR" "$STATUS_TMPDIR"
STAGE_FILELIST="${TMPDIR_TEST}/stage.list"
OLD_FILES_SNAPSHOT="${TMPDIR_TEST}/old.files"
OLD_BACKUP_SNAPSHOT="${TMPDIR_TEST}/old.backup"
touch "$STAGE_FILELIST" "$OLD_FILES_SNAPSHOT" "$OLD_BACKUP_SNAPSHOT"
( cleanup )
[[ ! -d "$BUILD_OVERLAY" && ! -d "$STAGE_DIR" && ! -d "$STATUS_TMPDIR" ]] \
    && ok "temp directories removed" || fail "temp directories remain"
[[ ! -f "$STAGE_FILELIST" && ! -f "$OLD_FILES_SNAPSHOT" && ! -f "$OLD_BACKUP_SNAPSHOT" ]] \
    && ok "temp files removed" || fail "temp files remain"

section "_ensure_conf"

setup_paths
rm -rf "$CONFDIR" "$COLLECTIONSDIR"
_ensure_conf
[[ -d "$CONFDIR" && -d "$COLLECTIONSDIR" ]] && ok "config directories created" || fail "config directories missing"
[[ -f "$REPOS_CONF" && "$(stat -c %a "$REPOS_CONF")" == "644" ]] \
    && ok "repos.conf created 644" || fail "repos.conf missing or wrong mode"
[[ -f "$COLLECTIONS_CONF" && -f "$SIGNERS_CONF" ]] \
    && ok "collections.conf and signers.conf created" || fail "config files missing"
printf 'https://keep.example\n' > "$REPOS_CONF"
_ensure_conf
[[ "$(cat "$REPOS_CONF")" == "https://keep.example" ]] \
    && ok "existing config preserved" || fail "existing config overwritten"

section "_load_config"

setup_paths
rm -f "$GITPKG_CONF"
out=$( ( CLONE_TIMEOUT=99; _load_config; printf '%s' "$CLONE_TIMEOUT" ) 2>&1 )
[[ "$out" == "99" ]] && ok "missing config leaves defaults" || fail "missing config changed value: $out"

printf 'CLONE_TIMEOUT=11\n' > "$GITPKG_CONF"
mkdir -p "${MOCK_BIN}/userstat"
make_mock_in "${MOCK_BIN}/userstat" stat 'echo 1000'
out=$( (
    PATH="${MOCK_BIN}/userstat:${ORIG_PATH}"
    CLONE_TIMEOUT=99; _load_config; printf 'CT=%s\n' "$CLONE_TIMEOUT"
) 2>&1 )
[[ "$out" == *"not owned by root"* ]] && ok "non-root config ignored with warning" || fail "missing owner warning: $out"
[[ "$out" == *"CT=99"* ]] && ok "non-root config leaves value unchanged" || fail "non-root config applied: $out"

cat > "$GITPKG_CONF" <<'CONF'
# comment
CLONE_TIMEOUT = 42
FETCH_TIMEOUT='15'
STATUS_TIMEOUT="7" # inline
UNKNOWN_KEY=3
CLONE_TIMEOUT=notnumeric
CONF
mkdir -p "${MOCK_BIN}/rootstat"
make_mock_in "${MOCK_BIN}/rootstat" stat 'echo 0'
out=$( (
    PATH="${MOCK_BIN}/rootstat:${ORIG_PATH}"
    CLONE_TIMEOUT=99 FETCH_TIMEOUT=99 STATUS_TIMEOUT=99
    _load_config
    printf 'CT=%s FT=%s ST=%s\n' "$CLONE_TIMEOUT" "$FETCH_TIMEOUT" "$STATUS_TIMEOUT"
) 2>&1 )
rc=$?
[[ $rc -eq 0 ]] && ok "root config loads" || fail "root config failed: $out"
echo "$out" | grep -q 'CT=42 FT=15 ST=7' \
    && ok "valid config values parsed and quotes stripped" \
    || fail "wrong config values: $out"
echo "$out" | grep -q 'unknown config key ignored: UNKNOWN_KEY' \
    && ok "unknown key warned" || fail "unknown key warning missing: $out"
echo "$out" | grep -q 'CLONE_TIMEOUT must be numeric, ignored' \
    && ok "non-numeric value warned" || fail "numeric warning missing: $out"
echo "$out" | grep -q 'CT=42' \
    && ok "warning does not overwrite prior valid value" \
    || fail "invalid value overwrote: $out"

section "_install_traps"

out=$( ( _install_traps; trap -p EXIT INT TERM HUP ) 2>&1 )
echo "$out" | grep -q "exit 130" && ok "INT trap installed" || fail "INT trap missing: $out"
echo "$out" | grep -q "exit 143" && ok "TERM trap installed" || fail "TERM trap missing: $out"
echo "$out" | grep -q "exit 129" && ok "HUP trap installed" || fail "HUP trap missing: $out"
echo "$out" | grep -q "cleanup" && ok "EXIT cleanup trap installed" || fail "EXIT trap missing: $out"

section "_name_from_url error"

out=$( ( _name_from_url "https://" ) 2>&1 )
rc=$?
[[ $rc -ne 0 ]] && ok "empty name rejected" || fail "empty name accepted"
[[ "$out" == *"unable to extract package name"* ]] \
    && ok "empty name error message" || fail "wrong message: $out"

summary
