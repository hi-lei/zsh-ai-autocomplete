_zac_json_string $'a "b" \\ c\n\td\x01e'
ok 'string is escaped' "$REPLY" '"a \"b\" \\ c\n\td e"'
_zac_json_string ''
ok 'empty string' "$REPLY" '""'

doc='{"choices":[{"message":{"content":"hello \"x\"\nline"}}],"n":3,"nil":null}'
_zac_json_get $doc choices 0 message content
ok 'nested string is read' "$REPLY" $'hello "x"\nline'
_zac_json_get $doc n;            ok 'number is read as text' "$REPLY" 3
_zac_json_get $doc missing;      ok 'missing key fails' "$?$REPLY" 1
_zac_json_get $doc nil;          ok 'null fails' "$?$REPLY" 1
_zac_json_get 'not json' a;      ok 'invalid json fails' "$?$REPLY" 1

_zac_json_string $'tricky \\" é 中文'
_zac_json_get "{\"k\":$REPLY}" k
ok 'what is built can be read back' "$REPLY" $'tricky \\" é 中文'

# Without jq, macOS's plutil reads the answer.
if (( $+commands[plutil] )); then
  REPLY=$(unset 'commands[jq]'; _zac_json_get $doc choices 0 message content; print -r -- "$REPLY")
  ok 'plutil reads a nested string' "$REPLY" $'hello "x"\nline'
  REPLY=$(unset 'commands[jq]'; _zac_json_get $doc missing; print -r -- "$?$REPLY")
  ok 'plutil fails on a missing key' "$REPLY" 1
fi
