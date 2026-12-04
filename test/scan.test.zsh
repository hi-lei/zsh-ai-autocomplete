zmodload zsh/datetime
home=$(mktemp -d)
export ZAC_DATA_DIR=$home/data
hist=$home/history
print -r -- $': 1700000000:0;kubectl --context hist-prod -n hist-ns get pods
: 1700000001:0;ssh deploy@hist-host uptime
: 1700000002:0;mysql -u root -phello shop
: 1700000003:0;curl -H "Authorization: Bearer abcdefgh12345678" https://api.example.test/v1
: 1700000004:0;git clone https://bob:pw123@git.example.test/a/b.git
: 1700000005:0;export OPENAI_API_KEY=sk-abcdefghijklmnop1234
: 1700000006:0;export EDITOR=vim
: 1700000007:0;mytool --cfg ghp_abcdefghijklmnopqrstuvwx012345 run
: 1700000008:0;mytool --cfg plainword run
: 1700000009:0; echo leading space secret
: 1700000010:0;echo first \\\\
second line
: 1700000011:0;ls -la' > $hist
before=$(<$hist)

out=$(print n | zac scan --history $hist)
has() { [[ $out == *$2* ]]; ok "$1" "$?" 0 }
hasnt() { [[ $out == *$2* ]]; ok "$1" "$?" 1 }
has 'says where it ran' 'history lines checked on this machine. Nothing was sent anywhere.'
has 'counts the lines with a secret' '5 lines hold what looks like a secret'
has 'a password at a known flag' 'password or token given to a flag'
has 'with a masked sample' 'mysql -u root -p<password> shop'
has 'a header' 'token in a header'
has 'a url' 'git clone https://<credentials>@git.example.test/a/b.git'
has 'an exported key' 'secret in an export'
has 'a key-shaped word' 'word shaped like a key'
has 'the flag that carried it' $'masked from now on whatever the value looks like:\n  mytool --cfg'
has 'how to clean the history file' 'zac scan --clean-history replace'
hasnt 'no secret is shown' 'hello shop'
hasnt 'nor a key' 'ghp_abcdefghijklmnopqrstuvwx012345'
hasnt 'nor a token' 'abcdefgh12345678'
has 'declining stores nothing' 'Nothing was stored.'
[[ -e $home/data/commands.tsv ]]; ok 'no store after declining' "$?" 1

out=$(zac scan --history $hist --yes)
has 'yes builds the copy' 'Done. The cleaned copy is in'
all=$(cat $home/data/*.tsv)
for secret in hello abcdefgh12345678 pw123 sk-abcdefghijklmnop1234 ghp_abcdefghijklmnopqrstuvwx012345 plainword 'leading space'; do
  [[ $all == *$secret* ]]; ok "not in the cleaned copy: $secret" "$?" 1
done
[[ $all == *OPENAI_API_KEY* || $all == *EDITOR* ]]; ok 'exports are not in the copy at all' "$?" 1
ok 'the learned place is saved' "$(<$home/data/secret-flags.tsv)" $'mytool\t--cfg\t<secret>'
stored=$(cut -f5 $home/data/commands.tsv)
[[ $stored == *$'mytool --cfg <secret> run\nmytool --cfg <secret> run'* ]]; ok 'a plain value at the learned place is masked too' "$?" 0
[[ $stored == *'mysql -u root -p<password> shop'* ]]; ok 'commands are kept with placeholders' "$?" 0
values=$(cut -f2,3 $home/data/values.tsv | sort | tr '\t\n' '= ')
ok 'safe values are learned' "$values" 'http.host=api.example.test k8s.context=hist-prod k8s.namespace=hist-ns ssh.host=hist-host '
ok 'the history file is untouched' "$(<$hist)" "$before"
out=$(zac scan --history $hist --yes)
ok 'a second scan does not save the place twice' "$(wc -l < $home/data/secret-flags.tsv | tr -d ' ')" 1

out=$(zac scan --history $home/missing 2>&1); ok 'a missing file is an error' "$?" 1
print -r -- $': 1700000000:0;ls\n: 1700000001:0;git status' > $home/clean
out=$(print n | zac scan --history $home/clean)
has 'a clean history says so' 'No secrets found.'

# Cleaning the history file itself.
cp $hist $home/h1
out=$(print n | zac scan --history $home/h1 --clean-history replace)
ok 'declining leaves the file' "$(<$home/h1)" "$before"
out=$(zac scan --history $home/h1 --clean-history replace --yes)
after=$(<$home/h1)
has 'it says how many lines' '5 lines in'
has 'and warns about open terminals' 'Close your other terminals first'
for secret in hello abcdefgh12345678 pw123 sk-abcdefghijklmnop1234 ghp_abcdefghijklmnopqrstuvwx012345; do
  [[ $after == *$secret* ]]; ok "replaced in the file: $secret" "$?" 1
done
[[ $after == *$': 1700000002:0;mysql -u root -p<password> shop\n'* ]]; ok 'the timestamp and command stay' "$?" 0
[[ $after == *$': 1700000006:0;export EDITOR=vim\n'* ]]; ok 'a harmless export is untouched' "$?" 0
[[ $after == *$': 1700000010:0;echo first \\\\\nsecond line\n'* ]]; ok 'a multi-line command is untouched' "$?" 0
[[ $after == *$': 1700000008:0;mytool --cfg plainword run\n'* ]]; ok 'lines without a secret are untouched' "$?" 0
copies=($home/h1.before-zac-scan.*(N))
ok 'a private copy of the old file is kept' "$#copies|$(stat -f %Lp $copies[1])|$(<$copies[1])" "1|600|$before"
ok 'the file stays private' "$(stat -f %Lp $home/h1)" 600

cp $hist $home/h2
out=$(zac scan --history $home/h2 --clean-history delete --yes)
ok 'delete removes exactly those lines' "$(grep -c . $home/h2)" 8
[[ "$(<$home/h2)" == *mysql* ]]; ok 'the line is gone' "$?" 1
out=$(zac scan --history $home/h2 --clean-history delete --yes)
has 'a cleaned file has nothing left' 'no secrets found in'
out=$(zac scan --history $home/h2 --clean-history shred --yes 2>&1); ok 'an unknown mode is refused' "$?" 2

# A history file that is a symlink stays one when it is cleaned.
mkdir -p $home/real
cp $hist $home/real/history
ln -s real/history $home/h3
out=$(zac scan --history $home/h3 --clean-history replace --yes)
[[ -L $home/h3 ]]; ok 'a symlinked history file is still a symlink' "$?" 0
[[ "$(<$home/real/history)" == *'mysql -u root -p<password> shop'* ]]; ok 'and the file it points to was cleaned' "$?" 0
