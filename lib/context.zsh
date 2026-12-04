# Picks what the model is told about this user: recent commands, known values, templates, and earlier answers.
#
# Everything read from the store is text typed by the user at some point, and must stay text. Never put it inside
# an arithmetic subscript such as (( count[$key]++ )): zsh evaluates the key there, and a `$(...)` in a recorded
# command would run. Count with count[$key]=$(( ${count[$key]:-0} + 1 )), where the key is only ever a key.

typeset -ga _ZAC_STOP_WORDS=(the and for with from that this all any use using show list check get give find into not are was has have what which how run make need want please)
typeset -gi _ZAC_LINE_MAX=300
# Words that make a request about Kubernetes even when no draft says so.
typeset -ga _ZAC_K8S_WORDS=(kubectl kube k8s kubernetes pod pods namespace namespaces context contexts cluster clusters deploy deployment deployments svc service services node nodes helm ingress configmap secret secrets)
# With more contexts than this, only the ones the request names and the current one are listed.
typeset -gi _ZAC_K8S_CONTEXTS_MAX=40

# _zac_words TEXT: sets reply to its distinct lowercase words of three letters or more, without filler words.
_zac_words() {
  emulate -L zsh
  local -aU words
  words=(${(s: :)${(L)1//[^[:alnum:]]/ }})
  words=(${(M)words:#???*})
  reply=(${words:|_ZAC_STOP_WORDS})
}

# _zac_context DRAFT REQUEST: sets REPLY to the text block for the model. Empty stores give an empty block.
_zac_context() {
  emulate -L zsh
  setopt extendedglob
  local draft=$1 request=$2 row key value lower word tool block= line slot
  local -a words rows fields section parts matched keys
  local -A count seen_with hits
  local -i n

  _zac_words "$draft $request"; words=($reply)
  tool=${draft%% *}
  (( ${+aliases[$tool]} )) && tool=${aliases[$tool]%% *}

  _zac_store_read commands.tsv 5; rows=($reply)
  section=()
  for row in $rows; do
    fields=("${(@ps:\t:)row}")
    section+=("exit $fields[2]: $fields[5]")
  done
  _zac_context_section 'Last commands, oldest first' $section; block+=$REPLY

  _zac_context_kube "$tool" $words; block+=$REPLY

  # Values: those the request names, then the most used of each slot.
  _zac_store_read values.tsv; rows=($reply)
  for row in $rows; do
    fields=("${(@ps:\t:)row}")
    key="$fields[2]=$fields[3]"
    count[$key]=$(( ${count[$key]:-0} + 1 ))
    [[ -n ${fields[4]-} ]] && seen_with[$key]=$fields[4]
  done
  for key in ${(k)count}; do
    lower=${(L)key#*=}
    parts=(${(s: :)${lower//[^[:alnum:]]/ }})
    n=0
    for word in $words; do
      [[ $lower == *$word* ]] && (( n++ ))
    done
    (( n == 0 && $#parts > 0 && ${#parts:|words} == 0 )) && n=$#parts
    (( n )) && hits[$key]=$n
  done
  matched=(${(k)hits})
  matched=(${(O)matched/(#m)*/${(l:3::0:)hits[$MATCH]}${(l:6::0:)count[$MATCH]} $MATCH})
  matched=(${matched[1,12]#* })
  section=()
  for key in $matched; do
    section+=("${key%%=*}: ${key#*=}${seen_with[$key]:+ (seen with ${seen_with[$key]})}")
  done
  _zac_context_section 'Known values that match the request' $section; block+=$REPLY

  keys=(${(k)count})
  keys=(${keys:|matched})
  keys=(${(O)keys/(#m)*/${(l:6::0:)count[$MATCH]} $MATCH})
  section=()
  local -A per_slot
  for key in ${keys#* }; do
    slot=${key%%=*}
    per_slot[$slot]=$(( ${per_slot[$slot]:-0} + 1 ))
    (( ${per_slot[$slot]} <= 3 )) || continue
    section+=("${key%%=*}: ${key#*=}")
  done
  _zac_context_section 'Other values used most' $section[1,24]; block+=$REPLY

  # Templates: same tool as the draft, or mentioning a request word or a matched slot.
  _zac_store_read templates.tsv; rows=($reply)
  count=()
  for row in $rows; do
    key=${row#*$'\t'}
    count[$key]=$(( ${count[$key]:-0} + 1 ))
  done
  local -a slots; slots=(${(u)matched%%=*})
  section=()
  for key in ${(k)count}; do
    lower=${(L)key}
    n=0
    [[ -n $tool && ${key%% *} == $tool ]] && n=1
    for word in $words; do [[ $lower == *$word* ]] && { n=1; break }; done
    for word in $slots; do [[ $key == *"{$word}"* ]] && { n=1; break }; done
    (( n )) && section+=("${(l:6::0:)count[$key]} $key")
  done
  section=(${(O)section})
  _zac_context_section 'Command shapes this user runs' ${section[1,8]#* }; block+=$REPLY

  # Earlier commands that mention a request word.
  _zac_store_read commands.tsv; rows=($reply)
  section=()
  for row in ${(Oa)rows}; do
    fields=("${(@ps:\t:)row}")
    [[ $fields[2] == 0 ]] || continue
    lower=${(L)fields[5]}
    for word in $words; do
      if [[ $lower == *$word* ]]; then
        (( ${section[(Ie)$fields[5]]} )) || section+=($fields[5])
        break
      fi
    done
    (( $#section >= 5 )) && break
  done
  _zac_context_section 'Earlier commands that look related' $section; block+=$REPLY

  # Earlier answers to similar requests.
  _zac_store_read pairs.tsv; rows=($reply)
  local -a good bad other
  for row in ${(Oa)rows}; do
    fields=("${(@ps:\t:)row}")
    if [[ $fields[2] == bad ]]; then
      [[ $fields[3] == $request ]] && (( $#bad < 3 )) && bad+=($fields[4])
      continue
    fi
    _zac_words $fields[3]; other=($reply)
    n=${#other:*words}
    (( n >= 2 || ( n == 1 && $#other <= 2 ) )) && (( $#good < 3 )) && good+=("\"$fields[3]\" -> $fields[4]")
  done
  _zac_context_section 'Requests answered before, with the command that worked' $good; block+=$REPLY
  _zac_context_section 'Commands that failed for this same request; do not repeat them' $bad; block+=$REPLY

  REPLY=$block
}

# _zac_context_kube TOOL WORD...: sets REPLY to the kubectl context names on this machine, when the request is about
# Kubernetes or names one of them. Read from kubeconfig by `kubectl config`; no cluster is contacted.
# The list is ordered here, not by the model, so the same request always gets the same first choice: most request
# words in the name, then most used by this user, then most like the current context, then shortest, then by name.
_zac_context_kube() {
  emulate -L zsh
  local tool=$1 current name word row
  local -a words contexts named section ranked parts current_parts
  local -A used
  local -i hits alike
  shift
  words=("$@")
  REPLY=
  [[ ${ZAC_LOCAL_NAMES-1} != 0 ]] && (( $+commands[kubectl] )) || return 0
  contexts=(${(f)"$(command kubectl config get-contexts -o name 2>/dev/null)"})
  (( $#contexts )) || return 0
  current=$(command kubectl config current-context 2>/dev/null)
  current_parts=(${(s: :)${(L)current//[^[:alnum:]]/ }})
  _zac_store_read values.tsv
  REPLY=
  for row in $reply; do
    parts=("${(@ps:\t:)row}")
    [[ $parts[2] == k8s.context ]] || continue
    name=$parts[3]
    used[$name]=$(( ${used[$name]:-0} + 1 ))
  done
  for name in $contexts; do
    hits=0
    for word in $words; do
      [[ ${(L)name} == *$word* ]] && (( hits++ ))
    done
    (( hits )) && named+=($name)
    parts=(${(s: :)${(L)name//[^[:alnum:]]/ }})
    alike=${#parts:*current_parts}
    # Sorted as text, descending: each number is padded, and the length is inverted so that shorter sorts higher.
    ranked+=("${(l:3::0:)hits}${(l:6::0:)${used[$name]:-0}}${(l:3::0:)alike}${(l:4::0:)$(( 9999 - $#name ))} $name")
  done
  contexts=(${${(O)ranked}#* })
  # A request that is not about Kubernetes gets only the contexts it names, and none when it names none.
  if [[ ${_ZAC_FAMILY[$tool]-} != k8s ]] && (( ! ${#words:*_ZAC_K8S_WORDS} )); then
    (( $#named )) || return 0
    contexts=(${contexts:*named})
  fi
  if (( $#contexts > _ZAC_K8S_CONTEXTS_MAX )); then
    contexts=(${contexts:*named} ${${(M)contexts:#$current}:|named})
  fi
  for name in $contexts; do
    section+=("$name${${(M)name:#$current}:+ (current)}${used[$name]:+ (used $used[$name] times)}")
  done
  _zac_context_section 'Kubernetes contexts on this machine, best match first. To act on a cluster or environment the request names, pass exactly one with --context: the first in this list that fits' $section
}

# _zac_context_section TITLE LINE...: sets REPLY to a titled list, or to nothing when there are no lines.
_zac_context_section() {
  emulate -L zsh
  local title=$1 line
  shift
  REPLY=
  (( $# )) || return 0
  REPLY="$title:"$'\n'
  for line in "$@"; do
    (( $#line > _ZAC_LINE_MAX )) && line="${line[1,_ZAC_LINE_MAX]}..."
    REPLY+="- $line"$'\n'
  done
  REPLY+=$'\n'
}
