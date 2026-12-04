zmodload zsh/datetime
export ZAC_DATA_DIR=$(mktemp -d)/data
out=$(zac help);                 ok 'help exits cleanly' "$?" 0
[[ $out == *'zac <command>'* && $out == *scan* && $out == *show* && $out == *log* && $out == *forget* ]]; ok 'help lists the commands' "$?" 0
out=$(zac);                      [[ $out == *'zac <command>'* ]]; ok 'no command prints the help' "$?" 0
out=$(zac nonsense 2>&1);        ok 'an unknown command is refused' "$?" 2
[[ $out == *'unknown command: nonsense'* ]]; ok 'and named' "$?" 0
out=$(zac log);                  ok 'log with nothing logged' "$out" 'zsh-ai-autocomplete: no requests logged yet'
out=$(zac show '# list files');  [[ $out == *'Request: list files'* ]]; ok 'show reaches the request preview' "$?" 0
_zac_record 'ls' 0 0 /work
out=$(zac forget);               [[ -e $ZAC_DATA_DIR/commands.tsv ]]; ok 'forget reaches the store' "$?" 1
