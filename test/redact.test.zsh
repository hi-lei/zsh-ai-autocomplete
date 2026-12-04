red() { _zac_redact "$1"; }

red 'kubectl --context west-prod -n shop get pods'
ok 'ordinary command is unchanged' "$REPLY" 'kubectl --context west-prod -n shop get pods'

red 'mytool login --token abc123 --name x';           ok 'flag value' "$REPLY" 'mytool login --token <token> --name x'
red 'mytool login --api-key=abc123';                  ok 'flag=value' "$REPLY" 'mytool login --api-key=<key>'
red 'mytool --client-secret s3 run';                  ok 'compound flag name' "$REPLY" 'mytool --client-secret <secret> run'
red 'curl -u admin:hunter2 https://x.test/a';         ok 'curl user' "$REPLY" 'curl -u <credentials> https://x.test/a'
red 'sort -u names.txt';                              ok '-u elsewhere is not a secret' "$REPLY" 'sort -u names.txt'
red "curl -H 'Authorization: Bearer abc.def' https://x.test"
ok 'authorization header' "$REPLY" "curl -H 'Authorization: <token>' https://x.test"
red 'curl -H "X-Api-Key: 12345" -H "Accept: text/plain" https://x.test'
ok 'key header goes, plain header stays' "$REPLY" "curl -H 'X-Api-Key: <token>' -H \"Accept: text/plain\" https://x.test"
red 'git clone https://bob:pw123@github.com/a/b.git'; ok 'url credentials' "$REPLY" 'git clone https://<credentials>@github.com/a/b.git'
red 'curl "https://x.test/a?user=bob&api_key=zzz&n=1"'; ok 'query value' "$REPLY" 'curl "https://x.test/a?user=bob&api_key=<secret>&n=1"'
red 'GITHUB_TOKEN=abc gh pr list';                    ok 'leading assignment' "$REPLY" 'GITHUB_TOKEN=<token> gh pr list'
red 'export OPENAI_API_KEY=sk-live';                  ok 'exported assignment' "$REPLY" 'export OPENAI_API_KEY=<value>'
red 'FOO=bar ls';                                     ok 'plain assignment stays' "$REPLY" 'FOO=bar ls'
red 'echo ghp_abcdefghijklmnopqrstuvwx012345';        ok 'known key shape' "$REPLY" 'echo <secret>'
red 'echo 3f2a9c4b5d6e7f8091a2b3c4d5e6f708192a3b4c5d'; ok 'long opaque word' "$REPLY" 'echo <secret>'
red 'ls /Users/someone/a/very/long/path/that/is/over/forty/chars1'
ok 'long path stays' "$REPLY" 'ls /Users/someone/a/very/long/path/that/is/over/forty/chars1'
red 'ls | mytool --password p | cat';                 ok 'each pipeline part' "$REPLY" 'ls | mytool --password <password> | cat'
red '';                                               ok 'empty' "$REPLY" ''

# More places a credential hides.
red 'export SOME_SETTING=plainvalue';                 ok 'any exported value' "$REPLY" 'export SOME_SETTING=<value>'
red 'export A=1 B=2';                                 ok 'each exported value' "$REPLY" 'export A=<value> B=<value>'
red 'mysql -u root -phunter2 shop';                   ok 'mysql joined password' "$REPLY" 'mysql -u root -p<password> shop'
red 'sshpass -p hunter2 ssh host';                    ok 'sshpass password' "$REPLY" 'sshpass -p <password> ssh host'
red 'docker login -u bob -p hunter2 registry.test';   ok 'docker login password' "$REPLY" 'docker login -u bob -p <password> registry.test'
red 'docker run -p 8080:80 nginx';                    ok 'docker -p elsewhere is a port' "$REPLY" 'docker run -p 8080:80 nginx'
red 'redis-cli -a hunter2 ping';                      ok 'redis password' "$REPLY" 'redis-cli -a <password> ping'
red 'helm upgrade api ./c --set db.password=hunter2,replicas=2'
ok 'name=value inside a word' "$REPLY" 'helm upgrade api ./c --set db.password=<secret>,replicas=2'
red 'docker run -e API_TOKEN=abc123 img';             ok 'env passed to a container' "$REPLY" 'docker run -e API_TOKEN=<token> img'
red 'kubectl create secret generic s --from-literal=password=hunter2'
ok 'kubectl literal' "$REPLY" 'kubectl create secret generic s --from-literal=password=<secret>'
red 'curl -H "X-Custom: Bearer abcdefgh12345678" https://x.test'
ok 'bearer inside any header' "$REPLY" 'curl -H "X-Custom: Bearer <token>" https://x.test'
red 'echo AIzaSyA1234567890abcdefghij';               ok 'another known key shape' "$REPLY" 'echo <secret>'
red 'echo aB3dE6gH9jK2mN5pQ8sT1';                     ok 'mixed-case key of twenty or more' "$REPLY" 'echo <secret>'
red 'kubectl logs checkout-7d9f8b6c5d-x2k4q';         ok 'a pod name is not a key' "$REPLY" 'kubectl logs checkout-7d9f8b6c5d-x2k4q'
red 'git checkout feature/AddLoginPage2Checkout';     ok 'a branch with a slash is not a key' "$REPLY" 'git checkout feature/AddLoginPage2Checkout'

# Flags the tool table knows, whatever the value looks like.
red 'mysql -u root -phello shop';                     ok 'a plain-word password is masked by where it is' "$REPLY" 'mysql -u root -p<password> shop'
red 'curl --oauth2-bearer abc https://x.test';        ok 'curl bearer flag' "$REPLY" 'curl --oauth2-bearer <token> https://x.test'
red 'zip -P hello out.zip file';                      ok 'zip password' "$REPLY" 'zip -P <password> out.zip file'
red '7z a -phello out.7z file';                       ok '7z joined password' "$REPLY" '7z a -p<password> out.7z file'
red 'ldapsearch -x -w hello -b dc=x';                 ok 'ldap password' "$REPLY" 'ldapsearch -x -w <password> -b dc=x'
red 'gh secret set DEPLOY_KEY -b hello';              ok 'gh secret body' "$REPLY" 'gh secret set DEPLOY_KEY -b <secret>'
red 'gh pr create -b hello';                          ok 'the same flag elsewhere is not a secret' "$REPLY" 'gh pr create -b hello'
red 'az login -u me -p hello';                        ok 'az login password' "$REPLY" 'az login -u me -p <password>'
red 'aws configure set aws_secret_access_key hello';  ok 'the value after a secret-named setting' "$REPLY" 'aws configure set aws_secret_access_key <key>'
red 'git config set user.name hello';                 ok 'an ordinary setting keeps its value' "$REPLY" 'git config set user.name hello'
red 'kubectl get secret mysecret';                    ok 'a resource named secret is not masked' "$REPLY" 'kubectl get secret mysecret'

# Places the scan found in this user's own history.
_zac_user_secret_flags=('mytool --cfg' '<secret>')
red 'mytool --cfg hello run';                         ok 'a learned place is masked' "$REPLY" 'mytool --cfg <secret> run'
red 'mytool --cfg=hello run';                         ok 'in both forms' "$REPLY" 'mytool --cfg=<secret> run'
red 'othertool --cfg hello';                          ok 'only for that tool' "$REPLY" 'othertool --cfg hello'
_zac_user_secret_flags=()

# What the scan is told.
red 'curl -u bob:pw -H "Authorization: Bearer abcdefgh1234" https://x.test'
ok 'findings name the kind, tool and place' "${(j:;:)_zac_redact_found}" 'flag curl -u;header curl Authorization'
red 'mytool --cfg ghp_abcdefghijklmnopqrstuvwx012345'
ok 'a key-shaped word names the flag before it' "${(j:;:)_zac_redact_found}" 'shape mytool --cfg'
red 'ls -la';                                         ok 'nothing found in a clean line' "$#_zac_redact_found" 0

# A placeholder already in the command stays whole.
red 'curl -H "Authorization: Bearer <token>" https://x.test/<path>';  ok 'placeholders survive' "$REPLY" "curl -H 'Authorization: <token>' https://x.test/<path>"
red 'echo <token> done';                              ok 'a bare placeholder is not split' "$REPLY" 'echo <token> done'
red 'sort <input.txt >output.txt';                    ok 'real redirections are read as before' "$REPLY" 'sort < input.txt > output.txt'

# Found by an independent review: a command in front of the real tool.
red 'sudo mysql -u root -phunter2 shop';              ok 'sudo in front' "$REPLY" 'sudo mysql -u root -p<password> shop'
red 'sudo curl -u bob:hunter2 https://x.test';        ok 'sudo curl' "$REPLY" 'sudo curl -u <credentials> https://x.test'
red 'docker exec -it db mysql -uroot -phunter2';      ok 'docker exec in front' "$REPLY" 'docker exec -it db mysql -uroot -p<password>'
red 'kubectl exec db-0 -- mysql -phunter2';           ok 'kubectl exec in front' "$REPLY" 'kubectl exec db-0 -- mysql -p<password>'
red 'ssh db1 mysql -phunter2 shop';                   ok 'ssh in front' "$REPLY" 'ssh db1 mysql -p<password> shop'
red 'time redis-cli -a hunter2 ping';                 ok 'time in front' "$REPLY" 'time redis-cli -a <password> ping'
# A value joined to its flag, or the flag at the end of a cluster.
red 'curl -ubob:hunter2 https://x.test';              ok 'curl joined user' "$REPLY" 'curl -u<credentials> https://x.test'
red 'curl -sSu bob:hunter2 https://x.test';           ok 'curl user at the end of a cluster' "$REPLY" 'curl -sSu <credentials> https://x.test'
red 'unzip -Phunter2 a.zip';                          ok 'unzip joined password' "$REPLY" 'unzip -P<password> a.zip'
red 'curl -H"Authorization: Bearer abc123def" https://x.test'
ok 'joined header' "$REPLY" "curl -H'Authorization: <token>' https://x.test"
red 'curl -H "X-Session: abc123" https://x.test';     ok 'session header' "$REPLY" "curl -H 'X-Session: <token>' https://x.test"
# A leading assignment.
red 'DATABASE_URL=postgres://admin:hunter2@db.test/shop rails c'
ok 'url credentials in a leading assignment' "$REPLY" 'DATABASE_URL=postgres://<credentials>@db.test/shop rails c'
red 'MYSQL_PWD=hunter2 mysql shop';                   ok 'PWD-named variable' "$REPLY" 'MYSQL_PWD=<password> mysql shop'
# Names with pass, pwd or pw.
red 'docker run -e DB_PASS=hunter2 -e MYSQL_PWD=hunter2 img'
ok 'pass and pwd names' "$REPLY" 'docker run -e DB_PASS=<password> -e MYSQL_PWD=<password> img'
red 'ansible-playbook site.yml -e ansible_become_pass=hunter2'
ok 'a longer pass name' "$REPLY" 'ansible-playbook site.yml -e ansible_become_pass=<password>'
red 'kubectl create secret generic db --from-literal=pw=hunter2'
ok 'pw as a name' "$REPLY" 'kubectl create secret generic db --from-literal=pw=<secret>'
red 'mytool --bypass=1 --compass=north';              ok 'words that only contain pass are left' "$REPLY" 'mytool --bypass=1 --compass=north'
# JSON bodies.
red "curl -d '{\"user\":\"bob\",\"password\":\"hunter2\",\"api_key\": \"abc123\"}' https://x.test"
ok 'secret-named json values' "$REPLY" "curl -d '{\"user\":\"bob\",\"password\":\"<secret>\",\"api_key\": \"<secret>\"}' https://x.test"
# More key shapes.
red 'vault login hvs.CAESIJabcdefghijklmnop';         ok 'vault token shape' "$REPLY" 'vault login <secret>'
red 'curl https://hooks.slack.com/services/T00000000/B00000000/abcdefghijklmnopqrstuvwx'
ok 'slack webhook' "$REPLY" 'curl https://hooks.slack.com/services/<secret>'
red 'curl https://api.telegram.org/bot123456789:AAabcdefghijklmnopqrstuvwxyz012345678/getMe'
ok 'telegram bot token' "$REPLY" 'curl https://api.telegram.org/bot<secret>/getMe'
red 'echo 0123456789abcdef0123456789abcdef';          ok 'a 32-character hex key' "$REPLY" 'echo <secret>'
# A flag that expects a secret does not swallow the next flag.
red 'kubectl logs mysql -p -n shop';                  ok 'the next flag is kept' "$REPLY" 'kubectl logs mysql -p -n shop'

# A key with a known prefix is masked inside a longer word too.
K=ghp_abcdefghijklmnopqrstuvwxyz0123456789
red "FOO=$K gh pr list";                              ok 'a key in an assignment before the command' "$REPLY" 'FOO=<secret> gh pr list'
red "curl -H 'X-Foo: $K' https://x.example.test";     [[ $REPLY == *ghp_* ]]; ok 'a key in a header that is not named as secret' "$?" 1
red "git commit -m 'fix: rotate $K now'";             [[ $REPLY == *ghp_* ]]; ok 'a key in a message' "$?" 1
red "curl 'https://x.example.test/a?ref=$K'";         [[ $REPLY == *ghp_* ]]; ok 'a key in a query string' "$?" 1
red "tool x:$K";                                      ok 'a key after a colon' "$REPLY" 'tool x:<secret>'
red 'tool --pat=sk-proj-abcdefghijkl1234';            ok 'a key after a flag and =' "$REPLY" 'tool --pat=<secret>'
red 'open task-management-system-notes';              ok 'a prefix in the middle of an ordinary word is not a key' "$REPLY" 'open task-management-system-notes'
_zac_redact_text "curl the api with '$K' or ($K)";    ok 'a key in quotes or brackets in a request' "$REPLY" "curl the api with '<secret>' or (<secret>)"

# Free text typed after # is sent as written, except what looks like a secret.
txt() { _zac_redact_text "$1"; }
txt 'call the api with token ghp_abcdefghijklmnopqrstuvwx012345 and password hunter2'
ok 'a key shape and a value after the word password' "$REPLY" 'call the api with token <secret> and password <secret>'
txt 'log in with password: s3cretValue';              ok 'after a colon' "$REPLY" 'log in with password: <secret>'
txt 'why does the password field reject my input';    ok 'ordinary words after password stay' "$REPLY" 'why does the password field reject my input'
txt 'pods not running in west prod';                  ok 'an ordinary request is unchanged' "$REPLY" 'pods not running in west prod'
txt 'use key AKIAABCDEFGHIJKLMNOP for s3';            ok 'a key shape anywhere' "$REPLY" 'use key <secret> for s3'

# Second review.
red 'ssh h "mysql -u root -phunter2X db"';            ok 'a quoted remote command is looked into' "$REPLY" "ssh h 'mysql -u root -p<password> db'"
red "bash -c 'mysql -phunter2X'";                     ok 'so is bash -c' "$REPLY" "bash -c 'mysql -p<password>'"
red 'curl -d "{\"password\":\"hunter2X\"}" https://x.test'
[[ $REPLY == *hunter2X* ]];                           ok 'json with escaped quotes' "$?" 1
red 'docker login -ubob -phunter2X';                  ok 'docker login joined password' "$REPLY" 'docker login -ubob -p<password>'
txt 'log in with password=hunter2X please';           ok 'name=value in a request' "$REPLY" 'log in with password=<secret> please'
txt 'the password is swordfish';                      ok 'after is, whatever it looks like' "$REPLY" 'the password is <secret>'
txt 'password: swordfish';                            ok 'after a colon, whatever it looks like' "$REPLY" 'password: <secret>'
txt 'the pw is hunter2X';                             ok 'pw as a naming word' "$REPLY" 'the pw is <secret>'
txt 'send bearer hunter2Xabc to the api';             ok 'after bearer' "$REPLY" 'send bearer <secret> to the api'
txt 'my token is expired, get a new one';             ok 'ordinary words after is stay' "$REPLY" 'my token is expired, get a new one'
txt 'why does the password field reject my input';    ok 'and after the naming word itself' "$REPLY" 'why does the password field reject my input'
red "echo 'hello world'";                             ok 'a quoted phrase with nothing in it is left exactly as written' "$REPLY" "echo 'hello world'"
red 'git commit -m "fix the login page"';             ok 'so is a commit message' "$REPLY" 'git commit -m "fix the login page"'
