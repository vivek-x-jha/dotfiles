#!/usr/bin/env bash
# shellcheck disable=SC1091
set -eo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURE="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-update-tools.XXXXXX")"
trap 'rm -rf "$FIXTURE"' EXIT

export HOME="$FIXTURE/home"
export XDG_CACHE_HOME="$HOME/.cache"
export HERDR_ENV=0
export DOTFILES_DIR="$FIXTURE/repo"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME='Update Tools Test'
export GIT_AUTHOR_EMAIL='update-tools@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
mkdir -p "$HOME" "$FIXTURE/bin"

REMOTE="$FIXTURE/remote.git"
git init --bare -q "$REMOTE"
git init -q -b main "$DOTFILES_DIR"
git -C "$DOTFILES_DIR" config commit.gpgsign false
git -C "$DOTFILES_DIR" config core.hooksPath "$FIXTURE/hooks"
mkdir -p \
  "$DOTFILES_DIR/editors/nvim" \
  "$DOTFILES_DIR/shells/bash/comps" \
  "$DOTFILES_DIR/shells/zsh/comps"
printf '{"plugin":"old"}\n' >"$DOTFILES_DIR/editors/nvim/nvim-pack-lock.json"
printf 'old bash completion\n' >"$DOTFILES_DIR/shells/bash/comps/herdr.bash"
printf 'old zsh completion\n' >"$DOTFILES_DIR/shells/zsh/comps/_herdr"
printf 'original note\n' >"$DOTFILES_DIR/notes.txt"
git -C "$DOTFILES_DIR" add .
git -C "$DOTFILES_DIR" commit -qm 'test: initial state'
git -C "$DOTFILES_DIR" remote add origin "$REMOTE"
git -C "$DOTFILES_DIR" push -qu origin main
initial_head=$(git -C "$DOTFILES_DIR" rev-parse HEAD)

cat >"$FIXTURE/bin/nvim" <<'EOF'
#!/usr/bin/env bash
printf '{"plugin":"generated"}\n' >"$DOTFILES_DIR/editors/nvim/nvim-pack-lock.json"
EOF
cat >"$FIXTURE/bin/herdr" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$HOME/herdr-calls"
if [[ $* == 'completion zsh' && -e $HOME/fail-zsh ]]; then
  printf 'partial completion\n'
  exit 1
fi
case "$*" in
  'update --handoff') ;;
  'completion bash') printf 'complete -W test herdr\n' ;;
  'completion zsh') printf '#compdef herdr\n_arguments "*: :"\n' ;;
  *) exit 1 ;;
esac
EOF
# A packaged tool must not be asked to regenerate repository completions.
cat >"$FIXTURE/bin/uv" <<'EOF'
#!/usr/bin/env bash
printf 'unexpected regeneration\n' >"$DOTFILES_DIR/unexpected-uv-call"
exit 1
EOF
cat >"$FIXTURE/bin/fileicon" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$3" >>"$HOME/icon-calls"
EOF
for cmd in rustup cargo; do
  printf '#!/usr/bin/env bash\nexit 0\n' >"$FIXTURE/bin/$cmd"
done
chmod +x "$FIXTURE/bin/"*
export PATH="$FIXTURE/bin:/usr/bin:/bin"

source "$ROOT/shells/bash/funcs/update-tools"
source "$ROOT/shells/bash/funcs/update-icons"
run_update() (
  export GIT_TRACE="$FIXTURE/git.log"
  if [[ ${1:-} == zsh ]]; then
    shift
    ZDOTDIR="$HOME" zsh -f -c 'fpath=("$1/shells/zsh/funcs" $fpath); shift; autoload -Uz update-tools; update-tools "$@"' -- "$ROOT" "$@"
  else
    shift
    update-tools "$@"
  fi
)

mkdir -p "$HOME/custom icons"
run_update "${1:-bash}" --icons --icons-dir "$HOME/custom icons" >"$FIXTURE/icons.log"
grep -Fxq "$HOME/custom icons/anki.png" "$HOME/icon-calls"

# A partial second output must not replace either file or block a retry.
touch "$HOME/fail-zsh"
run_update "${1:-bash}" --completions >"$FIXTURE/failure.log"
grep -q 'UPDATE HERDR COMPLETIONS FAILED' "$FIXTURE/failure.log"
[[ -z $(git -C "$DOTFILES_DIR" status --porcelain) ]]
rm "$HOME/fail-zsh"
run_update "${1:-bash}" --nvim --completions >"$FIXTURE/clean.log"
[[ $(git -C "$DOTFILES_DIR" rev-parse HEAD) == "$initial_head" ]]
git -C "$DOTFILES_DIR" diff --cached --quiet
[[ $(<"$DOTFILES_DIR/editors/nvim/nvim-pack-lock.json") == '{"plugin":"generated"}' ]]
grep -Fxq 'complete -W test herdr' "$DOTFILES_DIR/shells/bash/comps/herdr.bash"
grep -Fxq '#compdef herdr' "$DOTFILES_DIR/shells/zsh/comps/_herdr"
[[ ! -e $DOTFILES_DIR/unexpected-uv-call ]]
[[ ! -e $DOTFILES_DIR/shells/bash/comps/uv.bash && ! -e $DOTFILES_DIR/shells/zsh/comps/_uv ]]

herdr_calls=$(<"$HOME/herdr-calls")
run_update "${1:-bash}" --rust >"$FIXTURE/rust.log"
[[ $(<"$HOME/herdr-calls") == "$herdr_calls" ]]

# Only the dirty lockfile should block regeneration, not unrelated edits.
git -C "$DOTFILES_DIR" restore -- shells/bash/comps/herdr.bash shells/zsh/comps/_herdr
printf '{"plugin":"user change"}\n' >"$DOTFILES_DIR/editors/nvim/nvim-pack-lock.json"
printf 'staged note\n' >"$DOTFILES_DIR/notes.txt"
git -C "$DOTFILES_DIR" add notes.txt
printf 'unstaged note\n' >"$DOTFILES_DIR/notes.txt"
printf 'untracked work\n' >"$DOTFILES_DIR/shells/bash/comps/local.bash"

run_update "${1:-bash}" --nvim --completions >"$FIXTURE/dirty.log"
[[ $(<"$DOTFILES_DIR/editors/nvim/nvim-pack-lock.json") == '{"plugin":"user change"}' ]]
grep -Fxq 'complete -W test herdr' "$DOTFILES_DIR/shells/bash/comps/herdr.bash"
[[ $(git -C "$DOTFILES_DIR" diff --cached --name-only) == notes.txt ]]

printf 'local completion\n' >"$DOTFILES_DIR/shells/bash/comps/herdr.bash"
git -C "$DOTFILES_DIR" add shells/bash/comps/herdr.bash
git -C "$DOTFILES_DIR" restore -- shells/zsh/comps/_herdr
run_update "${1:-bash}" --herdr >"$FIXTURE/herdr.log"
grep -Fxq 'update --handoff' "$HOME/herdr-calls"
[[ $(<"$DOTFILES_DIR/shells/bash/comps/herdr.bash") == 'local completion' ]]
[[ $(<"$DOTFILES_DIR/shells/zsh/comps/_herdr") == 'old zsh completion' ]]
[[ $(git -C "$DOTFILES_DIR" show :notes.txt) == 'staged note' ]]
[[ $(<"$DOTFILES_DIR/notes.txt") == 'unstaged note' ]]
[[ $(<"$DOTFILES_DIR/shells/bash/comps/local.bash") == 'untracked work' ]]
[[ $(git -C "$DOTFILES_DIR" rev-parse HEAD) == "$initial_head" ]]
[[ $(git --git-dir="$REMOTE" rev-parse main) == "$initial_head" ]]
# Catch even a temporary stash or a push that had nothing to send.
grep -q 'built-in: git status' "$FIXTURE/git.log"
if grep -E 'built-in: git (stash|add|commit|push|restore|clean)( |$)' "$FIXTURE/git.log"; then
  exit 1
fi

printf 'ok: %s update-tools leaves generated changes unstaged and preserves local work\n' "${1:-bash}"
if [[ ${1:-bash} == bash ]] && command -v zsh >/dev/null; then
  "$ROOT/bootstrap/tests/update-tools.sh" zsh
fi
