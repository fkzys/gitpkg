function __gitpkg_installed
    for d in /var/lib/gitpkg/*/
        test -d "$d"; or continue
        basename -- "$d"
    end
end

function __gitpkg_cached
    for d in /var/cache/gitpkg/_collections/*/*/
        test -f "$d/Makefile"; or continue
        basename -- "$d"
    end
end

function __gitpkg_known
    if test -r /etc/gitpkg/pkglist
        while read -l line
            test -n "$line"; or continue
            string match -q '#*' -- "$line"; and continue
            string split -m 1 '|' -- "$line" | head -n 1
        end </etc/gitpkg/pkglist
    end
    __gitpkg_cached
end

function __gitpkg_repo_urls
    test -r /etc/gitpkg/repos.conf; or return
    while read -l line
        test -n "$line"; or continue
        string match -q '#*' -- "$line"; and continue
        echo "$line"
    end </etc/gitpkg/repos.conf
end

function __gitpkg_collections
    for f in /etc/gitpkg/collections.conf /etc/gitpkg/collections
        test -r "$f"; or continue
        while read -l line
            test -n "$line"; or continue
            string match -q '#*' -- "$line"; and continue
            echo "$line"
        end <"$f"
    end
end

function __gitpkg_signers
    for f in /etc/gitpkg/signers.conf /etc/gitpkg/allowed_signers
        test -r "$f"; or continue
        while read -l line
            test -n "$line"; or continue
            string match -q '#*' -- "$line"; and continue
            string split -m 1 ' ' -- "$line" | head -n 1
        end <"$f"
    end
end

complete -c gitpkg -f

complete -c gitpkg -s h -l help -d 'Show help'
complete -c gitpkg -s V -l version -d 'Show version'

set -l __gitpkg_commands install update remove list status files inspect verify repo-add repo-del repo-list collection-add collection-del collection-list signer-add signer-del signer-list search

complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a install -d 'Clone, build, and install a package'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a update -d 'Update one, many, or all packages'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a remove -d 'Uninstall and remove source'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a list -d 'List installed packages'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a status -d 'Check for upstream updates'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a files -d 'List tracked files'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a inspect -d 'Show Makefile before installing'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a verify -d 'Check system dirs or package integrity'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a repo-add -d 'Add a package source'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a repo-del -d 'Remove a package source'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a repo-list -d 'List configured sources'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a collection-add -d 'Register a collection repository'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a collection-del -d 'Unregister a collection repository'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a collection-list -d 'List configured collections'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a signer-add -d 'Add a trusted signing key'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a signer-del -d 'Remove a trusted signing key'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a signer-list -d 'List trusted signing keys'
complete -c gitpkg -f -n "not __fish_seen_subcommand_from $__gitpkg_commands" \
    -a search -d 'Search known packages'

complete -c gitpkg -n '__fish_seen_subcommand_from install' -s n -l dry-run -d 'Show what would be done'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l skip-inspect -d 'Skip Makefile review'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l needed -d 'Do not reinstall up to date packages'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l nodeps -d 'Skip dependency check'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l nosig -d 'Skip commit signature verification'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l clone-timeout -r -d 'Clone timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l fetch-timeout -r -d 'Fetch timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l status-timeout -r -d 'Status check timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -a '(__gitpkg_known) (__gitpkg_installed)'

complete -c gitpkg -n '__fish_seen_subcommand_from update' -s n -l dry-run -d 'Show what would be done'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l skip-inspect -d 'Skip Makefile review'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l nodeps -d 'Skip dependency check'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l nosig -d 'Skip commit signature verification'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l clone-timeout -r -d 'Clone timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l fetch-timeout -r -d 'Fetch timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l status-timeout -r -d 'Status check timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -a '(__gitpkg_installed)'

complete -c gitpkg -n '__fish_seen_subcommand_from remove' -s n -l dry-run -d 'Show what would be done'
complete -c gitpkg -n '__fish_seen_subcommand_from remove' -s y -l yes -d 'Skip confirmation'
complete -c gitpkg -n '__fish_seen_subcommand_from remove' -l nodeps -d 'Skip dependency check'
complete -c gitpkg -n '__fish_seen_subcommand_from remove' -a '(__gitpkg_installed)'

complete -c gitpkg -n '__fish_seen_subcommand_from status' -l status-timeout -r -d 'Status check timeout in seconds'

complete -c gitpkg -n '__fish_seen_subcommand_from files' -a '(__gitpkg_installed)'
complete -c gitpkg -n '__fish_seen_subcommand_from inspect' -a '(__gitpkg_known) (__gitpkg_installed)'
complete -c gitpkg -n '__fish_seen_subcommand_from verify' -l fix -d 'Auto-repair permission anomalies'
complete -c gitpkg -n '__fish_seen_subcommand_from verify' -a '(__gitpkg_installed)'

complete -c gitpkg -n '__fish_seen_subcommand_from repo-del' -a '(__gitpkg_repo_urls)'
complete -c gitpkg -n '__fish_seen_subcommand_from collection-del' -a '(__gitpkg_collections)'
complete -c gitpkg -n '__fish_seen_subcommand_from signer-del' -a '(__gitpkg_signers)'
