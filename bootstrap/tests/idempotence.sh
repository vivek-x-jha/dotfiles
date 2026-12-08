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

run_fixture --only symlinks >"$LOG_ONE" 2>&1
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

printf 'ok: clean, conflicting, and repeated setup; read-only doctor detects link drift\n'
