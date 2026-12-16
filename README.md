# gitpkg

[![CI](https://github.com/fkzys/gitpkg/actions/workflows/ci.yml/badge.svg)](https://github.com/fkzys/gitpkg/actions/workflows/ci.yml)
![License](https://img.shields.io/github/license/fkzys/gitpkg)
[![Spec](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/fkzys/specs/refs/heads/main/version.json&maxAge=300)](https://github.com/fkzys/specs)
[![Coverage: bash](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/fkzys/gitpkg/badges/bash-coverage.json&label=Coverage%3A%20bash&maxAge=300)](https://github.com/fkzys/gitpkg/actions/workflows/ci.yml)

Minimal package manager for git + make projects. Repo-agnostic.

gitpkg clones a git repository, builds and installs it with make, and tracks installed files.
Packages can be installed by name from configured sources or directly from a git URL.

Nobody uses my software anyway, and maintaining AUR packages is tedious — so this happened.
Each project is just a repo with a Makefile: `gitpkg install` and done.

## Docs

- **[usage](docs/usage.md)**
    - [Configuration](docs/usage.md#configuration)
    - [Commands](docs/usage.md#commands)
    - [Options](docs/usage.md#options)
    - [Sources](docs/usage.md#sources)
    - [Collections](docs/usage.md#collections)
    - [Signature verification](docs/usage.md#signature-verification)
    - [Package requirements](docs/usage.md#package-requirements)
        - [Makefile](docs/usage.md#makefile)
        - [Dependency file](docs/usage.md#dependency-file)
        - [Backup file](docs/usage.md#backup-file)
    - [Coexistence with system package managers](docs/usage.md#coexistence-with-system-package-managers)
- **[notes](docs/notes.md)**
    - [How it works](docs/notes.md#how-it-works)
    - [Security](docs/notes.md#security)
    - [Updates](docs/notes.md#updates)
    - [Files](docs/notes.md#files)

## Install

### Arch Linux (AUR)

```
yay -S gitpkg
```

### Manual

```
sudo make install
```

### Uninstall

```
sudo make uninstall
```

## Usage

```bash
sudo gitpkg install myapp
sudo gitpkg install https://github.com/user/repo
sudo gitpkg update
gitpkg status
sudo gitpkg remove myapp
```

See [commands](docs/usage.md#commands) for the full CLI.

**gitpkg runs `make` from the cloned repository.**
Review the Makefile before installing.
Build and install run inside a bubblewrap sandbox; see [security](docs/notes.md#security).

## Dependencies

- `bash`, `git`, `make`, `find`, `awk`, `sha256sum`, `timeout`
- `bubblewrap` (`bwrap`)
- [`verify-lib`](https://github.com/fkzys/verify-lib)

## License

AGPL-3.0-or-later
