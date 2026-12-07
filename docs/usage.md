# gitpkg

## Configuration

Timeout settings live in `/etc/gitpkg/gitpkg.conf`:

```ini
CLONE_TIMEOUT=120
FETCH_TIMEOUT=30
STATUS_TIMEOUT=15
```

| Key | Default | Description |
|---|---|---|
| `CLONE_TIMEOUT` | `120` | Timeout in seconds for `git clone` |
| `FETCH_TIMEOUT` | `30` | Timeout in seconds for `git fetch` |
| `STATUS_TIMEOUT` | `15` | Timeout in seconds for `git ls-remote` status checks |

Command-line flags override the file:

```bash
sudo gitpkg install --clone-timeout 60 <name>
gitpkg status --status-timeout 10
```

## Commands

| Command | Description |
|---|---|
| `install <name\|url>...` | Clone, build and install packages by name or git URL; root |
| `update [name...]` | Update specific packages, or all when no name is given; root |
| `remove <name>...` | Uninstall and delete package sources; root |
| `list` | List installed packages with commit hashes and collection markers |
| `status` | Check installed packages for upstream updates |
| `files <name>` | List files tracked by an installed package |
| `inspect <name> [url]` | Show the Makefile before installing |
| `verify [--fix] [name]` | Check system directory permissions, or a package's checksums and files; root |
| `repo-add <base_url>` | Add a package source; root |
| `repo-del <base_url>` | Remove a package source; root |
| `repo-list` | List configured sources |
| `collection-add <name>` | Register a collection repository; root |
| `collection-del <name>` | Unregister a collection repository; root |
| `collection-list` | List configured collections |
| `signer-add <principal> <ssh-pubkey>` | Add a trusted signing key; root |
| `signer-del <principal>` | Remove a trusted signing key; root |
| `signer-list` | List trusted signing keys |
| `search <query>` | Search known packages |

`install` accepts package names and direct git URLs (`https://`, `http://`, `ssh://`, `git://`, `git@`, `file://`).
`update` updates all installed packages when called without arguments.
`remove` asks for confirmation per package unless `-y` is given.

Common workflows:

```bash
sudo gitpkg install myapp
sudo gitpkg install myapp https://github.com/user/tool
sudo gitpkg update
sudo gitpkg update -n myapp
sudo gitpkg remove myapp
gitpkg list
gitpkg status
gitpkg files myapp
gitpkg inspect myapp
sudo gitpkg verify myapp
gitpkg search myapp
```

## Options

| Option | Commands | Effect |
|---|---|---|
| `-n`, `--dry-run` | install, update, remove | Show what would be done |
| `-y`, `--yes` | remove | Skip confirmation |
| `--skip-inspect` | install, update | Skip Makefile review and confirmation |
| `--fix` | verify | Auto-repair permission anomalies |
| `--needed` | install | Do not reinstall up-to-date packages |
| `--nodeps` | install, update, remove | Skip dependency check |
| `--nosig` | install, update | Skip commit signature verification |
| `--clone-timeout <s>` | install, update | Clone timeout in seconds; default: 120 |
| `--fetch-timeout <s>` | install, update | Fetch timeout in seconds; default: 30 |
| `--status-timeout <s>` | status | Status check timeout in seconds; default: 15 |
| `-h`, `--help` | all | Show usage summary |
| `-V`, `--version` | all | Show version |

## Sources

A source is a base URL at user or organization level.
The clone URL is constructed as `base_url/package_name`, so any git host works.

```bash
sudo gitpkg repo-add https://github.com/username
sudo gitpkg repo-add https://codeberg.org/username
gitpkg repo-list
```

Default sources ship in `/etc/gitpkg/mirrorlist`.
User-added sources are stored in `/etc/gitpkg/repos.conf`.

## Collections

A collection is a single git repository with multiple packages as subdirectories.
Each subdirectory has its own Makefile:

```
packages/
├── foo/
│   └── Makefile
├── bar/
│   └── Makefile
└── baz/
    └── Makefile
```

When installing a package, gitpkg tries standalone repositories first.
If no standalone repository matches, it searches the configured collections.

Default collections are listed in `/etc/gitpkg/collections`.
User collections are managed with:

```bash
sudo gitpkg collection-add <name>
sudo gitpkg collection-del <name>
gitpkg collection-list
```

## Signature verification

Trusted keys live in `/etc/gitpkg/allowed_signers` and `/etc/gitpkg/signers.conf`.
When either file contains SSH public keys, `install` and `update` require valid commit signatures.
Unsigned or untrusted commits are rejected.

Default keys ship in `allowed_signers`.
Add or remove your own with:

```bash
sudo gitpkg signer-add <principal> <ssh-pubkey>
sudo gitpkg signer-del <principal>
gitpkg signer-list
```

Use `--nosig` to bypass signature verification.

## Package requirements

Packages are plain git repositories with a Makefile.

### Makefile

The `install` target is required and must respect `DESTDIR`.
The `build` target is optional and runs sandboxed when present.

```makefile
PREFIX = /usr
DESTDIR =

build:
    # compile step

install:
    install -Dm755 myapp $(DESTDIR)$(PREFIX)/bin/myapp
```

### Dependency file

A package may include a `depends` file with one dependency per line:

```
# other gitpkg packages
gitpkg:some-lib

# system commands or packages
system:gcc
system:ffmpeg
```

`gitpkg:` entries are checked against installed gitpkg packages.
`system:` entries are checked as installed commands or system packages.

If dependencies are missing, gitpkg lists them and asks whether to continue.
Use `--nodeps` to skip the check.

### Backup file

A package may include a `backup` file listing configuration paths to preserve.
Paths are relative and have no leading `/`:

```
etc/myapp.conf
```

| Scenario | Result |
|---|---|
| Remove | File stays on disk |
| Update, config not edited | Overwritten with the new version |
| Update, config edited | New version saved as `<path>.gitpkg.new` |
| First install | Installed normally |

## Coexistence with system package managers

gitpkg checks whether a package is already managed by pacman, dpkg or rpm.
The check runs before install, update and remove.
If a conflict is detected, the operation is refused and points to the system package manager.

This prevents file conflicts when the same software is available both as a gitpkg package and as a system or AUR package.
