tpl() { _zac_template "$1"; VALUES="${(j:,:)reply}" }

tpl 'kubectl --context west-prod -n shop logs svc/checkout --since=1h'
ok 'kubectl template' "$REPLY" 'kubectl --context {k8s.context} -n {k8s.namespace} logs svc/{k8s.service} --since={kubectl:--since}'
ok 'kubectl values' "$VALUES" 'k8s.context=west-prod,k8s.namespace=shop,k8s.service=checkout'

tpl 'kubectl get pod api-7d9f -n web --context=dev -o wide'
ok 'kind then name, and flag=value' "$REPLY" 'kubectl get pod {k8s.pod} -n {k8s.namespace} --context={k8s.context} -o wide'
ok 'their values' "$VALUES" 'k8s.pod=api-7d9f,k8s.namespace=web,k8s.context=dev'

tpl 'kubectl get pods';                       ok 'a kind with no name keeps no slot' "$REPLY|$VALUES" 'kubectl get pods|'
tpl 'kubectl logs api-7d9f -c sidecar';       ok 'logs takes a pod' "$REPLY" 'kubectl logs {k8s.pod} -c {k8s.container}'
tpl 'kubectl describe ns shop';          ok 'namespace as a resource' "$REPLY|$VALUES" 'kubectl describe ns {k8s.namespace}|k8s.namespace=shop'
tpl 'helm --kube-context west-prod list -n web'
ok 'helm shares the kubernetes slots' "$REPLY|$VALUES" 'helm --kube-context {k8s.context} list -n {k8s.namespace}|k8s.context=west-prod,k8s.namespace=web'
tpl 'kubectl -n shop logs svc/api | grep -i error | head'
ok 'the rest of a pipeline is kept' "$REPLY" 'kubectl -n {k8s.namespace} logs svc/{k8s.service} | grep -i error | head'

tpl 'ssh -p 2222 deploy@build01.example.test uptime'
ok 'ssh host' "$REPLY|$VALUES" 'ssh -p 2222 deploy@{ssh.host} uptime|ssh.host=build01.example.test'
tpl 'ssh build01';                            ok 'ssh bare host' "$REPLY|$VALUES" 'ssh {ssh.host}|ssh.host=build01'
tpl 'scp ./a.txt deploy@build01:/tmp/a.txt'
ok 'scp host' "$REPLY|$VALUES" 'scp ./a.txt deploy@{ssh.host}:/tmp/a.txt|ssh.host=build01'

tpl 'curl -s https://api.example.test:8443/v1/health?x=1'
ok 'http host' "$REPLY|$VALUES" 'curl -s https://{http.host}/v1/health?x=1|http.host=api.example.test:8443'
tpl 'curl -u <credentials> https://<credentials>@api.example.test/a'
ok 'secrets stay out of values' "$REPLY|$VALUES" 'curl -u <credentials> https://<credentials>@{http.host}/a|http.host=api.example.test'

tpl 'git checkout feature/login';             ok 'git branch' "$REPLY|$VALUES" 'git checkout {git.branch}|git.branch=feature/login'
tpl 'git push origin main';                   ok 'git push branch' "$REPLY|$VALUES" 'git push origin {git.branch}|git.branch=main'
tpl 'git status';                             ok 'no slots' "$REPLY|$VALUES" 'git status|'

tpl 'mytool run --region=eu --token=<token> file.txt'
ok 'automatic slot, secret kept out' "$REPLY|$VALUES" 'mytool run --region={mytool:--region} --token=<token> file.txt|'
_zac_template ''; ok 'empty fails' "$?" 1
