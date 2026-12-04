# Removes secrets from a command line before it is stored or sent. Each one becomes a labelled placeholder such as
# <token> or <password>, so the shape of the command stays useful and nothing sensitive is kept.
#
# A value is masked for one of two reasons:
#   where it is   a flag, header or variable known to carry a secret (lib/tools.zsh, plus the places the scan
#                 found in this user's own history), whatever the value looks like
#   what it is    a word shaped like a key, wherever it appears

# Names that mark a flag, header, variable or key=value pair as carrying a secret. The short ones (pass, pwd, pw)
# count only as a whole part of the name, so DB_PASS and --pw match and bypass or compass do not.
typeset -g _ZAC_SECRET_NAME='(#i)(*(token|password|passwd|passphrase|secret|api[-_]#key|credential|private[-_]#key|access[-_]#key|auth)*|(*[-_.]|[-]#)(pass|pwd|pw)([-_.]*|))'

# Flags this user's own history showed carrying a secret, keyed `tool flag`; filled by _zac_secret_flags_load.
typeset -gA _zac_user_secret_flags=()
# How deep _zac_redact is inside quoted command lines.
typeset -gi _zac_redact_depth=0

# _zac_label NAME: sets REPLY to the placeholder for a secret carried by something of that name.
_zac_label() {
  emulate -L zsh
  setopt extendedglob
  case ${(L)1} in
    (*pass*|*pwd*|pw|-p|-w|-a) REPLY='<password>' ;;
    (*token*|*bearer*|*auth*|*otp*) REPLY='<token>' ;;
    (*key*|*cert*) REPLY='<key>' ;;
    (*user*|-u) REPLY='<credentials>' ;;
    (*) REPLY='<secret>' ;;
  esac
}

# Reads the places the scan found into _zac_user_secret_flags.
_zac_secret_flags_load() {
  emulate -L zsh
  local row key
  local -a fields
  _zac_user_secret_flags=()
  _zac_store_read secret-flags.tsv
  for row in $reply; do
    fields=("${(@ps:\t:)row}")
    key="$fields[1] $fields[2]"
    _zac_user_secret_flags[$key]=${fields[3]:-<secret>}
  done
}

# _zac_redact COMMAND: sets REPLY to the command with secrets replaced. Words are rejoined with single spaces.
# Sets _zac_redact_found to one `kind tool where` entry per replacement, for the scan's report:
#   flag    a flag known to carry a secret        name    a secret-named flag, variable or pair
#   header  an authorization or cookie header     url     credentials or a secret-named value in a URL
#   export  the value of an exported variable     shape   a word shaped like a key
#   export-secret  an exported value that is secret-named or shaped like a key
_zac_redact() {
  emulate -L zsh
  setopt extendedglob
  local word bare name tool= expect= expect_label= flag label previous= candidate
  local -a words out seen known joined tools outer inner
  local -i exporting=0
  typeset -ga _zac_redact_found=()
  _zac_split $1; words=($reply)
  for word in $words; do
    bare=${(Q)word}
    if [[ $word == ('|'|'||'|'&&'|';'|'&'|'|&') ]]; then
      tool= expect= previous=
      tools=() seen=()
      out+=($word)
      continue
    fi
    if [[ -z $tool ]]; then
      if [[ $bare == [A-Za-z_][A-Za-z0-9_]#=* ]]; then
        name=${bare%%=*}
        if [[ $name == ${~_ZAC_SECRET_NAME} ]]; then
          _zac_label $name; word="$name=$REPLY"
          _zac_redact_found+=("name env $name")
        else
          _zac_redact_inside $word env; word=$REPLY
        fi
        out+=($word)
        continue
      fi
      # `sudo mysql ...`, `time curl ...`: the tool is what the wrapper runs.
      if (( ${_ZAC_WRAPPERS[(Ie)${bare:t}]} )); then
        out+=($word)
        continue
      fi
      [[ $bare == -* ]] && { out+=($word); continue }
      tool=${bare:t}
      exporting=0
      [[ $tool == (export|typeset|declare|local|readonly|setenv) ]] && exporting=1
      (( ${+_ZAC_SECRET_FLAGS[$tool]} )) && tools+=($tool)
      out+=($word)
      continue
    fi
    # The value of an exported variable is rarely worth learning and often a credential.
    if (( exporting )) && [[ $bare == [A-Za-z_][A-Za-z0-9_]#=?* ]]; then
      out+=("${bare%%=*}=<value>")
      if [[ ${bare%%=*} == ${~_ZAC_SECRET_NAME} ]] || _zac_looks_like_key ${bare#*=}; then
        _zac_redact_found+=("export-secret $tool ${bare%%=*}")
      else
        _zac_redact_found+=("export $tool ${bare%%=*}")
      fi
      continue
    fi
    if [[ $bare != -* ]]; then
      seen+=($bare)
      # A tool named later on the line, as in `ssh host mysql -p...` or `docker exec db mysql -p...`, brings
      # its own secret flags with it.
      candidate=${bare:t}
      (( ${+_ZAC_SECRET_FLAGS[$candidate]} && ! ${tools[(Ie)$candidate]} )) && tools+=($candidate)
    fi

    case $expect in
      (secret)
        expect=
        # A flag where the value should be means the flag stood alone (`kubectl logs mysql -p -n shop`).
        if [[ $bare != -* ]]; then
          out+=($expect_label)
          continue
        fi
        ;;
      (header)
        expect=
        if _zac_redact_header $bare $tool; then out+=($REPLY); continue; fi
        ;;
    esac

    # Flags known to carry a secret for the tools on this line, some only after a subcommand (`docker login -p`).
    known=()
    for candidate in $tools; do
      known+=(${=_ZAC_SECRET_FLAGS[$candidate]-})
      for name in $seen; do known+=(${=_ZAC_SECRET_FLAGS[$candidate@$name]-}); done
    done
    for name in $seen; do known+=(${=_ZAC_SECRET_FLAGS[$tool@$name]-}); done
    joined=(${(M)known:#*\*})
    known+=(${joined%\*})
    flag=${bare%%=*}
    if [[ $bare == -* ]]; then
      name="$tool $flag"
      label=${_zac_user_secret_flags[$name]-}
      if [[ -z $label ]] && (( ${known[(Ie)$flag]} )); then _zac_label $flag; label=$REPLY; fi
      if [[ -n $label ]]; then
        _zac_redact_found+=("flag $tool $flag")
        if [[ $bare == *=* ]]; then out+=("$flag=$label"); else out+=($word); expect=secret expect_label=$label; fi
        previous=$flag
        continue
      fi
      for name in ${joined%\*}; do
        if [[ $bare == $name?* && $bare != --* ]]; then
          _zac_label $name; out+=("$name$REPLY")
          _zac_redact_found+=("flag $tool $name")
          previous=$name
          continue 2
        fi
      done
      # `-sSu bob:pw`: a short secret flag at the end of a cluster takes the next word.
      if [[ $bare == -[A-Za-z](#c2,) && $bare != --* ]] && (( ${known[(Ie)-${bare[-1]}]} )); then
        _zac_label -${bare[-1]}; expect=secret expect_label=$REPLY
        _zac_redact_found+=("flag $tool -${bare[-1]}")
        out+=($word)
        previous=-${bare[-1]}
        continue
      fi
    fi

    case $bare in
      (--[^=]##=*)
        if [[ $flag == ${~_ZAC_SECRET_NAME} ]]; then
          _zac_label $flag; out+=("$flag=$REPLY")
          _zac_redact_found+=("name $tool $flag")
          previous=$flag
          continue
        fi
        ;;
      (-H|--header)
        expect=header
        ;;
      (-H?*)
        if _zac_redact_header ${bare#-H} $tool; then out+=("-H$REPLY"); continue; fi
        ;;
      (--*)
        if [[ $bare == ${~_ZAC_SECRET_NAME} ]]; then
          _zac_label $bare; expect=secret expect_label=$REPLY
          _zac_redact_found+=("name $tool $bare")
        fi
        ;;
      ([A-Za-z_][A-Za-z0-9_]#=*)
        name=${bare%%=*}
        if [[ $name == ${~_ZAC_SECRET_NAME} ]]; then
          _zac_label $name; out+=("$name=$REPLY")
          _zac_redact_found+=("name $tool $name")
          continue
        fi
        ;;
    esac
    # `config set some.secret VALUE`: the word after a secret-named setting.
    if [[ $bare != -* && ${seen[(i)set]} -lt $(( $#seen - 1 )) && ${seen[-2]-} == ${~_ZAC_SECRET_NAME} ]]; then
      _zac_label ${seen[-2]}; out+=($REPLY)
      _zac_redact_found+=("name $tool ${seen[-2]}")
      continue
    fi

    # A quoted argument that is itself a command line, as in `ssh host "mysql -p..."` or `bash -c '...'`, is
    # cleaned as one. It is rewritten only when something was found in it.
    if [[ $word != $bare && $bare == [A-Za-z0-9_./-]##' '* ]] && (( _zac_redact_depth < 2 )); then
      outer=($_zac_redact_found)
      (( _zac_redact_depth++ ))
      _zac_redact $bare
      (( _zac_redact_depth-- ))
      inner=($_zac_redact_found)
      _zac_redact_found=($outer $inner)
      if (( $#inner )); then
        out+=("${(qq)REPLY}")
        previous=
        continue
      fi
    fi
    _zac_redact_inside $word $tool; word=$REPLY
    # Words shaped like a key, wherever they are. `where` is the flag before it, which the scan turns into a place.
    if _zac_looks_like_key $bare; then
      word='<secret>'
      _zac_redact_found+=("shape $tool ${previous:--}")
    fi
    out+=($word)
    if [[ $bare == -* ]]; then previous=$bare; else previous=; fi
  done
  _zac_redact_keys_inside ${(j: :)out} && _zac_redact_found+=("shape ${tool:--} -")
  return 0
}

# _zac_redact_keys_inside TEXT: sets REPLY to the text with every key that has a known prefix replaced, also where
# it is part of a longer word (`x:ghp_...`, `--pat=sk-...`, inside quotes). Succeeds when it replaced one.
# The prefix must not follow a letter or digit, so `task-management-system` is not read as `sk-...`.
_zac_redact_keys_inside() {
  emulate -L zsh
  setopt extendedglob
  local text=$1
  local -i changed=1
  while [[ $text == (#b)(|*[^A-Za-z0-9])(${~_ZAC_KEY_PREFIX}[A-Za-z0-9_.+/=-](#c12,))(*) ]]; do
    text="$match[1]<secret>$match[4]"
    changed=0
  done
  REPLY=$text
  return $changed
}

# _zac_redact_header TEXT TOOL: for a header whose name says it carries a secret, sets REPLY to the header with
# its value replaced and succeeds.
_zac_redact_header() {
  emulate -L zsh
  setopt extendedglob
  local name=${1%%:*}
  [[ $1 == *:* ]] || return 1
  if [[ $name == ${~_ZAC_SECRET_NAME} || ${(L)name} == (cookie|set-cookie|*session*|*signature*) ]]; then
    REPLY="'$name: <token>'"
    _zac_redact_found+=("header $2 $name")
    return 0
  fi
  return 1
}

# _zac_redact_inside WORD TOOL: sets REPLY to WORD with the secrets inside it replaced: credentials in a URL,
# secret-named values in a query, a name=value pair or a JSON body, and `Bearer x`.
_zac_redact_inside() {
  emulate -L zsh
  setopt extendedglob
  local word=$1 before=$1 names='(token|password|passwd|passphrase|secret|api[-_]#key|credential)'
  # user:password@ in a URL, and secret-named query values.
  word=${word//(#b)(:\/\/)[^\/@[:space:]]##@/${match[1]}<credentials>@}
  word=${word//(#b)([?&][^=&[:space:]]#(#i)(token|key|secret|password|signature|sig)[^=&[:space:]]#=)[^&[:space:]\'\"]##/${match[1]}<secret>}
  # Webhook and bot URLs whose path is the secret.
  word=${word//(#b)(hooks.slack.com\/services\/)[A-Za-z0-9\/]##/${match[1]}<secret>}
  word=${word//(#b)(\/bot)[0-9]##:[A-Za-z0-9_-](#c20,)/${match[1]}<secret>}
  [[ $word != $before ]] && _zac_redact_found+=("url $2 url")
  before=$word
  # name=value inside a word, as in `--set db.password=x`, `-e API_TOKEN=x` or `--from-literal=secret=x`.
  word=${word//(#b)((#i)[A-Za-z0-9_.-]#${~names}[A-Za-z0-9_.-]#=)[^&[:space:],;\'\"<]##/${match[1]}<secret>}
  # The short names count only as a whole part: DB_PASS=, MYSQL_PWD=, become_pass=, pw=.
  word=${word//(#b)((#i)[-_.=](pass|pwd|pw)=)[^&[:space:],;\'\"<]##/${match[1]}<secret>}
  [[ $word == (#b)((#i)(pass|pwd|pw)=)[^\<]* ]] && word="${match[1]}<secret>"
  # "name": "value" in a JSON body, with the quotes plain or escaped as \".
  word=${word//(#b)((#i)(\\|)[\"\'][A-Za-z0-9_.-]#(${~names}|pass|pwd)[A-Za-z0-9_.-]#(\\|)[\"\'][[:space:]]#:[[:space:]]#(\\|)[\"\'])[^\"\'\\<]##/${match[1]}<secret>}
  # `Bearer x`, `Basic x`, `token x` inside a quoted argument.
  word=${word//(#b)((#i)(bearer|basic|token) )[A-Za-z0-9._~+\/=-](#c8,)/${match[1]}<token>}
  [[ $word != $before ]] && _zac_redact_found+=("name $2 pair")
  REPLY=$word
}

# _zac_redact_text TEXT: sets REPLY to free text, such as a request typed after `#`, with what looks like a secret
# replaced: a word shaped like a key, and a value-like word after `password`, `token`, `key` and the like.
_zac_redact_text() {
  emulate -L zsh
  setopt extendedglob
  local word naming='(password|passwd|passphrase|token|secret|key|pwd|pass|pw|apikey|api[-_]key|bearer)'
  # Words that follow `password is` in ordinary speech, and are not a value.
  local plain='(wrong|expired|invalid|missing|not|required|incorrect|empty|set|unset|too|stored|the|a|an|being|correct|valid|ok|needed|used|rejected|null|blank|hidden|encrypted|leaked|old|new|rotated|changed|weak|strong|in|on|for|what|where|how|why)'
  local -a out
  # 0 nothing expected; 1 after a naming word; 2 after a naming word joined by `is`, `:` or `=`.
  local -i after=0
  for word in ${(s: :)1}; do
    if _zac_looks_like_key ${word%%[.,;:]}; then
      out+=('<secret>'); after=0
      continue
    fi
    # name=value or name:value written as one word.
    if [[ $word == (#b)((#i)${~naming}[=:])(?*) ]]; then
      out+=("${match[1]}<secret>"); after=0
      continue
    fi
    if (( after == 2 )) && [[ ${(L)word%%[.,;:?!]} != ${~plain} ]]; then
      out+=('<secret>'); after=0
      continue
    fi
    # Straight after a naming word, a word is a value when it has a digit, mixed case or is long.
    if (( after == 1 )) && [[ $word == *[0-9]* || ( $word == *[a-z]* && $word == *[A-Z]* ) || $#word -ge 12 ]]; then
      out+=('<secret>'); after=0
      continue
    fi
    if [[ ${word%%[:=]} == (#i)${~naming} ]]; then
      if [[ $word == *[:=] ]]; then after=2; else after=1; fi
    elif (( after == 1 )) && [[ $word == (is|=|:) ]]; then
      after=2
    else
      after=0
    fi
    out+=($word)
  done
  _zac_redact_keys_inside ${(j: :)out}
  return 0
}

# Prefixes that generated keys and tokens start with.
typeset -g _ZAC_KEY_PREFIX='(sk-|sk_live_|pk_live_|rk_live_|ghp_|gho_|ghs_|ghu_|github_pat_|glpat-|xox[abprs]-|AKIA|ASIA|AIza|hf_|npm_|shpat_|dop_v1_|SG.|eyJ|hvs.|ya29.)'

# _zac_looks_like_key WORD: succeeds for a word shaped like a generated key or token.
_zac_looks_like_key() {
  emulate -L zsh
  setopt extendedglob
  local bare=$1
  [[ $bare == ${~_ZAC_KEY_PREFIX}[A-Za-z0-9_.+/=-](#c12,) \
     || $bare == [0-9a-fA-F](#c32,) \
     || $bare == *'-----BEGIN'* \
     || ( $bare == [A-Za-z0-9_+/=-](#c40,) && $bare == *[0-9]* && $bare == *[A-Za-z]* && $bare != */*/* ) \
     || ( $bare == [A-Za-z0-9_+/=-](#c20,) && $bare == *[0-9]* && $bare == *[a-z]* && $bare == *[A-Z]* && $bare != */* ) ]]
}
