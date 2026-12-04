# JSON in and out. Building is done here; reading is left to jq or plutil, whichever the machine has.

# _zac_json_string TEXT: sets REPLY to TEXT as a JSON string literal.
_zac_json_string() {
  emulate -L zsh
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\t'/\\t}
  s=${s//$'\r'/\\r}
  s=${s//[$'\x01'-$'\x1f']/ }
  REPLY="\"$s\""
}

# _zac_json_get JSON KEY...: sets REPLY to the string at that path; fails when the path is missing or JSON is invalid.
# A numeric KEY is an array index.
_zac_json_get() {
  emulate -L zsh
  local json=$1 key keys
  shift
  REPLY=
  if (( $+commands[jq] )); then
    for key in "$@"; do
      if [[ $key == <-> ]]; then keys+=",$key"; else _zac_json_string $key; keys+=",$REPLY"; fi
    done
    REPLY=$(print -r -- $json | command jq -er --argjson p "[${keys#,}]" 'getpath($p) | select(. != null) | tostring' 2>/dev/null) || { REPLY=; return 1 }
  elif (( $+commands[plutil] )); then
    REPLY=$(print -r -- $json | command plutil -extract ${(j:.:)@} raw -o - - 2>/dev/null) || { REPLY=; return 1 }
  else
    return 1
  fi
}
