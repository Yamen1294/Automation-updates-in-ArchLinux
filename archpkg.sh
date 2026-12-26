#!/usr/bin/env bash

# Developer information
readonly AUTHOR="Corvus"
readonly GITHUB="https://github.com/Yamen1294"

set -Eeuo pipefail

readonly SCRIPT_NAME="${0##*/}"
readonly SCRIPT_VERSION="1.3.0"
readonly SCRIPT_STATUS="DEMO-Version"
ASSUME_YES=0
DO_COUNT=0
SUDO=()

# Output helpers

if [[ -t 1 ]]; then
  readonly C_RED=$'\e[31m' C_GRN=$'\e[32m' C_YLW=$'\e[33m'
  readonly C_CYN=$'\e[36m' C_BLD=$'\e[1m' C_RST=$'\e[0m'
else
  readonly C_RED='' C_GRN='' C_YLW='' C_CYN='' C_BLD='' C_RST=''
fi

info() { printf '%s[*]%s %s\n' "$C_CYN" "$C_RST" "$*"; }
ok() { printf '%s[+]%s %s\n' "$C_GRN" "$C_RST" "$*"; }
warn() { printf '%s[!]%s %s\n' "$C_YLW" "$C_RST" "$*" >&2; }
die() {
  printf '%s[x]%s %s\n' "$C_RED" "$C_RST" "$*" >&2
  exit 1
}
header() { printf '\n%s== %s ==%s\n' "$C_BLD" "$*" "$C_RST"; }

trap 'printf "\n"; warn "Interrupted."; exit 130' INT

print_banner() {
  printf '\n%s' "$C_CYN"
  cat <<'EOF'
   _____
  / ____|
 | |     ___  _ ____   _____ _   _
 | |    / _ \| '__\ \ / / _ \ | | |
 | |___| (_) | |   \ V /  __/ |_| |
  \_____\___/|_|    \_/ \___|\__, |
                              __/ |
                             |___/
EOF
  printf '%s' "$C_RST"
  printf '  Made by %s%s%s\n' "$C_BLD" "$AUTHOR" "$C_RST"
  printf '  GitHub: %s%s%s\n' "$C_CYN" "$GITHUB" "$C_RST"
  printf '  Version: %s\n' "$SCRIPT_VERSION"
  printf '  Status:  %s\n\n' "$SCRIPT_STATUS"
}

usage() {
  cat <<EOF
${C_BLD}${SCRIPT_NAME} ${SCRIPT_VERSION}${C_RST} — package & dependency manager for Arch Linux

${C_BLD}USAGE${C_RST}
  ${SCRIPT_NAME}                  Interactive menu
  ${SCRIPT_NAME} list [PACKAGE]   List installed packages and their dependencies,
                              or show the full dependency report of PACKAGE
  ${SCRIPT_NAME} remove PACKAGE   Remove PACKAGE and its unneeded dependencies
  ${SCRIPT_NAME} update           Full system upgrade, then chosen AUR updates
  ${SCRIPT_NAME} -count           Show the installed and orphan package counts

${C_BLD}OPTIONS${C_RST}
  -count, --count  Show installed and orphan package counts
  -y, --yes        Do not ask for confirmation
  -h, --help       Show this help
  -V, --version    Show version
EOF
}

# Generic helpers

require_cmds() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 ||
      die "Required command not found: ${c} (is this an Arch-based system?)"
  done
}

setup_privileges() {
  SUDO=()
  if ((EUID != 0)); then
    if command -v sudo >/dev/null 2>&1; then
      SUDO=(sudo)
    elif command -v doas >/dev/null 2>&1; then
      SUDO=(doas)
    else
      die "Root privileges required. Run as root or install sudo/doas."
    fi
  fi
}

confirm() {
  ((ASSUME_YES)) && return 0
  local reply
  read -r -p "$1 [y/N] " reply || return 1
  [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]
}

page() {
  if [[ -t 1 ]] && command -v less >/dev/null 2>&1; then
    less -R -F -X
  else
    cat
  fi
}

# Reads lines from stdin and prints them as a bullet list.
print_list() {
  local line n=0
  while IFS= read -r line; do
    if [[ -n $line ]]; then
      printf '  - %s\n' "$line"
      n=$((n + 1))
    fi
  done
  if ((n == 0)); then
    printf '  (none)\n'
  else
    printf '  %sTotal: %d%s\n' "$C_BLD" "$n" "$C_RST"
  fi
}

# Prints the number of non-empty lines in a string (0 for an empty string).
count_lines() {
  local -a lines
  if [[ -z $1 ]]; then
    printf '0\n'
  else
    mapfile -t lines <<<"$1"
    printf '%d\n' "${#lines[@]}"
  fi
}

# Pacman query helpers

list_installed() {
  pacman -Qq
}

# Packages installed explicitly (not pulled in as dependencies).
list_manual() {
  pacman -Qqe || true
}

# Orphans: installed as dependencies but no longer needed by anything.
list_orphans() {
  pacman -Qqdt || true
}

is_installed() {
  pacman -Qq -- "$1" >/dev/null 2>&1
}

assert_installed() {
  # pacman -Q also accepts "provides" names, so require an exact package name.
  if list_installed | grep -xF -- "$1" >/dev/null; then
    return 0
  fi
  warn "Package '$1' is not installed."
  local matches
  matches=$(list_installed | grep -iF -- "$1" | head -n 10 || true)
  if [[ -n $matches ]]; then
    warn "Similar installed packages:"
    print_list <<<"$matches" >&2
  fi
  exit 1
}

# Reads the whole local database once: much faster than one query per package.
declare -A PKG_DEPS=() PKG_REQBY=() PROVIDER=()

load_db() {
  local name deps provides reqby p
  PKG_DEPS=() PKG_REQBY=() PROVIDER=()

  while IFS='|' read -r name deps provides reqby; do
    PKG_DEPS[$name]=$deps
    PKG_REQBY[$name]=$reqby
    for p in $provides; do
      PROVIDER[${p%%[<>=]*}]=$name
    done
  done < <(LC_ALL=C pacman -Qi | awk '
    function clean(s) { return s == "None" ? "" : s }
    /^[^ ]/ {
      key = $0; sub(/ *:.*/, "", key)
      val = $0; sub(/^[^:]*: */, "", val)
    }
    /^ /  { val = $0; sub(/^ +/, "", val); f[key] = f[key] " " val; next }
    /^[^ ]/ { f[key] = val; next }
    /^$/ && f["Name"] != "" {
      print f["Name"] "|" clean(f["Depends On"]) "|" clean(f["Provides"]) "|" clean(f["Required By"])
      split("", f)
    }')
}

# Direct dependencies, with virtual names (sh, libfoo.so) mapped to real packages.
direct_deps() {
  local dep
  for dep in ${PKG_DEPS[$1]:-}; do
    dep=${dep%%[<>=]*}
    if [[ -z ${PKG_DEPS[$dep]+x} && -n ${PROVIDER[$dep]:-} ]]; then
      dep=${PROVIDER[$dep]}
    fi
    printf '%s\n' "$dep"
  done | sort -u
}

# Full transitive dependency set (breadth-first, cycle-safe).
all_deps() {
  local root=$1 cur dep
  local -A seen=()
  local -a queue=("$root")

  while ((${#queue[@]})); do
    cur=${queue[0]}
    queue=("${queue[@]:1}")
    while IFS= read -r dep; do
      if [[ -z $dep || $dep == "$root" || -n ${seen[$dep]:-} ]]; then
        continue
      fi
      seen[$dep]=1
      queue+=("$dep")
    done < <(direct_deps "$cur")
  done

  if ((${#seen[@]})); then
    printf '%s\n' "${!seen[@]}" | sort
  fi
  return 0
}

reverse_deps() {
  local r
  for r in ${PKG_REQBY[$1]:-}; do
    printf '%s\n' "$r"
  done | sort -u
}

# Option 1: list

show_package() {
  local pkg=$1 manual reason direct all rev
  local n_direct n_all n_rev
  assert_installed "$pkg"
  load_db

  manual=$(list_manual)
  if grep -qxF -- "$pkg" <<<"$manual"; then
    reason="manually installed"
  else
    reason="automatic (installed as a dependency)"
  fi

  direct=$(direct_deps "$pkg")
  all=$(all_deps "$pkg")
  rev=$(reverse_deps "$pkg")
  n_direct=$(count_lines "$direct")
  n_all=$(count_lines "$all")
  n_rev=$(count_lines "$rev")

  printf '%sPackage:%s %s\n' "$C_BLD" "$C_RST" "$pkg"
  printf '%sReason :%s %s\n' "$C_BLD" "$C_RST" "$reason"
  printf '%sCounts :%s %d direct, %d total (recursive), %d required by\n' \
    "$C_BLD" "$C_RST" "$n_direct" "$n_all" "$n_rev"

  header "Direct dependencies (${n_direct})"
  print_list <<<"$direct"

  header "All dependencies, recursive (${n_all})"
  print_list <<<"$all"

  header "Required by, reverse dependencies (${n_rev})"
  print_list <<<"$rev"
}

show_all() {
  local name total manual_n auto_n
  local -a deps
  load_db

  total=$(count_lines "$(list_installed)")
  manual_n=$(count_lines "$(list_manual)")
  auto_n=$((total - manual_n))

  printf '%sInstalled packages  : %s%s\n' "$C_BLD" "$total" "$C_RST"
  printf '  manually installed : %s\n' "$manual_n"
  printf '  as dependencies    : %s\n\n' "$auto_n"

  while IFS= read -r name; do
    mapfile -t deps < <(direct_deps "$name")
    printf '%s%s%s  (%d deps)\n' "$C_BLD" "$name" "$C_RST" "${#deps[@]}"
    if ((${#deps[@]})); then
      printf '    deps: %s\n' "${deps[*]}"
    fi
  done < <(list_installed)
}

cmd_list() {
  local pkg=${1:-}
  if [[ -n $pkg ]]; then
    { show_package "$pkg"; } | page || true
  else
    info "Collecting package data (this can take a few seconds)..."
    { show_all; } | page || true
  fi
}

# Count: installed and orphan packages

cmd_count() {
  local total orphans
  total=$(count_lines "$(list_installed)")
  orphans=$(count_lines "$(list_orphans)")

  printf '%sInstalled packages : %s%s\n' "$C_BLD" "$total" "$C_RST"
  printf '%sOrphan packages    : %s%s\n' "$C_BLD" "$orphans" "$C_RST"
}

# Option 2: remove

cmd_remove() {
  local pkg=${1:-} revdeps
  [[ -n $pkg ]] || die "No package specified."
  assert_installed "$pkg"
  load_db

  revdeps=$(reverse_deps "$pkg")
  if [[ -n $revdeps ]]; then
    warn "These installed packages depend on '${pkg}':"
    print_list <<<"$revdeps" >&2
    die "Refusing to remove '${pkg}'. Remove the dependent packages first."
  fi

  local dry before after
  local -a flags=()

  header "Dry run: packages that would be removed"
  dry=$(pacman -Rs --print --print-format '%n %v' -- "$pkg" 2>&1) || {
    printf '%s\n' "$dry" >&2
    die "Dry run failed; nothing was removed."
  }
  printf '%s\n' "$dry"
  printf '\n%sPackages to be removed: %d%s\n\n' "$C_BLD" "$(count_lines "$dry")" "$C_RST"

  confirm "Remove '${pkg}' and its unneeded dependencies?" || {
    info "Aborted."
    return 0
  }

  setup_privileges
  ((ASSUME_YES)) && flags+=(--noconfirm)

  before=$(count_lines "$(list_installed)")
  "${SUDO[@]}" pacman -Rs "${flags[@]}" -- "$pkg" || die "Removal failed."
  after=$(count_lines "$(list_installed)")

  # pacman exits 0 if you answer "n" at its own prompt, so check the result.
  if is_installed "$pkg"; then
    info "Nothing was removed."
    return 0
  fi

  ok "Removed '${pkg}' and its unneeded dependencies."
  printf '    Packages removed   : %d\n' "$((before - after))"
  printf '    Packages remaining : %d\n' "$after"
}

# Option 3: update

aur_helper() {
  local h
  for h in yay paru; do
    if command -v "$h" >/dev/null 2>&1; then
      printf '%s\n' "$h"
      return 0
    fi
  done
  return 1
}

install_yay() {
  if ((EUID == 0)); then
    warn "makepkg cannot run as root; skipping yay."
    return 1
  fi
  setup_privileges
  "${SUDO[@]}" pacman -S --needed git base-devel || return 1

  local dir status=0
  dir=$(mktemp -d)
  { git clone https://aur.archlinux.org/yay.git "$dir/yay" &&
    (cd "$dir/yay" && makepkg -si); } || status=1
  rm -rf -- "$dir"
  return "$status"
}

cmd_update() {
  local helper="" repo="" aur="" status=0 line choices choice i
  local -a names=() sources=() lines=()

  if ! command -v checkupdates >/dev/null 2>&1; then
    confirm "checkupdates is missing. Install pacman-contrib?" || die "pacman-contrib is required."
    setup_privileges
    "${SUDO[@]}" pacman -S --needed pacman-contrib || die "Could not install pacman-contrib."
  fi

  if ! helper=$(aur_helper); then
    if confirm "No AUR helper found. Install yay?" && install_yay; then
      helper=$(aur_helper) || helper=""
    else
      warn "AUR packages will not be checked."
    fi
  fi

  info "Checking for updates..."
  repo=$(checkupdates) || status=$?
  # checkupdates: 0 = updates found, 2 = none, anything else = error.
  ((status == 0 || status == 2)) || die "checkupdates failed (exit ${status})."

  if [[ -n $helper ]] && ((EUID != 0)); then
    aur=$("$helper" -Qua 2>/dev/null | grep -v '\[ignored\]' || true)
  fi

  while IFS= read -r line; do
    [[ -n $line ]] || continue
    lines+=("$line") names+=("${line%% *}") sources+=(repo)
  done <<<"$repo"
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    line=${line#"${line%%[![:space:]]*}"}
    lines+=("$line") names+=("${line%% *}") sources+=(aur)
  done <<<"$aur"

  if ((${#names[@]} == 0)); then
    ok "There are no updates ✅"
    return 0
  fi

  header "Available updates 📦 (${#names[@]})"
  for i in "${!names[@]}"; do
    printf '  %3d) [%-4s] %s\n' "$((i + 1))" "${sources[i]}" "${lines[i]}"
  done

  # Arch does not support partial upgrades: repo packages are always upgraded
  # together. Only AUR packages can be picked one by one.
  local -a repo_pick=() aur_all=() aur_pick=() flags=()
  for i in "${!names[@]}"; do
    if [[ ${sources[i]} == repo ]]; then
      repo_pick+=("${names[i]}")
    else
      aur_all+=("$i")
    fi
  done

  local -A picked=()
  choices=""
  if ((${#aur_all[@]} && ! ASSUME_YES)); then
    echo
    if ((${#repo_pick[@]})); then
      info "All repo packages will be upgraded together (pacman -Syu)."
    fi
    read -r -p "AUR numbers separated by spaces (Enter = all, n = none, q = cancel): " choices || return 0
  fi

  if [[ $choices == [qQ] ]]; then
    info "Canceled."
    return 0
  elif [[ -z ${choices// /} ]]; then
    for i in "${aur_all[@]}"; do picked[$i]=1; done
  elif [[ $choices != [nN] ]]; then
    local -a tokens
    read -r -a tokens <<<"$choices"
    for choice in "${tokens[@]}"; do
      if [[ $choice =~ ^[1-9][0-9]{0,5}$ ]] && ((choice <= ${#names[@]})) &&
        [[ ${sources[choice - 1]} == aur ]]; then
        picked[$((choice - 1))]=1
      else
        warn "Ignoring '${choice}': not an AUR package number."
      fi
    done
  fi

  for i in "${aur_all[@]}"; do
    if [[ -n ${picked[$i]:-} ]]; then
      aur_pick+=("${names[i]}")
    fi
  done

  if ((${#repo_pick[@]} + ${#aur_pick[@]} == 0)); then
    info "Nothing selected."
    return 0
  fi

  echo
  info "Will update: ${repo_pick[*]} ${aur_pick[*]}"
  confirm "Do you want to continue?" || {
    info "Canceled."
    return 0
  }

  ((ASSUME_YES)) && flags+=(--noconfirm)

  if ((${#repo_pick[@]})); then
    setup_privileges
    "${SUDO[@]}" pacman -Syu "${flags[@]}" || die "Upgrade failed."
  fi

  if ((${#aur_pick[@]})); then
    "$helper" -S --aur "${flags[@]}" -- "${aur_pick[@]}" || die "AUR upgrade failed."
  fi

  ok "Done."
}

# Interactive menu

pause() {
  local _
  read -r -p $'\nPress Enter to continue...' _ || exit 0
}

main_menu() {
  local choice pkg
  while true; do
    printf '\n%s=== archpkg — Arch Linux package manager ===%s\n' "$C_BLD" "$C_RST"
    printf '  1) List installed packages and their dependencies\n'
    printf '  2) Remove a package and its dependencies\n'
    printf '  3) Update packages (repo + AUR)\n'
    printf '  4) Count installed and orphan packages\n'
    printf '  q) Quit\n\n'
    read -r -p "Select an option [1-4/q]: " choice || exit 0

    case $choice in
    1)
      read -r -p "Package name (empty = list all): " pkg || exit 0
      (cmd_list "$pkg") || true
      pause
      ;;
    2)
      read -r -p "Package to remove: " pkg || exit 0
      (cmd_remove "$pkg") || true
      pause
      ;;
    3)
      (cmd_update) || true
      pause
      ;;
    4)
      (cmd_count) || true
      pause
      ;;
    q | Q) exit 0 ;;
    *) warn "Invalid choice: '${choice}'" ;;
    esac
  done
}

# Entry point

main() {
  local -a args=()

  while (($#)); do
    case $1 in
    -count | --count) DO_COUNT=1 ;;
    -y | --yes) ASSUME_YES=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    -V | --version)
      printf '%s %s\n' "$SCRIPT_NAME" "$SCRIPT_VERSION"
      exit 0
      ;;
    -*) die "Unknown option: $1 (see --help)" ;;
    *) args+=("$1") ;;
    esac
    shift
  done

  require_cmds pacman awk grep sort
  print_banner

  if ((DO_COUNT)); then
    cmd_count
    exit 0
  fi

  case ${args[0]:-} in
  "") main_menu ;;
  list | ls) cmd_list "${args[1]:-}" ;;
  remove | rm) cmd_remove "${args[1]:-}" ;;
  update | up) cmd_update ;;
  *) die "Unknown command: ${args[0]} (see --help)" ;;
  esac
}

main "$@"
