#!/usr/bin/env fish
# Unit tests for gitpkg library functions
# Run: fish tests/test.fish

source (dirname (realpath -- (status filename)))/test_harness.fish

section "_validate_path"

assert_ok "usr/bin/foo valid" _validate_path "usr/bin/foo"
assert_ok "etc/gitpkg/conf valid" _validate_path "etc/gitpkg/conf"
assert_ok "nested path valid" _validate_path "usr/lib/x/y.so"
assert_ok "deep path valid" _validate_path "usr/share/licenses/gitpkg/LICENSE"
assert_ok "..hidden is valid filename" _validate_path "usr/..hidden"
assert_ok "foo..bar is valid filename" _validate_path "usr/bin/foo..bar"
assert_ok "lib..2.so is valid filename" _validate_path "usr/lib/lib..2.so"

assert_fail "absolute /usr/bin/foo rejected" _validate_path "/usr/bin/foo"
assert_fail "absolute /etc/passwd rejected" _validate_path "/etc/passwd"

assert_fail "traversal rejected" _validate_path "usr/../etc/passwd"
assert_fail "leading traversal rejected" _validate_path "../etc/passwd"
assert_fail "mid traversal rejected" _validate_path "usr/bin/../../x"

assert_fail "empty path rejected" _validate_path ""

set -l newline_path (printf 'usr/bin/foo\nbar' | string collect -N)
assert_fail "newline path rejected" _validate_path "$newline_path"

section "_validate_filelist"

printf 'usr/bin/foo\nusr/lib/bar.so\n' >"$TMPDIR_TEST/good.list"
assert_ok "valid filelist accepted" _validate_filelist "$TMPDIR_TEST/good.list"

printf 'usr/bin/foo\nusr/../etc/shadow\n' >"$TMPDIR_TEST/bad.list"
assert_fail "traversal filelist rejected" _validate_filelist "$TMPDIR_TEST/bad.list"

printf '/etc/passwd\n' >"$TMPDIR_TEST/abs.list"
assert_fail "absolute filelist rejected" _validate_filelist "$TMPDIR_TEST/abs.list"

printf '\nusr/bin/foo\n\n' >"$TMPDIR_TEST/empty.list"
assert_ok "empty lines skipped" _validate_filelist "$TMPDIR_TEST/empty.list"

printf 'usr/bin/single\n' >"$TMPDIR_TEST/single.list"
assert_ok "single entry valid" _validate_filelist "$TMPDIR_TEST/single.list"

section "_validate_symlinks"

set -g STAGEDIR "$TMPDIR_TEST/stage"
command mkdir -p "$STAGEDIR/usr/bin"

ln -sf /usr/lib/libfoo.so "$STAGEDIR/usr/bin/link1"
printf 'usr/bin/link1\n' >"$TMPDIR_TEST/sym.list"
assert_ok "safe symlink accepted" _validate_symlinks "$STAGEDIR" "$TMPDIR_TEST/sym.list"

ln -sf ../../etc/shadow "$STAGEDIR/usr/bin/link2"
printf 'usr/bin/link2\n' >"$TMPDIR_TEST/badsym.list"
assert_fail "traversal symlink rejected" _validate_symlinks "$STAGEDIR" "$TMPDIR_TEST/badsym.list"

touch "$STAGEDIR/usr/bin/regular"
printf 'usr/bin/regular\n' >"$TMPDIR_TEST/reg.list"
assert_ok "regular file passes" _validate_symlinks "$STAGEDIR" "$TMPDIR_TEST/reg.list"

ln -sf ../lib/libbar.so "$STAGEDIR/usr/bin/link3"
printf 'usr/bin/link3\n' >"$TMPDIR_TEST/relsym.list"
assert_fail "relative with dotdot rejected" _validate_symlinks "$STAGEDIR" "$TMPDIR_TEST/relsym.list"

ln -sf libfoo.so "$STAGEDIR/usr/bin/link4"
printf 'usr/bin/link4\n' >"$TMPDIR_TEST/relsafe.list"
assert_ok "relative no dotdot passes" _validate_symlinks "$STAGEDIR" "$TMPDIR_TEST/relsafe.list"

ln -sf libfoo..2.so "$STAGEDIR/usr/bin/link5"
printf 'usr/bin/link5\n' >"$TMPDIR_TEST/dotdotsym.list"
assert_ok "symlink to ..name is valid" _validate_symlinks "$STAGEDIR" "$TMPDIR_TEST/dotdotsym.list"

section "is_protected_dir"

assert_ok "/usr protected" is_protected_dir /usr
assert_ok "/usr/bin protected" is_protected_dir /usr/bin
assert_ok "/usr/lib protected" is_protected_dir /usr/lib
assert_ok "/usr/share protected" is_protected_dir /usr/share
assert_ok "/usr/local protected" is_protected_dir /usr/local
assert_ok "/usr/local/bin protected" is_protected_dir /usr/local/bin
assert_ok "/etc protected" is_protected_dir /etc

assert_fail "/opt not protected" is_protected_dir /opt
assert_fail "/opt/custom not protected" is_protected_dir /opt/custom
assert_fail "/var/lib not protected" is_protected_dir /var/lib
assert_fail "/home not protected" is_protected_dir /home
assert_fail "/tmp not protected" is_protected_dir /tmp

section "_dedup_urls"

set -l result (printf 'https://a.com\nhttps://b.com\nhttps://a.com\n' | _dedup_urls)
assert_eq "dedup count=2" 2 (count $result)
assert_eq "order preserved" "https://a.com" "$result[1]"

set result (printf '\nhttps://a.com\n\n' | _dedup_urls)
assert_eq "empty lines filtered" 1 (count $result)

set result (printf 'https://a.com\nhttps://b.com\nhttps://c.com\n' | _dedup_urls)
assert_eq "all unique preserved" 3 (count $result)

set result (printf 'https://only.com\n' | _dedup_urls)
assert_eq "single URL" "https://only.com" "$result[1]"

section "_safe_read_commit"

echo "abc123def456" >"$TMPDIR_TEST/commit"
set -l result (_safe_read_commit "$TMPDIR_TEST/commit")
assert_eq "normal hex commit" "abc123def456" "$result"

echo "abc123XYZ!@#def" >"$TMPDIR_TEST/commit_dirty"
set result (_safe_read_commit "$TMPDIR_TEST/commit_dirty")
assert_eq "dirty commit stripped" "abc123def" "$result"

set result (_safe_read_commit "$TMPDIR_TEST/nonexistent")
assert_eq "missing file returns unknown" "unknown" "$result"

printf '' >"$TMPDIR_TEST/empty_commit"
set result (_safe_read_commit "$TMPDIR_TEST/empty_commit")
assert_eq "empty file returns unknown" "unknown" "$result"

echo "a]a2b3c4d5e6f7890123456789abcdef01234567" >"$TMPDIR_TEST/full_commit"
set result (_safe_read_commit "$TMPDIR_TEST/full_commit")
if test (string length -- "$result") -le 64
    ok "truncation ≤64 chars"
else
    fail "truncation: "(string length -- "$result")
end

section "_strip_escape_sequences"

set result (printf '\033[31mred\033[0m' | _strip_escape_sequences)
assert_eq "color stripped" "red" "$result"

set result (printf 'plain text' | _strip_escape_sequences)
assert_eq "plain text unchanged" "plain text" "$result"

set result (printf '\033[1;32mbold green\033[0m' | _strip_escape_sequences)
assert_eq "bold stripped" "bold green" "$result"

set result (printf 'no escapes here' | _strip_escape_sequences)
assert_eq "no escapes unchanged" "no escapes here" "$result"

section "_has_make_target"

set -l MAKEDIR "$TMPDIR_TEST/makedir"
command mkdir -p "$MAKEDIR"
printf 'build:\n\t@echo building\n\ninstall:\n\t@echo installing\n\nclean:\n\t@echo cleaning\n' >"$MAKEDIR/Makefile"

assert_ok "build target found" _has_make_target "$MAKEDIR" build
assert_ok "install target found" _has_make_target "$MAKEDIR" install
assert_ok "clean target found" _has_make_target "$MAKEDIR" clean
assert_fail "test target absent" _has_make_target "$MAKEDIR" test
assert_fail "deploy target absent" _has_make_target "$MAKEDIR" deploy

printf 'build :\n\t@echo building\n' >"$MAKEDIR/Makefile"
assert_ok "space before colon" _has_make_target "$MAKEDIR" build

printf 'PREFIX = /usr\nDESTDIR =\n\ninstall:\n\tinstall -Dm755 foo $(DESTDIR)$(PREFIX)/bin/foo\n' >"$MAKEDIR/Makefile"
assert_ok "install-only Makefile" _has_make_target "$MAKEDIR" install
assert_fail "build absent in install-only" _has_make_target "$MAKEDIR" build

section "_is_url"

assert_ok "https URL detected" _is_url "https://github.com/user/repo"
assert_ok "http URL detected" _is_url "http://example.com/repo"
assert_ok "git@ URL detected" _is_url "git@github.com:user/repo.git"
assert_ok "git:// URL detected" _is_url "git://example.com/repo"
assert_ok "ssh:// URL detected" _is_url "ssh://git@github.com/user/repo"
assert_ok "file:// URL detected" _is_url "file:///tmp/some/repo"

assert_fail "plain name rejected" _is_url "my-package"
assert_fail "empty string rejected" _is_url ""
assert_fail "path rejected" _is_url "usr/bin/foo"

section "_name_from_url"

set result (_name_from_url "https://github.com/user/repo")
assert_eq "https URL: repo" "repo" "$result"

set result (_name_from_url "https://github.com/user/repo.git")
assert_eq "https URL with .git: repo" "repo" "$result"

set result (_name_from_url "http://example.com/my-pkg.git")
assert_eq "http URL: my-pkg" "my-pkg" "$result"

set result (_name_from_url "git@github.com:user/repo.git")
assert_eq "git@ URL: repo" "repo" "$result"

set result (_name_from_url "git://example.com/my-package")
assert_eq "git:// URL: my-package" "my-package" "$result"

set result (_name_from_url "https://github.com/user/deep/path/tool.git")
assert_eq "deep path: tool" "tool" "$result"

set result (_name_from_url "https://github.com/user/pkg/")
assert_eq "trailing slash: pkg" "pkg" "$result"

set result (_name_from_url "file:///tmp/remote/repo.git")
assert_eq "file:// URL: repo" "repo" "$result"

set result (_name_from_url "file:///tmp/remote/my-pkg")
assert_eq "file:// deep: my-pkg" "my-pkg" "$result"

set result (_name_from_url "ssh://git@github.com/user/tool.git")
assert_eq "ssh:// URL: tool" "tool" "$result"

set result (_name_from_url "ssh://git@github.com/user/org/sub/tool")
assert_eq "ssh:// nested: tool" "tool" "$result"

section "_is_system_managed"

# Mock pacman to report "bash" as installed, nothing else
set -l mock_body 'case "$1" in
    -Qq) if [ "$2" = "bash" ]; then echo bash; exit 0; fi ;;
esac
exit 1'
make_mock_in "$MOCK_BIN" pacman "$mock_body"

set -l saved_path $PATH
set -gx PATH "$MOCK_BIN" $PATH

assert_ok "bash is system-managed" _is_system_managed "bash"
assert_fail "fake package not system-managed" _is_system_managed "definitely-not-a-real-package-xyz-12345"

set -gx PATH $saved_path

section "_verify_permissions"

source "$PROJECT_ROOT/lib/package.fish"

set -l PERMS_BIN "$TMPDIR_TEST/perms_bin"
make_mock_in "$PERMS_BIN" stat "echo 777"
set -l chmod_log "$TMPDIR_TEST/chmod_calls"
make_mock_in "$PERMS_BIN" chmod "echo \"\$*\" >> '$chmod_log'"

set -l saved_path $PATH
set -gx PATH "$PERMS_BIN" $PATH

set -l rc 0
_verify_permissions 0 >/dev/null
or set rc $status
assert_eq "anomalies without --fix exit 1" 1 $rc
if not test -e "$chmod_log"
    ok "no chmod without --fix"
else
    fail "chmod called without --fix"
end

set rc 0
_verify_permissions 1 >"$TMPDIR_TEST/verify.out" 2>/dev/null
or set rc $status
assert_eq "repairable anomalies with --fix exit 0" 0 $rc
if grep -qE 'Repaired [0-9]+, failed 0\.' "$TMPDIR_TEST/verify.out"
    ok "success summary counts on stdout"
else
    fail "success summary missing from stdout"
end
if test -s "$chmod_log"
    ok "chmod called with --fix"
else
    fail "chmod not called with --fix"
end

make_mock_in "$PERMS_BIN" chmod 'exit 1'
set rc 0
_verify_permissions 1 >/dev/null 2>&1
or set rc $status
assert_eq "failed repair with --fix exit 1" 1 $rc

command mkdir -p "$TMPDIR_TEST/okdir" "$TMPDIR_TEST/faildir"
make_mock_in "$PERMS_BIN" chmod 'case "$2" in */faildir) exit 1 ;; *) exit 0 ;; esac'

set -l saved_perms $EXPECTED_PERMS
set -g EXPECTED_PERMS "$TMPDIR_TEST/okdir=700" "$TMPDIR_TEST/faildir=700"
_verify_permissions 1 >"$TMPDIR_TEST/verify.out" 2>"$TMPDIR_TEST/verify.err"
set rc $status
set -g EXPECTED_PERMS $saved_perms

assert_eq "partial repair exit 1" 1 $rc
if grep -q 'Repaired 1, failed 1' "$TMPDIR_TEST/verify.err"
    ok "partial summary counts on stderr"
else
    fail "partial summary counts missing from stderr"
end
if grep -q 'Repaired' "$TMPDIR_TEST/verify.out"
    fail "partial summary leaked to stdout"
else
    ok "partial summary absent from stdout"
end
if grep -q 'ERROR: failed to fix mode of' "$TMPDIR_TEST/verify.err"
    ok "per-dir ERROR on stderr"
else
    fail "per-dir ERROR missing from stderr"
end

summary (status filename)
