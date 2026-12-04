# The line editor side: Tab asks, the answer shows in grey under the line, Ctrl+Enter confirms it.
# The typed line is changed only by the confirm widget.

# idle | asking | preview | message
# With a preview, _zac_verdict says what confirming does: run it, accept it into the line, or hold it.
typeset -g _zac_state=idle
# The line the state belongs to; any other line content ends the state.
typeset -g _zac_line= _zac_shown= _zac_draft= _zac_request= _zac_suggestion= _zac_verdict= _zac_hold_reason= _zac_message=
typeset -g _zac_fd= _zac_pid= _zac_request_id=
# When the preview came up. A confirm key pressed sooner than ZAC_MIN_PREVIEW_MS after that is ignored: the
# user was pressing it for the line as it was, and has not seen the suggestion.
typeset -gF _zac_preview_at=0
typeset -ga _zac_rejected=()
# Placeholders of a held suggestion now in the line, and the one selected for typing over.
typeset -ga _zac_placeholders=()
typeset -g _zac_selected=
typeset -gi _zac_selected_at=-1
typeset -gA _zac_original=()

_zac_marker() {
  emulate -L zsh
  setopt extendedglob
  if [[ ${LC_ALL:-${LC_CTYPE:-${LANG-}}} == *(#i)UTF-8* ]]; then REPLY=$1; else REPLY=$2; fi
}

# Draws the current state after the line. POSTDISPLAY is left alone unless this plugin has text there.
_zac_draw() {
  emulate -L zsh
  setopt extendedglob
  local text= tail= style=${ZAC_HIGHLIGHT_STYLE:-${ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE:-fg=8}}
  local -i width=$(( ${COLUMNS:-80} - 3 ))
  # The key that confirms ends the preview, in brackets. On a line that is only a request Ctrl+Enter works in every
  # terminal, because it arrives either as itself or as Enter. Beside a draft only Ctrl+J is sure to arrive.
  local hint=${ZAC_CONFIRM_HINT-Ctrl + J}
  [[ -n $hint ]] && _zac_enter_confirms && hint='Ctrl + Enter'
  case $_zac_state in
    (asking) _zac_marker '…' '...'; text="$REPLY asking" ;;
    (preview)
      _zac_marker '⤷' '>'
      text="$REPLY $_zac_suggestion"
      if [[ $_zac_verdict == (run|accept) ]]; then
        tail=${hint:+   [$hint]}
      elif [[ $_zac_hold_reason == 'has a placeholder to fill in' ]]; then
        # Confirming puts it in the line with the first placeholder selected; a short hint leaves room for the command.
        tail="   ${hint:+[$hint to fill in]}"
        [[ -z $hint ]] && tail="   has a placeholder to fill in"
      else
        tail="   ${hint:+[$hint to edit]  }will not run: $_zac_hold_reason"
      fi
      ;;
    (message) _zac_marker '✗' 'x'; text="$REPLY $_zac_message" ;;
  esac
  region_highlight=(${region_highlight:#*memo=zsh-ai-autocomplete(|-selected)})
  if [[ -n $_zac_selected ]]; then
    region_highlight+=("$_zac_selected_at $(( _zac_selected_at + $#_zac_selected )) standout memo=zsh-ai-autocomplete-selected")
  fi
  if [[ -n $text ]]; then
    text=${text//$'\n'/ }
    # A long command is cut, not what follows it. In a narrow terminal the key hint goes first and the reason
    # why a command will not run stays; the command keeps at least a few characters.
    if (( $#text + $#tail > width )); then
      _zac_marker '…' '...'
      if (( $#tail + 20 >= width )) && [[ $tail == *'will not run: '* ]]; then
        tail="   will not run: ${tail#*will not run: }"
      fi
      (( $#tail + 20 >= width )) && tail="${tail[1,width-20-$#REPLY]}$REPLY"
      text="${text[1,width-$#tail-$#REPLY]}$REPLY$tail"
    else
      text+=$tail
    fi
    POSTDISPLAY=$'\n'"  $text"
    _zac_shown=$POSTDISPLAY
    region_highlight+=("$#BUFFER $(( $#BUFFER + $#POSTDISPLAY )) $style memo=zsh-ai-autocomplete")
  elif [[ -n $_zac_shown ]]; then
    [[ $POSTDISPLAY == $_zac_shown ]] && POSTDISPLAY=
    _zac_shown=
  fi
}

# Ends a request that is still running. No `emulate` here: it would hide the MONITOR option.
_zac_cancel() {
  if [[ -n $_zac_fd ]]; then
    zle -F $_zac_fd 2>/dev/null
    builtin exec {_zac_fd}<&-
    if [[ -n $_zac_pid ]]; then
      # With job control the child is its own process group, so curl goes with it.
      if [[ -o MONITOR ]]; then kill -TERM -$_zac_pid 2>/dev/null; else kill -TERM $_zac_pid 2>/dev/null; fi
    fi
  fi
  _zac_fd= _zac_pid=
}

_zac_reset() {
  _zac_cancel
  _zac_state=idle
  _zac_line= _zac_draft= _zac_request= _zac_suggestion= _zac_verdict= _zac_hold_reason= _zac_message=
}

# line-pre-redraw: a line that changed since the request ends the state; otherwise keep the preview on screen.
_zac_sync() {
  emulate -L zsh
  if [[ -n $_zac_selected ]]; then
    local -i length=$#_zac_selected
    if (( CURSOR > _zac_selected_at )) && [[ $LASTWIDGET == (self-insert|magic-space|*paste*) \
          && ${BUFFER[CURSOR+1,CURSOR+length]} == $_zac_selected ]]; then
      # Something was typed in front of the selected placeholder: it takes the placeholder's place.
      BUFFER[CURSOR+1,CURSOR+length]=
      _zac_selected=
    elif (( CURSOR != _zac_selected_at )) || [[ ${BUFFER[CURSOR+1,CURSOR+length]} != $_zac_selected ]]; then
      _zac_selected=
    fi
    _zac_draw
    return 0
  fi
  [[ $_zac_state == idle && -z $_zac_shown ]] && [[ -z ${(M)region_highlight:#*memo=zsh-ai-autocomplete-selected} ]] && return 0
  if [[ $_zac_state != idle && $BUFFER != $_zac_line ]]; then
    [[ $_zac_state == preview ]] && _zac_log action $_zac_request_id line-changed
    _zac_reset
    _zac_rejected=()
  fi
  _zac_draw
}

_zac_line_start() {
  _zac_reset
  _zac_rejected=()
  _zac_placeholders=()
  _zac_selected=
  _zac_shown=
}

_zac_line_end() {
  # Enter with a suggestion showing: the user may have pressed Ctrl+Enter in a terminal that sends plain Enter.
  if [[ $_zac_state == preview && $BUFFER == $_zac_line ]]; then
    _zac_passed_over=$_zac_suggestion
    _zac_log action $_zac_request_id own-line
  fi
  _zac_reset
  _zac_draw
}

# _zac_start KIND DRAFT REQUEST: asks in a child process; _zac_answer runs when it has written its outcome.
_zac_start() {
  emulate -L zsh
  local kind=$1 draft=$2 request=$3
  _zac_cancel
  _zac_state=asking
  _zac_line=$BUFFER
  _zac_draft=$draft
  _zac_request=$request
  _zac_request_id=$EPOCHREALTIME.$$
  builtin exec {_zac_fd}< <(
    builtin print -r -- $sysparams[pid]
    # Nothing the child writes to stderr may land on the user's prompt.
    _zac_model_ask "$kind" "$draft" "$request" "${(@)_zac_rejected}" 2>/dev/null
  )
  builtin read _zac_pid <&$_zac_fd
  zle -F -w $_zac_fd _zac_answer
  _zac_draw
}

# Called by zle with the descriptor when the child has written, and with a second argument on error.
_zac_answer() {
  emulate -L zsh
  local fd=$1 data=
  local -a fields
  if [[ -z ${2-} || $2 == hup ]]; then
    IFS= builtin read -r -d '' -u $fd data
  fi
  zle -F $fd
  builtin exec {fd}<&-
  _zac_fd= _zac_pid=
  [[ $_zac_state == asking && $BUFFER == $_zac_line ]] || return 0
  fields=("${(@ps:\x1f:)data}")
  case ${fields[1]-} in
    (ok)
      _zac_state=preview
      _zac_preview_at=$EPOCHREALTIME
      _zac_suggestion=$fields[2]
      _zac_safety $_zac_suggestion
      _zac_verdict=$REPLY
      _zac_hold_reason=$_zac_safety_reason
      # The model's own word that a command changes something can only hold more: also a command that
      # was merely waiting for a placeholder then goes in commented out.
      if [[ ${fields[3]-} == write ]] && [[ $_zac_verdict == run || $_zac_hold_reason == 'has a placeholder to fill in' ]]; then
        _zac_verdict=hold _zac_hold_reason='the model marks it as changing something'
      fi
      # Unless the user has chosen ZAC_RUN=read-only, nothing runs on confirm: a suggestion the rules accept
      # goes into the line as an ordinary command, and the user's own Enter runs it.
      if [[ $_zac_verdict == run && ${ZAC_RUN:-never} != read-only ]]; then
        _zac_verdict=accept
      fi
      ;;
    (note|error)
      _zac_state=message
      _zac_message=${fields[2]-}
      ;;
    (*)
      _zac_state=message
      _zac_message='the request ended without an answer'
      ;;
  esac
  if [[ $_zac_state == preview ]]; then
    _zac_log verdict $_zac_request_id $_zac_verdict "$_zac_hold_reason" $_zac_suggestion
  else
    _zac_log verdict $_zac_request_id message '' $_zac_message
  fi
  _zac_draw
  zle -R
}

# Tab: on a request line, ask (again, for a different answer, when a preview is showing). Elsewhere, what Tab was.
_zac_tab() {
  emulate -L zsh
  local -a parsed
  _zac_request_parse $BUFFER
  parsed=("${(@)reply}")
  if [[ $parsed[1] == none ]]; then
    _zac_original_widget ${_zac_original[tab]:-expand-or-complete}
    return
  fi
  if [[ $_zac_state == preview && $BUFFER == $_zac_line ]]; then
    _zac_rejected+=($_zac_suggestion)
    _zac_log action $_zac_request_id ask-again
  elif [[ $BUFFER != $_zac_line ]]; then
    _zac_rejected=()
  fi
  _zac_start "${(@)parsed}"
}

# Whether Enter confirms the suggestion that is showing. It does when the line holds nothing of the user's to run:
# only a request, no draft. Most terminals send Enter for Ctrl+Enter, and Enter on such a line would run a comment.
_zac_enter_confirms() {
  [[ $_zac_state == preview && $BUFFER == $_zac_line && -z $_zac_draft && ${ZAC_ENTER:-suggestion} != line ]]
}

# Enter: confirm, on a line that is only a request with a suggestion showing. Otherwise, what Enter was.
_zac_enter() {
  if _zac_enter_confirms; then
    _zac_confirm
  else
    _zac_original_widget ${_zac_original[$KEYS]:-accept-line}
  fi
}

# Ctrl+Enter or Ctrl+J: with a preview showing, put the suggestion in the line: as it is when it only reads,
# commented out otherwise. With ZAC_RUN=read-only a suggestion that only reads is run. With no preview, move to
# the next placeholder if the line has one; otherwise what the key was before.
_zac_confirm() {
  emulate -L zsh
  setopt extendedglob
  local suggestion=$_zac_suggestion verdict=$_zac_verdict request=$_zac_request
  if [[ $_zac_state != preview || $BUFFER != $_zac_line ]]; then
    # No suggestion showing. On a line with placeholders this key moves to the next one; otherwise it is Enter.
    _zac_jump || _zac_original_widget ${_zac_original[$KEYS]:-accept-line}
    return
  fi
  (( (EPOCHREALTIME - _zac_preview_at) * 1000 < ${ZAC_MIN_PREVIEW_MS:-300} )) && return 0
  local id=$_zac_request_id reason=$_zac_hold_reason note
  _zac_reset
  _zac_rejected=()
  _zac_draw
  _zac_pair_watch "$request" $suggestion $id
  if [[ $verdict == run ]]; then
    _zac_log action $id confirm-run
    BUFFER=$suggestion
    CURSOR=$#BUFFER
    zle accept-line
  elif [[ $verdict == accept ]]; then
    _zac_log action $id confirm-accept
    BUFFER=$suggestion
    CURSOR=$#BUFFER
  else
    _zac_log action $id confirm-hold
    _zac_hold_note $suggestion $reason; note=$REPLY
    if [[ $reason == 'has a placeholder to fill in' ]] && _zac_quote_placeholders $suggestion; then
      # Read-only once filled in: the command goes in as an ordinary command, with the first placeholder selected.
      # Nothing has run. Enter runs the line as it stands; this key moves on to the next placeholder.
      BUFFER="$REPLY   # $note"
      CURSOR=0
      _zac_selected=
      _zac_jump
    else
      # Held as risky, with or without placeholders: commented out, so that a second press of Enter cannot
      # run it. The placeholders are not offered for jumping while the line is a comment.
      _zac_placeholders=()
      BUFFER="# ${suggestion//[$'\n\r']/ }   # $note"
      CURSOR=$(( 2 + $#suggestion ))
    fi
  fi
}

# _zac_quote_placeholders COMMAND: sets REPLY to the command with every bare word that holds a placeholder put in
# double quotes. To the shell an unquoted <name> is a redirection: `cat <file> notes.txt` would read from a file
# called `file` and overwrite notes.txt. Quoted, an unfilled placeholder is plain text and the command just fails.
# Fails, with REPLY empty, when a placeholder sits in a word that cannot be shown to be plain text: next to a
# partial quote or a backslash, or inside a command substitution.
_zac_quote_placeholders() {
  emulate -L zsh
  setopt extendedglob
  local word lead='[[:alnum:]_=:/.,@%+-]#'
  local -a words
  REPLY=
  _zac_split $1
  for word in $reply; do
    if [[ $word != *\<[[:alpha:]][[:alnum:]_.:-]#\>* ]]; then
      words+=($word)
    elif [[ $word != *[\'\"\`\\\$\(\)]* ]]; then
      words+=("\"$word\"")
    elif [[ $word == ${~lead}\'[^\']#\' || $word == ${~lead}\"[^\"\`\\\$]#\" ]]; then
      words+=($word)
    else
      return 1
    fi
  done
  REPLY=${(j: :)words}
}

# Sets reply to the placeholders still to fill in on this line: those a suggestion put there, or, for a line
# brought back from history, those its trailing note names.
_zac_line_placeholders() {
  emulate -L zsh
  setopt extendedglob
  local command=${BUFFER%%   \# fill in *} note name
  local -a names
  reply=()
  [[ $BUFFER == [[:space:]]#\#* ]] && return 0
  names=($_zac_placeholders)
  if (( ! $#names )) && [[ $BUFFER == *'   # fill in '* ]]; then
    note=${${BUFFER##*   \# fill in }%%;*}
    names=(${(M)${(s:, :)note}:#\<[[:alpha:]][[:alnum:]_.:-]#\>})
  fi
  for name in $names; do
    [[ $command == *$name* ]] && reply+=($name)
  done
}

# Moves to the next placeholder after the cursor, wrapping to the first, and selects it: what is typed next
# replaces it. Returns 1 when the line has none.
_zac_jump() {
  emulate -L zsh
  setopt extendedglob
  local command=${BUFFER%%   \# fill in *} rest before name first_name=
  local -a names
  local -i offset=0 start first=-1 on_selected=0
  [[ -n $_zac_selected ]] && on_selected=1
  _zac_line_placeholders
  names=($reply)
  (( $#names )) || return 1
  rest=$command
  while true; do
    before=${rest%%\<[[:alpha:]][[:alnum:]_.:-]#\>*}
    [[ $before == $rest ]] && break
    rest=${rest#$before}
    name=${(M)rest##\<[[:alpha:]][[:alnum:]_.:-]#\>}
    start=$(( offset + $#before ))
    if (( ${names[(Ie)$name]} )); then
      (( first < 0 )) && first=$start first_name=$name
      if (( start > CURSOR || ( start == CURSOR && ! on_selected ) )); then
        first=$start first_name=$name
        break
      fi
    fi
    offset=$(( start + $#name ))
    rest=${rest#$name}
  done
  (( first < 0 )) && return 1
  CURSOR=$first
  _zac_selected=$first_name
  _zac_selected_at=$first
  _zac_draw
  return 0
}

# _zac_hold_note SUGGESTION REASON: sets REPLY to the note left after a held command, saying what to do with it.
_zac_hold_note() {
  emulate -L zsh
  setopt extendedglob
  local -aU placeholders
  local rest=$1
  while [[ $rest == (#b)[^\<]#(\<[[:alpha:]][[:alnum:]_.:-]#\>)(*) ]]; do
    placeholders+=($match[1])
    rest=$match[2]
  done
  typeset -ga _zac_placeholders=($placeholders)
  if (( ! $#placeholders )); then
    REPLY="not run: $2"
  elif [[ $2 != 'has a placeholder to fill in' ]]; then
    REPLY="not run: $2; fill in ${(j:, :)placeholders}"
  elif [[ -n ${(M)placeholders:#\<(token|password|key|credentials|secret)\>} ]]; then
    REPLY="fill in ${(j:, :)placeholders}; better: use an environment variable"
  else
    REPLY="fill in ${(j:, :)placeholders}"
  fi
}

# Esc or Ctrl+G: with something showing, remove it. Otherwise, what the key was before.
_zac_dismiss() {
  emulate -L zsh
  if [[ $_zac_state == idle ]]; then
    [[ -n ${_zac_original[$KEYS]-} ]] && _zac_original_widget $_zac_original[$KEYS]
    return 0
  fi
  [[ $_zac_state == preview ]] && _zac_log action $_zac_request_id dismiss
  _zac_reset
  _zac_rejected=()
  _zac_draw
}

_zac_original_widget() {
  [[ $1 == (_zac_*|undefined-key) ]] && return 0
  zle $1
}

# Binds the default keys in the main keymap and remembers what each key did. Safe to call again.
_zac_bind() {
  emulate -L zsh
  local key widget current escape=$'\e'
  local -A wanted
  [[ -n ${ZAC_NO_DEFAULT_KEYS-} ]] && return 0
  wanted=(
    $'\t' _zac_tab
    $'\e[13;5u' _zac_confirm $'\e[27;5;13~' _zac_confirm $'\n' _zac_confirm
    $'\r' _zac_enter
    $'\C-g' _zac_dismiss
  )
  [[ -n ${ZAC_NO_ESCAPE_KEY-} ]] || wanted[$escape]=_zac_dismiss
  for key widget in ${(kv)wanted}; do
    current=${"$(bindkey -M main -- $key 2>/dev/null)"##* }
    [[ $current == $widget ]] && continue
    [[ $current == undefined-key ]] && current=
    if [[ $key == $'\t' ]]; then _zac_original[tab]=$current; else _zac_original[$key]=$current; fi
    bindkey -M main -- $key $widget
  done
}

# precmd: something that loaded later, or a switch between emacs and vi keys, may have taken Tab back.
_zac_rebind() {
  # A held suggestion sits in the line behind `#`. That is only inert while zsh reads `#` as a comment, so the
  # option is put back at every prompt in case something turned it off.
  [[ -o interactive_comments ]] || setopt interactive_comments
  [[ -n ${ZAC_NO_DEFAULT_KEYS-} ]] && return 0
  [[ "$(bindkey -M main -- $'\t' 2>/dev/null)" == *' _zac_tab' ]] || _zac_bind
}

# Hooks that feed the store.
typeset -g _zac_running= _zac_started= _zac_passed_over=
typeset -gi _zac_explained=0

_zac_preexec() {
  _zac_running=$1
  _zac_started=$EPOCHSECONDS
}

_zac_precmd() {
  local -i exit_status=$?
  emulate -L zsh
  if [[ -n $_zac_passed_over ]]; then
    if (( ! _zac_explained++ )) && [[ -n ${ZAC_CONFIRM_HINT-Ctrl + J} ]]; then
      print -P -r -- "%F{8}zsh-ai-autocomplete: Enter ran your own line, not the suggestion. Confirm a suggestion with ${ZAC_CONFIRM_HINT-Ctrl + J}; most terminals send plain Enter for Ctrl+Enter.%f"
    fi
    _zac_passed_over=
  fi
  [[ -n $_zac_running ]] || return 0
  local command=$_zac_running
  _zac_running=
  _zac_record $command $exit_status $(( EPOCHSECONDS - _zac_started )) $PWD
}
