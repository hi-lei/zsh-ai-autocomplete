# A local record of every request: what was sent, what came back, what was shown and what the user did.
# It holds only what already left the machine, never the API key. ZAC_LOG=0 turns it off.
#
# One row per event in log.tsv: time, type, request id, then fields by type:
#   request  kind model milliseconds outcome sent answer      (outcome: ok | note | error | local)
#   verdict  shown reason suggestion                           (shown: run | accept | hold | message)
#   action   what                                              (confirm-run | confirm-accept | confirm-hold | dismiss |
#                                                               ask-again |
#                                                               line-changed | own-line)
#   ran      exit-status

# _zac_log TYPE ID FIELD...: appends one row. Tabs, newlines and backslashes inside a field are escaped.
_zac_log() {
  emulate -L zsh
  [[ ${ZAC_LOG-1} == 0 ]] && return 0
  # REPLY is the caller's result variable everywhere in this plugin; logging must not disturb it.
  local field REPLY
  local -a fields
  for field in $EPOCHSECONDS "$@"; do
    field=${field//\\/\\\\}
    field=${field//$'\t'/\\t}
    field=${field//$'\n'/\\n}
    fields+=("$field")
  done
  _zac_store_write log.tsv "${(pj:\t:)fields}"
}

# zac log [COUNT]: prints the last COUNT requests (default 5) with everything recorded about each.
_zac_log_show() {
  emulate -L zsh
  local row id
  local -a rows fields ids
  local -A text
  local -i count=${1:-5}
  _zac_store_read log.tsv; rows=($reply)
  if (( ! $#rows )); then print -r -- "zsh-ai-autocomplete: no requests logged yet"; return 0; fi
  for row in $rows; do
    fields=("${(@ps:\t:)row}")
    id=$fields[3]
    (( ${ids[(Ie)$id]} )) || ids+=($id)
    case $fields[2] in
      (request)
        text[$id]+="$(strftime '%Y-%m-%d %H:%M:%S' $fields[1])  $fields[4]  model $fields[5]  $fields[6] ms  $fields[7]"$'\n'
        text[$id]+="  sent:"$'\n'"    ${${(g::)fields[8]}//$'\n'/$'\n'    }"$'\n'
        text[$id]+="  answer: ${(g::)fields[9]-}"$'\n'
        ;;
      (verdict) text[$id]+="  shown: $fields[4]${fields[5]:+ ($fields[5])}${fields[6]:+: ${(g::)fields[6]}}"$'\n' ;;
      (action) text[$id]+="  you: $fields[4]"$'\n' ;;
      (ran) text[$id]+="  ran: exit $fields[4]"$'\n' ;;
    esac
  done
  (( count > $#ids )) && count=$#ids
  # (V) shows control characters as ^[ and the like: an answer must not be able to drive the terminal from here.
  for id in ${ids[-count,-1]}; do
    for row in "${(@f)text[$id]}"; do print -r -- ${(V)row}; done
    print
  done
}
