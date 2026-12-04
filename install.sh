#!/bin/zsh -f
# Sets zsh-ai-autocomplete up for one user: asks for the endpoint, the model and where the key comes from,
# shows the lines it will add to the zsh startup file, and adds them only after a yes.
# The key itself is never written to that file.
emulate -L zsh
setopt extendedglob err_return

local root=${0:A:h}
local begin='# >>> zsh-ai-autocomplete >>>' finish='# <<< zsh-ai-autocomplete <<<'
local keychain_service=zsh-ai-autocomplete
local zshrc=${ZDOTDIR:-$HOME}/.zshrc base_url= model= key_command= action=install history_file=
local -i history_lines=5000
local -i yes=0 check=1 import=1

usage() {
  print -r -- "Usage: install.sh [options]

Without options it asks for everything.

  --base-url URL       OpenAI-compatible endpoint, such as https://api.openai.com/v1
  --model NAME         the model to ask
  --key-command CMD    a command that prints the API key
  --zshrc FILE         the startup file to change (default: ${ZDOTDIR:-~}/.zshrc)
  --yes                do not ask before changing the file
  --no-check           do not offer a test request at the end
  --history FILE       the shell history for the security scan (default: \$HISTFILE or ~/.zsh_history)
  --no-history         do not offer the security scan
  --uninstall          remove what this script added
  -h, --help           this text"
}

while (( $# )); do
  case $1 in
    (--base-url) base_url=$2; shift ;;
    (--model) model=$2; shift ;;
    (--key-command) key_command=$2; shift ;;
    (--zshrc) zshrc=$2; shift ;;
    (--yes) yes=1 ;;
    (--no-check) check=0 ;;
    (--history) history_file=$2; shift ;;
    (--no-history) import=0 ;;
    (--uninstall) action=uninstall ;;
    (-h|--help) usage; return 0 ;;
    (*) print -u2 -r -- "install.sh: unknown option $1"; usage >&2; return 2 ;;
  esac
  shift
done

say() { print -r -- "$@" }
ask() {  # ask PROMPT [DEFAULT]: sets REPLY
  local answer
  read -r "answer?$1${2:+ [$2]}: " || answer=
  REPLY=${answer:-${2-}}
}
confirm() {  # confirm PROMPT: succeeds on yes
  (( yes )) && return 0
  local answer
  read -r "answer?$1 [y/N]: " || answer=
  [[ $answer == (#i)(y|yes) ]]
}

# Sets REPLY to the file's text without this script's block.
without_block() {
  local text= line
  local -i inside=0
  if [[ -r $zshrc ]]; then
    for line in "${(@f)$(<$zshrc)}"; do
      if [[ $line == $begin ]]; then inside=1; continue; fi
      if [[ $line == $finish ]]; then inside=0; continue; fi
      (( inside )) || text+=$line$'\n'
    done
  fi
  if (( inside )); then
    print -u2 -r -- "install.sh: $zshrc has the line '$begin' but not '$finish'."
    print -u2 -r -- "The block cannot be told from your own lines. Remove the block by hand, then run this again."
    return 1
  fi
  REPLY=${text%%$'\n'##}
  [[ -n $REPLY ]] && REPLY+=$'\n'
  return 0
}

# write_file TEXT: replaces the startup file, keeping a dated copy of the old one.
write_file() {
  # A startup file that is a symlink (stow, chezmoi, yadm) is written through to the file it points at, which
  # keeps the link. The mode of the real file is kept as well.
  local copy target=$zshrc mode=
  [[ -L $zshrc ]] && target=${zshrc:A}
  if [[ -e $target ]]; then
    mode=$(command stat -f %Lp $target 2>/dev/null || command stat -c %a $target 2>/dev/null)
    copy=$target.before-zsh-ai-autocomplete.$(date +%Y%m%d-%H%M%S).$$
    command cp -p -- $target $copy
    say "Kept a copy of the old file: $copy"
  fi
  ( umask 077; print -rn -- "$1" > $target.tmp.$$ )
  [[ -n $mode ]] && command chmod $mode $target.tmp.$$
  command mv -f -- $target.tmp.$$ $target
}

if [[ $action == uninstall ]]; then
  if [[ ! -r $zshrc ]] || ! command grep -qxF -e $begin $zshrc; then
    say "Nothing to remove: $zshrc has no zsh-ai-autocomplete block."
    return 0
  fi
  confirm "Remove the zsh-ai-autocomplete block from $zshrc?" || { say "Left unchanged."; return 0 }
  without_block || return 1
  write_file $REPLY
  say "Removed. Open a new terminal. Records stay in ${ZAC_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zsh-ai-autocomplete} until you delete that folder."
  say "A key saved in the Keychain stays until you run: security delete-generic-password -s $keychain_service"
  return 0
fi

if ! autoload -Uz is-at-least || ! is-at-least 5.9; then
  print -u2 -r -- "install.sh: zsh 5.9 or later is needed; this is $ZSH_VERSION"
  return 1
fi
if (( ! $+commands[curl] )); then print -u2 -r -- "install.sh: curl is needed"; return 1; fi
if (( ! $+commands[jq] && ! $+commands[plutil] )); then print -u2 -r -- "install.sh: jq or plutil is needed"; return 1; fi

say "zsh-ai-autocomplete setup"
say ""
if [[ -z $base_url ]]; then
  say "1. The endpoint. Any OpenAI-compatible service works."
  ask "   Base URL" https://api.openai.com/v1; base_url=$REPLY
fi
if [[ -z $model ]]; then
  say "2. The model. A small, fast one suits a command line."
  until [[ -n $model ]]; do ask "   Model name"; model=$REPLY; done
fi
if [[ -z $key_command ]]; then
  say "3. The API key. It is never written to your startup file. Where should it come from?"
  # The Keychain is offered only where its tool exists, which is macOS.
  local choice name default=2
  if (( $+commands[security] )); then
    say "   1) the macOS Keychain: you type the key once now and it is stored there"
    default=1
  fi
  say "   2) an environment variable you already set"
  say "   3) a command that prints it, such as one that reads your password manager"
  ask "   Choice" $default; choice=$REPLY
  (( $+commands[security] )) || [[ $choice != 1 ]] || choice=none
  case $choice in
    (1)
      # Read here and handed over on standard input: the prompt of `security` keeps only the first 128
      # characters of a key, and an argument would show in the process list.
      local key
      read -rs "key?   Type or paste the key. It is not shown: " || key=
      print
      if [[ -z $key || $key == *[[:space:]\'\"\\]* ]]; then
        print -u2 -r -- "install.sh: the key is empty or has a space, quote or backslash in it; use choice 2 or 3"
        return 2
      fi
      print -r -- "add-generic-password -U -s $keychain_service -a $USER -w \"$key\"" | command security -i
      key=
      key_command="security find-generic-password -s $keychain_service -w"
      ;;
    (2)
      until [[ $name == [A-Za-z_][A-Za-z0-9_]# ]]; do ask "   Variable name" OPENAI_API_KEY; name=$REPLY; done
      key_command="print -r -- \$$name"
      ;;
    (3)
      until [[ -n $key_command ]]; do ask "   Command"; key_command=$REPLY; done
      ;;
    (*) print -u2 -r -- "install.sh: choose one of the numbers listed"; return 2 ;;
  esac
fi

local block="$begin
# Added by install.sh. Run it again to change these, or with --uninstall to remove them.
ZAC_BASE_URL=${(qq)base_url}
ZAC_MODEL=${(qq)model}
ZAC_API_KEY_COMMAND=${(qq)key_command}
source ${(qq):-$root/zsh-ai-autocomplete.zsh}
$finish"

say ""
say "These lines go at the end of $zshrc:"
say ""
say "${block//(#m)(#s)|$'\n'/$MATCH    }"
say ""
confirm "Add them?" || { say "Nothing was changed."; return 0 }
without_block || return 1
[[ -n $REPLY ]] && REPLY+=$'\n'
write_file $REPLY$block$'\n'
say "Added."

if (( check )) && confirm "Send one test request now?"; then
  local file
  for file in $root/lib/json.zsh $root/lib/model.zsh; do source $file; done
  ZAC_BASE_URL=$base_url ZAC_MODEL=$model ZAC_API_KEY_COMMAND=$key_command
  ZAC_TIMEOUT=10
  if _zac_model_call 'Request: print the word ready'; then
    say "The model answered. Setup works."
  else
    say "The test request failed: $REPLY"
    say "The lines stay in $zshrc; run install.sh again to change them."
  fi
fi

# A new install knows nothing about this user. The scan reads their history once, reports any secrets in it, and
# builds the plugin's own cleaned copy; the plugin never reads the history again.
_zac_data_dir() { REPLY=${ZAC_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zsh-ai-autocomplete} }
_zac_data_dir
: ${history_file:=${HISTFILE:-${ZDOTDIR:-$HOME}/.zsh_history}}
if (( import )) && [[ -r $history_file && ! -e $REPLY/history-imported ]]; then
  say ""
  say "Security scan. It reads the last $history_lines lines of $history_file on this machine,"
  say "reports any secrets it finds there, and builds the plugin's own cleaned copy in"
  say "$REPLY. Nothing is sent anywhere, and your history file is not changed."
  if confirm "Run it now?"; then
    say ""
    # In an interactive shell started from the new startup file, so the user's aliases are known: `k get pods`
    # is then learned as kubectl.
    local -a shell_env
    [[ ${zshrc:t} == .zshrc ]] && shell_env=(ZDOTDIR=${zshrc:h})
    env $shell_env zsh -i -c "zac scan --history ${(qq)history_file} --lines $history_lines --yes" 2>/dev/null </dev/null \
      | command grep -v '^zsh-ai-autocomplete: run zac scan once' \
      || say "The scan could not run; run zac scan in a new terminal."
  else
    say "Skipped. Run zac scan in a terminal when you want it."
  fi
fi

say ""
say "Open a new terminal, then:"
say "  type   # list files changed today"
say "  press  Tab      to see a suggestion in grey"
say "  press  Ctrl+Enter   to put it in your line (a command that changes something arrives commented out)"
say "  press  Enter        to run it"
