zmodload zsh/datetime
export ZAC_FAKE_DIR=$(mktemp -d) ZAC_DATA_DIR=$(mktemp -d)
trap 'rm -rf -- $ZAC_FAKE_DIR $ZAC_DATA_DIR' EXIT
ZAC_CURL=$ZAC_ROOT/test/fake-curl
ZAC_MODEL=test-model
ZAC_BASE_URL=https://model.example.test/v1/
ZAC_API_KEY=REPLACE_ME_TEST_KEY
fake() { rm -f $ZAC_FAKE_DIR/{response,status,exit,delay}; local name; for name in "$@"; do print -r -- ${name#*=} > $ZAC_FAKE_DIR/${name%%=*}; done }
content() { _zac_json_string "$1"; print -r -- "{\"choices\":[{\"message\":{\"content\":$REPLY}}]}" }
ask() { REPLY=$(_zac_model_ask "$@"); REPLY=${REPLY//$_ZAC_FIELD/|} }

fake
ask ask 'kubectl --context' 'pods in prod'
ok 'a command comes back' "$REPLY" 'ok|kubectl get pods|read'
body=$(<$ZAC_FAKE_DIR/body)
_zac_json_get $body model;                 ok 'the model is named' "$REPLY" test-model
_zac_json_get $body temperature;           ok 'temperature is zero' "$REPLY" 0
_zac_json_get $body max_tokens;            ok 'the answer size is capped' "$REPLY" 300
_zac_json_get $body messages 1 content
[[ $REPLY == *$'Draft: kubectl --context\nRequest: pods in prod'* ]]; ok 'draft and request are sent' "$?" 0
ok 'the key travels in a header file' "$(<$ZAC_FAKE_DIR/header)" 'Authorization: Bearer REPLACE_ME_TEST_KEY'
[[ "$(<$ZAC_FAKE_DIR/args)" == *REPLACE_ME_TEST_KEY* ]]; ok 'the key is not an argument' "$?" 1
[[ "$(<$ZAC_FAKE_DIR/args)" == *'https://model.example.test/v1/chat/completions'* ]]; ok 'the url is built once' "$?" 0
[[ "$(<$ZAC_FAKE_DIR/args)" == *$'--max-time\n6\n'* ]]; ok 'there is a time limit' "$?" 0

ask ask '' 'pods' 'kubectl get pods' 'kubectl get po'
_zac_json_get "$(<$ZAC_FAKE_DIR/body)" messages 1 content
[[ $REPLY == *$'Do not answer with any of these again:\n- kubectl get pods\n- kubectl get po'* ]]; ok 'rejected answers are listed' "$?" 0

fake "response=$(content '```json
{"command": " ls -la ", "risk": "read"}
```')"
ask ask '' 'list';                         ok 'fenced answer is read and trimmed' "$REPLY" 'ok|ls -la|read'
fake "response=$(content '{"command": "rm -rf build", "risk": "write", "note": ""}')"
ask ask '' 'clean';                        ok 'risk is passed on' "$REPLY" 'ok|rm -rf build|write'
fake "response=$(content '{"command": "ls"}')"
ask ask '' 'list';                         ok 'missing risk is unknown' "$REPLY" 'ok|ls|unknown'
fake "response=$(content '{"command": "", "risk": "read", "note": "that is a question, not a command"}')"
ask ask '' 'what is love';                 ok 'no command gives the note' "$REPLY" 'note|that is a question, not a command'
fake "response=$(content 'Sure! Try ls.')"
ask ask '' 'list';                         ok 'prose is an error' "$REPLY" "error|the model's answer was not a command"
fake 'response=not json at all'
ask ask '' 'list';                         ok 'unreadable reply is an error' "$REPLY" 'error|the model service sent an answer this plugin cannot read'
fake 'status=401' 'response={"error":{"message":"bad key"}}'
ask ask '' 'list';                         ok 'http error with its message' "$REPLY" 'error|the model service answered 401: bad key'
fake 'status=500' 'response=oops'
ask ask '' 'list';                         ok 'http error without a message' "$REPLY" 'error|the model service answered 500'
fake 'exit=28'
ask ask '' 'list';                         ok 'timeout' "$REPLY" 'error|no answer within 6 s'
fake 'exit=6'
ask ask '' 'list';                         ok 'unreachable' "$REPLY" 'error|could not reach model.example.test (curl exit 6)'

fake
ZAC_API_KEY=
ask ask '' 'list';                         ok 'no key' "$REPLY" 'error|no API key: set ZAC_API_KEY or ZAC_API_KEY_COMMAND'
ZAC_API_KEY_COMMAND='print " REPLACE_ME_FROM_COMMAND "'
ask ask '' 'list';                         ok 'key from a command' "$REPLY|$(<$ZAC_FAKE_DIR/header)" 'ok|kubectl get pods|read|Authorization: Bearer REPLACE_ME_FROM_COMMAND'
ZAC_MODEL=
ask ask '' 'list';                         ok 'no model' "$REPLY" 'error|set ZAC_MODEL to the model to ask'
ZAC_MODEL=test-model

# Fixing the last command.
_zac_last=()
ask fix '' '';                             ok 'nothing ran yet' "$REPLY" 'note|the last command did not fail'
_zac_last=('ls' 0)
ask fix '' '';                             ok 'the last command worked' "$REPLY" 'note|the last command did not fail'
_zac_last=('kubectl get pdo' 1)
rm -f $ZAC_FAKE_DIR/calls
ask fix '' ''
_zac_json_get "$(<$ZAC_FAKE_DIR/body)" messages 1 content
[[ $REPLY == *$'The last command failed.\nCommand: kubectl get pdo\nExit status: 1'* ]]; ok 'the failed command and status are sent' "$?" 0

# A mistyped command name is fixed here, with no model call.
mygreatcmd() { : }
rm -f $ZAC_FAKE_DIR/calls
_zac_last=('mygreatcdm --flag x' 127); ask fix '' ''; ok 'swapped letters' "$REPLY" 'ok|mygreatcmd --flag x|unknown'
_zac_last=('mygreatcm' 127);           ask fix '' ''; ok 'dropped letter' "$REPLY" 'ok|mygreatcmd|unknown'
_zac_last=('mygreatcmdd a' 127);       ask fix '' ''; ok 'extra letter' "$REPLY" 'ok|mygreatcmd a|unknown'
_zac_last=('mygreatcmx a' 127);        ask fix '' ''; ok 'wrong letter' "$REPLY" 'ok|mygreatcmd a|unknown'
ok 'none of those called the model' "$(cat $ZAC_FAKE_DIR/calls 2>/dev/null)" ''
_zac_last=('zzqqxxyy-nothing-like-it' 127); ask fix '' ''
ok 'an unknown name goes to the model' "$REPLY|$(<$ZAC_FAKE_DIR/calls)" 'ok|kubectl get pods|read|1'

# An empty draft must not shift the request into the draft's place.
_zac_store_append pairs.tsv 1 bad 'list things' 'kubectl get bad'
fake
ask ask '' 'list things'
_zac_json_get "$(<$ZAC_FAKE_DIR/body)" messages 1 content
[[ $REPLY == *$'do not repeat them:\n- kubectl get bad'* ]]; ok 'a failed answer is found with an empty draft' "$?" 0

# Seeing what would be sent, and sending less.
ZAC_DATA_DIR=$(mktemp -d)
_zac_record 'ssh deploy@build01.example.test uptime' 0 0 /work
rm -f $ZAC_FAKE_DIR/calls
shown=$(zac show '# uptime of build01')
[[ $shown == *'ssh.host: build01.example.test'* && $shown == *'Request: uptime of build01'* ]]; ok 'show-request prints what would be sent' "$?" 0
[[ $shown == *'To: https://model.example.test/v1/chat/completions  model: test-model'* ]]; ok 'and where to' "$?" 0
ok 'show-request sends nothing' "$(cat $ZAC_FAKE_DIR/calls 2>/dev/null)" ''
zac show 'ls -la' 2>/dev/null; ok 'show-request refuses a line that is not a request' "$?" 1
shown=$(zac show 'curl -u bob:hunter2 https://x.test # make it a POST')
[[ $shown == *hunter2* ]]; ok 'a secret typed in the draft is not sent' "$?" 1
[[ $shown == *'Draft: curl -u <credentials> https://x.test'* ]]; ok 'the draft is sent redacted' "$?" 0
ZAC_SEND=request
shown=$(zac show '# uptime of build01')
[[ $shown == *build01.example.test* || $shown == *Folder:* || $shown == *'Last commands'* ]]; ok 'SEND=request sends nothing recorded' "$?" 1
[[ $shown == *'Request: uptime of build01'* ]]; ok 'but still the request' "$?" 0
unset ZAC_SEND

# The request text is cleaned before it is sent or shown.
shown=$(zac show '# call the api with token ghp_abcdefghijklmnopqrstuvwx012345 and password hunter2')
[[ $shown == *ghp_* || $shown == *hunter2* ]]; ok 'a secret typed in the request is not sent' "$?" 1
[[ $shown == *'Request: call the api with token <secret> and password <secret>'* ]]; ok 'the rest of the request is' "$?" 0
# Sending only the request means a fix, which needs the last command, cannot be asked for.
ZAC_SEND=request
_zac_last=('kubectl get podz' 1)
rm -f $ZAC_FAKE_DIR/calls
ask fix '' ''
[[ $REPLY == note\|* && $REPLY != *podz* ]]; ok 'with ZAC_SEND=request a fix sends nothing' "$?" 0
ok 'and makes no call' "$(cat $ZAC_FAKE_DIR/calls 2>/dev/null)" ''
unset ZAC_SEND
# A trailing comment in the model's answer is dropped.
fake "response=$(content '{"command": "ls -la  # looks harmless <a>", "risk": "read"}')"
ask ask '' 'list';                         ok 'a comment in the answer is removed' "$REPLY" 'ok|ls -la|read'

# Credentials in the endpoint URL never reach an error message or the log.
ZAC_DATA_DIR=$(mktemp -d)
ZAC_BASE_URL=https://user:REPLACE_ME_URLPW@model.example.test/v1
fake 'exit=6'
ask ask '' 'list'
ok 'the host is named without the credentials' "$REPLY" 'error|could not reach model.example.test (curl exit 6)'
[[ "$(<$ZAC_DATA_DIR/log.tsv)" == *REPLACE_ME_URLPW* ]]; ok 'and they are not in the log' "$?" 1
shown=$(zac show '# list')
[[ $shown == *REPLACE_ME_URLPW* ]]; ok 'nor in what zac show prints' "$?" 1
ZAC_BASE_URL=https://model.example.test/v1/
fake
ask ask '' 'list'
[[ "$(<$ZAC_FAKE_DIR/args)" == $'-q\n'* ]]; ok 'curl is told to ignore a personal curlrc' "$?" 0

# Second review: an answer may not carry a line break, a control character or hidden text into the line.
ZAC_DATA_DIR=$(mktemp -d)
fake "response=$(content '{"command": "echo '"'"'a\ntouch M2 #'"'"'", "risk": "read"}')"
ask ask '' 'say a';                        ok 'a line break inside quotes is refused' "$REPLY" 'error|the model answered with more than one line'
fake "response=$(content '{"command": "ls \u001b]0;x\u0007", "risk": "read"}')"
ask ask '' 'list';                         ok 'a control character is refused' "$REPLY" 'error|the model answered with control characters'
fake "response=$(content '{"command": "ls ‮/tmp", "risk": "read"}')"
ask ask '' 'list';                         ok 'hidden direction marks are refused' "$REPLY" 'error|the model answered with hidden characters'
shown=$(ZAC_SEND=request; _zac_last=('kubectl get podz' 1); zac show '#')
[[ $shown == *podz* ]]; ok 'zac show for a fix under ZAC_SEND=request shows no command' "$?" 1
# The log shows fewer entries than asked for, and makes escape sequences visible.
ZAC_DATA_DIR=$(mktemp -d)
_zac_log request id1 ask m 5 ok 'sent text' $'answer \e]0;x\a end'
out=$(zac log)
[[ $out == *'sent text'* ]]; ok 'zac log shows a single logged request' "$?" 0
[[ $out == *$'\e'* ]]; ok 'and no raw escape character' "$?" 1
