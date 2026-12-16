#!/usr/bin/env bash
# Library unit tests.
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

source "$(dirname "${BASH_SOURCE[0]}")/harness.sh"

section "_validate_path"

_validate_path "usr/bin/foo"         && ok "usr/bin/foo valid" || fail "usr/bin/foo rejected"
_validate_path "etc/gitpkg/conf"     && ok "etc/gitpkg/conf valid" || fail "etc/gitpkg/conf rejected"
_validate_path "usr/lib/x/y.so"      && ok "nested path valid" || fail "nested path rejected"
_validate_path "usr/share/licenses/gitpkg/LICENSE" && ok "deep path valid" || fail "deep path rejected"
_validate_path "usr/..hidden"        && ok "..hidden is valid filename" || fail "..hidden wrongly rejected"
_validate_path "usr/bin/foo..bar"    && ok "foo..bar is valid filename" || fail "foo..bar wrongly rejected"
_validate_path "usr/lib/lib..2.so"   && ok "lib..2.so is valid filename" || fail "lib..2.so wrongly rejected"

_validate_path "/usr/bin/foo"        && fail "absolute /usr/bin/foo accepted" || ok "absolute /usr/bin/foo rejected"
_validate_path "/etc/passwd"         && fail "absolute /etc/passwd accepted" || ok "absolute /etc/passwd rejected"

_validate_path "usr/../etc/passwd"   && fail "traversal accepted" || ok "traversal rejected"
_validate_path "../etc/passwd"       && fail "leading traversal accepted" || ok "leading traversal rejected"
_validate_path "usr/bin/../../x"     && fail "mid traversal accepted" || ok "mid traversal rejected"

_validate_path ""                    && fail "empty path accepted" || ok "empty path rejected"

_validate_path $'usr/bin/foo\nbar'   && fail "newline path accepted" || ok "newline path rejected"

section "_validate_filelist"

printf 'usr/bin/foo\nusr/lib/bar.so\n' > "${TMPDIR_TEST}/good.list"
_validate_filelist "${TMPDIR_TEST}/good.list" && ok "valid filelist accepted" || fail "valid filelist rejected"

printf 'usr/bin/foo\nusr/../etc/shadow\n' > "${TMPDIR_TEST}/bad.list"
_validate_filelist "${TMPDIR_TEST}/bad.list" 2>/dev/null \
    && fail "traversal filelist accepted" || ok "traversal filelist rejected"

printf '/etc/passwd\n' > "${TMPDIR_TEST}/abs.list"
_validate_filelist "${TMPDIR_TEST}/abs.list" 2>/dev/null \
    && fail "absolute filelist accepted" || ok "absolute filelist rejected"

printf '\nusr/bin/foo\n\n' > "${TMPDIR_TEST}/empty.list"
_validate_filelist "${TMPDIR_TEST}/empty.list" && ok "empty lines skipped" || fail "empty lines rejected"

printf 'usr/bin/single\n' > "${TMPDIR_TEST}/single.list"
_validate_filelist "${TMPDIR_TEST}/single.list" && ok "single entry valid" || fail "single entry rejected"

section "_validate_symlinks"

STAGEDIR="${TMPDIR_TEST}/stage"
mkdir -p "${STAGEDIR}/usr/bin"

ln -sf /usr/lib/libfoo.so "${STAGEDIR}/usr/bin/link1"
printf 'usr/bin/link1\n' > "${TMPDIR_TEST}/sym.list"
_validate_symlinks "$STAGEDIR" "${TMPDIR_TEST}/sym.list" && ok "safe symlink accepted" || fail "safe symlink rejected"

ln -sf ../../etc/shadow "${STAGEDIR}/usr/bin/link2"
printf 'usr/bin/link2\n' > "${TMPDIR_TEST}/badsym.list"
_validate_symlinks "$STAGEDIR" "${TMPDIR_TEST}/badsym.list" 2>/dev/null \
    && fail "traversal symlink accepted" || ok "traversal symlink rejected"

touch "${STAGEDIR}/usr/bin/regular"
printf 'usr/bin/regular\n' > "${TMPDIR_TEST}/reg.list"
_validate_symlinks "$STAGEDIR" "${TMPDIR_TEST}/reg.list" && ok "regular file passes" || fail "regular file rejected"

# Relative symlink with .. is rejected as intended
ln -sf ../lib/libbar.so "${STAGEDIR}/usr/bin/link3"
printf 'usr/bin/link3\n' > "${TMPDIR_TEST}/relsym.list"
_validate_symlinks "$STAGEDIR" "${TMPDIR_TEST}/relsym.list" 2>/dev/null \
    && fail "relative with dotdot accepted" || ok "relative with dotdot rejected"

# Relative symlink without .. is safe
ln -sf libfoo.so "${STAGEDIR}/usr/bin/link4"
printf 'usr/bin/link4\n' > "${TMPDIR_TEST}/relsafe.list"
_validate_symlinks "$STAGEDIR" "${TMPDIR_TEST}/relsafe.list" && ok "relative no dotdot passes" || fail "relative no dotdot rejected"

# Symlink to a file with double dots in its name, not traversal
ln -sf libfoo..2.so "${STAGEDIR}/usr/bin/link5"
printf 'usr/bin/link5\n' > "${TMPDIR_TEST}/dotdotsym.list"
_validate_symlinks "$STAGEDIR" "${TMPDIR_TEST}/dotdotsym.list" && ok "symlink to ..name is valid" || fail "symlink to ..name wrongly rejected"

section "is_protected_dir"

is_protected_dir /usr             && ok "/usr protected" || fail "/usr not protected"
is_protected_dir /usr/bin         && ok "/usr/bin protected" || fail "/usr/bin not protected"
is_protected_dir /usr/lib         && ok "/usr/lib protected" || fail "/usr/lib not protected"
is_protected_dir /usr/share       && ok "/usr/share protected" || fail "/usr/share not protected"
is_protected_dir /usr/local       && ok "/usr/local protected" || fail "/usr/local not protected"
is_protected_dir /usr/local/bin   && ok "/usr/local/bin protected" || fail "/usr/local/bin not protected"
is_protected_dir /etc             && ok "/etc protected" || fail "/etc not protected"

is_protected_dir /opt             && fail "/opt falsely protected" || ok "/opt not protected"
is_protected_dir /opt/custom      && fail "/opt/custom falsely protected" || ok "/opt/custom not protected"
is_protected_dir /var/lib         && fail "/var/lib falsely protected" || ok "/var/lib not protected"
is_protected_dir /home            && fail "/home falsely protected" || ok "/home not protected"
is_protected_dir /tmp             && fail "/tmp falsely protected" || ok "/tmp not protected"

section "_dedup_urls"

result=$(printf 'https://a.com\nhttps://b.com\nhttps://a.com\n' | _dedup_urls)
count=$(echo "$result" | wc -l)
[[ $count -eq 2 ]] && ok "dedup count=2" || fail "dedup count=$count expected 2"

first=$(echo "$result" | head -1)
[[ "$first" == "https://a.com" ]] && ok "order preserved" || fail "order not preserved"

result=$(printf '\nhttps://a.com\n\n' | _dedup_urls)
count=$(echo "$result" | wc -l)
[[ $count -eq 1 ]] && ok "empty lines filtered" || fail "empty lines not filtered"

result=$(printf 'https://a.com\nhttps://b.com\nhttps://c.com\n' | _dedup_urls)
count=$(echo "$result" | wc -l)
[[ $count -eq 3 ]] && ok "all unique preserved" || fail "unique URLs lost"

result=$(printf 'https://only.com\n' | _dedup_urls)
[[ "$result" == "https://only.com" ]] && ok "single URL" || fail "single URL failed"

section "_safe_read_commit"

echo "abc123def456" > "${TMPDIR_TEST}/commit"
result=$(_safe_read_commit "${TMPDIR_TEST}/commit")
[[ "$result" == "abc123def456" ]] && ok "normal hex commit" || fail "normal hex: $result"

echo "abc123XYZ!@#def" > "${TMPDIR_TEST}/commit_dirty"
result=$(_safe_read_commit "${TMPDIR_TEST}/commit_dirty")
[[ "$result" == "abc123def" ]] && ok "dirty commit stripped" || fail "dirty: $result"

result=$(_safe_read_commit "${TMPDIR_TEST}/nonexistent")
[[ "$result" == "unknown" ]] && ok "missing file returns unknown" || fail "missing: $result"

: > "${TMPDIR_TEST}/empty_commit"
result=$(_safe_read_commit "${TMPDIR_TEST}/empty_commit")
[[ "$result" == "unknown" ]] && ok "empty file returns unknown" || fail "empty: $result"

echo "a]a2b3c4d5e6f7890123456789abcdef01234567" > "${TMPDIR_TEST}/full_commit"
result=$(_safe_read_commit "${TMPDIR_TEST}/full_commit")
[[ ${#result} -le 64 ]] && ok "truncation ≤64 chars" || fail "truncation: ${#result}"

section "_strip_escape_sequences"

result=$(printf '\033[31mred\033[0m' | _strip_escape_sequences)
[[ "$result" == "red" ]] && ok "color stripped" || fail "color: $result"

result=$(printf 'plain text' | _strip_escape_sequences)
[[ "$result" == "plain text" ]] && ok "plain text unchanged" || fail "plain: $result"

result=$(printf '\033[1;32mbold green\033[0m' | _strip_escape_sequences)
[[ "$result" == "bold green" ]] && ok "bold stripped" || fail "bold: $result"

result=$(printf 'no escapes here' | _strip_escape_sequences)
[[ "$result" == "no escapes here" ]] && ok "no escapes unchanged" || fail "no escapes: $result"

section "_has_make_target"

MAKEDIR="${TMPDIR_TEST}/makedir"
mkdir -p "$MAKEDIR"
cat > "${MAKEDIR}/Makefile" << 'EOF'
build:
	@echo building

install:
	@echo installing

clean:
	@echo cleaning
EOF

_has_make_target "$MAKEDIR" build   && ok "build target found" || fail "build target missing"
_has_make_target "$MAKEDIR" install && ok "install target found" || fail "install target missing"
_has_make_target "$MAKEDIR" clean   && ok "clean target found" || fail "clean target missing"
_has_make_target "$MAKEDIR" test    && fail "test target found (absent)" || ok "test target absent"
_has_make_target "$MAKEDIR" deploy  && fail "deploy target found (absent)" || ok "deploy target absent"

# Target with spaces
cat > "${MAKEDIR}/Makefile" << 'EOF'
build :
	@echo building
EOF
_has_make_target "$MAKEDIR" build && ok "space before colon" || fail "space before colon rejected"

# Makefile with only an install target
cat > "${MAKEDIR}/Makefile" << 'EOF'
PREFIX = /usr
DESTDIR =

install:
	install -Dm755 foo $(DESTDIR)$(PREFIX)/bin/foo
EOF
_has_make_target "$MAKEDIR" install && ok "install-only Makefile" || fail "install-only Makefile rejected"
_has_make_target "$MAKEDIR" build   && fail "build found in install-only" || ok "build absent in install-only"

section "_build_bwrap_args"

_args_has_seq() {
    local file="$1"; shift
    local -a args=() expected=("$@")
    mapfile -d '' -t args < "$file"
    local i j
    for ((i = 0; i < ${#args[@]}; i++)); do
        for ((j = 0; j < ${#expected[@]}; j++)); do
            [[ "${args[$((i + j))]:-}" == "${expected[$j]}" ]] || continue 2
        done
        return 0
    done
    return 1
}

ARGS_FILE="${TMPDIR_TEST}/bwrap.args"
_build_bwrap_args > "$ARGS_FILE"

for flag in --die-with-parent --new-session --unshare-pid --unshare-uts --unshare-ipc --clearenv; do
    _args_has_seq "$ARGS_FILE" "$flag" && ok "includes ${flag}" || fail "missing ${flag}"
done
_args_has_seq "$ARGS_FILE" --setenv PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    && ok "sets clean PATH" || fail "clean PATH missing"
_args_has_seq "$ARGS_FILE" --setenv HOME "$HOME" \
    && ok "preserves HOME" || fail "HOME missing"
_args_has_seq "$ARGS_FILE" --setenv TERM dumb \
    && ok "sets TERM=dumb" || fail "TERM missing"
_args_has_seq "$ARGS_FILE" --proc /proc --dev /dev --tmpfs /tmp --tmpfs /run \
    && ok "mounts proc, dev, tmp and run" || fail "base mounts missing"

if [[ -d /usr ]]; then
    _args_has_seq "$ARGS_FILE" --ro-bind /usr /usr \
        && ok "ro-binds /usr" || fail "/usr not bound"
fi
if [[ -L /bin ]]; then
    _args_has_seq "$ARGS_FILE" --symlink "$(readlink /bin)" /bin \
        && ok "preserves symlinked /bin" || fail "/bin symlink missing"
elif [[ -d /bin ]]; then
    _args_has_seq "$ARGS_FILE" --ro-bind /bin /bin \
        && ok "ro-binds /bin" || fail "/bin not bound"
fi
if [[ -d /etc ]]; then
    _args_has_seq "$ARGS_FILE" --ro-bind /etc /etc \
        && ok "ro-binds /etc" || fail "/etc not bound"
fi

section "_sandboxed_make"

SANDBOX_WORK="${TMPDIR_TEST}/sandbox-work"
SANDBOX_DEST="${TMPDIR_TEST}/sandbox-dest"
SANDBOX_HOME="${TMPDIR_TEST}/sandbox-home"
mkdir -p "$SANDBOX_WORK" "$SANDBOX_DEST" "${SANDBOX_HOME}/.cache" "${SANDBOX_HOME}/.dotnet"
cat > "${SANDBOX_WORK}/Makefile" <<'MK'
build:
	@printf 'built\n' > built.marker
install:
	@printf 'installed\n' > "$(DESTDIR)/stamp"
MK

BWRAP_LOG="${TMPDIR_TEST}/bwrap.log"
export BWRAP_LOG
export MAKEFLAGS="--no-print-directory"
SAVED_HOME="$HOME"
HOME="$SANDBOX_HOME"
export HOME

_sandboxed_make install "$SANDBOX_WORK" "$SANDBOX_DEST"
rc=$?
[[ $rc -eq 0 && "$(cat "${SANDBOX_DEST}/stamp")" == "installed" ]] \
    && ok "sandboxed make install runs through bwrap" || fail "sandboxed install failed rc=$rc"

_args_has_seq "$BWRAP_LOG" --clearenv && ok "make inherits bwrap args" || fail "bwrap args not passed"
_args_has_seq "$BWRAP_LOG" --bind "$SANDBOX_WORK" "$SANDBOX_WORK" \
    && ok "binds work directory" || fail "work bind missing"
_args_has_seq "$BWRAP_LOG" --bind "$SANDBOX_DEST" "$SANDBOX_DEST" \
    && ok "binds destination directory" || fail "destination bind missing"
_args_has_seq "$BWRAP_LOG" --setenv MAKEFLAGS "--no-print-directory" \
    && ok "forwards MAKEFLAGS" || fail "MAKEFLAGS missing"
_args_has_seq "$BWRAP_LOG" --bind "${SANDBOX_HOME}/.cache" "${SANDBOX_HOME}/.cache" \
    && ok "binds cache directory" || fail "cache bind missing"
_args_has_seq "$BWRAP_LOG" --setenv XDG_CACHE_HOME "${SANDBOX_HOME}/.cache" \
    && ok "sets XDG_CACHE_HOME" || fail "XDG_CACHE_HOME missing"
_args_has_seq "$BWRAP_LOG" --bind "${SANDBOX_HOME}/.dotnet" "${SANDBOX_HOME}/.dotnet" \
    && ok "binds dotnet directory" || fail "dotnet bind missing"
_args_has_seq "$BWRAP_LOG" --setenv DOTNET_CLI_HOME "$SANDBOX_HOME" \
    && ok "sets DOTNET_CLI_HOME" || fail "DOTNET_CLI_HOME missing"
_args_has_seq "$BWRAP_LOG" --setenv DOTNET_NOLOGO 1 \
    && ok "sets DOTNET_NOLOGO" || fail "DOTNET_NOLOGO missing"
_args_has_seq "$BWRAP_LOG" --setenv DOTNET_CLI_TELEMETRY_OPTOUT 1 \
    && ok "sets DOTNET_CLI_TELEMETRY_OPTOUT" || fail "DOTNET_CLI_TELEMETRY_OPTOUT missing"
_args_has_seq "$BWRAP_LOG" -- make -C "$SANDBOX_WORK" install "DESTDIR=$SANDBOX_DEST" \
    && ok "passes make target and DESTDIR after --" || fail "make invocation wrong"

_sandboxed_make build "$SANDBOX_WORK"
rc=$?
[[ $rc -eq 0 && -f "${SANDBOX_WORK}/built.marker" ]] \
    && ok "sandboxed build without destdir succeeds" || fail "sandboxed build failed rc=$rc"
_args_has_seq "$BWRAP_LOG" -- make -C "$SANDBOX_WORK" build \
    && ok "passes build target without DESTDIR" || fail "build invocation wrong"
_args_has_seq "$BWRAP_LOG" --bind "$SANDBOX_DEST" "$SANDBOX_DEST" \
    && fail "destdir bound for build" || ok "no destination bind for build"

unset BWRAP_LOG MAKEFLAGS
HOME="$SAVED_HOME"
export HOME

section "real bwrap sandbox"

REAL_WORK="${TMPDIR_TEST}/real-work"
REAL_DEST="${TMPDIR_TEST}/real-dest"
REAL_HOME="${TMPDIR_TEST}/real-home"
OUTSIDE_FILE="${TMPDIR_TEST}/outside-secret"
mkdir -p "$REAL_WORK" "$REAL_DEST" "${REAL_HOME}/.cache"
printf 'secret\n' > "$OUTSIDE_FILE"
cat > "${REAL_WORK}/Makefile" <<MK
OUTSIDE_FILE := ${OUTSIDE_FILE}
real:
	@printf 'installed\n' > "\$(DESTDIR)/stamp"
	@if [ -e "\$(OUTSIDE_FILE)" ]; then echo visible; else echo hidden; fi > "\$(DESTDIR)/outside"
	@printf '%s\n' "\$\${REAL_SECRET_VAR:-unset}" > "\$(DESTDIR)/env"
	@if awk '\$\$2 == "/usr" && \$\$4 ~ /^ro/ { found=1 } END { exit !found }' /proc/mounts; then echo read-only; else echo writable; fi > "\$(DESTDIR)/usr-mount"
MK

_skip_or_fail() {
    if [[ -n "${GITPKG_REQUIRE_REAL_BWRAP:-}" ]]; then
        fail "$1"
    else
        skip "$1"
    fi
}

REAL_BWRAP=$(PATH="$ORIG_PATH" command -v bwrap || true)
if [[ -z "$REAL_BWRAP" ]]; then
    _skip_or_fail "real bwrap not installed"
elif ! "$REAL_BWRAP" --ro-bind / / --dev /dev --proc /proc -- true &>/dev/null; then
    _skip_or_fail "real bwrap cannot create namespaces"
else
    (
        PATH="$ORIG_PATH"
        HOME="$REAL_HOME"
        REAL_SECRET_VAR=leaked
        export PATH HOME REAL_SECRET_VAR
        _sandboxed_make real "$REAL_WORK" "$REAL_DEST"
    )
    rc=$?
    [[ $rc -eq 0 ]] && ok "real bwrap runs make target" || fail "real bwrap make failed rc=$rc"
    [[ "$(cat "${REAL_DEST}/stamp" 2>/dev/null)" == "installed" ]] \
        && ok "real bwrap writes DESTDIR" || fail "real bwrap DESTDIR output missing"
    [[ "$(cat "${REAL_DEST}/outside" 2>/dev/null)" == "hidden" ]] \
        && ok "real bwrap hides host /tmp paths" || fail "real bwrap exposed host /tmp path"
    [[ "$(cat "${REAL_DEST}/env" 2>/dev/null)" == "unset" ]] \
        && ok "real bwrap clears host environment" || fail "real bwrap leaked environment"
    [[ "$(cat "${REAL_DEST}/usr-mount" 2>/dev/null)" == "read-only" ]] \
        && ok "real bwrap mounts /usr read-only" || fail "real bwrap /usr not read-only"
fi

section "_is_url"

_is_url "https://github.com/user/repo"         && ok "https URL detected"    || fail "https URL not detected"
_is_url "http://example.com/repo"              && ok "http URL detected"     || fail "http URL not detected"
_is_url "git@github.com:user/repo.git"         && ok "git@ URL detected"     || fail "git@ URL not detected"
_is_url "git://example.com/repo"               && ok "git:// URL detected"   || fail "git:// URL not detected"
_is_url "ssh://git@github.com/user/repo"       && ok "ssh:// URL detected"   || fail "ssh:// URL not detected"
_is_url "file:///tmp/some/repo"                && ok "file:// URL detected"  || fail "file:// URL not detected"

_is_url "my-package"                           && fail "plain name detected" || ok "plain name rejected"
_is_url ""                                     && fail "empty string detected" || ok "empty string rejected"
_is_url "usr/bin/foo"                          && fail "path detected"       || ok "path rejected"

section "_name_from_url"

result=$(_name_from_url "https://github.com/user/repo")
[[ "$result" == "repo" ]] && ok "https URL: repo" || fail "https URL: got ${result}"

result=$(_name_from_url "https://github.com/user/repo.git")
[[ "$result" == "repo" ]] && ok "https URL with .git: repo" || fail "https URL with .git: got ${result}"

result=$(_name_from_url "http://example.com/my-pkg.git")
[[ "$result" == "my-pkg" ]] && ok "http URL: my-pkg" || fail "http URL: got ${result}"

result=$(_name_from_url "git@github.com:user/repo.git")
[[ "$result" == "repo" ]] && ok "git@ URL: repo" || fail "git@ URL: got ${result}"

result=$(_name_from_url "git://example.com/my-package")
[[ "$result" == "my-package" ]] && ok "git:// URL: my-package" || fail "git:// URL: got ${result}"

result=$(_name_from_url "https://github.com/user/deep/path/tool.git")
[[ "$result" == "tool" ]] && ok "deep path: tool" || fail "deep path: got ${result}"

result=$(_name_from_url "https://github.com/user/pkg/")
[[ "$result" == "pkg" ]] && ok "trailing slash: pkg" || fail "trailing slash: got ${result}"

result=$(_name_from_url "file:///tmp/remote/repo.git")
[[ "$result" == "repo" ]] && ok "file:// URL: repo" || fail "file:// URL: got ${result}"

result=$(_name_from_url "file:///tmp/remote/my-pkg")
[[ "$result" == "my-pkg" ]] && ok "file:// deep: my-pkg" || fail "file:// deep: got ${result}"

result=$(_name_from_url "ssh://git@github.com/user/tool.git")
[[ "$result" == "tool" ]] && ok "ssh:// URL: tool" || fail "ssh:// URL: got ${result}"

result=$(_name_from_url "ssh://git@github.com/user/org/sub/tool")
[[ "$result" == "tool" ]] && ok "ssh:// nested: tool" || fail "ssh:// nested: got ${result}"

section "_is_system_managed"

# Mock pacman to report "bash" as installede
make_mock_in "${MOCK_BIN:-${TMPDIR_TEST}/mock_bin}" pacman '
    case "$1" in
        -Qq) [[ "$2" == "bash" ]] && echo "bash" && exit 0 ;;
    esac
    exit 1'

_saved_path="$PATH"
PATH="${MOCK_BIN:-${TMPDIR_TEST}/mock_bin}:${PATH}"

_is_system_managed "bash" && ok "bash is system-managed" || fail "bash not system-managed"

_is_system_managed "definitely-not-a-real-package-xyz-12345" \
    && fail "fake package is system-managed" || ok "fake package not system-managed"

PATH="$_saved_path"

section "_verify_permissions"

PERMS_BIN="${TMPDIR_TEST}/perms_bin"
# Mode absent from EXPECTED_PERMS, so every existing dir is seen as anomalous.
sentinel=777
while [[ " ${EXPECTED_PERMS[*]} " == *" ${sentinel} "* ]]; do
    sentinel=$((sentinel - 1))
done
make_mock_in "$PERMS_BIN" stat "echo ${sentinel}"
make_mock_in "$PERMS_BIN" chmod "printf '%s\n' \"\$*\" >> '${TMPDIR_TEST}/chmod_calls'"

rc=$( ( PATH="${PERMS_BIN}:${PATH}"; _verify_permissions 0 >/dev/null; echo $? ) )
[[ "$rc" -eq 1 ]] && ok "anomalies without --fix exit 1" || fail "anomalies without --fix exit ${rc}"
[[ ! -e "${TMPDIR_TEST}/chmod_calls" ]] && ok "no chmod without --fix" || fail "chmod called without --fix"

out=$( ( PATH="${PERMS_BIN}:${PATH}"; _verify_permissions 1 ) )
rc=$?
[[ "$rc" -eq 0 ]] && ok "repairable anomalies with --fix exit 0" || fail "repairable anomalies with --fix exit ${rc}"
grep -qE 'Repaired [0-9]+, failed 0\.' <<< "$out" \
    && ok "success summary counts on stdout" || fail "success summary missing from stdout"
[[ -s "${TMPDIR_TEST}/chmod_calls" ]] && ok "chmod called with --fix" || fail "chmod not called with --fix"

make_mock_in "$PERMS_BIN" chmod 'exit 1'
rc=$( ( PATH="${PERMS_BIN}:${PATH}"; _verify_permissions 1 >/dev/null 2>&1; echo $? ) )
[[ "$rc" -eq 1 ]] && ok "failed repair with --fix exit 1" || fail "failed repair with --fix exit ${rc}"

mkdir -p "${TMPDIR_TEST}/okdir" "${TMPDIR_TEST}/faildir"
make_mock_in "$PERMS_BIN" chmod 'case "$2" in */faildir) exit 1 ;; *) exit 0 ;; esac'

_verify_partial_repair() {
    bash -c '
        set -uo pipefail
        SYSROOT=""
        source "$1/lib/package.sh"
        declare -A EXPECTED_PERMS=(["$2"]=700 ["$3"]=700)
        PATH="$4:$PATH"
        _verify_permissions 1
    ' _ "$PROJECT_ROOT" "${TMPDIR_TEST}/okdir" "${TMPDIR_TEST}/faildir" "$PERMS_BIN"
}

_verify_partial_repair > "${TMPDIR_TEST}/verify.out" 2> "${TMPDIR_TEST}/verify.err"
rc=$?
[[ "$rc" -eq 1 ]] && ok "partial repair exit 1" || fail "partial repair exit ${rc}"
grep -q 'Repaired 1, failed 1' "${TMPDIR_TEST}/verify.err" \
    && ok "partial summary counts on stderr" || fail "partial summary counts missing from stderr"
grep -q 'Repaired' "${TMPDIR_TEST}/verify.out" \
    && fail "partial summary leaked to stdout" || ok "partial summary absent from stdout"
grep -q 'ERROR: failed to fix mode of' "${TMPDIR_TEST}/verify.err" \
    && ok "per-dir ERROR on stderr" || fail "per-dir ERROR missing from stderr"

summary
