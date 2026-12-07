# gitpkg

## How it works

```
sudo gitpkg install <name|url>...

1. Resolves the clone URL from configured sources, or uses the URL directly
2. Tries standalone repositories first, then configured collections
3. Clones the first source that succeeds
4. Verifies the commit signature against trusted keys
5. Shows the Makefile for review
6. Runs make build in a bubblewrap sandbox
7. Runs make install with DESTDIR set to a staging directory
8. Validates staged files for path traversal and symlink attacks
9. Deploys the files to /
10. Records checksums for integrity verification
11. Tracks installed files in /var/lib/gitpkg/<name>/
```

## Security

**gitpkg runs `make` from the cloned repository.**

Build and install steps run inside a bubblewrap sandbox.
PID, UTS and IPC namespaces are isolated, and system directories are read-only.

Installed files are staged under `DESTDIR`, validated, and only then deployed to `/`.
The validation rejects path traversal and unsafe symlinks.

Before installation, the Makefile is displayed for review.
You can inspect it without installing:

```bash
gitpkg inspect <name>
gitpkg inspect <name> <url>
```

Use `--skip-inspect` to skip review during install and update.

**Always review the Makefile before confirming installation.**

When trusted keys are configured, install and update also require a signed commit.
See [signature verification](usage.md#signature-verification).

## Updates

Packages installed by name are re-resolved on update, so gitpkg can fall back to another source.
Packages installed from a direct URL remember that URL and update from it.

If the Makefile changed between commits, gitpkg shows the diff and asks before proceeding.
Use `--skip-inspect` to skip that review.

For collection packages, gitpkg detects whether only the package's subdirectory changed.
It skips rebuilds when nothing relevant changed.

## Files

Runtime state and configuration that is not part of the repository:

| Path | Purpose |
|---|---|
| `/etc/gitpkg/repos.conf` | User-added sources |
| `/etc/gitpkg/collections.conf` | User-added collections |
| `/etc/gitpkg/signers.conf` | User-added trusted SSH signing keys |
| `/var/lib/gitpkg/<name>/` | Package metadata: files, commit, urls, checksums, collection, backup, depends |
| `/var/cache/gitpkg/<name>/` | Cloned source trees for standalone packages |
| `/var/cache/gitpkg/_collections/<name>/` | Cloned collection repositories |
| `/run/gitpkg/gitpkg.lock` | Lock file preventing concurrent operations |
