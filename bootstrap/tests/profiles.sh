#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2034
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BOOTSTRAP_ROOT="$ROOT"
XDG_CONFIG_HOME="${TMPDIR:-/tmp}/dotfiles-profile-test-config"
FORCE_1PASSWORD=0
BOOTSTRAP_FAILURES=0
DRY_RUN=0

# shellcheck source=../lib/core.sh
source "$ROOT/bootstrap/lib/core.sh"
# shellcheck source=../lib/packages.sh
source "$ROOT/bootstrap/lib/packages.sh"
# shellcheck source=../defaults.env
source "$ROOT/bootstrap/defaults.env"

assert_contains() {
  grep -Fq "$2" "$1" || {
    printf 'missing from %s: %s\n' "$1" "$2" >&2
    exit 1
  }
}

assert_not_contains() {
  if grep -Fq "$2" "$1"; then
    printf 'unexpected in %s: %s\n' "$1" "$2" >&2
    exit 1
  fi
}

build_profile() {
  BOOTSTRAP_EFFECTIVE_BREW_PROFILE="$1"
  prepare_brew_profile_file
}

core_file="$(build_profile core)"
assert_contains "$core_file" 'brew "bat"'
assert_contains "$core_file" 'brew "fzf"'
assert_contains "$core_file" 'brew "gh"'
assert_contains "$core_file" 'brew "zsh-patina"'
assert_not_contains "$core_file" 'brew "bob"'
assert_not_contains "$core_file" 'brew "cargo-update"'
assert_not_contains "$core_file" 'brew "eva"'
assert_contains "$core_file" 'cask "wezterm"'
assert_not_contains "$core_file" 'brew "node"'
assert_not_contains "$core_file" 'cask "visual-studio-code"'
assert_not_contains "$core_file" 'mas "Image2icon"'
assert_not_contains "$core_file" 'npm "yoinks"'

developer_file="$(build_profile developer)"
assert_contains "$developer_file" 'brew "node"'
assert_not_contains "$developer_file" 'brew "bob"'
assert_not_contains "$developer_file" 'brew "cargo-binstall"'
assert_not_contains "$developer_file" 'brew "cargo-update"'
assert_contains "$developer_file" 'cask "visual-studio-code"'
assert_not_contains "$developer_file" 'cask "spotify"'
assert_not_contains "$developer_file" 'mas "Image2icon"'
assert_not_contains "$developer_file" 'npm "yoinks"'

personal_file="$(build_profile personal)"
assert_contains "$personal_file" 'cask "spotify"'
assert_contains "$personal_file" 'npm "yoinks"'
assert_contains "$personal_file" 'brew "node"'
assert_contains "$personal_file" 'mas "Image2icon", id: 992115977'
assert_not_contains "$personal_file" 'cask "image2icon"'

BOOTSTRAP_ONLY_TARGETS=ide
rust_file="$(build_profile developer)"
assert_contains "$rust_file" 'brew "bob"'
assert_contains "$rust_file" 'brew "cargo-binstall"'
assert_contains "$rust_file" 'brew "cargo-update"'
assert_not_contains "$rust_file" 'brew "eva"'
BOOTSTRAP_ONLY_TARGETS=''

FORCE_1PASSWORD=1
onepassword_file="$(build_profile core)"
assert_contains "$onepassword_file" 'cask "1password"'
assert_contains "$onepassword_file" 'cask "1password-cli"'

# Exercise the package target without running brew. A custom Brewfile is never ours to delete.
BOOTSTRAP_BREWFILE="$developer_file"
BOOTSTRAP_BREW_CASK_MODE=only
BOOTSTRAP_BREW_CASKS=visual-studio-code
run() {
  [[ $1 == "brew bundle --file=\"$BREWFILE_INSTALL_PATH\"" ]] || return 1
  bundle_file="$BREWFILE_INSTALL_PATH"
  assert_contains "$bundle_file" 'cask "visual-studio-code"'
  assert_not_contains "$BREWFILE_INSTALL_PATH" 'cask "wezterm"'
}
install_package_sets
[[ -f $developer_file && ! -e $bundle_file ]]
BOOTSTRAP_BREW_CASKS=not-a-cask
if install_package_sets; then
  printf 'package target unexpectedly accepted an invalid cask selection\n' >&2
  exit 1
fi
[[ -f $developer_file ]]

rm -f "$core_file" "$developer_file" "$personal_file" "$rust_file" "$onepassword_file"
printf 'ok: cumulative Homebrew profiles\n'
