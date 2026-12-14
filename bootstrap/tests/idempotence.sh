#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURE="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-bootstrap-test.XXXXXX")"
LOG_ONE="$FIXTURE/first.log"
LOG_TWO="$FIXTURE/second.log"
trap 'rm -rf "$FIXTURE"' EXIT

# A temporary HOME alone doesn't isolate links under `brew --prefix`.
mkdir -p "$FIXTURE/bin" "$FIXTURE/home/.config/nvim"
cat >"$FIXTURE/bin/brew" <<EOF
#!/bin/sh
case "\$1" in --prefix) printf '%s\n' "$FIXTURE/brew";; shellenv) :;; *) exit 1;; esac
EOF
chmod +x "$FIXTURE/bin/brew"
export PATH="$FIXTURE/bin:$PATH"
printf 'preserve bashrc\n' >"$FIXTURE/home/.bashrc"
printf 'preserve nvim\n' >"$FIXTURE/home/.config/nvim/local.txt"
ln -s "$ROOT/auth/git" "$FIXTURE/home/.config/git"
mkdir -p "$FIXTURE/home/.config/ssh"
printf 'Include %s\nHost example.invalid\n  User preserve-me\n' \
  "$ROOT/auth/ssh/identities/1password" >"$FIXTURE/home/.config/ssh/config"

run_fixture() {
  env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME \
    HOME="$FIXTURE/home" USER=bootstrap-test \
    "$ROOT/bootstrap.sh" "$@"
}

mkdir -p "$FIXTURE/home/.config/homebrew"
run_fixture --partial --only symlinks >"$LOG_ONE" 2>&1
[[ -d $FIXTURE/home/.config/homebrew ]]
printf '{"defaultMode":"lite"}\n' >"$FIXTURE/home/.config/ponytail/config.json"
run_fixture --only symlinks >"$LOG_TWO" 2>&1

mkdir -p "$FIXTURE/clean-home"
env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME \
  HOME="$FIXTURE/clean-home" USER=bootstrap-test \
  "$ROOT/bootstrap.sh" --fresh --dry-run >"$FIXTURE/clean-dry-run.log" 2>&1
grep -q 'BOOTSTRAP COMPLETE' "$FIXTURE/clean-dry-run.log"
if grep -q '\[ERROR\]' "$FIXTURE/clean-dry-run.log"; then
  printf 'clean dry-run reported an error\n' >&2
  exit 1
fi

[[ $(readlink "$FIXTURE/brew/etc/cliproxyapi.conf") == "$ROOT/ai/cliproxyapi/config.yaml" ]]
[[ ! -L $FIXTURE/home/.config/gh && ! -e $FIXTURE/home/.config/gh/hosts.yml ]]
[[ $(readlink "$FIXTURE/home/.config/gh/config.yml") == "$ROOT/cli/gh/config.yml" ]]
[[ $(readlink "$FIXTURE/home/.config/ripgrep") == "$ROOT/cli/ripgrep" ]]
[[ ! -e $FIXTURE/home/.config/1Password ]]
[[ $(readlink "$FIXTURE/home/.bashrc") == "$ROOT/shells/bash/.bashrc" ]]
[[ $(readlink "$FIXTURE/home/.config/nvim") == "$ROOT/editors/nvim" ]]
[[ $(readlink "$FIXTURE/home/.local/state/pi/agent/keybindings.json") == "$ROOT/ai/pi/keybindings.json" ]]
[[ -d $FIXTURE/home/.config/git && ! -L $FIXTURE/home/.config/git ]]
[[ -d $FIXTURE/home/.config/ssh && ! -L $FIXTURE/home/.config/ssh ]]
[[ -f $FIXTURE/home/.config/ssh/config && ! -L $FIXTURE/home/.config/ssh/config ]]
grep -Fxq "Include \"$ROOT/auth/ssh/base\"" "$FIXTURE/home/.config/ssh/config"
grep -q 'User preserve-me' "$FIXTURE/home/.config/ssh/config"
[[ $(readlink "$FIXTURE/home/.config/ssh/identity.conf") == "$ROOT/auth/ssh/identities/1password" ]]
[[ $(readlink "$FIXTURE/home/.config/git/themes/sourdiesel") == "$ROOT/auth/git/themes/sourdiesel" ]]
grep -Fxq "$ROOT/auth/git/base" < <(git config --file "$FIXTURE/home/.config/git/config" --get-all include.path)
[[ $(git config --file "$FIXTURE/home/.config/git/config" user.name) == 'Vivek Jha' ]]
[[ $(git config --file "$FIXTURE/home/.config/git/config" commit.gpgsign) == true ]]
grep -Fxq '{"defaultMode":"lite"}' "$FIXTURE/home/.config/ponytail/config.json"
grep -Fxq "$ROOT" "$FIXTURE/home/.local/state/dotfiles/root"

backups="$FIXTURE/home/.local/state/dotfiles/backups"
grep -Fxq 'preserve bashrc' "$backups"/*/.bashrc
grep -Fxq 'preserve nvim' "$backups"/*/.config/nvim/local.txt

if grep -q 'Preserved existing' "$LOG_TWO"; then
  printf 'second bootstrap run created unexpected conflict backups\n' >&2
  exit 1
fi

# Supply the non-link state doctor expects without installing or contacting any tools.
touch "$FIXTURE/home/.local/state/codex/config.toml"
export PATH="$FIXTURE/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.url GIT_CONFIG_VALUE_0=fixture.invalid
# Equivalent relative links are valid; an optional desktop link is only a warning.
ln -sfn .config/shells/env "$FIXTURE/home/.zshenv"
rm "$FIXTURE/home/.config/karabiner"
run_fixture --doctor >"$FIXTURE/doctor.log" 2>&1 || { grep -F '[ERROR]' "$FIXTURE/doctor.log" >&2; exit 1; }
grep -Fq 'optional symlink missing: ~/.config/karabiner' "$FIXTURE/doctor.log"
link="$FIXTURE/home/.local/bin/herdr-smart-swap"
rm "$link"
if run_fixture --doctor >"$FIXTURE/doctor.log" 2>&1; then
  printf 'doctor unexpectedly accepted a missing managed link\n' >&2
  exit 1
fi
grep -Fq 'missing symlink: ~/.local/bin/herdr-smart-swap' "$FIXTURE/doctor.log"
[[ ! -L $link ]]

# Exercise opt-in seeding through the real entry point without contacting 1Password.
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ "$1" = signin ]\n' >"$FIXTURE/bin/op"
chmod +x "$FIXTURE/bin/op"
env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME \
  HOME="$FIXTURE/clean-home" USER=bootstrap-test \
  "$ROOT/bootstrap.sh" --only symlinks --with-1password >"$FIXTURE/op.log" 2>&1
fresh="$FIXTURE/clean-home/.config"
agent="$fresh/1Password/ssh/agent.toml"
[[ -f $agent && ! $agent -ef $ROOT/auth/1Password/ssh/agent.toml ]]
[[ $fresh/ripgrep/config -ef $ROOT/cli/ripgrep/config ]]
[[ ! -L $fresh/gh && $fresh/gh/config.yml -ef $ROOT/cli/gh/config.yml && ! -e $fresh/gh/hosts.yml ]]

# Legacy dirs in a synthetic checkout: never point a credential migration at the live repo.
# shellcheck disable=SC1091,SC2034
(
  HOME="$FIXTURE/legacy"
  XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
  BOOTSTRAP_ROOT="$HOME/repo"
  # shellcheck source=../lib/core.sh
  source "$ROOT/bootstrap/lib/core.sh"
  # shellcheck source=../lib/environment.sh
  source "$ROOT/bootstrap/lib/environment.sh"
  gh_src="$BOOTSTRAP_ROOT/cli/gh" op_src="$BOOTSTRAP_ROOT/auth/1Password"
  mkdir -p "$XDG_CONFIG_HOME" "$gh_src" "$op_src/ssh"
  printf 'fixture settings\n' >"$gh_src/config.yml"
  (umask 077; printf 'fixture account\n' >"$gh_src/hosts.yml")
  printf 'fixture agent\n' >"$op_src/ssh/agent.toml"
  ln -s ../repo/cli/gh "$XDG_CONFIG_HOME/gh"
  ln -s ../repo/auth/1Password "$XDG_CONFIG_HOME/1Password"
  DRY_RUN=1
  prepare_gh_config_home && prepare_1password_config_home
  [[ -L $XDG_CONFIG_HOME/gh && -L $XDG_CONFIG_HOME/1Password && -f $gh_src/hosts.yml ]]
  DRY_RUN=0
  prepare_gh_config_home
  prepare_1password_config_home
  [[ ! -L $XDG_CONFIG_HOME/gh && ! -e $gh_src/hosts.yml && ! -L $XDG_CONFIG_HOME/1Password ]]
  [[ $(readlink "$XDG_CONFIG_HOME/gh/config.yml") == "$gh_src/config.yml" ]]
  grep -Fxq 'fixture account' "$XDG_CONFIG_HOME/gh/hosts.yml"
  [[ $(stat -f '%Lp' "$XDG_CONFIG_HOME/gh/hosts.yml") == 600 ]]
  agent="$XDG_CONFIG_HOME/1Password/ssh/agent.toml"
  grep -Fxq 'fixture agent' "$agent"
  printf 'local setting\n' >"$agent"
  USE_1PASSWORD=1
  prepare_1password_config_home
  grep -Fxq 'local setting' "$agent"
  grep -Fxq 'fixture agent' "$op_src/ssh/agent.toml"
)

printf 'ok: clean, conflicting and legacy app configs; read-only doctor detects link drift\n'
