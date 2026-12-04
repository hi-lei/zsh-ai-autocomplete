# Decides whether the line is a request for the model.

# _zac_request_parse LINE: sets reply=(KIND DRAFT REQUEST).
#   none  not a request
#   ask   REQUEST is the text after `# `; DRAFT is the command text before it, possibly empty
#   fix   the line is a lone `#`: fix the last command
_zac_request_parse() {
  emulate -L zsh
  setopt extendedglob
  local line=$1 comment draft text
  local -a words
  reply=(none '' '')
  [[ $line == *$'\n'* || $line == [[:space:]]* ]] && return 0
  words=(${(Z:c:)line})
  (( $#words )) || return 0
  comment=$words[-1]
  [[ $comment == '#'* && $line == *$comment ]] || return 0
  draft=${line%$comment}
  draft=${draft%%[[:space:]]##}
  text=${comment#\#}
  if [[ -z ${text//[[:space:]]/} ]]; then
    [[ -z $draft ]] && reply=(fix '' '')
    return 0
  fi
  [[ $text == [[:space:]]* ]] || return 0
  text=${${text##[[:space:]]##}%%[[:space:]]##}
  reply=(ask "$draft" "$text")
}
