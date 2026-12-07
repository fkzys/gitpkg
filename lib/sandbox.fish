# Bubblewrap build isolation
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

function _build_bwrap_args
    set -g _BWRAP_ARGS \
        --die-with-parent \
        --new-session \
        --unshare-pid \
        --unshare-uts \
        --unshare-ipc \
        --clearenv \
        --setenv PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
        --setenv HOME "$HOME" \
        --setenv TERM "dumb"

    test -d /usr; and set -a _BWRAP_ARGS --ro-bind /usr /usr

    for d in /bin /lib /lib64 /lib32 /sbin
        if test -L "$d"
            set -a _BWRAP_ARGS --symlink (readlink -- "$d") "$d"
        else if test -d "$d"
            set -a _BWRAP_ARGS --ro-bind "$d" "$d"
        end
    end

    set -a _BWRAP_ARGS --proc /proc --dev /dev --tmpfs /tmp --tmpfs /run
    test -d /dev/shm; and set -a _BWRAP_ARGS --dev-bind /dev/shm /dev/shm
    test -d /sys; and set -a _BWRAP_ARGS --ro-bind /sys /sys
    test -d /etc; and set -a _BWRAP_ARGS --ro-bind /etc /etc

    if test -L /etc/resolv.conf
        set -l resolved (realpath /etc/resolv.conf 2>/dev/null)
        set -l resolv_dir (dirname -- "$resolved")
        if test -n "$resolv_dir"; and string match -q '/run/*' -- "$resolv_dir"; and test -d "$resolv_dir"
            set -a _BWRAP_ARGS --ro-bind "$resolv_dir" "$resolv_dir"
        end
    end
end

function _sandboxed_make
    set -l target $argv[1]
    set -l workdir $argv[2]
    set -l destdir ""
    if set -q argv[3]; and test -n "$argv[3]"
        set destdir $argv[3]
    end

    _build_bwrap_args
    set -l bwrap_args $_BWRAP_ARGS
    set -a bwrap_args --bind "$workdir" "$workdir"
    test -n "$destdir"; and set -a bwrap_args --bind "$destdir" "$destdir"

    if set -q MAKEFLAGS; and test -n "$MAKEFLAGS"
        set -a bwrap_args --setenv MAKEFLAGS "$MAKEFLAGS"
    end

    set -l cache_home "$HOME/.cache"
    if test -d "$cache_home"
        set -a bwrap_args --bind "$cache_home" "$cache_home"
        set -a bwrap_args --setenv XDG_CACHE_HOME "$cache_home"
    end

    for d in "$HOME/.dotnet" "$HOME/.nuget" "$HOME/.cargo"
        test -d "$d"; and set -a bwrap_args --bind "$d" "$d"
    end
    if test -d "$HOME/.dotnet"
        set -a bwrap_args --setenv DOTNET_CLI_HOME "$HOME"
        set -a bwrap_args --setenv DOTNET_NOLOGO "1"
        set -a bwrap_args --setenv DOTNET_CLI_TELEMETRY_OPTOUT "1"
    end

    set -l make_args -C "$workdir" "$target"
    test -n "$destdir"; and set -a make_args "DESTDIR=$destdir"

    bwrap $bwrap_args -- make $make_args
end

function _has_make_target
    set -l workdir $argv[1]
    set -l target $argv[2]
    set -l pattern (string join '' '^' "$target" '[[:space:]]*:')
    grep -q -- "$pattern" "$workdir/Makefile" 2>/dev/null
end
