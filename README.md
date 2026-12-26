# archpkg

A small package and dependency manager for Arch-based Linux distributions, written in Bash. It wraps `pacman` and your AUR helper in one interactive menu and a simple command line.

## Features

- **Inspect packages:** list everything installed with its direct dependencies
- **Dependency report:** direct, recursive and reverse dependencies of any package
- **Safe removal:** dry run first, and refuses to remove a package that others depend on
- **Updates:** repository and AUR updates in one numbered list
- **Counts:** installed and orphaned packages at a glance

## Requirements

| Requirement | Notes |
| --- | --- |
| Arch Linux or an Arch-based distro | Needs `pacman` |
| Bash 4.4+ | |
| `sudo` or `doas` | For installing and removing packages |
| `pacman-contrib` | Provides `checkupdates`; the script offers to install it |
| `yay` or `paru` | Optional, for AUR updates; the script offers to install `yay` |

## Installation

```bash
git clone https://github.com/Yamen1294/Automation-updates-in-ArchLinux.git
cd Automation-updates-in-ArchLinux
chmod +x archpkg.sh
```

To run it from anywhere:

```bash
sudo install -Dm755 archpkg.sh /usr/local/bin/archpkg
```

## Usage

```bash
./archpkg.sh                    # interactive menu
./archpkg.sh list               # all installed packages and their dependencies
./archpkg.sh list <package>     # full dependency report for one package
./archpkg.sh remove <package>   # remove a package and its unneeded dependencies
./archpkg.sh update             # choose and install updates
./archpkg.sh -count             # installed and orphan package counts
```

| Option | Description |
| --- | --- |
| `-count`, `--count` | Show installed and orphan package counts |
| `-y`, `--yes` | Do not ask for confirmation |
| `-h`, `--help` | Show help |
| `-V`, `--version` | Show version |

## Updating

`update` lists pending repository and AUR updates. Press **Enter** to select all, type numbers separated by spaces to pick some, or `q` to cancel.

> [!WARNING]
> Arch does not support partial upgrades. If you pick only some repository packages, the others are passed to `pacman --ignore`, which can break your system. Updating everything is the recommended choice.

AUR updates are skipped when the script runs as root, because `makepkg` refuses to run as root.

> [!CAUTION]
> `-y` also passes `--noconfirm` to `pacman` and the AUR helper. You will not get a chance to review the transaction.

## Status

Demo version (1.2.0). Review every transaction before you confirm it.

## Author

**Corvus** ([@Yamen1294](https://github.com/Yamen1294))
