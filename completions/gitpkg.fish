# Fish completion for gitpkg.

function __gitpkg_basename
    string replace -r '.*/' '' -- (string trim -r -c / -- $argv[1])
end

function __gitpkg_read_list
    test -r $argv[1]; or return
    while read -l line
        string match -qr '^[[:space:]]*(#|$)' -- $line; and continue
        printf '%s\n' $line
    end < $argv[1]
end

function __gitpkg_installed_packages
    for dir in /var/lib/gitpkg/*/
        test -d $dir; or continue
        __gitpkg_basename $dir
    end
end

function __gitpkg_known_packages
    test -r /etc/gitpkg/pkglist; or return
    while read -l line
        string match -qr '^[[:space:]]*(#|$)' -- $line; and continue
        set -l parts (string split -m 1 '|' -- $line)
        if test (count $parts) -ge 2
            printf '%s\t%s\n' $parts[1] $parts[2]
        else
            printf '%s\n' $parts[1]
        end
    end < /etc/gitpkg/pkglist
end

function __gitpkg_collection_packages
    for collection in /var/cache/gitpkg/_collections/*/
        test -d $collection; or continue
        set -l cname (__gitpkg_basename $collection)
        for dir in $collection/*/
            test -f $dir/Makefile; or continue
            printf '%s\tcollection %s\n' (__gitpkg_basename $dir) $cname
        end
    end
end

function __gitpkg_all_packages
    set -l seen
    for item in (__gitpkg_known_packages) (__gitpkg_installed_packages) (__gitpkg_collection_packages)
        set -l name (string split -m 1 \t -- $item)[1]
        contains -- $name $seen; and continue
        set -a seen $name
        printf '%s\n' $item
    end
end

function __gitpkg_repo_urls
    __gitpkg_read_list /etc/gitpkg/repos.conf
end

function __gitpkg_collection_names
    set -l seen
    for file in /etc/gitpkg/collections.conf /etc/gitpkg/collections
        for name in (__gitpkg_read_list $file)
            contains -- $name $seen; and continue
            set -a seen $name
            printf '%s\n' $name
        end
    end
end

function __gitpkg_signer_principals
    set -l seen
    for file in /etc/gitpkg/signers.conf /etc/gitpkg/allowed_signers
        test -r $file; or continue
        while read -l line
            string match -qr '^[[:space:]]*(#|$)' -- $line; and continue
            set -l principal (string split -m 1 ' ' -- $line)[1]
            contains -- $principal $seen; and continue
            set -a seen $principal
            printf '%s\n' $principal
        end < $file
    end
end

complete -c gitpkg -f

complete -c gitpkg -s h -l help -d 'Show help'
complete -c gitpkg -s V -l version -d 'Show version'

complete -c gitpkg -f -n '__fish_use_subcommand' -a install -d 'Clone, build and install packages'
complete -c gitpkg -f -n '__fish_use_subcommand' -a update -d 'Update one or all packages'
complete -c gitpkg -f -n '__fish_use_subcommand' -a remove -d 'Uninstall and remove source'
complete -c gitpkg -f -n '__fish_use_subcommand' -a list -d 'List installed packages'
complete -c gitpkg -f -n '__fish_use_subcommand' -a status -d 'Check for upstream updates'
complete -c gitpkg -f -n '__fish_use_subcommand' -a files -d 'List tracked files'
complete -c gitpkg -f -n '__fish_use_subcommand' -a inspect -d 'Show the Makefile of a package'
complete -c gitpkg -f -n '__fish_use_subcommand' -a verify -d 'Check permissions, checksums and files'
complete -c gitpkg -f -n '__fish_use_subcommand' -a repo-add -d 'Add a package source'
complete -c gitpkg -f -n '__fish_use_subcommand' -a repo-del -d 'Remove a package source'
complete -c gitpkg -f -n '__fish_use_subcommand' -a repo-list -d 'List configured sources'
complete -c gitpkg -f -n '__fish_use_subcommand' -a collection-add -d 'Register a collection repository'
complete -c gitpkg -f -n '__fish_use_subcommand' -a collection-del -d 'Unregister a collection repository'
complete -c gitpkg -f -n '__fish_use_subcommand' -a collection-list -d 'List configured collections'
complete -c gitpkg -f -n '__fish_use_subcommand' -a signer-add -d 'Add a trusted signing key'
complete -c gitpkg -f -n '__fish_use_subcommand' -a signer-del -d 'Remove a trusted signing key'
complete -c gitpkg -f -n '__fish_use_subcommand' -a signer-list -d 'List trusted signing keys'
complete -c gitpkg -f -n '__fish_use_subcommand' -a search -d 'Search known packages'

complete -c gitpkg -n '__fish_seen_subcommand_from install' -s n -l dry-run -d 'Show what would be done'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l skip-inspect -d 'Skip Makefile review'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l needed -d 'Do not reinstall up to date packages'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l nodeps -d 'Skip dependency check'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l nosig -d 'Skip commit signature verification'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l clone-timeout -r -d 'Clone timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l fetch-timeout -r -d 'Fetch timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -l status-timeout -r -d 'Status check timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from install' -a '(__gitpkg_all_packages)'

complete -c gitpkg -n '__fish_seen_subcommand_from update' -s n -l dry-run -d 'Show what would be done'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l skip-inspect -d 'Skip Makefile review'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l nodeps -d 'Skip dependency check'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l nosig -d 'Skip commit signature verification'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l clone-timeout -r -d 'Clone timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l fetch-timeout -r -d 'Fetch timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -l status-timeout -r -d 'Status check timeout in seconds'
complete -c gitpkg -n '__fish_seen_subcommand_from update' -a '(__gitpkg_installed_packages)'

complete -c gitpkg -n '__fish_seen_subcommand_from remove' -s n -l dry-run -d 'Show what would be done'
complete -c gitpkg -n '__fish_seen_subcommand_from remove' -s y -l yes -d 'Skip confirmation'
complete -c gitpkg -n '__fish_seen_subcommand_from remove' -l nodeps -d 'Skip dependency check'
complete -c gitpkg -n '__fish_seen_subcommand_from remove' -a '(__gitpkg_installed_packages)'

complete -c gitpkg -n '__fish_seen_subcommand_from status' -l status-timeout -r -d 'Status check timeout in seconds'

complete -c gitpkg -n '__fish_seen_subcommand_from files' -a '(__gitpkg_installed_packages)'

complete -c gitpkg -n '__fish_seen_subcommand_from inspect' -a '(__gitpkg_all_packages)'

complete -c gitpkg -n '__fish_seen_subcommand_from verify' -l fix -d 'Auto-repair permission anomalies'
complete -c gitpkg -n '__fish_seen_subcommand_from verify' -a '(__gitpkg_installed_packages)'

complete -c gitpkg -n '__fish_seen_subcommand_from repo-del' -a '(__gitpkg_repo_urls)'

complete -c gitpkg -n '__fish_seen_subcommand_from collection-del' -a '(__gitpkg_collection_names)'

complete -c gitpkg -n '__fish_seen_subcommand_from signer-del' -a '(__gitpkg_signer_principals)'
