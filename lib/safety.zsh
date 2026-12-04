# Judges a suggested command. What is recognised as only reading goes into the line as it is (or, with the
# opt-in ZAC_RUN=read-only, runs on confirmation); everything else, including anything not recognised, is held
# and goes in commented out. The list is best effort and not a security boundary: see SECURITY.md.
#
# A placeholder is <name> with a name that starts with a letter. Anything else in angle brackets is a redirection.

# Commands that only read, whatever their arguments.
typeset -ga _ZAC_READ_ONLY=(
  ls cat head tail grep egrep fgrep rg wc cut tr column nl echo printf pwd date whoami uname df du ps top
  printenv which whence type file stat jq diff cmp lsof netstat ping dig nslookup host id uptime sw_vers md5
  shasum sha256sum basename dirname realpath readlink true false seq man less more bat cal uuidgen stern
)

# Subcommands that only read, for tools whose first argument is a verb. `tool` alone covers its top-level verbs;
# `tool verb` covers the second level.
typeset -gA _ZAC_READ_ONLY_VERBS=(
  kubectl 'get describe logs top explain version api-resources api-versions cluster-info diff events auth config'
  'kubectl auth' 'can-i whoami'
  'kubectl config' 'get-contexts current-context view get-clusters get-users'
  helm 'list ls status get history version search show env'
  git 'status log diff show blame ls-files rev-parse describe shortlog grep whatchanged ls-remote cat-file branch tag remote stash config'
  'git stash' 'list show'
  docker 'ps images logs inspect version info top stats port history diff events search container image volume network compose system context'
  'docker container' 'ls list inspect logs top port stats diff'
  'docker image' 'ls list inspect history'
  'docker volume' 'ls list inspect'
  'docker network' 'ls list inspect'
  'docker compose' 'ps logs config ls top images version'
  'docker system' 'df info'
  'docker context' 'ls list show inspect'
  brew 'list ls info search deps uses outdated config doctor leaves desc --version --prefix'
  openssl 'rand version'
  terraform 'version validate show output providers graph state workspace'
  'terraform state' 'list show'
  'terraform workspace' 'list show'
  npm 'ls list view info outdated root prefix whoami ping search'
  pip 'list show freeze check'
  pip3 'list show freeze check'
  systemctl 'status is-active is-enabled is-failed list-units list-unit-files list-timers list-sockets show cat'
  launchctl 'list print blame'
  cargo 'tree metadata search'
  go 'version env list doc'
  argocd 'version app proj cluster repo context'
  'argocd app' 'list get diff history manifests resources logs'
  'argocd proj' 'list get'
  'argocd cluster' 'list get'
  'argocd repo' 'list get'
)

# Flags that take a value and may come before the verb.
typeset -gA _ZAC_VALUE_FLAGS=(
  kubectl '--context --cluster --user -n --namespace --kubeconfig -s --server --as --request-timeout --cache-dir'
  helm '--kube-context -n --namespace --kubeconfig'
  git '-C -c --git-dir --work-tree'
  docker '-H --host -c --context --config -l --log-level'
  systemctl '-H --host -M --machine -t --type --state -p --property -n --lines -o --output'
  npm '--prefix --registry'
  argocd '--server --auth-token --grpc-web-root-path --kube-context'
)

# _zac_safety COMMAND: sets REPLY to `run` or `hold` and _zac_safety_reason to why it is held.
_zac_safety() {
  emulate -L zsh
  setopt extendedglob
  local command=$1 word next
  local -i placeholders=0
  local -a words segment
  local -i i
  typeset -g _zac_safety_reason=
  REPLY=hold

  if [[ -z ${command//[[:space:]]/} ]]; then _zac_safety_reason='empty'; return 0; fi
  if [[ $command == *$'\n'* ]]; then _zac_safety_reason='more than one line'; return 0; fi
  # A placeholder alone does not decide anything. The command is judged with each placeholder standing for an
  # ordinary word, so `rm -rf <dir>` is held as risky, and only a command that would otherwise run is held as
  # merely waiting to be filled in. A trailing comment is not part of the command.
  _zac_split $command comments
  [[ ${reply[-1]-} == '#'* ]] && reply[-1]=()
  command=${(j: :)reply}
  if [[ $command == *'<'[[:alpha:]][[:alnum:]_.:-]#'>'* ]]; then
    placeholders=1
    command=${command//\<[[:alpha:]][[:alnum:]_.:-]#\>/placeholder}
  fi
  # zsh leaves `!` alone before a space, `=` or `(`, and at the end; anywhere else it rewrites the line from history.
  if [[ $command == *'!'[^[:space:]=\(]* ]]; then _zac_safety_reason='uses history expansion'; return 0; fi

  words=(${(z)command})
  for (( i = 1; i <= $#words; i++ )); do
    word=$words[i]
    next=${words[i+1]-}
    case $word in
      ('|'|'||'|'&&'|';')
        _zac_safety_segment $segment || return 0
        segment=()
        ;;
      ('&'|'|&'|'&|'|'&!'|';;'|'('|')'|'{'|'}')
        _zac_safety_reason='uses shell control this check does not follow'; return 0
        ;;
      ('<'|'<<<')
        # Reading from a file or a string. What follows is judged like any other word: it may itself be a
        # command substitution or another redirection.
        ;;
      ([0-9]#('>'|'>>'|'>|'|'>!'|'&>'|'&>>'|'>&'|'>>&'))
        if [[ $next != (/dev/null|[12]) ]]; then _zac_safety_reason='writes to a file'; return 0; fi
        (( i++ ))
        ;;
      ('<<'*|[0-9]#'<'*|[0-9]#'>'*)
        _zac_safety_reason='uses a redirection this check does not follow'; return 0
        ;;
      (*'$('*|*'`'*|*'<('*|*'>('*|*'=('*)
        _zac_safety_reason='runs another command inside'; return 0
        ;;
      (*)
        segment+=("${(Q)word}")
        ;;
    esac
  done
  _zac_safety_segment $segment || return 0
  if (( placeholders )); then _zac_safety_reason='has a placeholder to fill in'; return 0; fi
  REPLY=run
  _zac_safety_reason=
}

# _zac_safety_segment WORD...: succeeds when this simple command only reads; otherwise sets _zac_safety_reason.
_zac_safety_segment() {
  emulate -L zsh
  setopt extendedglob
  local -a words expansion
  local tool
  local -i depth
  words=("$@")
  if (( ! $#words )); then _zac_safety_reason='has an empty command'; return 1; fi
  # A suggestion may use the user's aliases; judge what the alias runs.
  for (( depth = 0; depth < 3; depth++ )); do
    (( ${+aliases[$words[1]]} )) || break
    expansion=(${(z)aliases[$words[1]]})
    [[ ${expansion[1]-} == $words[1] ]] && { words=($expansion $words[2,-1]); break }
    words=($expansion $words[2,-1])
  done
  if [[ -n ${words[(r)(\||\|\||&&|;|&|\>|\>\>)]} ]]; then
    _zac_safety_reason="alias $1 does more than one thing"; return 1
  fi
  # A locale or time zone for one command changes nothing outside it.
  while [[ ${words[1]-} == (LC_[A-Z]##|LANG|TZ)=* ]]; do shift words; done
  if (( ! $#words )); then _zac_safety_reason='only sets a variable'; return 1; fi
  tool=${words[1]:t}
  shift words
  if [[ $tool == *=* ]]; then _zac_safety_reason='sets a variable'; return 1; fi

  if (( ${+functions[_zac_safety_tool_$tool]} )); then
    _zac_safety_tool_$tool $words && return 0
    : ${_zac_safety_reason:="$tool with these options may change something"}
    return 1
  fi
  if (( ${+_ZAC_READ_ONLY_VERBS[$tool]} )); then
    _zac_safety_verbs $tool $words && return 0
    : ${_zac_safety_reason:="$tool ${_zac_safety_verb:-with no subcommand} is not on the read-only list"}
    return 1
  fi
  if (( ${_ZAC_READ_ONLY[(Ie)$tool]} || ${${=ZAC_READ_ONLY_COMMANDS-}[(Ie)$tool]} )); then
    return 0
  fi
  _zac_safety_reason="$tool is not on the read-only list"
  return 1
}

# _zac_safety_verbs TOOL ARG...: succeeds when the verb, and the second-level verb where the table has one, only read.
_zac_safety_verbs() {
  emulate -L zsh
  setopt extendedglob
  local tool=$1 arg verb sub
  local -a rest value_flags
  local -i i
  shift
  typeset -g _zac_safety_verb=
  value_flags=(${=_ZAC_VALUE_FLAGS[$tool]-})
  for (( i = 1; i <= $#; i++ )); do
    arg=${@[i]}
    if [[ $arg == -* ]]; then
      (( ${value_flags[(Ie)$arg]} )) && (( i++ ))
      [[ $tool == brew ]] && { verb=$arg; rest=("${@[i+1,-1]}"); break }
      continue
    fi
    verb=$arg
    rest=("${@[i+1,-1]}")
    break
  done
  _zac_safety_verb=$verb
  [[ -n $verb ]] || return 1
  (( ${${=_ZAC_READ_ONLY_VERBS[$tool]}[(Ie)$verb]} )) || return 1
  if [[ -n ${rest[(r)(--output|--output=*|--output-directory*|-o)]} && $tool == (git|docker|openssl) ]]; then
    _zac_safety_reason="$tool $verb writes to a file"; return 1
  fi
  if (( ${+_ZAC_READ_ONLY_VERBS[$tool $verb]} )); then
    sub=${rest[(r)[^-]*]}
    _zac_safety_verb="$verb $sub"
    (( ${${=_ZAC_READ_ONLY_VERBS[$tool $verb]}[(Ie)$sub]} )) || return 1
  fi
  case "$tool $verb" in
    ('kubectl cluster-info') [[ -z ${rest[(r)dump]} ]] || return 1 ;;
    ('git branch') [[ -z ${rest[(r)^(-a|-r|-v|-vv|-l|--list|--all|--remotes|--show-current)]} ]] || return 1 ;;
    ('git tag') [[ -z ${rest[(r)^(-l|--list|-n*)]} || ${rest[1]} == (-l|--list) ]] || return 1 ;;
    ('git remote') [[ -z $rest || ${rest[1]} == (-v|show|get-url) ]] || return 1 ;;
    ('git config') [[ ${rest[1]-} == (--get*|-l|--list) ]] || return 1 ;;
    ('openssl rand') [[ -z ${rest[(r)-out]} ]] || return 1 ;;
  esac
  return 0
}

# The first words of a command up to its first flag, minus the tool: `gh pr list --state open` gives (pr list).
_zac_safety_leading() {
  reply=()
  local arg
  for arg in "$@"; do
    [[ $arg == -* ]] && break
    reply+=($arg)
  done
}

# aws SERVICE OPERATION: reading operations are named describe-*, list-* and get-*; `s3 ls` lists.
_zac_safety_tool_aws() {
  emulate -L zsh
  setopt extendedglob
  local arg
  local -a words value_flags
  local -i i
  value_flags=(--profile --region --output --endpoint-url --color --ca-bundle --cli-read-timeout --cli-connect-timeout)
  for (( i = 1; i <= $#; i++ )); do
    arg=${@[i]}
    if [[ $arg == -* ]]; then
      (( ${value_flags[(Ie)$arg]} )) && (( i++ ))
      (( $#words >= 2 )) && break
      continue
    fi
    words+=($arg)
  done
  typeset -g _zac_safety_reason="aws ${words[1]-} ${words[2]-} is not on the read-only list"
  [[ ${words[2]-} == (describe|list|get)-* ]] && return 0
  [[ "${words[1]-} ${words[2]-}" == ('s3 ls'|'configure list'|'configure list-profiles') ]]
}

# gcloud ... list|describe [NAME], az ... list|show: the verb is the last word before the flags, or the one before
# a resource name. A resource that happens to be named like a verb must not hide a changing verb before it.
typeset -g _ZAC_CHANGING_VERBS='(delete|create|update|set|unset|add|remove|deploy|start|stop|restart|reset|resize|ssh|scp|login|logout|activate|revoke|import|export|apply|patch|rollback|run|exec|enable|disable|move|copy|cp|rm|mv|attach|detach|submit|cancel|upgrade|install|init)'

_zac_safety_tool_gcloud() {
  emulate -L zsh
  _zac_safety_leading "$@"
  typeset -g _zac_safety_reason="gcloud ${(j: :)reply} is not on the read-only list"
  [[ -z ${reply[(r)${~_ZAC_CHANGING_VERBS}]} ]] || return 1
  [[ ${reply[-1]-} == (list|describe|info|version) || ${reply[-2]-} == describe ]]
}
_zac_safety_tool_az() {
  emulate -L zsh
  _zac_safety_leading "$@"
  typeset -g _zac_safety_reason="az ${(j: :)reply} is not on the read-only list"
  [[ -z ${reply[(r)${~_ZAC_CHANGING_VERBS}]} ]] || return 1
  [[ ${reply[-1]-} == (list|show|version) ]]
}

# gh NOUN VERB: viewing and listing only. `gh api` can send anything, so it is not here.
_zac_safety_tool_gh() {
  _zac_safety_leading "$@"
  typeset -g _zac_safety_reason="gh ${reply[1]-} ${reply[2]-} is not on the read-only list"
  [[ ${reply[1]-} == status && $#reply == 1 ]] && return 0
  [[ ${reply[1]-} == (pr|issue|repo|run|workflow|release|gist|label|secret|variable|cache|auth|search|project|ruleset) ]] || return 1
  [[ ${reply[2]-} == (list|view|status|diff|checks) ]] || { [[ $reply[1] == search ]] && (( $#reply >= 2 )) }
}

_zac_safety_tool_journalctl() { [[ -z ${@[(r)(--vacuum*|--rotate|--flush|--sync|--relinquish-var|--setup-keys|--update-catalog)]} ]] }

_zac_safety_tool_sort() { [[ -z ${@[(r)(-o*|--output*)]} ]] }
_zac_safety_tool_uniq() { local -a files; files=(${@:#-*}); (( $#files < 2 )) }
_zac_safety_tool_yq() { [[ -z ${@[(r)(-i*|--inplace*)]} ]] }
_zac_safety_tool_tree() { [[ -z ${@[(r)-o*]} ]] }
_zac_safety_tool_base64() { [[ -z ${@[(r)(-o*|--output*)]} ]] }
_zac_safety_tool_env() { (( ! $# )) }
_zac_safety_tool_hostname() { (( ! $# )) }
_zac_safety_tool_kubectx() { (( ! $# )) }
_zac_safety_tool_kubens() { (( ! $# )) }
_zac_safety_tool_find() { [[ -z ${@[(r)(-delete|-exec|-execdir|-ok|-okdir|-fprint|-fprint0|-fprintf|-fls)]} ]] }
_zac_safety_tool_fd() { [[ -z ${@[(r)(-x|--exec|-X|--exec-batch)]} ]] }

_zac_safety_tool_sed() {
  emulate -L zsh
  setopt extendedglob
  local arg writes='(w[[:space:]]*|*[;/[:space:]]w[[:space:]]*)'
  for arg in "$@"; do
    [[ $arg == (-i*|--in-place*|-f|--file*) || $arg == ${~writes} || $arg == *'}'w[[:space:]]* ]] && return 1
  done
  return 0
}

_zac_safety_tool_awk() {
  emulate -L zsh
  local arg
  for arg in "$@"; do
    [[ $arg == (-f|--file*) || $arg == *'system('* || $arg == *'>'* || $arg == *'|'* || $arg == *getline* ]] && return 1
  done
  return 0
}

_zac_safety_tool_curl() {
  emulate -L zsh
  setopt extendedglob
  local arg letters method
  local -i i
  for (( i = 1; i <= $#; i++ )); do
    arg=${@[i]}
    case $arg in
      (--request|--request=*)
        if [[ $arg == *=* ]]; then method=${arg#*=}; else method=${@[i+1]-}; (( i++ )); fi
        [[ ${(U)method} == (GET|HEAD) ]] || return 1
        ;;
      (--data*|--form*|--json|--upload-file*|--output*|--remote-name*|--config*|--cookie-jar*|--dump-header*|--trace*|--create-dirs|--remote-header-name|--next)
        return 1
        ;;
      (--*) ;;
      (-?*)
        letters=${arg#-}
        [[ ${letters%%X*} == *[dFToOKcDJ]* ]] && return 1
        if [[ $letters == *X* ]]; then
          method=${letters#*X}
          [[ -n $method ]] || { method=${@[i+1]-}; (( i++ )) }
          [[ ${(U)method} == (GET|HEAD) ]] || return 1
        fi
        ;;
    esac
  done
  return 0
}
