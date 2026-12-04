# Text from history, from the store and from the model is data. Nothing in it may run while the plugin reads,
# cleans, classifies, templates or counts it. Each case hides a `touch` where zsh could be tricked into running it.
zmodload zsh/datetime
home=$(mktemp -d)
export ZAC_DATA_DIR=$home/data ZAC_FAKE_DIR=$home/fake
mkdir -p $ZAC_FAKE_DIR
m=$home/ran
typeset -a traps=(
  "kubectl --context \$(touch $m.1) get pods"
  "kubectl -n '\$(touch $m.2)' logs svc/\$(touch $m.3)"
  "docker run \`touch $m.4\` image"
  "ssh 'host[\$(touch $m.5)]' uptime"
  "'tool[\$(touch $m.6)]' --flag value"
  "mytool '--flag[\$(touch $m.7)]' ghp_abcdefghijklmnopqrstuvwx012345"
  "curl -H 'X[\$(touch $m.8)]: Bearer abcdefgh12345678' https://\$(touch $m.9).example.test/a"
  "git checkout 'b[\$(touch $m.10)]'"
  "export 'N[\$(touch $m.11)]=1' A=\$(touch $m.12)"
  "x[\$(touch $m.13)]=1 ls"
  "kubectl get pods -n a[1] --context b[\$((1+1))]"
)
check() { local -a ran; ran=($m.*(N)); ok "$1" "${(j: :)ran:t}" '' }

for line in $traps; do _zac_redact $line; done;                       check 'redaction runs nothing'
for line in $traps; do _zac_template $line; done;                     check 'templating runs nothing'
for line in $traps; do _zac_safety $line; done;                       check 'the safety check runs nothing'
for line in $traps; do _zac_request_parse "$line # explain"; done;    check 'request parsing runs nothing'
for line in $traps; do _zac_record $line 0 0 /work; done;             check 'recording runs nothing'
_zac_context 'kubectl get' 'docker pods context ssh host curl git mytool tool' >/dev/null
check 'building the context runs nothing'
_zac_model_user_text ask "kubectl \$(touch $m.20)" "pods \$(touch $m.21) \`touch $m.22\`" "x \$(touch $m.23)" >/dev/null
check 'building the request text runs nothing'
print -rl -- $traps > $home/history
zac scan --history $home/history --yes >/dev/null 2>&1;            check 'the scan runs nothing'
cp $home/history $home/h
zac scan --history $home/h --clean-history replace --yes >/dev/null 2>&1; check 'cleaning the history runs nothing'
_zac_log request "id[\$(touch $m.30)]" ask m 1 ok "sent \$(touch $m.31)" "answer \`touch $m.32\`"
zac log 5 >/dev/null;                                              check 'the log runs nothing'
zac show "kubectl \$(touch $m.40) # pods \$(touch $m.41)" >/dev/null; check 'show-request runs nothing'
_zac_hold_note "curl <token> \$(touch $m.50)" "r \$(touch $m.51)";    check 'the note for a held command runs nothing'
_zac_fix_not_found "kubectl[\$(touch $m.60)] x";                      check 'fixing a command name runs nothing'
