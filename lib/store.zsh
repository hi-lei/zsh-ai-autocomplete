# What the plugin remembers: every command run, and from the ones that succeeded, templates and slot values.
# Plain tab-separated files, appended to by every shell. A trim that races with an append can lose that one line.

typeset -gi _ZAC_STORE_MAX_LINES=5000 _ZAC_STORE_KEEP_LINES=4000 _ZAC_TRIM_EVERY=200
# The log's rows are large (each holds a whole request), so it keeps fewer.
typeset -gi _ZAC_LOG_MAX_LINES=2000 _ZAC_LOG_KEEP_LINES=1500
typeset -gi _zac_recorded=0

# Sets REPLY to the data folder.
_zac_data_dir() {
  REPLY=${ZAC_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zsh-ai-autocomplete}
}

# _zac_store_append FILE FIELD...: appends one row. Tabs and newlines inside a field become spaces.
_zac_store_append() {
  emulate -L zsh
  local file=$1
  local -a fields
  shift
  fields=("${(@)@//[$'\t\n']/ }")
  _zac_store_write $file "${(pj:\t:)fields}"
}

# _zac_store_write FILE LINE: appends one line as it is.
_zac_store_write() {
  emulate -L zsh
  local file=$1 dir
  _zac_data_dir; dir=$REPLY
  # The folder and each file are created private once; after that an append costs no extra process.
  if [[ ! -e $dir/$file ]]; then
    ( umask 077; command mkdir -p -- $dir && : >> $dir/$file ) || return 1
  fi
  print -r -- $2 >> $dir/$file
}

# _zac_store_read FILE [LAST]: sets reply to the rows, optionally only the last LAST.
_zac_store_read() {
  emulate -L zsh
  local file dir
  _zac_data_dir; dir=$REPLY
  file=$dir/$1
  reply=()
  [[ -r $file ]] || return 0
  reply=("${(@f)$(<$file)}")
  (( ${2:-0} > 0 && $#reply > ${2:-0} )) && reply=("${(@)reply[-$2,-1]}")
  return 0
}

_zac_store_trim() {
  emulate -L zsh
  local file dir
  local -i max keep
  _zac_data_dir; dir=$REPLY
  for file in $dir/*.tsv(N); do
    max=$_ZAC_STORE_MAX_LINES keep=$_ZAC_STORE_KEEP_LINES
    [[ ${file:t} == log.tsv ]] && max=$_ZAC_LOG_MAX_LINES keep=$_ZAC_LOG_KEEP_LINES
    _zac_store_read ${file:t}
    (( $#reply > max )) || continue
    ( umask 077; print -rl -- "${(@)reply[-$keep,-1]}" > $file.tmp.$$ && command mv -f -- $file.tmp.$$ $file )
  done
}

# _zac_record COMMAND EXIT SECONDS FOLDER: stores one finished command. Sets _zac_last to (command exit) as stored.
# Nothing is stored for a comment, a line that starts with a space, or more than one line.
_zac_record() {
  emulate -L zsh
  setopt extendedglob
  local line=$1 command template pair now=$EPOCHSECONDS
  local -i exit_status=$2
  local -a words values others
  [[ -n $line && $line != [[:space:]]* && $line != *$'\n'* ]] || return 0
  _zac_split $line comments; words=($reply)
  [[ ${words[-1]-} == '#'* ]] && words[-1]=()
  (( $#words )) || return 0
  # Stored under the command an alias stands for, so `k get pods` and `kubectl get pods` are one tool.
  if (( ${+aliases[$words[1]]} )) && [[ ${aliases[$words[1]]%% *} != $words[1] ]]; then
    words=(${(z)aliases[$words[1]]} $words[2,-1])
  fi
  if _zac_never_record $words; then
    typeset -ga _zac_last=("$REPLY {not recorded}" $exit_status)
    return 0
  fi
  _zac_redact "${(j: :)words}"
  command=$REPLY
  typeset -ga _zac_last=("$command" $exit_status)
  _zac_store_append commands.tsv $now $exit_status ${3:-0} "${4:-$PWD}" $command
  _zac_pair_settle $command $exit_status
  if (( exit_status == 0 )) && _zac_template $command; then
    template=$REPLY
    values=($reply)
    _zac_store_append templates.tsv $now $template
    for pair in $values; do
      others=(${values:#${(b)pair}})
      _zac_store_append values.tsv $now ${pair%%=*} ${pair#*=} "${(j:,:)others}"
    done
  fi
  (( ++_zac_recorded % _ZAC_TRIM_EVERY == 0 )) && _zac_store_trim
  return 0
}

# _zac_never_record WORD...: succeeds, with the tool's name in REPLY, when the line names, anywhere, a command
# whose lines are never recorded. Anywhere, because the ways to reach a command are too many to follow: behind
# `sudo -u user`, in a pipeline or brackets, after `ssh host`, inside a quoted string given to a shell. An
# argument that merely shares the name costs one unrecorded line.
_zac_never_record() {
  emulate -L zsh
  setopt extendedglob
  local word part
  for word in "$@"; do
    for part in ${=${(Q)word}}; do
      part=${${${part##[^[:alnum:]_.\/~-]##}%%[^[:alnum:]_.-]##}:t}
      if (( ${_ZAC_NEVER_RECORD[(Ie)$part]} || ${${=ZAC_NEVER_RECORD-}[(Ie)$part]} )); then
        REPLY=$part
        return 0
      fi
    done
  done
  return 1
}

# A suggestion that was confirmed is watched until it runs: `good` when it exits 0, `bad` otherwise. After a bad one,
# the next command of the same tool that exits 0 within a few commands is stored as the working answer.
typeset -ga _zac_pending=() _zac_fixing=()
typeset -gi _ZAC_PAIR_PATIENCE=3

# _zac_pair_watch REQUEST COMMAND [ID]: called when a suggestion is confirmed. REQUEST is empty for a fix.
_zac_pair_watch() {
  emulate -L zsh
  local request command
  _zac_redact_text "$1"; request=$REPLY
  _zac_redact "$2"; command=$REPLY
  typeset -ga _zac_pending=("$request" "$command" $_ZAC_PAIR_PATIENCE "${3-}")
}

# _zac_pair_settle COMMAND EXIT: called for every recorded command.
_zac_pair_settle() {
  emulate -L zsh
  local command=$1
  local -i exit_status=$2
  if (( $#_zac_pending )); then
    if [[ $command == $_zac_pending[2] ]]; then
      [[ -n $_zac_pending[4] ]] && _zac_log ran $_zac_pending[4] $exit_status
      if [[ -z $_zac_pending[1] ]]; then
        :
      elif (( exit_status == 0 )); then
        _zac_store_append pairs.tsv $EPOCHSECONDS good $_zac_pending[1] $command
        _zac_fixing=()
      else
        _zac_store_append pairs.tsv $EPOCHSECONDS bad $_zac_pending[1] $command
        _zac_fixing=($_zac_pending[1] "${command%% *}" $_ZAC_PAIR_PATIENCE)
      fi
      _zac_pending=()
      return 0
    fi
    (( --_zac_pending[3] > 0 )) || _zac_pending=()
  fi
  if (( $#_zac_fixing )); then
    if (( exit_status == 0 )) && [[ ${command%% *} == $_zac_fixing[2] ]]; then
      _zac_store_append pairs.tsv $EPOCHSECONDS good $_zac_fixing[1] $command
      _zac_fixing=()
    elif (( --_zac_fixing[3] <= 0 )); then
      _zac_fixing=()
    fi
  fi
  return 0
}

# zac forget: deletes everything the plugin has recorded.
_zac_forget() {
  emulate -L zsh
  local dir file history=${HISTFILE:-${ZDOTDIR:-$HOME}/.zsh_history}
  local -a copies
  _zac_data_dir; dir=$REPLY
  # Everything the plugin writes there: its tables, a table half-written when a trim was interrupted, its markers.
  for file in $dir/*.tsv(N) $dir/*.tsv.tmp.*(N) $dir/history-imported(N) $dir/notice-shown(N); do
    command rm -f -- $file
  done
  typeset -ga _zac_last=() _zac_pending=() _zac_fixing=()
  _zac_user_secret_flags=()
  print -r -- "zsh-ai-autocomplete: forgot everything in $dir"
  # Copies of the history file made by `zac scan --clean-history` are the user's history, not plugin records,
  # so they are named here and left for the user to delete.
  copies=(${history:A}.before-zac-scan.*(N) $history.before-zac-scan.*(N))
  if (( $#copies )); then
    print -r -- "Copies of your history from before it was cleaned still exist, with the secrets in them:"
    print -rl -- "  ${(@u)^copies}"
  fi
}
