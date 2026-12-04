# The security scan. It reads the shell history once, on this machine, reports where secrets sit in it, and builds
# the plugin's own cleaned copy. After it the plugin never reads the history again; nothing here is sent anywhere.

typeset -gA _ZAC_SCAN_KINDS=(
  flag 'password or token given to a flag'
  name 'secret-named flag, variable or setting'
  header 'token in a header'
  url 'credentials in a URL'
  export-secret 'secret in an export'
  shape 'word shaped like a key'
)

# _zac_history_lines COUNT [FILE]: sets reply to the last COUNT history lines, from FILE or from this shell.
_zac_history_lines() {
  emulate -L zsh
  local -i count=$1
  if [[ -n ${2-} ]]; then
    [[ -r $2 ]] || return 1
    # A subshell with its own history stack, so this shell's history is not touched.
    reply=("${(@f)$(fc -p $2 $count 0 2>/dev/null; fc -ln 1 2>/dev/null)}")
  else
    reply=("${(@f)$(fc -ln -$count 2>/dev/null)}")
  fi
  # fc prints a command of several lines with \n in it; those are left out like any multi-line command.
  reply=(${reply:#*\\n*})
}

# zac scan [--history FILE] [--lines COUNT] [--yes] [--clean-history replace|delete]
_zac_scan() {
  emulate -L zsh
  setopt extendedglob
  local file=${HISTFILE:-${ZDOTDIR:-$HOME}/.zsh_history} clean= line kind tool where entry place answer dir sample
  local -i count=5000 yes=0 affected=0 skipped=0
  local -a lines places saved_pending saved_fixing saved_last
  local -A found samples
  while (( $# )); do
    case $1 in
      (--history) file=$2; shift ;;
      (--lines) count=$2; shift ;;
      (--yes) yes=1 ;;
      (--clean-history) clean=$2; shift ;;
      (*) print -u2 -r -- "usage: zac scan [--history FILE] [--lines COUNT] [--yes] [--clean-history replace|delete]"; return 2 ;;
    esac
    shift
  done
  if [[ -n $clean ]]; then
    _zac_scan_clean_history $file $clean $yes
    return
  fi
  if ! _zac_history_lines $count $file; then
    print -u2 -r -- "zac scan: cannot read $file"
    return 1
  fi
  lines=($reply)

  for line in $lines; do
    if [[ $line == [[:space:]]* ]]; then (( skipped++ )); continue; fi
    _zac_redact $line
    sample=$REPLY
    (( ${#${_zac_redact_found:#export *}} )) && (( affected++ ))
    for entry in $_zac_redact_found; do
      kind=${entry%% *} tool=${${entry#* }%% *} where=${entry##* }
      [[ $kind == export ]] && continue
      found[$kind]=$(( ${found[$kind]:-0} + 1 ))
      : ${samples[$kind]:=$sample}
      # A key-shaped word after a flag: that flag carries secrets for this tool, whatever the next value looks like.
      [[ $kind == shape && $where == -* ]] && places+=("$tool"$'\t'"$where"$'\t'"<secret>")
    done
  done
  places=(${(u)places})

  print -r -- "zac scan: $#lines history lines checked on this machine. Nothing was sent anywhere."
  print -r -- ""
  if (( ! affected )); then
    print -r -- "No secrets found."
  else
    print -r -- "$affected lines hold what looks like a secret:"
    for kind in flag name header url export-secret shape; do
      (( ${found[$kind]:-0} )) || continue
      sample=$samples[$kind]
      (( $#sample > 90 )) && sample="${sample[1,89]}…"
      print -r -- "  ${(l:5:)found[$kind]}  ${(r:40:)_ZAC_SCAN_KINDS[$kind]}  $sample"
    done
    print -r -- ""
    print -r -- "The plugin never stores or sends these values: each is replaced by a placeholder such as <token>."
    print -r -- "They are still in $file. To replace or remove them there, run:"
    print -r -- "  zac scan --clean-history replace      (or: delete)"
    print -r -- "A key that has been in a history file should be considered exposed; replace important ones."
  fi
  if (( $#places )); then
    print -r -- ""
    print -r -- "Flags that carried a secret in your history, masked from now on whatever the value looks like:"
    for place in $places; do print -r -- "  ${${place%$'\t'*}//$'\t'/ }"; done
  fi

  if (( ! yes )); then
    print -r -- ""
    read -r "answer?Build the plugin's own cleaned copy from these lines? [y/N]: " || answer=
    [[ $answer == (#i)(y|yes) ]] || { print -r -- "Nothing was stored."; return 0 }
  fi
  _zac_secret_flags_load
  for place in $places; do
    line=${${place%$'\t'*}//$'\t'/ }
    (( ${+_zac_user_secret_flags[$line]} )) || _zac_store_write secret-flags.tsv $place
  done
  _zac_secret_flags_load
  saved_pending=($_zac_pending) saved_fixing=($_zac_fixing) saved_last=(${_zac_last-})
  _zac_pending=() _zac_fixing=()
  for line in $lines; do _zac_record $line 0 0 ''; done
  _zac_pending=($saved_pending) _zac_fixing=($saved_fixing) _zac_last=($saved_last)
  _zac_store_trim
  _zac_data_dir; dir=$REPLY
  [[ -d $dir ]] || ( umask 077; command mkdir -p -- $dir )
  ( umask 077; : > $dir/history-imported )
  print -r -- ""
  print -r -- "Done. The cleaned copy is in $dir; the plugin now works from it and from what you run."
}

# _zac_scan_clean_history FILE replace|delete YES: rewrites the history file itself, with secrets replaced by
# placeholders or their lines removed. Works on the raw file so timestamps stay; a line that is part of a
# multi-line command, or holds non-ASCII bytes (which zsh stores encoded), is left as it is.
_zac_scan_clean_history() {
  emulate -L zsh
  setopt extendedglob
  local file=$1 mode=$2 raw prefix command answer copy
  local -i yes=$3 changed=0 left=0 continued=0
  local LC_ALL=C
  local -a rows out
  if [[ $mode != (replace|delete) ]]; then
    print -u2 -r -- "zac scan: --clean-history takes replace or delete"; return 2
  fi
  [[ -r $file && -w $file ]] || { print -u2 -r -- "zac scan: cannot read and write $file"; return 1 }
  rows=("${(@f)$(<$file)}")
  for raw in $rows; do
    prefix= command=$raw
    if [[ $raw == (#b)(': '[0-9]##':'[0-9]##';')(*) ]]; then prefix=$match[1] command=$match[2]; fi
    if (( continued )) || [[ $raw == *\\ ]]; then
      [[ $raw == *\\ ]] && continued=1 || continued=0
      out+=("$raw"); continue
    fi
    if [[ $command == *[$'\x80'-$'\xff']* ]]; then
      out+=("$raw"); (( left++ )); continue
    fi
    _zac_redact $command
    if (( ! ${#${_zac_redact_found:#export *}} )); then
      out+=("$raw"); continue
    fi
    (( changed++ ))
    [[ $mode == replace ]] && out+=("$prefix$REPLY")
  done
  if (( ! changed )); then
    print -r -- "zac scan: no secrets found in $file; it was not changed."
    return 0
  fi
  print -r -- "zac scan: $changed lines in $file hold a secret."
  [[ $mode == replace ]] && print -r -- "Each secret will be replaced by a placeholder; the commands stay."
  [[ $mode == delete ]] && print -r -- "Those lines will be removed."
  (( left )) && print -r -- "$left lines with non-ASCII text were not checked."
  print -r -- "Close your other terminals first: a shell that is still open can write the old lines back."
  if (( ! yes )); then
    read -r "answer?Change $file? A copy of the old file is kept. [y/N]: " || answer=
    [[ $answer == (#i)(y|yes) ]] || { print -r -- "Left unchanged."; return 0 }
  fi
  # A history file that is a symlink is written through to the file it points at, which keeps the link.
  [[ -L $file ]] && file=${file:A}
  copy=$file.before-zac-scan.$(date +%Y%m%d-%H%M%S)
  command cp -p -- $file $copy || return 1
  command chmod 600 $copy
  ( umask 077; print -rl -- "${(@)out}" > $file.tmp.$$ ) && command mv -f -- $file.tmp.$$ $file || return 1
  print -r -- "Done. The old file is at $copy; delete it once you are sure, since it still holds the secrets."
  print -r -- "This shell and any other open one still remember the old lines; open a new terminal."
}
