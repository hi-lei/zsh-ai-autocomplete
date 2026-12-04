# Turns a command into a template with named slots, and lists the values that filled the shared slots.

typeset -gA _ZAC_FAMILY=(
  kubectl k8s helm k8s stern k8s k9s k8s
  ssh ssh scp ssh sftp ssh mosh ssh
  curl http wget http http http https http
  git git
)

# Flags whose value has a meaning shared across tools, keyed `family:flag`.
typeset -gA _ZAC_SLOT_FLAGS=(
  k8s:--context k8s.context k8s:--kube-context k8s.context
  k8s:-n k8s.namespace k8s:--namespace k8s.namespace
  k8s:-c k8s.container k8s:--container k8s.container
)

typeset -gA _ZAC_K8S_KINDS=(
  svc service service service services service
  po pod pod pod pods pod
  deploy deployment deployment deployment deployments deployment
  sts statefulset statefulset statefulset statefulsets statefulset
  ds daemonset daemonset daemonset daemonsets daemonset
  job job jobs job cj cronjob cronjob cronjob cronjobs cronjob
  cm configmap configmap configmap configmaps configmap
  ing ingress ingress ingress ingresses ingress
  no node node node nodes node
  ns namespace namespace namespace namespaces namespace
)

# ssh options that take a value, so the word after them is not the host.
typeset -ga _ZAC_SSH_VALUE_FLAGS=(-p -P -i -l -o -L -R -D -J -F -E -c -m -b -e -S -W -w -Q -B -I)

# _zac_template COMMAND: sets REPLY to the template and reply to the `slot=value` pairs of its shared slots.
# COMMAND is expected to be redacted already. Only the first simple command is templated; the rest is kept as is.
_zac_template() {
  emulate -L zsh
  setopt extendedglob
  local word bare tool family flag value slot verb= kind= previous_kind=
  local -a words out
  local -i i end positional=0
  reply=()
  REPLY=
  _zac_split $1; words=($reply)
  reply=()
  (( $#words )) || return 1
  end=${words[(i)(\||\|\||&&|;|&|\|&)]}
  tool=${${(Q)words[1]}:t}
  family=${_ZAC_FAMILY[$tool]-}
  out=($words[1])
  for (( i = 2; i < end; i++ )); do
    word=$words[i]
    bare=${(Q)word}
    if [[ $bare == '<'[a-z]##'>' ]]; then
      out+=($word)
    elif [[ $bare == --[^=]##=?* ]]; then
      flag=${bare%%=*} value=${bare#*=}
      slot=${_ZAC_SLOT_FLAGS[$family:$flag]-}
      if [[ $value == '<'[a-z]##'>' ]]; then
        out+=($word)
      elif [[ -n $slot ]]; then
        out+=("$flag={$slot}")
        reply+=("$slot=$value")
      else
        out+=("$flag={$tool:$flag}")
      fi
    elif [[ $bare == -* ]]; then
      slot=${_ZAC_SLOT_FLAGS[$family:$bare]-}
      out+=($word)
      if [[ -n $slot && $i -lt $(( end - 1 )) ]]; then
        (( i++ ))
        out+=("{$slot}")
        reply+=("$slot=${(Q)words[i]}")
      elif [[ $family == ssh && ${_ZAC_SSH_VALUE_FLAGS[(Ie)$bare]} -gt 0 && $i -lt $(( end - 1 )) ]]; then
        (( i++ ))
        out+=($words[i])
      fi
    else
      (( positional++ ))
      slot= value=$bare
      case $family in
        (k8s)
          if (( positional == 1 )); then
            verb=$bare
          elif [[ $bare == [a-z]##/?* && -n ${_ZAC_K8S_KINDS[${bare%%/*}]-} ]]; then
            kind=${_ZAC_K8S_KINDS[${bare%%/*}]}
            value=${bare#*/}
            _zac_k8s_slot $kind
            out+=("${bare%%/*}/{$REPLY}")
            reply+=("$REPLY=$value")
            previous_kind=
            continue
          elif [[ -n $previous_kind ]]; then
            _zac_k8s_slot $previous_kind
            slot=$REPLY
          elif [[ -n ${_ZAC_K8S_KINDS[$bare]-} ]]; then
            previous_kind=${_ZAC_K8S_KINDS[$bare]}
            out+=($word)
            continue
          elif [[ $verb == (logs|exec|attach|port-forward) && $positional == 2 ]]; then
            slot=k8s.pod
          fi
          previous_kind=
          ;;
        (ssh)
          if [[ $tool == (ssh|mosh|sftp) && $positional == 1 ]]; then
            slot=ssh.host
            value=${bare#*@}
            [[ $bare == *@* ]] && { out+=("${bare%%@*}@{ssh.host}"); reply+=("ssh.host=$value"); continue }
          elif [[ $tool == scp && $bare == [^/.]*:* ]]; then
            value=${${bare%%:*}#*@}
            out+=("${bare%%${value}:*}{ssh.host}:${bare#*:}")
            reply+=("ssh.host=$value")
            continue
          fi
          ;;
        (http)
          if [[ $bare == (http|https)://?* ]]; then
            value=${${bare#*://}%%[/?#]*}
            value=${value##*@}
            out+=("${word/$value/{http.host\}}")
            reply+=("http.host=$value")
            continue
          fi
          ;;
        (git)
          if (( positional == 1 )); then
            verb=$bare
          elif [[ $verb == (checkout|switch|merge|rebase) && $positional == 2 ]]; then
            slot=git.branch
          elif [[ $verb == (push|pull) && $positional == 3 ]]; then
            slot=git.branch
          fi
          ;;
      esac
      if [[ -n $slot ]]; then
        out+=("{$slot}")
        reply+=("$slot=$value")
      else
        out+=($word)
      fi
    fi
  done
  (( end <= $#words )) && out+=($words[end,-1])
  REPLY=${(j: :)out}
}

# _zac_k8s_slot KIND: sets REPLY to the slot a resource of that kind fills.
_zac_k8s_slot() { REPLY=k8s.$1 }

# _zac_split COMMAND [comments]: sets reply to its shell words. A placeholder such as <token> stays inside its
# word; plain word splitting would read its angle brackets as redirections. With `comments`, a trailing comment
# is one word, as the shell would read it.
_zac_split() {
  emulate -L zsh
  setopt extendedglob
  local open=$'\x01' close=$'\x02' text
  text=${1//(#b)\<([[:alpha:]][[:alnum:]_.:-]#)\>/$open${match[1]}$close}
  if [[ ${2-} == comments ]]; then reply=(${(Z:c:)text}); else reply=(${(z)text}); fi
  reply=(${reply//$open/<})
  reply=(${reply//$close/>})
}
