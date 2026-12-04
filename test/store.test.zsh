zmodload zsh/datetime
export ZAC_DATA_DIR=$(mktemp -d) ZAC_FAKE_DIR=$(mktemp -d)
trap 'rm -rf -- $ZAC_DATA_DIR' EXIT
dir=$ZAC_DATA_DIR
alias k=kubectl
rows_in() { local -a rows; rows=("${(@f)$(<$dir/$1)}"); REPLY=$#rows }
column() { local -a rows; rows=("${(@f)$(<$dir/$1)}"); REPLY=${(j:;:)${(@)rows#*$'\t'}} }

_zac_record 'k --context west-prod -n shop logs svc/checkout --since=1h # note' 0 2 /work
column commands.tsv
ok 'command is stored under the real tool, without its comment' "$REPLY" $'0\t2\t/work\tkubectl --context west-prod -n shop logs svc/checkout --since=1h'
column templates.tsv
ok 'template is stored' "$REPLY" 'kubectl --context {k8s.context} -n {k8s.namespace} logs svc/{k8s.service} --since={kubectl:--since}'
column values.tsv
ok 'values are stored with what they were seen with' "$REPLY" $'k8s.context\twest-prod\tk8s.namespace=shop,k8s.service=checkout;k8s.namespace\tshop\tk8s.context=west-prod,k8s.service=checkout;k8s.service\tcheckout\tk8s.context=west-prod,k8s.namespace=shop'
ok 'the last command is remembered' "${(j:|:)_zac_last}" 'kubectl --context west-prod -n shop logs svc/checkout --since=1h|0'
ok 'files are private' "$(stat -f %Lp $dir/commands.tsv) $(stat -f %Lp $dir)" '600 700'

_zac_record 'kubectl --context nope get pods' 1 0 /work
rows_in templates.tsv
ok 'a failed command adds no template' "$REPLY" 1
ok 'but it is the last command' "${(j:|:)_zac_last}" 'kubectl --context nope get pods|1'

lines() { REPLY=$(wc -l < $dir/commands.tsv); REPLY=${REPLY// /} }
_zac_record ' secret thing' 0 0 /work;         lines; ok 'leading space is not stored' "$REPLY" 2
_zac_record '# just a note' 0 0 /work;         lines; ok 'a comment is not stored' "$REPLY" 2
_zac_record $'echo a\necho b' 0 0 /work;       lines; ok 'more than one line is not stored' "$REPLY" 2
_zac_record 'curl -u bob:pw https://x.test/a' 0 0 /work
column commands.tsv
ok 'secrets never reach the file' "${REPLY##*;}" $'0\t0\t/work\tcurl -u <credentials> https://x.test/a'
[[ "$(<$dir/commands.tsv)$(<$dir/values.tsv)$(<$dir/templates.tsv)" == *bob:pw* ]]; ok 'not in any file' "$?" 1

# A confirmed suggestion that works.
_zac_pair_watch 'list pods' 'kubectl get pods'
_zac_record 'ls' 0 0 /work
_zac_record 'kubectl get pods' 0 0 /work
column pairs.tsv
ok 'working suggestion is a good pair' "$REPLY" $'good\tlist pods\tkubectl get pods'

# One that fails, then the user corrects it.
_zac_pair_watch 'logs of api' 'kubectl logs api'
_zac_record 'kubectl logs api' 1 0 /work
_zac_record 'ls' 0 0 /work
_zac_record 'kubectl logs deploy/api' 0 0 /work
column pairs.tsv
ok 'failure then correction' "${REPLY#*;}" $'bad\tlogs of api\tkubectl logs api;good\tlogs of api\tkubectl logs deploy/api'

# A suggestion that is never run is forgotten.
_zac_pair_watch 'never run' 'kubectl get nodes'
_zac_record 'ls' 0 0 /work; _zac_record 'ls' 0 0 /work; _zac_record 'ls' 0 0 /work
_zac_record 'kubectl get nodes' 0 0 /work
rows_in pairs.tsv
ok 'no pair for a stale suggestion' "$REPLY" 3

# Context for a request.
_zac_record 'kubectl --context west-staging -n web get pods' 0 0 /work
_zac_record 'ssh build01' 0 0 /work
_zac_context 'kubectl --context' 'use west prod context and check checkout svc error logs'
block=$REPLY
has() { [[ $block == *$2* ]]; ok "context: $1" "$?" 0 }
hasnt() { [[ $block == *$2* ]]; ok "context: $1" "$?" 1 }
has 'recent commands' 'exit 0: ssh build01'
has 'the context the request names' 'k8s.context: west-prod (seen with k8s.namespace=shop,k8s.service=checkout)'
has 'the service the request names' 'k8s.service: checkout (seen with k8s.context=west-prod,k8s.namespace=shop)'
has 'other values are listed apart' $'Other values used most:\n'
has 'a matching template' '- kubectl --context {k8s.context} -n {k8s.namespace} logs svc/{k8s.service} --since={kubectl:--since}'
has 'a related earlier command' '- kubectl --context west-prod -n shop logs svc/checkout --since=1h'
hasnt 'failed commands are not offered as related' $'related:\n- kubectl --context nope'
hasnt 'no secret' 'bob'

_zac_context '' 'logs of api'
block=$REPLY
has 'the failed answer for the same request' $'do not repeat them:\n- kubectl logs api\n'
has 'the answer that worked' '"logs of api" -> kubectl logs deploy/api'

_zac_words 'Use the WEST prod context, and look at pay-gate!'
ok 'words' "${(j: :)reply}" 'west prod context look pay gate'

ZAC_DATA_DIR=$dir/empty
_zac_context '' 'anything at all'
ok 'an empty store gives an empty block' "$REPLY" ''
ZAC_DATA_DIR=$dir

# Trimming keeps the newest rows.
_ZAC_STORE_MAX_LINES=10 _ZAC_STORE_KEEP_LINES=4
for i in {1..12}; do _zac_store_append trim.tsv $i; done
_zac_store_trim
ok 'trim keeps the newest' "$(<$dir/trim.tsv)" $'9\n10\n11\n12'

# Kubernetes context names from this machine (the stand-in kubectl in tests), best match first.
ZAC_DATA_DIR=$dir/kube
kube() { _zac_context "$1" "$2"; block=$REPLY; listed=(${${(M)${(f)block}:#- fixture-*}#- }) ; listed+=(${${(M)${(f)block}:#- kind-*}#- }) }
order() { REPLY=${(j:,:)${(M)${(f)block}:#- (fixture|kind|platform)-*}}; REPLY=${REPLY//- /} }
kube '' 'find west prod namespaces'; order
ok 'contexts that match more of the request come first; ties go to the one most like the current' "$REPLY" \
  'fixture-west-prod,fixture-west-prod-fqdn,platform-west-prod,fixture-west-staging (current),fixture-east-prod,kind-local'
kube '' 'find west prod namespaces'; first=$block
kube '' 'find west prod namespaces'
ok 'the same request gives the same list' "$block" "$first"
_zac_record 'kubectl --context platform-west-prod get pods' 0 0 /work
_zac_record 'kubectl --context platform-west-prod get nodes' 0 0 /work
kube '' 'find west prod namespaces'; order
ok 'among equal matches the one this user runs most comes first' "${REPLY%%,*}" 'platform-west-prod (used 2 times)'
kube '' 'list all pods'
has 'a kubernetes word is enough' '- fixture-west-staging (current)'
kube 'kubectl get' 'everything'
has 'a kubectl draft is enough' '- kind-local'
kube '' 'run the unit tests against the west database'; order
[[ $REPLY == *platform-west-prod* && $REPLY == *fixture-west-staging* && $REPLY != *east* && $REPLY != *kind* ]]
ok 'a request that is not about kubernetes gets only the contexts it names' "$?" 0
ZAC_DATA_DIR=$dir/empty
kube '' 'show disk usage'
ok 'an unrelated request lists none' "$block" ''
_ZAC_K8S_CONTEXTS_MAX=2
kube '' 'pods in east'; order
ok 'a long list is cut to the named and current ones' "$REPLY" 'fixture-east-prod,fixture-west-staging (current)'
_ZAC_K8S_CONTEXTS_MAX=40
ZAC_LOCAL_NAMES=0
kube '' 'list all pods'
ok 'reading local names can be switched off' "$block" ''
unset ZAC_LOCAL_NAMES
calls=$(<$ZAC_FAKE_DIR/kubectl-calls)
[[ -z ${(M)${(f)calls}:#^(config get-contexts -o name|config current-context)} ]]; ok 'only the two local lookups are ever run' "$?" 0

# Tools that handle secrets are never recorded.
ZAC_DATA_DIR=$dir/never
_zac_record 'pass show bank/login' 0 0 /work
_zac_record 'export OPENAI_API_KEY=sk-live-abcdefghijkl' 0 0 /work
_zac_record 'typeset -x TOKEN=abc' 0 0 /work
_zac_record 'op item get Database --fields password' 0 0 /work
_zac_record '/usr/bin/security find-generic-password -s x -w' 0 0 /work
ZAC_NEVER_RECORD='mysecrettool other'
_zac_record 'mysecrettool reveal' 0 0 /work
[[ -e $dir/never/commands.tsv ]]; ok 'secret tools leave no record' "$?" 1
ok 'the last command is kept without its arguments' "${(j:|:)_zac_last}" 'mysecrettool {not recorded}|0'

# Forgetting.
_zac_record 'ls' 0 0 /work
out=$(zac forget)
[[ -z $(print -l $dir/never/*(N)) ]]; ok 'forget removes the records' "$?" 0

# Stored text is data. A command substitution inside a recorded command must never run when it is read back.
ZAC_DATA_DIR=$dir/inert
marker=$dir/ran-by-accident
_zac_record "kubectl --context \$(touch $marker.context) get pods" 0 0 /work
_zac_record "docker run \$(touch $marker.template) image" 0 0 /work
_zac_record "echo \`touch $marker.backtick\`" 0 0 /work
_zac_record "ssh 'host[\$(touch $marker.subscript)]'" 0 0 /work
_zac_record "kubectl --context 'a[1]' get pods" 0 0 /work
errors=$( { _zac_context 'kubectl get' 'docker pods context echo ssh host' >/dev/null } 2>&1 )
ran=($marker.*(N))
ok 'nothing stored is executed when the context is built' "$#ran" 0
ok 'and odd characters cause no errors' "$errors" ''

# Secret tools behind a wrapper or in a pipeline are not recorded either.
ZAC_DATA_DIR=$dir/never2
_zac_record 'sudo security add-generic-password -s x -w hunter2' 0 0 /work
_zac_record 'command vault login hunter2token' 0 0 /work
_zac_record 'echo hunter2 | pass insert -e site' 0 0 /work
_zac_record 'FOO=1 sudo -E op read op://x/y' 0 0 /work
[[ -e $dir/never2/commands.tsv ]]; ok 'secret tools behind sudo, command or a pipe leave no record' "$?" 1
_zac_record 'sudo ls /root' 0 0 /work
ok 'an ordinary command behind sudo is recorded' "$(cut -f5 $dir/never2/commands.tsv)" 'sudo ls /root'
_zac_pair_watch 'use token ghp_abcdefghijklmnopqrstuvwx012345' 'ls'
_zac_record 'ls' 0 0 /work
[[ "$(<$dir/never2/pairs.tsv)" == *ghp_* ]]; ok 'a secret in the request is not stored with the pair' "$?" 1

# Forgetting removes everything the plugin wrote, including half-written files and its markers.
ZAC_DATA_DIR=$dir/forget
_zac_record 'ls' 0 0 /work
: > $dir/forget/commands.tsv.tmp.123
: > $dir/forget/history-imported
: > $dir/forget/notice-shown
out=$(zac forget)
left=($dir/forget/*(N))
ok 'forget leaves nothing behind' "${(j: :)left:t}" ''

# Second review: a secret tool anywhere on the line stops the line being recorded.
ZAC_DATA_DIR=$dir/never3
for line in 'sudo -u bob security add-generic-password -s s -a a -w hunter2X' 'nice -n 5 vault login hunter2X' \
            'watch -n 1 vault kv get hunter2X' '(vault login hunter2X)' 'ssh h vault login hunter2X' \
            'ssh h "vault login hunter2X"' 'kubectl exec p -- vault login hunter2X' 'if true; then vault login hunter2X; fi' \
            'zac forget'; do
  _zac_record $line 0 0 /work
done
[[ -e $dir/never3/commands.tsv ]]; ok 'a secret tool behind flags, brackets, ssh or quotes leaves no record' "$?" 1

_zac_never_record echo '$(pass show a)'; ok 'a secret tool inside a command substitution is seen' "$?|$REPLY" '0|pass'
_zac_never_record ls passwords;          ok 'a word that only starts with the name is not' "$?" 1
