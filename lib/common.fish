# Constants, validation, locking, and helpers
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

set -g VERSION "0.9.1"
set -g DBDIR "/var/lib/gitpkg"
set -g SRCDIR "/var/cache/gitpkg"
set -g COLLECTIONSDIR "$SRCDIR/_collections"
set -g LOCK_DIR "/run/gitpkg"
set -g LOCK_FILE "$LOCK_DIR/gitpkg.lock"
set -g CONFDIR "/etc/gitpkg"
set -g REPOS_CONF "$CONFDIR/repos.conf"
set -g MIRRORLIST "$CONFDIR/mirrorlist"
set -g PKGLIST "$CONFDIR/pkglist"
set -g COLLECTIONS_CONF "$CONFDIR/collections.conf"
set -g COLLECTIONS_LIST "$CONFDIR/collections"
set -g SIGNERS_DEFAULT "$CONFDIR/allowed_signers"
set -g SIGNERS_CONF "$CONFDIR/signers.conf"
set -g GITPKG_CONF "$CONFDIR/gitpkg.conf"

# Temp-directory prefix. Shared with the tests so they can locate transient
# directories (such as the build marker) without hardcoding the path format.
set -g GITPKG_TMP_PREFIX "gitpkg"

# Overridden by config and flags
set -g CLONE_TIMEOUT 120
set -g FETCH_TIMEOUT 30
set -g STATUS_TIMEOUT 15

set -g MAX_STATUS_PARALLEL 8

set -g PROTECTED_DIRS \
    /usr /usr/bin /usr/lib /usr/share /usr/local /usr/local/bin \
    /usr/share/applications /usr/share/licenses \
    /usr/share/zsh /usr/share/zsh/site-functions \
    /usr/share/bash-completion /usr/share/bash-completion/completions \
    /etc

set -g EXPECTED_PERMS \
    /=555 /usr=755 /usr/bin=755 /usr/lib=755 /usr/share=755 \
    /etc=755 /var=755 /tmp=1777 /run=755

function die
    if test -n "$_GITPKG_SIGNAL"
        exit $_GITPKG_SIGNAL
    end
    printf 'ERROR: %s\n' (string join ' ' -- $argv) >&2
    exit 1
end

function _check_deps
    for dep in git bwrap make find awk sha256sum timeout
        command -sq "$dep"; or die "required dependency not found: $dep"
    end
end

# Atomic lock directory with a PID file; stale locks are reclaimed.
set -g LOCK_ACQUIRED 0

function acquire_lock
    command mkdir -p -- "$LOCK_DIR"; or die "cannot create $LOCK_DIR"

    set -l lockdir "$LOCK_FILE.d"
    if command mkdir -- "$lockdir" 2>/dev/null
        printf '%s\n' $fish_pid >"$lockdir/pid"
        set -g LOCK_ACQUIRED 1
        return 0
    end

    set -l holder ""
    if test -f "$lockdir/pid"
        set holder (command cat -- "$lockdir/pid" 2>/dev/null)
    end
    if test -n "$holder"; and not command kill -0 "$holder" 2>/dev/null
        set -l stale "$lockdir.stale.$fish_pid."(random)
        command mv -- "$lockdir" "$stale" 2>/dev/null
        if command mkdir -- "$lockdir" 2>/dev/null
            command rm -rf -- "$stale"
            printf '%s\n' $fish_pid >"$lockdir/pid"
            set -g LOCK_ACQUIRED 1
            return 0
        end
        command rm -rf -- "$stale"
    end

    die "another gitpkg operation is running"
end

set -g STAGE_DIR ""
set -g BUILD_OVERLAY ""
set -g STATUS_TMPDIR ""
set -g INSPECT_TMPDIR ""
set -g _GITPKG_SIGNAL ""
# Snapshot of a prior version's filelist/backup, taken before an update
# overwrites the package database, and removed on exit.
set -g REMOVE_FILELIST ""
set -g REMOVE_BACKUPFILE ""

function cleanup
    if test -n "$REMOVE_FILELIST"; and test -f "$REMOVE_FILELIST"
        command rm -f -- "$REMOVE_FILELIST"
        set -g REMOVE_FILELIST ""
    end
    if test -n "$REMOVE_BACKUPFILE"; and test -f "$REMOVE_BACKUPFILE"
        command rm -f -- "$REMOVE_BACKUPFILE"
        set -g REMOVE_BACKUPFILE ""
    end
    if test -n "$BUILD_OVERLAY"; and test -d "$BUILD_OVERLAY"
        command rm -rf -- "$BUILD_OVERLAY"
        set -g BUILD_OVERLAY ""
    end
    if test -n "$STAGE_DIR"; and test -d "$STAGE_DIR"
        command rm -rf -- "$STAGE_DIR"
        set -g STAGE_DIR ""
    end
    if test -n "$STATUS_TMPDIR"; and test -d "$STATUS_TMPDIR"
        command rm -rf -- "$STATUS_TMPDIR"
        set -g STATUS_TMPDIR ""
    end
    if test -n "$INSPECT_TMPDIR"; and test -d "$INSPECT_TMPDIR"
        command rm -rf -- "$INSPECT_TMPDIR"
        set -g INSPECT_TMPDIR ""
    end
    if test "$LOCK_ACQUIRED" -eq 1
        command rm -rf -- "$LOCK_FILE.d"
        set -g LOCK_ACQUIRED 0
    end
end

# A signal only records the intended status; calling exit from inside the
# handler loses the status. The normal flow applies it via _exit_if_signaled
# (and die), and cleanup runs once on the real exit through the EXIT trap.
function _handle_signal
    set -g _GITPKG_SIGNAL $argv[1]
end

function _exit_if_signaled
    if test -n "$_GITPKG_SIGNAL"
        exit $_GITPKG_SIGNAL
    end
end

# Drop the update snapshot temp files taken by _stage_and_deploy.
function _discard_snapshot
    if test -n "$REMOVE_FILELIST"
        command rm -f -- "$REMOVE_FILELIST"
    end
    if test -n "$REMOVE_BACKUPFILE"
        command rm -f -- "$REMOVE_BACKUPFILE"
    end
    set -g REMOVE_FILELIST ""
    set -g REMOVE_BACKUPFILE ""
end

function _validate_path
    set -l filepath $argv[1]
    test -n "$filepath"; or return 1
    string match -q '/*' -- "$filepath"; and return 1
    string match -qr '(^|/)\.\.(/|$)' -- "$filepath"; and return 1
    if test (count (string split \n -- "$filepath")) -gt 1
        return 1
    end
    return 0
end

function _validate_filelist
    set -l filelist $argv[1]
    set -l bad 0
    for f in (command cat -- "$filelist" 2>/dev/null)
        test -n "$f"; or continue
        if not _validate_path "$f"
            printf 'REJECTED: dangerous path in filelist: %s\n' "$f" >&2
            set bad 1
        end
    end
    return $bad
end

function _validate_symlinks
    set -l stagedir $argv[1]
    set -l filelist $argv[2]
    set -l bad 0
    for f in (command cat -- "$filelist" 2>/dev/null)
        test -n "$f"; or continue
        set -l staged "$stagedir/$f"
        test -L "$staged"; or continue
        set -l target (readlink -- "$staged")
        if string match -qr '(^|/)\.\.(/|$)' -- "$target"
            printf 'REJECTED: symlink with traversal: %s -> %s\n' "$f" "$target" >&2
            set bad 1
        end
    end
    return $bad
end

# Internal helpers
function is_protected_dir
    contains -- "$argv[1]" $PROTECTED_DIRS
end

function _dedup_urls
    set -l seen
    while read -l line
        test -n "$line"; or continue
        contains -- "$line" $seen; and continue
        set -a seen $line
        printf '%s\n' "$line"
    end
end

function _ensure_conf
    test -d "$CONFDIR"; or command mkdir -p -- "$CONFDIR"
    test -d "$COLLECTIONSDIR"; or command mkdir -p -- "$COLLECTIONSDIR"
    if not test -f "$REPOS_CONF"
        command touch -- "$REPOS_CONF"
        command chmod 644 -- "$REPOS_CONF"
    end
    if not test -f "$COLLECTIONS_CONF"
        command touch -- "$COLLECTIONS_CONF"
        command chmod 644 -- "$COLLECTIONS_CONF"
    end
    if not test -f "$SIGNERS_CONF"
        command touch -- "$SIGNERS_CONF"
        command chmod 644 -- "$SIGNERS_CONF"
    end
end

function _load_config
    test -f "$GITPKG_CONF"; or return 0

    set -l owner (command stat -c %u -- "$GITPKG_CONF" 2>/dev/null)
    if test "$owner" != 0
        printf 'WARN: %s not owned by root — ignoring\n' "$GITPKG_CONF" >&2
        return 0
    end

    set -l allowed CLONE_TIMEOUT FETCH_TIMEOUT STATUS_TIMEOUT

    while read -l line
        set -l keyvalue (string split -m 1 '=' -- "$line")
        set -l key $keyvalue[1]
        set -l value ""
        if set -q keyvalue[2]
            set value $keyvalue[2]
        end

        set key (string trim -- "$key")
        set value (string trim -- "$value")

        # Strip inline comments
        set value (string replace -r ' #.*$' '' -- "$value")
        set value (string trim -- "$value")

        string match -q '#*' -- "$key"; and continue
        test -n "$key"; or continue

        if contains -- "$key" $allowed
            set value (string replace -r '^"' '' -- "$value")
            set value (string replace -r '"$' '' -- "$value")
            set value (string replace -r "^'" '' -- "$value")
            set value (string replace -r "'\$" '' -- "$value")
            string match -qr '^[0-9]+$' -- "$value"; or begin
                printf 'WARN: %s must be numeric, ignored\n' "$key" >&2
                continue
            end
            set -g $key $value
        else
            printf 'WARN: unknown config key ignored: %s\n' "$key" >&2
        end
    end <"$GITPKG_CONF"
end

function _safe_read_commit
    set -l commitfile $argv[1]
    if test -f "$commitfile"; and test -s "$commitfile"
        command head -c 64 -- "$commitfile" | tr -cd 'a-f0-9'
    else
        printf 'unknown'
    end
end

function _strip_escape_sequences
    set -l input
    read -z input
    set input (string replace -ra '\x1b\[[0-9;]*[a-zA-Z]' '' -- "$input")
    set input (string replace -ra '\x1b\][^\x07]*\x07' '' -- "$input")
    set input (string replace -ra '\x1b[PX^_][^\x1b]*\x1b.' '' -- "$input")
    set input (string replace -ra '\x1b.' '' -- "$input")
    printf '%s' "$input"
end

# URL helpers
function _is_url
    string match -qr '^(https?://|file://|ssh://|git://|git@)' -- "$argv[1]"
end

function _name_from_url
    set -l url $argv[1]
    set -l name "$url"
    if string match -q 'git@*' -- "$name"
        set name (string replace -r '^[^:]*:' '' -- "$name")
    end
    set name (string replace -r '\.git$' '' -- "$name")
    set name (string replace -r '/+$' '' -- "$name")
    set name (string replace -r '^.*/' '' -- "$name")
    test -n "$name"; or die "unable to extract package name from URL: $url"
    printf '%s' "$name"
end

function _is_system_managed
    set -l name $argv[1]
    if command -sq pacman; and pacman -Qq "$name" >/dev/null 2>&1
        return 0
    end
    if command -sq dpkg; and dpkg -s "$name" >/dev/null 2>&1
        return 0
    end
    if command -sq rpm; and rpm -q "$name" >/dev/null 2>&1
        return 0
    end
    return 1
end
