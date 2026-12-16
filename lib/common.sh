# Constants, validation, locking, and utility helpers.
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

readonly VERSION="0.9.1"
# Tests set _GITPKG_NO_INIT to override these paths and SYSROOT.
DBDIR="/var/lib/gitpkg"
SRCDIR="/var/cache/gitpkg"
COLLECTIONSDIR="${SRCDIR}/_collections"
LOCK_DIR="/run/gitpkg"
LOCK_FILE="${LOCK_DIR}/gitpkg.lock"
CONFDIR="/etc/gitpkg"
REPOS_CONF="${CONFDIR}/repos.conf"
MIRRORLIST="${CONFDIR}/mirrorlist"
PKGLIST="${CONFDIR}/pkglist"
COLLECTIONS_CONF="${CONFDIR}/collections.conf"
COLLECTIONS_LIST="${CONFDIR}/collections"
SIGNERS_DEFAULT="${CONFDIR}/allowed_signers"
SIGNERS_CONF="${CONFDIR}/signers.conf"
GITPKG_CONF="${CONFDIR}/gitpkg.conf"

# Test-only path prefix; symlinked parents under SYSROOT are not confined.
SYSROOT=""

if [[ -z "${_GITPKG_NO_INIT:-}" ]]; then
    readonly DBDIR SRCDIR COLLECTIONSDIR LOCK_DIR LOCK_FILE CONFDIR \
        REPOS_CONF MIRRORLIST PKGLIST COLLECTIONS_CONF COLLECTIONS_LIST \
        SIGNERS_DEFAULT SIGNERS_CONF GITPKG_CONF SYSROOT
fi

# Defaults, overridden by config, then by flags
CLONE_TIMEOUT=120
FETCH_TIMEOUT=30
STATUS_TIMEOUT=15

readonly MAX_STATUS_PARALLEL=8

readonly -a PROTECTED_DIRS=(
    /usr /usr/bin /usr/lib /usr/share /usr/local /usr/local/bin
    /usr/share/applications /usr/share/licenses
    /usr/share/zsh /usr/share/zsh/site-functions
    /usr/share/bash-completion /usr/share/bash-completion/completions
    /etc
)

readonly -A EXPECTED_PERMS=(
    [/]=555
    [/usr]=755
    [/usr/bin]=755
    [/usr/lib]=755
    [/usr/share]=755
    [/etc]=755
    [/var]=755
    [/tmp]=1777
    [/run]=755
)

# Output helpers
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_root() {
    # SYSROOT is test-only; redirecting writes into the test tree removes the need for root.
    [[ $EUID -eq 0 || -n "${SYSROOT:-}" ]] || die "must run as root"
}


_check_deps() {
    local dep
    for dep in git bwrap make find awk sha256sum timeout; do
        command -v "$dep" &>/dev/null || die "required dependency not found: ${dep}"
    done
}

LOCK_ACQUIRED=0

acquire_lock() {
    [[ -d "$LOCK_DIR" ]] || mkdir -p "$LOCK_DIR"

    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        die "another gitpkg operation is running"
    fi
    LOCK_ACQUIRED=1
}

STAGE_DIR=""
BUILD_OVERLAY=""
STATUS_TMPDIR=""
STAGE_FILELIST=""
OLD_FILES_SNAPSHOT=""
OLD_BACKUP_SNAPSHOT=""

cleanup() {
    set +e
    [[ -n "$BUILD_OVERLAY" && -d "$BUILD_OVERLAY" ]] && rm -rf "$BUILD_OVERLAY"
    [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]] && rm -rf "$STAGE_DIR"
    [[ -n "$STATUS_TMPDIR" && -d "$STATUS_TMPDIR" ]] && rm -rf "$STATUS_TMPDIR"
    [[ -n "$STAGE_FILELIST" && -f "$STAGE_FILELIST" ]] && rm -f "$STAGE_FILELIST"
    [[ -n "$OLD_FILES_SNAPSHOT" && -f "$OLD_FILES_SNAPSHOT" ]] && rm -f "$OLD_FILES_SNAPSHOT"
    [[ -n "$OLD_BACKUP_SNAPSHOT" && -f "$OLD_BACKUP_SNAPSHOT" ]] && rm -f "$OLD_BACKUP_SNAPSHOT"
    if [[ "$LOCK_ACQUIRED" -eq 1 ]]; then
        flock -u 9 2>/dev/null
        exec 9>&- 2>/dev/null
        rm -f "$LOCK_FILE"
        LOCK_ACQUIRED=0
    fi
}

_validate_path() {
    local filepath="$1"
    if [[ -z "$filepath" ]]; then
        return 1
    fi
    if [[ "$filepath" == /* ]]; then
        return 1
    fi
    if [[ "$filepath" =~ (^|/)\.\.(/|$) ]]; then
        return 1
    fi
    if [[ "$filepath" == *$'\n'* ]]; then
        return 1
    fi
    return 0
}

_validate_filelist() {
    local filelist="$1"
    local bad=0
    while IFS= read -r f; do
        if [[ -z "$f" ]]; then
            continue
        fi
        if ! _validate_path "$f"; then
            printf 'REJECTED: dangerous path in filelist: %s\n' "$f" >&2
            bad=1
        fi
    done < "$filelist"
    return "$bad"
}

_validate_symlinks() {
    local stagedir="$1" filelist="$2"
    local bad=0
    while IFS= read -r f; do
        if [[ -z "$f" ]]; then
            continue
        fi
        local staged="${stagedir}/${f}"
        if [[ ! -L "$staged" ]]; then
            continue
        fi
        local target
        target=$(readlink "$staged")
        if [[ "$target" =~ (^|/)\.\.(/|$) ]]; then
            printf 'REJECTED: symlink with traversal: %s -> %s\n' "$f" "$target" >&2
            bad=1
        fi
    done < "$filelist"
    return "$bad"
}

# Internal helpers
is_protected_dir() {
    local dir="$1" p
    for p in "${PROTECTED_DIRS[@]}"; do
        [[ "$dir" == "$p" ]] && return 0
    done
    return 1
}

_dedup_urls() {
    awk 'NF && !seen[$0]++'
}

_ensure_conf() {
    [[ -d "$CONFDIR" ]] || mkdir -p "$CONFDIR"
    [[ -d "$COLLECTIONSDIR" ]] || mkdir -p "$COLLECTIONSDIR"
    if [[ ! -f "$REPOS_CONF" ]]; then
        touch "$REPOS_CONF"
        chmod 644 "$REPOS_CONF"
    fi
    if [[ ! -f "$COLLECTIONS_CONF" ]]; then
        touch "$COLLECTIONS_CONF"
        chmod 644 "$COLLECTIONS_CONF"
    fi
    if [[ ! -f "$SIGNERS_CONF" ]]; then
        touch "$SIGNERS_CONF"
        chmod 644 "$SIGNERS_CONF"
    fi
}

_load_config() {
    [[ -f "$GITPKG_CONF" ]] || return 0

    local owner
    owner=$(stat -c %u "$GITPKG_CONF" 2>/dev/null)
    if [[ "$owner" != "0" ]]; then
        printf 'WARN: %s not owned by root — ignoring\n' "$GITPKG_CONF" >&2
        return 0
    fi

    local -a allowed=(CLONE_TIMEOUT FETCH_TIMEOUT STATUS_TIMEOUT)

    while IFS='=' read -r key value; do
        key="${key// /}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        value="${value%% #*}"
        value="${value%"${value##*[![:space:]]}"}"

        [[ "$key" =~ ^#.*$ || -z "$key" ]] && continue

        local valid=0 a
        for a in "${allowed[@]}"; do
            [[ "$key" == "$a" ]] && { valid=1; break; }
        done

        if [[ $valid -eq 1 ]]; then
            value="${value#\"}"
            value="${value%\"}"
            value="${value#\'}"
            value="${value%\'}"
            [[ "$value" =~ ^[0-9]+$ ]] || {
                printf 'WARN: %s must be numeric, ignored\n' "$key" >&2
                continue
            }
            printf -v "$key" '%s' "$value"
        else
            printf 'WARN: unknown config key ignored: %s\n' "$key" >&2
        fi
    done < "$GITPKG_CONF"
}

_install_traps() {
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
}

_init_runtime() {
    _install_traps
    _load_config
}

# Auto-initialization
# _GITPKG_NO_INIT skips traps and config loading when sourced by tests.

if [[ -z "${_GITPKG_NO_INIT:-}" ]]; then
    _init_runtime
fi

_safe_read_commit() {
    local commitfile="$1"
    if [[ -f "$commitfile" && -s "$commitfile" ]]; then
        head -c 64 "$commitfile" | tr -cd 'a-f0-9'
    else
        printf 'unknown'
    fi
}

_strip_escape_sequences() {
    sed 's/\x1b\[[0-9;]*[a-zA-Z]//g; s/\x1b\][^\x07]*\x07//g; s/\x1b[PX^_][^\x1b]*\x1b\\//g; s/\x1b.//g'
}

_is_url() {
    local str="$1"
    [[ "$str" =~ ^https?:// ]] || [[ "$str" =~ ^file:// ]] || [[ "$str" =~ ^ssh:// ]] || [[ "$str" =~ ^git@ ]] || [[ "$str" =~ ^git:// ]]
}

_name_from_url() {
    local url="$1" name
    if [[ "$url" =~ ^git@ ]]; then
        name="${url#*:}"
    else
        name="${url}"
    fi
    name="${name%.git}"
    name="${name%/}"
    name="${name##*/}"
    [[ -n "$name" ]] || die "unable to extract package name from URL: ${url}"
    printf '%s' "$name"
}

_is_system_managed() {
    local name="$1"
    if command -v pacman &>/dev/null; then
        pacman -Qq "$name" &>/dev/null 2>&1 && return 0
    fi
    if command -v dpkg &>/dev/null; then
        dpkg -s "$name" &>/dev/null 2>&1 && return 0
    fi
    if command -v rpm &>/dev/null; then
        rpm -q "$name" &>/dev/null 2>&1 && return 0
    fi
    return 1
}
