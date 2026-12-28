# apt/

apt sources (`sources.list.jammy*`, applied by `shell-common/setup.d`) and the
apt package-list sync across the 5 WSL PCs (#2558).

## Files

| File | Role |
| --- | --- |
| `packages.txt` | SSOT: packages every PC should have. One per line, `#` comments ok |
| `packages.d/<hostname>.txt` | Per-PC snapshot written by `packages.sh export`; commit it |
| `base-<suite>.txt` | `apt-mark showmanual` of docker `ubuntu:<suite>`; subtracted on export |
| `packages.sh` | CLI: `export` / `diff` / `install` / `promote` / `create-pr` |
| `setup.sh` | Root `./setup-extras.sh` step `apt-packages` (optional): `packages.sh install` |

Tests: `tests/bats/setup/apt_packages.bats` (stubbed apt-mark/dpkg-query/apt-cache/apt-get/sudo).

## Commands

```
packages.sh export                        # local list -> packages.d/$(hostname).txt
packages.sh diff [<hostA> [<hostB>]]      # none: local vs SSOT; 1: local vs host; 2: any pair
packages.sh install [--from <host>] [--dry-run]
packages.sh promote [--from <host>] [--dry-run]   # y/N/a/q per candidate -> packages.txt
packages.sh create-pr                     # export -> branch -> commit -> push -> PR (default branch only, no merge)
```

"local" is the live `apt-mark showmanual` minus `base-<suite>.txt`; a named
host is its committed snapshot. Sync PC-A -> PC-B: on PC-B run `diff pc-a`,
`install --from pc-a --dry-run`, `install --from pc-a`. Reverse: the same on
PC-A. Keep a package everywhere: `promote`, commit, and each PC converges on its
next `./setup-extras.sh` (root `./setup.sh` alone does not install the list).

## Rules (global-packages contract)

- **Never uninstall.** Manual packages outside `packages.txt` are one warning.
- **Re-runnable.** Installed packages (`dpkg-query`) are skipped.
- **Suite skew is a warning.** A package `apt-cache show` cannot find (e.g.
  `libfuse2t64` on jammy) is skipped; a failed batch install retries one by one.
- **setup never prompts.** `setup.sh` needs root or passwordless sudo; otherwise
  it warns with `apt/packages.sh install` to run by hand. Always exits 0.
- Output only through `ux_lib`.
- Refresh a base file: `docker run --rm ubuntu:<suite> apt-mark showmanual`. A WSL distro marks more
  packages manual than the docker image; if a first `export` shows base noise, append those names to
  `base-<suite>.txt` and commit.
