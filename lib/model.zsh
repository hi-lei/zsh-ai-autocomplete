# Asks the model. Everything here runs in the child process that a request starts, so it may take its time.

typeset -g _ZAC_FIELD=$'\x1f'

typeset -g _ZAC_SYSTEM_PROMPT='You turn a request into one shell command for zsh on macOS.
Reply with one JSON object and nothing else: {"command": "...", "risk": "read" or "write", "note": "..."}

Rules:
- command is a single line that can be pasted into a terminal. No explanation and no markdown.
- Give the shortest command that does what was asked. No pipes, filters, sorting or flags the request did not ask for.
- When a draft is given, keep it as the start of the command where that makes sense.
- Use names (contexts, namespaces, hosts, services, branches) only from the request or from the lists you are given. When a name the command needs is not known, write a placeholder in angle brackets named after its slot, such as <k8s.namespace> or <ssh.host>. Never invent a name.
- Where the command needs a password, token or key, write a placeholder: <password>, <token> or <key>. Never write a real or invented secret, and keep a placeholder that appears in the command shapes you are given.
- Write a name out. Never look one up inside the command: no $(...), no backticks, no grep over a list of names.
- When the request names a cluster, region or environment and a list of Kubernetes contexts is given, select it with --context and one name from that list: the first in the list that fits the request.
- For kubectl and helm, put --context and -n first, then the verb, and write resource kinds in full: kubectl --context NAME -n NAMESPACE get pods.
- Where the command shapes this user runs show another habit for the same thing, follow that habit.
- risk is "write" when the command changes, deletes, restarts, sends or installs anything; otherwise "read".
- When asked to fix a failed command, reply with the corrected command.
- A request for a sample, an example or a template, or one that leaves details out, still gets a command: write the usual form and put a placeholder where each missing detail goes, such as <url>, <json-body>, <host>, <file>. Do not refuse because details are missing. Use a placeholder only for what the request does not say; what it does say, write out.
- The last commands are there to show what the user is doing. Do not copy file or folder names from them unless the request refers to them.
- Only when the request does not ask for a command at all, set command to "" and give the reason in note in at most twelve words. Otherwise note is "".'

# Sets REPLY to the API key, from ZAC_API_KEY or the output of ZAC_API_KEY_COMMAND.
_zac_model_key() {
  emulate -L zsh
  REPLY=${ZAC_API_KEY-}
  if [[ -z $REPLY && -n ${ZAC_API_KEY_COMMAND-} ]]; then
    REPLY=$(eval $ZAC_API_KEY_COMMAND 2>/dev/null)
    REPLY=${REPLY//[[:space:]]/}
  fi
  [[ -n $REPLY ]]
}

# _zac_model_call USER_TEXT: sets REPLY to the model's text. On failure returns 1 with REPLY set to the reason.
_zac_model_call() {
  emulate -L zsh
  local user=$1 key body response http_status url model=${ZAC_MODEL-} system
  local -i timeout_s=${ZAC_TIMEOUT:-6} curl_status
  url=${${ZAC_BASE_URL:-https://api.openai.com/v1}%/}/chat/completions
  if [[ -z $model ]]; then REPLY='set ZAC_MODEL to the model to ask'; return 1; fi
  if ! _zac_model_key; then
    REPLY='no API key: set ZAC_API_KEY or ZAC_API_KEY_COMMAND'; return 1
  fi
  key=$REPLY
  _zac_json_string $_ZAC_SYSTEM_PROMPT; system=$REPLY
  _zac_json_string $user; user=$REPLY
  _zac_json_string $model; model=$REPLY
  body="{\"model\":$model,\"temperature\":0,\"max_tokens\":300,\"messages\":[{\"role\":\"system\",\"content\":$system},{\"role\":\"user\",\"content\":$user}]}"
  # The key goes through a file descriptor, never the argument list, where other processes could read it.
  # -q first: a personal curlrc must not add options to this request.
  response=$(print -r -- $body | command ${ZAC_CURL:-curl} -q -sS --max-time $timeout_s \
    -H 'Content-Type: application/json' -H @<(print -r -- "Authorization: Bearer $key") \
    --data-binary @- -w '\n%{http_code}' -- $url 2>/dev/null)
  curl_status=$?
  if (( curl_status == 28 )); then REPLY="no answer within $timeout_s s"; return 1; fi
  # The host only: an endpoint written as https://user:password@host must not show its credentials.
  if (( curl_status )); then REPLY="could not reach ${${${url#*://}%%/*}##*@} (curl exit $curl_status)"; return 1; fi
  http_status=${response##*$'\n'}
  response=${response%$'\n'*}
  if [[ $http_status != 200 ]]; then
    _zac_json_get $response error message || REPLY=
    REPLY="the model service answered $http_status${REPLY:+: ${REPLY[1,120]}}"
    return 1
  fi
  _zac_json_get $response choices 0 message content && return 0
  REPLY='the model service sent an answer this plugin cannot read'
  return 1
}

# _zac_model_user_text KIND DRAFT REQUEST [REJECTED...]: sets REPLY to everything about this user and request that
# is sent to the model. With ZAC_SEND=request nothing recorded or read from the machine is included.
_zac_model_user_text() {
  emulate -L zsh
  local kind=$1 draft=$2 request=$3 user rejected
  local -i minimal=0
  shift 3
  [[ ${ZAC_SEND:-all} == request ]] && minimal=1
  (( minimal )) || user="Folder: ${PWD:t}"$'\n\n'
  if [[ $kind == fix ]]; then
    (( minimal )) || { _zac_context "$_zac_last[1]" ''; user+=$REPLY }
    user+="The last command failed."$'\n'"Command: $_zac_last[1]"$'\n'"Exit status: $_zac_last[2]"$'\n'
  else
    (( minimal )) || { _zac_context "$draft" "$request"; user+=$REPLY }
    [[ -n $draft ]] && { _zac_redact $draft; user+="Draft: $REPLY"$'\n' }
    _zac_redact_text $request
    user+="Request: $REPLY"$'\n'
  fi
  if (( $# )); then
    user+=$'\n'"Do not answer with any of these again:"$'\n'
    for rejected in "$@"; do user+="- $rejected"$'\n'; done
  fi
  REPLY=$user
}

# _zac_model_ask KIND DRAFT REQUEST [REJECTED...]: prints the outcome as fields joined by _ZAC_FIELD:
#   ok COMMAND RISK   |   note TEXT   |   error TEXT
_zac_model_ask() {
  emulate -L zsh
  setopt extendedglob
  local kind=$1 content command risk note sent answer id=${_zac_request_id:-$EPOCHREALTIME.$$} model=${ZAC_MODEL-}
  local -F started=$EPOCHREALTIME
  local -i elapsed_ms
  if [[ $kind == fix ]]; then
    if (( ${#_zac_last} < 2 )) || [[ $_zac_last[2] == 0 ]]; then
      print -rn -- "note${_ZAC_FIELD}the last command did not fail"; return 0
    fi
    if [[ ${ZAC_SEND:-all} == request ]]; then
      print -rn -- "note${_ZAC_FIELD}a fix needs your last command, which ZAC_SEND=request does not send"; return 0
    fi
    if [[ $_zac_last[2] == 127 ]] && _zac_fix_not_found $_zac_last[1]; then
      answer=$REPLY
      _zac_log request $id $kind - 0 local '' $answer
      print -rn -- "ok${_ZAC_FIELD}$answer${_ZAC_FIELD}unknown"; return 0
    fi
  fi
  _zac_model_user_text "$@"
  sent=$REPLY
  # The answer is kept in its own variable: logging uses REPLY for itself.
  if ! _zac_model_call $sent; then
    answer=$REPLY
    elapsed_ms=$(( (EPOCHREALTIME - started) * 1000 ))
    _zac_log request $id $kind "$model" $elapsed_ms error $sent $answer
    print -rn -- "error${_ZAC_FIELD}$answer"; return 0
  fi
  answer=$REPLY
  elapsed_ms=$(( (EPOCHREALTIME - started) * 1000 ))
  _zac_log request $id $kind "$model" $elapsed_ms ok $sent $answer
  content=${${answer##[[:space:]]#(\`\`\`(json|)|)[[:space:]]#}%%[[:space:]]#(\`\`\`|)[[:space:]]#}
  if ! _zac_json_get $content command; then
    if _zac_json_get $content note && [[ -n $REPLY ]]; then
      print -rn -- "note${_ZAC_FIELD}$REPLY"
    else
      print -rn -- "error${_ZAC_FIELD}the model's answer was not a command"
    fi
    return 0
  fi
  # Only the command itself is kept. A comment after it could hide a placeholder or push the real command
  # out of the preview.
  command=${${REPLY##[[:space:]]##}%%[[:space:]]##}
  # What goes into the user's line must be one visible line. A line break inside quotes would leave a commented
  # line with an uncommented second line; control and direction characters can make a line read differently
  # from what it runs.
  if [[ $command == *[$'\n\r']* ]]; then
    print -rn -- "error${_ZAC_FIELD}the model answered with more than one line"; return 0
  elif [[ $command == *[$'\x01'-$'\x08'$'\x0b'-$'\x1f'$'\x7f']* ]]; then
    print -rn -- "error${_ZAC_FIELD}the model answered with control characters"; return 0
  elif _zac_has_hidden_characters $command; then
    print -rn -- "error${_ZAC_FIELD}the model answered with hidden characters"; return 0
  fi
  command=${command//$'\t'/ }
  _zac_split "$command" comments
  [[ ${reply[-1]-} == '#'* && $#reply -gt 1 ]] && reply[-1]=()
  command=${(j: :)reply}
  _zac_json_get $content risk || REPLY=unknown
  risk=$REPLY
  if [[ -z $command ]]; then
    _zac_json_get $content note || REPLY=
    print -rn -- "note${_ZAC_FIELD}${REPLY:-the model has no command for this}"
    return 0
  fi
  print -rn -- "ok${_ZAC_FIELD}$command${_ZAC_FIELD}$risk"
}

# zac show LINE: prints exactly what pressing Tab on that line would send about you, and sends nothing.
_zac_show() {
  emulate -L zsh
  setopt extendedglob
  local -a parsed
  _zac_request_parse "$*"
  parsed=("${(@)reply}")
  if [[ $parsed[1] == none ]]; then
    print -u2 -r -- "zac show: not a request line. Example: zac show '# pods in prod'"
    return 1
  fi
  if [[ $parsed[1] == fix && ${ZAC_SEND:-all} == request ]]; then
    print -r -- "Nothing would be sent: a fix needs your last command, which ZAC_SEND=request does not send."
    return 0
  fi
  _zac_model_user_text "${(@)parsed}"
  local endpoint=${${ZAC_BASE_URL:-https://api.openai.com/v1}%/}/chat/completions
  print -r -- "To: ${endpoint/(#b)(:\/\/)[^\/@]##@/${match[1]}}  model: ${ZAC_MODEL:-(not set)}"
  print -r -- "Besides the fixed instructions, this text would be sent:"
  print -r -- "----"
  print -rn -- $REPLY
  print -r -- "----"
}

# _zac_has_hidden_characters TEXT: succeeds when the text holds characters that do not show, or that change the
# order in which text shows: zero-width and direction marks. Outside a UTF-8 locale those cannot be told apart
# from other bytes, so there any non-ASCII byte counts.
_zac_has_hidden_characters() {
  emulate -L zsh
  setopt extendedglob
  if [[ ${LC_ALL:-${LC_CTYPE:-${LANG-}}} == *(#i)UTF-8* ]]; then
    [[ $1 == *[$'\u200b'-$'\u200f'$'\u202a'-$'\u202e'$'\u2066'-$'\u2069'$'\ufeff']* ]]
  else
    local LC_ALL=C
    [[ $1 == *[$'\x80'-$'\xff']* ]]
  fi
}

# _zac_fix_not_found COMMAND: for a mistyped command name, sets REPLY to the command with the nearest real name.
# Near means one letter added, dropped or changed, or two neighbours swapped.
_zac_fix_not_found() {
  emulate -L zsh
  local line=$1 name candidate head tail a b
  local -a names found
  local -i i
  name=${line%% *}
  (( $#name >= 2 )) || return 1
  names=(${(k)commands} ${(k)aliases} ${(k)builtins} ${(k)functions:#_*})
  for candidate in $names; do
    (( $#candidate >= $#name - 1 && $#candidate <= $#name + 1 )) || continue
    [[ $candidate == $name ]] && return 1
    for (( i = 1; i <= $#name && i <= $#candidate; i++ )); do
      [[ $name[i] == $candidate[i] ]] || break
    done
    a=${name[i,-1]} b=${candidate[i,-1]}
    while [[ -n $a && -n $b && $a[-1] == $b[-1] ]]; do a=${a[1,-2]} b=${b[1,-2]}; done
    if (( $#a <= 1 && $#b <= 1 )) || [[ $#a == 2 && $#b == 2 && $a == $b[2]$b[1] ]]; then
      found+=($candidate)
    fi
  done
  (( $#found )) || return 1
  found=(${(o)found})
  REPLY=$found[1]${line#$name}
}
