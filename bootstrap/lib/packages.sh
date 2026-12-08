# shellcheck shell=bash
# shellcheck disable=SC2034
prepare_brew_profile_file() {
  local requested_profile="${BOOTSTRAP_EFFECTIVE_BREW_PROFILE:-${BOOTSTRAP_BREW_PROFILE:-core}}"
  local custom_brewfile="${BOOTSTRAP_BREWFILE:-}"
  local manifests=("$BOOTSTRAP_ROOT/manifests/Brewfile")
  local manifest=''

  BREWFILE_PROFILE_TEMP=''
  if [[ -n $custom_brewfile ]]; then
    printf '%s\n' "$custom_brewfile"
    return 0
  fi

  case "$requested_profile" in
  core) ;;
  developer)
    manifests+=("$BOOTSTRAP_ROOT/manifests/Brewfile.developer")
    ;;
  personal)
    manifests+=(
      "$BOOTSTRAP_ROOT/manifests/Brewfile.developer"
      "$BOOTSTRAP_ROOT/manifests/Brewfile.personal"
    )
    ;;
  *)
    logg -e "Unknown Homebrew profile: $requested_profile (expected core, developer, or personal)"
    BOOTSTRAP_FAILURES=$((BOOTSTRAP_FAILURES + 1))
    return 1
    ;;
  esac

  if bootstrap_config_bool BOOTSTRAP_INSTALL_RUST_TOOLING 0 \
    || bootstrap_config_bool BOOTSTRAP_SETUP_IDE 0 \
    || bootstrap_words_contain rust "${BOOTSTRAP_ONLY_TARGETS:-}" \
    || bootstrap_words_contain ide "${BOOTSTRAP_ONLY_TARGETS:-}" \
    || bootstrap_words_contain editor "${BOOTSTRAP_ONLY_TARGETS:-}"; then
    manifests+=("$BOOTSTRAP_ROOT/manifests/Brewfile.rust")
  fi

  if ((FORCE_1PASSWORD)) || bootstrap_config_bool BOOTSTRAP_ENABLE_1PASSWORD 0; then
    manifests+=("$BOOTSTRAP_ROOT/manifests/Brewfile.1password")
  fi

  for manifest in "${manifests[@]}"; do
    [[ -f $manifest ]] || {
      logg -e "Homebrew profile manifest missing: $manifest"
      BOOTSTRAP_FAILURES=$((BOOTSTRAP_FAILURES + 1))
      return 1
    }
  done

  BREWFILE_PROFILE_TEMP="$(mktemp "${TMPDIR:-/tmp}/dotfiles-brewfile.XXXXXX")" || return 1
  for manifest in "${manifests[@]}"; do
    {
      printf '# source: %s\n' "$manifest"
      cat "$manifest"
      printf '\n'
    } >>"$BREWFILE_PROFILE_TEMP"
  done

  logg -i "Homebrew profile: $requested_profile (${#manifests[@]} manifest(s))" >&2
  printf '%s\n' "$BREWFILE_PROFILE_TEMP"
}

prepare_brewfile_install_file() {
  local brewfile="$1"
  local casks=()
  local cask=''
  local cask_mode=''
  local token=''
  local selected_tokens=''
  local selected_name=''
  local skip_names=''
  local keep_names=''
  local matched=0
  local skipped=0
  local idx=0

  BREWFILE_INSTALL_PATH="$brewfile"
  BREWFILE_SOURCE_TEMP=''
  BREWFILE_SELECTED_TEMP=''

  if [[ $brewfile =~ ^https?:// ]]; then
    if ((DRY_RUN)); then
      logg -w 'Cask customization is skipped for remote Brewfiles during dry-run.'
      return 0
    fi
    BREWFILE_SOURCE_TEMP="$(mktemp)" || return 1
    download_with_retry "$brewfile" "$BREWFILE_SOURCE_TEMP" || return 1
    BREWFILE_INSTALL_PATH="$BREWFILE_SOURCE_TEMP"
  fi

  while IFS= read -r cask; do
    casks+=("$cask")
  done < <(sed -n 's/^[[:space:]]*cask[[:space:]]*"\([^"]*\)".*/\1/p' "$BREWFILE_INSTALL_PATH")

  ((${#casks[@]})) || return 0

  cask_mode="${BOOTSTRAP_BREW_CASK_MODE:-all}"
  selected_tokens="${BOOTSTRAP_BREW_CASKS:-${BOOTSTRAP_BREW_SKIP_CASKS:-}}"
  [[ -n ${BOOTSTRAP_BREW_SKIP_CASKS:-} && -z ${BOOTSTRAP_BREW_CASKS:-} ]] && cask_mode=skip

  if [[ $cask_mode == all && -z $selected_tokens ]]; then
    bootstrap_config_bool BOOTSTRAP_INTERACTIVE 0 || return 0
    confirm 'Customize casks before install' 'N' || return 0
    cask_mode=skip

    logg -i 'Available Brewfile casks:'
    for idx in "${!casks[@]}"; do
      printf '  %2d. %s\n' "$((idx + 1))" "${casks[$idx]}"
    done

    read -rp '>>> Enter casks to skip (names or numbers, comma/space separated; <Enter> for none): ' selected_tokens
  fi
  [[ $cask_mode == all ]] && return 0
  if [[ $cask_mode == only && -z $selected_tokens ]]; then
    logg -e 'Homebrew cask mode=only requires BOOTSTRAP_BREW_CASKS; refusing to install every profile cask.'
    BOOTSTRAP_FAILURES=$((BOOTSTRAP_FAILURES + 1))
    return 1
  fi
  [[ -z $selected_tokens ]] && return 0
  [[ $cask_mode == skip || $cask_mode == only ]] || {
    logg -w "Unknown Homebrew cask mode '$cask_mode'; expected all, skip, or only. Installing all casks."
    return 0
  }

  for token in $(printf '%s' "$selected_tokens" | tr ',' ' '); do
    selected_name=''
    if [[ $token =~ ^[0-9]+$ ]]; then
      idx=$((10#$token))
      if ((idx >= 1 && idx <= ${#casks[@]})); then
        selected_name="${casks[$((idx - 1))]}"
      fi
    else
      for cask in "${casks[@]}"; do
        [[ $token == "$cask" ]] && selected_name="$cask" && break
      done
    fi

    if [[ -n $selected_name ]]; then
      keep_names="${keep_names}${keep_names:+ }$selected_name"
      matched=$((matched + 1))
    else
      logg -w "Ignoring unknown cask selection: $token"
    fi
  done

  if ((matched == 0)); then
    if [[ $cask_mode == only ]]; then
      logg -e 'No valid casks were selected in Homebrew cask mode=only; refusing to install the full cask inventory.'
      BOOTSTRAP_FAILURES=$((BOOTSTRAP_FAILURES + 1))
      return 1
    fi
    return 0
  fi

  if [[ $cask_mode == skip ]]; then
    skip_names="$keep_names"
  else
    for cask in "${casks[@]}"; do
      [[ " $keep_names " == *" $cask "* ]] && continue
      skip_names="${skip_names}${skip_names:+ }$cask"
      skipped=$((skipped + 1))
    done
  fi

  [[ $cask_mode == skip ]] && skipped=$matched
  ((skipped)) || return 0

  BREWFILE_SELECTED_TEMP="$(mktemp)" || return 1
  awk -v skip="$skip_names" '
    BEGIN {
      n = split(skip, selected, " ")
      for (i = 1; i <= n; i++) skipped[selected[i]] = 1
    }
    {
      name = $0
      if (name ~ /^[[:space:]]*cask[[:space:]]+"/) {
        sub(/^[[:space:]]*cask[[:space:]]+"/, "", name)
        sub(/".*/, "", name)
        if (name in skipped) next
      }
      print
    }
  ' "$BREWFILE_INSTALL_PATH" >"$BREWFILE_SELECTED_TEMP" || return 1

  BREWFILE_INSTALL_PATH="$BREWFILE_SELECTED_TEMP"
  if [[ $cask_mode == only ]]; then
    logg -i "Installing only selected cask(s): $keep_names"
  fi
  logg -i "Skipping $skipped cask(s): $skip_names"
}

setup_package_manager() {
  notify -s 'Ensuring Homebrew is available'
  local brew_cmd
  brew_cmd="$(command -v brew 2>/dev/null)"
  if [[ -z $brew_cmd ]]; then
    brew_cmd='/opt/homebrew/bin/brew'
    [[ $(uname -m) == x86_64 ]] && brew_cmd=/usr/local/bin/brew
  fi

  if [[ ! -x $brew_cmd ]]; then
    notify -s 'Installing Homebrew'
    # shellcheck disable=SC2016
    run_retry "${BOOTSTRAP_RETRY_ATTEMPTS:-3}" "${BOOTSTRAP_RETRY_DELAY:-3}" \
      'NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"' || return 1
  fi
  ((DRY_RUN)) && return 0
  if [[ ! -x $brew_cmd ]]; then
    logg -e 'Homebrew failed to install - see https://brew.sh/'
    return 1
  fi
  eval "$("$brew_cmd" shellenv)"
  command -v brew &>/dev/null || {
    logg -e 'Homebrew is installed but unavailable in the current bootstrap PATH.'
    return 1
  }
}

install_package_sets() {
  if confirm_config BOOTSTRAP_INSTALL_PACKAGES 'Install packages & apps from Brewfile' 'Y'; then
    local brewfile brewfile_input='' assembled_brewfile='' status=0
    local BREWFILE_INSTALL_PATH='' BREWFILE_SOURCE_TEMP='' BREWFILE_SELECTED_TEMP=''
    brewfile="$(prepare_brew_profile_file)" || return 1
    [[ -n ${BOOTSTRAP_BREWFILE:-} ]] || assembled_brewfile="$brewfile"
    if bootstrap_config_bool BOOTSTRAP_INTERACTIVE 0; then
      read -rp ">>> Enter Brewfile path or URL (<Enter> to use $brewfile): " brewfile_input
      brewfile="${brewfile_input:-$brewfile}"
    fi
    brewfile="${brewfile/#\~/$HOME}"
    logg -i "Using Brewfile: $brewfile"
    if [[ ! $brewfile =~ ^https?:// && ! -f $brewfile ]]; then
      logg -e "Invalid Brewfile path: $brewfile"
      status=1
    elif prepare_brewfile_install_file "$brewfile"; then
      if [[ $BREWFILE_INSTALL_PATH =~ ^https?:// ]]; then
        run "curl -fsSL \"$brewfile\" | brew bundle --file=-" || status=1
      else
        run "brew bundle --file=\"$BREWFILE_INSTALL_PATH\"" || status=1
      fi
    else
      status=1
    fi
    [[ -z ${BREWFILE_SOURCE_TEMP:-} ]] || rm -f "$BREWFILE_SOURCE_TEMP"
    [[ -z ${BREWFILE_SELECTED_TEMP:-} ]] || rm -f "$BREWFILE_SELECTED_TEMP"
    [[ -z $assembled_brewfile ]] || rm -f "$assembled_brewfile"
    ((status == 0)) || return 1
  fi

  if confirm_config BOOTSTRAP_BREW_REFRESH_SNAPSHOT 'Refresh Brewfile snapshot' 'N'; then
    notify -s 'Refresh Brewfile snapshot'
    local snapshot_file="$XDG_STATE_HOME/homebrew/Brewfile.snapshot"
    run "mkdir -p \"$(dirname "$snapshot_file")\""
    run "brew bundle dump --force --file=\"$snapshot_file\""
  fi

  if confirm_config BOOTSTRAP_BREW_CLEANUP "Run brew cleanup & doctor" 'N'; then
    notify -s 'Running brew maintenance'
    run 'brew cleanup'
    run 'brew doctor'
  fi

  if confirm_config BOOTSTRAP_BREW_UPGRADE "Update brew formulae & casks" 'N'; then
    notify -s 'Updating Homebrew packages'
    run 'brew upgrade --formula -y'
    run 'brew upgrade --cask --greedy -y'
  fi
}

install_fzf() {
  notify -s 'Installing fzf'
  # The core Brewfile normally installed it; also support --only fzf.
  local brew_prefix
  if brew_prefix=$(brew --prefix 2>/dev/null) && [[ -x $brew_prefix/opt/fzf/bin/fzf ]]; then
    [[ $brew_prefix/bin/fzf -ef $brew_prefix/opt/fzf/bin/fzf ]] || run 'brew link fzf'
  else
    run 'brew install fzf'
  fi
}
