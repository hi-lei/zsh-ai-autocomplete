home=$(mktemp -d)
rc=$home/.zshrc
export ZAC_FAKE_DIR=$home/fake; mkdir -p $ZAC_FAKE_DIR
install() { HOME=$home ZDOTDIR=$home ZAC_DATA_DIR=$home/data ZAC_CURL=$ZAC_ROOT/test/fake-curl zsh -f $ZAC_ROOT/install.sh --zshrc $rc "$@" }
count() { REPLY=$(command grep -c -- "$1" $rc); }

print -r -- $'export EDITOR=vim\nalias ll="ls -l"' > $rc
out=$(install --base-url https://m.example.test/v1 --model test-model --key-command 'print -r -- REPLACE_ME_KEY' --yes --no-check --no-history)
ok 'install succeeds' "$?" 0
[[ $out == *'These lines go at the end of'* && $out == *'ZAC_MODEL='* ]]; ok 'the lines are shown before they are added' "$?" 0
ok 'the old lines are kept' "$(head -n 2 $rc)" $'export EDITOR=vim\nalias ll="ls -l"'
zsh -n $rc; ok 'the file is valid zsh' "$?" 0
got=$(zsh -f -c "source $rc 2>/dev/null; print -r -- \"\$ZAC_BASE_URL|\$ZAC_MODEL|\$ZAC_API_KEY_COMMAND\"")
ok 'the settings read back' "$got" 'https://m.example.test/v1|test-model|print -r -- REPLACE_ME_KEY'
[[ "$(<$rc)" == *"source '$ZAC_ROOT/zsh-ai-autocomplete.zsh'"* ]]; ok 'the plugin is sourced from this checkout' "$?" 0
copies=($home/.zshrc.before-zsh-ai-autocomplete.*(N))
ok 'a copy of the old file is kept' "$#copies|$(<$copies[1])" $'1|export EDITOR=vim\nalias ll="ls -l"'

# Running it again changes the block in place.
sleep 1
install --base-url https://m.example.test/v1 --model other-model --key-command "echo 'it''s'" --yes --no-check --no-history >/dev/null
count '>>> zsh-ai-autocomplete >>>';   ok 'still one block' "$REPLY" 1
count 'test-model';                       ok 'the old model is gone' "$REPLY" 0
got=$(zsh -f -c "source $rc 2>/dev/null; print -r -- \"\$ZAC_MODEL|\$ZAC_API_KEY_COMMAND\"")
ok 'a value with a quote survives' "$got" "other-model|echo 'it''s'"

# The test request.
out=$(install --base-url https://m.example.test/v1 --model test-model --key-command 'print -r -- REPLACE_ME_KEY' --yes)
[[ $out == *'The model answered. Setup works.'* ]]; ok 'the test request reports success' "$?" 0
ok 'it used the key command' "$(<$ZAC_FAKE_DIR/header)" 'Authorization: Bearer REPLACE_ME_KEY'
print 28 > $ZAC_FAKE_DIR/exit
out=$(install --base-url https://m.example.test/v1 --model test-model --key-command 'print -r -- REPLACE_ME_KEY' --yes)
[[ $out == *'The test request failed: no answer within 10 s'* ]]; ok 'and failure, with the reason' "$?" 0
rm -f $ZAC_FAKE_DIR/exit

# Saying no changes nothing.
before=$(<$rc)
out=$(print n | install --base-url https://x.example.test --model m --key-command k --no-check --no-history)
ok 'declining leaves the file alone' "$(<$rc)" "$before"
[[ $out == *'Nothing was changed.'* ]]; ok 'and says so' "$?" 0

# Uninstall.
install --uninstall --yes >/dev/null
ok 'uninstall restores the original lines' "$(<$rc)" $'export EDITOR=vim\nalias ll="ls -l"'
out=$(install --uninstall --yes)
[[ $out == *'Nothing to remove'* ]]; ok 'uninstall twice is harmless' "$?" 0

# No startup file yet.
rc=$home/fresh/.zshrc; mkdir -p $home/fresh
install --base-url https://m.example.test/v1 --model m --key-command k --yes --no-check --no-history >/dev/null
count '>>> zsh-ai-autocomplete >>>';   ok 'a missing file is created' "$REPLY" 1

out=$(install --bogus 2>&1); ok 'an unknown option is refused' "$?" 2

# Answering the questions by hand: default endpoint, a model, the key from a variable, yes, no test request.
rc=$home/asked/.zshrc; mkdir -p $home/asked
out=$(print -l '' 'asked-model' 2 MY_LLM_KEY y n | install)
ok 'the questions can be answered' "$?" 0
got=$(MY_LLM_KEY=REPLACE_ME_FROM_ENV zsh -f -c "source $rc 2>/dev/null; print -r -- \"\$ZAC_BASE_URL|\$ZAC_MODEL|\$(eval \$ZAC_API_KEY_COMMAND)\"")
ok 'the answers are what is written' "$got" 'https://api.openai.com/v1|asked-model|REPLACE_ME_FROM_ENV'
[[ "$(<$rc)" == *REPLACE_ME_FROM_ENV* ]]; ok 'the key itself is not in the file' "$?" 1

# The security scan at install time.
rc=$home/learn/.zshrc; mkdir -p $home/learn
print -r -- 'alias k=kubectl' > $rc
print -r -- $': 1700000000:0;k --context hist-prod -n hist-ns get pods\n: 1700000001:0;ssh deploy@hist-host uptime\n: 1700000002:0;mytool --token hunter2 run\n: 1700000003:0; kubectl --context hidden get pods\n: 1700000004:0;export OPENAI_API_KEY=sk-abcdefghijklmnop1234' > $home/history
before=$(<$home/history)
out=$(install --base-url https://m.example.test/v1 --model m --key-command k --no-check --history $home/history --yes)
[[ $out == *'history lines checked on this machine. Nothing was sent anywhere.'* ]]; ok 'the scan runs at install and says so' "$?" 0
[[ $out == *'2 lines hold what looks like a secret'* ]]; ok 'it reports what it found' "$?" 0
[[ $out == *hunter2* || $out == *sk-abcdefghijklmnop1234* ]]; ok 'without showing the secrets' "$?" 1
values=$(cut -f2,3 $home/data/values.tsv | sort | tr '\t\n' '= ')
ok 'aliases are known, so k is learned as kubectl' "$values" 'k8s.context=hist-prod k8s.namespace=hist-ns ssh.host=hist-host '
all=$(cat $home/data/*.tsv)
[[ $all == *hunter2* || $all == *sk-abcdefghijklmnop1234* ]]; ok 'a secret in the history is not stored' "$?" 1
[[ $all == *OPENAI_API_KEY* ]]; ok 'an export line is not stored at all' "$?" 1
[[ $all == *hidden* ]]; ok 'a line that began with a space is not stored' "$?" 1
ok 'the history file is not changed' "$(<$home/history)" "$before"
out=$(install --base-url https://m.example.test/v1 --model m --key-command k --no-check --history $home/history --yes)
[[ $out == *'history lines checked'* ]]; ok 'it is not run a second time' "$?" 1
out=$(install --base-url https://m.example.test/v1 --model m --key-command k --yes --no-check --no-history)
[[ $out == *'Security scan'* ]]; ok '--no-history skips the offer' "$?" 1

# A startup file that is a symlink, as dotfile managers make it, stays a symlink and keeps its mode.
mkdir -p $home/linked/dotfiles
print -r -- 'export EDITOR=vim' > $home/linked/dotfiles/zshrc
chmod 600 $home/linked/dotfiles/zshrc
ln -s dotfiles/zshrc $home/linked/.zshrc
rc=$home/linked/.zshrc
install --base-url https://m.example.test/v1 --model m --key-command k --yes --no-check --no-history >/dev/null
[[ -L $rc ]]; ok 'the startup file is still a symlink' "$?" 0
count '>>> zsh-ai-autocomplete >>>';         ok 'the block went into the file it points to' "$REPLY" 1
ok 'the real file keeps its mode' "$(stat -f %Lp $home/linked/dotfiles/zshrc)" 600
install --uninstall --yes >/dev/null
[[ -L $rc ]]; ok 'uninstall keeps the symlink too' "$?" 0
ok 'and restores the content' "$(<$home/linked/dotfiles/zshrc)" 'export EDITOR=vim'

# A begin marker with no end marker: the rest of the file is not this script's to remove.
rc=$home/open/.zshrc; mkdir -p $home/open
print -r -- "export EDITOR=vim
# >>> zsh-ai-autocomplete >>>
export PATH=/x:\$PATH
source ~/.important" > $rc
before=$(<$rc)
install --base-url https://m.example.test/v1 --model m --key-command k --yes --no-check --no-history >/dev/null 2>&1
ok 'install refuses a block with no end' "$?|$(<$rc)" "1|$before"
install --uninstall --yes >/dev/null 2>&1
ok 'uninstall refuses it too' "$?|$(<$rc)" "1|$before"

# The Keychain choice. The key is read here and handed to `security` on standard input: its own prompt keeps
# only the first 128 characters, and an argument would show in the process list.
rc=$home/keychain/.zshrc; mkdir -p $home/keychain
long=${(l:259::REPLACE_ME_KEY_:):-}
print -r -- $'1\n'$long | PATH=$ZAC_ROOT/test/bin:$PATH install --base-url https://m.example.test/v1 --model m --yes --no-check --no-history >/dev/null 2>&1
ok 'the keychain choice installs' "$?" 0
[[ "$(<$ZAC_FAKE_DIR/security-stdin)" == *"-w \"$long\""* ]]; ok 'a 259-character key reaches the keychain whole' "$?" 0
[[ "$(<$ZAC_FAKE_DIR/security-args)" == *REPLACE_ME* ]];      ok 'the key is not an argument' "$?" 1
[[ "$(<$rc)" == *REPLACE_ME* ]];                               ok 'the key is not in the startup file' "$?" 1
print -r -- $'1\nbad"key' | PATH=$ZAC_ROOT/test/bin:$PATH install --base-url https://m.example.test/v1 --model m --yes --no-check --no-history >/dev/null 2>&1
ok 'a key with a quote in it is refused' "$?" 2
