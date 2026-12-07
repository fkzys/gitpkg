# URL resolution, cloning, staging, deploy, verification
#
# Copyright (C) 2026 fkzys <fkzys@proton.me>
#                    https://github.com/fkzys/gitpkg
#
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

# Clone result globals
set -g CLONE_SUCCESS_URL ""

# Collection search result globals
set -g _FOUND_COLLECTION ""
set -g _FOUND_WORKDIR ""
set -g _FOUND_GITDIR ""

function _build_signers_file
    set -l combined (mktemp /tmp/gitpkg-signers.XXXXXX)
    begin
        if test -f "$SIGNERS_DEFAULT"; and test -r "$SIGNERS_DEFAULT"
            grep -v '^\s*#' "$SIGNERS_DEFAULT" | grep -v '^\s*$'
        end
        if test -f "$SIGNERS_CONF"; and test -r "$SIGNERS_CONF"
            grep -v '^\s*#' "$SIGNERS_CONF" | grep -v '^\s*$'
        end
    end >"$combined" 2>/dev/null
    printf '%s' "$combined"
end

function _verify_signature
    set -l gitdir $argv[1]
    set -l commit_ref HEAD
    if set -q argv[2]; and test -n "$argv[2]"
        set commit_ref $argv[2]
    end

    set -l combined (_build_signers_file)

    if not test -s "$combined"
        command rm -f -- "$combined"
        return 0
    end

    set -l output (git -C "$gitdir" \
        -c gpg.format=ssh \
        -c "gpg.ssh.allowedSignersFile=$combined" \
        verify-commit "$commit_ref" 2>&1)
    set -l rc $status

    command rm -f -- "$combined"

    if test $rc -eq 0
        set -l signer (printf '%s\n' $output \
            | sed -n 's/.*Good.*signature for \([^ ]*\).*/\1/p' | head -1)
        if test -n "$signer"
            printf '   Signature: verified (%s)\n' "$signer"
        else
            printf '   Signature: verified\n'
        end
        return 0
    end

    printf '   WARNING: commit is NOT signed by a trusted key\n' >&2
    return 1
end

function _resolve_urls
    set -l name $argv[1]
    for conf in "$REPOS_CONF" "$MIRRORLIST"
        test -f "$conf"; and test -r "$conf"; or continue
        while read -l base
            test -n "$base"; or continue
            string match -q '#*' -- "$base"; and continue
            printf '%s/%s\n' (string replace -r '/$' '' -- "$base") "$name"
        end <"$conf"
    end | _dedup_urls
end

function _load_collections
    set -l result
    for conf in "$COLLECTIONS_CONF" "$COLLECTIONS_LIST"
        test -f "$conf"; and test -r "$conf"; or continue
        while read -l line
            test -n "$line"; or continue
            string match -q '#*' -- "$line"; and continue
            contains -- "$line" $result; and continue
            set -a result $line
        end <"$conf"
    end
    if test (count $result) -gt 0
        printf '%s\n' $result
    end
end

function _clone_to
    set -l destdir $argv[1]
    set -l urls $argv[2..-1]

    for url in $urls
        _exit_if_signaled
        printf '   Cloning %s ... ' "$url"
        set -l parent (dirname -- "$destdir")
        test -d "$parent"; or command mkdir -p -- "$parent"
        if timeout "$CLONE_TIMEOUT" git clone --filter=blob:none "$url" "$destdir" >/dev/null 2>&1
            echo "ok"
            set -g CLONE_SUCCESS_URL "$url"
            return 0
        end
        echo "fail"
        command rm -rf -- "$destdir"
    end
    return 1
end

# Search for a package.
function _find_in_collections
    set -l name $argv[1]
    set -l do_fetch 1
    if set -q argv[2]
        set do_fetch $argv[2]
    end
    set -g _FOUND_COLLECTION ""
    set -g _FOUND_WORKDIR ""
    set -g _FOUND_GITDIR ""

    set -l collections (_load_collections)
    test (count $collections) -gt 0; or return 1

    for coll in $collections
        _exit_if_signaled
        set -l colldir "$COLLECTIONSDIR/$coll"

        if test -d "$colldir/.git"
            if test -f "$colldir/$name/Makefile"
                set -g _FOUND_COLLECTION "$coll"
                set -g _FOUND_WORKDIR "$colldir/$name"
                set -g _FOUND_GITDIR "$colldir"
                set -g CLONE_SUCCESS_URL (git -C "$colldir" remote get-url origin 2>/dev/null)
                return 0
            end
            test "$do_fetch" -eq 1; or continue
            set -l branch (git -C "$colldir" rev-parse --abbrev-ref HEAD 2>/dev/null)
            test -n "$branch"; or set branch main
            timeout "$FETCH_TIMEOUT" git -C "$colldir" fetch origin "$branch" >/dev/null 2>&1; or true
            if git -C "$colldir" cat-file -e "origin/$branch:$name/Makefile" 2>/dev/null
                git -C "$colldir" reset --hard "origin/$branch" >/dev/null 2>&1; or true
                set -g _FOUND_COLLECTION "$coll"
                set -g _FOUND_WORKDIR "$colldir/$name"
                set -g _FOUND_GITDIR "$colldir"
                set -g CLONE_SUCCESS_URL (git -C "$colldir" remote get-url origin 2>/dev/null)
                return 0
            end
            continue
        end

        test "$do_fetch" -eq 1; or continue

        set -l coll_urls (_resolve_urls "$coll")
        test (count $coll_urls) -gt 0; or continue

        set -g CLONE_SUCCESS_URL ""
        if _clone_to "$colldir" $coll_urls
            if test -f "$colldir/$name/Makefile"
                set -g _FOUND_COLLECTION "$coll"
                set -g _FOUND_WORKDIR "$colldir/$name"
                set -g _FOUND_GITDIR "$colldir"
                return 0
            end
        end
    end

    return 1
end

function _check_package_deps
    set -l workdir $argv[1]
    set -l depsfile "$workdir/depends"
    test -f "$depsfile"; or return 0

    set -l missing 0
    set -l header_shown 0

    while read -l line
        test -n "$line"; or continue
        string match -q '#*' -- "$line"; and continue

        set -l parts (string split -m 1 ':' -- "$line")
        set -l type $parts[1]
        set -l dep ""
        if set -q parts[2]
            set dep $parts[2]
        end
        test -n "$dep"; or continue

        switch "$type"
            case gitpkg
                if not test -d "$DBDIR/$dep"
                    if test $header_shown -eq 0
                        printf '   Missing dependencies:\n'
                        set header_shown 1
                    end
                    printf '     [gitpkg]  %-20s → gitpkg install %s\n' "$dep" "$dep"
                    set missing 1
                end
            case system
                if not command -sq "$dep"; and not pacman -Qq "$dep" >/dev/null 2>&1
                    if test $header_shown -eq 0
                        printf '   Missing dependencies:\n'
                        set header_shown 1
                    end
                    printf '     [system]  %-20s → pacman -S %s\n' "$dep" "$dep"
                    set missing 1
                end
        end
    end <"$depsfile"

    return $missing
end

# Returns 0 if no dependents, 1 if dependents exist
function _check_reverse_deps
    set -l name $argv[1]
    set -l dependents
    for d in "$DBDIR"/*/
        test -d "$d"; or continue
        set -l pkg (basename -- "$d")
        test "$pkg" = "$name"; and continue

        set -l depsfile "$d/depends"
        if not test -f "$depsfile"
            if test -f "$d/collection"
                set -l coll (command cat -- "$d/collection")
                set depsfile "$COLLECTIONSDIR/$coll/$pkg/depends"
            else
                set depsfile "$SRCDIR/$pkg/depends"
            end
        end

        test -f "$depsfile"; or continue
        if grep -qxF -- "gitpkg:$name" "$depsfile" 2>/dev/null
            set -a dependents $pkg
        end
    end

    if test (count $dependents) -gt 0
        printf '%s\n' $dependents
        return 1
    end
    return 0
end

function _clone
    set -l name $argv[1]
    set -l urls $argv[2..-1]
    set -l srcdir "$SRCDIR/$name"
    set -g CLONE_SUCCESS_URL ""

    if test -d "$srcdir"; and not test -d "$DBDIR/$name"
        echo ":: Cleaning stale source cache for $name..."
        command rm -rf -- "$srcdir"
    end

    test -d "$srcdir"; and die "$name: source already exists at $srcdir"

    if _clone_to "$srcdir" $urls
        return 0
    end

    return 1
end

# Returns:
#   0 — deployed successfully
#   1 — dry run completed, nothing deployed
# On fatal errors like validation, empty filelist it calls die() and does not return.
function _stage_and_deploy
    set -l name $argv[1]
    set -l dry_run 0
    if set -q argv[2]; set dry_run $argv[2]; end
    set -l workdir "$SRCDIR/$name"
    if set -q argv[3]; and test -n "$argv[3]"; set workdir $argv[3]; end
    set -l gitdir $workdir
    if set -q argv[4]; and test -n "$argv[4]"; set gitdir $argv[4]; end
    set -l dbdir "$DBDIR/$name"

    # The previous version (if any) is left untouched until the new one is
    # built and staged. Snapshot its filelist/backup so it can be removed later,
    # and keep the new filelist in a temp file so the package database is not
    # modified before the point of no return.
    set -g REMOVE_FILELIST ""
    set -g REMOVE_BACKUPFILE ""
    if test -f "$dbdir/files"
        set -g REMOVE_FILELIST (mktemp /tmp/$GITPKG_TMP_PREFIX-remove.XXXXXX)
        command cp -- "$dbdir/files" "$REMOVE_FILELIST"
        if test -f "$dbdir/backup"
            set -g REMOVE_BACKUPFILE (mktemp /tmp/$GITPKG_TMP_PREFIX-removebkp.XXXXXX)
            command cp -- "$dbdir/backup" "$REMOVE_BACKUPFILE"
        end
    end

    set -g STAGE_DIR (mktemp -d /tmp/$GITPKG_TMP_PREFIX-stage.XXXXXX)
    set -g BUILD_OVERLAY (mktemp -d /tmp/$GITPKG_TMP_PREFIX-build.XXXXXX)

    cp -a "$workdir/." "$BUILD_OVERLAY"
    command chmod -R a+rX "$BUILD_OVERLAY"
    command chmod 777 "$STAGE_DIR"

    _exit_if_signaled
    if _has_make_target "$BUILD_OVERLAY" build
        echo ":: Building $name..."
        _sandboxed_make build "$BUILD_OVERLAY"; or die "build failed for $name"
    end

    _exit_if_signaled
    echo ":: Staging $name..."
    _sandboxed_make install "$BUILD_OVERLAY" "$STAGE_DIR"; or die "install failed for $name"

    command rm -rf -- "$BUILD_OVERLAY"
    set -g BUILD_OVERLAY ""

    set -g STAGED_FILELIST (mktemp /tmp/$GITPKG_TMP_PREFIX-files.XXXXXX)
    find "$STAGE_DIR" -not -type d -printf '%P\n' | tr -d '\r' | sort >"$STAGED_FILELIST"

    if not _validate_filelist "$STAGED_FILELIST"
        command rm -rf -- "$STAGE_DIR"
        set -g STAGE_DIR ""
        _discard_tmp_files
        die "filelist contains dangerous paths — aborting"
    end

    if not _validate_symlinks "$STAGE_DIR" "$STAGED_FILELIST"
        command rm -rf -- "$STAGE_DIR"
        set -g STAGE_DIR ""
        _discard_tmp_files
        die "staged symlinks contain path traversal — aborting"
    end

    set -l file_count (command wc -l <"$STAGED_FILELIST" | string trim)
    if test "$file_count" -eq 0
        command rm -rf -- "$STAGE_DIR"
        set -g STAGE_DIR ""
        _discard_tmp_files
        die "make install produced no files"
    end

    set -l backup_files
    if test -f "$workdir/backup"
        while read -l bline
            test -n "$bline"; or continue
            string match -q '#*' -- "$bline"; and continue
            set -a backup_files (string replace -r '^/' '' -- "$bline")
        end <"$workdir/backup"
    end

    if test "$dry_run" -eq 1
        printf '   Would deploy %d files:\n' "$file_count"
        for f in (command cat -- "$STAGED_FILELIST")
            test -n "$f"; or continue
            if contains -- "$f" $backup_files; and test -e "/$f"
                printf '   /%s  (backup — existing preserved)\n' "$f"
            else if test -e "/$f"; or test -L "/$f"
                printf '   /%s  (overwrite)\n' "$f"
            else
                printf '   /%s\n' "$f"
            end
        end
        command rm -rf -- "$STAGE_DIR"
        set -g STAGE_DIR ""
        _discard_tmp_files
        return 1
    end

    # Point of no return: the installed version and its database are still
    # untouched, so this is the last safe abort point.
    _exit_if_signaled

    # Publish the new filelist in the package database before touching any
    # installed file, so a later `remove` accounts for it even if the deployment
    # fails part-way. The filelist goes through a temp file in $dbdir itself and
    # is renamed into place: the rename is atomic (same filesystem, unlike a
    # rename from /tmp) and the explicit 0644 mode keeps the list readable
    # without root, as before. commit is written only after the deployment
    # succeeds (below), so a deployment that dies part-way leaves the package
    # looking out of date for `status`/`install --needed`.
    command mkdir -p -- "$dbdir"

    command install -m 644 -- "$STAGED_FILELIST" "$dbdir/files.tmp"
    mv -- "$dbdir/files.tmp" "$dbdir/files"

    command rm -f -- "$STAGED_FILELIST"
    set -g STAGED_FILELIST ""

    command rm -f -- "$dbdir/backup" "$dbdir/depends"
    if test -f "$workdir/backup"
        cp -- "$workdir/backup" "$dbdir/backup"
    end
    if test -f "$workdir/depends"
        cp -- "$workdir/depends" "$dbdir/depends"
    end

    set -l bkp_chk_tmp "$dbdir/backup_checksums.tmp"
    printf '' >"$bkp_chk_tmp"

    if test -n "$REMOVE_FILELIST"
        _remove_tracked "$name" "$REMOVE_FILELIST" "$REMOVE_BACKUPFILE"
    end

    printf ':: Deploying %s (%d files)...\n' "$name" "$file_count"
    for f in (command cat -- "$dbdir/files")
        test -n "$f"; or continue
        set -l dest "/$f"
        set -l staged "$STAGE_DIR/$f"

        if contains -- "$f" $backup_files; and test -f "$staged"; and not test -L "$staged"
            set -l staged_hash (sha256sum "$staged" | awk '{print $1}')
            # Package-provided hash for future comparison
            printf '%s\t%s\n' "$staged_hash" "$f" >>"$bkp_chk_tmp"

            if test -f "$dest"
                set -l sys_hash (sha256sum "$dest" | awk '{print $1}')

                if test "$sys_hash" = "$staged_hash"
                    continue
                end

                set -l old_pkg_hash ""
                if test -f "$dbdir/backup_checksums"
                    set old_pkg_hash (awk -F'\t' -v p="$f" '$2 == p {print $1}' \
                        "$dbdir/backup_checksums" 2>/dev/null)
                end

                if test -n "$old_pkg_hash"; and test "$sys_hash" = "$old_pkg_hash"
                    # User didn't modify — safe to overwrite with new version
                    command install -d -m755 (dirname -- "$dest")
                    set -l mode (command stat -c '%a' -- "$staged")
                    command install -m "$mode" "$staged" "$dest"
                else
                    command install -d -m755 (dirname -- "$dest")
                    set -l mode (command stat -c '%a' -- "$staged")
                    command install -m "$mode" "$staged" "$dest.gitpkg.new"
                    printf '   warning: /%s was modified — new version at %s.gitpkg.new\n' \
                        "$f" "$dest"
                end
                continue
            end
            # File doesn't exist on system — fall through to normal install
        end

        command install -d -m755 (dirname -- "$dest")

        if test -L "$staged"
            set -l link_target (readlink -- "$staged")
            command ln -sf "$link_target" "$dest"
        else
            set -l mode (command stat -c '%a' -- "$staged")
            command install -m "$mode" "$staged" "$dest"
        end
    end <"$dbdir/files"

    if test -s "$bkp_chk_tmp"
        mv -- "$bkp_chk_tmp" "$dbdir/backup_checksums"
    else
        command rm -f -- "$bkp_chk_tmp" "$dbdir/backup_checksums"
    end

    _discard_tmp_files

    command rm -rf -- "$STAGE_DIR"
    set -g STAGE_DIR ""

    # Record the deployed version only now: if the deployment dies part-way,
    # commit stays at the previous version so `status`/`install --needed` treat
    # the package as out of date and reinstall it.
    git -C "$gitdir" rev-parse HEAD >"$dbdir/commit"

    _record_checksums "$dbdir"

    _verify_permissions 0; or true
end

function _remove_tracked
    set -l name $argv[1]
    set -l filelist "$DBDIR/$name/files"
    if set -q argv[2]; set filelist $argv[2]; end
    set -l backupfile "$DBDIR/$name/backup"
    if set -q argv[3]; set backupfile $argv[3]; end
    test -f "$filelist"; or return 0

    set -l preserve
    if test -f "$backupfile"
        while read -l line
            test -n "$line"; or continue
            string match -q '#*' -- "$line"; and continue
            set -a preserve (string replace -r '^/' '' -- "$line")
        end <"$backupfile"
    end

    set -l removed 0
    set -l preserved 0
    while read -l f
        test -n "$f"; or continue
        _validate_path "$f"; or continue

        if contains -- "$f" $preserve
            if test -L "/$f"; or test -f "/$f"
                printf '   Keeping /%s (backup)\n' "$f"
                set preserved (math $preserved + 1)
            end
            continue
        end

        if test -L "/$f"; or test -f "/$f"
            command rm -f -- "/$f"
            set removed (math $removed + 1)
        end
    end <"$filelist"

    awk -F/ '{
        for (i = NF; i > 1; i--) {
            s = ""
            for (j = 1; j < i; j++) s = s "/" $j
            if (s != "") print s
        }
    }' "$filelist" | sort -ru | while read -l d
        test -n "$d"; or continue
        is_protected_dir "$d"; and continue
        rmdir -- "$d" 2>/dev/null; or true
    end

    printf '   Removed %d file(s)\n' "$removed"
    if test $preserved -gt 0
        printf '   Preserved %d backup file(s) — remove manually if needed\n' "$preserved"
    end
end

function _record_checksums
    set -l dbdir $argv[1]
    set -l filelist "$dbdir/files"
    set -l checksumfile "$dbdir/checksums"

    printf '' >"$checksumfile"
    while read -l f
        test -n "$f"; or continue
        if test -L "/$f"
            set -l link_target (readlink -- "/$f")
            printf 'SYMLINK\t%s\t%s\n' "$f" "$link_target" >>"$checksumfile"
        else if test -f "/$f"
            set -l hash (sha256sum "/$f" | awk '{print $1}')
            printf '%s\t%s\n' "$hash" "$f" >>"$checksumfile"
        end
    end <"$filelist"
end

function _verify_package
    set -l name $argv[1]
    set -l dbdir "$DBDIR/$name"
    test -d "$dbdir"; or die "$name is not installed"

    if not test -f "$dbdir/checksums"; or not test -s "$dbdir/checksums"
        echo "$name: no checksums recorded (reinstall to generate)"
        return 1
    end

    set -l bad 0
    while read -l line
        test -n "$line"; or continue
        set -l parts (string split -m 2 \t -- "$line")
        set -l field1 $parts[1]
        set -l field2 ""
        set -l field3 ""
        if set -q parts[2]; set field2 $parts[2]; end
        if set -q parts[3]; set field3 $parts[3]; end

        if test "$field1" = "SYMLINK"
            set -l filepath $field2
            set -l expected_target $field3
            if not test -L "/$filepath"
                printf '  MISSING SYMLINK: /%s\n' "$filepath"
                set bad 1
            else
                set -l actual_target (readlink -- "/$filepath")
                if test "$actual_target" != "$expected_target"
                    printf '  SYMLINK CHANGED: /%s (%s -> %s)\n' "$filepath" "$expected_target" "$actual_target"
                    set bad 1
                end
            end
        else
            set -l expected_hash $field1
            set -l filepath $field2
            if not test -f "/$filepath"
                printf '  MISSING:  /%s\n' "$filepath"
                set bad 1
            else
                set -l actual (sha256sum "/$filepath" | awk '{print $1}')
                if test "$expected_hash" != "$actual"
                    printf '  MODIFIED: /%s\n' "$filepath"
                    set bad 1
                end
            end
        end
    end <"$dbdir/checksums"

    if test $bad -eq 0
        printf '%s: OK\n' "$name"
    end
    return $bad
end

function _verify_permissions
    set -l fix 0
    if set -q argv[1]; set fix $argv[1]; end
    set -l bad 0
    set -l fixed 0
    set -l failed 0

    echo ":: Verifying directory permissions..."
    for entry in $EXPECTED_PERMS
        set -l parts (string split -m 1 '=' -- "$entry")
        set -l d $parts[1]
        set -l expected $parts[2]
        test -d "$d"; or continue
        set -l mode (command stat -c '%a' -- "$d")
        if test "$mode" != "$expected"
            if test "$fix" -eq 1
                _exit_if_signaled
                printf '   WARN: %s has mode %s, expected %s — fixing!\n' "$d" "$mode" "$expected"
                if command chmod "$expected" "$d"
                    set fixed (math $fixed + 1)
                else
                    printf '   ERROR: failed to fix mode of %s\n' "$d" >&2
                    set failed (math $failed + 1)
                end
            else
                printf '   WARN: %s has mode %s, expected %s\n' "$d" "$mode" "$expected"
                set bad 1
            end
        else
            printf '   OK: %s %s\n' "$d" "$mode"
        end
    end

    if test "$bad" -eq 1; and test "$fix" -eq 0
        echo "Permission anomalies detected. Run 'gitpkg verify --fix' to repair."
    else if test "$failed" -gt 0
        printf 'Repaired %d, failed %d.\n' "$fixed" "$failed" >&2
    else if test "$fixed" -gt 0
        printf 'Repaired %d, failed 0.\n' "$fixed"
    end

    if test "$bad" -eq 1; or test "$failed" -gt 0
        return 1
    end
    return 0
end

function _show_makefile
    set -l makefile $argv[1]
    test -f "$makefile"; or die "no Makefile found"

    if test -t 1
        set -l pager less
        if set -q PAGER; and test -n "$PAGER"
            set pager $PAGER
        end
        _strip_escape_sequences <"$makefile" | $pager
    else
        echo "── Makefile ────────────────────────────────────────────────"
        _strip_escape_sequences <"$makefile"
        echo "────────────────────────────────────────────────────────────"
    end
end
